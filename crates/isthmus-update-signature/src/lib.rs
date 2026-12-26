//! The update check's one question for Rust: is this release manifest
//! signed by the release key?
//!
//! The release workflow signs `release-manifest.json` with Ed25519 through
//! OpenSSL (`scripts/release/ui_release_manifest.py`) and the app installs
//! nothing the manifest does not list, so this check is what an update's
//! trust rests on. It is a pure function of three byte strings, which reach
//! it as base64 in the `update_verify` op, and it needs no service: it
//! answers before `start` and after a quit alike.
//!
//! This crate decides whether a key is a key and whether a signature holds.
//! Fetching the manifest, choosing a release and installing it are the
//! app's, and so is the sentence a malformed argument is refused with.
//! `ed25519-dalek` and `base64` reach the workspace through this crate
//! alone.

use base64::Engine;
use base64::engine::general_purpose::STANDARD;
use ed25519_dalek::{Signature, VerifyingKey};
use snafu::{ResultExt, Snafu};

/// Why an argument of the check could not be used.
#[derive(Debug, Snafu)]
pub enum Error {
    /// The text is not base64.
    #[snafu(display("the text is not base64"))]
    NotBase64 { source: base64::DecodeError },

    /// A public key is 32 bytes.
    #[snafu(display("the public key is not 32 bytes"))]
    KeyLength,

    /// The 32 bytes are not a point on the curve.
    #[snafu(display("the public key is not an Ed25519 key"))]
    KeyPoint,
}

/// The bytes of a base64 argument.
pub fn decode(text: &str) -> Result<Vec<u8>, Error> {
    STANDARD.decode(text.trim()).context(NotBase64Snafu)
}

/// A public key: 32 bytes that decode to a point on the curve.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PublicKey(VerifyingKey);

impl PublicKey {
    /// `bytes` as a key, when they are one.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        let raw = <[u8; 32]>::try_from(bytes).map_err(|_| Error::KeyLength)?;
        VerifyingKey::from_bytes(&raw)
            .map(Self)
            .map_err(|_| Error::KeyPoint)
    }

    /// Whether `signature` is this key's over exactly `message`. Strict
    /// verification, so a signature cannot be re-encoded into a second valid
    /// one; a signature of the wrong length is simply not valid.
    pub fn verifies(&self, message: &[u8], signature: &[u8]) -> bool {
        let Ok(raw) = <[u8; 64]>::try_from(signature) else {
            return false;
        };
        self.0
            .verify_strict(message, &Signature::from_bytes(&raw))
            .is_ok()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Made with OpenSSL exactly as the release workflow signs
    /// (`openssl pkeyutl -sign -rawin`), with a throwaway key: the manifest
    /// `{"version":"0.1.0","assets":[]}` and a newline.
    const KEY: &str = "LxkcyLr5tYLTchPoLCqIE1Jl3lylRM3/SAZ6wZ+6no8=";
    const MESSAGE: &str = "eyJ2ZXJzaW9uIjoiMC4xLjAiLCJhc3NldHMiOltdfQo=";
    const SIGNATURE: &str =
        "8vQ6kYlaBYhrJTFbeSHGXaaTZctQLJpP2qc45kzdGcPqCSgTi+cyxillCpBek3jEiil7IC6pncii43sIa+XXBg==";

    /// OpenSSL's signature checks out; one changed byte of the manifest, a
    /// different key, or a truncated signature does not.
    #[test]
    fn an_openssl_signature_verifies_and_any_change_breaks_it() {
        let key = PublicKey::from_bytes(&decode(KEY).unwrap()).unwrap();
        let message = decode(MESSAGE).unwrap();
        let signature = decode(SIGNATURE).unwrap();
        assert!(key.verifies(&message, &signature));

        let mut tampered = message.clone();
        tampered[12] ^= 1;
        assert!(!key.verifies(&tampered, &signature));
        assert!(!key.verifies(&message, &signature[..63]));

        let release_key =
            PublicKey::from_bytes(&decode("hdesiJwz0+lsW43ArRyqqYuNubEAPuLw5pa1ZmTzLGU=").unwrap())
                .unwrap();
        assert!(!release_key.verifies(&message, &signature));
    }

    /// A key that is not 32 bytes, or text that is not base64, is refused
    /// before anything is checked.
    #[test]
    fn malformed_keys_and_text_are_refused() {
        assert!(matches!(
            PublicKey::from_bytes(&[0; 31]),
            Err(Error::KeyLength)
        ));
        assert!(matches!(
            decode("not base64!"),
            Err(Error::NotBase64 { .. })
        ));
    }
}
