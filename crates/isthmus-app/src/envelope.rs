//! The JSON envelope every answer has.
//!
//! `{"success": true, "data": …}`, `{"success": true, "message": …}` or
//! `{"success": false, "message": …, "code": …}`. [`envelope`] holds the
//! one shape. Handing its text across the C ABI, and freeing it, is the
//! C ABI's.

use std::borrow::Cow;

use serde::Serialize;
use serde_json::{Value, json};

use crate::error::CtlError;

/// What an op answers with when it succeeds.
pub enum Reply {
    /// `{"success": true, "message": …}`, for an op that only did something.
    Message(Cow<'static, str>),
    /// `{"success": true, "data": …}`, for an op that returns a value. Kept
    /// as a tree, which writes an object's keys in alphabetical order: the
    /// envelope's bytes are what they have always been.
    Data(Value),
}

impl Reply {
    /// `value` as a data reply. A value of this library's own types always
    /// serializes; if one ever does not, that is a bug, so `INTERNAL`.
    pub fn data(value: impl Serialize) -> Result<Reply, CtlError> {
        serde_json::to_value(value)
            .map(Reply::Data)
            .map_err(|error| CtlError::internal(format!("could not encode the answer: {error}")))
    }
}

/// The envelope's text for what an op answered. Every failure leaves
/// through here, so `success: false` always arrives with a code and Dart
/// never has to match on the sentence. `None` if the answer does not
/// serialize, which Dart reads as a failure of its own.
pub fn envelope(outcome: &Result<Reply, CtlError>) -> Option<String> {
    let value = match outcome {
        Ok(Reply::Message(message)) => json!({"success": true, "message": message}),
        Ok(Reply::Data(data)) => json!({"success": true, "data": data}),
        Err(error) => json!({
            "success": false,
            "message": error.to_string(),
            "code": error.code(),
        }),
    };
    serde_json::to_string(&value).ok()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::error::ErrorCode;

    fn read(outcome: Result<Reply, CtlError>) -> Value {
        serde_json::from_str(&envelope(&outcome).unwrap()).unwrap()
    }

    /// Success has nothing to classify, and must not grow a code that Dart
    /// would read as a failure.
    #[test]
    fn success_responses_carry_no_code() {
        let message = read(Ok(Reply::Message("done".into())));
        assert_eq!(message["success"], true);
        assert_eq!(message["message"], "done");
        assert!(message.get("code").is_none(), "{message}");
        assert!(message.get("data").is_none(), "{message}");

        let data = read(Reply::data([1, 2]));
        assert_eq!(data["success"], true);
        assert_eq!(data["data"], json!([1, 2]));
        assert!(data.get("code").is_none(), "{data}");
        assert!(data.get("message").is_none(), "{data}");
    }

    /// Every failure says what kind it is.
    #[test]
    fn every_failure_carries_a_code() {
        let failed = read(Err(CtlError::new(ErrorCode::Io, "disk full")));
        assert_eq!(failed["success"], false);
        assert_eq!(failed["message"], "disk full");
        assert_eq!(failed["code"], "IO");
    }
}
