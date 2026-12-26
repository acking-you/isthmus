//! File sharing as the ops reach it, joined to the clipboard watcher that
//! feeds it.

use std::path::PathBuf;
use std::sync::{Arc, OnceLock};

use isthmus_clipboard::borrow::Borrowed;
use isthmus_clipboard::{Access, SystemPasteboard, Watcher};
use isthmus_core::Causes;
use isthmus_link::{DeviceId, Error as LinkError, LinkOptions, LinkService, LinkStatus};

use crate::error::{CtlError, ErrorCode};
use crate::events::{Hint, HintSink};
use crate::translate::{self, Taken};

/// What the link ops need from file sharing: [`LinkService`]'s methods, as
/// a trait so the tests can stand in a fake. Used as `Arc<dyn Link>`: it is
/// a test seam crossed once per operation of the window, and a type
/// parameter would run through the host and the handle.
pub(crate) trait Link: Send + Sync {
    fn status(&self) -> LinkStatus;
    fn pair(&self, peer: &DeviceId) -> Result<(), LinkError>;
    fn pair_address(&self, address: &str) -> Result<(), LinkError>;
    fn enter_code(&self, code: &str) -> Result<(), LinkError>;
    fn accept_pairing(&self) -> Result<(), LinkError>;
    fn cancel_pairing(&self);
    fn unpair(&self, peer: &DeviceId) -> Result<(), LinkError>;
    fn send(&self, peer: &DeviceId, paths: Vec<PathBuf>) -> Result<String, LinkError>;
    fn cancel_transfer(&self, id: &str) -> Result<(), LinkError>;
    fn clear_transfers(&self);
    fn rename(&self, name: &str) -> Result<(), LinkError>;
    fn reveal(&self, id: Option<&str>) -> Result<(), LinkError>;
    fn set_receive_dir(&self, dir: Option<PathBuf>) -> Result<(), LinkError>;
    fn set_clipboard_sharing(&self, enabled: bool) -> Result<(), LinkError>;
    /// What this computer's clipboard allows, for the window.
    fn clipboard(&self) -> ClipboardState;
    /// Raises macOS's clipboard prompt once.
    fn request_clipboard_access(&self);
    /// The selection of the app in front, copied through this computer's
    /// clipboard without sharing anything that does to it.
    fn copy_selection(&self) -> Taken;
    /// Pastes `text` over the selection of the app in front, the same way.
    /// Whether it did.
    fn paste(&self, text: &str) -> Result<bool, CtlError>;
    /// What is copied from now on is the user's, not a late answer to the
    /// translator.
    fn stop_awaiting_copy(&self);
    /// What this computer's clipboard holds, for the popup. Not borrowed:
    /// macOS may hold the reader until the user answers its question.
    fn read_clipboard(&self, ask: bool) -> Result<Taken, CtlError>;
    fn shutdown(&self);
}

/// This computer's clipboard, as far as sharing it goes.
#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct ClipboardState {
    /// Whether this system's clipboard can be shared at all.
    pub supported: bool,
    /// Whether Isthmus may read it without asking: `allowed`, `ask` or
    /// `denied`.
    pub access: ClipboardAccess,
    /// Copies made here that were not shared for want of permission.
    pub blocked: u64,
}

/// [`isthmus_clipboard::Access`], for the window.
#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) enum ClipboardAccess {
    Allowed,
    Ask,
    Denied,
}

impl From<Access> for ClipboardAccess {
    fn from(access: Access) -> Self {
        match access {
            Access::Allowed => ClipboardAccess::Allowed,
            Access::Ask => ClipboardAccess::Ask,
            Access::Denied => ClipboardAccess::Denied,
        }
    }
}

/// File sharing with the clipboard watcher that feeds it, as the app runs
/// them: copies here go to [`LinkService::share_clipboard`], and text from
/// paired devices comes back through the watcher, which keeps it from
/// echoing. The watcher stops before the service.
pub(crate) struct SharedLink {
    service: Arc<LinkService>,
    watcher: Option<Arc<Watcher>>,
}

impl Link for SharedLink {
    fn status(&self) -> LinkStatus {
        self.service.status()
    }

    fn pair(&self, peer: &DeviceId) -> Result<(), LinkError> {
        self.service.pair(peer)
    }

    fn pair_address(&self, address: &str) -> Result<(), LinkError> {
        self.service.pair_address(address)
    }

    fn enter_code(&self, code: &str) -> Result<(), LinkError> {
        self.service.enter_code(code)
    }

    fn accept_pairing(&self) -> Result<(), LinkError> {
        self.service.accept_pairing()
    }

    fn cancel_pairing(&self) {
        self.service.cancel_pairing()
    }

    fn unpair(&self, peer: &DeviceId) -> Result<(), LinkError> {
        self.service.unpair(peer)
    }

    fn send(&self, peer: &DeviceId, paths: Vec<PathBuf>) -> Result<String, LinkError> {
        self.service.send(peer, paths)
    }

    fn cancel_transfer(&self, id: &str) -> Result<(), LinkError> {
        self.service.cancel_transfer(id)
    }

    fn clear_transfers(&self) {
        self.service.clear_transfers()
    }

    fn rename(&self, name: &str) -> Result<(), LinkError> {
        self.service.rename(name)
    }

    fn reveal(&self, id: Option<&str>) -> Result<(), LinkError> {
        self.service.reveal(id)
    }

    fn set_receive_dir(&self, dir: Option<PathBuf>) -> Result<(), LinkError> {
        self.service.set_receive_dir(dir)
    }

    fn set_clipboard_sharing(&self, enabled: bool) -> Result<(), LinkError> {
        self.service.set_clipboard_sharing(enabled)
    }

    fn clipboard(&self) -> ClipboardState {
        match &self.watcher {
            Some(watcher) => ClipboardState {
                supported: true,
                access: watcher.access().into(),
                blocked: watcher.blocked(),
            },
            None => ClipboardState {
                supported: false,
                access: ClipboardAccess::Denied,
                blocked: 0,
            },
        }
    }

    fn request_clipboard_access(&self) {
        if let Some(watcher) = &self.watcher {
            watcher.request_access();
        }
    }

    fn copy_selection(&self) -> Taken {
        match &self.watcher {
            Some(watcher) => watcher.quietly(translate::copy),
            None => translate::copy(&Borrowed::new(&SystemPasteboard)),
        }
    }

    fn paste(&self, text: &str) -> Result<bool, CtlError> {
        match &self.watcher {
            Some(watcher) => watcher.quietly(|lent| translate::replace(lent, text)),
            None => translate::replace(&Borrowed::new(&SystemPasteboard), text),
        }
    }

    fn stop_awaiting_copy(&self) {
        if let Some(watcher) = &self.watcher {
            watcher.stop_awaiting();
        }
    }

    fn read_clipboard(&self, ask: bool) -> Result<Taken, CtlError> {
        match &self.watcher {
            Some(watcher) => translate::clipboard(&**watcher.pasteboard(), ask),
            None => translate::clipboard(&SystemPasteboard, ask),
        }
    }

    fn shutdown(&self) {
        if let Some(watcher) = &self.watcher {
            watcher.stop();
        }
        self.service.shutdown()
    }
}

/// Starts file sharing on the user's data directory, with its change hints
/// going to `on_hint`, and the clipboard watcher beside it.
pub(crate) fn start(on_hint: HintSink) -> Result<Arc<dyn Link>, CtlError> {
    let data_dir = isthmus_core::paths::data_dir()
        .map_err(|error| CtlError::new(ErrorCode::Io, error.to_string()))?;
    let on_change: isthmus_link::ChangeSink = Arc::new(move || on_hint(Hint::Link));
    // The watcher starts after the service it feeds; text arriving before
    // it does is dropped, as nothing was copied there yet.
    let slot: Arc<OnceLock<Arc<Watcher>>> = Arc::new(OnceLock::new());
    let landing = slot.clone();
    let on_clipboard: isthmus_link::ClipboardSink = Arc::new(move |_, text| {
        if let Some(watcher) = landing.get()
            && let Err(error) = watcher.put(&text)
        {
            tracing::warn!(error = %Causes(&error), "text from a paired device did not reach the clipboard");
        }
    });
    let mut options = LinkOptions::new(data_dir, Some(on_change));
    options.on_clipboard = Some(on_clipboard);
    let service = Arc::new(LinkService::start(options).map_err(CtlError::from_link)?);
    let watcher = SystemPasteboard::supported()
        .then(|| {
            // Weak: the service owns the watcher's sink, not the reverse.
            let sharing = Arc::downgrade(&service);
            Watcher::start(Arc::new(SystemPasteboard), move |text| {
                if let Some(service) = sharing.upgrade() {
                    service.share_clipboard(&text);
                }
            })
            .map_err(|error| tracing::warn!(%error, "the clipboard watcher did not start"))
            .ok()
            .map(Arc::new)
        })
        .flatten();
    if let Some(watcher) = &watcher {
        let _ = slot.set(watcher.clone());
    }
    Ok(Arc::new(SharedLink { service, watcher }))
}
