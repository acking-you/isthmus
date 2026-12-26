//! What keeping the computer awake reports failing to its callers.

use std::sync::Arc;

use snafu::Snafu;

/// What went wrong, by the step that failed.
#[derive(Debug, Snafu)]
pub enum Error {
    /// `awake.json` could not be read, understood or replaced.
    #[snafu(transparent)]
    Settings { source: isthmus_state_file::Error },

    /// This system has no way to keep itself awake on request.
    #[snafu(display("keeping the computer awake is not available on this system"))]
    Unsupported,

    /// The system refused the request; the choice is saved and tried again
    /// at the next launch.
    #[snafu(display("the system refused to stay awake"))]
    Refused { source: Arc<Refusal> },

    /// The app is quitting and holds nothing more.
    #[snafu(display("Isthmus is quitting"))]
    ShutDown,
}

/// Why the system did not take the power request.
#[derive(Debug, Snafu)]
pub enum Refusal {
    /// macOS answered with an IOKit status other than success.
    #[snafu(display("IOPMAssertionCreateWithName returned {status:#x}"))]
    Assertion { status: i32 },

    /// Windows failed a step of the request.
    #[snafu(display("{step} failed"))]
    Request {
        step: &'static str,
        source: std::io::Error,
    },

    /// This system has no such request.
    #[snafu(display("not available on this system"))]
    Unavailable,
}
