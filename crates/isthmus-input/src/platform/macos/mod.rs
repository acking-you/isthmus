//! macOS: the only place Isthmus names an operating-system API.
//!
//! Two halves meet here. The **tap** half (`tap`, `synth`, `hotkeys`,
//! `actions`, `inspect`) owns the event-tap thread and everything the
//! callback posts. The **system** half (`hid`, `devices`, `workspace`,
//! `permissions`, `login`, `secure`) owns the HID thread, the AppKit
//! observers and the journal, and drives the tap through [`TapShared`].
//! `crate::service` glues them together.

pub(crate) mod actions;
pub(crate) use isthmus_input_hid_plan as devices;
pub(crate) mod display;
pub(crate) use isthmus_macos_hid as hid;
pub(crate) mod hotkeys;
pub(crate) mod input_sources;
pub(crate) mod inspect;
pub(crate) mod login;
pub(crate) mod permissions;
pub(crate) mod secure;
pub(crate) mod synth;
pub(crate) mod tap;
pub(crate) mod workspace;

use std::sync::Arc;

use parking_lot::RwLock;

pub(crate) use crate::engine::TapSnapshot;
use crate::status::TapState;

/// The marker in `kCGEventSourceUserData` (field 42) on every event Isthmus
/// posts, so its own tap passes them through. Shared with the translator,
/// which posts a copy and a paste of its own.
pub(crate) const ISTHMUS_TAG: i64 = isthmus_core::SYNTHETIC_EVENT_TAG;

/// What the system half and the tap thread share.
pub(crate) struct TapShared {
    pub snapshot: RwLock<Arc<TapSnapshot>>,
    /// Called (from the tap thread) when either tap's state changes, so the
    /// service can recompute the HID profile and tell the UI. Must not block.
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
pub(crate) struct TapStates {
    pub keyboard: TapState,
    pub mouse: TapState,
}
