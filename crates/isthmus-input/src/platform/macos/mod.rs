//! macOS: the only place Isthmus names an operating-system API.
//!
//! Two halves meet here. The **tap** half (`tap`, `synth`, `hotkeys`,
//! `actions`, `inspect`) owns the event-tap thread and everything the
//! callback posts. The **system** half (`hid`, `devices`, `workspace`,
//! `permissions`, `login`, `secure`) owns the HID thread, the AppKit
//! observers and the journal, and drives the tap through [`TapShared`].
//! `crate::service` glues them together.

pub(crate) use isthmus_input_hid_plan as devices;
pub(crate) mod display;
pub(crate) use isthmus_macos_hid as hid;
pub(crate) mod hotkeys;
pub(crate) mod input_sources;
pub(crate) mod login;
pub(crate) mod permissions;
pub(crate) mod secure;
pub(crate) mod workspace;

pub(crate) use isthmus_macos_tap as tap;
pub(crate) use isthmus_macos_tap::{TapShared, TapStates, inspect};

pub(crate) use crate::engine::TapSnapshot;
