//! Borrowing the clipboard: copying what is selected in another app, or
//! pasting into it, and putting back what was there.
//!
//! An app that does not tell the accessibility interfaces what is selected
//! still copies it when asked, so the translator presses the copy keys,
//! reads the result and restores the clipboard. What it pastes is marked
//! as passing through, so clipboard managers and Isthmus's own watcher
//! leave it alone. Callers go through [`crate::Watcher::quietly`] while one
//! runs, so none of it reaches a paired computer.

use std::cell::Cell;
use std::time::{Duration, Instant};

use crate::{Access, Contents, Error, Pasteboard};

/// How long an app gets to act on the copy keys. Nothing selected means
/// nothing is copied, so this is also what an empty selection costs.
pub const COPY_PATIENCE: Duration = Duration::from_millis(350);

/// How long the text to paste stays. No system says when an app has read
/// it, and one that reads late would paste the restored contents instead.
pub const PASTE_PATIENCE: Duration = Duration::from_secs(1);

/// How long after [`COPY_PATIENCE`] a slow app's copy is still undone.
pub const LATE_PATIENCE: Duration = Duration::from_millis(1500);

/// The most kept of a clipboard while it is borrowed. A screenshot of a
/// large screen comes in two or three formats of tens of megabytes each.
pub const MAX_SAVED: usize = 256 * 1024 * 1024;

const LOOK: Duration = Duration::from_millis(10);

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

/// The clipboard while it is lent to the translator.
pub struct Borrowed<'a> {
    board: &'a dyn Pasteboard,
    late: Cell<Option<Late>>,
    /// The user copied something meanwhile, which was left there.
    theirs: Cell<bool>,
}

/// What a clipboard held before a copy that has not arrived yet. An app may
/// act on the keys long after [`COPY_PATIENCE`]; what it copies then is
/// still not the user's copy, so it is undone rather than shared.
pub struct Late {
    saved: Saved,
    /// The counter before the copy; another one means it arrived.
    before: Option<u64>,
    until: Instant,
}

impl<'a> Borrowed<'a> {
    pub fn new(board: &'a dyn Pasteboard) -> Self {
        Self {
            board,
            late: Cell::new(None),
            theirs: Cell::new(false),
        }
    }

    /// Copies the selection of the app in front: `press` presses its copy
    /// keys. `None` when it copied nothing, or only the line the cursor is
    /// on, as code editors do without a selection. The clipboard is as
    /// before when this returns; [`Borrowed::late`] undoes a copy that
    /// comes after that.
    ///
    /// Does nothing without [`Access::Allowed`]: reading would put macOS's
    /// question in front of the user, and what is there could not be kept.
    pub fn copy_selection(
        &self,
        press: impl FnOnce() -> bool,
        patience: Duration,
    ) -> Result<Option<Contents>, Error> {
        let board = self.board;
        if board.access() != Access::Allowed {
            return Ok(None);
        }
        let saved = board.save()?;
        let before = board.change_count();
        if !press() {
            return Ok(None);
        }
        if !wait(patience, || board.change_count() != before) {
            self.late.set(Some(Late {
                saved,
                before,
                until: Instant::now() + LATE_PATIENCE,
            }));
            return Ok(None);
        }
        // An app that empties the clipboard first and then writes to it
        // moves the counter twice.
        let mut contents = Ok(Contents::Other);
        wait(patience, || {
            contents = board.read();
            !matches!(contents, Ok(Contents::Other) | Err(_))
        });
        let whole_line = board.holds_an_unselected_line();
        board.restore(&saved)?;
        match contents? {
            Contents::Other => Ok(None),
            _ if whole_line => Ok(None),
            contents => Ok(Some(contents)),
        }
    }

    /// Pastes `text` into the app in front: `press` presses its paste keys.
    /// Whether it did. What the user copied meanwhile stays, and so does
    /// `text` where what was there could not be kept, as on a Mac that asks
    /// before each read: the user asked for this paste, and the other way
    /// to give it to them is to copy it.
    pub fn paste(
        &self,
        text: &str,
        press: impl FnOnce() -> bool,
        patience: Duration,
    ) -> Result<bool, Error> {
        let board = self.board;
        let saved = (board.access() == Access::Allowed)
            .then(|| board.save())
            .and_then(Result::ok);
        let written = board.write_passing(text);
        let ours = board.change_count();
        let pressed = written.is_ok() && press();
        if pressed {
            std::thread::sleep(patience);
        }
        if board.change_count() != ours {
            self.theirs.set(true);
        } else if let Some(saved) = saved {
            board.restore(&saved)?;
        }
        written.map(|()| pressed)
    }

    /// Whether the clipboard now holds what the user copied meanwhile.
    pub(crate) fn left_a_copy(&self) -> bool {
        self.theirs.get()
    }

    /// The copy still awaited, if there is one, to be handed to
    /// [`Late::settle`] until it is over.
    pub fn late(self) -> Option<Late> {
        self.late.into_inner()
    }
}

impl Late {
    /// Undoes the awaited copy if it has arrived: whether it did. Call it
    /// until then or until [`Late::over`].
    pub fn settle(&self, board: &dyn Pasteboard) -> Result<bool, Error> {
        if self.over() || board.change_count() == self.before {
            return Ok(false);
        }
        // An app that empties the clipboard first is about to write to it.
        std::thread::sleep(LOOK);
        board.restore(&self.saved).map(|()| true)
    }

    /// Whether what is copied from now on is the user's own.
    pub fn over(&self) -> bool {
        Instant::now() >= self.until
    }

    /// The same copy still awaited after the clipboard was changed on
    /// purpose, to be undone to what it holds now. `None` when that cannot
    /// be kept.
    pub(crate) fn after_change(self, board: &dyn Pasteboard) -> Option<Self> {
        if self.over() || board.change_count() == self.before {
            return Some(self);
        }
        let saved = board.save().ok()?;
        Some(Self {
            saved,
            before: board.change_count(),
            ..self
        })
    }
}

/// Looks until `done` or `patience` runs out.
fn wait(patience: Duration, mut done: impl FnMut() -> bool) -> bool {
    let deadline = Instant::now() + patience;
    loop {
        if done() {
            return true;
        }
        if Instant::now() >= deadline {
            return false;
        }
        std::thread::sleep(LOOK);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tests::FakePasteboard;

    fn text(text: &str) -> Contents {
        Contents::Text(text.into())
    }

    const BRIEF: Duration = Duration::from_millis(40);

    /// A copied selection comes back and the clipboard is as it was, even
    /// when the app empties it before it writes.
    #[test]
    fn a_selection_is_copied_and_the_clipboard_put_back() {
        let board = FakePasteboard::holding(text("mine"));
        let copied = Borrowed::new(&board).copy_selection(
            || {
                board.copy(Contents::Other);
                board.copy(text("selected"));
                true
            },
            BRIEF,
        );
        assert_eq!(copied.unwrap(), Some(text("selected")));
        assert_eq!(board.read().unwrap(), text("mine"));
    }

    /// Nothing selected leaves the clipboard untouched, a code editor's
    /// whole line is not a selection, and a password stays marked as one.
    #[test]
    fn an_empty_selection_changes_nothing() {
        let board = FakePasteboard::holding(text("mine"));
        let lent = Borrowed::new(&board);
        let before = board.change_count();
        assert_eq!(lent.copy_selection(|| true, BRIEF).unwrap(), None);
        assert_eq!(lent.copy_selection(|| false, BRIEF).unwrap(), None);
        assert_eq!(board.change_count(), before);

        let line = || {
            board.copy(text("let x = 1;\n"));
            board.unselected_line(true);
            true
        };
        assert_eq!(lent.copy_selection(line, BRIEF).unwrap(), None);
        assert_eq!(board.read().unwrap(), text("mine"));

        board.unselected_line(false);
        let password = || {
            board.copy(Contents::Concealed);
            true
        };
        assert_eq!(
            lent.copy_selection(password, BRIEF).unwrap(),
            Some(Contents::Concealed)
        );
    }

    /// Without permission to read, no key is pressed and nothing is read,
    /// so macOS asks nothing.
    #[test]
    fn nothing_is_copied_without_permission_to_read() {
        let board = FakePasteboard::holding(text("mine"));
        board.allow(Access::Ask);
        let copied = Borrowed::new(&board).copy_selection(|| panic!("pressed"), BRIEF);
        assert_eq!(copied.unwrap(), None);
    }

    /// A copy the app makes after the wait is undone, and one the user
    /// makes once the wait for it is over stays.
    #[test]
    fn a_late_copy_is_undone() {
        let board = FakePasteboard::holding(text("mine"));
        let lent = Borrowed::new(&board);
        assert_eq!(lent.copy_selection(|| true, BRIEF).unwrap(), None);
        let mut late = lent.late().unwrap();
        assert!(!late.settle(&board).unwrap());
        board.copy(text("selected"));
        assert!(late.settle(&board).unwrap());
        assert_eq!(board.read().unwrap(), text("mine"));

        board.copy(text("my own"));
        late.until = Instant::now();
        assert!(!late.settle(&board).unwrap());
        assert_eq!(board.read().unwrap(), text("my own"));
    }

    /// A paste leaves the clipboard as it was, unless the user copied
    /// something meanwhile, which stays, or what was there cannot be kept.
    #[test]
    fn a_paste_puts_the_clipboard_back() {
        let board = FakePasteboard::holding(text("mine"));
        let lent = Borrowed::new(&board);
        let seen = || board.read().unwrap() == text("translated");
        assert!(lent.paste("translated", seen, BRIEF).unwrap());
        assert_eq!(board.read().unwrap(), text("mine"));

        let meanwhile = || {
            board.copy(text("newer"));
            true
        };
        assert!(lent.paste("translated", meanwhile, BRIEF).unwrap());
        assert_eq!(board.read().unwrap(), text("newer"));

        assert!(!lent.paste("translated", || false, BRIEF).unwrap());
        assert_eq!(board.read().unwrap(), text("newer"));

        board.refuse_to_save();
        assert!(lent.paste("translated", || true, BRIEF).unwrap());
        assert_eq!(board.read().unwrap(), text("translated"));
    }
}
