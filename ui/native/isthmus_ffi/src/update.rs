//! The `update_verify` op's arguments, and the sentences a malformed one is
//! refused with. The check itself is `isthmus-update-signature`'s.

use isthmus_update_signature::{Error, PublicKey};

use crate::error::CtlError;

/// The bytes of the base64 argument `name`; anything else is
/// `INVALID_ARGUMENT`.
pub(crate) fn decode(name: &str, text: &str) -> Result<Vec<u8>, CtlError> {
    isthmus_update_signature::decode(text).map_err(|error| refused(name, &error))
}

/// The `publicKey` argument's bytes as a key.
pub(crate) fn public_key(bytes: &[u8]) -> Result<PublicKey, CtlError> {
    PublicKey::from_bytes(bytes).map_err(|error| refused("publicKey", &error))
}

/// The sentence for an argument that could not be used.
fn refused(name: &str, error: &Error) -> CtlError {
    CtlError::invalid_argument(match error {
        Error::NotBase64 { source } => format!("`{name}` is not base64: {source}"),
        Error::KeyLength => "`publicKey` is not 32 bytes".to_owned(),
        Error::KeyPoint => "`publicKey` is not an Ed25519 key".to_owned(),
    })
}
