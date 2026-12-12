use super::*;
use crate::{
    about::{
        self, UpdateMode,
        download::{self, Event, Plan, Verified},
        releases::{Release, Repository, Target},
    },
    cancel::Cancel,
    components::{
        ControlMetrics, Dialog, DialogColors, DialogFrame, Modal, Spinner, motion::Transition,
    },
    localization::{format, text},
    settings::ExitAction,
};
use std::time::{Duration, Instant};

const TRANSFER_TRANSITION: Duration = Duration::from_millis(180);

#[derive(Default)]
pub(super) struct State {
    schedule: Option<Task<()>>,
    work: Option<Task<()>>,
    cancellation: Option<Cancel>,
    release: Option<Release>,
    package: Option<Arc<Verified>>,
    can_download: bool,
    phase: Phase,
    details: bool,
}

impl Drop for State {
    fn drop(&mut self) {
        if let Some(cancel) = &self.cancellation {
            cancel.cancel();
        }
    }
}

#[derive(Default)]
enum Phase {
    #[default]
    Available,
    Preparing,
    Downloading(Option<f32>),
    Verifying,
    Ready,
    #[cfg(target_os = "macos")]
    PreparingOnQuit,
    Opening,
    Opened,
    Installed,
    DownloadFailed(String),
    InstallFailed(String),
}

impl Phase {
    fn label(&self) -> &'static str {
        match self {
            Self::Available => "settings.update.status.available",
            Self::Preparing => "settings.update.status.checkingChecksums",
            Self::Downloading(_) => "update.startup.downloading",
            Self::Verifying => "settings.update.status.verifyingChecksum",
            Self::Ready => "settings.update.status.downloadVerified",
            #[cfg(target_os = "macos")]
            Self::PreparingOnQuit => "settings.update.status.installing",
            Self::Opening => "settings.update.status.installing",
            Self::Opened => "settings.update.status.installerLaunched",
            Self::Installed if cfg!(target_os = "macos") => "update.startup.installOnQuit",
            Self::Installed => "settings.update.status.readyToRestart",
            Self::DownloadFailed(_) => "update.startup.downloadFailed",
            Self::InstallFailed(_) => "update.startup.error",
        }
    }
}

impl State {
    fn uses_sparkle(&self) -> bool {
        #[cfg(target_os = "macos")]
        if let Some(package) = &self.package {
            return package.filename().ends_with(".app.zip")
                && crate::sparkle::configuration().is_ok();
        }
        false
    }

    #[cfg(target_os = "macos")]
    pub(super) fn cancel_manual_restart(&mut self) {
        if matches!(self.phase, Phase::Installed) && self.uses_sparkle() {
            crate::sparkle::cancel_prepared_update();
            self.phase = Phase::Ready;
        }
    }

    pub(super) fn visible(&self) -> bool {
        self.release.is_some()
    }
}

impl Nauterm {
    pub(super) fn schedule_updates(&mut self, window: &Window, cx: &mut Context<Self>) {
        self.updates.schedule = None;
        let mode = self.data.update_mode;
        #[cfg(target_os = "macos")]
        if mode != UpdateMode::InstallOnQuit {
            // The Sparkle session can outlive the window that prepared it.
            crate::sparkle::cancel_prepared_update();
            if matches!(
                self.updates.phase,
                Phase::PreparingOnQuit | Phase::Installed
            ) {
                self.updates.work = None;
                self.updates.phase = Phase::Ready;
                cx.notify();
            }
        } else if matches!(self.updates.phase, Phase::Ready) && self.updates.uses_sparkle() {
            self.prepare_sparkle_update(true, window, cx);
        }
        if mode == UpdateMode::Manual {
            return;
        }
        let repository = match Repository::configured() {
            Ok(repository) => repository,
            Err(error) => {
                eprintln!("Automatic update check unavailable: {error}");
                return;
            }
        };
        if mode.downloads_automatically()
            && self.updates.can_download
            && matches!(self.updates.phase, Phase::Available)
        {
            self.download_update(window, cx);
        }
        let store = self.store.clone();
        self.updates.schedule = Some(cx.spawn_in(window, async move |owner, cx| {
            loop {
                let repository = repository.clone();
                let result = smol::unblock(move || {
                    about::releases::check(repository, about::VERSION, about::BUILD.parse().ok(), Target::current())
                })
                .await
                .inspect(|release| {
                    eprintln!(
                        "Automatic update check: installed {} ({}), channel {}, update available: {}",
                        about::VERSION,
                        about::BUILD,
                        release.display_version(),
                        release.newer && release.asset.is_some(),
                    );
                })
                .inspect_err(|error| eprintln!("Automatic update check failed: {error}"));
                if let Ok(release) = result
                    && release.newer
                    && release.asset.is_some()
                {
                    let skipped = store.skipped_update_version().await.ok().flatten();
                    if skipped.as_deref() != Some(&release.version)
                        && skipped.as_deref() != Some(&release.identifier())
                    {
                        let _ = owner.update_in(cx, |this, window, cx| {
                            if this.exiting.is_some()
                                || this.data.update_mode == UpdateMode::Manual
                                || this.updates.work.is_some()
                                || matches!(this.updates.phase, Phase::Installed)
                                || this
                                    .updates
                                    .release
                                    .as_ref()
                                    .is_some_and(|current| !release.is_newer_than(current))
                            {
                                return;
                            }
                            this.updates.can_download = Plan::new(&release).is_ok();
                            this.updates.release = Some(release);
                            this.updates.package = None;
                            this.updates.phase = Phase::Available;
                            if this.data.update_mode.downloads_automatically()
                                && this.updates.can_download
                            {
                                this.download_update(window, cx);
                            }
                            cx.notify();
                        });
                    }
                }
                cx.background_executor()
                    .timer(Duration::from_secs(24 * 60 * 60))
                    .await;
            }
        }));
    }

    fn download_update(&mut self, window: &Window, cx: &mut Context<Self>) {
        if self.updates.work.is_some() {
            return;
        }
        let Some(release) = &self.updates.release else {
            return;
        };
        let result = Plan::new(release)
            .and_then(|plan| download::start(plan, self.store.state_directory.join("updates")));
        let flow = match result {
            Ok(flow) => flow,
            Err(error) => {
                self.updates.phase = Phase::DownloadFailed(error.to_string());
                cx.notify();
                return;
            }
        };
        self.updates.phase = Phase::Preparing;
        self.updates.cancellation = Some(flow.cancel);
        self.updates.work = Some(cx.spawn_in(window, async move |owner, cx| {
            while let Ok(event) = flow.events.recv().await {
                let terminal = matches!(event, Event::Ready(_) | Event::Failed(_));
                let _ = owner.update_in(cx, |this, _, cx| {
                    this.updates.phase = match event {
                        Event::Checksums => Phase::Preparing,
                        Event::Progress { received, total } => Phase::Downloading(
                            (total > 0).then(|| (received as f32 / total as f32).clamp(0., 1.)),
                        ),
                        Event::Verifying => Phase::Verifying,
                        Event::Ready(package) => {
                            this.updates.package = Some(Arc::new(package));
                            Phase::Ready
                        }
                        Event::Failed(error) => Phase::DownloadFailed(error),
                    };
                    cx.notify();
                });
                if terminal {
                    break;
                }
            }
            let _ = owner.update_in(cx, |this, _window, cx| {
                if matches!(
                    this.updates.phase,
                    Phase::Preparing | Phase::Downloading(_) | Phase::Verifying
                ) {
                    this.updates.phase = Phase::DownloadFailed(String::new());
                }
                this.updates.cancellation = None;
                this.updates.work = None;
                #[cfg(target_os = "macos")]
                if matches!(this.updates.phase, Phase::Ready)
                    && this.data.update_mode == UpdateMode::InstallOnQuit
                    && this.updates.uses_sparkle()
                {
                    this.prepare_sparkle_update(true, _window, cx);
                }
                cx.notify();
            });
        }));
        cx.notify();
    }

    #[cfg(target_os = "macos")]
    fn prepare_sparkle_update(&mut self, automatic: bool, window: &Window, cx: &mut Context<Self>) {
        let (Some(release), Some(package)) = (&self.updates.release, self.updates.package.clone())
        else {
            return;
        };
        let identifier = release.identifier();
        self.updates.phase = if automatic {
            Phase::PreparingOnQuit
        } else {
            Phase::Opening
        };
        self.updates.work = Some(cx.spawn_in(window, async move |owner, cx| {
            let result = crate::sparkle::prepare(&identifier, package.archive_path()).await;
            let _ = owner.update_in(cx, |this, window, cx| {
                this.updates.work = None;
                match result {
                    Ok(()) => {
                        this.updates.phase = Phase::Installed;
                        if !automatic {
                            if this.updates.details {
                                Modal::dismiss(window, cx);
                            }
                            this.request_exit(ExitAction::Restart, window, cx);
                        }
                    }
                    Err(error) => this.updates.phase = Phase::InstallFailed(error.to_string()),
                }
                cx.notify();
            });
        }));
        cx.notify();
    }

    fn install_update(&mut self, window: &Window, cx: &mut Context<Self>) {
        if self.updates.work.is_some() {
            return;
        }
        #[cfg(target_os = "macos")]
        if self.updates.uses_sparkle() {
            self.prepare_sparkle_update(false, window, cx);
            return;
        }
        let Some(package) = self.updates.package.clone() else {
            return;
        };
        self.updates.phase = Phase::Opening;
        self.updates.work = Some(cx.spawn_in(window, async move |owner, cx| {
            let installs = package.can_install();
            let result = download::apply_verified_package(package, installs).await;
            let _ = owner.update_in(cx, |this, _, cx| {
                this.updates.work = None;
                this.updates.phase = match result {
                    Ok(()) => {
                        this.updates.package = None;
                        if installs {
                            Phase::Installed
                        } else {
                            Phase::Opened
                        }
                    }
                    Err(error) => Phase::InstallFailed(error.to_string()),
                };
                cx.notify();
            });
        }));
        cx.notify();
    }

    fn skip_update(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.updates.work.is_some() {
            return;
        }
        let Some(release) = self.updates.release.take() else {
            return;
        };
        self.updates.package = None;
        let store = self.store.clone();
        self.updates.work = Some(cx.spawn_in(window, async move |owner, cx| {
            if let Err(error) = store.skip_update_version(release.identifier()).await {
                eprintln!("Unable to save skipped update: {error}");
            }
            let _ = owner.update_in(cx, |this, _, cx| {
                this.updates.work = None;
                cx.notify();
            });
        }));
        self.updates.details = false;
        Modal::dismiss(window, cx);
        cx.notify();
    }

    pub(super) fn update_button(
        &self,
        style: ButtonCustomVariant,
        color: Rgba,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let phase = &self.updates.phase;
        let icon_name = match phase {
            Phase::Ready | Phase::Opened | Phase::Installed => IconName::CircleCheck,
            Phase::DownloadFailed(_) | Phase::InstallFailed(_) => IconName::CircleAlert,
            _ => IconName::ArrowDownToLine,
        };
        let progress = match phase {
            Phase::Preparing => Some(0.),
            Phase::Downloading(progress) => Some(progress.unwrap_or(0.)),
            Phase::Verifying => Some(1.),
            _ => None,
        };
        let transferring = progress.is_some();
        let reduced = !transferring || cx.reduce_motion();
        let animation =
            window.use_keyed_state("top-bar-update-transfer", cx, |_, _| Transition::new(0.));
        let (amount, moving) = animation.update(cx, |animation, _| {
            animation.set(
                f32::from(transferring),
                Instant::now(),
                TRANSFER_TRANSITION,
                reduced,
            )
        });
        if moving {
            window.request_animation_frame();
        }
        let ring_color = Rgba {
            a: color.a * amount,
            ..color
        };
        let version = self
            .updates
            .release
            .as_ref()
            .map_or_else(String::new, Release::display_version);
        let style =
            if matches!(phase, Phase::Installed | Phase::Ready) && self.updates.uses_sparkle() {
                style.foreground(rgb(if self.data.dark { 0x30d158 } else { 0x35d394 }).into())
            } else {
                style
            };
        Button::new("top-bar-update")
            .toolbar()
            .custom(style)
            .tooltip(format(cx, phase.label(), &[("version", &version)]))
            .icon(icon_name)
            .icon_size(px(18. + (12. - 18.) * amount))
            .when_some(progress, |button, fraction| {
                button
                    .w(px(ControlMetrics::toolbar_button().height))
                    .px_0()
                    .child(
                        div()
                            .absolute()
                            .inset_0()
                            .flex()
                            .items_center()
                            .justify_center()
                            .child(progress_ring(fraction, ring_color)),
                    )
            })
            .on_click(cx.listener(|this, _, _, cx| {
                this.updates.details = true;
                cx.notify();
            }))
            .into_any_element()
    }

    pub(super) fn update_dialog(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let release = self
            .updates
            .release
            .as_ref()
            .filter(|_| self.updates.details)?;
        let phase = &self.updates.phase;
        let title = text(cx, "update.startup.details");
        let version = release.display_version();
        let release_url = release.url.clone();
        let action = match phase {
            Phase::Available if self.updates.can_download => {
                Some("settings.update.action.download")
            }
            Phase::Ready if self.updates.uses_sparkle() => Some("update.startup.restartToUpdate"),
            Phase::Ready
                if self
                    .updates
                    .package
                    .as_ref()
                    .is_some_and(|package| package.can_install()) =>
            {
                Some("settings.update.action.install")
            }
            Phase::Ready => Some("settings.update.action.openVerifiedPackage"),
            Phase::Installed if cfg!(target_os = "macos") => Some("update.startup.restartToUpdate"),
            Phase::Installed => Some("settings.update.action.restart"),
            Phase::DownloadFailed(_) | Phase::InstallFailed(_) => Some("common.action.retry"),
            _ => None,
        };
        let error = match phase {
            Phase::DownloadFailed(error) | Phase::InstallFailed(error) => Some(error.clone()),
            _ => None,
        };
        let mut frame = DialogFrame::new("desktop-update-frame", title.clone())
            .width(510.)
            .colors(DialogColors::workspace(self.data.dark))
            .content(
                div()
                    .flex()
                    .flex_col()
                    .gap(px(12.))
                    .child(div().font_weight(FontWeights::MEDIUM).child(format(
                        cx,
                        "settings.update.status.available",
                        &[("version", &version)],
                    )))
                    .when(
                        matches!(phase, Phase::Available) && !self.updates.can_download,
                        |view| view.child(text(cx, "settings.update.status.browserOnly")),
                    )
                    .when(!matches!(phase, Phase::Available), |view| {
                        view.child(
                            div()
                                .flex()
                                .items_center()
                                .gap(px(8.))
                                .when(
                                    matches!(
                                        phase,
                                        Phase::Preparing | Phase::Verifying | Phase::Opening
                                    ),
                                    |view| view.child(Spinner::new()),
                                )
                                .child(format(cx, phase.label(), &[("version", &version)]))
                                .when_some(
                                    match phase {
                                        Phase::Downloading(progress) => *progress,
                                        _ => None,
                                    },
                                    |view, progress| view.child(format!("{:.0}%", 100. * progress)),
                                ),
                        )
                    })
                    .when_some(error.filter(|error| !error.is_empty()), |view, error| {
                        view.child(error)
                    })
                    .when(!release.notes.trim().is_empty(), |view| {
                        view.child(
                            div()
                                .id("desktop-update-release-notes")
                                .max_h(px(235.))
                                .overflow_y_scroll()
                                .scrollbars()
                                .child(
                                    div()
                                        .text_size(px(13.))
                                        .child(release.notes.trim().to_owned()),
                                ),
                        )
                    }),
            )
            .action(
                Button::new("desktop-update-release")
                    .ghost()
                    .label("settings.update.action.releaseDetails")
                    .on_click(move |_, _, cx| cx.open_url(&release_url)),
            )
            .action(
                Button::new("desktop-update-close")
                    .ghost()
                    .label("common.action.close")
                    .on_click(|_, window, cx| Modal::dismiss(window, cx)),
            );
        if matches!(phase, Phase::Available | Phase::DownloadFailed(_)) {
            frame = frame.action(
                Button::new("desktop-update-skip")
                    .ghost()
                    .label("update.startup.action.skip")
                    .on_click(cx.listener(|this, _, window, cx| this.skip_update(window, cx))),
            );
        }
        if let Some(action) = action {
            frame = frame.action(
                Button::new("desktop-update-action")
                    .primary()
                    .label(action)
                    .on_click(cx.listener(|this, _, window, cx| match this.updates.phase {
                        Phase::Ready | Phase::InstallFailed(_) => this.install_update(window, cx),
                        Phase::Available | Phase::DownloadFailed(_) => {
                            this.download_update(window, cx)
                        }
                        Phase::Installed => {
                            Modal::dismiss(window, cx);
                            this.request_exit(ExitAction::Restart, window, cx);
                        }
                        _ => {}
                    })),
            );
        }
        Some(
            Dialog::new("desktop-update-dialog", title)
                .return_focus(&self.focus)
                .on_dismiss(cx.listener(|this, _, _, cx| {
                    this.updates.details = false;
                    cx.notify();
                }))
                .content(frame)
                .into_any_element(),
        )
    }
}

fn progress_ring(fraction: f32, color: Rgba) -> impl IntoElement {
    canvas(
        |_, _, _| (),
        move |bounds, _, window, _| {
            let track_color = Rgba {
                a: color.a * 0.18,
                ..color
            };
            for (fraction, color) in [(1., track_color), (fraction, color)] {
                let steps = (48. * fraction).ceil() as usize;
                if steps == 0 {
                    continue;
                }
                let center = bounds.center();
                let radius = bounds.size.width / 2. - px(1.);
                let mut path = PathBuilder::stroke(px(1.7));
                for index in 0..=steps {
                    let angle = std::f32::consts::TAU * fraction * index as f32 / steps as f32
                        - std::f32::consts::FRAC_PI_2;
                    let point = point(
                        center.x + radius * angle.cos(),
                        center.y + radius * angle.sin(),
                    );
                    if index == 0 {
                        path.move_to(point);
                    } else {
                        path.line_to(point);
                    }
                }
                if let Ok(path) = path.build() {
                    window.paint_path(path, color);
                }
            }
        },
    )
    .size(px(24.))
}
