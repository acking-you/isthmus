//! The process's one host, and the quit hook that reaches it without a
//! handle.
//!
//! HID mappings, pointer properties and the event tap are machine-wide, so
//! the services live in one process-wide [`Host`] and not in a handle. What
//! a host is and how it starts and stops is `isthmus-app`'s. This module
//! only holds the one the exports share.

use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::LazyLock;

use isthmus_app::Host;

use crate::events;
use crate::response::panic_text;

/// The process's host, with the real services behind it and their change
/// hints going to Dart's change port.
static HOST: LazyLock<Host> = LazyLock::new(|| Host::system(events::emit));

/// The process's host.
pub(crate) fn global() -> &'static Host {
    &HOST
}

/// Puts every system change back and stops the service, if it started. For
/// Swift's `applicationWillTerminate`, which has no handle. Idempotent, and
/// returns only when everything is back, so the process may exit right
/// after; a second call waits for a shutdown already in progress.
#[unsafe(no_mangle)]
pub extern "C" fn isthmus_shutdown() {
    // A panic must not unwind into Swift: that aborts, and the quit would
    // then skip whatever the rest of `applicationWillTerminate` does.
    if let Err(payload) = catch_unwind(AssertUnwindSafe(|| global().shutdown())) {
        tracing::error!(panic = panic_text(payload.as_ref()), "shutdown panicked");
    }
}
