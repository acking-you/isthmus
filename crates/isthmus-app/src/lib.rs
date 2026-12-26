//! The Isthmus desktop app without its C ABI: the one host per process, the
//! operations the window calls, and the answers it gets.
//!
//! The decisions that shape the crate:
//!
//! - **One table of operations.** A request is `{"op": "…", …args}`, parsed
//!   whole before anything runs, and answered through one envelope
//!   ([`call`], [`envelope()`]). A new feature is a new op, never a new export.
//! - **A failure is a code and a sentence, chosen once.** Every crate below
//!   returns its own typed error. Here each variant gets its [`ErrorCode`]
//!   in an exhaustive match, and the sentence the window shows.
//! - **A change is a hint.** [`Hint`] names what to re-read and carries no
//!   state.
//! - **The features meet here and nowhere below.** The clipboard watcher is
//!   joined to file sharing and lent to the translator in this crate, so
//!   neither of those knows the other.
//!
//! This crate decides how the services start and stop together ([`Host`]),
//! what each op does and how its failure reads. It leaves every feature's
//! own decisions to that feature's crate, and to `ui/native/isthmus_ffi` the
//! exported symbols, the handle, C strings, the Dart port, logging and the
//! guard against a panic unwinding into C.

mod awake;
mod envelope;
mod error;
mod events;
mod host;
mod input;
mod link;
mod ops;
#[cfg(any(test, feature = "test-support"))]
pub mod test_support;
mod translate;

pub use crate::envelope::{Reply, envelope};
pub use crate::error::{CtlError, ErrorCode};
pub use crate::events::{Hint, HintSink};
pub use crate::host::{Host, Shutdown};
pub use crate::ops::call;
