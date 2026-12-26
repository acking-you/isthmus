//! The error crossing the FFI boundary: a code for Dart to branch on, a
//! sentence for a person.
//!
//! There is deliberately no `From<String>` and no blanket `From` for the
//! service's error: every site picks a code, and the service's errors go
//! through [`CtlError::from_service`], whose exhaustive match makes a new
//! variant of [`isthmus_input::Error`] a compile error here until someone
//! decides its code. The cause chain goes to the log, not into the
//! envelope: the sentence is what the window shows, the chain is what a
//! developer reads.

use std::fmt;

use isthmus_awake::Error as AwakeError;
use isthmus_core::Causes;
use isthmus_input::Error as ServiceError;
use isthmus_link::Error as LinkError;
use isthmus_translate::Error as TranslateError;
use serde::Serialize;

/// What kind of failure this is. Dart treats a code it does not know as
/// `INTERNAL`, so adding one is not a breaking change.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum ErrorCode {
    /// The request was rejected before anything was attempted: not JSON, no
    /// or an unknown `op`, a missing or malformed argument, a null handle.
    InvalidArgument,
    /// The op needs the service, and it has not started in this process, or
    /// it has already shut down.
    NotRunning,
    /// Another Isthmus process holds the instance lock.
    AnotherInstance,
    /// macOS has not granted a permission the op needs.
    PermissionMissing,
    /// The op cannot work on this system.
    Unsupported,
    /// A local file could not be read or written, or holds something that
    /// cannot be read back (the settings file, the data directory).
    Io,
    /// Another pairing is in progress; try again when it ends.
    Busy,
    /// The network or the other device cannot be reached right now.
    Unavailable,
    /// The op needs something the user has not set up yet: a translation
    /// service.
    NotConfigured,
    /// Anything with no more specific answer, a caught panic included.
    Internal,
}

/// An error with a machine-readable code and a human sentence.
#[derive(Debug, Clone)]
pub struct CtlError {
    code: ErrorCode,
    message: String,
}

impl CtlError {
    /// The general constructor, for a site whose code is chosen at run time.
    pub fn new(code: ErrorCode, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }

    /// The code the envelope carries beside the sentence.
    pub fn code(&self) -> ErrorCode {
        self.code
    }

    /// A request the library refused before doing anything.
    pub fn invalid_argument(message: impl Into<String>) -> Self {
        Self::new(ErrorCode::InvalidArgument, message)
    }

    /// An op that needs the service while it is not running.
    pub fn not_running(message: impl Into<String>) -> Self {
        Self::new(ErrorCode::NotRunning, message)
    }

    /// A failure with no more specific answer.
    pub fn internal(message: impl Into<String>) -> Self {
        Self::new(ErrorCode::Internal, message)
    }

    /// The service's failure as the window sees it: its code, and its own
    /// sentence without the cause chain, which is logged here instead.
    pub fn from_service(error: ServiceError) -> Self {
        let code = service_code(&error);
        tracing::warn!(?code, error = %Causes(&error), "an Isthmus operation failed");
        Self::new(code, error.to_string())
    }

    /// File sharing's failure as the window sees it, like
    /// [`Self::from_service`].
    pub fn from_link(error: LinkError) -> Self {
        let code = link_code(&error);
        tracing::warn!(?code, error = %Causes(&error), "a file sharing operation failed");
        Self::new(code, sentence(code, &error))
    }

    /// A keep-awake failure, with the code `awake_code` gives it.
    pub fn from_awake(error: AwakeError) -> Self {
        let code = awake_code(&error);
        tracing::warn!(?code, error = %Causes(&error), "a keep-awake operation failed");
        let message = match &error {
            // The system's own reason, which the switch shows.
            AwakeError::Refused { .. } => Causes(&error).to_string(),
            AwakeError::Settings { .. } | AwakeError::Unsupported | AwakeError::ShutDown => {
                sentence(code, &error)
            }
        };
        Self::new(code, message)
    }

    /// A translator failure, with the code `translate_code` gives it.
    pub fn from_translate(error: TranslateError) -> Self {
        let code = translate_code(&error);
        tracing::warn!(?code, error = %Causes(&error), "a translator operation failed");
        let message = match &error {
            // The system's own reason, which is the part someone can act on.
            TranslateError::Vault { .. }
            | TranslateError::LiftgateStart { .. }
            | TranslateError::Press { .. } => Causes(&error).to_string(),
            TranslateError::Settings { .. }
            | TranslateError::InvalidAddress
            | TranslateError::InvalidKey
            | TranslateError::InvalidShortcut
            | TranslateError::NoText
            | TranslateError::NoService
            | TranslateError::LiftgateMissing
            | TranslateError::ShutDown => sentence(code, &error),
        };
        Self::new(code, message)
    }
}

/// The code for each of keep-awake's failures: its file is `IO`, a system
/// without the feature `UNSUPPORTED`, a quit `NOT_RUNNING`, and a system
/// that refused the request `INTERNAL`, with the system's reason in the
/// sentence.
pub fn awake_code(error: &AwakeError) -> ErrorCode {
    match error {
        AwakeError::Settings { .. } => ErrorCode::Io,
        AwakeError::Unsupported => ErrorCode::Unsupported,
        AwakeError::Refused { .. } => ErrorCode::Internal,
        AwakeError::ShutDown => ErrorCode::NotRunning,
    }
}

/// The code for each of the translator's failures. What the user typed is
/// `INVALID_ARGUMENT`, a gateway that does not come up `UNAVAILABLE`, and
/// no service at all `NOT_CONFIGURED`, on which the popup offers to set one
/// up.
pub fn translate_code(error: &TranslateError) -> ErrorCode {
    match error {
        TranslateError::Settings { .. } => ErrorCode::Io,
        TranslateError::InvalidAddress
        | TranslateError::InvalidKey
        | TranslateError::InvalidShortcut
        | TranslateError::NoText => ErrorCode::InvalidArgument,
        TranslateError::NoService => ErrorCode::NotConfigured,
        TranslateError::LiftgateMissing | TranslateError::LiftgateStart { .. } => {
            ErrorCode::Unavailable
        }
        TranslateError::Vault { .. } | TranslateError::Press { .. } => ErrorCode::Internal,
        TranslateError::ShutDown => ErrorCode::NotRunning,
    }
}

/// The code for each of file sharing's failures. A request naming a device,
/// a transfer or a code that does not fit is `INVALID_ARGUMENT`; the network
/// not answering is `UNAVAILABLE`, which the window shows as "try again".
pub fn link_code(error: &LinkError) -> ErrorCode {
    match error {
        LinkError::State { .. }
        | LinkError::Lock { .. }
        | LinkError::Source { .. }
        | LinkError::ReceiveDir { .. }
        | LinkError::Reveal { .. } => ErrorCode::Io,
        LinkError::Key { .. } | LinkError::Runtime { .. } => ErrorCode::Internal,
        LinkError::AnotherInstance => ErrorCode::AnotherInstance,
        LinkError::Listen { .. } | LinkError::Discovery { .. } | LinkError::PeerOffline { .. } => {
            ErrorCode::Unavailable
        }
        LinkError::UnknownPeer { .. }
        | LinkError::NotPaired { .. }
        | LinkError::InvalidAddress
        | LinkError::InvalidCode
        | LinkError::NoPairing
        | LinkError::NothingToSend
        | LinkError::TooManyFiles { .. }
        | LinkError::UnknownTransfer { .. }
        | LinkError::InvalidName { .. } => ErrorCode::InvalidArgument,
        LinkError::PairingBusy => ErrorCode::Busy,
        LinkError::ShutDown => ErrorCode::NotRunning,
    }
}

/// The code for each of the service's failures.
///
/// `ParseSettings` is `IO`, not `INTERNAL`: it means the settings file on
/// disk holds something unreadable (edited by hand, or written by a broken
/// tool), which the user can fix or remove, not a bug in this library.
/// `Encode` and `System` are `INTERNAL`: the library could not serialize its
/// own data, or macOS refused a call with a status the window cannot act on.
pub fn service_code(error: &ServiceError) -> ErrorCode {
    match error {
        ServiceError::ReadSettings { .. }
        | ServiceError::ParseSettings { .. }
        | ServiceError::WriteFile { .. }
        | ServiceError::DataDir { .. } => ErrorCode::Io,
        ServiceError::Encode { .. } | ServiceError::System { .. } => ErrorCode::Internal,
        ServiceError::AnotherInstance => ErrorCode::AnotherInstance,
        ServiceError::NotRunning => ErrorCode::NotRunning,
        ServiceError::Unsupported { .. } => ErrorCode::Unsupported,
        ServiceError::PermissionMissing { .. } => ErrorCode::PermissionMissing,
    }
}

/// The sentence a failure shows: for a file that could not be read or
/// written, every cause down to the system's own words and the path, which
/// is what someone fixing it needs and what nobody can see in a log on a PC;
/// otherwise the failure's own sentence.
fn sentence(code: ErrorCode, error: &dyn std::error::Error) -> String {
    match code {
        ErrorCode::Io => Causes(error).to_string(),
        ErrorCode::InvalidArgument
        | ErrorCode::NotRunning
        | ErrorCode::AnotherInstance
        | ErrorCode::PermissionMissing
        | ErrorCode::Unsupported
        | ErrorCode::Busy
        | ErrorCode::Unavailable
        | ErrorCode::NotConfigured
        | ErrorCode::Internal => error.to_string(),
    }
}

impl fmt::Display for CtlError {
    /// Just the sentence; the code travels beside it in the envelope, so
    /// repeating it here would double it in every toast.
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.message)
    }
}

impl std::error::Error for CtlError {}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use super::*;

    fn io_error() -> std::io::Error {
        std::io::Error::new(std::io::ErrorKind::PermissionDenied, "denied")
    }

    fn json_error() -> serde_json::Error {
        serde_json::from_str::<serde_json::Value>("{").unwrap_err()
    }

    /// Each of the service's failures reaches Dart with the code the
    /// architecture's table gives it, so the window can branch on it.
    #[test]
    fn every_service_failure_maps_to_its_documented_code() {
        let path = PathBuf::from("/nowhere/settings.json");
        let cases = [
            (
                ServiceError::ReadSettings {
                    path: path.clone(),
                    source: io_error(),
                },
                ErrorCode::Io,
            ),
            (
                ServiceError::ParseSettings {
                    path: path.clone(),
                    source: json_error(),
                },
                ErrorCode::Io,
            ),
            (
                ServiceError::WriteFile {
                    path,
                    source: isthmus_core::Error::NoHome,
                },
                ErrorCode::Io,
            ),
            (
                ServiceError::DataDir {
                    source: isthmus_core::Error::NoHome,
                },
                ErrorCode::Io,
            ),
            (
                ServiceError::Encode {
                    what: "settings",
                    source: json_error(),
                },
                ErrorCode::Internal,
            ),
            (ServiceError::AnotherInstance, ErrorCode::AnotherInstance),
            (ServiceError::NotRunning, ErrorCode::NotRunning),
            (
                ServiceError::Unsupported { what: "pointer" },
                ErrorCode::Unsupported,
            ),
            (
                ServiceError::PermissionMissing {
                    what: "Accessibility",
                },
                ErrorCode::PermissionMissing,
            ),
            (
                ServiceError::System {
                    what: "the event tap",
                    status: -1,
                },
                ErrorCode::Internal,
            ),
        ];
        for (error, code) in cases {
            let text = error.to_string();
            let ctl = CtlError::from_service(error);
            assert_eq!(ctl.code(), code, "{text}");
            assert_eq!(ctl.to_string(), text, "the sentence is the service's own");
        }
    }

    /// File sharing's failures reach Dart with the codes the window
    /// branches on: a bad request, a busy pairing, an absent peer.
    #[test]
    fn link_failures_map_to_their_codes() {
        let cases = [
            (LinkError::InvalidCode, ErrorCode::InvalidArgument),
            (
                LinkError::NotPaired { id: "x".into() },
                ErrorCode::InvalidArgument,
            ),
            (LinkError::PairingBusy, ErrorCode::Busy),
            (
                LinkError::PeerOffline { id: "x".into() },
                ErrorCode::Unavailable,
            ),
            (LinkError::AnotherInstance, ErrorCode::AnotherInstance),
            (
                LinkError::Source {
                    path: PathBuf::from("/x"),
                    source: io_error(),
                },
                ErrorCode::Io,
            ),
            (LinkError::ShutDown, ErrorCode::NotRunning),
        ];
        for (error, code) in cases {
            let text = error.to_string();
            let full = Causes(&error).to_string();
            let ctl = CtlError::from_link(error);
            assert_eq!(ctl.code(), code, "{text}");
            // A file's failure shows its causes, the rest their sentence.
            let shown = if code == ErrorCode::Io { full } else { text };
            assert_eq!(ctl.to_string(), shown);
        }
    }

    /// A state file that cannot be written says which file and why, down to
    /// the system's words: on a PC nobody reads the log.
    #[test]
    fn a_file_failure_shows_the_path_and_the_system_error() {
        let error = LinkError::State {
            source: isthmus_core::Error::Write {
                path: PathBuf::from("/data/link-identity.json"),
                source: io_error(),
            }
            .into(),
        };
        let ctl = CtlError::from_link(error);
        assert_eq!(ctl.code(), ErrorCode::Io);
        let shown = ctl.to_string();
        assert!(shown.starts_with("could not write "), "{shown}");
        assert!(shown.contains("link-identity.json"), "{shown}");
        assert!(shown.ends_with("denied"), "{shown}");
    }

    /// Where the system refused the translator, its reason is in the
    /// sentence, as the window has nothing else to show.
    #[test]
    fn a_translator_failure_shows_the_reason_the_system_gave() {
        use isthmus_translate::{StartError, VaultError};
        let shown = |error: TranslateError| CtlError::from_translate(error).to_string();
        assert_eq!(
            shown(TranslateError::Vault {
                source: VaultError::Unavailable
            }),
            "the system could not keep the API key: this system has no key store Isthmus knows"
        );
        assert_eq!(
            shown(StartError::TimedOut.into()),
            "lg up did not start the gateway: it took too long"
        );
        assert_eq!(
            shown(StartError::from(io_error()).into()),
            "lg up did not start the gateway: denied"
        );
        assert_eq!(
            shown(StartError::NoProgram.into()),
            "the lg command was not found"
        );
    }

    /// The log gets the whole chain, so a developer sees why a file could
    /// not be read even though the window shows one sentence.
    #[test]
    fn the_logged_chain_includes_every_cause() {
        let error = ServiceError::ReadSettings {
            path: PathBuf::from("/x/settings.json"),
            source: io_error(),
        };
        assert_eq!(
            Causes(&error).to_string(),
            format!("{error}: {}", io_error())
        );
    }
}
