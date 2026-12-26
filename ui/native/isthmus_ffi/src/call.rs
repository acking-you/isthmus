//! One export for every operation: `isthmus_call_json` takes
//! `{"op": "…", …camelCase args}` and answers with the envelope.
//!
//! The op table is `isthmus-app`'s. A new operation is an op there (and in
//! the Dart client, its implementation and its fake), never a new export.

use std::ffi::c_char;

use crate::handle::IsthmusHandle;
use crate::response::{parse_c_string, respond};

/// Runs one operation and answers with the envelope, which the caller frees
/// with `isthmus_free_string`. Blocking: Dart calls it on a worker isolate.
///
/// # Safety
/// `handle` must be null or a live handle from `isthmus_create`; `request`
/// null or a NUL-terminated string, both valid for the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn isthmus_call_json(
    handle: *mut IsthmusHandle,
    request: *const c_char,
) -> *mut c_char {
    // SAFETY: null or live for the call, as the caller guarantees.
    respond(unsafe { handle.as_ref() }, |handle| {
        // SAFETY: null or NUL-terminated and live, as the caller guarantees.
        let text = unsafe { parse_c_string(request, "request") }?;
        isthmus_app::call(handle.host, &text)
    })
}

#[cfg(test)]
mod tests {
    use std::ffi::CString;
    use std::sync::Arc;
    use std::sync::atomic::Ordering;

    use isthmus_app::test_support::{FakeService, host_with};
    use serde_json::Value;

    use super::*;
    use crate::handle::{isthmus_create, isthmus_destroy};
    use crate::test_support::take_reply;

    /// Calls the export as Dart does, with a handle on `handle`'s host.
    fn call(handle: *mut IsthmusHandle, request: &str) -> Value {
        let request = CString::new(request).unwrap();
        // SAFETY: a live handle and a NUL-terminated request.
        take_reply(unsafe { isthmus_call_json(handle, request.as_ptr()) })
    }

    /// A handle on a host whose service is `fake`; freed by the caller with
    /// `isthmus_destroy`.
    fn fake_handle(fake: Arc<FakeService>) -> *mut IsthmusHandle {
        let (host, _) = host_with(fake);
        Box::into_raw(Box::new(IsthmusHandle::new(host)))
    }

    fn destroy(handle: *mut IsthmusHandle) {
        // SAFETY: from `Box::into_raw`, no call in flight.
        unsafe { isthmus_destroy(handle) };
    }

    /// A request that is no string, or no request, is refused before
    /// anything runs, and an op reaches nothing on the process's real
    /// handle, whose service the tests never start.
    #[test]
    fn the_real_handle_refuses_what_is_malformed_and_starts_nothing() {
        let handle = isthmus_create();
        // SAFETY: a live handle; null is allowed for the request.
        let reply = take_reply(unsafe { isthmus_call_json(handle, std::ptr::null()) });
        assert_eq!(reply["code"], "INVALID_ARGUMENT");
        let reply = call(handle, "not json");
        assert_eq!(reply["success"], false);
        assert_eq!(reply["code"], "INVALID_ARGUMENT", "{reply}");
        let reply = call(handle, r#"{"op": "status"}"#);
        assert_eq!(reply["success"], false);
        assert_eq!(reply["code"], "NOT_RUNNING", "{reply}");
        destroy(handle);
    }

    /// A call without a handle never reaches the service.
    #[test]
    fn a_null_handle_is_an_invalid_argument() {
        let reply = call(std::ptr::null_mut(), r#"{"op": "status"}"#);
        assert_eq!(reply["success"], false);
        assert_eq!(reply["code"], "INVALID_ARGUMENT");
    }

    /// A panic in the service is an `INTERNAL` answer through the real
    /// export, and the service keeps answering afterwards.
    #[test]
    fn a_panicking_service_is_an_internal_failure() {
        let fake = Arc::new(FakeService::default());
        let handle = fake_handle(fake.clone());
        call(handle, r#"{"op": "start"}"#);
        fake.panic_on_status.store(true, Ordering::SeqCst);
        let reply = call(handle, r#"{"op": "status"}"#);
        assert_eq!(reply["success"], false);
        assert_eq!(reply["code"], "INTERNAL");
        fake.panic_on_status.store(false, Ordering::SeqCst);
        assert_eq!(call(handle, r#"{"op": "status"}"#)["success"], true);
        destroy(handle);
    }
}
