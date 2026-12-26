//! The global shortcut: a physical key and its modifiers.
//!
//! A key is kept by its place on the keyboard, under its W3C `code` name
//! (`Backquote`, `KeyT`), so the shortcut stays on the same key under
//! another keyboard layout or on the other system. The runners register it:
//! macOS by its virtual keycode, Windows by the scan code, which it turns
//! into the active layout's virtual key.
//!
//! This crate decides which keys a shortcut may use and whether a
//! combination leaves typing alone. Registering it with the system is the
//! runners', and saving it is the settings'.

use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};

/// The default: Ctrl+`, Control on a Mac too.
pub const DEFAULT_KEY: &str = "Backquote";

/// A key and what is held with it. `option` is Alt and `command` is the
/// Windows key on a PC.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Shortcut {
    pub key: String,
    #[serde(default)]
    pub control: bool,
    #[serde(default)]
    pub option: bool,
    #[serde(default)]
    pub shift: bool,
    #[serde(default)]
    pub command: bool,
    /// Keys a later version wrote.
    #[serde(flatten)]
    pub unknown: Map<String, Value>,
}

impl Default for Shortcut {
    fn default() -> Self {
        Self {
            key: DEFAULT_KEY.into(),
            control: true,
            option: false,
            shift: false,
            command: false,
            unknown: Map::new(),
        }
    }
}

impl Shortcut {
    /// Whether it can be a global shortcut: a key both systems have, and
    /// held with something, since a bare letter would stop typing it. A
    /// function key may stand alone.
    pub fn valid(&self) -> bool {
        self.codes()
            .is_some_and(|codes| self.control || self.option || self.command || codes.function)
    }

    /// The number this system's runner registers it by; `None` for a key
    /// this version does not know.
    pub fn native_code(&self) -> Option<u16> {
        let codes = self.codes()?;
        Some(if cfg!(windows) { codes.scan } else { codes.mac })
    }

    fn codes(&self) -> Option<Codes> {
        KEYS.iter()
            .find(|(name, ..)| *name == self.key)
            .map(|&(name, mac, scan)| Codes {
                mac,
                scan,
                function: name.len() > 1
                    && name.starts_with('F')
                    && name[1..].parse::<u8>().is_ok(),
            })
    }
}

struct Codes {
    mac: u16,
    scan: u16,
    function: bool,
}

/// Every key a shortcut can use: its W3C code name, macOS's virtual keycode
/// (`HIToolbox/Events.h`) and the PC's set 1 scan code.
const KEYS: &[(&str, u16, u16)] = &[
    ("Backquote", 0x32, 0x29),
    ("KeyA", 0x00, 0x1E),
    ("KeyB", 0x0B, 0x30),
    ("KeyC", 0x08, 0x2E),
    ("KeyD", 0x02, 0x20),
    ("KeyE", 0x0E, 0x12),
    ("KeyF", 0x03, 0x21),
    ("KeyG", 0x05, 0x22),
    ("KeyH", 0x04, 0x23),
    ("KeyI", 0x22, 0x17),
    ("KeyJ", 0x26, 0x24),
    ("KeyK", 0x28, 0x25),
    ("KeyL", 0x25, 0x26),
    ("KeyM", 0x2E, 0x32),
    ("KeyN", 0x2D, 0x31),
    ("KeyO", 0x1F, 0x18),
    ("KeyP", 0x23, 0x19),
    ("KeyQ", 0x0C, 0x10),
    ("KeyR", 0x0F, 0x13),
    ("KeyS", 0x01, 0x1F),
    ("KeyT", 0x11, 0x14),
    ("KeyU", 0x20, 0x16),
    ("KeyV", 0x09, 0x2F),
    ("KeyW", 0x0D, 0x11),
    ("KeyX", 0x07, 0x2D),
    ("KeyY", 0x10, 0x15),
    ("KeyZ", 0x06, 0x2C),
    ("Digit1", 0x12, 0x02),
    ("Digit2", 0x13, 0x03),
    ("Digit3", 0x14, 0x04),
    ("Digit4", 0x15, 0x05),
    ("Digit5", 0x17, 0x06),
    ("Digit6", 0x16, 0x07),
    ("Digit7", 0x1A, 0x08),
    ("Digit8", 0x1C, 0x09),
    ("Digit9", 0x19, 0x0A),
    ("Digit0", 0x1D, 0x0B),
    ("Minus", 0x1B, 0x0C),
    ("Equal", 0x18, 0x0D),
    ("BracketLeft", 0x21, 0x1A),
    ("BracketRight", 0x1E, 0x1B),
    ("Backslash", 0x2A, 0x2B),
    ("Semicolon", 0x29, 0x27),
    ("Quote", 0x27, 0x28),
    ("Comma", 0x2B, 0x33),
    ("Period", 0x2F, 0x34),
    ("Slash", 0x2C, 0x35),
    ("Space", 0x31, 0x39),
    ("F1", 0x7A, 0x3B),
    ("F2", 0x78, 0x3C),
    ("F3", 0x63, 0x3D),
    ("F4", 0x76, 0x3E),
    ("F5", 0x60, 0x3F),
    ("F6", 0x61, 0x40),
    ("F7", 0x62, 0x41),
    ("F8", 0x64, 0x42),
    ("F9", 0x65, 0x43),
    ("F10", 0x6D, 0x44),
    ("F11", 0x67, 0x57),
    ("F12", 0x6F, 0x58),
];

#[cfg(test)]
mod tests {
    use super::*;

    fn key(name: &str) -> Shortcut {
        Shortcut {
            key: name.into(),
            control: false,
            ..Shortcut::default()
        }
    }

    /// Ctrl+` out of the box, on the key above Tab on both systems. A
    /// letter needs something held with it, Shift alone still types, and a
    /// key this version does not know registers nothing.
    #[test]
    fn a_shortcut_never_takes_a_typing_key() {
        let default = Shortcut::default();
        assert!(default.valid());
        assert_eq!(
            default.native_code(),
            Some(if cfg!(windows) { 0x29 } else { 0x32 })
        );
        assert!(!key("KeyT").valid());
        assert!(
            !Shortcut {
                shift: true,
                ..key("KeyT")
            }
            .valid()
        );
        assert!(
            Shortcut {
                option: true,
                ..key("KeyT")
            }
            .valid()
        );
        assert!(key("F6").valid());
        assert!(
            !Shortcut {
                control: true,
                ..key("Fn")
            }
            .valid()
        );
        assert_eq!(key("Fn").native_code(), None);
    }

    /// No two keys share a code, which would register one for the other.
    #[test]
    fn every_key_has_codes_of_its_own() {
        for (index, (name, mac, scan)) in KEYS.iter().enumerate() {
            for (other, other_mac, other_scan) in &KEYS[index + 1..] {
                assert!(mac != other_mac && scan != other_scan, "{name} and {other}");
            }
        }
    }
}
