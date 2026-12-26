//! The `isthmus-hid` thread: one HID event-system client, its services,
//! hot-plug, wake, and every property write with its journal.
//!
//! This crate carries out what `isthmus-input-hid-plan` decides. It owns
//! the IOKit client, reads and writes the properties, and runs the thread
//! that reconciles on hot-plug, wake and command. Which service gets which
//! value, and the order of journal and write, are the plan's. It is empty
//! on every system but macOS.
//!
//! **Why one thread with its own run loop.** IOKit delivers matching,
//! removal, property-changed and power notifications to a run loop, and
//! the client and its service objects are not thread-safe. So one thread
//! owns all of them, state lives in thread-locals, and other threads talk
//! to it only by queueing a `Command` and waking the run loop with
//! `CFRunLoopPerformBlock`, which is thread-safe.
//!
//! **Which client.** The private Passive client
//! (`IOHIDEventSystemClientCreateWithType(.., 2, ..)`) sees and sets every
//! pointer key without an entitlement; the public simple client cannot see
//! `HIDUseLinearScalingMouseAcceleration` or `SerialNumber`. Private symbols
//! are looked up with `dlsym`, so a system without them falls back to the
//! simple client (`HidBackend::Limited`) and to polling for hot-plug, as
//! does one whose Passive client misses keyboards or pointers the simple
//! client lists. A Passive client that lists nothing because nothing is
//! attached yet is kept.
//!
//! **Callbacks never touch state directly.** Each pushes an event onto a
//! thread-local queue and pumps it; a callback that arrives while the
//! state is busy (re-entered from inside an IOKit call) is handled when the
//! busy pump finishes. Every callback is wrapped in `catch_unwind`: a panic
//! must not unwind into IOKit.

#![cfg(target_os = "macos")]

mod cf;
mod client;
mod properties;
mod thread;

use snafu::Snafu;

pub use properties::{list_services, recover_once};
pub use thread::{AFTER_WAKE, HidStart, HidThread};

/// Why a one-off read or recovery could not start.
#[derive(Debug, Snafu)]
pub enum Error {
    /// The HID event system refused both the Passive and the simple client.
    #[snafu(display("the HID event system is not available"))]
    Unavailable,
}
