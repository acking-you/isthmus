//! Windows keyboard and mouse habits on a Mac.
//!
//! Two layers do the work. Per keyboard, a HID-level mapping
//! ([`hidmap`]) puts the modifiers where Windows has them and makes Ctrl
//! act as Command, which reaches every app, password fields included. One
//! event tap ([`engine`]) then translates the shortcuts a single key mapping
//! cannot express: Home/End by line, Ctrl+arrows by word, Alt+Tab, Win+D,
//! and the guards that keep Ctrl+Q and Ctrl+Tab from becoming macOS's
//! Command+Q and Command+Tab. Mice get Windows wheel direction and distance
//! in the tap, and Windows pointer speed as HID properties ([`pointer`](mod@pointer)).
//!
//! Everything above the operating system is plain data and tested on any
//! host; macOS calls live only in the `isthmus-macos-*` crates.
//!
//! This crate is the service: it owns the settings file, the instance
//! lock, the threads and the state, and joins the layers. It decides when
//! Isthmus applies anything at all. What a key becomes, what a HID service
//! carries and how the system is read are left to the crates re-exported
//! here at their old paths.

pub mod platform;
pub mod service;
mod settings_file;
mod state;

pub use isthmus_input_apps as context;
pub use isthmus_input_device as device;
pub use isthmus_input_engine as engine;
pub use isthmus_input_hidmap as hidmap;
pub use isthmus_input_journal as journal;
pub use isthmus_input_keys as keys;
pub use isthmus_input_pointer as pointer;
pub use isthmus_input_settings as settings;
pub use isthmus_input_status as status;
pub use isthmus_input_status::error;

pub use error::Error;
pub use service::{ChangeSink, InputService, ServiceOptions};
pub use settings::{Preset, PresetTarget, Settings};
pub use status::{Change, Status};
