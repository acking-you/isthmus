//! Pressing the copy and paste keys in the app in front.
//!
//! An app that does not tell the accessibility interfaces what is selected
//! still copies it when asked, and pastes what it is handed. So the
//! translator presses the keys for the user: ⌘C and ⌘V on a Mac,
//! Ctrl+Insert and Ctrl+V on Windows.
//!
//! This crate decides which keys make the chord on each system and posts
//! them. It never touches the clipboard: borrowing it around a press, and
//! putting it back, is `isthmus-clipboard`'s. Only `platform` names an OS
//! API.

mod platform;

use snafu::Snafu;

/// Keys the translator presses for the user in the app they came from.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Keystroke {
    /// Copy the selection.
    Copy,
    /// Paste over it.
    Paste,
}

/// Why the keys for a copy or a paste were not pressed.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Snafu)]
pub enum PressError {
    /// macOS lets only an app with Accessibility post keys.
    #[snafu(display("Accessibility is not granted"))]
    NoAccessibility,

    /// macOS returned no event to post.
    #[snafu(display("macOS made no event"))]
    NoEvent,

    /// Windows drops keys sent to a program above this one.
    #[snafu(display("the app in front runs as administrator"))]
    Elevated,

    /// Windows took fewer keys than it was handed.
    #[snafu(display("Windows did not deliver the keys to this app"))]
    NotDelivered,

    /// This system has no keys to press.
    #[snafu(display("not available on this system"))]
    Unavailable,
}

/// Presses `keystroke` in the app in front. It returns once the keys are
/// queued, not once the app acted on them.
pub fn press(keystroke: Keystroke) -> Result<(), PressError> {
    platform::press(keystroke)
}
