use super::*;
use crate::ai::chat::{Chat, toolbar};
use crate::recovery::{
    DEFAULT_TOOLS_WIDTH, MAX_TOOLS_WIDTH, MIN_TOOLS_WIDTH, TerminalTool as ToolMode,
    TerminalToolsSnapshot,
};
#[path = "terminal_tool_content.rs"]
mod content;

type RequestSender = async_channel::Sender<crate::ai::history::AppRequest>;

// A pending action must keep the sender of its original terminal even when
// the shared workspace chat is displayed on a different tab.
fn terminal_requests(
    senders: &mut std::collections::BTreeMap<u64, RequestSender>,
    tree: &PaneTree<impl crate::pane_tree::SessionId>,
    create: impl FnOnce(u64) -> RequestSender,
) -> Option<RequestSender> {
    let alive: BTreeSet<_> = tree.sessions().map(|s| s.session_id()).collect();
    senders.retain(|id, _| alive.contains(id));
    let id = tree.active()?.session_id();
    Some(senders.entry(id).or_insert_with(|| create(id)).clone())
}

pub(super) struct ToolsState {
    open: bool,
    requests: std::collections::BTreeMap<u64, RequestSender>,
    width: f32,
    mode: ToolMode,
    pub(super) snippet_search: Option<Entity<InputState>>,
    pub(super) snippet_scroll: ScrollHandle,
    pub(super) snippet_sort: crate::management::SortOrder,
    pub(super) snippet_editor: Option<super::snippets::InlineSnippet>,
    _snippet_events: Option<Subscription>,
    history_search: Option<Entity<InputState>>,
    theme_search: Option<Entity<InputState>>,
    fonts: Option<content::FontControls>,
    history_scroll: UniformListScrollHandle,
    theme_scroll: UniformListScrollHandle,
    _tool_events: Vec<Subscription>,
    system: Option<(u64, Entity<crate::system_info::SystemTool>)>,
}
impl Default for ToolsState {
    fn default() -> Self {
        Self {
            open: false,
            requests: Default::default(),
            width: DEFAULT_TOOLS_WIDTH,
            mode: ToolMode::Sftp,
            snippet_search: None,
            snippet_scroll: ScrollHandle::new(),
            snippet_sort: Default::default(),
            snippet_editor: None,
            _snippet_events: None,
            history_search: None,
            theme_search: None,
            fonts: None,
            history_scroll: UniformListScrollHandle::new(),
            theme_scroll: UniformListScrollHandle::new(),
            _tool_events: vec![],
            system: None,
        }
    }
}
impl ToolsState {
    fn displayed_mode(&self, assistant_docked: bool) -> ToolMode {
        if assistant_docked {
            ToolMode::Ai
        } else {
            self.mode
        }
    }
    pub(super) fn history_visible(&self) -> bool {
        self.open && self.mode == ToolMode::History
    }
    pub(super) fn refresh_theme(&self, colors: crate::terminal_appearance::Palette, cx: &mut App) {
        if let Some((_, tool)) = &self.system {
            tool.update(cx, |tool, cx| tool.set_theme(colors, cx));
        }
    }
    pub(super) fn snapshot(&self) -> Option<TerminalToolsSnapshot> {
        (self.open || self.width != DEFAULT_TOOLS_WIDTH || self.mode != ToolMode::Sftp).then_some(
            TerminalToolsSnapshot {
                open: self.open,
                width: self.width,
                mode: self.mode,
            },
        )
    }
    pub(super) fn restore(snapshot: Option<TerminalToolsSnapshot>) -> Self {
        match snapshot {
            Some(snapshot) => Self {
                open: snapshot.open,
                width: snapshot.width,
                mode: snapshot.mode,
                ..Default::default()
            },
            None => Self::default(),
        }
    }
}
fn tools_visible(open: bool, sftp_page: bool) -> bool {
    open && !sftp_page
}

impl Nauterm {
    pub(super) fn file_pages_active(&self, window: &Window) -> bool {
        window.is_window_active() && self.file_pages_visible()
    }
    pub(super) fn file_pages_visible(&self) -> bool {
        self.quick_connect.is_none()
            && self.rename_workspace.is_none()
            && self.close_pending.is_none()
            && self.recovery_pending.is_none()
    }
    fn set_terminal_tool(
        &mut self,
        tab_id: u64,
        mode: ToolMode,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        if mode == ToolMode::Ai {
            if !self.assistant_layout.floating() && !self.terminal_assistant_docked() {
                self.toggle_assistant(window, cx);
            }
            return;
        }
        if mode == ToolMode::Themes {
            self.refresh_theme_catalog(cx);
        }
        self.close_docked_assistant();
        if let Some(tab) = self.terminals.iter_mut().find(|tab| tab.id == tab_id) {
            tab.tools.open = true;
            tab.tools.mode = mode;
        }
        self.prepare_terminal_tools(tab_id, window, cx);
        self.refresh_terminal_files(window, cx);
        cx.notify();
    }
    fn prepare_terminal_tools(&mut self, tab_id: u64, window: &mut Window, cx: &mut Context<Self>) {
        let Some(tab) = self.terminals.iter_mut().find(|tab| tab.id == tab_id) else {
            return;
        };
        if tab.tools.mode == ToolMode::Sftp
            && matches!(
                tab.active().restore_target.as_ref(),
                Some(RestoreTarget::Local { .. })
            )
        {
            tab.tools.mode = ToolMode::History;
        }
        Self::init_tool_search(&mut tab.tools, window, cx);
        let initialize_snippets =
            tab.tools.mode == ToolMode::Snippets && tab.tools.snippet_search.is_none();
        if initialize_snippets {
            let input = cx.new(|cx| {
                InputState::new(window, cx).placeholder("workspace.terminalTools.snippets.search")
            });
            let scroll = tab.tools.snippet_scroll.clone();
            let events = cx.subscribe(&input, move |_, _, event: &InputEvent, cx| {
                if matches!(event, InputEvent::Change) {
                    scroll.set_offset(point(px(0.), px(0.)));
                    cx.notify();
                }
            });
            tab.tools.snippet_search = Some(input);
            tab.tools._snippet_events = Some(events);
        }
        // Initialize once, not on every render: an unavailable vault must not
        // turn this into a notify/load loop. The normal Retry action is retained.
        if initialize_snippets {
            self.load_snippets(cx);
        }
    }
    pub(super) fn terminal_tools_open(&self) -> bool {
        self.terminal_assistant_docked()
            || self
                .terminals
                .iter()
                .find(|tab| Some(tab.id) == self.active_terminal())
                .is_some_and(|tab| tools_visible(tab.tools.open, tab.show_sftp))
    }
    pub(super) fn selected_session(&self) -> Option<u64> {
        self.terminals
            .iter()
            .find(|tab| Some(tab.id) == self.active_terminal())
            .map(|tab| tab.active())
            .map(|session| session.id)
    }
    fn ensure_terminal_files(
        &mut self,
        id: u64,
        compact: bool,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let Some(session) = self.session(id) else {
            return;
        };
        if session.replay.is_some() {
            return;
        }
        let host_id = match session.restore_target {
            Some(RestoreTarget::Host { id, .. } | RestoreTarget::MoshHost { id, .. }) => Some(id),
            _ => None,
        };
        let existing = if compact {
            &session.tool_files
        } else {
            &session.files
        };
        if let Some(files) = existing {
            if let (Some(options), TabContent::Terminal(terminal)) =
                (&session.ssh, &session.content)
            {
                let source = crate::directory_follow::Endpoint {
                    host: options.host.clone(),
                    port: options.port,
                    username: options.username.clone(),
                    host_id,
                };
                let terminal = terminal.clone();
                files.update(cx, |files, cx| {
                    files.bind_terminal_metadata(terminal, source, window, cx)
                });
            }
            return;
        }
        let binding = match (&session.ssh, &session.content) {
            (Some(options), TabContent::Terminal(terminal)) => Some(crate::sftp::TerminalBinding {
                terminal: terminal.clone(),
                options: options.for_new_connection(),
                title: session.title.clone(),
                host_id,
                directory: (!compact)
                    .then(|| session.restore_directory.clone())
                    .flatten(),
                compact,
            }),
            _ => None,
        };
        // Session tabs establish their SSH terminal first; only the separate
        // top-level SFTP page connects without a terminal binding.
        let Some(binding) = binding else {
            return;
        };
        let keychain = self.ensure_keychain(cx);
        let vault = keychain.read(cx).vault();
        let files = cx.new(|cx| {
            let files = crate::sftp::Sftp::for_terminal(
                self.data.clone(),
                self.store.paths.known_hosts(),
                vault,
                binding,
                window,
                cx,
            );
            files
                .with_keychain(keychain.downgrade(), cx)
                .with_terminal_navigation(!compact, cx)
        });
        let events = cx.subscribe_in(
            &files,
            window,
            move |this, source, _: &crate::sftp::ShowTerminal, window, cx| {
                let current = this.session(id).and_then(|session| {
                    if compact {
                        session.tool_files.as_ref()
                    } else {
                        session.files.as_ref()
                    }
                });
                if current.is_none_or(|current| current.entity_id() != source.entity_id())
                    || this.selected_session() != Some(id)
                {
                    return;
                }
                let active = this.active_terminal();
                if let Some(tab) = this.terminals.iter_mut().find(|tab| Some(tab.id) == active) {
                    tab.show_sftp = false;
                    tab.active().content.focus(window, cx);
                }
                this.refresh_terminal_files(window, cx);
                cx.notify();
            },
        );
        let status = cx.subscribe(&files, |_, _, _: &crate::sftp::StatusChanged, cx| {
            cx.notify()
        });
        let connected = cx.subscribe(
            &files,
            |this, _, event: &crate::sftp::RemoteConnected, cx| {
                this.detect_sftp_platform(event, cx);
            },
        );
        if let Some(session) = self.session_mut(id) {
            session._file_events.extend([events, status, connected]);
            if compact {
                session.tool_files = Some(files);
            } else {
                session.files = Some(files);
            }
        }
    }
    pub(super) fn refresh_terminal_files(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let docked = self.terminal_assistant_docked();
        let files_visible =
            self.page == Page::Sessions && !self.overview && self.file_pages_visible();
        let visible =
            self.page == Page::Sessions && !self.overview && self.file_pages_active(window);
        let prepare = (visible && !docked)
            .then(|| {
                self.terminals
                    .iter()
                    .find(|tab| {
                        Some(tab.id) == self.active_terminal()
                            && tools_visible(tab.tools.open, tab.show_sftp)
                    })
                    .map(|tab| tab.id)
            })
            .flatten();
        if let Some(tab) = prepare {
            self.prepare_terminal_tools(tab, window, cx);
        }
        let selected = files_visible
            .then(|| {
                self.terminals
                    .iter()
                    .find(|tab| Some(tab.id) == self.active_terminal())
                    .map(|tab| tab.active().id)
            })
            .flatten();
        let tools_open = !docked
            && self.terminal_tools_open()
            && self
                .terminals
                .iter()
                .find(|tab| Some(tab.id) == self.active_terminal())
                .is_some_and(|tab| tab.tools.mode == ToolMode::Sftp);
        let full = self
            .terminals
            .iter()
            .find(|tab| Some(tab.id) == self.active_terminal())
            .is_some_and(TerminalTab::files_visible);
        if let Some(id) = selected.filter(|_| visible) {
            if full {
                self.ensure_terminal_files(id, false, window, cx);
            }
            if tools_open {
                self.ensure_terminal_files(id, true, window, cx);
            }
        }
        let history_session = self.terminals.iter().find_map(|tab| {
            (self.page == Page::Sessions
                && !self.overview
                && Some(tab.id) == self.active_terminal()
                && !tab.show_sftp
                && !docked
                && tab.tools.history_visible())
            .then(|| tab.active().id)
        });
        for session in self.terminals.iter().flat_map(|tab| tab.tree.sessions()) {
            if let TabContent::Terminal(view) = &session.content {
                view.update(cx, |view, cx| {
                    view.set_history_tool_visible(history_session == Some(session.id), cx);
                });
            }
            for (view, active) in [
                (&session.files, selected == Some(session.id) && full),
                (
                    &session.tool_files,
                    selected == Some(session.id) && tools_open,
                ),
            ] {
                if let Some(view) = view {
                    view.update(cx, |view, cx| {
                        view.set_data(self.data.clone(), cx);
                        view.set_visible(active, window, cx);
                    });
                }
            }
        }
        self.refresh_system_tools(visible && !docked, cx);
        self.refresh_terminal_fonts(visible && !docked, window, cx);
    }
    pub(super) fn assistant_terminal_context(
        &mut self,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Option<(crate::ai::chat::Source, RequestSender)> {
        let selected = self.active_terminal()?;
        let tab = self.terminals.iter_mut().find(|tab| tab.id == selected)?;
        let source = Self::terminal_ai_source(tab.active(), &self.data);
        let actions = terminal_requests(&mut tab.tools.requests, &tab.tree, |id| {
            Self::workspace_requests(tab.workspace, Some(id), window, cx)
        })?;
        Some((source, actions))
    }
    fn refresh_system_tools(&mut self, visible: bool, cx: &mut Context<Self>) {
        let selected = self.active_terminal();
        for tab in self.terminals.iter_mut() {
            let show = visible
                && selected == Some(tab.id)
                && tools_visible(tab.tools.open, tab.show_sftp)
                && tab.tools.mode == ToolMode::SystemInfo;
            if tab
                .tools
                .system
                .as_ref()
                .is_some_and(|(id, _)| *id != tab.active().id)
            {
                tab.tools.system = None;
            }
            let source = match (&tab.active().content, &tab.active().ssh) {
                (TabContent::Terminal(terminal), Some(options))
                    if terminal.read(cx).phase() == crate::connection_state::Phase::Completing =>
                {
                    Some((terminal.clone(), options))
                }
                _ => None,
            };
            let active = show && source.is_some();
            let colors = tab.active().appearance(&self.data).palette();
            if active
                && let Some((terminal, options)) = source
                && tab
                    .tools
                    .system
                    .as_ref()
                    .is_none_or(|(_, tool)| !tool.read(cx).belongs_to(&terminal))
            {
                let options = options.for_new_connection();
                tab.tools.system = Some((
                    tab.active().id,
                    cx.new(|_| crate::system_info::SystemTool::new(&terminal, options, colors)),
                ));
            }
            if let Some((_, tool)) = &tab.tools.system {
                tool.update(cx, |tool, cx| tool.sync(active, colors, cx));
            }
        }
    }
    pub(super) fn toggle_terminal_sftp(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let selected = self.active_terminal();
        let Some(tab) = self
            .terminals
            .iter_mut()
            .find(|tab| Some(tab.id) == selected)
        else {
            return;
        };
        if !tab.show_sftp && tab.active().ssh.is_none() {
            return;
        }
        tab.show_sftp = !tab.show_sftp;
        self.terminal_tools_drag = None;
        let full = tab.files_visible();
        let id = tab.active().id;
        self.refresh_terminal_files(window, cx);
        if let Some(session) = self.session(id) {
            if full {
                if let Some(files) = &session.files {
                    files.update(cx, |view, cx| view.focus(window, cx));
                }
            } else {
                session.content.focus(window, cx);
            }
        }
        cx.notify();
    }
    pub(super) fn toggle_terminal_tools(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let selected = self.active_terminal();
        let docked = self.terminal_assistant_docked();
        let Some(tab) = self
            .terminals
            .iter_mut()
            .find(|tab| Some(tab.id) == selected)
        else {
            return;
        };
        if tab.show_sftp || tab.active().replay.is_some() {
            return;
        }
        tab.tools.open = !docked && !tab.tools.open;
        let open = tab.tools.open;
        self.close_docked_assistant();
        self.refresh_terminal_files(window, cx);
        if !open
            && let Some(tab) = self
                .terminals
                .iter()
                .find(|tab| Some(tab.id) == self.active_terminal())
        {
            tab.focus(window, cx);
        }
        cx.notify();
    }
    fn terminal_tool_modes(
        &self,
        tab: &TerminalTab,
        current: ToolMode,
        width: f32,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let p = Palette::terminal(tab.active().appearance(&self.data).palette());
        let tab_id = tab.id;
        let no_ssh = tab.active().ssh.is_none();
        let modes = tool_modes(self.assistant_layout.floating());
        let visible = visible_tool_count(width, current == ToolMode::Ai).min(modes.len());
        let mut strip = div()
            .id("terminal-tool-mode-strip")
            .flex_1()
            .min_w_0()
            .flex()
            .items_center()
            .gap(px(toolbar::GAP));
        for (mode, id, title, icon) in modes.iter().take(visible).cloned() {
            let button = toolbar::button(id, p)
                .icon(icon)
                .bg(if current == mode { p.control } else { rgba(0) })
                .text_color(if current == mode { p.accent } else { p.muted })
                .on_click(cx.listener(move |this, _, window, cx| {
                    this.set_terminal_tool(tab_id, mode, window, cx)
                }));
            strip = strip.child(toolbar::action(
                button,
                title,
                mode == ToolMode::Sftp && no_ssh,
            ));
        }
        if visible == modes.len() {
            return strip;
        }
        let owner = cx.weak_entity();
        strip.child(
            toolbar::button("terminal-tools-more", p)
                .icon(IconName::Ellipsis)
                .tooltip("workspace.terminalTools.more")
                .dropdown_menu(move |menu, _, _| {
                    let mut menu = menu.palette(p).width(220.);
                    for (mode, _, title, icon) in modes.iter().skip(visible).cloned() {
                        let owner = owner.clone();
                        menu = menu.item(
                            MenuItem::localized(title)
                                .icon(icon)
                                .disabled(mode == ToolMode::Sftp && no_ssh)
                                .on_click(move |_, window, cx| {
                                    let _ = owner.update(cx, |this, cx| {
                                        this.set_terminal_tool(tab_id, mode, window, cx)
                                    });
                                }),
                        );
                    }
                    menu
                }),
        )
    }
    pub(super) fn terminal_area(
        &self,
        tab: &TerminalTab,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let p = Palette::terminal(tab.active().appearance(&self.data).palette());
        let session = tab.active();
        let full = tab.files_visible();
        let main = if full {
            session
                .files
                .as_ref()
                .map(|files| files.clone().into_any_element())
                .unwrap_or_else(|| {
                    session.content.element(
                        session
                            .replay
                            .as_ref()
                            .map(|_| session.appearance(&self.data).palette()),
                    )
                })
        } else {
            self.terminal_tab_element(tab, cx)
        };
        let docked = self.terminal_assistant_docked() && Some(tab.id) == self.active_terminal();
        // During the handoff the overlay owns the only chat view.
        let switching = self.assistant_layout.switching()
            && !self.workspace_assistant_scope()
            && Some(tab.id) == self.active_terminal()
            && self.assistant_open();
        let mode = tab.tools.displayed_mode(docked && !switching);
        let viewport = f32::from(window.viewport_size().width);
        let tool_width = panel_width(tab.tools.width, viewport);
        let width = if docked || switching {
            let dock = panel_width(self.workspace_assistants[&tab.workspace].width, viewport);
            if switching && tab.tools.open {
                dock + (tool_width - dock) * self.assistant_layout.fraction()
            } else {
                dock
            }
        } else {
            tool_width
        };
        let open = tools_visible(docked || tab.tools.open, tab.show_sftp);
        let amount = crate::components::panel::width_transition(
            ("terminal-tools-motion", tab.id),
            f32::from(open),
            0.,
            if open {
                crate::components::panel::ENTER
            } else {
                crate::components::panel::EXIT
            },
            window,
            cx,
        );
        div()
            .size_full()
            .min_w_0()
            .min_h_0()
            .bg(p.background)
            .flex()
            .child(div().flex_1().min_w_0().min_h_0().child(main))
            .when(switching || open || amount > 0., |view| {
                if switching && !tab.tools.open {
                    let inset = (width + 8.) * (1. - self.assistant_layout.fraction());
                    return view.child(div().w(px(inset)).flex_shrink_0());
                }
                let tab_id = tab.id;
                let panel = div().size_full().flex().child(
                    div()
                        .id("terminal-tools-divider")
                        .w(px(8.))
                        .h_full()
                        .flex_shrink_0()
                        .cursor(CursorStyle::ResizeLeftRight)
                        .bg(p.background)
                        .on_mouse_down(
                            MouseButton::Left,
                            cx.listener(move |this, event: &MouseDownEvent, _, cx| {
                                this.terminal_tools_drag = Some((tab_id, event.position.x));
                                cx.notify();
                                cx.stop_propagation();
                            }),
                        ),
                )
                .child(
                    div()
                        .id("terminal-sftp-tools")
                        .role(Role::Group)
                        .aria_label(crate::localization::text(cx, "workspace.label.terminalTools"))
                        .w(px(width))
                        .h_full()
                        .py(px(8.))
                        .pr(px(TOOLS_INSET))
                        .flex_shrink_0()
                        .min_h_0()
                        .flex()
                        .flex_col()
                        // The backing/insets match the terminal; only the
                        // rounded panel itself uses the synthesized surface.
                        .bg(p.background)
                        .child(
                            div()
                                .size_full()
                                .min_h_0()
                                .flex()
                                .flex_col()
                                .rounded(px(12.))
                                .border(px(TOOLS_BORDER))
                                .border_color(if self.terminal_tools_drag.is_some_and(|(id, _)| id == tab_id) { p.accent } else { rgba(0) })
                                .overflow_hidden()
                                .bg(p.sidebar)
                                .child(
                                    div()
                                        .h(px(44.))
                                        .flex_shrink_0()
                                        .px(px(TOOLBAR_PADDING))
                                        .flex()
                                        .items_center()
                                        .child(self.terminal_tool_modes(tab, mode, width, cx))
                                        .when(mode == ToolMode::Ai, |bar| {
                                            bar.child(div().w(px(toolbar::GROUP_GAP)).flex_shrink_0())
                                                .children(self.visible_chat().map(|chat| Chat::toolbar_actions(chat, cx)))
                                                .child(self.assistant_panel_actions(p, cx))
                                        }),
                                )
                                .child(
                                    div().flex_1().min_h_0().pb(px(if mode == ToolMode::Ai || (mode == ToolMode::Snippets && tab.tools.snippet_editor.is_some()) { 0. } else { 10. })).child(match mode {
                                        ToolMode::Ai => self.visible_chat().map(|chat| chat.clone().into_any_element()).unwrap_or_else(|| div().p(px(20.)).text_color(p.muted).child(crate::localization::text(cx, "workspace.terminalTools.ai.waiting.description")).into_any_element()),
                                        ToolMode::Snippets => self.snippet_library(tab, tools_content_width(width), cx),
                                        ToolMode::History => self.history_tool(tab, cx),
                                        ToolMode::Themes => self.themes_tool(tab, width, cx),
                                        ToolMode::SystemInfo => tab.tools.system.as_ref().map(|(_, tool)| tool.clone().into_any_element()).unwrap_or_else(|| {
                                            div().size_full().p(px(20.)).flex().flex_col().items_center().justify_center().gap(px(8.))
                                                .child(icon(IconName::Activity)).child(crate::localization::text(cx, "workspace.label.noSshSession"))
                                                .child(div().text_color(p.muted).text_center().child(crate::localization::text(cx, "workspace.systemInfo.connectFirst")))
                                                .into_any_element()
                                        }),
                                        ToolMode::Sftp => session
                                            .tool_files
                                            .as_ref()
                                            .map(|files| files.clone().into_any_element())
                                            .unwrap_or_else(|| {
                                                div()
                                            .size_full()
                                            .flex()
                                            .flex_col()
                                            .items_center()
                                            .justify_center()
                                            .gap(px(8.))
                                            .p(px(20.))
                                            .child(icon(IconName::Folder))
                                            .child(crate::localization::text(cx, "workspace.label.noSshSession"))
                                            .child(div().text_color(p.muted).text_center().child(
                                                crate::localization::text(cx, "workspace.terminalTools.sftp.noSession.description"),
                                            ))
                                            .into_any_element()
                                            }),
                                    }),
                                ),
                        ),
                );
                view.child(crate::components::panel::slide(("terminal-tools-slide", tab.id), width + 8., amount, open, panel))
            })
            .into_any_element()
    }
    pub(super) fn resize_terminal_tools(
        &mut self,
        event: &MouseMoveEvent,
        window: &Window,
        cx: &mut Context<Self>,
    ) {
        if event.pressed_button != Some(MouseButton::Left) {
            if self.terminal_tools_drag.take().is_some() {
                cx.notify();
            }
            return;
        }
        let docked = self.terminal_assistant_docked();
        if let Some((id, previous)) = self.terminal_tools_drag
            && let Some(tab) = self
                .terminals
                .iter_mut()
                .find(|tab| tab.id == id && (docked || tab.tools.open))
        {
            self.terminal_tools_drag = Some((id, event.position.x));
            let width = if docked {
                &mut self
                    .workspace_assistants
                    .entry(tab.workspace)
                    .or_default()
                    .width
            } else {
                &mut tab.tools.width
            };
            *width = panel_width(
                *width + f32::from(previous - event.position.x),
                f32::from(window.viewport_size().width),
            );
            cx.notify();
            cx.stop_propagation();
        } else {
            self.terminal_tools_drag = None;
        }
    }
}
pub(super) const TOOLS_INSET: f32 = 8.;
const TOOLS_BORDER: f32 = 1.;
const TOOLBAR_PADDING: f32 = 8.;
const TOOL_MODES: [(ToolMode, &str, &str, IconName); 6] = [
    (
        ToolMode::Ai,
        "terminal-tools-ai",
        "common.label.aiAssistant",
        IconName::Sparkles,
    ),
    (
        ToolMode::Sftp,
        "terminal-tools-sftp-mode",
        "workspace.terminalTools.mode.sftp",
        IconName::Folder,
    ),
    (
        ToolMode::SystemInfo,
        "terminal-tools-system",
        "workspace.terminalTools.mode.systemInfo",
        IconName::Activity,
    ),
    (
        ToolMode::Snippets,
        "terminal-tools-snippets-mode",
        "workspace.terminalTools.mode.snippets",
        IconName::Code,
    ),
    (
        ToolMode::History,
        "terminal-tools-history",
        "workspace.terminalTools.mode.shellHistory",
        IconName::Clock,
    ),
    (
        ToolMode::Themes,
        "terminal-tools-themes",
        "workspace.terminalTools.mode.settings",
        IconName::Palette,
    ),
];

fn tool_modes(floating: bool) -> &'static [(ToolMode, &'static str, &'static str, IconName)] {
    &TOOL_MODES[usize::from(floating)..]
}

fn tools_content_width(width: f32) -> f32 {
    width - TOOLS_INSET - 2. * TOOLS_BORDER
}

// Use the panel's final width throughout the slide animation. Only the tool
// strip collapses, so the conversation and placement controls stay put.
fn visible_tool_count(width: f32, assistant: bool) -> usize {
    let mut available = tools_content_width(width) - 2. * TOOLBAR_PADDING;
    if assistant {
        available -= toolbar::GROUP_GAP + toolbar::PAIR_WIDTH + toolbar::PANEL_ACTIONS_WIDTH;
    }
    let slots = ((available + toolbar::GAP) / (toolbar::BUTTON + toolbar::GAP)) as usize;
    if slots >= TOOL_MODES.len() {
        TOOL_MODES.len()
    } else {
        slots.saturating_sub(1) // Reserve the last slot for the menu.
    }
}

pub(super) fn panel_width(requested: f32, viewport: f32) -> f32 {
    let maximum = (viewport - 480.).clamp(MIN_TOOLS_WIDTH, MAX_TOOLS_WIDTH);
    requested.clamp(maximum.min(280.), maximum)
}
#[cfg(test)]
mod tests {
    #[test]
    fn floating_assistant_is_absent_from_terminal_strip_and_overflow() {
        use super::*;
        let docked = tool_modes(false);
        let floating = tool_modes(true);
        assert_eq!(docked[0].0, ToolMode::Ai);
        assert_eq!(floating.len() + 1, docked.len());
        assert!(floating.iter().all(|item| item.0 != ToolMode::Ai));
        assert!(floating.iter().zip(&docked[1..]).all(|(a, b)| a.0 == b.0));
    }

    #[test]
    fn assistant_toolbar_reserves_both_action_groups_and_the_overflow_trigger() {
        use super::*;
        assert_eq!(TOOL_MODES[0].0, ToolMode::Ai);
        for (width, direct) in [(240., 2), (280., 3), (300., 4), (320., 6), (360., 6)] {
            assert_eq!(visible_tool_count(width, true), direct);
            assert_eq!(visible_tool_count(width, false), TOOL_MODES.len());
        }
        for width in MIN_TOOLS_WIDTH as usize..=MAX_TOOLS_WIDTH as usize {
            let count = visible_tool_count(width as f32, true);
            let slots = count + usize::from(count < TOOL_MODES.len());
            let tools = slots as f32 * (toolbar::BUTTON + toolbar::GAP) - toolbar::GAP;
            let actions = toolbar::PAIR_WIDTH + toolbar::PANEL_ACTIONS_WIDTH;
            assert!(
                tools + toolbar::GROUP_GAP + actions
                    <= tools_content_width(width as f32) - 2. * TOOLBAR_PADDING
            );
        }
    }

    #[test]
    fn terminal_and_conversation_actions_have_distinct_translated_labels() {
        use crate::localization::{Language, text_for};
        for language in [Language::English, Language::Chinese] {
            let mut labels = std::collections::HashSet::new();
            let tools = super::TOOL_MODES.into_iter().map(|(_, _, title, _)| title);
            for key in tools.chain([
                "workspace.terminalTools.more",
                "workspace.label.conversationHistory",
                "workspace.label.backToConversation",
                "workspace.label.refreshHistory",
                "common.label.newConversation",
                "ai.action.floatPanel",
                "ai.action.dockPanel",
                "ai.action.minimizePanel",
            ]) {
                let label = text_for(language, key);
                assert_ne!(label, key);
                assert!(labels.insert(label), "duplicate label for {key}");
            }
        }
    }

    #[test]
    fn switching_inner_tabs_and_splits_preserves_each_request_origin() {
        use crate::pane_tree::{PaneTree, SessionId, SplitAxis};
        #[derive(Debug)]
        struct Terminal(u64);
        impl SessionId for Terminal {
            fn session_id(&self) -> u64 {
                self.0
            }
        }
        let mut senders = std::collections::BTreeMap::new();
        let mut tree = PaneTree::new(1, Terminal(10));
        let create = |_| async_channel::bounded(1).0;
        let first = super::terminal_requests(&mut senders, &tree, create).unwrap();
        tree.insert_session(1, Terminal(11)).unwrap();
        let inner = super::terminal_requests(&mut senders, &tree, create).unwrap();
        assert!(!inner.same_channel(&first));
        tree.insert_split(1, 2, Terminal(12), SplitAxis::Horizontal, 3)
            .unwrap();
        let split = super::terminal_requests(&mut senders, &tree, create).unwrap();
        assert!(!split.same_channel(&inner));
        tree.select_session(10);
        let original = super::terminal_requests(&mut senders, &tree, |_| {
            panic!("recreated pending request route")
        })
        .unwrap();
        assert!(original.same_channel(&first));
        tree.remove_session(10);
        assert!(super::terminal_requests(&mut senders, &tree, create).is_some());
        assert!(!senders.contains_key(&10));
        assert!(senders[&11].same_channel(&inner));
        assert!(senders[&12].same_channel(&split));
    }

    #[test]
    fn floating_chat_and_terminal_tools_have_independent_visibility() {
        use super::{ToolMode, ToolsState};
        let mut tools = ToolsState {
            open: true,
            mode: ToolMode::History,
            ..Default::default()
        };
        assert!(tools.displayed_mode(true) == ToolMode::Ai);
        assert!(tools.displayed_mode(false) == ToolMode::History);
        assert!(tools.history_visible());
        tools.mode = ToolMode::Snippets;
        tools.open = false;
        assert!(tools.displayed_mode(true) == ToolMode::Ai);
        assert!(tools.displayed_mode(false) == ToolMode::Snippets);
        assert!(!tools.open);
    }

    #[test]
    fn sftp_page_never_opens_a_second_sftp_panel() {
        assert!(!super::tools_visible(true, true));
        assert!(!super::tools_visible(false, true));
        assert!(super::tools_visible(true, false));
        assert!(!super::tools_visible(false, false));
    }
    #[test]
    fn tool_visibility_and_width_belong_to_each_terminal_tab() {
        let first = super::ToolsState {
            open: true,
            width: 510.,
            ..Default::default()
        };
        let second = super::ToolsState::default();
        assert!(first.open);
        assert_eq!(first.width, 510.);
        assert!(!second.open);
        assert_eq!(second.width, 350.);
    }
    #[test]
    fn saved_tools_restore_structure_without_search_or_editor_state() {
        let state = super::ToolsState {
            open: true,
            width: 510.,
            mode: super::ToolMode::Themes,
            ..Default::default()
        };
        let restored = super::ToolsState::restore(state.snapshot());
        assert_eq!(restored.snapshot(), state.snapshot());
        assert!(restored.history_search.is_none());
        assert!(restored.theme_search.is_none());
        assert!(restored.snippet_search.is_none());
        assert!(restored.snippet_editor.is_none());
        assert!(restored.system.is_none());
        assert!(super::ToolsState::restore(None).snapshot().is_none());
    }
    #[test]
    fn tool_panel_width_preserves_reference_terminal_space_and_limits() {
        assert_eq!(super::panel_width(390., 1180.), 390.);
        assert_eq!(super::panel_width(390., 750.), 270.);
        assert_eq!(super::panel_width(1000., 1920.), 640.);
        assert_eq!(super::panel_width(0., 1180.), 280.);
    }
}
