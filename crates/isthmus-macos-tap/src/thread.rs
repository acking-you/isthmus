//! The `isthmus-tap` thread as other threads hold it: starting it, queueing
//! work on its run loop, and stopping it within a bound.

use std::cell::{Cell, RefCell};
use std::panic::{self, AssertUnwindSafe};
use std::ptr;
use std::sync::Arc;
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, SyncSender};
use std::thread::{self, JoinHandle};
use std::time::Duration;

use block2::RcBlock;
use objc2_core_foundation::{CFRetained, CFRunLoop, CFRunLoopMode, CFType, kCFRunLoopCommonModes};
use tracing::{error, warn};

use crate::actions::Actions;
use crate::state::{NOT_STARTED, StateCell};
use crate::tap::TapCore;
use crate::{TapShared, TapStates};

/// The thread's name, as `ps`, Instruments and crash reports show it.
const THREAD_NAME: &str = "isthmus-tap";

/// How long [`TapThread::start`] waits for each step of the first attempt.
/// Creating a tap takes microseconds; the bound only matters if macOS hangs.
const START_TIMEOUT: Duration = Duration::from_secs(2);

/// How long [`TapThread::stop`] waits for the thread to finish.
const STOP_TIMEOUT: Duration = Duration::from_secs(1);

/// The run-loop modes the tap's source and timers are added in, so they keep
/// firing while a menu or a modal loop runs.
pub(crate) fn common_modes() -> Option<&'static CFRunLoopMode> {
    // SAFETY: reading an immutable CoreFoundation constant.
    unsafe { kCFRunLoopCommonModes }
}

/// Raises the calling thread to the interactive QoS class, as LinearMouse's
/// event thread does: every key waits on this thread.
fn set_user_interactive_qos() {
    // SAFETY: changes only the calling thread's QoS class; no pointers.
    let status = unsafe {
        libc::pthread_set_qos_class_self_np(libc::qos_class_t::QOS_CLASS_USER_INTERACTIVE, 0)
    };
    if status != 0 {
        warn!(status, "could not raise the tap thread's QoS class");
    }
}

/// Runs `job`, logging instead of unwinding if it panics: blocks and timers
/// are called from CoreFoundation, and a panic must not unwind into it.
pub(crate) fn guarded(what: &'static str, job: impl FnOnce()) {
    if panic::catch_unwind(AssertUnwindSafe(job)).is_err() {
        error!("{what} panicked; the tap thread carries on");
    }
}

/// The tap thread's run loop, as other threads hold it: only to queue blocks
/// on it and wake it.
struct RemoteRunLoop(CFRetained<CFRunLoop>);

// SAFETY: through this wrapper only `CFRunLoopPerformBlock` and
// `CFRunLoopWakeUp` are called, which CoreFoundation documents as safe from
// any thread, and CF reference counting is atomic.
unsafe impl Send for RemoteRunLoop {}
// SAFETY: as above; no method takes `&mut self`.
unsafe impl Sync for RemoteRunLoop {}

impl RemoteRunLoop {
    /// Queues `job` to run on the tap thread and wakes the thread.
    fn perform(&self, job: impl Fn() + Send + 'static) {
        let block = RcBlock::new(move || guarded("a tap command", &job));
        let mode: Option<&CFType> = common_modes().map(|mode| &**mode);
        // SAFETY: `CFRunLoopPerformBlock` may be called from any thread; the
        // mode is the common-modes constant; CF copies the block, which
        // captures only `Send` data.
        unsafe { self.0.perform_block(mode, Some(&block)) };
        self.0.wake_up();
    }
}

/// What the tap thread tells [`TapThread::start`].
enum Ready {
    /// The run loop exists; commands can be queued.
    RunLoop(RemoteRunLoop),
    /// The first install attempt has finished.
    Attempted,
}

/// The thread itself, for [`TapThread::stop`].
struct Worker {
    join: JoinHandle<()>,
    /// Signalled when the thread is about to exit, so the join is bounded.
    done: Receiver<()>,
}

/// The running tap thread. Dropping it without [`TapThread::stop`] leaks
/// nothing but leaves the thread running until the process exits.
pub struct TapThread {
    run_loop: Option<RemoteRunLoop>,
    states: Arc<StateCell>,
    worker: Option<Worker>,
}

impl TapThread {
    /// Starts the `isthmus-tap` thread and tries to install the tap: the
    /// keyboard-and-mouse mask first, the mouse-only mask when macOS refuses
    /// keyboard events (no Accessibility). Returns once the first attempt
    /// has finished, so [`TapThread::states`] is meaningful at once.
    pub fn start(shared: Arc<TapShared>) -> TapThread {
        let states = Arc::new(StateCell::new(NOT_STARTED));
        let (ready, ready_inbox) = mpsc::sync_channel(2);
        let (done, done_inbox) = mpsc::sync_channel(1);
        let thread_states = Arc::clone(&states);
        let spawned = thread::Builder::new()
            .name(THREAD_NAME.to_owned())
            .spawn(move || thread_main(shared, thread_states, &ready, &done));
        let join = match spawned {
            Ok(join) => join,
            Err(source) => {
                error!(error = %source, "could not start the tap thread");
                return TapThread {
                    run_loop: None,
                    states,
                    worker: None,
                };
            }
        };
        let run_loop = match ready_inbox.recv_timeout(START_TIMEOUT) {
            Ok(Ready::RunLoop(run_loop)) => Some(run_loop),
            Ok(Ready::Attempted) | Err(_) => {
                error!("the tap thread did not come up");
                None
            }
        };
        if run_loop.is_some() {
            match ready_inbox.recv_timeout(START_TIMEOUT) {
                Ok(Ready::Attempted) => {}
                Ok(Ready::RunLoop(_)) | Err(_) => {
                    warn!("the first tap attempt is still running; states follow later");
                }
            }
        }
        TapThread {
            run_loop,
            states,
            worker: Some(Worker {
                join,
                done: done_inbox,
            }),
        }
    }

    /// The two parts' states as the tap thread last recorded them. Never
    /// `Off`: whether a part is wanted is the service's call, from the
    /// settings. Lock-free, so any thread may ask at any time.
    pub fn states(&self) -> TapStates {
        self.states.load()
    }

    /// Tries again to install whatever is missing (after Accessibility was
    /// granted). Cheap when nothing is missing.
    pub fn retry(&self) {
        if let Some(run_loop) = &self.run_loop {
            run_loop.perform(|| {
                with_core(TapCore::retry);
            });
        }
    }

    /// Releases whatever synthetic keys are held, disables and invalidates
    /// the tap, stops the run loop and joins the thread. Bounded.
    pub fn stop(self) {
        let TapThread {
            run_loop,
            states: _,
            worker,
        } = self;
        if let Some(run_loop) = &run_loop {
            run_loop.perform(|| {
                with_core(TapCore::shutdown);
            });
        }
        let Some(Worker { join, done }) = worker else {
            return;
        };
        match done.recv_timeout(STOP_TIMEOUT) {
            Ok(()) | Err(RecvTimeoutError::Disconnected) => {
                if join.join().is_err() {
                    error!("the tap thread panicked");
                }
            }
            Err(RecvTimeoutError::Timeout) => {
                warn!("the tap thread did not stop in time; leaving it to the process exit");
            }
        }
    }

    /// Secure Event Input started or ended: release synthetic keys and end
    /// any switcher session, since key events stop arriving meanwhile.
    pub fn secure_input_changed(&self, on: bool) {
        if let Some(run_loop) = &self.run_loop {
            run_loop.perform(move || {
                with_core(|core| core.secure_input_changed(on));
            });
        }
    }
}

/// The tap core as the callback, timers and blocks reach it.
pub(crate) type CoreCell = RefCell<TapCore>;

thread_local! {
    /// The tap thread's core, for timers and queued blocks; null elsewhere
    /// and after the core is freed.
    static CORE: Cell<*const CoreCell> = const { Cell::new(ptr::null()) };
}

/// Runs `job` on this thread's core. `None` off the tap thread, after
/// shutdown, or if the core is already borrowed (which a single-threaded run
/// loop never does, so failing quietly is safe).
pub(crate) fn with_core<R>(job: impl FnOnce(&mut TapCore) -> R) -> Option<R> {
    let core = CORE.with(Cell::get);
    // SAFETY: `CORE` is null or the core `thread_main` leaked on this very
    // thread, and it is reset to null before that core is freed.
    let cell = unsafe { core.as_ref() }?;
    let mut core = cell.try_borrow_mut().ok()?;
    Some(job(&mut core))
}

/// The tap thread's body: owns the core from creation to free.
fn thread_main(
    shared: Arc<TapShared>,
    states: Arc<StateCell>,
    ready: &SyncSender<Ready>,
    done: &SyncSender<()>,
) {
    set_user_interactive_qos();
    let Some(run_loop) = CFRunLoop::current() else {
        error!("the tap thread has no run loop");
        return;
    };
    let actions = match Actions::start() {
        Ok(actions) => Some(actions),
        Err(source) => {
            error!(error = %source, "no actions worker: Win+E and app launches do nothing");
            None
        }
    };
    let core = Box::into_raw(Box::new(RefCell::new(TapCore::new(
        shared,
        states,
        run_loop.clone(),
        actions,
    ))));
    CORE.with(|slot| slot.set(core));
    with_core(|this| {
        this.user_info = core.cast();
        this.add_timers();
    });
    if ready.send(Ready::RunLoop(RemoteRunLoop(run_loop))).is_err() {
        // `TapThread::start` gave up waiting and dropped its end, so nobody
        // holds this run loop and nothing could ever stop a tap installed
        // now. Leave without installing one.
        warn!("the tap thread came up after its starter gave up; not installing a tap");
        with_core(TapCore::dismantle);
        CORE.with(|slot| slot.set(ptr::null()));
        // SAFETY: no tap was installed and the run loop never ran, so no
        // callback, timer or block can reach the core; `CORE` is reset and
        // this is the only owner left.
        drop(unsafe { Box::from_raw(core) });
        let _ = done.send(());
        return;
    }
    with_core(TapCore::install_first);
    // Tell the caller before `on_state`, which may wait on a lock the caller
    // holds while it waits here.
    let _ = ready.send(Ready::Attempted);
    with_core(TapCore::announce);
    // Returns when `TapCore::shutdown` stops the loop: the health timer is
    // always installed, so the loop never runs dry.
    CFRunLoop::run();
    with_core(TapCore::dismantle);
    CORE.with(|slot| slot.set(ptr::null()));
    // SAFETY: the tap is invalidated and the run loop has stopped, so no
    // callback, timer or block can reach the core any more; `CORE` is reset
    // and this is the only owner left.
    drop(unsafe { Box::from_raw(core) });
    let _ = done.send(());
}
