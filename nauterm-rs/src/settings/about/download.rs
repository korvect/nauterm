use super::*;
use crate::{
    about::download::{self as transfer, Event, Plan, Verified},
    byte_size::format_byte_size,
    cancel::Cancel,
};

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum PackageAction {
    Open,
    Install,
}
impl PackageAction {
    async fn apply(self, ready: Arc<Verified>) -> anyhow::Result<()> {
        #[cfg(target_os = "linux")]
        if self == Self::Install {
            return smol::unblock(move || ready.install()).await;
        }
        let path = smol::unblock(move || ready.retain_for_handoff()).await?;
        crate::external_application::open_editor(&path, None)?
            .recv()
            .await
            .map_err(|_| {
                anyhow::anyhow!("The system did not confirm opening the update package.")
            })?
    }
}

pub(super) struct Download {
    id: String,
    pub ready: Option<Arc<Verified>>,
    running: bool,
    phase: &'static str,
    received: u64,
    total: u64,
    cancel: Cancel,
    _task: Task<()>,
}
impl Drop for Download {
    fn drop(&mut self) {
        self.cancel.cancel();
    }
}
impl Panel {
    pub(super) fn package_installed(&self) -> bool {
        self.package_action == Some(PackageAction::Install)
    }

    pub(super) fn download_running(&self) -> bool {
        self.download
            .as_ref()
            .is_some_and(|download| download.running)
    }
    pub(super) fn download_update(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.checking
            || self.download_running()
            || self.opening_package
            || self.package_installed()
        {
            return;
        }
        let Some(release) = &self.release else {
            return;
        };
        let plan = match Plan::new(release) {
            Ok(plan) => plan,
            Err(error) => {
                self.error = Some(error.to_string());
                cx.notify();
                return;
            }
        };
        let flow = match transfer::start(plan, self.update_directory.clone()) {
            Ok(flow) => flow,
            Err(error) => {
                self.error = Some(error.to_string());
                cx.notify();
                return;
            }
        };
        let id = uuid::Uuid::new_v4().to_string();
        let generation = id.clone();
        let cancel = flow.cancel.clone();
        let task = cx.spawn_in(window, async move |this, cx| {
            while let Ok(event) = flow.events.recv().await {
                let terminal = matches!(event, Event::Ready(_) | Event::Failed(_));
                let live = this
                    .update_in(cx, |this, _, cx| {
                        let Some(download) = this
                            .download
                            .as_mut()
                            .filter(|download| download.id == generation)
                        else {
                            return false;
                        };
                        match event {
                            Event::Checksums => {
                                download.phase = "settings.update.status.checkingChecksums"
                            }
                            Event::Progress { received, total } => {
                                download.received = received;
                                download.total = total;
                                download.phase = "settings.update.action.downloading";
                            }
                            Event::Verifying => {
                                download.phase = "settings.update.status.verifyingChecksum"
                            }
                            Event::Ready(ready) => {
                                download.running = false;
                                download.ready = Some(Arc::new(ready));
                                this.download_notice =
                                    Some("settings.update.status.downloadVerified".into());
                            }
                            Event::Failed(error) => {
                                download.running = false;
                                this.error = Some(error);
                            }
                        }
                        cx.notify();
                        true
                    })
                    .unwrap_or(false);
                if terminal || !live {
                    break;
                }
            }
            let _ = this.update_in(cx, |this, _, cx| {
                if let Some(download) = this
                    .download
                    .as_mut()
                    .filter(|download| download.id == generation && download.running)
                {
                    download.running = false;
                    this.error =
                        Some("The update download stopped before completion. Try again.".into());
                    cx.notify();
                }
            });
        });
        self.download = Some(Download {
            id,
            ready: None,
            running: true,
            phase: "settings.update.status.preparingDownload",
            received: 0,
            total: 0,
            cancel,
            _task: task,
        });
        self.error = None;
        self.download_notice = None;
        cx.notify();
    }
    fn apply_verified_package(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.download_running() || self.opening_package || self.package_installed() {
            return;
        }
        let Some(ready) = self
            .download
            .as_ref()
            .and_then(|download| download.ready.clone())
        else {
            return;
        };
        let action = if ready.can_install() {
            PackageAction::Install
        } else {
            PackageAction::Open
        };
        self.opening_package = true;
        self.error = None;
        if action == PackageAction::Install {
            self.download_notice = Some("settings.update.status.installing".into());
        }
        self.open_task = Some(cx.spawn_in(window, async move |this, cx| {
            let outcome = action.apply(ready).await;
            let _ = this.update_in(cx, |this, _, cx| {
                this.opening_package = false;
                this.open_task = None;
                match outcome {
                    Ok(()) => {
                        this.package_action = Some(action);
                        this.download_notice = Some(
                            match action {
                                PackageAction::Install => {
                                    // The package manager replaced the running binary.
                                    // Relaunch through the installed launcher.
                                    cx.set_restart_path(
                                        std::path::Path::new("/usr/bin")
                                            .join(env!("CARGO_PKG_NAME")),
                                    );
                                    this.download = None;
                                    "settings.update.status.installed"
                                }
                                PackageAction::Open => "settings.update.status.installerLaunched",
                            }
                            .into(),
                        );
                    }
                    Err(error) => {
                        this.download_notice = None;
                        this.error = Some(match action {
                            PackageAction::Install => {
                                format!("Could not install the update: {error}")
                            }
                            PackageAction::Open => {
                                format!("Could not open the verified update package: {error}")
                            }
                        });
                    }
                }
                cx.notify();
            });
        }));
        cx.notify();
    }
    pub(super) fn download_view(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let p = Palette::settings(self.dark);
        let download = self.download.as_ref();
        let mut body = div().flex().flex_col().gap(px(10.));
        if download.is_none_or(|download| !download.running && download.ready.is_none())
            && self.download_notice.is_none()
            && self.package_action.is_none()
        {
            return None;
        }
        if let Some(download) = download.filter(|download| download.running) {
            body = body.child(
                div()
                    .flex()
                    .items_center()
                    .gap(px(8.))
                    .child(Spinner::new())
                    .child(crate::localization::message(cx, download.phase)),
            );
            if download.total > 0 {
                let progress = (download.received as f32 / download.total as f32).clamp(0., 1.);
                body = body
                    .child(
                        div().w_full().h(px(4.)).rounded_full().bg(p.border).child(
                            div()
                                .h_full()
                                .rounded_full()
                                .bg(p.accent)
                                .w(relative(progress)),
                        ),
                    )
                    .child(div().text_size(px(11.)).text_color(p.muted).child(format!(
                        "{} / {}",
                        format_byte_size(download.received),
                        format_byte_size(download.total)
                    )));
            }
            body = body.child(
                div().flex().justify_end().child(
                    Button::new("cancel-update-download")
                        .outline()
                        .label("settings.update.action.cancelDownload")
                        .on_click(cx.listener(|this, _, _, cx| {
                            this.download = None;
                            this.error = None;
                            this.download_notice = Some("settings.update.status.cancelled".into());
                            cx.notify();
                        })),
                ),
            );
        }
        if let Some(ready) = download.and_then(|download| download.ready.as_ref()) {
            let label = match (ready.can_install(), self.opening_package) {
                (true, false) => "settings.update.action.install",
                (true, true) => "settings.update.action.installing",
                (false, false) => "settings.update.action.openVerifiedPackage",
                (false, true) => "common.status.opening",
            };
            body = body
                .child(div().text_size(px(12.)).text_color(p.muted).child(format!(
                    "Nauterm RS {} · {}",
                    ready.version,
                    ready.filename()
                )))
                .child(
                    div().flex().justify_end().child(
                        Button::new("open-verified-update")
                            .outline()
                            .icon(IconName::PackageOpen)
                            .label(label)
                            .disabled(self.opening_package)
                            .on_click(cx.listener(|this, _, window, cx| {
                                this.apply_verified_package(window, cx)
                            })),
                    ),
                );
            body = body.child(
                div().flex().justify_end().child(
                    Button::new("discard-verified-update")
                        .ghost()
                        .label(if ready.retained() {
                            "common.action.dismiss"
                        } else {
                            "settings.update.action.discardDownload"
                        })
                        .disabled(self.opening_package)
                        .on_click(cx.listener(|this, _, _, cx| {
                            this.download = None;
                            this.download_notice = None;
                            this.error = None;
                            cx.notify();
                        })),
                ),
            );
        }
        if let Some(notice) = &self.download_notice {
            body = body.child(
                div()
                    .text_size(px(12.))
                    .text_color(p.muted)
                    .child(crate::localization::message(cx, notice)),
            );
        }
        if self.package_action.is_some() {
            body = body.child(
                div().flex().justify_end().child(
                    Button::new("restart-nauterm-after-update")
                        .outline()
                        .icon(IconName::RefreshCw)
                        .label(crate::localization::format_for(
                            crate::localization::language(cx),
                            "settings.update.action.restart",
                            &[("appName", crate::APPLICATION_NAME)],
                        ))
                        .disabled(self.opening_package || self.download_running())
                        .on_click(cx.listener(|_, _, _, cx| cx.emit(super::Event::Restart))),
                ),
            );
        }
        Some(body.into_any_element())
    }
}
