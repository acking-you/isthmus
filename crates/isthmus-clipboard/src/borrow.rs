//! Borrowing the clipboard: copying what is selected in another app, or
//! pasting into it, and putting back what was there.
//!
//! An app that does not tell the accessibility interfaces what is selected
//! still copies it when asked, so the translator presses the copy keys,
//! reads the result and restores the clipboard. What it pastes is marked
//! as passing through, so clipboard managers and Isthmus's own watcher
//! leave it alone. Callers go through [`crate::Watcher::quietly`] while one
//! runs, so none of it reaches a paired computer.

use std::time::{Duration, Instant};

use crate::{Access, Contents, Error, Pasteboard};

/// How long an app gets to act on the copy keys. Nothing selected means
/// nothing is copied, so this is also what an empty selection costs.
pub const COPY_PATIENCE: Duration = Duration::from_millis(350);

/// How long the text to paste stays. No system says when an app has read
/// it, and one that reads late would paste the restored contents instead.
pub const PASTE_PATIENCE: Duration = Duration::from_secs(1);

/// The most kept of a clipboard while it is borrowed.
pub const MAX_SAVED: usize = 64 * 1024 * 1024;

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

/// Copies the selection of the app in front: `press` presses its copy
/// keys. `None` when it copied nothing, or only the line the cursor is on,
/// as code editors do without a selection. The clipboard is as before when
/// this returns.
///
/// Does nothing without [`Access::Allowed`]: reading would put macOS's
/// question in front of the user, and what is there could not be kept.
pub fn copy_selection(
    board: &dyn Pasteboard,
    press: impl FnOnce() -> bool,
    patience: Duration,
) -> Result<Option<Contents>, Error> {
    if board.access() != Access::Allowed {
        return Ok(None);
    }
    let saved = board.save()?;
    let before = board.change_count();
    if !press() || !wait(patience, || board.change_count() != before) {
        return Ok(None);
    }
    // An app that empties the clipboard first and then writes to it moves
    // the counter twice.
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
/// Whether it did; the text stays on the clipboard when what was there
/// could not be kept, and also when the user copied something meanwhile.
pub fn paste(
    board: &dyn Pasteboard,
    text: &str,
    press: impl FnOnce() -> bool,
    patience: Duration,
) -> Result<bool, Error> {
    let saved = (board.access() == Access::Allowed)
        .then(|| board.save())
        .and_then(Result::ok);
    board.write_passing(text)?;
    let ours = board.change_count();
    let pressed = press();
    if pressed {
        std::thread::sleep(patience);
    }
    if let Some(saved) = saved
        && board.change_count() == ours
    {
        board.restore(&saved)?;
    }
    Ok(pressed)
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
        let copied = copy_selection(
            &board,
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
        let before = board.change_count();
        assert_eq!(copy_selection(&board, || true, BRIEF).unwrap(), None);
        assert_eq!(copy_selection(&board, || false, BRIEF).unwrap(), None);
        assert_eq!(board.change_count(), before);

        let line = || {
            board.copy(text("let x = 1;\n"));
            board.unselected_line(true);
            true
        };
        assert_eq!(copy_selection(&board, line, BRIEF).unwrap(), None);
        assert_eq!(board.read().unwrap(), text("mine"));

        board.unselected_line(false);
        let password = || {
            board.copy(Contents::Concealed);
            true
        };
        assert_eq!(
            copy_selection(&board, password, BRIEF).unwrap(),
            Some(Contents::Concealed)
        );
    }

    /// Without permission to read, no key is pressed and nothing is read,
    /// so macOS asks nothing.
    #[test]
    fn nothing_is_copied_without_permission_to_read() {
        let board = FakePasteboard::holding(text("mine"));
        board.allow(Access::Ask);
        let copied = copy_selection(&board, || panic!("pressed"), BRIEF);
        assert_eq!(copied.unwrap(), None);
    }

    /// A paste leaves the clipboard as it was, unless the user copied
    /// something meanwhile, which stays.
    #[test]
    fn a_paste_puts_the_clipboard_back() {
        let board = FakePasteboard::holding(text("mine"));
        let seen = || board.read().unwrap() == text("translated");
        assert!(paste(&board, "translated", seen, BRIEF).unwrap());
        assert_eq!(board.read().unwrap(), text("mine"));

        let meanwhile = || {
            board.copy(text("newer"));
            true
        };
        assert!(paste(&board, "translated", meanwhile, BRIEF).unwrap());
        assert_eq!(board.read().unwrap(), text("newer"));

        assert!(!paste(&board, "translated", || false, BRIEF).unwrap());
        assert_eq!(board.read().unwrap(), text("newer"));
    }
}
