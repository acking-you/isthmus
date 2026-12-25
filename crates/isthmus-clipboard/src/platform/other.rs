//! Any other system: nothing to share.

use crate::borrow::Saved;
use crate::{Access, Contents, Error};

pub(crate) const SUPPORTED: bool = false;

pub(crate) fn change_count() -> Option<u64> {
    None
}

pub(crate) fn access() -> Access {
    Access::Denied
}

pub(crate) fn read() -> Result<Contents, Error> {
    Ok(Contents::Other)
}

pub(crate) fn write(_text: &str) -> Result<(), Error> {
    Err(Error("the clipboard is not shared on this system".into()))
}

pub(crate) fn save() -> Result<Saved, Error> {
    Ok(Saved::default())
}

pub(crate) fn restore(_saved: &Saved) -> Result<(), Error> {
    write("")
}

pub(crate) fn write_passing(text: &str) -> Result<(), Error> {
    write(text)
}

pub(crate) fn web_custom_data() -> Option<Vec<u8>> {
    None
}
