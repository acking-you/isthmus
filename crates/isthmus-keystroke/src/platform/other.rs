//! Any other system: no keys to press.

use crate::{Keystroke, PressError};

pub(crate) fn press(_: Keystroke) -> Result<(), PressError> {
    Err(PressError::Unavailable)
}
