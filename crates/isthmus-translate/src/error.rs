//! What the translator reports failing to its callers.

use std::path::PathBuf;

use snafu::Snafu;

/// What went wrong, by the step that failed.
#[derive(Debug, Snafu)]
#[snafu(visibility(pub(crate)))]
pub enum Error {
    /// `translate.json` could not be read.
    #[snafu(display("could not read {}", path.display()))]
    ReadSettings {
        path: PathBuf,
        source: std::io::Error,
    },

    /// `translate.json` is not what this version can read; it is left alone.
    #[snafu(display("{} is not valid", path.display()))]
    ParseSettings {
        path: PathBuf,
        source: serde_json::Error,
    },

    /// `translate.json` could not be replaced.
    #[snafu(display("could not save the translator's settings"))]
    WriteSettings { source: isthmus_core::Error },

    /// The address is not one a request can go to.
    #[snafu(display("the address must start with http:// or https:// and name a server"))]
    InvalidAddress,

    /// The key holds something no HTTP header can carry.
    #[snafu(display("the API key must be plain characters without spaces"))]
    InvalidKey,

    /// The shortcut is a key other apps need for typing.
    #[snafu(display("the shortcut needs Ctrl, Alt, Command or a function key"))]
    InvalidShortcut,

    /// The Keychain or the Credential Manager refused.
    #[snafu(display("the system could not keep the API key: {reason}"))]
    Vault { reason: String },

    /// There is nothing to translate.
    #[snafu(display("there is no text to translate"))]
    NoText,

    /// No service is set up: no Liftgate here and no address of the user's.
    #[snafu(display("no translation service is set up"))]
    NoService,

    /// Liftgate is not installed, or its program could not be found.
    #[snafu(display("the lg command was not found"))]
    LiftgateMissing,

    /// `lg up` did not get the gateway running.
    #[snafu(display("lg up did not start the gateway: {reason}"))]
    LiftgateStart { reason: String },

    /// The system refused to press the keys for a copy or a paste.
    #[snafu(display("the system did not press the keys: {reason}"))]
    Press { reason: String },

    /// The app is quitting.
    #[snafu(display("Isthmus is quitting"))]
    ShutDown,
}
