use super::*;
use tokio::io::{AsyncRead, AsyncWrite};

#[derive(Clone, Deserialize, serde::Serialize)]
pub struct JumpHost {
    pub host: String,
    pub port: u16,
    pub username: String,
    pub password: Option<String>,
    pub private_key: Option<String>,
    pub certificate: Option<String>,
    pub passphrase: Option<String>,
    pub compatibility_mode: bool,
    pub proxy: Option<SshProxyConfig>,
}
impl Drop for JumpHost {
    fn drop(&mut self) {
        self.password.zeroize();
        self.private_key.zeroize();
        self.passphrase.zeroize();
    }
}
impl std::fmt::Debug for SshProxyConfig {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("SshProxyConfig")
            .field("type", &self.proxy_type)
            .field("hop_count", &self.jump_hosts.len())
            .finish_non_exhaustive()
    }
}
impl SshProxyConfig {
    pub fn chain(jump_hosts: Vec<JumpHost>) -> Option<Self> {
        let first = jump_hosts.first()?;
        Some(Self {
            trusted_keys: Default::default(),
            proxy_type: "ssh".into(),
            host: first.host.clone(),
            port: first.port,
            username: None,
            password: None,
            jump_hosts,
        })
    }
}

pub(crate) trait Stream: AsyncRead + AsyncWrite + Unpin + Send {}
impl<T: AsyncRead + AsyncWrite + Unpin + Send> Stream for T {}
type Tunnel = Box<dyn Stream>;
type Handle = client::Handle<SshClientHandler>;

async fn deadline<T>(
    operation: &str,
    future: impl Future<Output = Result<T, String>>,
) -> Result<T, String> {
    tokio::time::timeout(SSH_CONNECT_TIMEOUT, future)
        .await
        .map_err(|_| {
            format!(
                "{operation} timed out after {} seconds",
                SSH_CONNECT_TIMEOUT.as_secs()
            )
        })?
}

pub(super) async fn handshake(
    config: Arc<client::Config>,
    stream: Tunnel,
    handler: SshClientHandler,
    trusted: Option<&(String, bool)>,
) -> Result<Handle, String> {
    let verification = handler.host_key_verification.clone();
    let mut handle = deadline("SSH handshake", async {
        client::connect_stream(config, stream, handler.clone())
            .await
            .map_err(|e| format!("SSH handshake failed: {e}"))
    })
    .await?;
    let pending = verification.pending.lock().unwrap().take();
    if let Some(event) = pending {
        let save = if let Some(interaction) = &verification.interaction {
            interaction
                .confirm_key(event, &mut handle, &handler.events, &handler.wakeup)
                .await?
        } else if let Some((fingerprint, save)) = trusted {
            if event.fingerprint.as_ref() != Some(fingerprint) {
                push_event(
                    &handler.events,
                    &handler.wakeup,
                    SessionEvent::new(
                        "host_key_changed",
                        "SSH host key changed since confirmation.".to_owned(),
                    )
                    .with_host_port(&handler.host, handler.port),
                );
                return Err("SSH host key changed since confirmation.".into());
            }
            *save
        } else {
            push_event(&handler.events, &handler.wakeup, event);
            return Err(format!(
                "Verify the SSH host key for {}:{} before connecting",
                handler.host, handler.port
            ));
        };
        let key = verification
            .pending_key
            .lock()
            .unwrap()
            .take()
            .ok_or("Missing SSH host key")?;
        let path = handler
            .known_hosts_path
            .as_ref()
            .ok_or("Missing known_hosts path")?;
        if save
            && !known_hosts::check_known_hosts_path(&handler.host, handler.port, &key, path)
                .map_err(|e| e.to_string())?
        {
            learn_known_hosts_path_without_leading_blank(&handler.host, handler.port, &key, path)?;
        }
        push_event(
            &handler.events,
            &handler.wakeup,
            SessionEvent::new(
                if save {
                    "host_key_accepted"
                } else {
                    "host_key_accepted_for_session"
                },
                format!("Trusted host key for {}:{}.", handler.host, handler.port),
            )
            .with_host_port(&handler.host, handler.port)
            .with_fingerprint(&key.fingerprint(HashAlg::Sha256).to_string()),
        );
    }
    Ok(handle)
}

fn stage(
    target: &SshClientHandler,
    index: usize,
    total: usize,
    host: &str,
    port: u16,
    username: &str,
) -> String {
    let label = format!("Chain {index} of {total} ({host}:{port})");
    let mut event = SessionEvent::new("connect_start", format!("{label}: connecting."))
        .with_host_port(host, port)
        .with_username(username);
    event.chain = Some([index, total]);
    push_event(&target.events, &target.wakeup, event);
    label
}

async fn login(
    hop: &JumpHost,
    trusted: Option<&(String, bool)>,
    target: &SshClientHandler,
    stream: Option<Tunnel>,
) -> Result<Handle, String> {
    let verification = target
        .host_key_verification
        .interaction
        .clone()
        .map(HostKeyVerification::with_interaction)
        .unwrap_or_default();
    let handler = SshClientHandler {
        host_key_verification: verification.clone(),
        host: hop.host.clone(),
        port: hop.port,
        known_hosts_path: target.known_hosts_path.clone(),
        host_key_trust_mode: HostKeyTrustMode::Strict,
        output: Arc::new(Mutex::new(Vec::new())),
        events: target.events.clone(),
        wakeup: target.wakeup.clone(),
    };
    let stream = match stream {
        Some(stream) => stream,
        None => {
            let tcp = deadline(
                "Gateway connection",
                connect_ssh_tcp_stream(&hop.host, hop.port, hop.proxy.as_ref()),
            )
            .await?;
            verification.watch_auth_socket(&tcp);
            Box::new(tcp) as Tunnel
        }
    };
    let mut handle = handshake(
        ssh_client_config(hop.compatibility_mode),
        stream,
        handler,
        trusted,
    )
    .await?;
    let username = if hop.username.is_empty() {
        let interaction = verification
            .interaction
            .as_ref()
            .ok_or("A username is required for this jump host")?;
        let challenge = KeyboardInteractiveChallenge::new(
            String::new(),
            String::new(),
            vec![client::Prompt {
                prompt: "Username".into(),
                echo: true,
            }],
            false,
        );
        tokio::time::timeout(
            Duration::from_secs(120),
            interaction.request(&mut handle, challenge, &target.events, &target.wakeup, None),
        )
        .await
        .map_err(|_| "Username prompt timed out")??
        .pop()
        .filter(|s| !s.trim().is_empty())
        .ok_or("Missing SSH username")?
    } else {
        hop.username.clone()
    };
    let key = prepare_private_key(hop.private_key.as_deref(), &target.events, &target.wakeup)?;
    let auth = authenticate(
        &mut handle,
        &username,
        key,
        hop.certificate.as_deref(),
        hop.passphrase.as_deref(),
        hop.password.as_deref(),
        &target.events,
        &target.wakeup,
        &verification,
    );
    tokio::time::timeout(Duration::from_secs(120), auth)
        .await
        .map_err(|_| "SSH jump host authentication timed out")??;
    Ok(handle)
}

// Each channel stream owns its parent session sender. Dropping the innermost
// stream tears the route down without opening a local listener or a remote shell.
pub(super) async fn open(
    route: &SshProxyConfig,
    target: &SshClientHandler,
) -> Result<Tunnel, String> {
    let total = route.jump_hosts.len() + 1;
    let mut tunnel = None;
    let mut label = stage(
        target,
        1,
        total,
        &route.host,
        route.port,
        &route.jump_hosts[0].username,
    );
    for (index, hop) in route.jump_hosts.iter().enumerate() {
        let handle = login(
            hop,
            route
                .trusted_keys
                .get(&format!("{}:{}:{}", index + 1, hop.host, hop.port)),
            target,
            tunnel.take(),
        )
        .await
        .map_err(|e| format!("{label}: {e}"))?;
        let (host, port, username) = route
            .jump_hosts
            .get(index + 1)
            .map(|next| (next.host.as_str(), next.port, next.username.as_str()))
            .unwrap_or((&target.host, target.port, ""));
        label = stage(target, index + 2, total, host, port, username);
        let channel = deadline("direct-tcpip", async {
            handle
                .channel_open_direct_tcpip(host, port.into(), "127.0.0.1", 0)
                .await
                .map_err(|e| format!("direct-tcpip failed: {e}"))
        })
        .await
        .map_err(|e| format!("{label} via {}:{}: {e}", hop.host, hop.port))?;
        tunnel = Some(Box::new(channel.into_stream()) as Tunnel);
    }
    tunnel.ok_or_else(|| "Empty SSH jump chain".into())
}

pub(crate) async fn forward_stream(
    host: &str,
    port: u16,
    proxy: Option<&SshProxyConfig>,
    path: Option<&str>,
) -> Result<Tunnel, String> {
    if let Some(route) = proxy.filter(|p| !p.jump_hosts.is_empty()) {
        let target = SshClientHandler {
            host_key_verification: HostKeyVerification::default(),
            host: host.into(),
            port,
            known_hosts_path: path.map(PathBuf::from),
            host_key_trust_mode: HostKeyTrustMode::Strict,
            output: Default::default(),
            events: Default::default(),
            wakeup: Default::default(),
        };
        open(route, &target).await
    } else {
        Ok(Box::new(connect_ssh_tcp_stream(host, port, proxy).await?))
    }
}
