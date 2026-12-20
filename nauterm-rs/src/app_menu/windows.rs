//! Recreate a closed main window after its owned work has drained. The Store
//! and recovery lease belong to the process; terminal views belong to a window.
use super::*;
use std::rc::Rc;

pub type OpeningWindow = Task<anyhow::Result<(AnyWindowHandle, Entity<crate::ui::Nauterm>)>>;
type Open = Rc<dyn Fn(&mut App) -> anyhow::Result<OpeningWindow>>;
#[cfg(target_os = "macos")]
pub(super) type WindowAction =
    fn(&mut crate::ui::Nauterm, &mut Window, &mut Context<crate::ui::Nauterm>);
struct Factory {
    open: Open,
    opening: bool,
    #[cfg(target_os = "macos")]
    actions: Vec<WindowAction>,
    #[cfg(target_os = "macos")]
    closing: bool,
    #[cfg(target_os = "macos")]
    reopen: bool,
    #[cfg(target_os = "macos")]
    quit: bool,
    #[cfg(target_os = "macos")]
    task: Option<Task<()>>,
}
impl Global for Factory {}

pub fn set_window_factory(
    cx: &mut App,
    open: impl Fn(&mut App) -> anyhow::Result<OpeningWindow> + 'static,
) {
    cx.set_global(Factory {
        open: Rc::new(open),
        opening: false,
        #[cfg(target_os = "macos")]
        actions: Vec::new(),
        #[cfg(target_os = "macos")]
        closing: false,
        #[cfg(target_os = "macos")]
        reopen: false,
        #[cfg(target_os = "macos")]
        quit: false,
        #[cfg(target_os = "macos")]
        task: None,
    });
}

pub(super) fn has_main_window(cx: &App) -> bool {
    cx.try_global::<MainWindow>()
        .is_some_and(|main| cx.windows().contains(&main.handle))
}

pub fn start_window(opening: OpeningWindow, cx: &mut App) {
    await_window(opening, true, cx);
}

// A URL or menu action can arrive before GPUI has registered the new window.
fn await_window(opening: OpeningWindow, startup: bool, cx: &mut App) {
    if cx.has_global::<Factory>() {
        cx.global_mut::<Factory>().opening = true;
    }
    cx.spawn(async move |cx| {
        let result = opening.await;
        cx.update(|cx| {
            if cx.has_global::<Factory>() {
                let factory = cx.global_mut::<Factory>();
                factory.opening = false;
                #[cfg(target_os = "macos")]
                for action in std::mem::take(&mut factory.actions) {
                    if result.is_ok() {
                        super::main_window(cx, action);
                    }
                }
            }
            match result {
                Ok(_) => cx.activate(true),
                Err(error) => {
                    eprintln!("Cannot open Nauterm RS: {error:#}");
                    if startup {
                        cx.quit();
                    }
                }
            }
        });
    })
    .detach();
}

#[cfg(target_os = "macos")]
pub(super) fn open_for_action(cx: &mut App, action: WindowAction) {
    cx.global_mut::<Factory>().actions.push(action);
    open(cx);
}

pub(super) fn open(cx: &mut App) {
    let Some(factory) = cx.try_global::<Factory>() else {
        return;
    };
    if factory.opening {
        return;
    }
    #[cfg(target_os = "macos")]
    if factory.closing {
        cx.global_mut::<Factory>().reopen = true;
        return;
    }
    let open = factory.open.clone();
    match open(cx) {
        Ok(opening) => await_window(opening, false, cx),
        Err(error) => {
            #[cfg(target_os = "macos")]
            cx.global_mut::<Factory>().actions.clear();
            eprintln!("Cannot reopen Nauterm RS: {error:#}");
        }
    }
}

#[cfg(target_os = "macos")]
pub fn close_main_window(window: &mut Window, cx: &mut App) {
    cx.global_mut::<Factory>().closing = true;
    window.remove_window();
    // First release the removed window's frame, views, session ownership and
    // cancellation guards. Do not keep an ordered-out live terminal tree.
    cx.defer(|cx| {
        let task = cx.spawn(async move |cx| {
            cx.background_executor()
                .spawn(async {
                    crate::lifecycle::prepare_window_close();
                })
                .await;
            cx.update(|cx| {
                let factory = cx.global_mut::<Factory>();
                factory.closing = false;
                factory.task = None;
                let quit = std::mem::take(&mut factory.quit);
                let reopen = std::mem::take(&mut factory.reopen);
                if quit {
                    cx.quit();
                } else if reopen {
                    open(cx);
                }
            });
        });
        cx.global_mut::<Factory>().task = Some(task);
    });
}

#[cfg(target_os = "macos")]
pub(super) fn defer_quit(cx: &mut App) -> bool {
    if cx
        .try_global::<Factory>()
        .is_some_and(|factory| factory.closing)
    {
        let factory = cx.global_mut::<Factory>();
        factory.quit = true;
        factory.reopen = false;
        true
    } else {
        false
    }
}
