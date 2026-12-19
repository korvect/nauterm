//! Capabilities available to the embedded assistant. A registry is an immutable
//! snapshot for one model request, not a grant to use a live resource.
pub mod files;
use serde::Deserialize;
use serde_json::{json, Value};
use std::{collections::BTreeMap, sync::LazyLock};

pub const RUN_TERMINAL_COMMAND: &str = "run_terminal_command";
pub const READ_TERMINAL_CONTEXT: &str = "read_terminal_context";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Effect {
    Read,
    Draft,
    Execute,
    Write,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Capability {
    pub label_key: String,
    pub effect: Effect,
    #[serde(default)]
    pub balanced: bool,
    pub description: String,
    pub parameters: Value,
}

static CATALOG: LazyLock<BTreeMap<String, Capability>> = LazyLock::new(|| {
    let mut catalog: BTreeMap<String, Capability> =
        serde_json::from_str(include_str!("../../../assets/config/ai-capabilities.json"))
            .expect("bundled AI capability definitions");
    // Both entry points edit the same fields. The token only applies to
    // drafts already inspected by the assistant.
    let mut fields = catalog["update_workspace_draft"].parameters["properties"]
        .as_object()
        .unwrap()
        .clone();
    fields.remove("draft_token");
    catalog.get_mut("open_workspace_editor").unwrap().parameters["properties"]
        .as_object_mut()
        .unwrap()
        .extend(fields);
    catalog
});

pub fn definition(name: &str) -> Option<&'static Capability> {
    CATALOG.get(name)
}

impl Capability {
    /// The catalog currently uses closed objects with string arguments. Fail
    /// closed if a future schema adds a type that has no validator yet.
    pub fn validate(&self, arguments: &Value) -> Result<(), &'static str> {
        let fields = arguments.as_object().ok_or("Expected tool arguments.")?;
        if self.parameters["required"]
            .as_array()
            .unwrap()
            .iter()
            .any(|key| !fields.contains_key(key.as_str().unwrap()))
        {
            return Err("A required tool argument is missing.");
        }
        if self.parameters["properties"]["resource_name"].is_object()
            && fields.contains_key("resource_id") == fields.contains_key("resource_name")
        {
            return Err("Specify exactly one resource ID or name.");
        }
        for (name, value) in fields {
            let schema = &self.parameters["properties"][name];
            let text = value.as_str().ok_or("Invalid tool argument type.")?;
            if schema["type"] != "string"
                // Empty previous contents mean an existing file, not a new one.
                || (name != "before" && text.trim().is_empty())
                || text.len() > 65536
                || text
                    .replace("\r\n", "\n")
                    .chars()
                    .any(|c| c.is_control() && !matches!(c, '\n' | '\t'))
                || schema["enum"]
                    .as_array()
                    .is_some_and(|choices| !choices.contains(value))
            {
                return Err("Invalid or unavailable tool argument.");
            }
        }
        Ok(())
    }
}

#[derive(Clone, Default, Debug)]
pub struct Registry(BTreeMap<&'static str, Capability>);

impl Registry {
    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    pub fn iter(&self) -> impl Iterator<Item = (&'static str, &Capability)> {
        self.0.iter().map(|(&name, entry)| (name, entry))
    }

    /// Single-terminal conversations can retain their original tool signature.
    /// The caller must still pin and validate the terminal lease on approval.
    pub fn current_terminal() -> Self {
        let mut registry = Self::default();
        let schema = registry.register(RUN_TERMINAL_COMMAND);
        schema["properties"]
            .as_object_mut()
            .unwrap()
            .remove("terminal_id");
        registry
    }

    fn register(&mut self, name: &'static str) -> &mut Value {
        &mut self
            .0
            .entry(name)
            .or_insert_with(|| CATALOG[name].clone())
            .parameters
    }

    pub fn with_sftp(mut self) -> Self {
        for name in [
            "list_sftp_files",
            "read_sftp_text",
            "write_sftp_text",
            "rename_sftp_files",
            "transfer_sftp_files",
        ] {
            self.register(name);
        }
        self
    }

    pub fn with_resources(mut self) -> Self {
        for name in [
            "search_workspace",
            "open_workspace_editor",
            "manage_workspace_record",
        ] {
            self.register(name);
        }
        self
    }

    pub fn with_workspace(self) -> Self {
        let mut registry = self.with_resources();
        for name in [
            "open_terminal",
            "read_workspace_draft",
            "update_workspace_draft",
        ] {
            registry.register(name);
        }
        registry
    }

    pub fn attached_terminals(ids: &[String], sources: &[&str]) -> Self {
        let mut registry = Self::default();
        if ids.is_empty() {
            return registry;
        }
        let command = registry.register(RUN_TERMINAL_COMMAND);
        command["properties"]["terminal_id"]["enum"] = json!(ids);
        command["required"]
            .as_array_mut()
            .unwrap()
            .push(json!("terminal_id"));
        if !sources.is_empty() {
            let read = registry.register(READ_TERMINAL_CONTEXT);
            read["properties"]["terminal_id"]["enum"] = json!(ids);
            read["properties"]["source"]["enum"] = json!(sources);
        }
        registry
    }

    pub fn validate(&self, name: &str, arguments: &Value) -> Result<Effect, &'static str> {
        let capability = self
            .0
            .get(name)
            .ok_or("This tool is unavailable in this conversation.")?;
        capability.validate(arguments)?;
        Ok(capability.effect)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tools_are_scoped_to_the_snapshot_and_requested_sources() {
        let mut command = json!({"command":"pwd","explanation":"Check the directory"});
        let single = Registry::current_terminal();
        let multi = Registry::attached_terminals(&["t1".into(), "t2".into()], &["selection"]);
        assert_eq!(
            single.validate(RUN_TERMINAL_COMMAND, &command),
            Ok(Effect::Execute)
        );
        assert!(multi.validate(RUN_TERMINAL_COMMAND, &command).is_err());
        command["terminal_id"] = json!("t2");
        assert!(single.validate(RUN_TERMINAL_COMMAND, &command).is_err());
        assert_eq!(
            multi.validate(RUN_TERMINAL_COMMAND, &command),
            Ok(Effect::Execute)
        );
        let mut read =
            json!({"source":"selection","explanation":"Compare buffers","terminal_id":"t1"});
        assert_eq!(
            multi.validate(READ_TERMINAL_CONTEXT, &read),
            Ok(Effect::Read)
        );
        read["source"] = json!("recent_output");
        assert!(multi.validate(READ_TERMINAL_CONTEXT, &read).is_err());
        command["terminal_id"] = json!("t3");
        assert!(multi.validate(RUN_TERMINAL_COMMAND, &command).is_err());
        assert!(Registry::attached_terminals(&[], &["selection"]).is_empty());
        assert!(Registry::default()
            .validate(RUN_TERMINAL_COMMAND, &command)
            .is_err());
    }

    #[test]
    fn balanced_mode_is_opt_in_and_never_grants_commands_or_file_access() {
        for (name, capability) in CATALOG.iter() {
            assert_eq!(
                capability.balanced,
                matches!(
                    name.as_str(),
                    "search_workspace"
                        | "open_terminal"
                        | "open_workspace_editor"
                        | "manage_workspace_record"
                        | "read_workspace_draft"
                        | "update_workspace_draft"
                        | "read_terminal_context"
                        | "list_sftp_files"
                ),
                "{name}"
            );
        }
    }

    #[test]
    fn direct_resource_actions_are_scoped_and_never_accept_secrets() {
        let terminal = Registry::current_terminal().with_resources();
        let editor = "open_workspace_editor";
        let create = json!({"resource":"host","resource_id":"new","address":"example.test","port":"22","explanation":"Create draft"});
        assert_eq!(terminal.validate(editor, &create), Ok(Effect::Draft));
        let edit = json!({"resource":"key","resource_name":"work","name":"renamed","explanation":"Rename"});
        assert_eq!(terminal.validate(editor, &edit), Ok(Effect::Draft));
        for invalid in [
            "resource_id",
            "password",
            "passphrase",
            "private_key",
            "public_key",
            "certificate",
            "draft_token",
            "pin",
        ] {
            let mut args = edit.clone();
            args[invalid] = json!("invalid");
            assert!(terminal.validate(editor, &args).is_err());
        }
        let read = json!({"explanation":"Inspect visible draft"});
        assert!(terminal.validate("read_workspace_draft", &read).is_err());
        assert_eq!(
            Registry::default()
                .with_workspace()
                .validate("read_workspace_draft", &read),
            Ok(Effect::Read)
        );
        for (resource, action) in [
            ("log", "replay"),
            ("known_host", "create_host"),
            ("log", "request_delete"),
        ] {
            let args = json!({"resource":resource,"resource_id":"1","action":action,"explanation":"Review"});
            assert_eq!(
                terminal.validate("manage_workspace_record", &args),
                Ok(Effect::Draft)
            );
        }
    }

    #[test]
    fn a_reviewed_empty_file_can_be_edited() {
        let registry = Registry::default().with_sftp();
        let args = json!({"pane":"left","scope":"fixture","name":"file","before":"","after":"new","explanation":"Set initial contents"});
        assert_eq!(
            registry.validate("write_sftp_text", &args),
            Ok(Effect::Write)
        );
    }

    #[test]
    fn invalid_arguments_cannot_become_proposals() {
        let registry = Registry::current_terminal();
        for args in [
            json!([]),
            json!({"command":"pwd"}),
            json!({"command":"x\u{1b}","explanation":"ok"}),
            json!({"command":"pwd","explanation":"ok","password":"x"}),
            json!({"command":2,"explanation":"ok"}),
        ] {
            assert!(registry.validate(RUN_TERMINAL_COMMAND, &args).is_err());
        }
        assert!(registry.validate("unknown", &json!({})).is_err());
    }
}
