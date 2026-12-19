//! Only the UI owning the requested workspace can inspect or edit a live
//! drawer. The model never sees a serialized Host, key or credential record.
use super::*;
use crate::ai::history::AppRequest;
use crate::sftp::assistant::Work;
use anyhow::{Context as _, Result, bail, ensure};
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::time::{Duration, Instant};

struct Change {
    _subscription: Subscription,
    signal: async_channel::Receiver<()>,
}

impl Change {
    fn on<T: 'static>(entity: &Entity<T>, cx: &mut Context<Nauterm>) -> Self {
        let (tx, signal) = async_channel::bounded(1);
        let subscription = cx.observe(entity, move |_, _, _| {
            let _ = tx.try_send(());
        });
        Self {
            _subscription: subscription,
            signal,
        }
    }
    fn workspace(cx: &mut Context<Nauterm>) -> Self {
        let (tx, signal) = async_channel::bounded(1);
        let subscription = cx.observe_self(move |_, _| {
            let _ = tx.try_send(());
        });
        Self {
            _subscription: subscription,
            signal,
        }
    }
}
enum Step {
    Done(Work),
    Loading(Change),
}

#[derive(Default)]
struct Opening {
    page: Option<Page>,
    editor: Option<(Option<Id>, u64)>,
}

fn record_id(entry: &crate::known_hosts::Entry) -> String {
    use base64::{Engine as _, engine::general_purpose::URL_SAFE_NO_PAD};
    use sha2::{Digest, Sha256};
    format!(
        "{}-{}",
        entry.index,
        URL_SAFE_NO_PAD.encode(Sha256::digest(entry.line.as_bytes()))
    )
}

type Values = BTreeMap<String, String>;

#[derive(Default)]
pub(super) struct Review {
    inspection: Option<(String, Snapshot)>,
    undo: Option<(Snapshot, Values)>,
}

#[derive(Clone, PartialEq, Eq)]
struct Snapshot {
    editor: EntityId,
    resource: &'static str,
    values: Values,
}
struct Form {
    dirty: bool,
    snapshot: Snapshot,
    inputs: BTreeMap<&'static str, Entity<InputState>>,
}

impl Nauterm {
    pub(super) fn assistant_files(&self) -> Option<&Entity<crate::sftp::Sftp>> {
        match self.page {
            Page::Sftp => self.sftp.as_ref(),
            Page::Sessions if !self.workspace_overview_visible() => self
                .terminals
                .iter()
                .find(|tab| Some(tab.id) == self.active_terminal() && tab.files_visible())?
                .active()
                .files
                .as_ref(),
            _ => None,
        }
    }
    pub(in crate::ui) fn workspace_requests(
        id: Id,
        terminal: Option<u64>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> async_channel::Sender<AppRequest> {
        let (tx, rx) = async_channel::bounded::<AppRequest>(1);
        cx.spawn_in(window, async move |this, cx| {
            while let Ok(request) = rx.recv().await {
                if request.cancel.cancelled() {
                    continue;
                }
                let mut opening = Opening::default();
                let deadline = Instant::now() + Duration::from_secs(10);
                let result = loop {
                    let next = this
                        .update_in(cx, |this, window, cx| {
                            ensure!(
                                !request.cancel.cancelled()
                                    && this.data.selected_workspace == id
                                    && match terminal {
                                        Some(session) => {
                                            matches!(
                                                request.name.as_str(),
                                                "search_workspace"
                                                    | "open_workspace_editor"
                                                    | "manage_workspace_record"
                                            ) && (opening
                                                .page
                                                .is_some_and(|page| page != Page::Sessions)
                                                || (!this.workspace_assistant_scope()
                                                    && this.selected_session() == Some(session)))
                                        }
                                        None => this.workspace_assistant_scope(),
                                    }
                                    && this.resources_ready()
                                    && opening.page.is_none_or(|page| page == this.page)
                                    && !this.startup_blocked()
                                    && !crate::components::overlay::is_modal_open(window, cx),
                                "Workspace unavailable."
                            );
                            if request.name.contains("_sftp_") {
                                return this
                                    .assistant_files()
                                    .context("SFTP unavailable.")?
                                    .read(cx)
                                    .assistant_work(&request, cx)
                                    .map(Step::Done);
                            }
                            if let Some(change) =
                                this.ai_prepare(&request, &mut opening, window, cx)?
                            {
                                opening.page = Some(this.page);
                                return Ok(Step::Loading(change));
                            }
                            this.execute_workspace_request(id, &request, &opening, window, cx)
                                .map(|value| Step::Done(Work::Ready(value)))
                        })
                        .unwrap_or_else(|_| Err(anyhow::anyhow!("Workspace closed.")));
                    match next {
                        Ok(Step::Done(work)) => break Ok(work),
                        Err(error) => break Err(error),
                        Ok(Step::Loading(change)) => {
                            if Instant::now() >= deadline
                                || !smol::future::race(
                                    async { change.signal.recv().await.is_ok() },
                                    async {
                                        smol::Timer::at(deadline).await;
                                        false
                                    },
                                )
                                .await
                            {
                                break Err(anyhow::anyhow!("Editor or resource unavailable."));
                            }
                        }
                    }
                };
                let result = match result {
                    Ok(Work::Ready(value)) => Ok(value),
                    Ok(Work::Files(batch)) => {
                        let result = batch.execute(&request.cancel).await;
                        if request.name != "read_sftp_text" {
                            let _ = this.update_in(cx, |_, window, cx| batch.refresh(window, cx));
                        }
                        result
                    }
                    Err(error) => Err(error),
                };
                let _ = request.reply.try_send(result);
            }
        })
        .detach();
        tx
    }

    // Catalogs and credential editors load lazily. Resume only on a view
    // notification, and pin a pending open to that exact editor revision.
    fn ai_prepare(
        &mut self,
        request: &AppRequest,
        state: &mut Opening,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Result<Option<Change>> {
        let args = &request.arguments;
        let kind = args["resource"].as_str().unwrap_or_default();
        if let Some((_, revision)) = state.editor {
            if kind == "proxy" {
                let view = self.proxies.as_ref().context("Proxy editor closed.")?;
                return Ok(view
                    .read(cx)
                    .assistant_pending(revision)
                    .context("Proxy editor changed.")?
                    .then(|| Change::on(view, cx)));
            }
            let view = self.keychain.as_ref().context("Keychain closed.")?;
            return Ok(view
                .read(cx)
                .assistant_pending(revision)
                .context("Keychain editor changed.")?
                .then(|| Change::on(view, cx)));
        }
        if matches!(kind, "key" | "certificate" | "identity")
            || args.get("key_id").is_some()
            || args.get("identity_id").is_some()
        {
            let view = self.ensure_keychain(cx);
            if !view.read(cx).assistant_ready() {
                return Ok(Some(Change::on(&view, cx)));
            }
        }
        if kind == "proxy" || args.get("proxy_id").is_some() {
            let view = self.ensure_proxies(cx);
            if !view
                .read(cx)
                .connection_readiness()
                .map_err(|_| anyhow::anyhow!("Proxies unavailable."))?
            {
                return Ok(Some(Change::on(&view, cx)));
            }
        }
        match kind {
            "snippet" | "snippet_package" => {
                if state.page.is_none() {
                    self.load_snippets(cx);
                }
                if self.snippet_state.busy {
                    return Ok(Some(Change::workspace(cx)));
                }
                ensure!(self.snippet_state.ready, "Snippets unavailable.");
            }
            "known_host" => {
                if self.known_hosts.is_none() {
                    self.navigate(Page::KnownHosts, window, cx);
                }
                let view = self
                    .known_hosts
                    .as_ref()
                    .context("Known hosts unavailable.")?;
                if view.read(cx).assistant_entries().is_none() {
                    return Ok(Some(Change::on(view, cx)));
                }
            }
            "log" => {
                if self.logs.is_none() {
                    self.navigate(Page::Logs, window, cx);
                }
                let view = self.logs.as_ref().context("Logs unavailable.")?;
                if view.read(cx).assistant_entries().is_none() {
                    return Ok(Some(Change::on(view, cx)));
                }
            }
            _ => {}
        }
        if request.name == "open_workspace_editor" {
            let saved = if let Some(name) = args["resource_name"].as_str() {
                let matches = self.ai_search(kind, name, true, cx)?;
                let rows = matches["items"].as_array().unwrap();
                ensure!(rows.len() == 1, "Choose a unique saved resource ID.");
                Some(rows[0]["id"].as_str().unwrap().parse::<Id>()?)
            } else {
                let key = args["resource_id"].as_str().context("Missing ID.")?;
                if key == "new" {
                    None
                } else {
                    Some(key.parse::<Id>()?)
                }
            };
            let revision = self.ai_open_editor(kind, saved, window, cx)?;
            state.editor = Some((saved, revision.unwrap_or_default()));
            if revision.is_some() {
                return self.ai_prepare(request, state, window, cx);
            }
        }
        Ok(None)
    }

    fn execute_workspace_request(
        &mut self,
        id: Id,
        request: &AppRequest,
        opening: &Opening,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Result<Value> {
        let args = &request.arguments;
        let resource = args["resource"].as_str().unwrap_or_default();
        match request.name.as_str() {
            "search_workspace" => self.ai_search(
                resource,
                args["query"].as_str().unwrap_or_default(),
                false,
                cx,
            ),
            "open_terminal" => {
                let target = args["target"].as_str().context("Target missing.")?;
                if target == "local" {
                    self.open_local(window, cx);
                } else {
                    let host_id = target.parse::<Id>()?;
                    let host = self
                        .data
                        .hosts
                        .iter()
                        .find(|h| h.id == host_id)
                        .cloned()
                        .context("Host unavailable.")?;
                    self.open_ssh(host, window, cx);
                }
                Ok(json!({"requested":target,"attached":false}))
            }
            "open_workspace_editor" => {
                let saved = opening.editor.context("Editor unavailable.")?.0;
                let mut patch: Values = serde_json::from_value(args.clone())?;
                for key in ["resource", "resource_name", "resource_id", "explanation"] {
                    patch.remove(key);
                }
                let mut result = if patch.is_empty() {
                    json!({"saved":false})
                } else {
                    self.ai_fill(id, resource, patch, window, cx)?
                };
                result["id"] = json!(saved.map_or_else(|| "new".to_owned(), |v| v.to_string()));
                result["requested"] = json!(resource);
                Ok(result)
            }
            "manage_workspace_record" => {
                let key = args["resource_id"].as_str().context("Missing record ID.")?;
                let action = args["action"].as_str().context("Missing operation.")?;
                if resource == "log" {
                    self.switch_drawer_page(Page::Logs);
                    let logs = self.logs.as_ref().context("Logs unavailable.")?;
                    ensure!(
                        logs.update(cx, |view, cx| view.assistant_open(key, action, window, cx)),
                        "Log unavailable."
                    );
                } else {
                    let hosts = self
                        .known_hosts
                        .clone()
                        .context("Known hosts unavailable.")?;
                    let entry = hosts
                        .read(cx)
                        .assistant_entries()
                        .and_then(|entries| entries.iter().find(|entry| record_id(entry) == key))
                        .context("Known host unavailable.")?;
                    if action == "create_host" {
                        let (address, port) =
                            entry.endpoint.clone().context("No usable host address.")?;
                        self.ai_open_editor("host", None, window, cx)?;
                        return self.ai_fill(
                            id,
                            "host",
                            Values::from([
                                ("name".into(), address.clone()),
                                ("address".into(), address),
                                ("port".into(), port.to_string()),
                            ]),
                            window,
                            cx,
                        );
                    }
                    ensure!(
                        matches!(action, "details" | "request_delete"),
                        "Unsupported action."
                    );
                    let index = entry.index;
                    self.switch_drawer_page(Page::KnownHosts);
                    hosts.update(cx, |view, cx| {
                        view.assistant_select(index, action == "request_delete", window, cx)
                    });
                }
                cx.notify();
                Ok(json!({"requested":action,"id":key}))
            }
            "read_workspace_draft" => {
                let form = self
                    .ai_form(cx)
                    .context("Open an editor and wait for the form to load.")?;
                let token = uuid::Uuid::new_v4().to_string();
                let result = json!({"resource":form.snapshot.resource,"fields":form.snapshot.values,"draft_token":token});
                self.workspace_assistants
                    .entry(id)
                    .or_default()
                    .draft
                    .inspection = Some((token, form.snapshot));
                Ok(result)
            }
            "update_workspace_draft" => {
                let form = self
                    .ai_form(cx)
                    .context("The original drawer is unavailable.")?;
                let review = &mut self.workspace_assistants.entry(id).or_default().draft;
                let (token, snapshot) = review
                    .inspection
                    .as_ref()
                    .context("Read the active draft before proposing changes.")?;
                ensure!(
                    args["draft_token"] == *token && snapshot == &form.snapshot,
                    "The draft changed. Review its latest version first."
                );
                let mut patch: Values = serde_json::from_value(args.clone())?;
                patch.remove("draft_token");
                patch.remove("explanation");
                self.ai_patch(id, form, patch, window, cx)
            }
            _ => bail!("Unsupported workspace action."),
        }
    }

    fn ai_fill(
        &mut self,
        id: Id,
        resource: &str,
        patch: Values,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Result<Value> {
        let form = self.ai_form(cx).context("Editor unavailable.")?;
        ensure!(
            form.snapshot.resource == resource && !form.dirty,
            "Review the existing draft first."
        );
        self.ai_patch(id, form, patch, window, cx)
    }

    fn ai_patch(
        &mut self,
        id: Id,
        form: Form,
        patch: Values,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Result<Value> {
        validate_patch(&form.snapshot.values, &patch)?;
        self.workspace_assistants
            .entry(id)
            .or_default()
            .draft
            .inspection = None;
        self.ai_apply(&form, &patch, window, cx)?;
        let applied = self.ai_form(cx).context("The drawer closed.")?.snapshot;
        let before = form
            .snapshot
            .values
            .into_iter()
            .filter(|(key, value)| applied.values.get(key) != Some(value))
            .collect::<Values>();
        let changed = before.keys().cloned().collect::<Vec<_>>();
        self.workspace_assistants.entry(id).or_default().draft.undo = Some((applied, before));
        cx.notify();
        Ok(json!({"changed":changed,"saved":false}))
    }

    fn ai_search(
        &mut self,
        kind: &str,
        query: &str,
        exact: bool,
        cx: &mut Context<Self>,
    ) -> Result<Value> {
        let query = query.trim().to_lowercase();
        let mut more = false;
        let mut rows = Vec::new();
        let mut add = |id: String, name: &str, host: Option<&Host>| {
            let matches = if exact {
                name.trim().to_lowercase() == query
            } else {
                name.to_lowercase().contains(&query)
                    || host.is_some_and(|h| h.address.to_lowercase().contains(&query))
            };
            if rows.len() > 50 || !matches {
                return;
            }
            let mut item = json!({"id":id,"name":name});
            if let Some(host) = host {
                item["address"] = json!(host.address);
                item["type"] = json!(host.kind);
                item["port"] = json!(host.port);
            }
            rows.push(item);
        };
        match kind {
            "host" => {
                for item in &self.data.hosts {
                    add(item.id.to_string(), &item.name, Some(item));
                }
            }
            "group" => {
                for item in &self.data.groups {
                    add(item.id.to_string(), &item.name, None);
                }
            }
            "port_forward" => {
                for item in &self.data.forwards {
                    add(item.id.to_string(), &item.name, None);
                }
            }
            "snippet" | "snippet_package" => {
                self.load_snippets(cx);
                ensure!(
                    self.snippet_state.ready,
                    "Snippets are still loading. Retry shortly."
                );
                if kind == "snippet" {
                    for item in &self.data.snippets {
                        add(item.id.to_string(), &item.name, None);
                    }
                } else {
                    for item in &self.snippet_state.catalog.packages {
                        add(item.id.to_string(), &item.name, None);
                    }
                }
            }
            "proxy" => {
                let view = self.ensure_proxies(cx);
                ensure!(
                    view.read(cx).available(),
                    "Proxies are still loading. Retry shortly."
                );
                for item in view.read(cx).summaries() {
                    add(item.id.to_string(), &item.name, None);
                }
            }
            "known_host" => {
                for item in self
                    .known_hosts
                    .as_ref()
                    .and_then(|view| view.read(cx).assistant_entries())
                    .context("Known hosts unavailable.")?
                {
                    add(record_id(item), &item.pattern, None);
                }
            }
            "log" => {
                let (items, has_more) = self
                    .logs
                    .as_ref()
                    .and_then(|view| view.read(cx).assistant_entries())
                    .context("Logs unavailable.")?;
                more = has_more;
                for item in items {
                    add(item.id.clone(), &item.title, None);
                }
            }
            "key" | "certificate" | "identity" => {
                let view = self.ensure_keychain(cx);
                let inventory = view.read(cx).inventory_ref();
                if kind != "identity" {
                    for item in inventory
                        .keys
                        .iter()
                        .filter(|k| k.certificate == (kind == "certificate"))
                    {
                        add(item.id.to_string(), &item.name, None);
                    }
                } else {
                    for item in &inventory.identities {
                        add(item.id.to_string(), &item.name, None);
                    }
                }
            }
            _ => bail!("Unknown resource."),
        }
        let truncated = more || rows.len() > 50;
        rows.truncate(50);
        Ok(json!({"resource":kind,"truncated":truncated,"items":rows}))
    }

    fn ai_open_editor(
        &mut self,
        kind: &str,
        id: Option<Id>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Result<Option<u64>> {
        ensure!(
            !self.resource_editor_busy(cx),
            "Wait for the editor to finish."
        );
        let (page, item) = match kind {
            "host" if id.is_none_or(|v| self.data.hosts.iter().any(|h| h.id == v)) => {
                (Page::Hosts, ItemKind::Host)
            }
            "group" if id.is_none_or(|v| self.data.groups.iter().any(|h| h.id == v)) => {
                (Page::Hosts, ItemKind::Group)
            }
            "port_forward" if id.is_none_or(|v| self.data.forwards.iter().any(|h| h.id == v)) => {
                (Page::PortForwards, ItemKind::Forward)
            }
            "snippet" | "snippet_package" => {
                self.load_snippets(cx);
                ensure!(
                    self.snippet_state.ready,
                    "Snippets are still loading. Retry shortly."
                );
                if kind == "snippet" {
                    ensure!(
                        id.is_none_or(|v| self.data.snippets.iter().any(|s| s.id == v)),
                        "Unknown snippet."
                    );
                    (Page::Snippets, ItemKind::Snippet)
                } else {
                    ensure!(
                        id.is_none_or(|v| self
                            .snippet_state
                            .catalog
                            .packages
                            .iter()
                            .any(|s| s.id == v)),
                        "Unknown package."
                    );
                    (Page::Snippets, ItemKind::SnippetPackage)
                }
            }
            "proxy" => {
                let view = self.ensure_proxies(cx);
                let id = id.map(i64::try_from).transpose()?;
                let revision = view
                    .update(cx, |view, cx| view.assistant_open(id, window, cx))
                    .context("Proxy unavailable.")?;
                self.switch_drawer_page(Page::Proxies);
                cx.notify();
                return Ok(Some(revision));
            }
            "key" | "identity" | "certificate" => {
                use crate::keychain::Kind;
                let view = self.ensure_keychain(cx);
                let id = id.map(i64::try_from).transpose()?;
                let kind = match kind {
                    "key" => Kind::Key,
                    "identity" => Kind::Identity,
                    _ => Kind::Certificate,
                };
                let revision = view
                    .update(cx, |view, cx| view.assistant_open(kind, id, window, cx))
                    .context("Credential unavailable.")?;
                self.switch_drawer_page(Page::Keychain);
                cx.notify();
                return Ok(Some(revision));
            }
            _ => bail!("Resource unavailable."),
        };
        self.switch_drawer_page(page);
        self.open_editor_in(item, id, None, None, window, cx);
        ensure!(
            self.editor
                .as_ref()
                .is_some_and(|editor| editor.kind == item && editor.id == id),
            "Editor unavailable."
        );
        cx.notify();
        Ok(None)
    }

    fn ai_form(&self, cx: &App) -> Option<Form> {
        if self.resource_editor_busy(cx) {
            return None;
        }
        let mut inputs = BTreeMap::new();
        let mut values = Values::new();
        let dirty;
        let resource = if self.page == Page::Proxies {
            let view = self.proxies.as_ref()?.read(cx);
            inputs.extend(view.assistant_fields(cx)?);
            let (kind, modified) = view.assistant_kind(cx)?;
            dirty = modified;
            values.insert("proxy_type".into(), kind.label().to_ascii_lowercase());
            "proxy"
        } else if self.page == Page::Keychain {
            let fields = self.keychain.as_ref()?.read(cx).assistant_fields(cx)?;
            dirty = fields.dirty;
            inputs.insert("name", fields.name);
            if let Some((username, key_id)) = fields.identity {
                inputs.insert("username", username);
                values.insert(
                    "key_id".into(),
                    key_id.map(|id| id.to_string()).unwrap_or_default(),
                );
            }
            fields.resource
        } else {
            let editor = self.editor.as_ref()?;
            dirty = editor.has_draft(cx);
            if editor.parent.is_some()
                || editor.related_credential.is_some()
                || editor.related_proxy.is_some()
            {
                return None;
            }
            let input = |index: usize| editor.fields.get(index).map(|(_, field)| field.clone());
            inputs.insert("name", input(0)?);
            match editor.kind {
                ItemKind::Host | ItemKind::Group => {
                    let draft = editor.host.as_ref()?;
                    if draft.environment_page.is_some() || draft.inheriting {
                        return None;
                    }
                    inputs.extend([
                        ("port", input(2)?),
                        ("username", input(3)?),
                        ("telnet_port", draft.telnet.port.clone()),
                        ("telnet_username", draft.telnet.username.clone()),
                    ]);
                    values.insert(
                        "proxy_id".into(),
                        editor.proxy_id.map(|id| id.to_string()).unwrap_or_default(),
                    );
                    values.insert("ssh_enabled".into(), draft.ssh_enabled.to_string());
                    values.insert("telnet_enabled".into(), draft.telnet.enabled.to_string());
                    for (name, reference) in [
                        (
                            "key_id",
                            match editor.credential {
                                Some(CredentialRef::Key(id)) => Some(id),
                                _ => None,
                            },
                        ),
                        (
                            "identity_id",
                            match editor.credential {
                                Some(CredentialRef::Identity(id)) => Some(id),
                                _ => None,
                            },
                        ),
                    ] {
                        values.insert(
                            name.into(),
                            reference.map(|v| v.to_string()).unwrap_or_default(),
                        );
                    }
                    if editor.kind == ItemKind::Host {
                        inputs.extend([
                            ("address", input(1)?),
                            ("work_dir", draft.directory.clone()),
                        ]);
                        values.insert("type".into(), draft.kind.label().to_ascii_lowercase());
                        values.insert("shell".into(), draft.shell.clone().unwrap_or_default());
                        let serial = draft.serial.read(cx);
                        inputs.extend(serial.assistant_inputs());
                        let (data, stop, parity, flow) = serial.assistant_options();
                        values.insert("data_bits".into(), data.to_string());
                        values.insert("stop_bits".into(), stop.to_string());
                        values.insert("parity".into(), json!(parity).as_str()?.into());
                        values.insert("flow_control".into(), json!(flow).as_str()?.into());
                        "host"
                    } else {
                        "group"
                    }
                }
                ItemKind::Snippet => {
                    inputs.remove("name");
                    inputs.insert("description", input(0)?);
                    values.insert(
                        "package_id".into(),
                        editor
                            .snippet
                            .as_ref()?
                            .package_id()
                            .map(|id| id.to_string())
                            .unwrap_or_default(),
                    );
                    values.insert(
                        "script".into(),
                        editor.snippet.as_ref()?.script.read(cx).value().to_string(),
                    );
                    "snippet"
                }
                ItemKind::SnippetPackage => "snippet_package",
                ItemKind::Forward => {
                    values.insert(
                        "forward_type".into(),
                        editor.forward.as_ref()?.draft_fields().0.to_owned(),
                    );
                    inputs.extend([
                        ("bind_address", input(1)?),
                        ("bind_port", input(2)?),
                        ("destination_host", input(3)?),
                        ("destination_port", input(4)?),
                    ]);
                    values.insert(
                        "host_id".into(),
                        editor
                            .forward
                            .as_ref()?
                            .draft_fields()
                            .1
                            .map(|v| v.to_string())
                            .unwrap_or_default(),
                    );
                    "port_forward"
                }
                ItemKind::Proxy => return None,
            }
        };
        let editor = inputs.values().next()?.entity_id();
        for (name, input) in &inputs {
            values.insert((*name).to_owned(), input.read(cx).value().to_string());
        }
        Some(Form {
            dirty,
            snapshot: Snapshot {
                editor,
                resource,
                values,
            },
            inputs,
        })
    }

    fn ai_apply(
        &mut self,
        form: &Form,
        patch: &Values,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Result<()> {
        // Validate references before touching the form. An empty reference is
        // only possible during Undo, never in an incoming request.
        let nonempty = |key: &str| patch.get(key).filter(|v| !v.is_empty());
        let proxy = nonempty("proxy_id").map(|v| v.parse::<i64>()).transpose()?;
        ensure!(
            proxy.is_none_or(|id| self.proxies.as_ref().is_some_and(|v| v
                .read(cx)
                .summaries()
                .iter()
                .any(|p| p.id == id))),
            "Unknown proxy."
        );
        let forward_host = nonempty("host_id").map(|v| v.parse::<Id>()).transpose()?;
        ensure!(
            forward_host.is_none_or(|id| self.data.hosts.iter().any(|h| h.id == id)),
            "Unknown host."
        );
        let key = nonempty("key_id").map(|v| v.parse::<i64>()).transpose()?;
        let identity = nonempty("identity_id")
            .map(|v| v.parse::<i64>())
            .transpose()?;
        let credentials = if patch.contains_key("key_id") || patch.contains_key("identity_id") {
            let inventory = self.ensure_keychain(cx).read(cx).inventory();
            ensure!(
                key.is_none_or(|id| inventory.keys.iter().any(|k| k.id == id))
                    && identity.is_none_or(|id| inventory.identities.iter().any(|i| i.id == id)),
                "Unknown credential reference."
            );
            Some(inventory)
        } else {
            None
        };
        let host_kind = patch
            .get("type")
            .map(|v| serde_json::from_value::<HostKind>(json!(v)))
            .transpose()?;
        let parity = patch
            .get("parity")
            .map(|v| serde_json::from_value::<crate::serial::Parity>(json!(v)))
            .transpose()?;
        let flow = patch
            .get("flow_control")
            .map(|v| serde_json::from_value::<crate::serial::Flow>(json!(v)))
            .transpose()?;
        let bits = patch
            .get("data_bits")
            .map(|v| v.parse::<u32>())
            .transpose()?;
        let stops = patch
            .get("stop_bits")
            .map(|v| v.parse::<u32>())
            .transpose()?;
        if form.snapshot.resource == "proxy" {
            if let Some(kind) = patch.get("proxy_type") {
                let kind = serde_json::from_value(json!(kind))?;
                self.proxies
                    .as_ref()
                    .context("Proxy editor unavailable.")?
                    .update(cx, |view, cx| view.assistant_set_kind(kind, window, cx));
            }
        } else if matches!(form.snapshot.resource, "key" | "certificate" | "identity") {
            if patch.contains_key("key_id") {
                self.keychain
                    .as_ref()
                    .context("Identity editor unavailable.")?
                    .update(cx, |view, cx| view.assistant_set_key(key, window, cx));
            }
        } else {
            let editor = self.editor.as_mut().context("Editor unavailable.")?;
            if let Some(kind) = patch.get("forward_type")
                && let Some(forward) = &mut editor.forward
            {
                forward.set_kind(serde_json::from_value(json!(kind))?, window, cx);
            }
            if patch.contains_key("package_id")
                && let Some(snippet) = &mut editor.snippet
            {
                let package = nonempty("package_id")
                    .map(|v| v.parse::<Id>())
                    .transpose()?;
                ensure!(
                    package.is_none_or(|id| self
                        .snippet_state
                        .catalog
                        .packages
                        .iter()
                        .any(|p| p.id == id)),
                    "Unknown snippet package."
                );
                snippet.set_package(package, window, cx);
            }
            if let Some(draft) = editor.host.as_mut() {
                if patch.contains_key("proxy_id") {
                    editor.proxy_id = proxy;
                    if let Some(selects) = &mut editor.selects {
                        selects.proxies.set_selected(proxy, window, cx);
                    }
                }
                if let Some(kind) = host_kind {
                    draft.kind = kind;
                    draft.types.set_selected(Some(kind), window, cx);
                    if kind != HostKind::Remote {
                        draft.cancel_inheritance();
                    }
                }
                if let Some(shell) = patch.get("shell") {
                    draft.shell = (!shell.is_empty()).then(|| shell.clone());
                    draft.shells.set_selected(Some(shell.clone()), window, cx);
                }
                if bits.is_some() || stops.is_some() || parity.is_some() || flow.is_some() {
                    draft.serial.update(cx, |serial, cx| {
                        let (d, s, p, f) = serial.assistant_options();
                        serial.set_options(
                            (
                                bits.unwrap_or(d),
                                stops.unwrap_or(s),
                                parity.unwrap_or(p),
                                flow.unwrap_or(f),
                            ),
                            cx,
                        );
                    });
                }
                if let Some(inventory) = credentials {
                    editor.credential = key
                        .map(CredentialRef::Key)
                        .or_else(|| identity.map(CredentialRef::Identity));
                    if let Some(selects) = &mut editor.selects {
                        selects
                            .auth
                            .reconcile(&inventory, editor.credential, window, cx);
                    }
                }
            }
            if patch.contains_key("host_id")
                && let Some(forward) = &mut editor.forward
            {
                forward.host = forward_host;
            }
            if let Some(script) = patch.get("script")
                && let Some(snippet) = &editor.snippet
            {
                snippet
                    .script
                    .update(cx, |input, cx| input.set_value(script.clone(), window, cx));
            }
            if let Some(value) = patch.get("ssh_enabled") {
                self.set_editor_ssh_enabled(value == "true", cx);
            }
            if let Some(value) = patch.get("telnet_enabled") {
                self.set_editor_telnet_enabled(value == "true", cx);
            }
        }
        for (key, value) in patch {
            if let Some(input) = form.inputs.get(key.as_str()) {
                input.update(cx, |input, cx| input.set_value(value.clone(), window, cx));
            }
        }
        cx.notify();
        Ok(())
    }

    fn ai_undo(&mut self, id: Id, window: &mut Window, cx: &mut Context<Self>) -> Result<()> {
        let form = self.ai_form(cx).context("Editor unavailable.")?;
        let review = &mut self.workspace_assistants.entry(id).or_default().draft;
        let (applied, before) = review.undo.as_ref().context("No changes to undo.")?;
        ensure!(
            form.snapshot.editor == applied.editor,
            "The editor changed."
        );
        let patch = undo_patch(&form.snapshot.values, &applied.values, before);
        review.inspection = None;
        self.ai_apply(&form, &patch, window, cx)?;
        self.workspace_assistants.entry(id).or_default().draft.undo = None;
        Ok(())
    }

    pub(super) fn ai_draft_banner(&self, id: Id, cx: &mut Context<Self>) -> Option<AnyElement> {
        let (applied, before) = self.workspace_assistants.get(&id)?.draft.undo.as_ref()?;
        if before.is_empty() || self.ai_form(cx)?.snapshot.editor != applied.editor {
            return None;
        }
        let fields = before.keys().cloned().collect::<Vec<_>>().join(", ");
        let text = crate::localization::format(cx, "ai.label.draftChanges", &[("fields", &fields)]);
        let p = Palette::new(self.data.dark);
        Some(
            div()
                .flex()
                .items_center()
                .gap(px(6.))
                .px(px(10.))
                .py(px(5.))
                .bg(p.accent.alpha(0.08))
                .child(div().flex_1().min_w_0().text_size(px(12.)).child(text))
                .child(
                    Button::new("undo-ai-draft")
                        .ghost()
                        .small()
                        .icon(IconName::Undo2)
                        .tooltip("ai.action.undoDraft")
                        .on_click(cx.listener(move |this, _, window, cx| {
                            if let Err(error) = this.ai_undo(id, window, cx) {
                                this.notice = Some(error.to_string());
                            }
                            cx.notify();
                        })),
                )
                .into_any_element(),
        )
    }
}

fn validate_patch(available: &Values, patch: &Values) -> Result<()> {
    ensure!(
        !patch.is_empty() && !(patch.contains_key("key_id") && patch.contains_key("identity_id")),
        "Invalid fields."
    );
    for (name, value) in patch {
        ensure!(
            available.contains_key(name)
                && (name == "script" || !value.contains(['\n', '\r', '\t'])),
            "Invalid draft field."
        );
        match name.as_str() {
            "port" | "telnet_port" | "bind_port" | "destination_port" => {
                ensure!(value.parse::<u16>()? > 0, "Invalid port.")
            }
            "baud_rate" => ensure!(value.parse::<u32>()? > 0, "Invalid baud rate."),
            _ => {}
        }
    }
    Ok(())
}

fn undo_patch(current: &Values, applied: &Values, before: &Values) -> Values {
    before
        .iter()
        .filter(|(name, _)| current.get(*name) == applied.get(*name))
        .map(|(name, value)| (name.clone(), value.clone()))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::{Values, undo_patch, validate_patch};
    #[test]
    fn draft_fields_exclude_credentials_and_preserve_newer_edits() {
        let before = Values::from([
            ("name".into(), "example".into()),
            ("port".into(), "22".into()),
        ]);
        let mut values = Values::from([
            ("name".into(), "server".into()),
            ("port".into(), "2222".into()),
        ]);
        assert!(validate_patch(&before, &values).is_ok());
        let mut manual = values.clone();
        manual.insert("name".into(), "manual".into());
        assert_eq!(
            undo_patch(&manual, &values, &before),
            Values::from([("port".into(), "22".into())])
        );
        values.insert("password".into(), "hidden".into());
        assert!(validate_patch(&before, &values).is_err());
        values.remove("password");
        values.insert("port".into(), "65536".into());
        assert!(validate_patch(&before, &values).is_err());
    }
}
