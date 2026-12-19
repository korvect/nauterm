//! Resolve only names selected in the live, non-elevated file browser.
//! Only the worker receives SSH options. Model results never include them.
use super::*;
use crate::{ai::history::AppRequest, cancel::Cancel};
use anyhow::{Context as _, Result, bail, ensure};
use serde_json::{Value, json};

pub(crate) enum Work {
    Ready(Value),
    Files(Batch),
}
pub(crate) struct Batch {
    panes: Vec<(WeakEntity<FilePane>, String)>,
    remote: Option<Arc<SshOptions>>,
    files: Vec<Value>,
}

impl FilePane {
    fn assistant_scope(&self) -> Result<String> {
        ensure!(
            self.stage == Stage::Files
                && !self.loading
                && self.error.is_none()
                && self.sudo.is_none()
                && self.dialog.is_none()
                && !self.history.path.is_empty(),
            "Pane unavailable."
        );
        let endpoint = self.remote.as_ref().map_or_else(
            || "local".to_owned(),
            |remote| {
                let opts = &remote.options;
                format!("{}@{}:{}", opts.username, opts.host, opts.port)
            },
        );
        Ok(format!(
            "{endpoint} · {} · {}-{}",
            self.history.path, self.endpoint_token, self.epoch
        ))
    }
}
impl Sftp {
    pub(crate) fn assistant_work(&self, req: &AppRequest, cx: &App) -> Result<Work> {
        let args = &req.arguments;
        let (source, other) = if args["pane"] == "left" {
            (
                self.left.as_ref().context("No left pane.")?,
                Some(&self.right),
            )
        } else {
            (&self.right, self.left.as_ref())
        };
        let pane = source.read(cx);
        let scope = pane.assistant_scope()?;
        let selection = pane.selected_entries();
        if req.name == "list_sftp_files" {
            let query = args["query"].as_str().unwrap_or("").to_lowercase();
            let mut items=pane.visible.iter().filter(|e|!e.parent&&e.name.to_lowercase().contains(&query)).take(101).map(|e|json!({"name":e.name,"selected":selection.iter().any(|s|s.path==e.path),"directory":e.directory,"size":e.size})).collect::<Vec<_>>();
            let truncated = items.len() > 100;
            items.truncate(100);
            return Ok(Work::Ready(
                json!({"scope":scope,"entries":items,"truncated":truncated}),
            ));
        }
        ensure!(args["scope"] == scope, "File pane changed.");
        let mut batch = Batch {
            panes: vec![(source.downgrade(), scope)],
            remote: pane.remote.as_ref().map(|r| r.options.clone()),
            files: Vec::new(),
        };
        let names = args["names"]
            .as_str()
            .or_else(|| args["name"].as_str())
            .context("Missing names.")?
            .lines()
            .collect::<Vec<_>>();
        let new_names = args["new_names"]
            .as_str()
            .unwrap_or("")
            .lines()
            .collect::<Vec<_>>();
        ensure!(
            !names.is_empty()
                && names.len() <= 32
                && names.iter().collect::<BTreeSet<_>>().len() == names.len(),
            "Invalid file count."
        );
        if req.name == "rename_sftp_files" {
            ensure!(
                names.len() == new_names.len()
                    && new_names.iter().collect::<BTreeSet<_>>().len() == names.len(),
                "Invalid rename targets."
            );
        }
        let mut dir = &pane.history.path;
        let extra = match req.name.as_str() {
            "transfer_sftp_files" => {
                let other = other.context("No destination pane.")?;
                let dest = other.read(cx);
                let scope = dest.assistant_scope()?;
                ensure!(
                    args["destination"] == scope && dest.remote.is_some() != pane.remote.is_some(),
                    "Invalid destination."
                );
                batch.panes.push((other.downgrade(), scope));
                if let Some(remote) = &dest.remote {
                    dir = &dest.history.path;
                    batch.remote = Some(remote.options.clone());
                    json!({"action":"upload","local_directory":pane.history.path})
                } else {
                    json!({"action":"download","local_directory":dest.history.path})
                }
            }
            "rename_sftp_files" => json!({"action":"rename","folder":args["folder"]}),
            "read_sftp_text" | "write_sftp_text" => {
                ensure!(
                    names.len() == 1 && args["name"] == names[0],
                    "Expected one file."
                );
                if req.name == "read_sftp_text" {
                    json!({"action":"read"})
                } else {
                    json!({"action":"write","before":args["before"],"after":args["after"]})
                }
            }
            _ => bail!("Unknown operation."),
        };
        for (i, name) in names.into_iter().enumerate() {
            let create = req.name == "write_sftp_text" && args["before"].is_null();
            ensure!(
                create
                    || selection.iter().any(|e| !e.directory
                        && !e.parent
                        && e.name == name
                        && e.native_path
                            .as_ref()
                            .is_none_or(|path| path.to_str() == Some(e.path.as_str()))),
                "Select the requested files first."
            );
            let mut file = extra.clone();
            file["name"] = json!(name);
            file["directory"] = json!(dir);
            if let Some(new_name) = new_names.get(i) {
                file["new_name"] = json!(new_name);
            }
            batch.files.push(file);
        }
        Ok(Work::Files(batch))
    }
}

impl Batch {
    async fn one(&self, file: Value, cancel: &Cancel) -> Result<Option<String>> {
        if let Some(options) = self.remote.clone() {
            let (request, _guard) = Request::new(Core::discover()?)?;
            smol::future::race(
                smol::unblock(move || request.assistant_file(&options, file)),
                async {
                    cancel.wait().await;
                    bail!("Cancelled.")
                },
            )
            .await
        } else {
            smol::unblock(move || {
                Ok(
                    serde_json::from_value::<nauterm_core::ai_capabilities::files::FileTask>(file)?
                        .local()?,
                )
            })
            .await
        }
    }

    pub(crate) async fn execute(&self, cancel: &Cancel) -> Result<Value> {
        let mut results = Vec::new();
        for file in &self.files {
            if cancel.cancelled() {
                break;
            }
            let name = &file["name"];
            match self.one(file.clone(), cancel).await {
                Ok(Some(text)) => return Ok(json!({"name":name,"text":text})),
                Ok(None) => results.push(json!({"name":name,"ok":true})),
                Err(_) => results.push(json!({"name":name,"ok":false})),
            }
        }
        let ok = results.len() == self.files.len() && results.iter().all(|item| item["ok"] == true);
        Ok(json!({"ok": ok, "results":results}))
    }

    pub(crate) fn refresh(&self, window: &mut Window, cx: &mut App) {
        for (pane, scope) in &self.panes {
            if let Some(pane) = pane.upgrade()
                && pane.read(cx).assistant_scope().ok().as_ref() == Some(scope)
            {
                pane.update(cx, |p, cx| p.refresh(window, cx));
            }
        }
    }
}
