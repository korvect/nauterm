//! Shared in-process generation of SSH identities for both desktop clients.
mod des_key;

use rand::{
    rngs::{StdRng, SysRng},
    SeedableRng,
};
use russh::keys::{
    ssh_key::{
        private::RsaKeypair, Algorithm, Cipher, EcdsaCurve, Kdf, LineEnding, PrivateKey, PublicKey,
    },
    Error as KeyError,
};
use serde::{Deserialize, Serialize};

pub const DEFAULT_ROUNDS: u32 = 100;
pub const ROUNDS_RANGE: std::ops::RangeInclusive<u32> = 16..=2000;
pub const ROUNDS_RANGE_ERROR: &str = "Rounds must be between 16 and 2000.";

#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "kebab-case")]
pub enum KeyType {
    Ed25519,
    #[default]
    Ecdsa,
    Rsa,
    Mldsa44Ed25519,
    Mldsa87P384,
}

impl KeyType {
    pub const ALL: [Self; 5] = [
        Self::Ed25519,
        Self::Ecdsa,
        Self::Rsa,
        Self::Mldsa44Ed25519,
        Self::Mldsa87P384,
    ];

    pub fn label(self) -> &'static str {
        match self {
            Self::Ed25519 => "ED25519",
            Self::Ecdsa => "ECDSA",
            Self::Rsa => "RSA",
            Self::Mldsa44Ed25519 => "MLDSA44-ED25519",
            Self::Mldsa87P384 => "MLDSA87-P384",
        }
    }

    pub fn suggested_name(self) -> String {
        format!("{} key", self.label())
    }
}

#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq, Eq, Hash)]
pub enum PrivateKeyCipher {
    #[default]
    #[serde(rename = "aes256-ctr")]
    Aes256,
    #[serde(rename = "aes128-ctr")]
    Aes128,
    #[serde(rename = "3des-cbc")]
    TripleDes,
    #[serde(rename = "des-cbc")]
    Des,
}

impl PrivateKeyCipher {
    pub const ALL: [(Self, &'static str); 4] = [
        (Self::Aes256, "AES-256"),
        (Self::Aes128, "AES-128"),
        (Self::TripleDes, "3DES"),
        (Self::Des, "DES"),
    ];
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct GeneratedKey {
    pub private_key: String,
    pub public_key: String,
}

pub fn generate(
    kind: KeyType,
    bits: Option<usize>,
    name: &str,
    passphrase: &str,
    cipher: PrivateKeyCipher,
    rounds: u32,
) -> Result<GeneratedKey, String> {
    let name = name.trim();
    if name.is_empty() {
        return Err("Name is required.".into());
    }
    if name.contains(['\r', '\n', '\0']) {
        return Err("Name must be a single line.".into());
    }
    if !passphrase.is_empty() && !ROUNDS_RANGE.contains(&rounds) {
        return Err(ROUNDS_RANGE_ERROR.into());
    }
    // Fail through the normal generation result if the OS cannot supply entropy.
    let mut rng = StdRng::try_from_rng(&mut SysRng).map_err(|err| err.to_string())?;
    let mut key = match kind {
        KeyType::Ed25519 => PrivateKey::random(&mut rng, Algorithm::Ed25519),
        KeyType::Ecdsa => {
            let curve = match bits.unwrap_or(521) {
                256 => EcdsaCurve::NistP256,
                384 => EcdsaCurve::NistP384,
                521 => EcdsaCurve::NistP521,
                _ => return Err("Unsupported ECDSA curve size.".into()),
            };
            PrivateKey::random(&mut rng, Algorithm::Ecdsa { curve })
        }
        KeyType::Rsa => {
            let bits = bits.unwrap_or(4096);
            if ![1024, 2048, 4096].contains(&bits) {
                return Err("Unsupported RSA key size.".into());
            }
            RsaKeypair::random(&mut rng, bits).and_then(|key| PrivateKey::new(key.into(), name))
        }
        KeyType::Mldsa44Ed25519 => PrivateKey::random(&mut rng, Algorithm::MlDsa44Ed25519),
        KeyType::Mldsa87P384 => PrivateKey::random(&mut rng, Algorithm::MlDsa87P384),
    }
    .map_err(|err| err.to_string())?;
    key.set_comment(name);
    let public_key = key
        .public_key()
        .to_openssh()
        .map_err(|err| err.to_string())?;
    let private_key = encode_private_key(key, passphrase, cipher, rounds)?;
    Ok(GeneratedKey {
        private_key,
        public_key,
    })
}

fn encode_private_key(
    key: PrivateKey,
    passphrase: &str,
    cipher: PrivateKeyCipher,
    rounds: u32,
) -> Result<String, String> {
    if passphrase.is_empty() {
        return key
            .to_openssh(LineEnding::LF)
            .map(|pem| pem.to_string())
            .map_err(|err| err.to_string());
    }
    let mut salt = vec![0; 16];
    getrandom::fill(&mut salt).map_err(|err| err.to_string())?;
    let mut checkint = [0; 4];
    getrandom::fill(&mut checkint).map_err(|err| err.to_string())?;
    let cipher = match cipher {
        PrivateKeyCipher::Aes256 => Cipher::Aes256Ctr,
        PrivateKeyCipher::Aes128 => Cipher::Aes128Ctr,
        PrivateKeyCipher::TripleDes => Cipher::TdesCbc,
        PrivateKeyCipher::Des => {
            return des_key::encrypt(&key, passphrase, &salt, rounds, checkint)
                .map_err(|err| err.to_string());
        }
    };
    key.encrypt_with(
        cipher,
        Kdf::Bcrypt { salt, rounds },
        u32::from_be_bytes(checkint),
        passphrase,
    )
    .and_then(|key| key.to_openssh(LineEnding::LF))
    .map(|pem| pem.to_string())
    .map_err(|err| err.to_string())
}

/// Reads the public data in an OpenSSH-format private key without unlocking it.
pub fn public_key_from_openssh(encoded: &str) -> Result<PublicKey, KeyError> {
    PrivateKey::from_openssh(encoded)
        .map(PublicKey::from)
        .or_else(|error| {
            des_key::with_key(encoded, |key| Ok(PublicKey::from_bytes(key.public_key)?))
                .unwrap_or(Err(error.into()))
        })
}

/// Loads a configured private key, including the legacy single-DES cipher.
pub fn decode_private_key(encoded: &str, passphrase: Option<&str>) -> Result<PrivateKey, KeyError> {
    russh::keys::decode_secret_key(encoded, passphrase).or_else(|error| {
        des_key::with_key(encoded, |key| {
            let passphrase = passphrase.ok_or(KeyError::KeyIsEncrypted)?;
            Ok(key.decrypt(passphrase)?)
        })
        .unwrap_or(Err(error))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn software_key_rounds_and_ciphers_round_trip() {
        let rounds = *ROUNDS_RANGE.start();
        let passphrase = " private key passphrase ";
        for (choice, cipher) in [
            (PrivateKeyCipher::Aes256, Some(Cipher::Aes256Ctr)),
            (PrivateKeyCipher::Aes128, Some(Cipher::Aes128Ctr)),
            (PrivateKeyCipher::TripleDes, Some(Cipher::TdesCbc)),
            (PrivateKeyCipher::Des, None),
        ] {
            let key = generate(
                KeyType::Ed25519,
                None,
                "Test key",
                passphrase,
                choice,
                rounds,
            )
            .unwrap();
            assert!(matches!(
                decode_private_key(&key.private_key, None),
                Err(KeyError::KeyIsEncrypted)
            ));
            assert!(decode_private_key(&key.private_key, Some("wrong")).is_err());
            let public = PublicKey::from_openssh(&key.public_key).unwrap();
            let embedded_public = public_key_from_openssh(&key.private_key).unwrap();
            assert_eq!(embedded_public.key_data(), public.key_data());
            let unlocked = decode_private_key(&key.private_key, Some(passphrase)).unwrap();
            assert_eq!(unlocked.public_key(), &public);
            if let Some(cipher) = cipher {
                let encrypted = PrivateKey::from_openssh(&key.private_key).unwrap();
                assert_eq!(encrypted.cipher(), cipher);
                assert!(
                    matches!(encrypted.kdf(), Kdf::Bcrypt { rounds: value, .. } if *value == rounds)
                );
            }
        }
    }

    #[test]
    fn hybrid_identity_round_trips_with_and_without_passphrase() {
        for (kind, algorithm) in [
            (KeyType::Mldsa44Ed25519, Algorithm::MlDsa44Ed25519),
            (KeyType::Mldsa87P384, Algorithm::MlDsa87P384),
        ] {
            for passphrase in ["", "test passphrase"] {
                let generated = generate(
                    kind,
                    None,
                    "Hybrid test key",
                    passphrase,
                    PrivateKeyCipher::default(),
                    *ROUNDS_RANGE.start(),
                )
                .unwrap();
                let public = PublicKey::from_openssh(&generated.public_key).unwrap();
                let unlocked = decode_private_key(
                    &generated.private_key,
                    (!passphrase.is_empty()).then_some(passphrase),
                )
                .unwrap();
                assert_eq!(unlocked.algorithm(), algorithm);
                assert_eq!(unlocked.public_key(), &public);
            }
        }
    }
}
