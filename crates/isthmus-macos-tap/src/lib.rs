//! The event-tap thread. See docs/architecture.md, Threads.
//!
//! This crate carries out what `isthmus-input-engine` decides. It owns the
//! tap, its thread and run loop, turns each `CGEvent` into the engine's
//! plain values, posts what the engine asks for and runs slow actions on a
//! worker. Which keys are translated and how the wheel moves are the
//! engine's; when a tap is wanted at all is the service's. The crate is
//! empty on every system but macOS.
//!
//! One active tap at `kCGHIDEventTap`, head-inserted, runs on its own
//! `isthmus-tap` thread with its own `CFRunLoop`, so a slow UI or HID thread
//! can never make the window server wait on a key. The design decisions:
//!
//! - **One tap, two masks.** Keys, modifiers, the wheel and side buttons share
//!   one tap. When macOS refuses the keyboard events (no Accessibility), the
//!   tap is retried with the wheel and side buttons only, so the mouse half
//!   still works where macOS allows it. Pointer motion is never in the mask:
//!   an active tap gates every event it sees.
//! - **The engines live only on this thread.** `KeyboardEngine` and
//!   `MouseEngine` sit in a `TapCore` that is leaked into the callback's
//!   `user_info` and freed after the tap is invalidated and the run loop has
//!   stopped. Other threads reach it only by queueing blocks on the run loop
//!   (`TapThread::retry`, `TapThread::stop`,
//!   `TapThread::secure_input_changed`), which find it through a
//!   thread-local, so the core needs no lock and no `Send`.
//! - **The callback fails open.** Its body runs under `catch_unwind`; a
//!   panic, a busy core or an unreadable event passes the event unchanged.
//!   It reads the snapshot (one `Arc` clone), runs the engine and posts what
//!   the engine asks for: no Objective-C, file or blocking work. Blocking
//!   side effects go to the `isthmus-actions` worker without waiting.
//! - **Disabled taps come back, within limits.** When macOS disables the tap
//!   (a slow callback, or user input), it is re-enabled and every synthetic
//!   key Isthmus holds is released. Re-enables and re-creations share one
//!   budget of three per minute (Mos's rule): past it the tap stays off and
//!   reports `Failed`, because a tap that keeps timing out is what makes
//!   macOS take input back from it. A 5 s health check re-creates a tap
//!   whose port died, but never probes for a tap that never worked: on macOS
//!   27 creating one can prompt, so that waits for `TapThread::retry`.
//! - **Events Isthmus posts carry `ISTHMUS_TAG`** and pass straight
//!   through. Inside the callback they are posted through the callback's
//!   proxy, so they enter just before the event being answered; outside it
//!   (the switcher watchdog, releases on disable and stop) they are posted at
//!   the HID location and come back through this tap tagged.

#![cfg(target_os = "macos")]

mod actions;
mod event;
pub mod inspect;
mod state;
mod synth;
mod tap;
mod thread;

use std::sync::Arc;

use isthmus_input_engine::TapSnapshot;
use isthmus_input_status::TapState;
use parking_lot::RwLock;

pub use thread::TapThread;

/// The marker in `kCGEventSourceUserData` (field 42) on every event Isthmus
/// posts, so its own tap passes them through. Shared with the translator,
/// which posts a copy and a paste of its own.
pub const ISTHMUS_TAG: i64 = isthmus_core::SYNTHETIC_EVENT_TAG;

/// What the system half and the tap thread share.
pub struct TapShared {
    pub snapshot: RwLock<Arc<TapSnapshot>>,
    /// Called (from the tap thread) when either tap's state changes, so the
    /// service can recompute the HID profile and tell the UI. Must not block.
    /// A stored callback of a type only the service knows, hence `dyn`.
    pub on_state: Box<dyn Fn(TapStates) + Send + Sync>,
}

impl TapShared {
    pub fn snapshot(&self) -> Arc<TapSnapshot> {
        self.snapshot.read().clone()
    }

    pub fn publish(&self, snapshot: TapSnapshot) {
        *self.snapshot.write() = Arc::new(snapshot);
    }
}

/// The two taps' states.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TapStates {
    pub keyboard: TapState,
    pub mouse: TapState,
}
