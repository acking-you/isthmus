//! Sharing the clipboard: text copied here goes to every paired device
//! connected now that can take it, and text a paired device copied goes to
//! the sink that puts it on this clipboard. Nothing crosses while sharing is
//! off, and the text itself is never kept: the status holds a short preview.

use std::sync::Arc;

use super::{Core, LinkService, SessionCommand};
use crate::error::Error;
use crate::identity::DeviceId;
use crate::status::{ClipboardEvent, Direction};
use crate::store::{self, SETTINGS_FILE};
use crate::wire::CONFIRM_VERSION;

/// The longest preview a clipboard notice shows, in characters.
const CLIPBOARD_PREVIEW: usize = 48;

impl LinkService {
    /// Shares `text`, just copied on this computer, with every paired device
    /// connected now that can take it; answers how many it went to. Nothing
    /// goes while sharing is off.
    pub fn share_clipboard(&self, text: &str) -> usize {
        let mut state = self.core.state.lock();
        if !state.settings.shares_clipboard() {
            return 0;
        }
        let shared: Arc<str> = Arc::from(text);
        let mut peers = Vec::new();
        for (id, session) in &state.sessions {
            if session.version >= CONFIRM_VERSION
                && session
                    .tx
                    .send(SessionCommand::Clipboard(shared.clone()))
                    .is_ok()
            {
                let name = state
                    .paired(id)
                    .map_or_else(|| id.to_string(), |paired| paired.name.clone());
                peers.push(name);
            }
        }
        let sent = peers.len();
        if sent > 0 {
            state.clipboard = Some(clipboard_event(
                self.core.next_serial(),
                Direction::Send,
                peers,
                text,
            ));
            drop(state);
            self.core.changed();
        }
        sent
    }

    /// Turns sharing the clipboard with paired devices on or off, and
    /// remembers it in `link.json`.
    pub fn set_clipboard_sharing(&self, enabled: bool) -> Result<(), Error> {
        let mut state = self.core.state.lock();
        let mut settings = state.settings.clone();
        // Unset means on, so the file says nothing until it is turned off.
        settings.clipboard = (!enabled).then_some(false);
        store::write(&self.core.data_dir.join(SETTINGS_FILE), &settings)?;
        state.settings = settings;
        drop(state);
        self.core.changed();
        Ok(())
    }
}

impl Core {
    /// `peer` copied `text`: onto this computer's clipboard with it, unless
    /// sharing is off here, and say so.
    pub(super) fn clipboard_received(&self, peer: &DeviceId, text: String) {
        let mut state = self.state.lock();
        if !state.settings.shares_clipboard() {
            return;
        }
        let name = state
            .paired(peer)
            .map_or_else(|| peer.to_string(), |paired| paired.name.clone());
        state.clipboard = Some(clipboard_event(
            self.next_serial(),
            Direction::Receive,
            vec![name],
            &text,
        ));
        drop(state);
        if let Some(sink) = &self.on_clipboard {
            sink(peer, text);
        }
        self.changed();
    }
}

/// A copy that crossed, for the status: its first line, shortened.
fn clipboard_event(
    serial: u64,
    direction: Direction,
    peers: Vec<String>,
    text: &str,
) -> ClipboardEvent {
    let first = text.trim().lines().next().unwrap_or_default().trim();
    let mut preview: String = first.chars().take(CLIPBOARD_PREVIEW).collect();
    if first.chars().count() > CLIPBOARD_PREVIEW || text.trim().lines().nth(1).is_some() {
        preview.push('…');
    }
    ClipboardEvent {
        serial,
        direction,
        peers,
        chars: text.chars().count() as u64,
        preview,
    }
}
