//! Any other system: no power request, so the switch is not offered.

use crate::Refusal;

pub(crate) const SUPPORTED: bool = false;

/// Never constructed.
pub enum Held {}

pub(crate) fn hold(_reason: &str) -> Result<Held, Refusal> {
    Err(Refusal::Unavailable)
}
