//! This device's long-term key and the id derived from it.
//!
//! The key is the Noise static key every connection proves. The id is the
//! first eight bytes of the key's SHA-256, so a device cannot answer to
//! another's id without that device's private key, and pairing pins the
//! whole key, not the id. The private key lives in `link-identity.json` in
//! the data directory, readable by the user alone; it never leaves the
//! device.
//!
//! This crate decides how the identity file is read and made. What a key and
//! an id are is in `isthmus-link-protocol`, so the crates that only name a
//! device need no key file. It leaves proving a key to `isthmus-link-wire`,
//! and whose keys are trusted to the store and the service. A file that cannot be read is an error and never a new
//! identity.

use std::fmt;
use std::path::Path;

use isthmus_link_protocol::hex;
pub use isthmus_link_protocol::{DeviceId, InvalidDeviceId, KEY_LEN, PublicKey};
use serde::{Deserialize, Serialize};
use snafu::{ResultExt, Snafu};

/// The Noise protocol every connection speaks, and so the kind of key an
/// identity is: XX (both static keys exchanged, encrypted), X25519,
/// ChaCha20-Poly1305, BLAKE2s.
pub const NOISE_PARAMS: &str = "Noise_XX_25519_ChaChaPoly_BLAKE2s";

/// Why Noise could not make a key: the cause inside [`Error::Key`], named
/// here so a crate above can carry it without depending on snow.
pub use snow::Error as KeyError;

/// What went wrong with this device's identity, by the step that failed.
#[derive(Debug, Snafu)]
pub enum Error {
    /// The identity file could not be read, understood or written.
    #[snafu(transparent)]
    State { source: isthmus_state_file::Error },

    /// The key could not be made.
    #[snafu(display("could not create this device's key"))]
    Key { source: KeyError },
}

/// This device's key pair and id.
pub struct Identity {
    private: [u8; KEY_LEN],
    public: PublicKey,
    id: DeviceId,
}

impl fmt::Debug for Identity {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        // The private key never reaches a log.
        f.debug_struct("Identity")
            .field("id", &self.id)
            .finish_non_exhaustive()
    }
}

/// The identity file's contents.
#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct IdentityFile {
    private_key: PrivateKey,
    public_key: PublicKey,
}

/// The private key as the identity file holds it: 64 hex digits.
struct PrivateKey([u8; KEY_LEN]);

impl Serialize for PrivateKey {
    fn serialize<S: serde::Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(&hex::encode(&self.0))
    }
}

impl<'de> Deserialize<'de> for PrivateKey {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let text = String::deserialize(deserializer)?;
        let mut key = [0; KEY_LEN];
        if hex::decode_into(&text, &mut key) {
            Ok(Self(key))
        } else {
            Err(serde::de::Error::custom(
                "the private key is not 64 hex digits",
            ))
        }
    }
}

impl Identity {
    /// The identity in `path`, or a new one written there when the file does
    /// not exist. A file that exists but cannot be read is an error, never
    /// a silent new identity: that would unpair every peer.
    pub fn load_or_create(path: &Path) -> Result<Self, Error> {
        if let Some(file) = isthmus_state_file::read::<IdentityFile>(path)? {
            return Ok(Self::from_parts(file.private_key.0, file.public_key));
        }
        let identity = Self::generate()?;
        let file = IdentityFile {
            private_key: PrivateKey(identity.private),
            public_key: identity.public,
        };
        isthmus_state_file::write(path, &file)?;
        Ok(identity)
    }

    /// A fresh key pair from the system's random source.
    pub fn generate() -> Result<Self, Error> {
        let params = NOISE_PARAMS.parse().context(KeySnafu)?;
        let keypair = snow::Builder::new(params)
            .generate_keypair()
            .context(KeySnafu)?;
        let (Ok(private), Some(public)) = (
            <[u8; KEY_LEN]>::try_from(keypair.private.as_slice()),
            PublicKey::from_slice(&keypair.public),
        ) else {
            return Err(Error::Key {
                source: snow::Error::Input,
            });
        };
        Ok(Self::from_parts(private, public))
    }

    fn from_parts(private: [u8; KEY_LEN], public: PublicKey) -> Self {
        Self {
            private,
            id: DeviceId::of(&public),
            public,
        }
    }

    /// The private key, for the Noise handshake alone.
    pub fn private_key(&self) -> &[u8; KEY_LEN] {
        &self.private
    }

    /// The public key peers pin.
    pub fn public_key(&self) -> &PublicKey {
        &self.public
    }

    /// This device's id.
    pub fn id(&self) -> &DeviceId {
        &self.id
    }
}

#[cfg(test)]
mod tests {
    use isthmus_core::test_support::ScratchDir;

    use super::*;

    /// The identity is made once and read back the same on every start:
    /// a new key would make every paired peer refuse this device.
    #[test]
    fn the_identity_is_created_once_and_then_read_back() {
        let scratch = ScratchDir::new("identity");
        let path = scratch.path().join("link-identity.json");
        let first = Identity::load_or_create(&path).unwrap();
        let second = Identity::load_or_create(&path).unwrap();
        assert_eq!(first.id(), second.id());
        assert_eq!(first.public_key(), second.public_key());
        assert_eq!(first.private_key(), second.private_key());
        assert_eq!(first.id(), &DeviceId::of(first.public_key()));
    }

    /// A damaged identity file is an error, not a quiet new identity.
    #[test]
    fn a_damaged_identity_file_is_an_error() {
        let scratch = ScratchDir::new("identity-damaged");
        let path = scratch.path().join("link-identity.json");
        std::fs::write(&path, b"{\"privateKey\": \"xyz\"}").unwrap();
        assert!(matches!(
            Identity::load_or_create(&path),
            Err(Error::State {
                source: isthmus_state_file::Error::Parse { .. }
            })
        ));
    }
}
