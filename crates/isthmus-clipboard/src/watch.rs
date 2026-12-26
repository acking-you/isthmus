//! The thread that watches the clipboard, and the lock that keeps its
//! counter honest while the clipboard is written to or lent.

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::thread::JoinHandle;
use std::time::Duration;

use isthmus_core::Causes;
use parking_lot::Mutex;

use crate::borrow::{Borrowed, Late};
use crate::decide::Decider;
use crate::{Access, Error, POLL, Pasteboard, SystemPasteboard};

/// What a [`Watcher`] keeps, locked while the clipboard is changed or read
/// by it, so that nobody sees a counter from the middle of a change.
struct State {
    decider: Decider,
    /// A copy asked for on the translator's behalf that has yet to come.
    late: Option<Late>,
}

impl State {
    /// Undoes the late copy if it arrived. A copy of the user's that the
    /// watcher has not seen yet stays to be shared.
    fn settle<P: Pasteboard + ?Sized>(&mut self, board: &P) {
        let Some(late) = self.late.take() else {
            return;
        };
        match late.settle(board) {
            Ok(true) if self.decider.seen.is_none() => {}
            Ok(true) => self.decider.seen = board.change_count(),
            Ok(false) if late.over() => {}
            Ok(false) => self.late = Some(late),
            Err(error) => {
                tracing::info!(error = %Causes(&error), "the clipboard was not put back");
                // It stays there, but it is still not the user's to share.
                self.decider.seen = board.change_count();
            }
        }
    }

    /// Puts another computer's text on the clipboard as already shared.
    fn put<P: Pasteboard + ?Sized>(&mut self, board: &P, text: &str) -> Result<(), Error> {
        self.settle(board);
        board.write(text)?;
        self.decider.received(text, board.change_count());
        // A copy still to come is undone to this text.
        self.late = self.late.take().and_then(|late| late.after_change(board));
        Ok(())
    }
}

/// How long a [`Watcher::put`] waits for the clipboard before leaving the
/// text to the thread.
const PUT_PATIENCE: Duration = Duration::from_millis(100);

/// Watches the clipboard on a thread of its own, and puts text from other
/// computers on it. Generic over the clipboard, the system's unless a test
/// watches one in memory.
pub struct Watcher<P: Pasteboard + ?Sized = SystemPasteboard> {
    pasteboard: Arc<P>,
    state: Arc<Mutex<State>>,
    /// Text from another computer that arrived while the clipboard was
    /// lent, for the thread to put there.
    waiting: Arc<Mutex<Option<String>>>,
    /// Copies made here that were not shared for want of permission.
    blocked: Arc<AtomicU64>,
    stop: Arc<AtomicBool>,
    thread: Mutex<Option<JoinHandle<()>>>,
}

impl<P: Pasteboard + ?Sized + 'static> Watcher<P> {
    /// Starts watching `pasteboard`, calling `on_copy` with each new text
    /// copied on this computer, on the watcher's thread.
    pub fn start(
        pasteboard: Arc<P>,
        on_copy: impl Fn(String) + Send + 'static,
    ) -> std::io::Result<Self> {
        let state = Arc::new(Mutex::new(State {
            decider: Decider::new(pasteboard.change_count()),
            late: None,
        }));
        let waiting = Arc::new(Mutex::new(None::<String>));
        let blocked = Arc::new(AtomicU64::new(0));
        let stop = Arc::new(AtomicBool::new(false));
        let thread = {
            let (pasteboard, state, waiting, blocked, stop) = (
                pasteboard.clone(),
                state.clone(),
                waiting.clone(),
                blocked.clone(),
                stop.clone(),
            );
            std::thread::Builder::new()
                .name("isthmus-clipboard".into())
                .spawn(move || {
                    while !stop.load(Ordering::Relaxed) {
                        std::thread::sleep(POLL);
                        let seen = {
                            // Read under the lock: a counter read before a
                            // `put` or `quietly` would look like news after.
                            let mut state = state.lock();
                            state.settle(&*pasteboard);
                            let put = waiting.lock().take();
                            if let Some(Err(error)) = put.map(|text| state.put(&*pasteboard, &text))
                            {
                                tracing::warn!(error = %Causes(&error), "a paired device's text was not put on the clipboard");
                            }
                            if !state.decider.moved(pasteboard.change_count()) {
                                continue;
                            }
                            state.decider.seen
                        };
                        if pasteboard.access() != Access::Allowed {
                            // Reading now would put a prompt in front of
                            // every copy.
                            blocked.fetch_add(1, Ordering::Relaxed);
                            continue;
                        }
                        let contents = match pasteboard.read() {
                            Ok(contents) => contents,
                            Err(error) => {
                                tracing::debug!(error = %Causes(&error), "the clipboard could not be read");
                                continue;
                            }
                        };
                        let shared = {
                            let mut state = state.lock();
                            if state.decider.seen != seen {
                                // Lent or written to while it was read, so
                                // this may not be what the user copied.
                                // Their copy is there again at the next look.
                                state.decider.seen = None;
                                continue;
                            }
                            state.decider.share(contents)
                        };
                        if let Some(text) = shared {
                            on_copy(text);
                        }
                    }
                })?
        };
        Ok(Self {
            pasteboard,
            state,
            waiting,
            blocked,
            stop,
            thread: Mutex::new(Some(thread)),
        })
    }

    /// Reads the clipboard once, on a thread of its own, so that macOS
    /// shows its prompt (and lists Isthmus in System Settings, where the
    /// user can choose "always allow"). What it reads is not shared.
    pub fn request_access(&self) {
        let pasteboard = self.pasteboard.clone();
        let _ = std::thread::Builder::new()
            .name("isthmus-clipboard-ask".into())
            .spawn(move || {
                let _ = pasteboard.read();
            });
    }
}

impl<P: Pasteboard + ?Sized> Watcher<P> {
    /// Puts `text`, from another computer, on this clipboard without
    /// sharing it again. While the clipboard is lent the text waits for it
    /// to come back, and this returns at once.
    pub fn put(&self, text: &str) -> Result<(), Error> {
        // Held across the write, so the watcher cannot read the new counter
        // before it is marked as this write's.
        let Some(mut state) = self.state.try_lock_for(PUT_PATIENCE) else {
            *self.waiting.lock() = Some(text.to_owned());
            return Ok(());
        };
        *self.waiting.lock() = None;
        state.put(&*self.pasteboard, text)
    }

    /// Runs `work`, which borrows the clipboard and puts it back (see
    /// [`crate::borrow`]), without sharing anything it does to it. A copy
    /// that arrives only after it is undone by the thread.
    pub fn quietly<R>(&self, work: impl FnOnce(&Borrowed<'_, P>) -> R) -> R {
        // Held throughout, so the watcher sees neither the changes nor a
        // counter from the middle of them.
        let mut state = self.state.lock();
        state.settle(&*self.pasteboard);
        // A copy the watcher has not seen yet is still the user's to share.
        let before = self.pasteboard.change_count();
        let unseen = state.decider.moved(before);
        let lent = Borrowed::new(&*self.pasteboard);
        let result = work(&lent);
        let count = self.pasteboard.change_count();
        let theirs = unseen || lent.left_a_copy();
        let awaited = state.late.take();
        state.late = lent
            .late()
            .or_else(|| awaited?.after_change(&*self.pasteboard));
        state.decider.seen = if theirs { None } else { count };
        result
    }

    /// What arrives on the clipboard from now on is the user's, even while a
    /// late copy is awaited: they are about to copy from Isthmus itself.
    pub fn stop_awaiting(&self) {
        let mut state = self.state.lock();
        state.settle(&*self.pasteboard);
        state.late = None;
    }

    /// The clipboard itself, to be read.
    pub fn pasteboard(&self) -> &Arc<P> {
        &self.pasteboard
    }

    /// Whether this app may read the clipboard without asking.
    pub fn access(&self) -> Access {
        self.pasteboard.access()
    }

    /// How many copies were not shared for want of permission.
    pub fn blocked(&self) -> u64 {
        self.blocked.load(Ordering::Relaxed)
    }

    /// Stops the thread and waits for it.
    pub fn stop(&self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(thread) = self.thread.lock().take() {
            let _ = thread.join();
        }
    }
}

impl<P: Pasteboard + ?Sized> Drop for Watcher<P> {
    fn drop(&mut self) {
        self.stop();
    }
}

#[cfg(test)]
mod tests {
    use std::sync::mpsc;

    use super::*;
    use crate::Contents;
    use crate::fake::FakePasteboard;

    /// The thread hands on what is copied here, and a put from another
    /// computer lands on the clipboard without coming back.
    #[test]
    fn the_watcher_shares_copies_and_puts_without_echo() {
        let board = Arc::new(FakePasteboard::holding(Contents::Other));
        let (tx, copied) = mpsc::channel();
        let watcher = Watcher::start(board.clone(), move |text| {
            let _ = tx.send(text);
        })
        .unwrap();
        board.copy(Contents::Text("hello".into()));
        assert_eq!(
            copied.recv_timeout(Duration::from_secs(5)).unwrap(),
            "hello"
        );

        watcher.put("from afar").unwrap();
        assert_eq!(board.read().unwrap(), Contents::Text("from afar".into()));
        board.copy(Contents::Text("next".into()));
        assert_eq!(
            copied.recv_timeout(Duration::from_secs(5)).unwrap(),
            "next",
            "the put was not shared back first"
        );
        watcher.stop();
    }

    /// What is done to a borrowed clipboard is not shared, but a copy made
    /// just before it still is.
    #[test]
    fn a_borrowed_clipboard_shares_nothing() {
        let board = Arc::new(FakePasteboard::holding(Contents::Other));
        let (tx, copied) = mpsc::channel();
        let watcher = Watcher::start(board.clone(), move |text| {
            let _ = tx.send(text);
        })
        .unwrap();
        let text = |text: &str| Contents::Text(text.into());
        board.copy(text("just before"));
        watcher.quietly(|_| {
            board.copy(text("selected elsewhere"));
            std::thread::sleep(POLL * 2);
            board.copy(text("just before"));
        });
        let next = || copied.recv_timeout(Duration::from_secs(5)).unwrap();
        assert_eq!(next(), "just before");
        watcher.quietly(|_| board.copy(text("selected again")));
        std::thread::sleep(POLL * 2);
        board.copy(text("after"));
        assert_eq!(next(), "after");
        watcher.stop();
    }

    /// A copy that arrives after the translator gave up on it is undone and
    /// not shared, and a paired computer's text that came meanwhile waits
    /// its turn.
    #[test]
    fn a_late_copy_is_undone_and_not_shared() {
        let text = |text: &str| Contents::Text(text.into());
        let board = Arc::new(FakePasteboard::holding(text("mine")));
        let (tx, copied) = mpsc::channel();
        let watcher = Watcher::start(board.clone(), move |text| {
            let _ = tx.send(text);
        })
        .unwrap();
        let settles_on = |wanted: Contents| {
            let deadline = std::time::Instant::now() + Duration::from_secs(5);
            while board.read().unwrap() != wanted {
                assert!(std::time::Instant::now() < deadline, "still {wanted:?}");
                std::thread::sleep(Duration::from_millis(10));
            }
        };
        let nothing =
            watcher.quietly(|lent| lent.copy_selection(|| true, Duration::from_millis(20)));
        assert_eq!(nothing.unwrap(), None);
        board.copy(text("selected"));
        settles_on(text("mine"));

        // Another borrow or a paired computer's text does not end the wait.
        let give_up = |lent: &Borrowed<'_, FakePasteboard>| {
            let nothing = lent.copy_selection(|| true, Duration::from_millis(20));
            assert_eq!(nothing.unwrap(), None);
        };
        watcher.quietly(|lent| {
            give_up(lent);
            watcher.put("from afar").unwrap();
            assert_eq!(board.read().unwrap(), text("mine"));
        });
        settles_on(text("from afar"));
        board.copy(text("selected"));
        settles_on(text("from afar"));
        watcher.quietly(give_up);
        watcher.quietly(|lent| {
            let press = || {
                board.copy(text("second"));
                true
            };
            let copied = lent.copy_selection(press, Duration::from_millis(20));
            assert_eq!(copied.unwrap(), Some(text("second")));
        });
        board.copy(text("selected"));
        settles_on(text("from afar"));

        // What the user copies during a paste is shared like any copy.
        let meanwhile = || {
            board.copy(text("meanwhile"));
            true
        };
        let pasted = watcher.quietly(|lent| lent.paste("translated", meanwhile, Duration::ZERO));
        assert!(pasted.unwrap());
        assert_eq!(
            copied.recv_timeout(Duration::from_secs(5)).unwrap(),
            "meanwhile"
        );

        // What the user copies from Isthmus itself is theirs.
        watcher.quietly(give_up);
        watcher.stop_awaiting();
        board.copy(text("after"));
        assert_eq!(
            copied.recv_timeout(Duration::from_secs(5)).unwrap(),
            "after"
        );
        watcher.stop();
    }

    /// Without permission to read, a copy is counted, not read (no prompt
    /// per copy) and not shared; once allowed, the next copy is.
    #[test]
    fn copies_without_permission_are_counted_not_read() {
        let board = Arc::new(FakePasteboard::holding(Contents::Other));
        board.allow(Access::Ask);
        let (tx, copied) = mpsc::channel();
        let watcher = Watcher::start(board.clone(), move |text| {
            let _ = tx.send(text);
        })
        .unwrap();
        board.copy(Contents::Text("private".into()));
        let deadline = std::time::Instant::now() + Duration::from_secs(5);
        while watcher.blocked() == 0 && std::time::Instant::now() < deadline {
            std::thread::sleep(POLL);
        }
        assert_eq!(watcher.blocked(), 1);
        assert!(copied.try_recv().is_err());

        board.allow(Access::Allowed);
        board.copy(Contents::Text("allowed now".into()));
        assert_eq!(
            copied.recv_timeout(Duration::from_secs(5)).unwrap(),
            "allowed now"
        );
        watcher.stop();
    }
}
