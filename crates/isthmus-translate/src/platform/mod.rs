//! The translator's system calls: the vault for the key, the keys pressed
//! to copy a selection or paste a translation, and the running programs.
//! Only `macos.rs` and `windows.rs` name an OS API; any other system gets
//! `other.rs`, which says it cannot.

#[cfg(target_os = "macos")]
mod macos;
#[cfg(not(any(target_os = "macos", windows)))]
mod other;
#[cfg(windows)]
mod windows;

#[cfg(target_os = "macos")]
use macos as system;
#[cfg(not(any(target_os = "macos", windows)))]
use other as system;
#[cfg(windows)]
use windows as system;

use serde::Serialize;

use crate::error::Error;

pub(crate) use system::without_window;
pub use system::{SUPPORTED, SystemVault};

/// Keys the translator presses for the user in the app they came from.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Keystroke {
    /// Copy the selection.
    Copy,
    /// Paste over it.
    Paste,
}

/// Presses `keystroke` in the app in front. It returns once the keys are
/// queued, not once the app acted on them.
pub fn press(keystroke: Keystroke) -> Result<(), Error> {
    system::press(keystroke).map_err(|reason| Error::Press { reason })
}

/// A program with a window, for choosing one that keeps the shortcut.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct App {
    pub name: String,
    pub id: String,
}

/// The programs with a window now, by name, each once. Empty on a Mac,
/// where the input crate lists them by bundle identifier.
pub fn running_apps() -> Vec<App> {
    let mut apps = system::running_apps();
    apps.sort_by_key(|app| app.name.to_lowercase());
    apps.dedup_by(|a, b| a.id.eq_ignore_ascii_case(&b.id));
    apps
}
