use super::*;
use russh::{
    keys::{ssh_key::PrivateKey, PublicKeyOrCertificate},
    server, Names, Preferred,
};

struct KexClient {
    trusted: russh::keys::ssh_key::PublicKey,
    negotiated: Arc<Mutex<Option<russh::kex::Name>>>,
}

impl client::Handler for KexClient {
    type Error = russh::Error;

    async fn check_server_key(
        &mut self,
        public: &PublicKeyOrCertificate,
    ) -> Result<bool, Self::Error> {
        Ok(public.public_key().key_data() == self.trusted.key_data())
    }

    async fn kex_done(
        &mut self,
        _: Option<&[u8]>,
        names: &Names,
        _: &mut client::Session,
    ) -> Result<(), Self::Error> {
        *self.negotiated.lock().unwrap() = Some(names.kex);
        Ok(())
    }
}

struct KexServer;

impl server::Handler for KexServer {
    type Error = russh::Error;
}

#[test]
fn both_released_hybrid_signatures_are_advertised() {
    use russh::keys::Algorithm;
    for compatibility_mode in [false, true] {
        let config = ssh_client_config(compatibility_mode);
        assert!(config.preferred.key.contains(&Algorithm::MlDsa44Ed25519));
        assert!(config.preferred.key.contains(&Algorithm::MlDsa87P384));
    }
}

#[test]
fn ssh_negotiates_hybrid_kex_and_falls_back_to_classical() {
    use russh::kex::{CURVE25519, MLKEM768X25519_SHA256, SNTRUP761X25519_SHA512};
    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap();
    runtime.block_on(async {
        let cases: &[(&[russh::kex::Name], russh::kex::Name)] = &[
            (
                &[CURVE25519, SNTRUP761X25519_SHA512, MLKEM768X25519_SHA256],
                MLKEM768X25519_SHA256,
            ),
            (
                &[CURVE25519, SNTRUP761X25519_SHA512],
                SNTRUP761X25519_SHA512,
            ),
            (&[CURVE25519], CURVE25519),
        ];
        for &(offered, expected) in cases {
            let (stream, peer) = tokio::io::duplex(64 * 1024);
            let host_key: PrivateKey =
                russh::keys::ssh_key::private::Ed25519Keypair::from_seed(&[42; 32]).into();
            let negotiated = Arc::new(Mutex::new(None));
            let handler = KexClient {
                trusted: host_key.public_key().clone(),
                negotiated: negotiated.clone(),
            };
            let mut server_config = server::Config::default();
            server_config.keys = vec![host_key];
            server_config.preferred = Preferred {
                kex: std::borrow::Cow::Owned(offered.to_vec()),
                ..Preferred::DEFAULT
            };
            let config = Arc::new(server_config);
            let server = tokio::spawn(async move {
                let connection = server::run_stream(config, peer, KexServer).await.unwrap();
                let _ = connection.await;
            });
            let client = tokio::time::timeout(
                Duration::from_secs(5),
                client::connect_stream(ssh_client_config(false), stream, handler),
            )
            .await
            .unwrap()
            .unwrap();
            assert_eq!(*negotiated.lock().unwrap(), Some(expected));
            drop(client);
            server.abort();
        }
    });
}

#[cfg(unix)]
mod openssh;
