//! An error with every cause below it, for a log or a sentence that has to
//! say what the system answered.

use std::error::Error;
use std::fmt;

/// `error` and every cause below it, joined with `: `.
///
/// Errors carry their cause as `source` and leave it out of their own
/// message, so this is what puts the whole story in one line. It borrows and
/// writes straight into the formatter.
pub struct Causes<'a>(pub &'a (dyn Error + 'a));

impl fmt::Display for Causes<'_> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}", self.0)?;
        std::iter::successors(self.0.source(), |&cause| cause.source())
            .try_for_each(|cause| write!(f, ": {cause}"))
    }
}
