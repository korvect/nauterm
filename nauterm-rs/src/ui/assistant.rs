mod actions;
mod placement;
use super::*;
use crate::ai::chat::{TerminalAction, terminal_menu};
use crate::components::menu::{Menu, MenuState};
use crate::{
    ai::chat::{Chat, Source},
    components::motion::Transition,
};
pub(super) use placement::PanelState;
use std::time::{Duration, Instant};

pub(super) struct WorkspaceAssistant {
    draft: actions::Review,
    pub(super) open: bool,
    workspace_actions: Option<async_channel::Sender<crate::ai::history::AppRequest>>,
    pub(super) width: f32,
    amount: f32,
    motion: Transition,
    chat: Option<Entity<Chat>>,
    _events: Vec<Subscription>,
    _toolbar: Option<Subscription>,
}
impl Default for WorkspaceAssistant {
    fn default() -> Self {
        Self {
            draft: Default::default(),
            open: false,
            workspace_actions: None,
            width: 360.,
            amount: 0.,
            motion: Transition::ease_in_out(0.),
            chat: None,
            _events: Vec::new(),
            _toolbar: None,
        }
    }
}
#[derive(Clone, Copy, Debug, PartialEq)]
struct Geometry {
    width: f32,
    separate: bool,
}
fn geometry(viewport: f32, requested: f32) -> Geometry {
    let viewport = if viewport.is_finite() {
        viewport.max(0.)
    } else {
        920.
    };
    // The workspace list keeps its width. Only the preview area can make room
    // for the assistant; narrow previews keep their layout under the overlay.
    let available = (viewport - crate::workspace::SIDEBAR_WIDTH).max(0.);
    let separate = available >= 900.;
    let maximum = if separate {
        (available - 360.).clamp(280., 640.)
    } else {
        (available - 24.).clamp(240., 640.)
    }
    .min(available);
    let requested = if requested.is_finite() {
        requested
    } else {
        360.
    };
    Geometry {
        width: requested.clamp(280_f32.min(maximum), maximum),
        separate,
    }
}
impl Nauterm {
    // Notify hidden chats as well. A pane can disappear from the picker
    // temporarily during reconnect, so only an actual close unlinks it.
    pub(super) fn ai_terminal_closed(&self, session: u64, cx: &mut Context<Self>) {
        let id = format!("t{session}");
        let chats = self
            .workspace_assistants
            .values()
            .filter_map(|state| state.chat.as_ref());
        for chat in chats {
            chat.update(cx, |chat, cx| chat.terminal_closed(&id, cx));
        }
    }

    pub(super) fn terminal_ai_source(session: &SessionView, data: &AppState) -> Source {
        let host = match &session.restore_target {
            Some(
                RestoreTarget::Host { id, .. }
                | RestoreTarget::MoshHost { id, .. }
                | RestoreTarget::TelnetHost { id, .. },
            ) => data
                .hosts
                .iter()
                .find(|host| host.id == *id)
                .and_then(|host| host.uuid.clone()),
            _ => None,
        };
        let view = match &session.content {
            TabContent::Terminal(view) if session.replay.is_none() => Some(view),
            _ => None,
        };
        Source::terminal(view, host, session.appearance(data).palette())
    }
    pub(super) fn ai_terminals(&self, cx: &App) -> Vec<crate::ai::chat::TerminalChoice> {
        self.terminals
            .iter()
            .filter(|tab| tab.workspace == self.data.selected_workspace)
            .flat_map(|tab| tab.tree.sessions())
            .filter(|session| session.replay.is_none())
            .filter_map(|session| {
                let TabContent::Terminal(view) = &session.content else {
                    return None;
                };
                let endpoint = session
                    .ssh
                    .as_ref()
                    .map(|ssh| format!("{}@{}:{}", ssh.username, ssh.host, ssh.port))
                    .or_else(|| {
                        view.read(cx)
                            .telnet_options()
                            .map(|t| format!("{}:{}", t.host, t.port))
                    });
                Some(crate::ai::chat::TerminalChoice {
                    id: format!("t{}", session.id),
                    label: session.title.clone(),
                    endpoint,
                    source: Self::terminal_ai_source(session, &self.data),
                })
            })
            .collect()
    }
    pub(super) fn workspace_overview_visible(&self) -> bool {
        self.page == Page::Sessions
            && self.data.general.workspace_enabled
            && (self.overview || self.active_terminal().is_none())
    }
    pub(super) fn workspace_assistant_scope(&self) -> bool {
        self.page != Page::Sessions
            || self.workspace_overview_visible()
            || self
                .terminals
                .iter()
                .any(|tab| Some(tab.id) == self.active_terminal() && tab.show_sftp)
    }
    pub(super) fn assistant_available(&self) -> bool {
        // Keep the same assistant visible while a tab is connecting, too.
        self.workspace_assistant_scope() || self.active_terminal().is_some()
    }
    pub(super) fn assistant_open(&self) -> bool {
        self.assistant_available()
            && self
                .workspace_assistants
                .get(&self.data.selected_workspace)
                .is_some_and(|state| state.open)
    }
    pub(super) fn terminal_assistant_docked(&self) -> bool {
        !self.assistant_layout.floating()
            && !self.workspace_assistant_scope()
            && self.assistant_open()
    }
    pub(super) fn close_docked_assistant(&mut self) {
        if self.terminal_assistant_docked()
            && let Some(state) = self
                .workspace_assistants
                .get_mut(&self.data.selected_workspace)
        {
            state.open = false;
        }
    }
    pub(super) fn assistant_accent(&self) -> Rgba {
        if self.workspace_assistant_scope() {
            Palette::new(self.data.dark).accent
        } else {
            self.terminals
                .iter()
                .find(|tab| Some(tab.id) == self.active_terminal())
                .map(|tab| rgb(tab.active().appearance(&self.data).palette().accent))
                .unwrap_or(Palette::new(self.data.dark).accent)
        }
    }
    pub(super) fn toggle_assistant_from_shortcut(
        &mut self,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        self.toggle_assistant(window, cx);
        if self.assistant_open() {
            self.ensure_workspace_chat(window, cx);
            if let Some(chat) = self.visible_chat() {
                chat.read(cx).input_focus_handle(cx).focus(window, cx);
            }
        }
    }

    pub(super) fn toggle_assistant(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if !self.assistant_available() {
            return;
        }
        let state = self
            .workspace_assistants
            .entry(self.data.selected_workspace)
            .or_default();
        state.open = !state.open;
        let closed = !state.open;
        self.workspace_assistant_drag = None;
        if !self.workspace_assistant_scope() {
            self.refresh_terminal_files(window, cx);
            if closed
                && let Some(tab) = self
                    .terminals
                    .iter()
                    .find(|tab| Some(tab.id) == self.active_terminal())
            {
                tab.focus(window, cx);
            }
        }
        cx.notify();
    }
    // The workspace owns the live chat even when its panel is hidden. Derive
    // ownership from the current session so no stale lock survives a new chat.
    fn other_conversation_owner(&self, from: Id, uuid: &str, cx: &App) -> Option<&Workspace> {
        self.data.workspaces.iter().find(|workspace| {
            workspace.id != from
                && self
                    .workspace_assistants
                    .get(&workspace.id)
                    .and_then(|state| state.chat.as_ref())
                    .is_some_and(|chat| chat.read(cx).owns_conversation(uuid))
        })
    }

    fn ensure_workspace_chat(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let id = self.data.selected_workspace;
        if !self
            .workspace_assistants
            .get(&id)
            .is_some_and(|state| state.open && state.chat.is_none())
        {
            return;
        }
        let source = if self.workspace_assistant_scope() {
            Source::workspace(self.data.dark)
        } else {
            let Some(tab) = self
                .terminals
                .iter()
                .find(|tab| Some(tab.id) == self.active_terminal())
            else {
                return;
            };
            Self::terminal_ai_source(tab.active(), &self.data)
        };
        let state = self.workspace_assistants.entry(id).or_default();
        let service = self.store.ai_providers().map_err(|error| error.to_string());
        state.workspace_actions = Some(Self::workspace_requests(id, None, window, cx));
        let app = cx.weak_entity();
        let owner: crate::ai::chat::HistoryOwner = Box::new(move |uuid, cx| {
            let app = app.upgrade()?;
            app.read(cx)
                .other_conversation_owner(id, uuid, cx)
                .map(|workspace| workspace.name.clone())
        });
        let view = cx.new(|cx| Chat::new(service, source, self.data.ai.clone(), owner, window, cx));
        let events = cx.subscribe_in(
            &view,
            window,
            |this, _, _: &crate::ai::chat::Configure, window, cx| {
                this.open_settings_at(Some(crate::settings::Page::Ai), window, cx);
            },
        );
        state._toolbar = Some(Chat::observe_toolbar(&view, cx));
        let jump = cx.subscribe_in(
            &view,
            window,
            move |this, _, event: &crate::ai::chat::ShowConversation, window, cx| {
                if this.data.selected_workspace != id {
                    return;
                }
                let Some(target) = this
                    .other_conversation_owner(id, &event.0, cx)
                    .map(|workspace| workspace.id)
                else {
                    return;
                };
                this.select_workspace(target, window, cx);
                if this.data.selected_workspace == target
                    && let Some(state) = this.workspace_assistants.get_mut(&target)
                    && let Some(chat) = &state.chat
                {
                    state.open = true;
                    chat.update(cx, |chat, cx| chat.reveal_conversation(cx));
                    cx.notify();
                }
            },
        );
        state.chat = Some(view);
        state._events = vec![events, jump];
    }

    pub(super) fn terminal_title_menu(
        id: u64,
        palette: Palette,
        cx: &Context<Self>,
    ) -> impl Fn(Menu, &mut Window, &mut Context<MenuState>) -> Menu + 'static {
        let owner = cx.weak_entity();
        move |_, _, cx| Self::session_ai_menu(&owner, id, cx).palette(palette)
    }

    pub(super) fn session_ai_menu(owner: &WeakEntity<Self>, session: u64, cx: &App) -> Menu {
        let Some(app) = owner.upgrade() else {
            return Menu::default();
        };
        let this = app.read(cx);
        let available = this.session(session).is_some_and(|s| {
            matches!(&s.content, TabContent::Terminal(view) if view.read(cx).ai_target_available())
        });
        let id = format!("t{session}");
        let chat = this.visible_chat().map(|chat| chat.read(cx));
        let workspace = this.data.selected_workspace;
        let scope = this.workspace_assistant_scope();
        let tab = this.active_terminal();
        let key = id.clone();
        let owner = owner.clone();
        terminal_menu(chat, &id, available, move |action, window, cx| {
            let _ = owner.update(cx, |this, cx| {
                if this.data.selected_workspace != workspace
                    || this.workspace_assistant_scope() != scope
                    || (!scope && this.active_terminal() != tab)
                    || this.session(session).is_none()
                {
                    return;
                }
                if !this.assistant_open() && action == TerminalAction::Connect {
                    this.toggle_assistant(window, cx);
                    this.ensure_workspace_chat(window, cx);
                }
                if let Some(chat) = this.visible_chat() {
                    let choices = this.ai_terminals(cx);
                    chat.update(cx, |chat, cx| {
                        chat.set_terminals(&choices, cx);
                        chat.terminal_action(&key, action, cx);
                    });
                }
            });
        })
    }

    /// Render phase only: advancing a transition can request an animation frame.
    pub(super) fn refresh_workspace_assistants(
        &mut self,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        self.load_assistant_layout(cx);
        let ids: BTreeSet<_> = self
            .data
            .workspaces
            .iter()
            .map(|workspace| workspace.id)
            .collect();
        self.workspace_assistants.retain(|id, _| ids.contains(id));
        self.ensure_workspace_chat(window, cx);
        let workspace_page = self.workspace_assistant_scope();
        let active =
            window.is_window_active() && !crate::components::overlay::is_modal_open(window, cx);
        if !workspace_page || !active {
            self.workspace_assistant_drag = None;
        }
        let visible = self.assistant_open();
        let floating = self.assistant_layout.floating();
        let animating_out = floating
            && !visible
            && self
                .workspace_assistants
                .get(&self.data.selected_workspace)
                .is_some_and(|state| state.amount > 0.);
        let terminal = if (visible || animating_out) && !workspace_page {
            self.assistant_terminal_context(window, cx)
        } else {
            None
        };
        let now = Instant::now();
        let reduced = cx.reduce_motion();
        self.assistant_layout.advance(now, reduced);
        if self.assistant_layout.switching() {
            window.request_animation_frame();
        }
        let choices = visible.then(|| self.ai_terminals(cx));
        let files = self.assistant_files().is_some();
        for (id, state) in &mut self.workspace_assistants {
            let selected = *id == self.data.selected_workspace;
            let (amount, moving) = state.motion.set(
                if state.open { 1. } else { 0. },
                now,
                Duration::from_millis(if floating { 260 } else { 180 }),
                reduced,
            );
            state.amount = amount;
            if moving && selected && window.is_window_active() {
                window.request_animation_frame();
            }
            if let Some(chat) = &state.chat {
                let show = selected && visible;
                chat.update(cx, |chat, cx| {
                    if show {
                        if let Some(choices) = &choices {
                            chat.set_terminals(choices, cx);
                        }
                        chat.sftp_available = files;
                        chat.actions = match &terminal {
                            Some((_, actions)) => Some(actions.clone()),
                            None => state.workspace_actions.clone(),
                        };
                    }
                    let source = if selected && (visible || animating_out) {
                        terminal.as_ref().map(|(source, _)| source.clone())
                    } else {
                        None
                    };
                    chat.sync(
                        show && active,
                        &self.data.ai,
                        source.unwrap_or_else(|| Source::workspace(self.data.dark)),
                        window,
                        cx,
                    )
                });
            }
        }
    }
    pub(super) fn workspace_assistant_inset(&self, window: &Window) -> f32 {
        if !self.workspace_assistant_scope() {
            return 0.;
        }
        let Some(state) = self.workspace_assistants.get(&self.data.selected_workspace) else {
            return 0.;
        };
        let geometry = geometry(f32::from(window.viewport_size().width), state.width);
        if geometry.separate && self.editor.is_none() && !self.child_drawer_open {
            geometry.width * state.amount * (1. - self.assistant_layout.fraction())
        } else {
            0.
        }
    }
    pub(super) fn workspace_with_assistant(
        &self,
        available: f32,
        body: AnyElement,
        window: &Window,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        if self.assistant_layout.floating() || self.assistant_layout.switching() {
            return self.floating_assistant(body, available, window, cx);
        }
        if !self.workspace_assistant_scope() {
            return body;
        }
        let Some(state) = self
            .workspace_assistants
            .get(&self.data.selected_workspace)
            .filter(|state| state.open || state.amount > 0.)
        else {
            return body;
        };
        let Some(chat) = state.chat.clone() else {
            return body;
        };
        let p = Palette::new(self.data.dark);
        let geometry = geometry(f32::from(window.viewport_size().width), state.width);
        let id = self.data.selected_workspace;
        let width = geometry.width;
        let dragging = self
            .workspace_assistant_drag
            .is_some_and(|(workspace, _, _)| workspace == id);
        let owner = cx.weak_entity();
        div()
            .flex_1()
            .h_full()
            .min_w_0()
            .min_h_0()
            .relative()
            .overflow_hidden()
            .child(
                div()
                    .absolute()
                    .left_0()
                    .top_0()
                    .bottom_0()
                    .right(px(self.workspace_assistant_inset(window)))
                    .flex()
                    .min_w_0()
                    .min_h_0()
                    .child(body),
            )
            .child(
                div()
                    .id("workspace-ai-panel")
                    .absolute()
                    .top_0()
                    .bottom_0()
                    .right(px(-width * (1. - state.amount)))
                    .w(px(width))
                    .flex()
                    .min_h_0()
                    .bg(p.surface)
                    .occlude()
                    .border_l_1()
                    .border_color(if dragging { p.accent } else { p.border })
                    .child(
                        div()
                            .id("workspace-ai-divider")
                            .w(px(6.))
                            .h_full()
                            .flex_shrink_0()
                            .cursor(CursorStyle::ResizeLeftRight)
                            .on_mouse_down(
                                MouseButton::Left,
                                cx.listener(move |this, event: &MouseDownEvent, _, cx| {
                                    this.split_drag = None;
                                    this.terminal_tools_drag = None;
                                    this.workspace_assistant_drag =
                                        Some((id, event.position.x, width));
                                    cx.stop_propagation();
                                    cx.notify();
                                }),
                            ),
                    )
                    .child(
                        div()
                            .flex_1()
                            .min_w_0()
                            .min_h_0()
                            .flex()
                            .flex_col()
                            .child(self.assistant_header(&chat, cx))
                            .children(self.ai_draft_banner(id, cx))
                            .child(div().flex_1().min_h_0().child(chat)),
                    ),
            )
            .child(
                canvas(
                    |_, _, _| (),
                    move |_, (), window, _| {
                        // The panel occludes the workspace hitbox when the
                        // pointer moves into it to narrow the panel.
                        let moved = owner.clone();
                        window.on_mouse_event(move |event: &MouseMoveEvent, phase, window, cx| {
                            if phase == DispatchPhase::Capture
                                && let Some(view) = moved.upgrade()
                                && view.read(cx).workspace_assistant_drag.is_some()
                            {
                                view.update(cx, |this, cx| {
                                    this.resize_workspace_assistant(event, window, cx);
                                });
                            }
                        });
                        let released = owner;
                        window.on_mouse_event(move |event: &MouseUpEvent, phase, _, cx| {
                            if phase == DispatchPhase::Capture
                                && event.button == MouseButton::Left
                                && let Some(view) = released.upgrade()
                                && view.read(cx).workspace_assistant_drag.is_some()
                            {
                                view.update(cx, |this, cx| {
                                    this.workspace_assistant_drag = None;
                                    cx.stop_propagation();
                                    cx.notify();
                                });
                            }
                        });
                    },
                )
                .absolute()
                .inset_0(),
            )
            .into_any_element()
    }
    fn resize_workspace_assistant(
        &mut self,
        event: &MouseMoveEvent,
        window: &Window,
        cx: &mut Context<Self>,
    ) {
        let Some((id, start, width)) = self.workspace_assistant_drag else {
            return;
        };
        if event.pressed_button != Some(MouseButton::Left)
            || !self.workspace_assistant_scope()
            || self.data.selected_workspace != id
        {
            self.workspace_assistant_drag = None;
            cx.notify();
            return;
        }
        if let Some(state) = self.workspace_assistants.get_mut(&id) {
            state.width = geometry(
                f32::from(window.viewport_size().width),
                width + f32::from(start - event.position.x),
            )
            .width;
            state.motion.set(1., Instant::now(), Duration::ZERO, true);
            state.amount = 1.;
            cx.notify();
        }
        cx.stop_propagation();
    }
}

#[cfg(test)]
mod tests {
    use super::geometry;
    #[test]
    fn workspace_ai_overlays_narrow_windows_and_preserves_wide_workspace_space() {
        assert!(!geometry(750., 360.).separate);
        assert_eq!(geometry(750., 360.).width, 360.);
        assert!(!geometry(920., 360.).separate);
        assert!(geometry(1158., 360.).separate);
        assert_eq!(geometry(1158., 900.).width, 540.);
        assert_eq!(geometry(1600., 900.).width, 640.);
        assert_eq!(geometry(300., 360.).width, 42.);
        assert_eq!(geometry(258., 360.).width, 0.);
        assert!(geometry(f32::NAN, f32::NAN).width.is_finite());
    }
    #[test]
    fn assistant_never_covers_the_workspace_list_or_squeezes_a_docked_preview() {
        for viewport in [0., 250., 300., 750., 920., 1158., 1600.] {
            let available = (viewport - crate::workspace::SIDEBAR_WIDTH).max(0.);
            for requested in [-20., 280., 360., 640., 900., f32::NAN, f32::INFINITY] {
                let panel = geometry(viewport, requested);
                assert!(panel.width.is_finite() && panel.width >= 0.);
                assert!(panel.width <= available);
                if panel.separate {
                    assert!(available - panel.width >= 360.);
                }
            }
        }
    }
}
