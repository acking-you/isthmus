//! What two Isthmus devices say to each other, as plain data.
//!
//! This crate decides the vocabulary of a connection: the JSON messages, why
//! a connection opens and why it is refused, the entries of an offer, the
//! protocol version and the sizes a peer may announce. It also says who a
//! device is, its public key and the id derived from that, with the lowercase
//! hex both are written in and the operating system a device says it runs.
//!
//! It leaves the bytes to `isthmus-link-wire` (the preamble, the Noise
//! handshake and the frames), this device's own key to `isthmus-link-identity` and every
//! decision about a message to the service. Nothing here opens a socket,
//! reads a file or needs an async runtime, so both ends of any connection,
//! the state files and the status can all name these types.
//!
//! Peers on different versions must keep talking: a message, a purpose, a
//! refusal or a system this version does not know reads as a variant that
//! changes nothing, and unknown fields are ignored.

mod device;
pub mod hex;

use serde::{Deserialize, Serialize};

pub use device::{DeviceId, InvalidDeviceId, KEY_LEN, PublicKey};

/// The protocol version in announcements and hellos. 2 added pairing by
/// confirmation (`PairCommit`, `PairNonce`, `PairReveal`) and the
/// clipboard; a peer's version decides which pairing it is offered and
/// whether it is sent the clipboard, so both keep talking to version 1.
pub const PROTOCOL_VERSION: u32 = 2;

/// The first version that pairs by confirmation and shares the clipboard.
pub const CONFIRM_VERSION: u32 = 2;

/// The largest blob a peer may announce: an offer of the most files with
/// long paths fits well inside it.
pub const MAX_BLOB: u64 = 64 * 1024 * 1024;

/// The largest clipboard blob: four megabytes of text, escaped.
pub const MAX_CLIPBOARD_BLOB: u64 = 16 * 1024 * 1024;

/// What a [`Message::Clipboard`]'s blob holds.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ClipboardText {
    pub text: String,
}

/// A [`ClipboardText`] to send: the same JSON, borrowing the text.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
pub struct ClipboardTextRef<'a> {
    pub text: &'a str,
}

/// The most entries one send may hold.
pub const MAX_ENTRIES: usize = 100_000;

/// The operating system a device runs, as it says in its announcement.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum PeerOs {
    Macos,
    Windows,
    Linux,
    /// Anything this version does not know.
    #[default]
    #[serde(other)]
    Other,
}

/// Why a connection opens: its first encrypted message says.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Purpose {
    /// The long-lived connection between two paired devices: presence,
    /// renames, unpairing.
    Session,
    /// A pairing: by confirmation between two version 2 devices, else
    /// with a code.
    Pair,
    /// One transfer of files.
    Transfer,
    /// A purpose a later version added; refused.
    #[serde(other)]
    Unknown,
}

/// Why a connection was refused.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Refusal {
    /// The device does not hold this device's key as paired.
    NotPaired,
    /// It is busy with another pairing, or pairing too often.
    Busy,
    /// The transfer was canceled on the receiving side.
    Canceled,
    /// The receiver cannot store the files.
    Disk,
    /// The offer was malformed (an unsafe path, say).
    Invalid,
    /// A reason a later version added.
    #[serde(other)]
    Other,
}

/// Everything said on a connection, as JSON.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(
    tag = "type",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
pub enum Message {
    /// The dialler's first message.
    Hello {
        purpose: Purpose,
        name: String,
        os: PeerOs,
        version: u32,
        /// The port the dialler listens on, so the answerer can dial back.
        port: u16,
    },
    /// The answerer's reply to a hello it accepts.
    Welcome {
        name: String,
        os: PeerOs,
        version: u32,
        port: u16,
    },
    /// The answerer's reply to a hello it does not accept, or a receiver
    /// refusing an offer.
    Refused {
        reason: Refusal,
    },
    /// Session keep-alive.
    Ping,
    Pong,
    /// The sender of this no longer pairs with the receiver.
    Unpair,
    /// The sender's new name.
    Renamed {
        name: String,
    },
    /// Pairing: the answerer shows its code now.
    PairCodeShown,
    /// Pairing: a SPAKE2 message, hex.
    PairSpake {
        message: String,
    },
    /// Pairing: a key confirmation, hex.
    PairConfirm {
        tag: String,
    },
    /// Pairing: whether the dialler accepted the answerer's confirmation;
    /// by confirmation, whether the answerer's user accepted, and the
    /// dialler's acknowledgement.
    PairResult {
        ok: bool,
    },
    /// Pairing by confirmation: the answerer's commitment to its nonce,
    /// hex, sent before it sees the dialler's.
    PairCommit {
        commit: String,
    },
    /// Pairing by confirmation: the dialler's nonce, hex.
    PairNonce {
        nonce: String,
    },
    /// Pairing by confirmation: the answerer's nonce, hex, which must open
    /// its commitment.
    PairReveal {
        nonce: String,
    },
    /// Transfer: what is coming. The entries follow as a blob.
    Offer {
        id: String,
        files: u32,
        total: u64,
    },
    /// Transfer: the receiver takes it; the offsets (bytes already held per
    /// entry) follow as a blob.
    Accept,
    /// Transfer: the next data frames are entry `index` from `offset`.
    FileStart {
        index: u32,
        offset: u64,
    },
    /// Transfer: every file was sent.
    Done,
    /// Transfer: the receiver has every file in place.
    Finished,
    /// Transfer: the sender of this gives up on the transfer.
    Cancel,
    /// `bytes` of JSON follow in data frames.
    Blob {
        bytes: u64,
    },
    /// Session: the sender's clipboard, a [`ClipboardText`] blob, follows.
    /// Sent only to version 2 devices: a version 1 session would end at the
    /// blob's data frames.
    Clipboard,
    /// A message a later version added; ignored where it can be.
    #[serde(other)]
    Unknown,
}

impl Message {
    /// The message's name, for errors.
    pub fn name(&self) -> &'static str {
        match self {
            Message::Hello { .. } => "hello",
            Message::Welcome { .. } => "welcome",
            Message::Refused { .. } => "refused",
            Message::Ping => "ping",
            Message::Pong => "pong",
            Message::Unpair => "unpair",
            Message::Renamed { .. } => "renamed",
            Message::PairCodeShown => "pairCodeShown",
            Message::PairSpake { .. } => "pairSpake",
            Message::PairConfirm { .. } => "pairConfirm",
            Message::PairResult { .. } => "pairResult",
            Message::PairCommit { .. } => "pairCommit",
            Message::PairNonce { .. } => "pairNonce",
            Message::PairReveal { .. } => "pairReveal",
            Message::Offer { .. } => "offer",
            Message::Accept => "accept",
            Message::FileStart { .. } => "fileStart",
            Message::Done => "done",
            Message::Finished => "finished",
            Message::Cancel => "cancel",
            Message::Blob { .. } => "blob",
            Message::Clipboard => "clipboard",
            Message::Unknown => "an unknown message",
        }
    }
}

/// One file or folder of an offer.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Entry {
    /// The relative path, `/`-separated.
    pub path: String,
    /// The file's length; 0 for a folder.
    #[serde(default)]
    pub size: u64,
    /// Whether this is a folder.
    #[serde(default)]
    pub dir: bool,
}

/// The entries of an offer, as its blob carries them.
pub type OfferEntries = Vec<Entry>;

#[cfg(test)]
mod tests {
    use super::*;

    /// A message type from a later version reads as `Unknown` rather than
    /// failing the connection; a known one with an extra field still reads.
    #[test]
    fn later_messages_and_fields_are_tolerated() {
        let unknown: Message =
            serde_json::from_str(r#"{"type": "displayLayout", "screens": 2}"#).unwrap();
        assert_eq!(unknown, Message::Unknown);
        let ping: Message = serde_json::from_str(r#"{"type": "ping", "extra": 1}"#).unwrap();
        assert_eq!(ping, Message::Ping);
        let hello: Message = serde_json::from_str(
            r#"{"type": "hello", "purpose": "teleport", "name": "n", "os": "macos", "version": 2, "port": 1}"#,
        )
        .unwrap();
        assert!(matches!(
            hello,
            Message::Hello {
                purpose: Purpose::Unknown,
                ..
            }
        ));
    }
}
