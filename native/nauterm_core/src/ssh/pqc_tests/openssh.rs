use super::*;
use crate::ssh::keygen::{self, KeyType, PrivateKeyCipher};
use std::net::{Ipv4Addr, TcpListener};
use std::os::unix::fs::PermissionsExt;
use std::process::{Child, Command, Output, Stdio};

const TEST_PASSPHRASE: &str = "temporary interop passphrase";

struct OpenSshServer(Child);

impl Drop for OpenSshServer {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

fn successful(output: Output) -> String {
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr),
    );
    String::from_utf8(output.stdout).unwrap()
}

#[test]
#[ignore = "requires a locally built OpenSSH 10.6 in NAUTERM_OPENSSH_STABLE_DIR"]
fn mldsa44_ed25519_interoperates_with_openssh() {
    exercise(
        "NAUTERM_OPENSSH_STABLE_DIR",
        KeyType::Mldsa44Ed25519,
        "mldsa44-ed25519",
    );
}

#[test]
#[ignore = "requires a locally built OpenSSH 10.7 in NAUTERM_OPENSSH_10_7_DIR"]
fn mldsa87_p384_interoperates_with_openssh() {
    exercise(
        "NAUTERM_OPENSSH_10_7_DIR",
        KeyType::Mldsa87P384,
        "mldsa87-p384",
    );
}

fn exercise(binary_dir_env: &str, kind: KeyType, key_type: &str) {
    let binary_dir = PathBuf::from(std::env::var_os(binary_dir_env).unwrap());
    let fixture = tempfile::tempdir().unwrap();
    let work = fixture.path();
    let host_key = keygen::generate(
        KeyType::Ed25519,
        None,
        "Test host",
        "",
        PrivateKeyCipher::default(),
        1,
    )
    .unwrap();
    let host_path = work.join("host_key");
    let authorized_path = work.join("authorized_keys");
    fs::write(&host_path, &host_key.private_key).unwrap();
    fs::set_permissions(&host_path, fs::Permissions::from_mode(0o600)).unwrap();
    let trusted = russh::keys::ssh_key::PublicKey::from_openssh(&host_key.public_key).unwrap();
    let mut credentials = Vec::new();
    let mut authorized = String::new();
    for passphrase in ["", TEST_PASSPHRASE] {
        let index = credentials.len();
        let generated = keygen::generate(
            kind,
            None,
            "Nauterm test key",
            passphrase,
            PrivateKeyCipher::default(),
            *keygen::ROUNDS_RANGE.start(),
        )
        .unwrap();
        let exported = work.join(format!("nauterm_{index}"));
        fs::write(&exported, &generated.private_key).unwrap();
        fs::set_permissions(&exported, fs::Permissions::from_mode(0o600)).unwrap();
        let keygen_path = binary_dir.join("ssh-keygen");
        let exported_public = successful(
            Command::new(&keygen_path)
                .args(["-y", "-P", passphrase, "-f"])
                .arg(&exported)
                .output()
                .unwrap(),
        );
        assert_eq!(
            exported_public
                .split_whitespace()
                .take(2)
                .collect::<Vec<_>>(),
            generated
                .public_key
                .split_whitespace()
                .take(2)
                .collect::<Vec<_>>(),
        );
        authorized.push_str(&generated.public_key);
        authorized.push('\n');
        credentials.push((generated.private_key, passphrase));

        let imported = work.join(format!("openssh_{index}"));
        successful(
            Command::new(&keygen_path)
                .args(["-q", "-t", key_type, "-a", "4", "-N", passphrase, "-f"])
                .arg(&imported)
                .output()
                .unwrap(),
        );
        authorized.push_str(&fs::read_to_string(imported.with_extension("pub")).unwrap());
        credentials.push((fs::read_to_string(imported).unwrap(), passphrase));
    }
    fs::write(&authorized_path, authorized).unwrap();

    let bind = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    let address = bind.local_addr().unwrap();
    let config = work.join("sshd_config");
    fs::write(
        &config,
        format!(
            "Port {}\nListenAddress 127.0.0.1\nHostKey {}\nAuthorizedKeysFile {}\n\
         SshdAuthPath {}\nSshdSessionPath {}\nPidFile {}\n\
         PubkeyAcceptedAlgorithms ssh-{key_type}\n\
         AuthenticationMethods publickey\nStrictModes no\nUsePAM no\n",
            address.port(),
            host_path.display(),
            authorized_path.display(),
            binary_dir.join("sshd-auth").display(),
            binary_dir.join("sshd-session").display(),
            work.join("sshd.pid").display(),
        ),
    )
    .unwrap();
    let log = work.join("sshd.log");
    drop(bind);
    let mut server = OpenSshServer(
        Command::new(binary_dir.join("sshd"))
            .args(["-D", "-e", "-f"])
            .arg(&config)
            .stderr(Stdio::from(fs::File::create(&log).unwrap()))
            .spawn()
            .unwrap(),
    );
    let username = successful(Command::new("id").arg("-un").output().unwrap());
    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap();
    runtime.block_on(async {
        for (key, passphrase) in credentials {
            let result = tokio::time::timeout(Duration::from_secs(10), async {
                let stream = loop {
                    match tokio::net::TcpStream::connect(address).await {
                        Ok(stream) => break stream,
                        Err(error) => {
                            assert!(
                                server.0.try_wait().unwrap().is_none(),
                                "{error}: {}",
                                fs::read_to_string(&log).unwrap()
                            );
                            tokio::time::sleep(Duration::from_millis(25)).await;
                        }
                    }
                };
                let handler = KexClient {
                    trusted: trusted.clone(),
                    negotiated: Arc::default(),
                };
                let mut client = client::connect_stream(ssh_client_config(false), stream, handler)
                    .await
                    .map_err(|error| error.to_string())?;
                let events = Arc::default();
                let wakeup = Arc::default();
                let prepared = prepare_private_key(Some(&key), &events, &wakeup)?;
                authenticate(
                    &mut client,
                    username.trim(),
                    prepared,
                    None,
                    (!passphrase.is_empty()).then_some(passphrase),
                    None,
                    &events,
                    &wakeup,
                    &HostKeyVerification::default(),
                )
                .await
            })
            .await
            .unwrap();
            assert!(
                result.is_ok(),
                "{result:?}: {}",
                fs::read_to_string(&log).unwrap()
            );
        }
    });
}
