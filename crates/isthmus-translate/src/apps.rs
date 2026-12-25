//! Windows programs the shortcut behaves differently in, by file name. A
//! Mac's are the input crate's bundle identifier lists.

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
