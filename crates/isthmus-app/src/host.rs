//! The one service per process, and its life: not started, running, shut
//! down.
//!
//! The service starts on the first `start` op and never twice: later
//! `start`s return the running service. Shutdown (Swift's quit hook through
//! the C ABI's `isthmus_shutdown`, or the `shutdown` op) is final for the
//! process: a `start` racing the quit must not put the mappings back on
//! while the app exits. Start and shutdown hold the lifecycle lock while they run, so a
//! shutdown arriving during a start waits for it and then undoes it, and a
//! second shutdown returns only once the first has put everything back.
//! Every other op holds the lock only to clone the service, so a slow op
//! never holds up another.
//!
//! The ops reach the service through the [`Service`] trait, which
//! `InputService` implements and the tests implement with a fake, so the
//! lifecycle and the op table are tested without touching the system.
//!
//! File sharing starts with it, through the [`Link`] trait, and lives and
//! dies with it, but its failure to start never stops the keyboard and
//! mouse: the link ops answer with that failure instead. A link that could
//! not start because another Isthmus holds its lock is tried again on the
//! next link op, so quitting the other copy is enough. Keeping the computer
//! awake (through the [`Awake`] trait) starts and stops with them the same
//! way, and so does the translator (through the [`Translator`] trait),
//! whose vault and environment the tests replace.

use std::sync::Arc;

use isthmus_clipboard::SystemPasteboard;
use isthmus_clipboard::borrow::Borrowed;
use isthmus_input::Error as ServiceError;
use parking_lot::Mutex;

use crate::awake::{self, Awake};
use crate::error::{CtlError, ErrorCode};
use crate::events::HintSink;
use crate::input::{self, Service};
use crate::link::{self, Link};
use crate::translate::{self, Taken, Translator};

/// Starts the service; the host calls it at most once per process. Boxed,
/// like the three starters below: each is a stored callback, the real start
/// in the app and a closure over a fake in a test.
pub(crate) type Starter = Box<dyn Fn() -> Result<Arc<dyn Service>, ServiceError> + Send + Sync>;

/// Starts file sharing, answering its failure as the link ops will.
pub(crate) type LinkStarter = Box<dyn Fn() -> Result<Arc<dyn Link>, CtlError> + Send + Sync>;

/// Reads the keep-awake choice and holds the request it asks for,
/// answering its failure as the awake ops will.
pub(crate) type AwakeStarter = Box<dyn Fn() -> Result<Arc<dyn Awake>, CtlError> + Send + Sync>;

/// Reads the translator's choices, answering its failure as the translate
/// ops will.
pub(crate) type TranslateStarter =
    Box<dyn Fn() -> Result<Arc<dyn Translator>, CtlError> + Send + Sync>;

/// Where the service is in its life.
enum Lifecycle {
    /// No `start` has succeeded yet.
    Idle,
    /// Started; every op talks to this one.
    Running(Running),
    /// Shut down; this process does not start it again.
    Stopped,
}

/// The running services.
struct Running {
    service: Arc<dyn Service>,
    /// File sharing, or why it did not start.
    link: Result<Arc<dyn Link>, CtlError>,
    /// Keeping the computer awake, or why its choice could not be read.
    awake: Result<Arc<dyn Awake>, CtlError>,
    /// The translator, or why its choices could not be read.
    translate: Result<Arc<dyn Translator>, CtlError>,
}

/// What a shutdown found, so the op can say what happened.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Shutdown {
    /// The service was running and has now put everything back.
    Stopped,
    /// Nothing had started; nothing will start now.
    NeverStarted,
    /// An earlier shutdown already did it.
    AlreadyStopped,
}

/// The process's service slot and how to fill it.
pub struct Host {
    lifecycle: Mutex<Lifecycle>,
    starter: Starter,
    link_starter: LinkStarter,
    awake_starter: AwakeStarter,
    translate_starter: TranslateStarter,
}

impl Host {
    /// A host with the real services behind it, on the user's data
    /// directory. Their change hints go to `on_hint`. Nothing starts before
    /// the first `start` op.
    pub fn system(on_hint: HintSink) -> Self {
        Self::new(
            Box::new(move || input::start(on_hint)),
            Box::new(move || link::start(on_hint)),
            Box::new(awake::start),
            Box::new(move || translate::start(on_hint)),
        )
    }

    pub(crate) fn new(
        starter: Starter,
        link_starter: LinkStarter,
        awake_starter: AwakeStarter,
        translate_starter: TranslateStarter,
    ) -> Self {
        Self {
            lifecycle: Mutex::new(Lifecycle::Idle),
            starter,
            link_starter,
            awake_starter,
            translate_starter,
        }
    }

    /// The running service, starting it if this is the first `start`. A
    /// failed start leaves the host idle, so the next `start` tries again
    /// (after the user fixed the settings file, say).
    pub(crate) fn start(&self) -> Result<Arc<dyn Service>, CtlError> {
        let mut lifecycle = self.lifecycle.lock();
        match &*lifecycle {
            Lifecycle::Running(running) => Ok(running.service.clone()),
            Lifecycle::Stopped => Err(shut_down()),
            Lifecycle::Idle => {
                let service = (self.starter)().map_err(CtlError::from_service)?;
                let link = (self.link_starter)();
                if let Err(error) = &link {
                    tracing::warn!(code = ?error.code(), %error, "file sharing did not start");
                }
                let awake = (self.awake_starter)();
                if let Err(error) = &awake {
                    tracing::warn!(code = ?error.code(), %error, "keep-awake did not start");
                }
                let translate = (self.translate_starter)();
                if let Err(error) = &translate {
                    tracing::warn!(code = ?error.code(), %error, "the translator did not start");
                }
                *lifecycle = Lifecycle::Running(Running {
                    service: service.clone(),
                    link,
                    awake,
                    translate,
                });
                Ok(service)
            }
        }
    }

    /// The running service, for every op but `start` and `shutdown`.
    pub(crate) fn running(&self) -> Result<Arc<dyn Service>, CtlError> {
        match &*self.lifecycle.lock() {
            Lifecycle::Running(running) => Ok(running.service.clone()),
            Lifecycle::Idle => Err(CtlError::not_running("Isthmus has not started yet")),
            Lifecycle::Stopped => Err(shut_down()),
        }
    }

    /// File sharing, for the link ops: its failure to start when it did
    /// not, after one more try if another Isthmus held its lock then.
    pub(crate) fn link(&self) -> Result<Arc<dyn Link>, CtlError> {
        let mut lifecycle = self.lifecycle.lock();
        let running = match &mut *lifecycle {
            Lifecycle::Running(running) => running,
            Lifecycle::Idle => return Err(CtlError::not_running("Isthmus has not started yet")),
            Lifecycle::Stopped => return Err(shut_down()),
        };
        if matches!(&running.link, Err(error) if error.code() == ErrorCode::AnotherInstance) {
            running.link = (self.link_starter)();
        }
        running.link.clone()
    }

    /// Keeping the computer awake, for the awake ops: why its choice could
    /// not be read when it could not.
    pub(crate) fn awake(&self) -> Result<Arc<dyn Awake>, CtlError> {
        match &*self.lifecycle.lock() {
            Lifecycle::Running(running) => running.awake.clone(),
            Lifecycle::Idle => Err(CtlError::not_running("Isthmus has not started yet")),
            Lifecycle::Stopped => Err(shut_down()),
        }
    }

    /// The translator, for the translate ops: why its choices could not be
    /// read when they could not.
    pub(crate) fn translate(&self) -> Result<Arc<dyn Translator>, CtlError> {
        match &*self.lifecycle.lock() {
            Lifecycle::Running(running) => running.translate.clone(),
            Lifecycle::Idle => Err(CtlError::not_running("Isthmus has not started yet")),
            Lifecycle::Stopped => Err(shut_down()),
        }
    }

    /// Copies the selection of the app in front, through file sharing's
    /// watcher when it runs, so nothing that does to the clipboard is
    /// shared. A copy of Isthmus without file sharing has no watcher to hide
    /// it from, and none to undo a copy that arrives late.
    pub(crate) fn copy_selection(&self) -> Result<Taken, CtlError> {
        Ok(match self.link_if_any()? {
            Some(link) => link.copy_selection(),
            None => translate::copy(&Borrowed::new(&SystemPasteboard)),
        })
    }

    /// Pastes `text` over the selection of the app in front, borrowing the
    /// clipboard as [`Host::copy_selection`] does.
    pub(crate) fn paste(&self, text: &str) -> Result<bool, CtlError> {
        match self.link_if_any()? {
            Some(link) => link.paste(text),
            None => translate::replace(&Borrowed::new(&SystemPasteboard), text),
        }
    }

    /// The user is about to copy from Isthmus itself.
    pub(crate) fn stop_awaiting_copy(&self) -> Result<(), CtlError> {
        if let Some(link) = self.link_if_any()? {
            link.stop_awaiting_copy();
        }
        Ok(())
    }

    /// What the clipboard holds, for the popup. Not borrowed: macOS may
    /// hold the reader until the user answers its question.
    pub(crate) fn read_clipboard(&self, ask: bool) -> Result<Taken, CtlError> {
        match self.link_if_any()? {
            Some(link) => link.read_clipboard(ask),
            None => translate::clipboard(&SystemPasteboard, ask),
        }
    }

    /// File sharing, or nothing when it could not start.
    fn link_if_any(&self) -> Result<Option<Arc<dyn Link>>, CtlError> {
        match &*self.lifecycle.lock() {
            Lifecycle::Running(running) => Ok(running.link.as_ref().ok().cloned()),
            Lifecycle::Idle => Err(CtlError::not_running("Isthmus has not started yet")),
            Lifecycle::Stopped => Err(shut_down()),
        }
    }

    /// Puts everything back and stops the service, once; later calls wait
    /// for that one and report it.
    pub fn shutdown(&self) -> Shutdown {
        let mut lifecycle = self.lifecycle.lock();
        match std::mem::replace(&mut *lifecycle, Lifecycle::Stopped) {
            Lifecycle::Running(running) => {
                running.service.shutdown();
                if let Ok(link) = running.link {
                    link.shutdown();
                }
                if let Ok(awake) = running.awake {
                    awake.shutdown();
                }
                if let Ok(translate) = running.translate {
                    translate.shutdown();
                }
                Shutdown::Stopped
            }
            Lifecycle::Idle => Shutdown::NeverStarted,
            Lifecycle::Stopped => Shutdown::AlreadyStopped,
        }
    }
}

/// The answer for an op after shutdown.
fn shut_down() -> CtlError {
    CtlError::not_running("Isthmus has shut down in this process")
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::Ordering;
    use std::sync::mpsc;
    use std::time::Duration;

    use super::*;
    use crate::error::ErrorCode;
    use crate::test_support::{FakeService, host_with};

    /// The service starts once per process: Dart's hot restart calls
    /// `start` again and must get the running service, not a second one.
    #[test]
    fn start_starts_once_and_then_returns_the_running_service() {
        let fake = Arc::new(FakeService::default());
        let (host, starts) = host_with(fake.clone());
        let first = host.start().unwrap();
        let second = host.start().unwrap();
        assert_eq!(starts.load(Ordering::SeqCst), 1);
        assert!(Arc::ptr_eq(&first, &second));
        assert!(host.running().is_ok());
    }

    /// Before a start, the ops have nothing to talk to and say so with the
    /// code the window branches on.
    #[test]
    fn ops_before_start_are_not_running() {
        let (host, starts) = host_with(Arc::new(FakeService::default()));
        let error = host.running().err().unwrap();
        assert_eq!(error.code(), ErrorCode::NotRunning);
        assert_eq!(starts.load(Ordering::SeqCst), 0, "asking never starts it");
    }

    /// A start that fails (an unreadable settings file) leaves the host
    /// idle, so a later start can succeed once the cause is fixed.
    #[test]
    fn a_failed_start_can_be_retried() {
        let fake = Arc::new(FakeService::default());
        fake.fail_start.store(true, Ordering::SeqCst);
        let (host, starts) = host_with(fake.clone());
        assert_eq!(host.start().err().unwrap().code(), ErrorCode::Io);
        assert_eq!(host.running().err().unwrap().code(), ErrorCode::NotRunning);
        fake.fail_start.store(false, Ordering::SeqCst);
        assert!(host.start().is_ok());
        assert_eq!(starts.load(Ordering::SeqCst), 2);
    }

    /// Shutdown puts everything back once, and is final: neither ops nor a
    /// racing `start` bring the service back while the app quits.
    #[test]
    fn shutdown_is_idempotent_and_final() {
        let fake = Arc::new(FakeService::default());
        let (host, starts) = host_with(fake.clone());
        host.start().unwrap();
        assert_eq!(host.shutdown(), Shutdown::Stopped);
        assert_eq!(host.shutdown(), Shutdown::AlreadyStopped);
        assert_eq!(fake.shutdowns.load(Ordering::SeqCst), 1);
        assert_eq!(host.running().err().unwrap().code(), ErrorCode::NotRunning);
        assert_eq!(host.start().err().unwrap().code(), ErrorCode::NotRunning);
        assert_eq!(starts.load(Ordering::SeqCst), 1);
    }

    /// A quit before anything started has nothing to put back, and a
    /// `start` after it does not start the service.
    #[test]
    fn shutdown_before_start_keeps_it_from_starting() {
        let fake = Arc::new(FakeService::default());
        let (host, starts) = host_with(fake.clone());
        assert_eq!(host.shutdown(), Shutdown::NeverStarted);
        assert_eq!(host.start().err().unwrap().code(), ErrorCode::NotRunning);
        assert_eq!(starts.load(Ordering::SeqCst), 0);
        assert_eq!(fake.shutdowns.load(Ordering::SeqCst), 0);
    }

    /// Swift's quit hook may arrive while the `shutdown` op is still putting
    /// things back; it must return only after that finishes, or the process
    /// exits with the keyboard still remapped.
    #[test]
    fn a_second_shutdown_waits_for_the_first_to_finish() {
        let fake = Arc::new(FakeService::default());
        let (entered, shutdown_entered) = mpsc::channel();
        let (release, released) = mpsc::channel::<()>();
        *fake.on_shutdown.lock() = Some(Box::new(move || {
            entered.send(()).unwrap();
            released.recv().unwrap();
        }));
        let (host, _) = host_with(fake.clone());
        host.start().unwrap();

        let first = std::thread::spawn(move || host.shutdown());
        shutdown_entered.recv().unwrap();
        let (done, second_done) = mpsc::channel();
        let second = std::thread::spawn(move || done.send(host.shutdown()).unwrap());
        assert!(
            second_done
                .recv_timeout(Duration::from_millis(100))
                .is_err(),
            "the second shutdown returned while the first was still running"
        );
        release.send(()).unwrap();
        assert_eq!(first.join().unwrap(), Shutdown::Stopped);
        assert_eq!(second_done.recv().unwrap(), Shutdown::AlreadyStopped);
        second.join().unwrap();
        assert_eq!(fake.shutdowns.load(Ordering::SeqCst), 1);
    }
}
