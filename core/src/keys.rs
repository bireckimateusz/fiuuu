use std::sync::Arc;

use russh::keys::agent::AgentIdentity;
use russh::Signer;
use russh::keys::ssh_key::public::{EcdsaPublicKey, KeyData};
use russh::keys::{Algorithm, HashAlg, PrivateKey, PublicKey};
use zeroize::Zeroizing;

use crate::error::{FiuuuError, Result};

const MIN_RSA_BITS: u32 = 2048;

/// Signs a login with a key that never leaves the device's Secure Enclave.
#[uniffi::export(with_foreign)]
pub trait HardwareSigner: Send + Sync {
    /// Returns a DER-encoded ECDSA P-256 signature over the SHA-256 digest of `message`.
    fn sign(&self, message: Vec<u8>) -> Result<Vec<u8>>;
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PublicKeyInfo {
    /// One `authorized_keys` line.
    pub authorized_key: String,
    pub fingerprint: String,
    pub algorithm: String,
}

fn describe(key: &PublicKey) -> Result<PublicKeyInfo> {
    Ok(PublicKeyInfo {
        authorized_key: key.to_openssh().map_err(|_| FiuuuError::KeyUnreadable)?,
        fingerprint: key.fingerprint(HashAlg::Sha256).to_string(),
        algorithm: key.algorithm().to_string(),
    })
}

/// Checks that an imported key can be used before the app stores it.
#[uniffi::export]
pub fn describe_private_key(text: String, passphrase: Option<String>) -> Result<PublicKeyInfo> {
    let text = Zeroizing::new(text);
    let passphrase = passphrase.map(Zeroizing::new);
    let key = read_private_key(&text, passphrase.as_deref().map(String::as_str))?;
    describe(key.public_key())
}

/// Turns the 65-byte public point of a Secure Enclave key into an SSH public key.
#[uniffi::export]
pub fn hardware_public_key(point: Vec<u8>, comment: String) -> Result<PublicKeyInfo> {
    let mut key = parse_point(&point)?;
    key.set_comment(crate::error::printable(&comment));
    describe(&key)
}

fn parse_point(point: &[u8]) -> Result<PublicKey> {
    let key = EcdsaPublicKey::from_sec1_bytes(point).map_err(|_| FiuuuError::KeyUnreadable)?;
    match key {
        EcdsaPublicKey::NistP256(_) => Ok(PublicKey::new(KeyData::Ecdsa(key), "")),
        _ => Err(FiuuuError::KeyUnsupported),
    }
}

pub fn read_private_key(text: &str, passphrase: Option<&str>) -> Result<PrivateKey> {
    let passphrase = passphrase.filter(|value| !value.is_empty());
    let key = russh::keys::decode_secret_key(text, passphrase).map_err(|error| match error {
        russh::keys::Error::KeyIsEncrypted => FiuuuError::KeyPassphraseNeeded,
        _ if passphrase.is_none() && text.contains("ENCRYPTED") => FiuuuError::KeyPassphraseNeeded,
        _ => FiuuuError::KeyUnreadable,
    })?;
    match key.algorithm() {
        Algorithm::Ed25519 | Algorithm::Ecdsa { .. } => Ok(key),
        Algorithm::Rsa { .. } => {
            let strong = key.public_key().key_data().rsa().is_some_and(|rsa| rsa.key_size() >= MIN_RSA_BITS);
            strong.then_some(key).ok_or(FiuuuError::KeyUnsupported)
        }
        _ => Err(FiuuuError::KeyUnsupported),
    }
}

/// Adapts the app's Secure Enclave callback to the SSH login exchange.
pub struct EnclaveLogin {
    pub key: PublicKey,
    signer: Arc<dyn HardwareSigner>,
}

impl EnclaveLogin {
    pub fn new(point: &[u8], signer: Arc<dyn HardwareSigner>) -> Result<Self> {
        Ok(Self { key: parse_point(point)?, signer })
    }
}

#[derive(Debug)]
pub enum LoginError {
    Signer,
    Connection,
}

impl From<russh::SendError> for LoginError {
    fn from(_: russh::SendError) -> Self {
        Self::Connection
    }
}

impl Signer for EnclaveLogin {
    type Error = LoginError;

    async fn auth_sign(
        &mut self,
        _key: &AgentIdentity,
        _hash: Option<HashAlg>,
        mut message: Vec<u8>,
    ) -> std::result::Result<Vec<u8>, LoginError> {
        let signer = self.signer.clone();
        let input = message.clone();
        // Signing can wait for Face ID, so it must not hold a network worker.
        let der = tokio::task::spawn_blocking(move || signer.sign(input))
            .await
            .map_err(|_| LoginError::Signer)?
            .map_err(|_| LoginError::Signer)?;
        let (r, s) = der_integers(&der).ok_or(LoginError::Signer)?;
        let mut numbers = Vec::new();
        push_string(&mut numbers, r);
        push_string(&mut numbers, s);
        let mut signature = Vec::new();
        push_string(&mut signature, b"ecdsa-sha2-nistp256");
        push_string(&mut signature, &numbers);
        push_string(&mut message, &signature);
        Ok(message)
    }
}

fn push_string(out: &mut Vec<u8>, value: &[u8]) {
    out.extend_from_slice(&(value.len() as u32).to_be_bytes());
    out.extend_from_slice(value);
}

/// Reads `SEQUENCE { INTEGER r, INTEGER s }`. DER integers and SSH mpints share one encoding.
fn der_integers(der: &[u8]) -> Option<(&[u8], &[u8])> {
    fn integer(input: &[u8]) -> Option<(&[u8], &[u8])> {
        let (&[tag, length], rest) = input.split_first_chunk::<2>()?;
        let length = usize::from(length);
        if tag != 0x02 || length == 0 || length > 33 || rest.len() < length {
            return None;
        }
        Some(rest.split_at(length))
    }
    let (&[tag, length], body) = der.split_first_chunk::<2>()?;
    if tag != 0x30 || usize::from(length) != body.len() {
        return None;
    }
    let (r, rest) = integer(body)?;
    let (s, rest) = integer(rest)?;
    rest.is_empty().then_some((r, s))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_only_well_formed_der_signatures() {
        assert_eq!(der_integers(&[0x30, 6, 2, 1, 5, 2, 1, 7]), Some((&[5u8][..], &[7u8][..])));
        for bad in [
            &[][..],
            &[0x30],
            &[0x30, 6, 2, 1, 5, 2, 9, 7],
            &[0x30, 7, 2, 1, 5, 2, 1, 7, 0],
            &[0x30, 4, 2, 0, 2, 0],
        ] {
            assert_eq!(der_integers(bad), None, "{bad:?}");
        }
    }

    #[test]
    fn refuses_text_that_is_not_a_key() {
        assert_eq!(describe_private_key("hello".into(), None), Err(FiuuuError::KeyUnreadable));
        assert_eq!(hardware_public_key(vec![4; 10], String::new()), Err(FiuuuError::KeyUnreadable));
    }
}
