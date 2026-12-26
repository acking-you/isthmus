//! Telling the window that something changed, as data.
//!
//! A change is an invalidation hint, not state: `{"kind": …, "seq": n}`,
//! and the window re-reads through the normal ops. A dropped or coalesced
//! hint therefore costs nothing, and the service's threads never serialize
//! state for a window that may not be listening. `seq` rises by one per hint
//! sent, so the window can drop one that arrives behind a slower re-read.
//!
//! This module says what a hint names and how it reads. Counting them and
//! getting them to the window is the C ABI's, which owns the Dart port.

use isthmus_input::Change;
use serde::{Serialize, Serializer};

/// What the window should re-read.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Hint {
    /// The input service's [`Change`], under its own kind.
    Input(Change),
    /// File sharing changed: re-read `link_status`.
    Link,
    /// The translator's choices changed, by its page or by the popup:
    /// re-read `translate_status`.
    Translate,
}

/// The kind file sharing's hints carry.
const LINK: &str = "link";

/// The kind the translator's hints carry.
const TRANSLATE: &str = "translate";

impl Serialize for Hint {
    /// The `kind` alone, as a string.
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        match self {
            Hint::Input(change) => change.serialize(serializer),
            Hint::Link => serializer.serialize_str(LINK),
            Hint::Translate => serializer.serialize_str(TRANSLATE),
        }
    }
}

/// The payload: a kind and the hint's place in the order they were sent.
#[derive(Debug, Clone, Copy, Serialize)]
struct ChangeHint {
    kind: Hint,
    seq: u64,
}

impl Hint {
    /// The hint as the window reads it, numbered `seq`. `None` if it does
    /// not serialize, which drops the hint.
    pub fn payload(self, seq: u64) -> Option<String> {
        serde_json::to_string(&ChangeHint { kind: self, seq }).ok()
    }
}

/// Where the services send their hints. A plain function: the one sink
/// there is posts to process-wide state, so there is nothing to capture.
pub type HintSink = fn(Hint);
