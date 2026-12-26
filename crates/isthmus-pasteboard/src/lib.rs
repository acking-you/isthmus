//! The system clipboard, behind one trait.
//!
//! Both systems keep a counter that moves with every copy (macOS's
//! `changeCount`, Windows' clipboard sequence number) and is read without
//! touching the contents. Reading the text itself is another matter on a
//! Mac, which asks the user before an app reads the clipboard by itself (its
//! "Paste from Other Apps" privacy setting): [`Access`] says where this app
//! stands, and reading it raises no prompt. Writing needs no permission.
//!
//! What a password manager copies is told apart: macOS apps mark it
//! `org.nspasteboard.ConcealedType` or `TransientType`, Windows apps put
//! `ExcludeClipboardContentFromMonitorProcessing` beside it, and both mean
//! "do not record or sync this". Such a copy reads as
//! [`Contents::Concealed`], never as its text. Text only, up to
//! [`MAX_TEXT`] bytes.
//!
//! This crate decides how each system's clipboard is read, written, put
//! aside ([`Saved`]) and put back. It watches nothing and remembers
//! nothing: when to look, what to share with another computer and how the
//! clipboard is lent to the translator are `isthmus-clipboard`'s. Only
//! `platform` names an OS API, and no test touches the real clipboard.

mod platform;

use snafu::Snafu;

/// The most text shared at once, in UTF-8 bytes: a long log, not a file.
pub const MAX_TEXT: usize = 4 * 1024 * 1024;

/// What the clipboard holds, as far as sharing goes.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Contents {
    /// Plain text anyone may see.
    Text(String),
    /// Something marked not to be recorded or synced (a password).
    Concealed,
    /// No text, or more than [`MAX_TEXT`].
    Other,
}

/// Whether this app may read the clipboard without asking.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Access {
    /// It may: Windows always, a Mac once the user chose "always allow".
    Allowed,
    /// macOS would ask the user on each read.
    Ask,
    /// The user chose "always deny" on this Mac.
    Denied,
}

/// Why the clipboard could not be read or written.
#[derive(Debug, Snafu)]
pub enum Error {
    /// This system has no clipboard Isthmus knows.
    #[snafu(display("the clipboard is not shared on this system"))]
    Unsupported,

    /// Another program kept the clipboard open.
    #[snafu(display("another program holds the clipboard"))]
    Held { source: std::io::Error },

    /// More than [`MAX_SAVED`] is on it.
    #[snafu(display("the clipboard holds too much to put aside"))]
    TooMuch,

    /// It holds a format only the program that made it can keep, or more of
    /// one than fits.
    #[snafu(display("format {format} on the clipboard cannot be put aside"))]
    Opaque { format: u32 },

    /// A block for the clipboard could not be allocated.
    #[snafu(display("no memory for the clipboard"))]
    NoMemory,

    /// The system refused a step and said why.
    #[snafu(display("{step}"))]
    Step {
        step: &'static str,
        source: std::io::Error,
    },

    /// The system refused a step without a reason.
    #[snafu(display("{step}"))]
    Refused { step: &'static str },
}

/// The system clipboard, behind a trait so the tests touch no real one.
pub trait Pasteboard: Send + Sync {
    /// A number that changes whenever anything is copied; `None` where the
    /// system has none.
    fn change_count(&self) -> Option<u64>;

    /// Whether this app may read it without asking.
    fn access(&self) -> Access;

    /// What it holds now. On a Mac without [`Access::Allowed`] this raises
    /// the system's prompt.
    fn read(&self) -> Result<Contents, Error>;

    /// Puts `text` on it, replacing what was there.
    fn write(&self, text: &str) -> Result<(), Error>;

    /// Everything on it, to be put back with [`Pasteboard::restore`]. An
    /// error when it cannot be kept, or is more than
    /// [`MAX_SAVED`].
    fn save(&self) -> Result<Saved, Error>;

    /// Puts back what [`Pasteboard::save`] kept.
    fn restore(&self, saved: &Saved) -> Result<(), Error>;

    /// [`Pasteboard::write`], with the marks that ask clipboard managers,
    /// and this crate's watcher, not to record or sync it.
    fn write_passing(&self, text: &str) -> Result<(), Error>;

    /// Whether what was just copied is the whole line a code editor copies
    /// when nothing is selected.
    fn holds_an_unselected_line(&self) -> bool;
}

/// This build's operating system's clipboard.
#[derive(Debug, Clone, Copy, Default)]
pub struct SystemPasteboard;

impl SystemPasteboard {
    /// Whether this system's clipboard can be shared at all.
    pub fn supported() -> bool {
        platform::SUPPORTED
    }
}

impl Pasteboard for SystemPasteboard {
    fn change_count(&self) -> Option<u64> {
        platform::change_count()
    }

    fn access(&self) -> Access {
        platform::access()
    }

    fn read(&self) -> Result<Contents, Error> {
        platform::read()
    }

    fn write(&self, text: &str) -> Result<(), Error> {
        platform::write(text)
    }

    fn save(&self) -> Result<Saved, Error> {
        platform::save()
    }

    fn restore(&self, saved: &Saved) -> Result<(), Error> {
        platform::restore(saved)
    }

    fn write_passing(&self, text: &str) -> Result<(), Error> {
        platform::write_passing(text)
    }

    fn holds_an_unselected_line(&self) -> bool {
        platform::web_custom_data().is_some_and(|data| from_empty_selection(&data))
    }
}

/// VS Code and its relatives note beside a copy whether anything was
/// selected, as JSON in Chromium's custom clipboard data, in UTF-16.
fn from_empty_selection(data: &[u8]) -> bool {
    data.windows(EMPTY_SELECTION.len())
        .any(|window| window == EMPTY_SELECTION)
}

/// The note that nothing was selected, as it reads in the JSON.
const EMPTY_SELECTION_NOTE: &[u8] = b"\"isFromEmptySelection\":true";

/// [`EMPTY_SELECTION_NOTE`] as it lies on the clipboard: UTF-16, low byte
/// first, which for ASCII is each byte followed by a zero.
const EMPTY_SELECTION: [u8; EMPTY_SELECTION_NOTE.len() * 2] = {
    let mut mark = [0; EMPTY_SELECTION_NOTE.len() * 2];
    let mut at = 0;
    while at < EMPTY_SELECTION_NOTE.len() {
        assert!(EMPTY_SELECTION_NOTE[at].is_ascii(), "the note is ASCII");
        mark[at * 2] = EMPTY_SELECTION_NOTE[at];
        at += 1;
    }
    mark
};

/// The most kept of a clipboard while it is borrowed. A screenshot of a
/// large screen comes in two or three formats of tens of megabytes each.
pub const MAX_SAVED: usize = 256 * 1024 * 1024;

/// How one representation of an item is named: by text on a Mac, by number
/// on Windows.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Format {
    Named(String),
    Numbered(u32),
}

/// Everything a clipboard held: its items, each in every format it came in.
#[derive(Clone, Default, PartialEq, Eq)]
pub struct Saved(pub Vec<Vec<(Format, Vec<u8>)>>);

impl std::fmt::Debug for Saved {
    /// Never the contents: they are the user's.
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "Saved({} items)", self.0.len())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Only VS Code's note that nothing was selected marks a line.
    #[test]
    fn a_line_copied_without_a_selection_is_recognized() {
        let utf16 =
            |text: &str| -> Vec<u8> { text.encode_utf16().flat_map(u16::to_le_bytes).collect() };
        let note = |yes: bool| utf16(&format!(r#"{{"version":1,"isFromEmptySelection":{yes}}}"#));
        assert!(from_empty_selection(&note(true)));
        assert!(!from_empty_selection(&note(false)));
        assert!(!from_empty_selection(b"short"));
    }
}
