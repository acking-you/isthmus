//! Windows programs the shortcut behaves differently in, by file name. A
//! Mac's are the input crate's bundle identifier lists.
//!
//! This crate decides which Windows programs keep the translator's shortcut
//! out of the box, and lists the programs with a window now so the user can
//! add more. Whether a listed app keeps the shortcut is a setting, and
//! registering the shortcut around them is the runners'. Only `windows.rs`
//! names an OS API.

#[cfg(windows)]
mod windows;

use serde::Serialize;

#[cfg(windows)]
use crate::windows::running_apps as system_apps;

/// Remote desktops and virtual machines: a key pressed there belongs to
/// the computer on screen.
pub const WINDOWS_REMOTE_DESKTOPS: &[&str] = &[
    "mstsc.exe",
    "msrdc.exe",
    "msrdcw.exe",
    "Windows365.exe",
    "vmconnect.exe",
    "vmware.exe",
    "vmplayer.exe",
    "vmware-view.exe",
    "horizon-client.exe",
    "VirtualBoxVM.exe",
    "CDViewer.exe",
    "wfica32.exe",
    "rustdesk.exe",
    "TeamViewer.exe",
    "AnyDesk.exe",
    "parsecd.exe",
    "Moonlight.exe",
    "nxplayer.bin.exe",
    "vncviewer.exe",
    "RemoteDesktopManager.exe",
];

/// VS Code and its relatives, where Ctrl+` shows and hides the terminal.
pub const WINDOWS_CODE_EDITORS: &[&str] = &[
    "Code.exe",
    "Code - Insiders.exe",
    "VSCodium.exe",
    "Cursor.exe",
    "Windsurf.exe",
    "Antigravity.exe",
    "Trae.exe",
    "Kiro.exe",
];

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
    let mut apps = system_apps();
    apps.sort_by_key(|app| app.name.to_lowercase());
    apps.dedup_by(|a, b| a.id.eq_ignore_ascii_case(&b.id));
    apps
}

/// The input crate lists a Mac's apps, and no other system has a
/// translator.
#[cfg(not(windows))]
fn system_apps() -> Vec<App> {
    Vec::new()
}
