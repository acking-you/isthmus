//! The update check's op: whether a release manifest carries the release
//! key's signature. The check itself is `isthmus-update-signature`'s. This
//! module reads the three base64 arguments and keeps the sentences a
//! malformed one is refused with. It needs no running service.

use isthmus_update_signature::{Error, PublicKey};
use serde_json::json;

use super::{Args, arg};
use crate::envelope::Reply;
use crate::error::CtlError;

/// One variant per row of this subject in the ops table of
/// docs/architecture.md, carrying that op's arguments.
#[derive(Debug)]
pub(super) enum Op {
    /// Whether a release manifest carries the release key's signature.
    Verify {
        key: PublicKey,
        message: Vec<u8>,
        signature: Vec<u8>,
    },
}

impl Op {
    /// `name` as one of these ops, with its arguments read from `request`.
    /// `None` when it names none of them.
    pub(super) fn parse(name: &str, request: &mut Args) -> Result<Option<Op>, CtlError> {
        let op = match name {
            "update_verify" => {
                let mut bytes = |field: &str| -> Result<Vec<u8>, CtlError> {
                    let text: String = arg(request, name, field)?;
                    decode(field, &text)
                };
                Op::Verify {
                    key: public_key(&bytes("publicKey")?)?,
                    message: bytes("message")?,
                    signature: bytes("signature")?,
                }
            }
            _ => return Ok(None),
        };
        Ok(Some(op))
    }

    /// Runs the op. It needs no host: the check is a pure function.
    pub(super) fn run(self) -> Result<Reply, CtlError> {
        match self {
            Op::Verify {
                key,
                message,
                signature,
            } => Reply::data(json!({ "valid": key.verifies(&message, &signature) })),
        }
    }
}

/// The bytes of the base64 argument `name`; anything else is
/// `INVALID_ARGUMENT`.
fn decode(name: &str, text: &str) -> Result<Vec<u8>, CtlError> {
    isthmus_update_signature::decode(text).map_err(|error| refused(name, &error))
}

/// The `publicKey` argument's bytes as a key.
fn public_key(bytes: &[u8]) -> Result<PublicKey, CtlError> {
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

#[cfg(test)]
mod tests {
    use crate::test_support::{fake_host, reply};

    /// The signature check needs no service: on a host that never started,
    /// it answers whether the signature holds.
    #[test]
    fn update_verify_answers_without_the_service() {
        let host = fake_host();
        let request = |message: &str| {
            format!(
                r#"{{"op": "update_verify", "publicKey": "LxkcyLr5tYLTchPoLCqIE1Jl3lylRM3/SAZ6wZ+6no8=", "message": "{message}", "signature": "8vQ6kYlaBYhrJTFbeSHGXaaTZctQLJpP2qc45kzdGcPqCSgTi+cyxillCpBek3jEiil7IC6pncii43sIa+XXBg=="}}"#
            )
        };
        let good = reply(
            host,
            &request("eyJ2ZXJzaW9uIjoiMC4xLjAiLCJhc3NldHMiOltdfQo="),
        );
        assert_eq!(good["data"]["valid"], true, "{good}");
        let bad = reply(
            host,
            &request("eyJ2ZXJzaW9uIjoiMC45LjAiLCJhc3NldHMiOltdfQo="),
        );
        assert_eq!(bad["data"]["valid"], false, "{bad}");
    }
}
