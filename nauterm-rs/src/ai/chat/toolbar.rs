use super::*;

pub(crate) const BUTTON: f32 = 26.;
pub(crate) const GAP: f32 = 2.;
pub(crate) const GROUP_GAP: f32 = 8.;
pub(crate) const DIVIDER_MARGIN: f32 = 4.;
pub(crate) const PAIR_WIDTH: f32 = 2. * BUTTON + GAP;
pub(crate) const PANEL_ACTIONS_WIDTH: f32 = 2. * DIVIDER_MARGIN + 1. + PAIR_WIDTH;

pub(crate) fn button(id: &'static str, p: Palette) -> Button {
    Button::new(id)
        .ghost()
        .custom(ButtonCustomVariant::for_surface(p))
        .size(px(BUTTON))
        .flex_shrink_0()
        .icon_size(px(16.))
        .text_color(p.muted)
}

// Disabled buttons don't receive hover events. Keep their labels discoverable
// without enabling clicks or changing the size of the button.
pub(crate) fn action(button: Button, title: &'static str, disabled: bool) -> AnyElement {
    let button = button.tooltip(title).disabled(disabled);
    if !disabled {
        return button.into_any_element();
    }
    div()
        .id(title)
        .size(px(BUTTON))
        .flex_shrink_0()
        .tooltip(move |_, cx| {
            let label = crate::localization::text(cx, title);
            cx.new(|_| crate::components::Tooltip::new(label)).into()
        })
        .child(button)
        .into_any_element()
}

#[derive(Clone, Copy, PartialEq, Eq)]
struct ToolbarState {
    history: bool,
    blocked: bool,
    empty: bool,
    activity: Option<bool>,
}
impl Chat {
    pub(crate) fn activity(&self) -> Option<bool> {
        let session = self.session.as_ref()?;
        let running = session.busy() || session.has_running_command();
        (running || self.unread || session.has_unresolved()).then_some(running)
    }
    fn toolbar_state(&self) -> ToolbarState {
        ToolbarState {
            activity: self.activity(),
            history: self.history.is_some(),
            blocked: self.busy() || self.history_loading || self.picking_attachments,
            empty: self.attachments.is_empty()
                && self
                    .session
                    .as_ref()
                    .is_none_or(|session| session.is_empty()),
        }
    }
    /// Repaint the host toolbar when its controls or theme change.
    pub fn observe_toolbar<T: 'static>(view: &Entity<Self>, cx: &mut Context<T>) -> Subscription {
        let state = |chat: &Self| (chat.toolbar_state(), chat.palette());
        let mut previous = state(view.read(cx));
        cx.observe(view, move |_, view, cx| {
            let next = state(view.read(cx));
            if next != previous {
                previous = next;
                cx.notify();
            }
        })
    }
    pub(crate) fn toolbar_actions(view: &Entity<Self>, cx: &App) -> AnyElement {
        let this = view.read(cx);
        Self::conversation_actions(view, this.toolbar_state(), this.palette(), true)
    }

    fn conversation_actions(
        view: &Entity<Self>,
        state: ToolbarState,
        p: Palette,
        terminal: bool,
    ) -> AnyElement {
        let group = div().flex_shrink_0().flex().items_center().gap(px(GAP));
        if state.history {
            // The workspace and floating headers already have a leading back button.
            group
                .when(terminal, |bar| {
                    bar.child(Self::history_button(view, state, p))
                })
                .child(Self::secondary_button(view, state, p))
        } else {
            group
                .child(Self::secondary_button(view, state, p))
                .child(Self::history_button(view, state, p))
        }
        .into_any_element()
    }

    pub(crate) fn workspace_toolbar(view: &Entity<Self>, cx: &App) -> AnyElement {
        let this = view.read(cx);
        let p = this.palette();
        let state = this.toolbar_state();
        div()
            .flex_1()
            .min_w_0()
            .h(px(48.))
            .pl(px(12.))
            .flex()
            .items_center()
            .when(state.history, |bar| {
                bar.child(Self::history_button(view, state, p))
            })
            .when(!state.history, |bar| {
                bar.child(
                    crate::assets::icon(IconName::Sparkles)
                        .size(px(18.))
                        .text_color(p.accent),
                )
            })
            .child(
                div()
                    .flex_1()
                    .min_w_0()
                    .ml(px(8.))
                    .mr(px(GROUP_GAP))
                    .text_size(px(13.))
                    .font_weight(crate::typography::FontWeights::MEDIUM)
                    .truncate()
                    .child(crate::localization::view(if state.history {
                        "workspace.label.conversationHistory"
                    } else {
                        "common.label.aiAssistant"
                    })),
            )
            .child(Self::conversation_actions(view, state, p, false))
            .into_any_element()
    }
    fn history_button(view: &Entity<Self>, state: ToolbarState, p: Palette) -> AnyElement {
        let owner = view.downgrade();
        let (icon, title) = if state.history {
            (IconName::ArrowLeft, "workspace.label.backToConversation")
        } else {
            (
                IconName::RotateCcwClock,
                "workspace.label.conversationHistory",
            )
        };
        let button = button("ai-history-button", p)
            .icon(icon)
            .on_click(move |_, window, cx| {
                let _ = owner.update(cx, |this, cx| this.show_history(window, cx));
            });
        action(button, title, state.blocked)
    }

    fn secondary_button(view: &Entity<Self>, state: ToolbarState, p: Palette) -> AnyElement {
        let owner = view.downgrade();
        let (icon, title) = if state.history {
            (IconName::RefreshCw, "workspace.label.refreshHistory")
        } else {
            (IconName::MessageSquarePlus, "common.label.newConversation")
        };
        let button = button("ai-secondary-action", p)
            .icon(icon)
            .on_click(move |_, window, cx| {
                let _ = owner.update(cx, |this, cx| {
                    if this.history.is_some() {
                        this.refresh_history(window, cx);
                    } else {
                        this.new_conversation(window, cx);
                    }
                });
            });
        action(
            button,
            title,
            state.blocked || (!state.history && state.empty),
        )
    }
}
