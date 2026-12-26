//! What the user has set up on this Mac, read and never written.
//!
//! `hotkeys` reads the system hotkeys the Windows shortcuts trigger, so
//! the engine posts what the user really has bound. `input_sources` says
//! whether there is an input method for a Shift tap to switch to.
//! `display` measures the main display's panel pixels per point, which the
//! pointer plan divides by. What these values change is decided by the
//! engine and the pointer plan. The crate is empty on every system but
//! macOS.

#![cfg(target_os = "macos")]

pub mod display;
pub mod hotkeys;
pub mod input_sources;
