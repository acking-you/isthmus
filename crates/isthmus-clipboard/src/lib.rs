//! The system clipboard, for sharing it with paired computers.
//!
//! A [`Watcher`] thread asks the system four times a second whether anything
//! was copied (macOS's `changeCount`, Windows' clipboard sequence number:
//! both a counter read without touching the contents), and only when the
//! counter moved does it read the text and hand it on. Text another
//! computer sent goes onto the clipboard through the same watcher, which
//! remembers it so that it is not sent straight back.
//!
//! macOS asks the user before an app reads the clipboard by itself (its
//! "Paste from Other Apps" privacy setting), so on a Mac the watcher reads
//! what was copied only once the user has set Isthmus to always allow
//! ([`Access`]); until then it counts the copies it could not share, and
//! [`Watcher::request_access`] raises the system's prompt once, which also
//! lists Isthmus in System Settings. Writing needs no permission.
//!
//! What a password manager copies is not shared: macOS apps mark it
//! `org.nspasteboard.ConcealedType` or `TransientType`, Windows apps put
//! `ExcludeClipboardContentFromMonitorProcessing` beside it, and both mean
//! "do not record or sync this". Text only, up to [`MAX_TEXT`] bytes.
//!
//! The decisions ([`Decider`]) are plain logic tested on values; reading and
//! writing the clipboard is the platform's ([`Pasteboard`]), and no test
//! touches the real one.

pub mod borrow;
mod platform;

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::thread::JoinHandle;
use std::time::Duration;

use parking_lot::Mutex;

use crate::borrow::{Borrowed, Late, Saved};

/// The most text shared at once, in UTF-8 bytes: a long log, not a file.
pub const MAX_TEXT: usize = 4 * 1024 * 1024;

/// How often the watcher looks at the counter.
pub const POLL: Duration = Duration::from_millis(250);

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
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Error(pub String);

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}

impl std::error::Error for Error {}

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
    /// [`borrow::MAX_SAVED`].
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
    let mark: Vec<u8> = "\"isFromEmptySelection\":true"
        .encode_utf16()
        .flat_map(u16::to_le_bytes)
        .collect();
    data.windows(mark.len()).any(|window| window == mark)
}

/// What the watcher knows between looks: the last counter it saw, and the
/// last text another computer put here, which must not go back.
#[derive(Debug, Default)]
pub struct Decider {
    seen: Option<u64>,
    received: Option<String>,
    sent: Option<String>,
}

impl Decider {
    /// Starts from the counter as it is, so what was copied before the app
    /// started is not shared.
    pub fn new(count: Option<u64>) -> Self {
        Self {
            seen: count,
            ..Self::default()
        }
    }

    /// Whether the counter moved since the last look; remembers it.
    pub fn moved(&mut self, count: Option<u64>) -> bool {
        if count.is_none() || count == self.seen {
            return false;
        }
        self.seen = count;
        true
    }

    /// What to share of `contents`, read after the counter moved: text that
    /// is neither concealed, nor what another computer just sent, nor what
    /// was shared last.
    pub fn share(&mut self, contents: Contents) -> Option<String> {
        let Contents::Text(text) = contents else {
            return None;
        };
        if text.is_empty()
            || self.received.as_deref() == Some(text.as_str())
            || self.sent.as_deref() == Some(text.as_str())
        {
            return None;
        }
        self.received = None;
        self.sent = Some(text.clone());
        Some(text)
    }

    /// Another computer's text went onto the clipboard, and the counter
    /// read right after it: neither goes back out.
    pub fn received(&mut self, text: &str, count: Option<u64>) {
        self.received = Some(text.to_owned());
        self.sent = None;
        if count.is_some() {
            self.seen = count;
        }
    }
}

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
    fn settle(&mut self, board: &dyn Pasteboard) {
        let Some(late) = self.late.take() else {
            return;
        };
        match late.settle(board) {
            Ok(true) if self.decider.seen.is_none() => {}
            Ok(true) => self.decider.seen = board.change_count(),
            Ok(false) if late.over() => {}
            Ok(false) => self.late = Some(late),
            Err(error) => {
                tracing::info!(%error, "the clipboard was not put back");
                // It stays there, but it is still not the user's to share.
                self.decider.seen = board.change_count();
            }
        }
    }

    /// Puts another computer's text on the clipboard as already shared.
    fn put(&mut self, board: &dyn Pasteboard, text: &str) -> Result<(), Error> {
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
/// computers on it.
pub struct Watcher {
    pasteboard: Arc<dyn Pasteboard>,
    state: Arc<Mutex<State>>,
    /// Text from another computer that arrived while the clipboard was
    /// lent, for the thread to put there.
    waiting: Arc<Mutex<Option<String>>>,
    /// Copies made here that were not shared for want of permission.
    blocked: Arc<AtomicU64>,
    stop: Arc<AtomicBool>,
    thread: Mutex<Option<JoinHandle<()>>>,
}

impl Watcher {
    /// Starts watching `pasteboard`, calling `on_copy` with each new text
    /// copied on this computer, on the watcher's thread.
    pub fn start(
        pasteboard: Arc<dyn Pasteboard>,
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
                                tracing::warn!(%error, "a paired device's text was not put on the clipboard");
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
                                tracing::debug!(%error, "the clipboard could not be read");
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
    /// [`borrow`]), without sharing anything it does to it. A copy that
    /// arrives only after it is undone by the thread.
    pub fn quietly<R>(&self, work: impl FnOnce(&Borrowed<'_>) -> R) -> R {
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
    pub fn pasteboard(&self) -> &Arc<dyn Pasteboard> {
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

    /// Stops the thread and waits for it.
    pub fn stop(&self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(thread) = self.thread.lock().take() {
            let _ = thread.join();
        }
    }
}

impl Drop for Watcher {
    fn drop(&mut self) {
        self.stop();
    }
}

#[cfg(test)]
mod tests {
    use std::sync::mpsc;

    use super::*;
    use crate::borrow::Format;

    /// What was on the clipboard before the app started is not shared;
    /// each new copy is, once.
    #[test]
    fn only_new_copies_are_shared_once_each() {
        let mut decider = Decider::new(Some(7));
        assert!(!decider.moved(Some(7)));
        assert!(decider.moved(Some(8)));
        assert_eq!(decider.share(Contents::Text("a".into())), Some("a".into()));
        assert!(!decider.moved(Some(8)), "the same copy is not news");
        // Copying the same text again (the counter moves) shares nothing.
        assert!(decider.moved(Some(9)));
        assert_eq!(decider.share(Contents::Text("a".into())), None);
        assert!(decider.moved(Some(10)));
        assert_eq!(decider.share(Contents::Text("b".into())), Some("b".into()));
    }

    /// Text another computer sent is not sent back, even if the system
    /// moves the counter again for it; copying something else afterwards
    /// is shared, and so is copying the received text anew after that.
    #[test]
    fn received_text_does_not_echo_back() {
        let mut decider = Decider::new(Some(1));
        decider.received("from the PC", Some(2));
        assert!(!decider.moved(Some(2)));
        assert!(decider.moved(Some(3)));
        assert_eq!(decider.share(Contents::Text("from the PC".into())), None);
        assert!(decider.moved(Some(4)));
        assert_eq!(
            decider.share(Contents::Text("mine".into())),
            Some("mine".into())
        );
        assert!(decider.moved(Some(5)));
        assert_eq!(
            decider.share(Contents::Text("from the PC".into())),
            Some("from the PC".into())
        );
    }

    /// A password manager's copy, an image or nothing at all is not shared.
    #[test]
    fn concealed_and_other_contents_are_not_shared() {
        let mut decider = Decider::new(None);
        assert_eq!(decider.share(Contents::Concealed), None);
        assert_eq!(decider.share(Contents::Other), None);
        assert_eq!(decider.share(Contents::Text(String::new())), None);
    }

    /// A clipboard in memory, with a counter like the system's.
    pub(crate) struct FakePasteboard {
        state: Mutex<(u64, Contents)>,
        access: Mutex<Access>,
        unselected_line: AtomicBool,
        unkept: AtomicBool,
    }

    impl FakePasteboard {
        pub(crate) fn holding(contents: Contents) -> Self {
            Self {
                state: Mutex::new((0, contents)),
                access: Mutex::new(Access::Allowed),
                unselected_line: AtomicBool::new(false),
                unkept: AtomicBool::new(false),
            }
        }

        pub(crate) fn allow(&self, access: Access) {
            *self.access.lock() = access;
        }

        /// Holds something that cannot be put aside from now on.
        pub(crate) fn refuse_to_save(&self) {
            self.unkept.store(true, Ordering::Relaxed);
        }

        pub(crate) fn unselected_line(&self, yes: bool) {
            self.unselected_line.store(yes, Ordering::Relaxed);
        }

        pub(crate) fn copy(&self, contents: Contents) {
            let mut state = self.state.lock();
            state.0 += 1;
            state.1 = contents;
        }
    }

    impl Pasteboard for FakePasteboard {
        fn change_count(&self) -> Option<u64> {
            Some(self.state.lock().0)
        }

        fn access(&self) -> Access {
            *self.access.lock()
        }

        fn read(&self) -> Result<Contents, Error> {
            Ok(self.state.lock().1.clone())
        }

        fn write(&self, text: &str) -> Result<(), Error> {
            self.copy(Contents::Text(text.to_owned()));
            Ok(())
        }

        fn save(&self) -> Result<Saved, Error> {
            if self.unkept.load(Ordering::Relaxed) {
                return Err(Error("too much".into()));
            }
            let item = match self.read()? {
                Contents::Text(text) => ("text", text.into_bytes()),
                Contents::Concealed => ("concealed", Vec::new()),
                Contents::Other => return Ok(Saved::default()),
            };
            Ok(Saved(vec![vec![(Format::Named(item.0.into()), item.1)]]))
        }

        fn restore(&self, saved: &Saved) -> Result<(), Error> {
            self.copy(match saved.0.first().and_then(|item| item.first()) {
                Some((Format::Named(name), bytes)) if name == "text" => {
                    Contents::Text(String::from_utf8(bytes.clone()).unwrap())
                }
                Some(_) => Contents::Concealed,
                None => Contents::Other,
            });
            Ok(())
        }

        fn write_passing(&self, text: &str) -> Result<(), Error> {
            self.write(text)
        }

        fn holds_an_unselected_line(&self) -> bool {
            self.unselected_line.load(Ordering::Relaxed)
        }
    }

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
        let give_up = |lent: &Borrowed<'_>| {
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
