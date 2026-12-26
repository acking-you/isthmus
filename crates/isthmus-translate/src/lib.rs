//! The translator behind the popup a global shortcut opens.
//!
//! This crate decides and prepares; it never talks to the network. It reads
//! the text's language and picks the target ([`language`]), finds the
//! service ([`liftgate`], or the user's own address) and builds one
//! Responses API request ([`request`]). The app streams the answer, as it
//! does its other downloads, so no HTTP client enters the workspace.
//!
//! The choices live in `translate.json` ([`settings`]). The API key does
//! not: it goes to the macOS Keychain or the Windows Credential Manager
//! ([`Vault`]), belongs to the origin it was saved for, and is forgotten
//! when the address moves to another one. No key and no text to translate is
//! ever logged.
//!
//! The global shortcut, the popup's window and reading a selection through
//! the accessibility interfaces belong to the two desktop runners. What
//! they cannot read is copied with [`press`], for which the app borrows the
//! clipboard from `isthmus-clipboard` and puts it back.
//!
//! This crate is the service: [`TranslateService`] owns the choices in
//! memory, the order in which a key is forgotten and an address saved, and
//! the status the window shows. It leaves each part that needs none of that
//! to a crate below, which it re-exports at the path the code had as a
//! module here:
//!
//! - `isthmus-language` ([`language`]): the text's language and direction.
//! - `isthmus-responses` ([`request`]): addresses, the key, one request.
//! - `isthmus-translate-shortcut` ([`shortcut`]): the key and its codes.
//! - `isthmus-translate-settings` ([`settings`]): `translate.json`.
//! - `isthmus-liftgate` ([`liftgate`]): finding and starting the gateway.
//! - `isthmus-key-vault` ([`Vault`], [`SystemVault`]): where the key is kept.
//! - `isthmus-keystroke` ([`Keystroke`]): the copy and paste keys.
//! - `isthmus-translate-apps` ([`apps`], [`running_apps`]): the programs
//!   that keep the shortcut.

mod error;
mod service;

pub use isthmus_language as language;
pub use isthmus_liftgate as liftgate;
pub use isthmus_responses as request;
pub use isthmus_translate_settings as settings;
pub use isthmus_translate_shortcut as shortcut;

/// The Windows programs the shortcut gives way to, where they were before
/// `isthmus-translate-apps` took them and the list of running programs.
pub mod apps {
    pub use isthmus_translate_apps::{WINDOWS_CODE_EDITORS, WINDOWS_REMOTE_DESKTOPS};
}

pub use isthmus_key_vault::{SystemVault, Vault, VaultError};
pub use isthmus_keystroke::{Keystroke, PressError};
pub use isthmus_translate_apps::{App, running_apps};
use snafu::ResultExt;

pub use crate::error::Error;
pub use crate::language::{Direction, Language};
pub use crate::liftgate::StartError;
pub use crate::request::Request;
pub use crate::service::{TranslateOptions, TranslateService, TranslateStatus, Translation};
pub use crate::settings::TranslateSettings;

/// Whether this system has a translator.
pub const SUPPORTED: bool = cfg!(any(target_os = "macos", windows));

/// Presses `keystroke` in the app in front. It returns once the keys are
/// queued, not once the app acted on them.
pub fn press(keystroke: Keystroke) -> Result<(), Error> {
    isthmus_keystroke::press(keystroke).context(error::PressSnafu)
}
