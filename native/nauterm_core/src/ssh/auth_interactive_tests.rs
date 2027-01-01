use super::*;
use russh::keys::ssh_key::{private::Ed25519Keypair, LineEnding};
use russh::{server, MethodKind, MethodSet};

struct TestClient;
impl client::Handler for TestClient {
    type Error = russh::Error;
    async fn check_server_key(
        &mut self,
        _: &russh::keys::PublicKeyOrCertificate,
    ) -> Result<bool, Self::Error> {
        Ok(true)
    }
}

struct TestServer {
    round: usize,
    require_key: bool,
    password_first: bool,
    empty_round: bool,
    allow_retry: bool,
}
fn methods(kinds: &[MethodKind], partial_success: bool) -> server::Auth {
    server::Auth::Reject {
        proceed_with_methods: Some(MethodSet::from(kinds)),
        partial_success,
    }
}
impl server::Handler for TestServer {
    type Error = russh::Error;
    async fn auth_none(&mut self, _: &str) -> Result<server::Auth, Self::Error> {
        Ok(methods(
            &[if self.require_key {
                MethodKind::PublicKey
            } else if self.password_first {
                MethodKind::Password
            } else {
                MethodKind::KeyboardInteractive
            }],
            false,
        ))
    }
    async fn auth_password(
        &mut self,
        _: &str,
        password: &str,
    ) -> Result<server::Auth, Self::Error> {
        assert_eq!(password, "configured-password");
        Ok(methods(&[MethodKind::KeyboardInteractive], true))
    }
    async fn auth_publickey_offered(
        &mut self,
        _: &str,
        _: server::PublicKeyOffer<'_>,
    ) -> Result<server::Auth, Self::Error> {
        Ok(server::Auth::Accept)
    }
    async fn auth_publickey(
        &mut self,
        _: &str,
        _: server::VerifiedPublicKey<'_>,
    ) -> Result<server::Auth, Self::Error> {
        Ok(methods(&[MethodKind::KeyboardInteractive], true))
    }
    async fn auth_keyboard_interactive(
        &mut self,
        _: &str,
        _: &str,
        response: Option<server::Response<'_>>,
    ) -> Result<server::Auth, Self::Error> {
        if let Some(response) = response {
            let responses: Vec<_> = response
                .map(|bytes| String::from_utf8(bytes.to_vec()).unwrap())
                .collect();
            let expected: Vec<String> = if self.empty_round && self.round == 1 {
                vec![]
            } else if self.round == 1 {
                vec!["account".into(), "private-password".into()]
            } else {
                vec!["123456".into()]
            };
            if responses != expected {
                return Ok(if self.allow_retry {
                    methods(&[MethodKind::KeyboardInteractive], false)
                } else {
                    methods(&[], false)
                });
            }
            if self.round == 2 {
                return Ok(server::Auth::Accept);
            }
        } else {
            self.round = 0;
        }
        self.round += 1;
        Ok(server::Auth::Partial {
            name: "Server authentication".into(),
            instructions: "Answer the server prompts".into(),
            prompts: if self.empty_round && self.round == 1 {
                vec![].into()
            } else if self.round == 1 {
                vec![("Account: ".into(), true), ("Password: ".into(), false)].into()
            } else {
                vec![("One-time password (OTP): ".into(), false)].into()
            },
        })
    }
}

#[derive(Clone, Copy, Debug)]
enum Answer {
    Correct,
    Wrong,
    WrongCodeThenCorrect,
    Cancel,
    DisconnectThenRespond,
    DisconnectWhileWaiting,
}

async fn exercise(
    require_key: bool,
    password_first: bool,
    empty_round: bool,
    answer: Answer,
    trusted: bool,
) {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    let key: russh::keys::ssh_key::PrivateKey = Ed25519Keypair::from_seed(&[5; 32]).into();
    let mut server_config = server::Config::default();
    server_config.keys = vec![key.clone()];
    server_config.auth_rejection_time = Duration::ZERO;
    server_config.auth_rejection_time_initial = Some(Duration::ZERO);
    let config = Arc::new(server_config);
    let (server_socket_tx, server_socket_rx) = tokio::sync::oneshot::channel();
    let retry_code = matches!(answer, Answer::WrongCodeThenCorrect);
    let server = tokio::spawn(async move {
        let (stream, _) = listener.accept().await.unwrap();
        let socket = stream.into_std().unwrap();
        let _ = server_socket_tx.send(socket.try_clone().unwrap());
        let stream = tokio::net::TcpStream::from_std(socket).unwrap();
        let session = server::run_stream(
            config,
            stream,
            TestServer {
                round: 0,
                require_key,
                password_first,
                empty_round,
                allow_retry: retry_code,
            },
        )
        .await
        .unwrap();
        let _ = session.await;
    });
    let interaction = AuthenticationInteraction::default();
    let verification = HostKeyVerification::with_interaction(interaction.clone());
    let stream = tokio::net::TcpStream::connect(address).await.unwrap();
    verification.watch_auth_socket(&stream);
    let mut handle =
        client::connect_stream(Arc::new(client::Config::default()), stream, TestClient)
            .await
            .unwrap();
    let server_socket = server_socket_rx.await.unwrap();
    let events = Arc::new(Mutex::new(Vec::new()));
    let wakeup = Arc::new(Mutex::new(None));
    if !trusted {
        verification.defer(SessionEvent::new("host_key_unknown", "Confirm host key"));
    }
    let encoded = key.to_openssh(LineEnding::LF).unwrap();
    let prepared =
        prepare_private_key(require_key.then_some(encoded.as_str()), &events, &wakeup).unwrap();
    let auth = authenticate(
        &mut handle,
        "testuser",
        prepared,
        None,
        None,
        password_first.then_some("configured-password"),
        &events,
        &wakeup,
        &verification,
    );
    let respond = async {
        if !trusted {
            return;
        }
        let mut last_id = 0;
        let mut rounds = 0;
        loop {
            let request = events
                .lock()
                .unwrap()
                .iter()
                .filter(|event| event.kind == "auth_interactive_request")
                .filter_map(|event| event.challenge.as_ref())
                .find(|request| request.id > last_id)
                .cloned();
            if let Some(request) = request {
                assert!(request.id > last_id);
                if matches!(answer, Answer::DisconnectWhileWaiting) {
                    server_socket.shutdown(std::net::Shutdown::Both).unwrap();
                    return;
                }
                if matches!(answer, Answer::DisconnectThenRespond) {
                    server_socket.shutdown(std::net::Shutdown::Both).unwrap();
                    // Russh stops reading the socket until AuthInfoResponse is sent.
                    assert!(interaction
                        .respond(request.id, Some(vec![String::new(); request.prompts.len()])));
                    return;
                }
                assert_eq!(request.name, "Server authentication");
                assert_eq!(request.retry, retry_code && rounds == 2);
                assert!(!interaction.respond(request.id + 100, Some(vec![])));
                let responses = if matches!(answer, Answer::Cancel) {
                    None
                } else if matches!(answer, Answer::Wrong) || (retry_code && rounds == 1) {
                    Some(vec!["incorrect-response".to_owned(); request.prompts.len()])
                } else if request.prompts.len() == 2 {
                    assert!(request.prompts[0].echo);
                    assert!(!request.prompts[1].echo);
                    Some(vec!["account".into(), "private-password".into()])
                } else if request.prompts.is_empty() {
                    Some(vec![])
                } else {
                    assert_eq!(request.prompts[0].prompt, "One-time password (OTP): ");
                    Some(vec!["123456".into()])
                };
                assert!(interaction.respond(request.id, responses));
                assert!(!interaction.respond(request.id, Some(vec![])));
                last_id = request.id;
                rounds += 1;
                let done = match answer {
                    Answer::Correct => rounds == if empty_round { 1 } else { 2 },
                    Answer::WrongCodeThenCorrect => rounds == 4,
                    _ => true,
                };
                if done {
                    return;
                }
            }
            tokio::time::sleep(Duration::from_millis(1)).await;
        }
    };
    let (result, ()) = tokio::time::timeout(Duration::from_secs(5), async {
        tokio::join!(auth, respond)
    })
    .await
    .unwrap_or_else(|_| panic!("authentication must not hang: key={require_key}, password={password_first}, empty={empty_round}, answer={answer:?}, trusted={trusted}"));
    if matches!(answer, Answer::DisconnectWhileWaiting) {
        assert!(result.as_ref().unwrap_err().contains("connection closed"));
    }
    let correct = matches!(answer, Answer::Correct | Answer::WrongCodeThenCorrect);
    assert_eq!(result.is_ok(), trusted && correct);
    let events = events.lock().unwrap();
    let serialized = serde_json::to_string(&*events).unwrap();
    for secret in ["private-password", "123456", "incorrect-response"] {
        assert!(!serialized.contains(secret));
    }
    if !trusted {
        assert!(!events
            .iter()
            .any(|event| event.kind == "auth_interactive_request"));
    } else if correct {
        if empty_round {
            let info = events
                .iter()
                .find(|event| event.kind == "auth_interactive_info")
                .unwrap();
            let notice = info.challenge.as_ref().unwrap();
            assert_eq!(notice.name, "Server authentication");
            assert_eq!(notice.instructions, "Answer the server prompts");
            assert!(notice.prompts.is_empty());
            assert!(!interaction.respond(notice.id, Some(vec![])));
        }
        assert_eq!(
            events
                .iter()
                .filter(|event| event.kind == "auth_success")
                .count(),
            1
        );
        if require_key || password_first {
            assert_eq!(
                events
                    .iter()
                    .filter(|event| event.kind == "auth_partial_success")
                    .count(),
                1
            );
        }
    } else {
        assert!(events
            .iter()
            .any(|event| event.kind == "auth_interactive_failed"));
    }
    drop(events);
    server.abort();
}

#[test]
fn keyboard_interactive_real_ssh_challenges() {
    tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .unwrap()
        .block_on(async {
            exercise(false, false, false, Answer::Correct, true).await;
            exercise(true, false, false, Answer::Correct, true).await;
            exercise(false, true, false, Answer::Correct, true).await;
            exercise(true, false, false, Answer::WrongCodeThenCorrect, true).await;
            exercise(false, false, true, Answer::Correct, true).await;
            exercise(false, false, false, Answer::Wrong, true).await;
            exercise(false, false, false, Answer::Cancel, true).await;
            exercise(false, false, false, Answer::DisconnectThenRespond, true).await;
            exercise(false, false, false, Answer::DisconnectWhileWaiting, true).await;
            exercise(false, false, false, Answer::Correct, false).await;
        });
}

#[test]
fn keyboard_interactive_transport_roundtrip_and_shutdown() {
    tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .unwrap()
        .block_on(async {
            for stop_while_pending in [false, true] {
                let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
                let address = listener.local_addr().unwrap();
                let mut server_config = server::Config::default();
                server_config.keys = vec![Ed25519Keypair::from_seed(&[6; 32]).into()];
                server_config.auth_rejection_time = Duration::ZERO;
                server_config.auth_rejection_time_initial = Some(Duration::ZERO);
                let config = Arc::new(server_config);
                let server = tokio::spawn(async move {
                    let (stream, _) = listener.accept().await.unwrap();
                    let session = server::run_stream(
                        config,
                        stream,
                        TestServer {
                            round: 0,
                            require_key: false,
                            password_first: false,
                            empty_round: false,
                            allow_retry: false,
                        },
                    )
                    .await
                    .unwrap();
                    let _ = session.await;
                });
                let known_hosts = std::env::temp_dir().join(format!(
                    "nauterm-kbd-{}-{}.known_hosts",
                    std::process::id(),
                    address.port()
                ));
                let mut transport = SshTransport::connect(
                    TerminalGeometry::new(80, 24),
                    TerminalOptions::default(),
                    "127.0.0.1",
                    address.port(),
                    "testuser",
                    None,
                    None,
                    None,
                    None,
                    known_hosts.to_str(),
                    HostKeyTrustMode::AcceptOnce,
                    None,
                    20,
                    "UTF-8",
                )
                .unwrap();
                let interaction = transport.authentication.clone();
                let last_id = tokio::time::timeout(Duration::from_secs(5), async {
                    loop {
                        for event in transport.drain_output().events {
                            if let Some(challenge) = event.challenge {
                                if stop_while_pending {
                                    return challenge.id;
                                }
                                let responses = if challenge.prompts.len() == 2 {
                                    vec!["account".into(), "private-password".into()]
                                } else {
                                    vec!["123456".into()]
                                };
                                assert!(transport
                                    .respond_to_authentication(challenge.id, Some(responses)));
                            }
                            if event.kind == "auth_success" {
                                return 0;
                            }
                            assert_ne!(event.kind, "auth_interactive_failed", "{}", event.message);
                            assert_ne!(event.kind, "error", "{}", event.message);
                        }
                        tokio::time::sleep(Duration::from_millis(1)).await;
                    }
                })
                .await
                .expect("SSH transport must deliver and accept challenges");
                drop(transport);
                assert!(
                    !interaction.respond(last_id, None),
                    "shutdown must clear the pending challenge"
                );
                server.abort();
            }
        });
}

// Responses are inspected after decoding on the server, independently of
// the client's event stream. Empty strings and zero answers are distinct.
struct Script {
    steps: std::collections::VecDeque<server::Auth>,
    received: mpsc::Sender<Vec<Vec<u8>>>,
}

impl server::Handler for Script {
    type Error = russh::Error;
    async fn auth_none(&mut self, _: &str) -> Result<server::Auth, Self::Error> {
        Ok(methods(&[MethodKind::KeyboardInteractive], false))
    }

    async fn auth_keyboard_interactive(
        &mut self,
        user: &str,
        submethods: &str,
        response: Option<server::Response<'_>>,
    ) -> Result<server::Auth, Self::Error> {
        assert_eq!(user, "fixture");
        assert!(submethods.is_empty());
        if let Some(answers) = response {
            self.received
                .send(answers.map(|value| value.to_vec()).collect())
                .unwrap();
        }
        match self.steps.pop_front() {
            Some(reply) => Ok(reply),
            None => std::future::pending().await,
        }
    }
}

fn questions(
    name: &'static str,
    instructions: &'static str,
    prompts: &[(&'static str, bool)],
) -> server::Auth {
    server::Auth::Partial {
        name: name.into(),
        instructions: instructions.into(),
        prompts: prompts
            .iter()
            .map(|(text, echo)| ((*text).into(), *echo))
            .collect::<Vec<_>>()
            .into(),
    }
}

async fn run_script(
    steps: Vec<server::Auth>,
    answers: &[&[&str]],
    expire: bool,
) -> (Result<(), String>, Vec<SessionEvent>, Vec<Vec<Vec<u8>>>) {
    let (received, rx) = mpsc::channel();
    let mut server_config = server::Config::default();
    server_config.keys = vec![Ed25519Keypair::from_seed(&[7; 32]).into()];
    server_config.auth_rejection_time = Duration::ZERO;
    server_config.auth_rejection_time_initial = Some(Duration::ZERO);
    let config = Arc::new(server_config);
    let (client_io, server_io) = tokio::io::duplex(65536);
    let server = tokio::spawn(async move {
        let session = server::run_stream(
            config,
            server_io,
            Script {
                steps: steps.into(),
                received,
            },
        )
        .await
        .unwrap();
        let _ = session.await;
    });
    let mut handle =
        client::connect_stream(Arc::new(client::Config::default()), client_io, TestClient)
            .await
            .unwrap();
    let events = Arc::new(Mutex::new(Vec::new()));
    let wakeup = Arc::new(Mutex::new(None));
    let interaction = AuthenticationInteraction::default();
    let trust = HostKeyVerification::with_interaction(interaction.clone());
    let auth = authenticate(
        &mut handle,
        "fixture",
        None,
        None,
        None,
        Some("saved-fixture-password"),
        &events,
        &wakeup,
        &trust,
    );
    let inputs = async {
        let mut index = 0;
        loop {
            let request = events
                .lock()
                .unwrap()
                .iter()
                .filter(|event| event.kind == "auth_interactive_request")
                .nth(index)
                .and_then(|event| event.challenge.clone());
            if let Some(request) = request {
                let Some(values) = answers.get(index) else {
                    break;
                };
                assert_eq!(request.prompts.len(), values.len());
                assert!(!interaction.respond(request.id, Some(vec![])));
                assert!(interaction.respond(
                    request.id,
                    Some(values.iter().map(|s| s.to_string()).collect())
                ));
                index += 1;
            }
            tokio::time::sleep(Duration::from_millis(1)).await;
        }
    };
    tokio::pin!(auth);
    let result = tokio::select! {
        result=&mut auth => result,
        _=inputs => auth.await,
        _=tokio::time::sleep(Duration::from_secs(if expire { 125 } else { 5 }))=>panic!("authentication hung"),
    };
    let events = events.lock().unwrap().clone();
    for event in &events {
        if let Some(c) = &event.challenge {
            assert!(!interaction.respond(c.id, Some(vec![String::new(); c.prompts.len()])));
        }
    }
    server.abort();
    (result, events, rx.try_iter().collect())
}

#[test]
fn interactive_wire_counts_utf8_echo_retries_and_expired_password() {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap()
        .block_on(async {
            let five = || {
                questions(
                    "多字段",
                    "Unicode: 测试\nSecond line",
                    &[
                        ("名称:", true),
                        ("Second:", false),
                        ("Third:", true),
                        ("Fourth:", false),
                        ("Fifth:", true),
                    ],
                )
            };
            let answers: &[&[&str]] = &[
                &["", "", "", "", ""],
                &["测试", " 2 ", "é", "e\u{301}", "🦀"],
                &[""],
                &["old"],
                &["new", "new"],
            ];
            let (result, events, received) = run_script(
                vec![
                    questions("", "", &[]),
                    questions("Information only", "Read this first", &[]),
                    five(),
                    methods(&[MethodKind::KeyboardInteractive], false),
                    five(),
                    questions("", "", &[("", false)]),
                    questions("Password Authentication", "", &[("Password: ", false)]),
                    questions(
                        "Password Expired",
                        "Your password has expired.",
                        &[("New password:", false), ("Confirm:", false)],
                    ),
                    questions("Password changed", "Done", &[]),
                    server::Auth::Accept,
                ],
                answers,
                false,
            )
            .await;
            result.unwrap();
            let mut expected = vec![vec![], vec![]];
            expected.extend(
                answers
                    .iter()
                    .map(|round| round.iter().map(|s| s.as_bytes().to_vec()).collect()),
            );
            expected.push(vec![]);
            assert_eq!(received, expected);
            let forms: Vec<_> = events
                .iter()
                .filter(|e| e.kind == "auth_interactive_request")
                .map(|e| e.challenge.as_ref().unwrap())
                .collect();
            assert_eq!(forms.len(), 5);
            assert!(forms[1].retry);
            assert_eq!(forms[0].name, "多字段");
            assert_eq!(forms[0].instructions, "Unicode: 测试\nSecond line");
            assert_eq!(
                forms[0]
                    .prompts
                    .iter()
                    .map(|p| (p.prompt.as_str(), p.echo))
                    .collect::<Vec<_>>(),
                [
                    ("名称:", true),
                    ("Second:", false),
                    ("Third:", true),
                    ("Fourth:", false),
                    ("Fifth:", true)
                ]
            );
            assert_eq!(forms[2].prompts[0].prompt, "");
            assert_eq!(forms[3].prompts[0].prompt, "Password: ");
            assert_eq!(
                events
                    .iter()
                    .filter(|e| e.kind == "auth_interactive_info")
                    .count(),
                2
            );
        });
}

#[tokio::test]
async fn interactive_response_lengths_round_trip_without_truncating_utf8() {
    // RFC 4253 §6.1 guarantees support for 32768-byte payloads. One answer
    // adds a message byte, a u32 count and a u32 string length. This is not
    // a per-answer limit, so exercise both sides of the boundary.
    let lengths = [1, 255, 256, 1023, 1024, 1025, 32_758, 32_759, 32_760];
    let values: Vec<_> = lengths
        .into_iter()
        .map(|len| {
            let mut text = "测".repeat(len / 3);
            text.push_str(&" ".repeat(len % 3));
            text
        })
        .collect();
    let rounds: Vec<_> = values.iter().map(|s| [s.as_str()]).collect();
    let answers: Vec<_> = rounds.iter().map(|round| round.as_slice()).collect();
    let mut steps: Vec<_> = lengths
        .iter()
        .map(|_| questions("", "", &[("Response:", false)]))
        .collect();
    steps.push(server::Auth::Accept);
    let (result, _, received) = run_script(steps, &answers, false).await;
    result.unwrap();
    assert_eq!(received.len(), lengths.len());
    for ((round, expected), len) in received.iter().zip(values).zip(lengths) {
        assert_eq!(round.len(), 1);
        assert_eq!(round[0].len(), len);
        assert!(
            round[0] == expected.as_bytes(),
            "mismatched {len}-byte answer"
        );
    }
}

#[tokio::test]
async fn interactive_saved_password_never_hides_an_informative_round() {
    let password = || questions("", "", &[("Password: ", false)]);
    let (result, _, received) =
        run_script(vec![password(), server::Auth::Accept], &[], false).await;
    result.unwrap();
    assert_eq!(received, vec![vec![b"saved-fixture-password".to_vec()]]);
    let (result, events, received) = run_script(
        vec![
            questions("", "Use a temporary password", &[]),
            password(),
            server::Auth::Accept,
        ],
        &[&["entered"]],
        false,
    )
    .await;
    result.unwrap();
    assert_eq!(received, vec![vec![], vec![b"entered".to_vec()]]);
    assert!(events
        .iter()
        .any(|event| event.kind == "auth_interactive_request"));
}

#[test]
fn interactive_immediate_outcomes_and_timeouts() {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .start_paused(true)
        .build()
        .unwrap()
        .block_on(async {
            let (result, _, received) = run_script(vec![server::Auth::Accept], &[], false).await;
            result.unwrap();
            assert!(received.is_empty());
            let reject = || methods(&[MethodKind::KeyboardInteractive], false);
            let (result, _, received) = run_script(vec![reject()], &[], false).await;
            assert!(result.unwrap_err().contains("rejected"));
            assert!(received.is_empty());
            let (result, events, received) = run_script(
                vec![questions("Notice", "Denied", &[]), reject()],
                &[],
                false,
            )
            .await;
            assert!(result.unwrap_err().contains("rejected"));
            assert!(events.iter().any(|e| e.kind == "auth_interactive_info"));
            assert_eq!(received, vec![Vec::<Vec<u8>>::new()]);
            let (result, _, received) = run_script(
                vec![questions("", "", &[("Response:", false)])],
                &[&["answered"]],
                true,
            )
            .await;
            assert!(result.unwrap_err().contains("timed out"));
            assert_eq!(received, vec![vec![b"answered".to_vec()]]);
            for steps in [vec![], vec![questions("", "", &[("Response:", false)])]] {
                let (result, events, received) = run_script(steps, &[], true).await;
                assert!(result.unwrap_err().contains("timed out"));
                assert!(events.iter().any(|e| e.kind == "auth_interactive_failed"));
                assert!(received.is_empty());
            }
        });
}

#[test]
fn server_text_filters_control_characters_without_rewriting_labels() {
    assert_eq!(
        super::super::auth_interactive::display_text("名称:\t\r\n\u{1b}\0\u{9b}"),
        "名称:\t\r\n���"
    );
}
