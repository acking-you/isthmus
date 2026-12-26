//! What the translator reports failing to its callers.

use snafu::Snafu;

use isthmus_key_vault::VaultError;
use isthmus_keystroke::PressError;
use isthmus_liftgate::StartError;
use isthmus_translate_settings::Invalid;

/// What went wrong, by the step that failed.
#[derive(Debug, Snafu)]
#[snafu(visibility(pub(crate)))]
pub enum Error {
    /// `translate.json` could not be read, understood or replaced.
    #[snafu(transparent)]
    Settings { source: isthmus_state_file::Error },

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
    #[snafu(display("the system could not keep the API key"))]
    Vault { source: VaultError },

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
    #[snafu(display("lg up did not start the gateway"))]
    LiftgateStart { source: StartError },

    /// The system refused to press the keys for a copy or a paste.
    #[snafu(display("the system did not press the keys"))]
    Press { source: PressError },

    /// The app is quitting.
    #[snafu(display("Isthmus is quitting"))]
    ShutDown,
}

impl From<StartError> for Error {
    fn from(source: StartError) -> Self {
        match source {
            StartError::NoProgram => Error::LiftgateMissing,
            StartError::Remote
            | StartError::Run { .. }
            | StartError::Exited { .. }
            | StartError::TimedOut => Error::LiftgateStart { source },
        }
    }
}

impl From<Invalid> for Error {
    fn from(invalid: Invalid) -> Self {
        match invalid {
            Invalid::Shortcut => Error::InvalidShortcut,
            Invalid::Address => Error::InvalidAddress,
        }
    }
}
