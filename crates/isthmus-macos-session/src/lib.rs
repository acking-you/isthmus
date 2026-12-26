//! What the user's login session tells Isthmus, and the login item.
//!
//! This crate reads and watches. `permissions` reads Accessibility without
//! ever prompting and holds the decisions that follow a change. `workspace`
//! reports the app in front, wake and session switches from the main
//! thread's observers. `secure` reads Secure Event Input. `login` registers
//! the app to launch at login. What to do about any of it (retry the tap,
//! reclassify the app, pause) is the service's. The crate is empty on every
//! system but macOS.

#![cfg(target_os = "macos")]

pub mod login;
pub mod permissions;
pub mod secure;
pub mod workspace;
