use super::*;
use crate::serial::{
    Config,
    form::{Connection as SerialForm, Event},
};
use anyhow::Context as _;

impl Nauterm {
    pub(super) fn open_serial_setup(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let workspace = self.data.selected_workspace;
        let core = match self.core.clone().map(Ok).unwrap_or_else(Core::discover) {
            Ok(core) => core,
            Err(error) => {
                self.notice = Some(error.to_string());
                cx.notify();
                return;
            }
        };
        let title = crate::localization::text(cx, "common.label.serial").to_string();
        let id = self.push_serial_tab(workspace, title.clone(), None);
        let form = cx.new(|cx| {
            SerialForm::new(Some(core.clone()), window, cx).allow_save(self.resources_ready())
        });
        let connection = cx.new(|cx| {
            Connection::new_serial_setup(
                core.clone(),
                form.clone(),
                crate::connection::TerminalPresentation {
                    title,
                    dark: self.data.dark,
                    palette: self.data.terminal.palette(),
                    recording: None,
                },
                window,
                cx,
            )
        });
        self.core = Some(core.clone());
        self.watch_connection(id, connection.clone(), window, cx);
        let confirmed = cx.subscribe_in(&form, window, move |this, form, event: &Event, window, cx| {
            if this.exiting.is_some()
                || !this.session(id).is_some_and(|session| {
                    matches!(&session.content, TabContent::Connection(current) if current == &connection)
                })
            {
                return;
            }
            let Event::Connect {config, save_as_host} = event;
            let saved = if *save_as_host {
                match this.save_serial_host(config) {
                    Ok(host) => Some(host),
                    Err(error) => {
                        form.update(cx, |view, cx| view.failed(error.to_string(), cx));
                        return;
                    }
                }
            } else {
                None
            };
            let session = this.session_mut(id).expect("serial setup tab is current");
            session.title = saved.as_ref().map_or_else(|| config.path.clone(), |(_, name)| name.clone());
            session.restore_target = saved.map(|(id, _)| RestoreTarget::Host { id, port: None });
            this.install_serial_connection(id, core.clone(), config.clone(), window, cx);
        });
        self.session_mut(id).unwrap()._metadata.push(confirmed);
        self.show_session(id, false, window, cx);
        self.notice = None;
        cx.notify();
    }

    fn save_serial_host(&mut self, config: &Config) -> anyhow::Result<(Id, String)> {
        anyhow::ensure!(self.resources_ready(), "Workspace storage is unavailable.");
        let mut candidate = self.data.clone();
        let id = candidate.allocate_id();
        let name = config.path.clone();
        candidate.hosts.push(Host {
            id,
            name: name.clone(),
            kind: HostKind::Serial,
            serial: Some(config.clone()),
            connections: ConnectionProfiles {
                ssh: false,
                ..Default::default()
            },
            ..Default::default()
        });
        self.store.save(&mut candidate)?;
        self.data = candidate;
        Ok((id, name))
    }
    pub(super) fn open_saved_serial(
        &mut self,
        host: Host,
        workspace: Id,
        overview: bool,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> anyhow::Result<()> {
        anyhow::ensure!(
            self.data.workspaces.iter().any(|item| item.id == workspace),
            "The destination workspace is no longer available."
        );
        let config = host.serial.context("Serial configuration is required.")?;
        config.validate()?;
        let core = self.core.clone().map(Ok).unwrap_or_else(Core::discover)?;
        let id = self.push_serial_tab(workspace, host.name, Some(host.id));
        self.core = Some(core.clone());
        self.install_serial_connection(id, core, config, window, cx);
        self.show_session(id, overview, window, cx);
        self.notice = None;
        cx.notify();
        Ok(())
    }

    fn push_serial_tab(&mut self, workspace: Id, title: String, host: Option<Id>) -> u64 {
        let id = self.next_tab;
        self.next_tab += 1;
        self.terminals.push(TerminalTab {
            id,
            workspace,
            show_sftp: false,
            tools: Default::default(),
            tree: PaneTree::new_with_composer(
                id,
                SessionView {
                    id,
                    title,
                    content: TabContent::Preparing(None),
                    ssh: None,
                    restore_target: host.map(|id| RestoreTarget::Host { id, port: None }),
                    restore_directory: None,
                    files: None,
                    tool_files: None,
                    _file_events: vec![],
                    replay: None,
                    _metadata: vec![],
                    preparation_generation: 0,
                },
                self.data.terminal.composer_enabled,
            ),
        });
        id
    }

    pub(super) fn install_serial_connection(
        &mut self,
        id: u64,
        core: Arc<Core>,
        config: Config,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        if self.exiting.is_some() {
            return;
        }
        let Some(session) = self.session(id) else {
            return;
        };
        let label = session.title.clone();
        let appearance = session.appearance(&self.data);
        let recording = self.prepare_connection_recording(&label, session.host_id(), cx);
        let connection = cx.new(|cx| {
            Connection::new_serial_unfocused(
                core,
                config,
                crate::connection::TerminalPresentation {
                    title: label,
                    dark: self.data.dark,
                    palette: appearance.palette(),
                    recording,
                },
                window,
                cx,
            )
        });
        self.watch_connection(id, connection, window, cx);
    }
}
