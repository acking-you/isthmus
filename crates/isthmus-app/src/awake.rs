//! Keeping the computer awake as the ops reach it.

use std::sync::Arc;

use isthmus_awake::{AwakeStatus, Error as AwakeError, KeepAwake};

use crate::error::{CtlError, ErrorCode};

/// What the awake ops need: [`KeepAwake`]'s methods, as a trait so the
/// tests never hold a real power request. Used as `Arc<dyn Awake>`: it is a
/// test seam crossed once per operation of the window, and a type parameter
/// would run through the host and the handle.
pub(crate) trait Awake: Send + Sync {
    fn status(&self) -> AwakeStatus;
    fn set(&self, enabled: bool) -> Result<AwakeStatus, AwakeError>;
    fn shutdown(&self);
}

impl Awake for KeepAwake {
    fn status(&self) -> AwakeStatus {
        KeepAwake::status(self)
    }

    fn set(&self, enabled: bool) -> Result<AwakeStatus, AwakeError> {
        KeepAwake::set(self, enabled)
    }

    fn shutdown(&self) {
        KeepAwake::shutdown(self)
    }
}

/// Reads the keep-awake choice in the user's data directory and holds the
/// request when it is on.
pub(crate) fn start() -> Result<Arc<dyn Awake>, CtlError> {
    let data_dir = isthmus_core::paths::data_dir()
        .map_err(|error| CtlError::new(ErrorCode::Io, error.to_string()))?;
    let keep = KeepAwake::start(&data_dir).map_err(CtlError::from_awake)?;
    Ok(Arc::new(keep))
}
