//! The translator's ops, joined to the clipboard they borrow.
//!
//! [`TranslateService`] prepares requests and never touches the clipboard;
//! `isthmus-clipboard` borrows it and never presses a key. This is where
//! they meet: a clipboard that is changed always comes from file sharing's
//! watcher ([`crate::link::Link::borrow_clipboard`]), so nothing the
//! translator does to it reaches a paired computer.

use std::sync::Arc;

use isthmus_clipboard::borrow::{Borrowed, COPY_PATIENCE, PASTE_PATIENCE};
use isthmus_clipboard::{Access, Contents, Error as ClipboardError, Pasteboard};
use isthmus_core::Causes;
use isthmus_translate::liftgate::Environment;
use isthmus_translate::{Keystroke, SystemVault, TranslateOptions, TranslateService, apps};
use serde::Serialize;

use crate::error::CtlError;
use crate::events::{Hint, HintSink};
use crate::link::ClipboardAccess;

/// A request's text that must not show in a log: a key, or what the user
/// is translating.
#[derive(serde::Deserialize)]
#[serde(transparent)]
pub(crate) struct Private(pub String);

impl std::fmt::Debug for Private {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("Private(..)")
    }
}

/// Text taken off the clipboard for the popup.
#[derive(Debug, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Taken {
    /// Whether the clipboard may be read without macOS asking the user.
    pub access: Option<ClipboardAccess>,
    pub text: Option<String>,
    /// A password manager put it there: it is never offered.
    pub concealed: bool,
}

impl Taken {
    fn of(contents: Option<Contents>) -> Self {
        match contents {
            Some(Contents::Text(text)) if !text.trim().is_empty() => Self {
                text: Some(text),
                ..Self::default()
            },
            Some(Contents::Concealed) => Self {
                concealed: true,
                ..Self::default()
            },
            _ => Self::default(),
        }
    }
}

/// The selection of the app in front, copied with its own copy keys. A
/// clipboard that cannot be put aside or read counts as nothing selected:
/// the popup then opens for typing.
pub(crate) fn copy(lent: &Borrowed<'_>) -> Taken {
    let press = || press(Keystroke::Copy);
    Taken::of(
        lent.copy_selection(press, COPY_PATIENCE)
            .unwrap_or_else(|error| {
                tracing::info!(%error, "the selection was not copied");
                None
            }),
    )
}

/// What the clipboard holds. Without permission it is read only when `ask`
/// is set, by a click that says so, since macOS then asks the user.
pub(crate) fn clipboard(board: &dyn Pasteboard, ask: bool) -> Result<Taken, CtlError> {
    let access = board.access();
    let contents = match access {
        Access::Allowed => Some(board.read()),
        Access::Ask if ask => Some(board.read()),
        Access::Ask | Access::Denied => None,
    };
    Ok(Taken {
        access: Some(access.into()),
        ..Taken::of(contents.transpose().map_err(clipboard_error)?)
    })
}

/// Pastes `text` over the selection of the app in front.
pub(crate) fn replace(lent: &Borrowed<'_>, text: &str) -> Result<bool, CtlError> {
    let press = || press(Keystroke::Paste);
    lent.paste(text, press, PASTE_PATIENCE)
        .map_err(clipboard_error)
}

fn press(keystroke: Keystroke) -> bool {
    isthmus_translate::press(keystroke)
        .inspect_err(
            |error| tracing::warn!(error = %Causes(error), "the translator's keys were not pressed"),
        )
        .is_ok()
}

fn clipboard_error(error: ClipboardError) -> CtlError {
    CtlError::internal(error.to_string())
}

/// Starts the translator on the user's data directory, with its change
/// hints going to `on_hint`.
pub(crate) fn start(on_hint: HintSink) -> Result<Arc<TranslateService>, CtlError> {
    let data_dir = isthmus_core::paths::data_dir()
        .map_err(|error| CtlError::new(crate::error::ErrorCode::Io, error.to_string()))?;
    let owned = |list: &[&str]| list.iter().map(|&id| id.to_owned()).collect();
    let (remote_desktops, code_editors) = if cfg!(windows) {
        (apps::WINDOWS_REMOTE_DESKTOPS, apps::WINDOWS_CODE_EDITORS)
    } else {
        use isthmus_input::context::builtin;
        (builtin::PASSTHROUGH, builtin::VSCODE)
    };
    let service = TranslateService::start(
        TranslateOptions {
            data_dir,
            on_change: Some(Arc::new(move || on_hint(Hint::Translate))),
            remote_desktops: owned(remote_desktops),
            code_editors: owned(code_editors),
        },
        Box::new(SystemVault),
        Environment::current(),
    )
    .map_err(CtlError::from_translate)?;
    Ok(Arc::new(service))
}
