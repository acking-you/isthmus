//! Foundations every Isthmus feature shares: where its files live, how a
//! state file is replaced without ever being half written, the lock that
//! lets one process own the machine-wide input state, and the boot session
//! that tells a journal from a previous boot. [`Causes`] prints an error with
//! what caused it.

pub mod boot;
mod causes;
pub mod durable_file;
pub mod error;
pub mod instance;
pub mod paths;

#[cfg(any(test, feature = "test-support"))]
pub mod test_support;

pub use causes::Causes;
pub use error::Error;

/// The marker in `kCGEventSourceUserData` (field 42) on every event any
/// part of Isthmus posts on a Mac, so its own event tap passes them
/// through: "ISTHMUS" plus a version byte.
pub const SYNTHETIC_EVENT_TAG: i64 = 0x4953_5448_4D55_5301;
