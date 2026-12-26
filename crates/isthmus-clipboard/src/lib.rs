//! The system clipboard, for sharing it with paired computers.
//!
//! A [`Watcher`] thread asks the system four times a second whether anything
//! was copied (macOS's `changeCount`, Windows' clipboard sequence number:
//! both a counter read without touching the contents), and only when the
//! counter moved does it read the text and hand it on. Text another
//! computer sent goes onto the clipboard through the same watcher, which
//! remembers it so that it is not sent straight back.
//!
//! macOS asks the user before an app reads the clipboard by itself (its
//! "Paste from Other Apps" privacy setting), so on a Mac the watcher reads
//! what was copied only once the user has set Isthmus to always allow
//! ([`Access`]); until then it counts the copies it could not share, and
//! [`Watcher::request_access`] raises the system's prompt once, which also
//! lists Isthmus in System Settings. Writing needs no permission.
//!
//! What a password manager copies is not shared: macOS apps mark it
//! `org.nspasteboard.ConcealedType` or `TransientType`, Windows apps put
//! `ExcludeClipboardContentFromMonitorProcessing` beside it, and both mean
//! "do not record or sync this". Text only, up to [`MAX_TEXT`] bytes.
//!
//! The decisions ([`Decider`]) are plain logic tested on values; reading and
//! writing the clipboard is the platform's ([`Pasteboard`]), and no test
//! touches the real one.
//!
//! This crate decides what is shared, when the clipboard is looked at and
//! how it is lent to the translator and put back ([`borrow`]). It leaves
//! the system calls to `isthmus-pasteboard`, whose items it re-exports at
//! the paths they had here, and it sends nothing itself: the app joins the
//! watcher to file sharing.

pub mod borrow;
mod decide;
#[cfg(test)]
mod fake;
mod watch;

use std::time::Duration;

pub use isthmus_pasteboard::{Access, Contents, Error, MAX_TEXT, Pasteboard, SystemPasteboard};

pub use crate::decide::Decider;
pub use crate::watch::Watcher;

/// How often the watcher looks at the counter.
pub const POLL: Duration = Duration::from_millis(250);
