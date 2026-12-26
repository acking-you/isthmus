//! Handing an answer across the C ABI, and reading C string arguments.
//!
//! The envelope's shape is `isthmus-app`'s. [`respond`] is what the C side
//! adds to it: the null-handle check, the call with a caught panic, and the
//! envelope as a string the caller frees with [`isthmus_free_string`].

use std::any::Any;
use std::ffi::{CStr, CString, c_char};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::ptr;

use isthmus_app::{CtlError, Reply};

use crate::handle::IsthmusHandle;

/// Runs `call` with the handle, or answers that there is none, and turns
/// what it returns into the envelope. A panic is an answer (`INTERNAL`),
/// never an unwind into Dart, which would abort the whole app mid-remap.
pub(crate) fn respond(
    handle: Option<&IsthmusHandle>,
    call: impl FnOnce(&IsthmusHandle) -> Result<Reply, CtlError>,
) -> *mut c_char {
    let outcome = match handle {
        None => Err(CtlError::invalid_argument("handle is null")),
        Some(handle) => catch_unwind(AssertUnwindSafe(|| call(handle))).unwrap_or_else(|payload| {
            tracing::error!(panic = panic_text(payload.as_ref()), "an FFI call panicked");
            Err(CtlError::internal("the call panicked"))
        }),
    };
    to_c_string(isthmus_app::envelope(&outcome))
}

/// A panic's message, when it has one, for the log.
pub(crate) fn panic_text(payload: &(dyn Any + Send)) -> &str {
    payload
        .downcast_ref::<&'static str>()
        .copied()
        .or_else(|| payload.downcast_ref::<String>().map(String::as_str))
        .unwrap_or("a panic without a message")
}

/// `text` as an owned C string; null if there is none, which Dart reads as
/// a failure of its own.
fn to_c_string(text: Option<String>) -> *mut c_char {
    match text.and_then(|text| CString::new(text).ok()) {
        Some(text) => text.into_raw(),
        None => ptr::null_mut(),
    }
}

/// A required UTF-8 argument.
///
/// # Safety
/// `ptr` must be null or point to a NUL-terminated string that stays valid
/// for the call.
pub(crate) unsafe fn parse_c_string(ptr: *const c_char, field: &str) -> Result<String, CtlError> {
    if ptr.is_null() {
        return Err(CtlError::invalid_argument(format!("{field} is null")));
    }
    // SAFETY: non-null, and NUL-terminated and live as the caller guarantees.
    unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .map(str::to_owned)
        .map_err(|_| CtlError::invalid_argument(format!("{field} is not valid UTF-8")))
}

/// Frees a string this library returned: an envelope or a change payload.
///
/// # Safety
/// `s` must be null or a pointer this library returned, freed exactly once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn isthmus_free_string(s: *mut c_char) {
    if !s.is_null() {
        // SAFETY: it came from `CString::into_raw` in this library and is
        // freed once, as the caller guarantees.
        unsafe { drop(CString::from_raw(s)) };
    }
}

#[cfg(test)]
mod tests {
    use isthmus_app::ErrorCode;
    use isthmus_app::test_support::fake_host;

    use super::*;
    use crate::handle::IsthmusHandle;
    use crate::test_support::take_reply;

    /// A failure raised at the boundary, before any state is touched, says
    /// what kind it is like every other.
    #[test]
    fn a_failure_at_the_boundary_carries_a_code() {
        let null_handle = take_reply(respond(None, |_| panic!("ran without a handle")));
        assert_eq!(null_handle["success"], false);
        assert_eq!(null_handle["code"], "INVALID_ARGUMENT");

        // SAFETY: null is allowed.
        let null_arg = unsafe { parse_c_string(ptr::null(), "request") }.unwrap_err();
        assert_eq!(null_arg.code(), ErrorCode::InvalidArgument);

        let bad_utf8 = CString::new(vec![0xff_u8, 0xfe]).unwrap();
        // SAFETY: a live NUL-terminated string.
        let not_text = unsafe { parse_c_string(bad_utf8.as_ptr(), "request") }.unwrap_err();
        assert_eq!(not_text.code(), ErrorCode::InvalidArgument);
    }

    /// A panic inside a call comes back as an `INTERNAL` answer instead of
    /// unwinding into C, which would abort the app.
    #[test]
    fn a_panic_is_an_internal_failure() {
        let host = fake_host();
        let handle = IsthmusHandle::new(host);
        let reply = take_reply(respond(Some(&handle), |_| panic!("boom")));
        assert_eq!(reply["success"], false);
        assert_eq!(reply["code"], "INTERNAL");
    }
}
