//! Shared macOS updater, loaded only from this app's Frameworks directory.
use anyhow::{Context, Result, ensure};
use block2::RcBlock;
use objc2::{
    MainThreadMarker, msg_send,
    rc::Retained,
    runtime::{AnyClass, AnyObject},
};
use objc2_foundation::{NSBundle, NSString};
use std::{cell::RefCell, ffi::CString};

thread_local! {
    static UPDATER: RefCell<Option<Retained<AnyObject>>> = const { RefCell::new(None) };
}

fn setting(name: &str) -> Option<String> {
    NSBundle::mainBundle()
        .objectForInfoDictionaryKey(&NSString::from_str(name))?
        .downcast::<NSString>()
        .ok()
        .map(|value| value.to_string())
        .filter(|value| !value.trim().is_empty())
}

pub fn configuration() -> Result<()> {
    ensure!(
        setting("SUFeedURL").is_some() && setting("SUPublicEDKey").is_some(),
        "This build does not include a Sparkle update feed and public key."
    );
    Ok(())
}

pub fn init() -> Result<()> {
    ensure!(
        MainThreadMarker::new().is_some(),
        "Sparkle requires the main thread."
    );
    configuration()?;
    UPDATER.with(|slot| {
        if slot.borrow().is_some() {
            return Ok(());
        }
        let path = NSBundle::mainBundle()
            .privateFrameworksPath()
            .context("This application has no Frameworks directory.")?;
        let bridge = CString::new(format!("{path}/libNautermUpdate.dylib"))?;
        // SAFETY: The bridge is signed with the app. Its Objective-C classes
        // must remain registered for the lifetime of the process.
        ensure!(
            !unsafe { libc::dlopen(bridge.as_ptr(), libc::RTLD_NOW | libc::RTLD_LOCAL) }.is_null(),
            "Could not load the bundled Sparkle updater."
        );
        let class = AnyClass::get(c"NautermUpdater").context("Missing NautermUpdater class.")?;
        // SAFETY: NautermUpdater.swift exports these selectors on the main thread.
        let controller: Retained<AnyObject> = unsafe { msg_send![class, new] };
        let started: bool = unsafe { msg_send![&controller, start] };
        ensure!(started, "Sparkle failed to start.");
        *slot.borrow_mut() = Some(controller);
        Ok(())
    })
}

fn controller() -> Result<Retained<AnyObject>> {
    init()?;
    Ok(UPDATER.with(|slot| slot.borrow().as_ref().unwrap().clone()))
}

/// Call on the foreground executor, outside a GPUI App/Window update: AppKit
/// can synchronously dispatch notifications while presenting its updater UI.
pub fn check_for_updates() -> Result<()> {
    let controller = controller()?;
    // SAFETY: The shared driver presents the standard Sparkle UI on the main thread.
    let _: () = unsafe { msg_send![&controller, checkForUpdates] };
    Ok(())
}

pub async fn prepare(identifier: &str, archive: &std::path::Path) -> Result<()> {
    let controller = controller()?;
    let archive = archive.to_str().context("Invalid archive path.")?;
    let (sender, events) = async_channel::bounded(1);
    let completion = RcBlock::new(move |error: *const NSString| {
        // SAFETY: The optional NSString is borrowed only while the block runs.
        let _ = sender.try_send(unsafe { error.as_ref() }.map(ToString::to_string));
    });
    // SAFETY: The Swift bridge copies the escaping block. It never captures GPUI.
    let _: () = unsafe {
        msg_send![&controller, prepareUpdate: &*NSString::from_str(identifier),
            archive: &*NSString::from_str(archive), completion: &*completion]
    };
    if let Some(error) = events.recv().await? {
        anyhow::bail!(error);
    }
    Ok(())
}

pub fn cancel_prepared_update() {
    UPDATER.with(|slot| {
        if let Some(controller) = slot.borrow().as_ref() {
            // SAFETY: The controller is confined to the foreground thread.
            let _: () = unsafe { msg_send![controller, cancelPreparedUpdate] };
        }
    });
}

pub fn restart_to_update() -> bool {
    UPDATER.with(|slot| {
        slot.borrow().as_ref().is_some_and(|controller| {
            // SAFETY: The retained controller is confined to the foreground thread.
            unsafe { msg_send![controller, restartToUpdate] }
        })
    })
}
