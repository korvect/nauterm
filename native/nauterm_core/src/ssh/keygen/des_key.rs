//! Single DES is a legacy file-encryption option. Keep its handling in the
//! private-key envelope and let ssh-key validate the decrypted key material.

use des::{
    cipher::{block_padding::NoPadding, BlockModeDecrypt, BlockModeEncrypt, KeyIvInit},
    Des,
};
use russh::keys::{
    ssh_key::{
        encoding::{self, Encode},
        Error, LineEnding, PrivateKey,
    },
    Error as KeyError,
};
use zeroize::Zeroizing;

const PEM_LABEL: &str = "OPENSSH PRIVATE KEY";
const MAGIC: &[u8] = b"openssh-key-v1\0";
const CIPHER: &[u8] = b"des-cbc";
const MAX_IMPORTED_ROUNDS: u32 = 1_000_000;

pub(super) struct Envelope<'a> {
    cipher: &'a [u8],
    kdf: &'a [u8],
    options: &'a [u8],
    pub(super) public_key: &'a [u8],
    private_key: &'a [u8],
}

impl<'a> Envelope<'a> {
    fn decode(bytes: &'a [u8]) -> Result<Self, Error> {
        let mut reader = bytes.strip_prefix(MAGIC).ok_or(Error::FormatEncoding)?;
        let cipher = read_string(&mut reader)?;
        let kdf = read_string(&mut reader)?;
        let options = read_string(&mut reader)?;
        if read_u32(&mut reader)? != 1 {
            return Err(Error::FormatEncoding);
        }
        let public_key = read_string(&mut reader)?;
        let private_key = read_string(&mut reader)?;
        if !reader.is_empty() {
            return Err(Error::FormatEncoding);
        }
        Ok(Self {
            cipher,
            kdf,
            options,
            public_key,
            private_key,
        })
    }

    fn encode(
        cipher: &[u8],
        kdf: &[u8],
        options: &[u8],
        public_key: &[u8],
        private_key: &[u8],
    ) -> Result<Zeroizing<Vec<u8>>, Error> {
        let mut bytes = Zeroizing::new(MAGIC.to_vec());
        cipher.encode(&mut *bytes)?;
        kdf.encode(&mut *bytes)?;
        options.encode(&mut *bytes)?;
        1u32.encode(&mut *bytes)?;
        public_key.encode(&mut *bytes)?;
        private_key.encode(&mut *bytes)?;
        Ok(bytes)
    }

    pub(super) fn decrypt(&self, passphrase: &str) -> Result<PrivateKey, Error> {
        if self.kdf != b"bcrypt" {
            return Err(Error::FormatEncoding);
        }
        let mut options = self.options;
        let salt = read_string(&mut options)?;
        let rounds = read_u32(&mut options)?;
        if !options.is_empty() {
            return Err(Error::FormatEncoding);
        }
        let derived = derive_key(passphrase, salt, rounds)?;
        let (key, iv) = derived.split_at(8);
        let decryptor =
            cbc::Decryptor::<Des>::new_from_slices(key, iv).map_err(|_| Error::Crypto)?;
        let mut decrypted = Zeroizing::new(self.private_key.to_vec());
        let plaintext = decryptor
            .decrypt_padded::<NoPadding>(&mut decrypted)
            .map_err(|_| Error::Crypto)?;
        let bytes = Self::encode(b"none", b"none", &[], self.public_key, plaintext)?;
        PrivateKey::from_bytes(&bytes)
    }
}

fn read_string<'a>(reader: &mut &'a [u8]) -> Result<&'a [u8], encoding::Error> {
    let len = read_u32(reader)? as usize;
    let (value, remaining) = reader
        .split_at_checked(len)
        .ok_or(encoding::Error::Length)?;
    *reader = remaining;
    Ok(value)
}

fn read_u32(reader: &mut &[u8]) -> Result<u32, encoding::Error> {
    let (number, remaining) = reader.split_first_chunk().ok_or(encoding::Error::Length)?;
    *reader = remaining;
    Ok(u32::from_be_bytes(*number))
}

pub(super) fn with_key<T>(
    encoded: &str,
    use_key: impl FnOnce(Envelope<'_>) -> Result<T, KeyError>,
) -> Option<Result<T, KeyError>> {
    let (label, bytes) = pem_rfc7468::decode_vec(encoded.as_bytes()).ok()?;
    let bytes = Zeroizing::new(bytes);
    if label != PEM_LABEL {
        return None;
    }
    let envelope = Envelope::decode(&bytes).ok()?;
    (envelope.cipher == CIPHER).then(|| use_key(envelope))
}

pub(super) fn encrypt(
    private_key: &PrivateKey,
    passphrase: &str,
    salt: &[u8],
    rounds: u32,
    checkint: [u8; 4],
) -> Result<String, Error> {
    let unencrypted = private_key.to_bytes()?;
    let envelope = Envelope::decode(&unencrypted)?;
    let mut payload = Zeroizing::new(envelope.private_key.to_vec());
    payload[..4].copy_from_slice(&checkint);
    payload[4..8].copy_from_slice(&checkint);
    let derived = derive_key(passphrase, salt, rounds)?;
    let (key, iv) = derived.split_at(8);
    let encryptor = cbc::Encryptor::<Des>::new_from_slices(key, iv).map_err(|_| Error::Crypto)?;
    let len = payload.len();
    let encrypted = encryptor
        .encrypt_padded::<NoPadding>(&mut payload, len)
        .map_err(|_| Error::Crypto)?;
    let mut options = Vec::new();
    salt.encode(&mut options)?;
    rounds.encode(&mut options)?;
    let bytes = Envelope::encode(CIPHER, b"bcrypt", &options, envelope.public_key, encrypted)?;
    pem_rfc7468::encode_string(PEM_LABEL, LineEnding::LF, &bytes)
        .map_err(|error| encoding::Error::from(error).into())
}

fn derive_key(passphrase: &str, salt: &[u8], rounds: u32) -> Result<Zeroizing<[u8; 16]>, Error> {
    if !(1..=MAX_IMPORTED_ROUNDS).contains(&rounds) {
        return Err(Error::Crypto);
    }
    let mut derived = Zeroizing::new([0; 16]);
    bcrypt_pbkdf::bcrypt_pbkdf(passphrase, salt, rounds, &mut *derived)
        .map_err(|_| Error::Crypto)?;
    Ok(derived)
}
