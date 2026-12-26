//! Reading an export's answer in this crate's tests. The fakes and the
//! hosts built around them are `isthmus-app`'s.

use std::ffi::{CStr, c_char};

/// An export's answer as JSON, freed as Dart frees it.
pub(crate) fn take_reply(text: *mut c_char) -> serde_json::Value {
    assert!(!text.is_null(), "an answer must serialize");
    // SAFETY: a non-null answer is a NUL-terminated string this library
    // allocated, read here before it is freed.
    let value = serde_json::from_slice(unsafe { CStr::from_ptr(text) }.to_bytes())
        .expect("answers are JSON");
    // SAFETY: it came from this library and is freed once.
    unsafe { crate::response::isthmus_free_string(text) };
    value
}
