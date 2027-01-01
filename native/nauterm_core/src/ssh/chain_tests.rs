use super::*;
use russh::{
    keys::ssh_key::{private::Ed25519Keypair, LineEnding, PrivateKey},
    server, Channel, MethodKind, MethodSet,
};
use tokio::net::{TcpListener, TcpStream};

const LOCAL: &str = "127.0.0.1";
fn key(seed: u8) -> PrivateKey {
    Ed25519Keypair::from_seed(&[seed; 32]).into()
}

struct Gateway {
    next: Option<u16>,
    method: MethodKind,
}
impl Gateway {
    fn reject(&self) -> server::Auth {
        server::Auth::Reject {
            proceed_with_methods: Some(MethodSet::from(&[self.method][..])),
            partial_success: false,
        }
    }
}
impl server::Handler for Gateway {
    type Error = russh::Error;
    async fn auth_none(&mut self, _: &str) -> Result<server::Auth, Self::Error> {
        Ok(self.reject())
    }
    async fn auth_password(
        &mut self,
        user: &str,
        password: &str,
    ) -> Result<server::Auth, Self::Error> {
        Ok(
            if self.method == MethodKind::Password && user == "gateway" && password == "fixture" {
                server::Auth::Accept
            } else {
                self.reject()
            },
        )
    }
    async fn auth_publickey(
        &mut self,
        user: &str,
        verified: server::VerifiedPublicKey<'_>,
    ) -> Result<server::Auth, Self::Error> {
        Ok(
            if self.method == MethodKind::PublicKey
                && user == "relay"
                && verified.public_key == key(9).public_key()
            {
                server::Auth::Accept
            } else {
                self.reject()
            },
        )
    }
    async fn auth_keyboard_interactive(
        &mut self,
        user: &str,
        _: &str,
        response: Option<server::Response<'_>>,
    ) -> Result<server::Auth, Self::Error> {
        if self.method != MethodKind::KeyboardInteractive || user != "destination" {
            return Ok(self.reject());
        }
        Ok(match response {
            None => server::Auth::Partial {
                name: "".into(),
                instructions: "".into(),
                prompts: vec![("Code: ".into(), false)].into(),
            },
            Some(mut answers) => {
                if answers.next().is_some_and(|a| a.as_ref() == b"test-code") {
                    server::Auth::Accept
                } else {
                    self.reject()
                }
            }
        })
    }
    async fn channel_open_direct_tcpip(
        &mut self,
        channel: Channel<server::Msg>,
        host: &str,
        port: u32,
        _: &str,
        _: u32,
        reply: server::ChannelOpenHandle,
        _: &mut server::Session,
    ) -> Result<(), Self::Error> {
        if let Some(next) = self
            .next
            .filter(|next| host == LOCAL && u32::from(*next) == port)
        {
            let mut socket = TcpStream::connect((LOCAL, next)).await.unwrap();
            reply.accept().await;
            tokio::spawn(async move {
                let _ =
                    tokio::io::copy_bidirectional(&mut channel.into_stream(), &mut socket).await;
            });
        }
        Ok(())
    }
}

pub(super) async fn listen(seed: u8, method: MethodKind, next: Option<u16>) -> u16 {
    let listener = TcpListener::bind((LOCAL, 0)).await.unwrap();
    let port = listener.local_addr().unwrap().port();
    tokio::spawn(async move {
        let mut server_config = server::Config::default();
        server_config.keys = vec![key(seed)];
        server_config.auth_rejection_time = Duration::ZERO;
        server_config.auth_rejection_time_initial = Some(Duration::ZERO);
        let config = Arc::new(server_config);
        while let Ok((stream, _)) = listener.accept().await {
            let config = config.clone();
            tokio::spawn(async move {
                if let Ok(session) =
                    server::run_stream(config, stream, Gateway { next, method }).await
                {
                    let _ = session.await;
                }
            });
        }
    });
    port
}

fn handler(port: u16, path: PathBuf, interaction: AuthenticationInteraction) -> SshClientHandler {
    SshClientHandler {
        host_key_verification: HostKeyVerification::with_interaction(interaction),
        host: LOCAL.into(),
        port,
        known_hosts_path: Some(path),
        host_key_trust_mode: HostKeyTrustMode::Strict,
        output: Default::default(),
        events: Default::default(),
        wakeup: Default::default(),
    }
}
pub(super) fn hop(port: u16, user: &str) -> JumpHost {
    JumpHost {
        host: LOCAL.into(),
        port,
        username: user.into(),
        password: None,
        private_key: None,
        certificate: None,
        passphrase: None,
        proxy: None,
        compatibility_mode: false,
    }
}

#[tokio::test]
async fn chain_mixed_methods_retry_and_independent_trust() {
    let destination = listen(3, MethodKind::KeyboardInteractive, None).await;
    let relay = listen(2, MethodKind::PublicKey, Some(destination)).await;
    let gateway = listen(1, MethodKind::Password, Some(relay)).await;
    let mut first = hop(gateway, "gateway");
    first.password = Some("wrong".into());
    let mut second = hop(relay, "relay");
    second.private_key = Some(key(9).to_openssh(LineEnding::LF).unwrap().to_string());
    let route = SshProxyConfig::chain(vec![first, second]).unwrap();
    let interaction = AuthenticationInteraction::default();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("known_hosts");
    let mut target = handler(destination, path.clone(), interaction.clone());
    // Even a caller carrying a previous one-off decision must confirm this target.
    target.host_key_trust_mode = HostKeyTrustMode::AcceptOnce;
    let events = target.events.clone();
    let connect = async {
        let mut handle = connect_ssh_with_timeout(
            ssh_client_config(false),
            LOCAL,
            destination,
            Some(&route),
            target.clone(),
        )
        .await?;
        authenticate(
            &mut handle,
            "destination",
            None,
            None,
            None,
            None,
            &events,
            &target.wakeup,
            &target.host_key_verification,
        )
        .await
        .map(|_| ())
    };
    let answer = async {
        let mut offset = 0;
        loop {
            let event = events.lock().unwrap().get(offset).cloned();
            if let Some(event) = event {
                offset += 1;
                if let Some(id) = event.authentication_request_id {
                    if event.kind == "host_key_unknown" {
                        let decision = if event.port == Some(relay) {
                            "once"
                        } else {
                            "save"
                        };
                        assert!(interaction.respond(id, Some(vec![decision.into()])));
                    } else {
                        assert!(interaction.respond_credentials(
                            id,
                            AuthenticationCredentials {
                                method: "password".into(),
                                password: Some("fixture".into()),
                                private_key: None,
                                certificate: None,
                                passphrase: None
                            }
                        ));
                    }
                }
                if let Some(challenge) = event.challenge {
                    assert!(interaction.respond(challenge.id, Some(vec!["test-code".into()])));
                }
            } else {
                tokio::time::sleep(Duration::from_millis(3)).await;
            }
        }
    };
    tokio::select! {
        result=connect=>result.unwrap(),
        _=answer=>unreachable!(),
        _=tokio::time::sleep(Duration::from_secs(6))=>panic!("events: {:?}",events.lock().unwrap().iter().map(|e|&e.kind).collect::<Vec<_>>()),
    }
    let events = events.lock().unwrap();
    assert_eq!(
        events.iter().filter_map(|e| e.chain).collect::<Vec<_>>(),
        [[1, 3], [2, 3], [3, 3]]
    );
    assert!(events.iter().any(|e| e.kind == "auth_password_rejected"));
    for (port, seed, expected) in [
        (gateway, 1, true),
        (relay, 2, false),
        (destination, 3, true),
    ] {
        assert_eq!(
            known_hosts::check_known_hosts_path(LOCAL, port, key(seed).public_key(), &path)
                .unwrap(),
            expected
        );
    }
}

#[tokio::test]
async fn chain_cancellation_refused_channel_and_changed_key() {
    let gateway = listen(1, MethodKind::Password, None).await;
    let mut first = hop(gateway, "gateway");
    first.password = Some("fixture".into());
    let route = SshProxyConfig::chain(vec![first]).unwrap();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("known_hosts");
    let interaction = AuthenticationInteraction::default();
    let target = handler(22, path.clone(), interaction.clone());
    let cancel = async {
        loop {
            let id = target
                .events
                .lock()
                .unwrap()
                .iter()
                .find_map(|e| e.authentication_request_id);
            if let Some(id) = id {
                assert!(interaction.respond(id, None));
                return;
            }
            tokio::time::sleep(Duration::from_millis(2)).await;
        }
    };
    let (result, ()) = tokio::time::timeout(Duration::from_secs(3), async {
        tokio::join!(chain::open(&route, &target), cancel)
    })
    .await
    .unwrap();
    assert!(result.err().unwrap().contains("cancelled"));
    assert!(!path.exists());
    learn_known_hosts_path_without_leading_blank(LOCAL, gateway, key(1).public_key(), &path)
        .unwrap();
    let error = chain::open(&route, &target).await.err().unwrap();
    assert!(
        error.contains("Chain 2 of 2") && error.contains("direct-tcpip"),
        "{error}"
    );
    fs::remove_file(&path).unwrap();
    learn_known_hosts_path_without_leading_blank(LOCAL, gateway, key(4).public_key(), &path)
        .unwrap();
    let error = chain::open(&route, &target).await.err().unwrap();
    assert!(error.contains("Chain 1 of 2"), "{error}");
    assert!(target
        .events
        .lock()
        .unwrap()
        .iter()
        .any(|e| e.kind == "host_key_changed"));
}

#[tokio::test(start_paused = true)]
async fn silent_gateway_times_out_without_connecting_to_target() {
    let listener = TcpListener::bind((LOCAL, 0)).await.unwrap();
    let port = listener.local_addr().unwrap().port();
    let route = SshProxyConfig::chain(vec![hop(port, "gateway")]).unwrap();
    let target = handler(22, PathBuf::new(), Default::default());
    let err = chain::open(&route, &target).await.err().unwrap();
    assert!(
        err.contains("Chain 1 of 2") && err.contains("timed out"),
        "{err}"
    );
    assert_eq!(
        target
            .events
            .lock()
            .unwrap()
            .iter()
            .filter_map(|e| e.chain)
            .collect::<Vec<_>>(),
        [[1, 2]]
    );
}

#[tokio::test]
async fn chain_local_forward_carries_traffic_in_both_directions() {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let echo = TcpListener::bind((LOCAL, 0)).await.unwrap();
    let echo_port = echo.local_addr().unwrap().port();
    let port = listen(2, MethodKind::Password, Some(echo_port)).await;
    let gateway = listen(1, MethodKind::Password, Some(port)).await;
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("known_hosts");
    for (seed, ssh_port) in [(1, gateway), (2, port)] {
        learn_known_hosts_path_without_leading_blank(
            LOCAL,
            ssh_port,
            key(seed).public_key(),
            &path,
        )
        .unwrap();
    }
    let mut first = hop(gateway, "gateway");
    first.password = Some("fixture".into());
    let route = SshProxyConfig::chain(vec![first]).unwrap();
    let mut manager = crate::port_forward::PortForwardManager::default();

    manager.start(crate::port_forward::PortForwardConfig {
        id: 9,
        forward_type: "local".into(),
        ssh_host: "127.0.0.1".into(),
        ssh_port: port,
        username: "gateway".into(),
        password: Some("fixture".into()),
        private_key: None,
        certificate: None,
        passphrase: None,
        known_hosts_path: Some(path.to_string_lossy().into_owned()),
        proxy: Some(route),
        ssh_compatibility_mode: false,
        bind_address: "127.0.0.1".into(),
        bind_port: 0,
        destination_host: Some("127.0.0.1".into()),
        destination_port: echo_port,
    });
    tokio::time::timeout(Duration::from_secs(4), async {
        while manager.status(9).state == "starting" {
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
    })
    .await
    .unwrap();
    assert_eq!(
        manager.status(9).state,
        "running",
        "{:?}",
        manager.status(9).error
    );

    tokio::time::timeout(Duration::from_secs(5), async {
        let mut client = TcpStream::connect((LOCAL, manager.status(9).bound_port.unwrap()))
            .await
            .unwrap();
        client.write_all(b"ping").await.unwrap();
        let (mut server, _) = echo.accept().await.unwrap();
        let mut data = [0; 4];
        server.read_exact(&mut data).await.unwrap();
        assert_eq!(&data, b"ping");
        server.write_all(b"pong").await.unwrap();
        client.read_exact(&mut data).await.unwrap();
        assert_eq!(&data, b"pong");
    })
    .await
    .unwrap();
    manager.stop(9);
}
