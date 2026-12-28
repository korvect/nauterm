//! Saved routes contain only stable UUIDs. Resolve secrets just before connection,
//! including after a sync where local row IDs can all be different.
use super::*;
use crate::ssh::{JumpHost, SshProxyConfig};
use rusqlite::{Error, Result};
use std::collections::HashSet;

fn invalid(message: impl Into<String>) -> Error {
    Error::InvalidParameterName(message.into())
}

fn route(host: &HostEntry) -> Result<Vec<String>> {
    match host.config.get("ssh").and_then(|ssh| ssh.get("jump_hosts")) {
        None => Ok(Vec::new()),
        Some(ids) => {
            serde_json::from_value(ids.clone()).map_err(|_| invalid("Invalid SSH jump host list"))
        }
    }
}

impl NautermDatabase {
    fn chain_hosts(&self, target: &HostEntry) -> Result<Vec<HostEntry>> {
        let ids = route(target)?;
        if ids.is_empty() {
            return Ok(Vec::new());
        }
        if target.host_type != HostType::Remote || target.ssh_enabled != Some(true) {
            return Err(invalid("Only SSH targets support jump hosts"));
        }
        if target.proxy_id.is_some() || target.proxy_uuid.is_some() {
            return Err(invalid(
                "Configure the proxy on the first SSH jump host instead",
            ));
        }
        let mut seen = HashSet::new();
        let mut result = Vec::new();
        for (index, uuid) in ids.iter().enumerate() {
            if uuid.is_empty() || !seen.insert(uuid) || target.uuid.as_ref() == Some(uuid) {
                return Err(invalid("Circular or duplicate SSH jump host"));
            }
            let id: i64 = self
                .connection
                .query_row(
                    "SELECT id FROM hosts WHERE uuid=? AND deleted_at IS NULL",
                    [uuid],
                    |row| row.get(0),
                )
                .optional()?
                .ok_or_else(|| invalid(format!("SSH jump host {} is unavailable", index + 1)))?;
            let host = self
                .get_host(id)?
                .ok_or_else(|| invalid("SSH jump host no longer exists"))?;
            if target.id == Some(id)
                || host.host_type != HostType::Remote
                || host.ssh_enabled != Some(true)
                || host.host.as_deref().unwrap_or_default().trim().is_empty()
                || !(1..=65535).contains(&host.port.unwrap_or(22))
            {
                return Err(invalid(format!("Invalid SSH jump host {}", index + 1)));
            }
            // A hop with a route of its own must use the same explicit prefix.
            // This also rejects indirect cycles without recursive traversal.
            let prefix = route(&host)?;
            if !prefix.is_empty() && prefix != ids[..index] {
                return Err(invalid(format!(
                    "SSH jump host {} requires a different preceding chain",
                    index + 1
                )));
            }
            if index > 0 && (host.proxy_id.is_some() || host.proxy_uuid.is_some()) {
                return Err(invalid("Only the first SSH jump host can use a proxy"));
            }
            result.push(host);
        }
        Ok(result)
    }
    pub(super) fn validate_ssh_chain(&self, host: &HostEntry) -> Result<()> {
        self.chain_hosts(host).map(|_| ())
    }
    pub fn resolve_ssh_chain(&self, target: &HostEntry) -> Result<Option<SshProxyConfig>> {
        let mut hops = Vec::new();
        for host in self.chain_hosts(target)? {
            let identity = host
                .identity_id
                .map(|id| self.get_identity(id))
                .transpose()?
                .flatten();
            let key_id = identity.as_ref().and_then(|i| i.key_id).or(host.key_id);
            let key = key_id.map(|id| self.get_key(id)).transpose()?.flatten();
            let username = identity
                .as_ref()
                .and_then(|i| i.username.clone())
                .filter(|u| !u.trim().is_empty())
                .or(host.username)
                .unwrap_or_default();
            let password = identity.map_or(host.password, |i| i.password);
            let proxy = if let Some(id) = host.proxy_id {
                let p = self
                    .get_proxy(id)?
                    .ok_or_else(|| invalid("Missing gateway proxy"))?;
                let i = p
                    .identity_id
                    .map(|id| self.get_identity(id))
                    .transpose()?
                    .flatten();
                Some(
                    crate::ssh::normalize_proxy_config(SshProxyConfig {
                        proxy_type: p.r#type,
                        host: p.host,
                        port: u16::try_from(p.port).unwrap_or_default(),
                        username: p.username.or_else(|| i.as_ref()?.username.clone()),
                        password: p.password.or_else(|| i?.password),
                        trusted_keys: Default::default(),
                        jump_hosts: vec![],
                    })
                    .ok_or_else(|| invalid("Invalid gateway proxy"))?,
                )
            } else if host.proxy_uuid.is_some() {
                return Err(invalid("Missing gateway proxy"));
            } else {
                None
            };
            hops.push(JumpHost {
                host: host.host.unwrap().trim().to_owned(),
                port: host.port.unwrap_or(22) as u16,
                username: username.trim().to_owned(),
                password,
                private_key: key.as_ref().and_then(|k| k.private_key.clone()),
                certificate: key.as_ref().and_then(|k| k.certificate.clone()),
                passphrase: key.and_then(|k| k.passphrase),
                compatibility_mode: host
                    .config
                    .get("ssh")
                    .and_then(|ssh| ssh.get("compatibility_mode"))
                    .and_then(Value::as_bool)
                    .unwrap_or(false),
                proxy,
            });
        }
        Ok(SshProxyConfig::chain(hops))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn long_saved_routes_keep_their_explicit_order_and_recheck_ssh_support() {
        let mut db = NautermDatabase::open_in_memory().unwrap();
        let mut ids = Vec::new();
        for n in 0..16 {
            let host: HostEntry = serde_json::from_value(json!({
                "type":"remote","name":format!("hop-{n}"),"host":format!("hop-{n}.test"),
                "ssh_enabled":true, "port":22
            }))
            .unwrap();
            let id = db.save_host(&host).unwrap();
            ids.push(db.get_host(id).unwrap().unwrap().uuid.unwrap());
        }
        ids.reverse();
        let target: HostEntry = serde_json::from_value(json!({
            "type":"remote","name":"destination","host":"destination.test",
            "ssh_enabled":true,"port":22,"config":{"ssh":{"jump_hosts":ids}}
        }))
        .unwrap();
        let id = db.save_host(&target).unwrap();
        let loaded = db.get_host(id).unwrap().unwrap();
        let chain = db.resolve_ssh_chain(&loaded).unwrap().unwrap();
        assert_eq!(chain.jump_hosts.len(), 16);
        for (index, hop) in chain.jump_hosts.iter().enumerate() {
            assert_eq!(hop.host, format!("hop-{}.test", 15 - index));
        }
        let mut changed = db.chain_hosts(&loaded).unwrap().remove(7);
        changed.ssh_enabled = Some(false);
        changed.telnet_enabled = Some(true);
        db.save_host(&changed).unwrap();
        assert!(db.resolve_ssh_chain(&loaded).is_err());
        assert!(db.save_host(&loaded).is_err());
    }

    #[test]
    fn saved_chain_is_ordered_and_validated_again_when_resolved() {
        let dir = tempfile::tempdir().unwrap();
        let mut db = NautermDatabase::open_in_memory().unwrap();
        let mut saved = vec![];
        for name in ["gateway", "relay", "target"] {
            let entry: HostEntry = serde_json::from_value(json!({
                "type":"remote","name":name,"host":name,"username":name,"ssh_enabled":true,"port":22
            }))
            .unwrap();
            let id = db.save_host(&entry).unwrap();
            saved.push(db.get_host(id).unwrap().unwrap());
        }
        let [mut gateway, relay, mut target]: [HostEntry; 3] = saved.try_into().ok().unwrap();
        assert!(db.resolve_ssh_chain(&target).unwrap().is_none());
        for ids in [
            json!([gateway.uuid, gateway.uuid]),
            json!([target.uuid]),
            json!(["missing"]),
            json!(true),
        ] {
            target
                .config
                .insert("ssh".into(), json!({"jump_hosts":ids}));
            assert!(db.save_host(&target).is_err());
        }
        target.config.insert(
            "ssh".into(),
            json!({"jump_hosts":[gateway.uuid,relay.uuid],"compatibility_mode":true}),
        );
        let id = db.save_host(&target).unwrap();
        let loaded = db.get_host(id).unwrap().unwrap();
        assert_eq!(loaded.config, target.config);
        let chain = db.resolve_ssh_chain(&loaded).unwrap().unwrap();
        assert_eq!(
            chain
                .jump_hosts
                .iter()
                .map(|h| h.host.as_str())
                .collect::<Vec<_>>(),
            ["gateway", "relay"]
        );
        let file = dir.path().join("sync.enc");
        db.sync_local_file(file.to_str().unwrap(), "Route sync fixture 1!")
            .unwrap();
        let mut other = NautermDatabase::open_in_memory().unwrap();
        other
            .sync_local_file(file.to_str().unwrap(), "Route sync fixture 1!")
            .unwrap();
        let id = other
            .connection
            .query_row("SELECT id FROM hosts WHERE uuid=?", [&target.uuid], |row| {
                row.get(0)
            })
            .unwrap();
        let synced = other.get_host(id).unwrap().unwrap();
        assert_eq!(synced.config, target.config);
        assert_eq!(
            other
                .resolve_ssh_chain(&synced)
                .unwrap()
                .unwrap()
                .jump_hosts
                .len(),
            2
        );
        gateway
            .config
            .insert("ssh".into(), json!({"jump_hosts":[target.uuid]}));
        assert!(db.save_host(&gateway).is_err());
        db.delete_host(relay.id.unwrap()).unwrap();
        assert!(db.resolve_ssh_chain(&loaded).is_err());
    }
}
