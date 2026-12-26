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
//! they cannot read is copied with [`press`], for which the FFI borrows the
//! clipboard from `isthmus-clipboard` and puts it back.

pub mod apps;
mod error;
pub mod liftgate;
mod platform;
mod service;
pub mod settings;
mod vault;

pub use isthmus_language as language;
pub use isthmus_responses as request;
pub use isthmus_translate_shortcut as shortcut;

pub use crate::error::Error;
pub use crate::language::{Direction, Language};
pub use crate::liftgate::StartError;
pub use crate::platform::{
    App, Keystroke, PressError, SUPPORTED, SystemVault, press, running_apps,
};
pub use crate::request::Request;
pub use crate::service::{TranslateOptions, TranslateService, TranslateStatus, Translation};
pub use crate::settings::TranslateSettings;
pub use crate::vault::{Vault, VaultError};
