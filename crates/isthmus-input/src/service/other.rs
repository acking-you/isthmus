//! Every other OS: the service keeps settings but applies nothing.

use std::path::Path;
use std::sync::Arc;

use super::Shared;
use crate::error::Error;
use crate::status::LoginItem;

/// No threads.
pub(super) struct Runtime;

impl Runtime {
    pub(super) fn new() -> Runtime {
        Runtime
    }
}

/// Nothing to start.
pub(super) fn launch(_shared: &Arc<Shared>, _dir: &Path) {}

impl Shared {
    /// Settings are kept; nothing is applied.
    pub(super) fn apply(&self) {}
    /// Nothing was changed, so nothing goes back.
    pub(super) fn restore_system(&self) {}
    /// No threads to stop.
    pub(super) fn stop_runtime(&self) {}
    /// No permissions to watch.
    pub(super) fn check_permission_soon(&self) {}
}

/// No app list off macOS.
pub(super) fn running_apps() -> impl Iterator<Item = (String, String, i32)> {
    std::iter::empty()
}

/// No System Settings.
pub(super) fn open_url(_url: &str) -> Result<(), Error> {
    Err(Error::Unsupported {
        what: "System Settings",
    })
}

/// No login items.
pub(super) fn login_item() -> LoginItem {
    LoginItem::Unavailable
}

/// No login items.
pub(super) fn set_login_item(_enabled: bool) -> Result<LoginItem, Error> {
    Err(Error::Unsupported {
        what: "launch at login",
    })
}
