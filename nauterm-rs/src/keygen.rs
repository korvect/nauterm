//! Key generation is CPU work, called off the UI and database threads.
//! Private material and passphrases stay in memory: no subprocess arguments,
//! temporary key files, OS agent, or reference application storage are involved.
use crate::{
    components::{SelectModel, SelectOption},
    vault::KeyRecord,
};
use anyhow::Result;
use gpui_kit::{App, Entity, Window, base::input::InputState};
pub use nauterm_core::ssh::keygen::{DEFAULT_ROUNDS, KeyType, PrivateKeyCipher, ROUNDS_RANGE};
use zeroize::Zeroizing;

#[derive(Clone, Copy, Debug)]
pub struct Parameters {
    pub kind: KeyType,
    pub ecdsa_bits: usize,
    pub rsa_bits: usize,
    pub cipher: PrivateKeyCipher,
    pub rounds: u32,
    pub save_passphrase: bool,
}
impl Default for Parameters {
    fn default() -> Self {
        Self {
            kind: KeyType::Ecdsa,
            ecdsa_bits: 521,
            rsa_bits: 4096,
            cipher: PrivateKeyCipher::default(),
            rounds: DEFAULT_ROUNDS,
            save_passphrase: false,
        }
    }
}

pub fn display_label(kind: KeyType) -> &'static str {
    match kind {
        KeyType::Mldsa44Ed25519 => "MLDSA44-ED25519",
        KeyType::Mldsa87P384 => "MLDSA87-P384",
        _ => kind.label(),
    }
}

pub fn suggested_name(kind: KeyType) -> String {
    format!("{} key", display_label(kind))
}

pub fn rounds_select(
    input: &Entity<InputState>,
    window: &mut Window,
    cx: &mut App,
) -> SelectModel<u32> {
    SelectModel::editable(
        [16, 64, DEFAULT_ROUNDS, 1000]
            .into_iter()
            .map(|rounds| SelectOption::new(rounds, rounds.to_string()))
            .collect(),
        Some(DEFAULT_ROUNDS),
        input,
        window,
        cx,
    )
}

pub fn generate(
    parameters: Parameters,
    name: String,
    passphrase: Zeroizing<String>,
) -> Result<KeyRecord> {
    let bits = match parameters.kind {
        KeyType::Ecdsa => Some(parameters.ecdsa_bits),
        KeyType::Rsa => Some(parameters.rsa_bits),
        _ => None,
    };
    let generated = nauterm_core::ssh::keygen::generate(
        parameters.kind,
        bits,
        &name,
        &passphrase,
        parameters.cipher,
        parameters.rounds,
    )
    .map_err(anyhow::Error::msg)?;
    Ok(KeyRecord {
        id: None,
        name: name.trim().to_owned(),
        private_key: Some(generated.private_key),
        public_key: Some(generated.public_key),
        certificate: None,
        passphrase: (parameters.save_passphrase && !passphrase.is_empty())
            .then(|| passphrase.to_string()),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use russh::keys::ssh_key::{self, Algorithm, EcdsaCurve, Kdf, PrivateKey};

    fn assert_pair(record: &KeyRecord, algorithm: Algorithm) {
        let private = PrivateKey::from_openssh(record.private_key.as_deref().unwrap()).unwrap();
        let public =
            ssh_key::PublicKey::from_openssh(record.public_key.as_deref().unwrap()).unwrap();
        assert_eq!(private.algorithm(), algorithm);
        assert_eq!(private.public_key(), &public);
        assert_eq!(public.comment().as_str().unwrap(), record.name);
        assert!(record.passphrase.is_none());
        assert!(record.id.is_none());
        assert!(record.certificate.is_none());
    }

    #[test]
    fn default_and_ed25519_generation_preserve_names_and_formats() {
        let default = generate(
            Parameters::default(),
            "ECDSA key".into(),
            Zeroizing::new(String::new()),
        )
        .unwrap();
        assert_eq!(default.name, "ECDSA key");
        assert_pair(
            &default,
            Algorithm::Ecdsa {
                curve: EcdsaCurve::NistP521,
            },
        );
        let ed25519 = generate(
            Parameters {
                kind: KeyType::Ed25519,
                save_passphrase: true,
                ..Parameters::default()
            },
            " Test key ".into(),
            Zeroizing::new(String::new()),
        )
        .unwrap();
        assert_eq!(ed25519.name, "Test key");
        assert_pair(&ed25519, Algorithm::Ed25519);
    }

    #[test]
    fn generates_mldsa44_ed25519_in_process() {
        let kind = KeyType::Mldsa44Ed25519;
        let record = generate(
            Parameters {
                kind,
                ..Parameters::default()
            },
            kind.suggested_name(),
            Zeroizing::new(String::new()),
        )
        .unwrap();
        assert_pair(&record, Algorithm::MlDsa44Ed25519);
    }

    #[test]
    fn generates_mldsa87_p384_in_process() {
        let kind = KeyType::Mldsa87P384;
        let record = generate(
            Parameters {
                kind,
                ..Parameters::default()
            },
            kind.suggested_name(),
            Zeroizing::new(String::new()),
        )
        .unwrap();
        assert_pair(&record, Algorithm::MlDsa87P384);
    }

    #[test]
    fn empty_and_whitespace_names_are_rejected_before_generation() {
        for name in ["", " ", "\t\r\n"] {
            let error = generate(
                Parameters::default(),
                name.into(),
                Zeroizing::new(String::new()),
            )
            .err()
            .expect("empty names must not generate a key");
            assert_eq!(error.to_string(), "Name is required.");
        }
    }

    #[test]
    fn every_reference_curve_size_round_trips() {
        for (ecdsa_bits, curve) in [
            (256, EcdsaCurve::NistP256),
            (384, EcdsaCurve::NistP384),
            (521, EcdsaCurve::NistP521),
        ] {
            let record = generate(
                Parameters {
                    ecdsa_bits,
                    ..Parameters::default()
                },
                "Curve test".into(),
                Zeroizing::new(String::new()),
            )
            .unwrap();
            assert_pair(&record, Algorithm::Ecdsa { curve });
        }
    }

    #[test]
    fn passphrase_encrypts_the_generated_key_and_is_saved_only_on_request() {
        let passphrase = " test-only-passphrase ";
        for save_passphrase in [false, true] {
            let record = generate(
                Parameters {
                    kind: KeyType::Ed25519,
                    save_passphrase,
                    ..Parameters::default()
                },
                "Encrypted test".into(),
                Zeroizing::new(passphrase.into()),
            )
            .unwrap();
            let encrypted =
                PrivateKey::from_openssh(record.private_key.as_deref().unwrap()).unwrap();
            assert!(encrypted.is_encrypted());
            assert!(matches!(encrypted.kdf(), Kdf::Bcrypt { rounds: 100, .. }));
            assert!(encrypted.decrypt("wrong-passphrase").is_err());
            let decrypted = encrypted.decrypt(passphrase).unwrap();
            assert_eq!(
                decrypted.public_key().to_openssh().unwrap(),
                record.public_key.as_deref().unwrap()
            );
            assert_eq!(
                record.passphrase.as_deref(),
                save_passphrase.then_some(passphrase)
            );
        }
    }

    #[test]
    fn unsupported_sizes_and_multiline_comments_are_rejected() {
        for parameters in [
            Parameters {
                ecdsa_bits: 123,
                ..Parameters::default()
            },
            Parameters {
                kind: KeyType::Rsa,
                rsa_bits: 512,
                ..Parameters::default()
            },
        ] {
            assert!(generate(parameters, "Test".into(), Zeroizing::new(String::new())).is_err());
        }
        assert!(
            generate(
                Parameters::default(),
                "one\ntwo".into(),
                Zeroizing::new(String::new())
            )
            .is_err()
        );
    }

    #[test]
    fn every_reference_rsa_size_round_trips() {
        for rsa_bits in [1024, 2048, 4096] {
            let record = generate(
                Parameters {
                    kind: KeyType::Rsa,
                    rsa_bits,
                    ..Parameters::default()
                },
                "RSA test".into(),
                Zeroizing::new(String::new()),
            )
            .unwrap();
            assert_pair(&record, Algorithm::Rsa { hash: None });
            let private = PrivateKey::from_openssh(record.private_key.as_deref().unwrap()).unwrap();
            assert_eq!(
                private.key_data().rsa().unwrap().key_size() as usize,
                rsa_bits
            );
        }
    }
}
