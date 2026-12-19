use super::*;
use crate::ai::history::ApprovedAction;
use crate::components::{motion::mix, selectable_text};
use crate::typography::FontWeights;
use crate::{ai::history::View, native::CommandOwner};
use nauterm_core::AiCommandBlockEntry;
use nauterm_core::ai_capabilities::{READ_TERMINAL_CONTEXT, RUN_TERMINAL_COMMAND};

// Scope includes the endpoint, directory and pane generation. A grant can
// never authorize a different file or a write to the same file.
#[derive(Clone, PartialEq, Eq, PartialOrd, Ord)]
pub(super) struct FileGrant {
    pane: String,
    scope: String,
    name: String,
}

impl FileGrant {
    fn from_read(tool: &str, args: &serde_json::Value) -> Option<Self> {
        if tool != "read_sftp_text" {
            return None;
        }
        Some(Self {
            pane: args["pane"].as_str()?.to_owned(),
            scope: args["scope"].as_str()?.to_owned(),
            name: args["name"].as_str()?.to_owned(),
        })
    }
}

fn action_summary(label: &str, arguments: &serde_json::Value) -> String {
    use std::fmt::Write;
    let mut summary = label.to_owned();
    if let Some(fields) = arguments.as_object() {
        let mut fields = fields.iter().collect::<Vec<_>>();
        fields.sort_unstable_by_key(|(name, _)| *name);
        for (name, value) in fields {
            if !matches!(name.as_str(), "explanation" | "draft_token") {
                let _ = write!(summary, "\n{name} = {value}");
            }
        }
    }
    summary
}

fn command_target_row(number: Option<u64>) -> Div {
    div()
        .flex()
        .items_center()
        .min_w_0()
        .gap(px(6.))
        .when_some(number, |row, id| row.child(terminal_orb(id)))
}

fn command_duration(start: i64, end: i64) -> String {
    let seconds = end.saturating_sub(start).max(0) / 1000;
    if seconds >= 3600 {
        format!(
            "{}:{:02}:{:02}",
            seconds / 3600,
            seconds / 60 % 60,
            seconds % 60
        )
    } else {
        format!("{}:{:02}", seconds / 60, seconds % 60)
    }
}

fn command_action(id: String, label: &str, primary: bool, disabled: bool, p: Palette) -> Button {
    let idle = mix(p.background, p.control, 0.55);
    let foreground = if disabled {
        p.muted.alpha(0.42)
    } else if primary {
        p.accent
    } else {
        p.muted
    };
    Button::new(SharedString::from(id))
        .custom(
            ButtonCustomVariant::for_surface(p)
                .color(
                    if disabled {
                        idle.alpha(0.46)
                    } else if primary {
                        p.accent.alpha(0.12)
                    } else {
                        idle
                    }
                    .into(),
                )
                .foreground(foreground.into())
                .hover(
                    if primary {
                        p.accent.alpha(0.18)
                    } else {
                        mix(p.background, p.control, 0.85)
                    }
                    .into(),
                )
                .active(if primary { p.accent } else { p.muted }.alpha(0.18).into())
                .highlight(
                    if primary {
                        p.accent.alpha(0.14)
                    } else {
                        p.control
                    }
                    .into(),
                ),
        )
        .h(px(28.))
        .px(px(10.))
        .rounded(px(9.))
        .border_1()
        .border_color(if primary {
            p.accent.alpha(if disabled { 0.08 } else { 0.22 })
        } else {
            p.border.alpha(if disabled { 0.34 } else { 0.76 })
        })
        .text_size(px(11.))
        .line_height(px(15.))
        .font_weight(FontWeights::SEMIBOLD)
        .content_gap(px(4.))
        .icon_size(px(14.))
        .label(label)
        // The custom skin already supplies the reference's disabled colors.
        .opacity(1.)
        .disabled(disabled)
}

impl Chat {
    pub(super) fn command_owner(&self, cx: &App) -> Option<CommandOwner> {
        if !self.attached.uses_current()
            || self.source.scope() != Scope::Terminal
            || self
                .session
                .as_ref()
                .is_none_or(|session| !session.matches_host(self.source.host_uuid().as_deref()))
        {
            return None;
        }
        self.source.owner(cx)
    }
    fn balanced(&self) -> bool {
        self.permission_override
            .unwrap_or(self.defaults.tool_permissions)
            == ToolPermissions::Balanced
    }

    pub(super) fn run_automatic_action(&mut self, cx: &mut Context<Self>) {
        let Some(session) = &self.session else { return };
        // Consume the decision once, even when review is required. A later
        // settings change must never approve an old review card.
        let next = session.take_automatic_action(|name, args| {
            self.balanced()
                && (nauterm_core::ai_capabilities::definition(name)
                    .is_some_and(|tool| tool.balanced)
                    || FileGrant::from_read(name, args)
                        .is_some_and(|grant| self.shared_files.contains(&grant)))
        });
        if let Some(id) = next {
            self.run_commands(vec![id], false, cx);
        }
    }

    fn run_commands(&mut self, ids: Vec<String>, parallel: bool, cx: &mut Context<Self>) {
        if self.busy() || self.history_loading || self.editor.is_some() {
            return;
        }
        let result = (|| {
            let session = self
                .session
                .as_ref()
                .ok_or_else(|| anyhow::anyhow!("The conversation is unavailable."))?;
            let mut actions = Vec::new();
            for id in ids {
                let (owner, call) = session.review(&id)?;
                let Some(owner) = owner else {
                    let caller = self
                        .actions
                        .clone()
                        .ok_or_else(|| anyhow::anyhow!("Workspace unavailable."))?;
                    actions.push((
                        id,
                        ApprovedAction::Application {
                            caller,
                            call: Box::new(call),
                        },
                    ));
                    continue;
                };
                let key = call.arguments["terminal_id"].as_str().unwrap_or_default();
                let source = self
                    .source_for(key, &owner, cx)
                    .ok_or_else(|| anyhow::anyhow!("The terminal connection changed."))?;
                let action = match call.name.as_str() {
                    RUN_TERMINAL_COMMAND => ApprovedAction::Command(source.prepare(&owner, cx)?),
                    READ_TERMINAL_CONTEXT => {
                        anyhow::ensure!(
                            call.arguments["source"] != "recent_output"
                                || (self.context.include_recent_output
                                    && self.attached.includes_output(key)),
                            "ai.error.invalidTool"
                        );
                        let mut preferences = self.context.clone();
                        preferences.include_selection &= call.arguments["source"] == "selection";
                        preferences.include_recent_output &=
                            call.arguments["source"] == "recent_output";
                        ApprovedAction::Context {
                            owner,
                            content: source.capture(&preferences, cx),
                        }
                    }
                    _ => anyhow::bail!("This capability is unavailable."),
                };
                actions.push((id, action));
            }
            session.execute(actions, parallel)
        })();
        self.error = result.err().map(|error| error.to_string());
        cx.notify();
    }
    pub(super) fn batch_review(
        &self,
        blocks: &[std::sync::Arc<AiCommandBlockEntry>],
        view: &View,
        cx: &mut Context<Self>,
    ) -> Option<AnyElement> {
        if view.busy
            || !view.supported
            || self.history_loading
            || self.editor.is_some()
            || blocks.len() < 2
        {
            return None;
        }
        let session = self.session.as_ref()?;
        let mut targets = std::collections::BTreeSet::new();
        let mut rows = vec![];
        let mut ids = vec![];
        for block in blocks.iter().filter(|b| b.status == "pending") {
            let (owner, call) = session.review(&block.tool_call_id).ok()?;
            let owner = owner?;
            let key = call.arguments["terminal_id"].as_str()?;
            if call.name != RUN_TERMINAL_COMMAND || !targets.insert(key.to_owned()) {
                return None;
            }
            self.source_for(key, &owner, cx)?;
            ids.push(block.tool_call_id.clone());
            rows.push((
                terminal_strip::terminal_number(key),
                format!("{} · {key}", owner.label),
                block.command.clone(),
            ));
        }
        if ids.len() < 2 {
            return None;
        }
        let p = self.palette();
        let reviewing = ids == self.reviewed_actions;
        let mut panel = div().flex().flex_col().gap(px(6.)).text_size(px(12.));
        if reviewing {
            for (number, label, command) in rows {
                panel = panel
                    .child(
                        command_target_row(number)
                            .text_color(p.accent)
                            .child(div().min_w_0().child(label)),
                    )
                    .child(
                        div()
                            .w_full()
                            .whitespace_normal()
                            .text_color(p.text)
                            .child(command),
                    );
            }
        }
        let mut buttons = div().flex().flex_wrap().gap(px(6.)).child(
            command_action(
                "ai-batch-review".into(),
                if reviewing {
                    "common.action.cancel"
                } else {
                    "ai.action.reviewAll"
                },
                false,
                false,
                p,
            )
            .on_click(cx.listener(move |this, _, _, cx| {
                this.reviewed_actions = if reviewing { Vec::new() } else { ids.clone() };
                cx.notify();
            })),
        );
        if reviewing {
            for (parallel, label) in [
                (false, "ai.action.runSequentially"),
                (true, "ai.action.runInParallel"),
            ] {
                let approved = self.reviewed_actions.clone();
                buttons = buttons.child(
                    command_action(format!("ai-batch-{parallel}"), label, true, false, p).on_click(
                        cx.listener(move |this, _, _, cx| {
                            if this.reviewed_actions == approved {
                                this.reviewed_actions.clear();
                                this.run_commands(approved.clone(), parallel, cx);
                            }
                        }),
                    ),
                );
            }
        }
        Some(panel.child(buttons).into_any_element())
    }
    fn skip_command(&mut self, id: String, window: &mut Window, cx: &mut Context<Self>) {
        if self.busy() || self.history_loading || self.editor.is_some() {
            return;
        }
        let Some(session) = self.session.clone() else {
            return;
        };
        self.history_loading = true;
        cx.spawn_in(window, async move |this, cx| {
            let result = session.skip(id).await;
            let _ = this.update(cx, |this, cx| {
                this.history_loading = false;
                this.error = result.err().map(|error| error.to_string());
                cx.notify();
            });
        })
        .detach();
        cx.notify();
    }
    pub(super) fn sync_command_clock(&mut self, cx: &mut Context<Self>) {
        let running = self
            .session
            .as_ref()
            .is_some_and(|session| session.has_running_command());
        if !running {
            self.command_clock = None;
            return;
        }
        if self.command_clock.is_some() {
            return;
        }
        self.command_clock = Some(cx.spawn(async move |this, cx| {
            loop {
                smol::Timer::after(Duration::from_secs(1)).await;
                let active = this
                    .update(cx, |this, cx| {
                        let active = this.active
                            && this
                                .session
                                .as_ref()
                                .is_some_and(|session| session.has_running_command());
                        if active {
                            cx.notify();
                        } else {
                            this.command_clock = None;
                        }
                        active
                    })
                    .unwrap_or(false);
                if !active {
                    break;
                }
            }
        }));
    }
    pub(super) fn command_card(
        &mut self,
        block: &AiCommandBlockEntry,
        view: &View,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let p = self.palette();
        let id = block.tool_call_id.clone();
        let running = block.status == "running";
        let another_running = view
            .entry
            .command_blocks
            .iter()
            .any(|candidate| candidate.tool_call_id != id && candidate.status == "running");
        let busy = view.busy
            || self.history_loading
            || self.editor.is_some()
            || !view.supported
            || running
            || another_running;
        let mine = running && view.executing_actions;
        let (tool, arguments) = self
            .session
            .as_ref()
            .and_then(|s| s.tool_info(&id))
            .unwrap_or_default();
        let key = arguments["terminal_id"]
            .as_str()
            .unwrap_or_default()
            .to_owned();
        let read = tool == READ_TERMINAL_CONTEXT;
        let app = !matches!(tool.as_str(), READ_TERMINAL_CONTEXT | RUN_TERMINAL_COMMAND);
        use nauterm_core::ai_capabilities::{Effect, definition};
        let effect = definition(&tool).map(|d| d.effect);
        let available = block.status == "pending"
            && self
                .session
                .as_ref()
                .is_some_and(|session| match session.review(&id) {
                    Ok((Some(owner), _)) => self.source_for(&key, &owner, cx).is_some(),
                    Ok((None, _)) => self
                        .actions
                        .as_ref()
                        .is_some_and(|caller| session.matches_caller(caller)),
                    Err(_) => false,
                });
        let elapsed = block.started_at.map(|start| {
            let end = block
                .finished_at
                .unwrap_or_else(|| chrono::Utc::now().timestamp_millis());
            command_duration(start, end)
        });
        let diff = (tool == "write_sftp_text").then_some(&arguments);
        let code = block.command.clone();
        let mut actions = div().flex().items_center().flex_wrap().gap(px(6.));
        if block.status == "pending" {
            let skip = id.clone();
            let run = id.clone();
            actions = actions
                .child(
                    command_action(
                        format!("ai-skip-{id}"),
                        "common.action.skip",
                        false,
                        busy,
                        p,
                    )
                    .on_click(cx.listener(move |this, _, window, cx| {
                        this.skip_command(skip.clone(), window, cx)
                    })),
                )
                .child(
                    command_action(
                        format!("ai-run-{id}"),
                        if !available && app {
                            "ai.label.requestUnavailable"
                        } else if !available {
                            "ai.error.noActiveTerminal"
                        } else if another_running {
                            "ai.commands.running"
                        } else if effect == Some(Effect::Read) {
                            "ai.action.share"
                        } else if app {
                            "ai.action.approve"
                        } else {
                            "common.action.run"
                        },
                        true,
                        busy || !available,
                        p,
                    )
                    .icon(IconName::Play)
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.run_commands(vec![run.clone()], false, cx)
                    })),
                );
            if available
                && self.balanced()
                && let Some(grant) = FileGrant::from_read(&tool, &arguments)
            {
                let id = id.clone();
                actions = actions.child(
                    command_action(
                        format!("ai-share-file-{id}"),
                        "ai.permissions.shareFile",
                        false,
                        busy,
                        p,
                    )
                    .on_click(cx.listener(move |this, _, _, cx| {
                        if this.balanced() && !this.busy() {
                            this.shared_files.insert(grant.clone());
                            this.run_commands(vec![id.clone()], false, cx);
                        }
                    })),
                );
            }
        } else if running {
            actions = actions.child(
                command_action(
                    format!("ai-stop-{id}"),
                    if view.stopping {
                        "common.status.stopping"
                    } else {
                        "common.action.stop"
                    },
                    false,
                    !mine || view.stopping,
                    p,
                )
                .icon(crate::assets::Glyph::Stop.icon())
                .tooltip(if mine {
                    "common.action.stop"
                } else {
                    "ai.commands.belongsToAnotherSession"
                })
                .on_click(cx.listener(|this, _, _, cx| {
                    if let Some(session) = &this.session {
                        session.stop();
                    }
                    cx.notify();
                })),
            );
        }
        let owner = if app {
            None
        } else if key.is_empty() {
            self.command_owner(cx).map(|owner| {
                let number = self
                    .terminals
                    .iter()
                    .find(|choice| choice.source.same(&self.source))
                    .and_then(|choice| terminal_strip::terminal_number(&choice.id));
                (number, owner.label)
            })
        } else {
            Some((
                terminal_strip::terminal_number(&key),
                self.choice(&key)
                    .map(TerminalChoice::display_name)
                    .unwrap_or(key),
            ))
        };
        let copy_id = format!("command-{id}");
        let copied = self.copied_text.as_ref() == Some(&copy_id);
        let successful = matches!(block.status.as_str(), "succeeded" | "submitted");
        let status_color = if running || successful {
            p.accent
        } else {
            p.muted
        };
        let status_icon = match block.status.as_str() {
            "succeeded" => Some(IconName::Check),
            "submitted" => Some(IconName::Send),
            "failed" => Some(IconName::CircleAlert),
            "cancelled" => Some(IconName::SquareStop),
            "skipped" => Some(IconName::Ban),
            _ => None,
        };
        let mut card = div()
            .w_full()
            .min_w_0()
            .flex_shrink_0()
            .flex()
            .flex_col()
            .gap(px(10.))
            .p(px(12.))
            .rounded(px(12.))
            .border_1()
            .border_color(if running || successful {
                mix(p.border, p.accent, 0.32)
            } else {
                p.border
            })
            .bg(mix(p.background, p.control, 0.72))
            .child(
                div()
                    .flex()
                    .items_center()
                    .gap(px(8.))
                    .child(
                        div()
                            .size(px(26.))
                            .rounded(px(8.))
                            .bg(status_color.alpha(0.1))
                            .flex()
                            .items_center()
                            .justify_center()
                            .child(
                                gpui_kit::component::Icon::new(match effect {
                                    Some(Effect::Read) => IconName::Eye,
                                    Some(Effect::Draft) => IconName::Pencil,
                                    Some(Effect::Write) => IconName::Folder,
                                    _ => IconName::SquareTerminal,
                                })
                                .with_size(px(14.))
                                .text_color(status_color),
                            ),
                    )
                    .child(
                        div()
                            .flex_1()
                            .text_size(px(11.5))
                            .font_weight(FontWeights::SEMIBOLD)
                            .child(crate::localization::text(
                                cx,
                                if app {
                                    match effect {
                                        Some(Effect::Read) => "ai.label.shareData",
                                        Some(Effect::Draft) => "ai.label.changeDraft",
                                        _ => "ai.label.reviewAction",
                                    }
                                } else if read {
                                    "settings.label.terminalContext"
                                } else {
                                    "common.label.command"
                                },
                            )),
                    )
                    .when(!app && !read, |row| {
                        row.child(
                            Button::new(SharedString::from(format!("ai-copy-command-{id}")))
                                .xsmall()
                                .ghost()
                                .custom(ButtonCustomVariant::for_surface(p))
                                .size(px(20.))
                                .p_0()
                                .icon_size(px(13.))
                                .icon(if copied {
                                    IconName::Check
                                } else {
                                    IconName::Copy
                                })
                                .text_color(if copied { p.accent } else { p.muted })
                                .tooltip(if copied {
                                    "common.status.copied"
                                } else {
                                    "ai.action.copyCommand"
                                })
                                .on_click(cx.listener(move |this, _, _, cx| {
                                    this.copy_text(copy_id.clone(), code.clone(), cx)
                                })),
                        )
                    })
                    .when(running, |row| row.child(Spinner::new().with_size(px(14.))))
                    .when_some(status_icon, |row, icon| {
                        row.child(
                            gpui_kit::component::Icon::new(icon)
                                .with_size(px(16.))
                                .text_color(status_color),
                        )
                    }),
            )
            .when_some(owner, |card, (number, label)| {
                card.child(
                    command_target_row(number)
                        .text_size(px(10.))
                        .text_color(p.muted)
                        .child(div().min_w_0().flex_1().child(selectable_text(
                            SharedString::from(format!("ai-command-owner-{id}")),
                            label,
                            p,
                        ))),
                )
            })
            .child(
                div()
                    .w_full()
                    .min_w_0()
                    .px(px(10.))
                    .py(px(9.))
                    .rounded(px(9.))
                    .border_1()
                    .border_color(p.border)
                    .bg(mix(p.control, p.background, 0.55))
                    .border_1()
                    .border_color(p.border.alpha(0.72))
                    .font_family("monospace")
                    .text_size(px(12.))
                    .line_height(relative(1.4))
                    .flex()
                    .flex_col()
                    .map(|body| {
                        if let Some(args) = diff {
                            let dark = p.background.r < 0.5;
                            let mut body = body.child(format!(
                                "{}\n{}",
                                args["scope"].as_str().unwrap_or_default(),
                                args["name"].as_str().unwrap_or_default()
                            ));
                            for (field, prefix, color) in [
                                ("before", "- ", if dark { 0xffa6a6 } else { 0xb42c30 }),
                                ("after", "+ ", if dark { 0x86daa4 } else { 0x087744 }),
                            ] {
                                if let Some(text) = args[field].as_str() {
                                    body = body.child(div().text_color(rgb(color)).child(format!(
                                        "{prefix}{}",
                                        text.replace('\n', &format!("\n{prefix}"))
                                    )));
                                }
                            }
                            body
                        } else {
                            body.child(selectable_text(
                                SharedString::from(format!("ai-command-text-{id}")),
                                if read {
                                    crate::localization::text(
                                        cx,
                                        if arguments["source"] == "selection" {
                                            "ai.label.selection"
                                        } else {
                                            "ai.label.recentOutput"
                                        },
                                    )
                                    .to_string()
                                } else if app && let Some(action) = definition(&tool) {
                                    action_summary(
                                        crate::localization::text(cx, &action.label_key).as_ref(),
                                        &arguments,
                                    )
                                } else {
                                    block.command.clone()
                                },
                                p,
                            ))
                        }
                    }),
            );
        if let Some(output) = &block.output
            && !output.is_empty()
        {
            let scroll = self.command_scroll.entry(id.clone()).or_default().clone();
            card = card.child(
                div()
                    .id(SharedString::from(format!("ai-output-{id}")))
                    .max_h(px(154.))
                    .min_h_0()
                    .overflow_y_scroll()
                    .track_scroll(&scroll)
                    .scrollbars_with(&scroll)
                    .hover_only()
                    .p(px(8.))
                    .rounded(px(9.))
                    .bg(p.background)
                    .font_family("monospace")
                    .text_size(px(11.))
                    .line_height(relative(1.4))
                    .child(selectable_text(
                        SharedString::from(format!("ai-command-output-{id}")),
                        output.clone(),
                        p,
                    )),
            );
        }
        card.when_some(block.error.clone(), |card, error| {
            card.child(
                div()
                    .text_size(px(11.))
                    .text_color(p.muted)
                    .child(selectable_text(
                        SharedString::from(format!("ai-command-error-{id}")),
                        error,
                        p,
                    )),
            )
        })
        .child(
            div()
                .flex()
                .items_center()
                .flex_wrap()
                .gap(px(6.))
                .text_size(px(11.))
                .font_weight(FontWeights::MEDIUM)
                .text_color(if successful { p.accent } else { p.muted })
                .justify_end()
                .when(block.status != "pending", |row| {
                    let text = |key| crate::localization::text(cx, key);
                    let status = match block.status.as_str() {
                        "running" if view.stopping => text("common.status.stopping"),
                        "running" => text("common.status.running"),
                        "succeeded" if app || read => text("common.status.completed"),
                        "submitted" => text("ai.commands.submitted"),
                        "cancelled" => text("common.label.stopped"),
                        "skipped" => text("common.status.skipped"),
                        _ if app || read => text("common.label.failed"),
                        _ => block.exit_code.map_or_else(
                            || text("common.label.failed"),
                            |code| {
                                crate::localization::format(
                                    cx,
                                    "ai.commands.exited",
                                    &[("code", &code.to_string())],
                                )
                            },
                        ),
                    };
                    row.child(selectable_text(
                        SharedString::from(format!("ai-command-status-{id}")),
                        status,
                        p,
                    ))
                })
                .when_some(elapsed, |row, elapsed| {
                    row.child(div().text_color(p.muted).child(if running {
                        elapsed
                    } else {
                        format!("· {elapsed}")
                    }))
                })
                .when(block.status == "pending" || running, |row| {
                    row.child(actions)
                }),
        )
        .into_any_element()
    }
}

#[cfg(test)]
mod tests {
    use super::command_duration;
    #[test]
    fn elapsed_command_time_matches_the_reference_clock() {
        for (millis, clock) in [
            (-1, "0:00"),
            (999, "0:00"),
            (9_000, "0:09"),
            (61_000, "1:01"),
            (3_661_000, "1:01:01"),
        ] {
            assert_eq!(command_duration(1_000, 1_000 + millis), clock);
        }
    }
}

#[cfg(test)]
mod file_grant_tests {
    use super::FileGrant;
    #[test]
    fn sharing_a_file_never_grants_other_files_panes_locations_or_writes() {
        let args = serde_json::json!({"pane":"left","scope":"scope-1","name":"file"});
        let grant = FileGrant::from_read("read_sftp_text", &args).unwrap();
        assert!(FileGrant::from_read("write_sftp_text", &args).is_none());
        for field in ["pane", "scope", "name"] {
            let mut changed = args.clone();
            changed[field] = serde_json::json!("other");
            assert!(FileGrant::from_read("read_sftp_text", &changed).unwrap() != grant);
        }
    }
}
