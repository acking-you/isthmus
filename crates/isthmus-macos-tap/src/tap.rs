//! Everything the tap thread owns: the installed tap, the engines, the
//! timers, and keeping the tap alive within its restart budget. What each
//! event becomes is in `handle`.

mod handle;

use std::ffi::c_void;
use std::panic::{self, AssertUnwindSafe};
use std::ptr::{self, NonNull};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use block2::RcBlock;
use isthmus_input_engine::drag_scroll;
use isthmus_input_engine::keyboard::KeyboardEngine;
use isthmus_input_engine::mouse::MouseEngine;
use isthmus_input_status::TapState;
use objc2_application_services::AXIsProcessTrusted;
use objc2_core_foundation::{
    CFAbsoluteTimeGetCurrent, CFMachPort, CFRetained, CFRunLoop, CFRunLoopSource, CFRunLoopTimer,
};
use objc2_core_graphics::{
    CGEvent, CGEventSource, CGEventTapLocation, CGEventTapOptions, CGEventTapPlacement,
    CGEventTapProxy, CGEventType,
};
use tracing::{error, info, warn};

use crate::actions::Actions;
use crate::event::{monotonic_ns, physical_alt_down};
use crate::state::{NOT_STARTED, RestartBudget, StateCell, TapMask, installed_states, with_parts};
use crate::synth;
use crate::thread::{CoreCell, common_modes, guarded, with_core};
use crate::{TapShared, TapStates};

/// How often the Alt+Tab watchdog looks at the physical Alt key while a
/// switcher session is open, in seconds.
const TICK_SECONDS: f64 = 0.15;

/// How often the health check looks at the tap, in seconds.
const HEALTH_SECONDS: f64 = 1.0;

/// A fire date offset that means "not scheduled" for a repeating
/// `CFRunLoopTimer` (about 31 years).
const IDLE_SECONDS: f64 = 1.0e9;

/// Whether Accessibility reads as granted. Only a hint (it is cached and can
/// be stale on macOS 27), used to tell "needs permission" from "failed".
fn ax_trusted() -> bool {
    // SAFETY: takes no arguments and only reads this process's trust state.
    unsafe { AXIsProcessTrusted() }
}

/// The callback's proxy, valid only while that callback runs.
#[derive(Clone, Copy)]
struct Proxy(CGEventTapProxy);

impl Proxy {
    /// Wraps the proxy the window server passed to the running callback.
    ///
    /// # Safety
    ///
    /// `proxy` must be the one passed to the callback that is running now,
    /// and the value must not be kept past that callback's return.
    unsafe fn new(proxy: CGEventTapProxy) -> Proxy {
        Proxy(proxy)
    }

    /// Posts `event` so it enters just before the event the callback
    /// returns; this tap does not see it again.
    fn post(self, event: &CGEvent) {
        // SAFETY: by `Proxy::new`'s contract the proxy belongs to the
        // callback that is still running.
        unsafe { CGEvent::tap_post_event(self.0, Some(event)) };
    }
}

/// What the callback answers for an event.
enum Answer {
    Pass,
    Drop,
    /// A new event, handed to the window server, which releases it.
    Replace(CFRetained<CGEvent>),
}

/// Set once a panic in the callback has been logged.
static CALLBACK_PANICKED: AtomicBool = AtomicBool::new(false);

/// The tap's callback.
///
/// # Safety
///
/// `user_info` must be the `CoreCell` that `thread_main` leaked for this
/// thread, and the callback must run on that thread's run loop: the tap's
/// source is only ever added there, and the core outlives the tap.
unsafe extern "C-unwind" fn tap_callback(
    proxy: CGEventTapProxy,
    ty: CGEventType,
    event: NonNull<CGEvent>,
    user_info: *mut c_void,
) -> *mut CGEvent {
    let answered = panic::catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: the caller's contract; the cell is alive and only this
        // thread touches it.
        let Some(cell) = (unsafe { user_info.cast::<CoreCell>().as_ref() }) else {
            return Answer::Pass;
        };
        let Ok(mut core) = cell.try_borrow_mut() else {
            return Answer::Pass;
        };
        // SAFETY: this is the proxy of the running callback, and `Proxy` is
        // not stored past it.
        let proxy = unsafe { Proxy::new(proxy) };
        core.handle(proxy, ty, event)
    }));
    match answered {
        Ok(Answer::Pass) => event.as_ptr(),
        Ok(Answer::Drop) => ptr::null_mut(),
        Ok(Answer::Replace(replacement)) => CFRetained::into_raw(replacement).as_ptr(),
        Err(_) => {
            if !CALLBACK_PANICKED.swap(true, Ordering::Relaxed) {
                error!("the event tap callback panicked; events pass unchanged");
            }
            event.as_ptr()
        }
    }
}

/// An installed tap.
struct Installed {
    port: CFRetained<CFMachPort>,
    source: CFRetained<CFRunLoopSource>,
    mask: TapMask,
}

impl Installed {
    /// Whether the window server still delivers to it.
    fn is_healthy(&self) -> bool {
        self.port.is_valid() && CGEvent::tap_is_enabled(&self.port)
    }
}

/// Everything the tap thread owns. Lives only on the tap thread.
pub(crate) struct TapCore {
    shared: Arc<TapShared>,
    /// Where [`TapThread::states`] reads the states.
    state_cell: Arc<StateCell>,
    /// The states last reported.
    states: TapStates,
    keyboard: KeyboardEngine,
    mouse: MouseEngine,
    run_loop: CFRetained<CFRunLoop>,
    /// This core's own address, which every tap is created with.
    pub(crate) user_info: *mut c_void,
    installed: Option<Installed>,
    /// The mask that last installed, so the health check re-creates a tap
    /// that died without probing for one that never worked.
    last_mask: Option<TapMask>,
    restarts: RestartBudget,
    /// The switcher watchdog: idle until the keyboard engine needs ticks.
    tick_timer: Option<CFRetained<CFRunLoopTimer>>,
    tick_armed: bool,
    /// The middle-button drag scroll: idle until a middle press is held,
    /// then sixty times a second.
    drag_timer: Option<CFRetained<CFRunLoopTimer>>,
    drag_armed: bool,
    health_timer: Option<CFRetained<CFRunLoopTimer>>,
    /// The source synthetic keys are created from.
    source: Option<CFRetained<CGEventSource>>,
    actions: Option<Actions>,
    /// Whether the last key event found the keyboard section on, so held
    /// synthetic keys are released when it is switched off.
    keyboard_on: bool,
    /// Set by [`TapCore::dismantle`]; nothing is installed after it.
    stopped: bool,
}

impl TapCore {
    /// A core with nothing installed yet.
    pub(crate) fn new(
        shared: Arc<TapShared>,
        state_cell: Arc<StateCell>,
        run_loop: CFRetained<CFRunLoop>,
        actions: Option<Actions>,
    ) -> TapCore {
        TapCore {
            shared,
            state_cell,
            states: NOT_STARTED,
            keyboard: KeyboardEngine::new(),
            mouse: MouseEngine::new(),
            run_loop,
            user_info: ptr::null_mut(),
            installed: None,
            last_mask: None,
            restarts: RestartBudget::default(),
            tick_timer: None,
            tick_armed: false,
            drag_timer: None,
            drag_armed: false,
            health_timer: None,
            source: synth::event_source(),
            actions,
            keyboard_on: false,
            stopped: false,
        }
    }

    /// Creates the watchdog (idle) and the health timer on this run loop.
    pub(crate) fn add_timers(&mut self) {
        let now = CFAbsoluteTimeGetCurrent();
        let tick = RcBlock::new(|_: *mut CFRunLoopTimer| {
            guarded("the switcher watchdog", || {
                with_core(TapCore::on_tick);
            });
        });
        let health = RcBlock::new(|_: *mut CFRunLoopTimer| {
            guarded("the tap health check", || {
                with_core(TapCore::on_health);
            });
        });
        let drag = RcBlock::new(|_: *mut CFRunLoopTimer| {
            guarded("the middle-button drag scroll", || {
                with_core(TapCore::on_drag_tick);
            });
        });
        // SAFETY: the default allocator; CF copies the valid block.
        self.drag_timer = unsafe {
            CFRunLoopTimer::with_handler(
                None,
                now + IDLE_SECONDS,
                drag_scroll::TICK_SECONDS,
                0,
                0,
                Some(&drag),
            )
        };
        // SAFETY: the default allocator; CF copies each valid block.
        self.tick_timer = unsafe {
            CFRunLoopTimer::with_handler(None, now + IDLE_SECONDS, TICK_SECONDS, 0, 0, Some(&tick))
        };
        // SAFETY: as above.
        self.health_timer = unsafe {
            CFRunLoopTimer::with_handler(
                None,
                now + HEALTH_SECONDS,
                HEALTH_SECONDS,
                0,
                0,
                Some(&health),
            )
        };
        if self.health_timer.is_none() {
            error!("could not create the tap health timer");
        }
        for timer in [&self.tick_timer, &self.health_timer, &self.drag_timer]
            .into_iter()
            .flatten()
        {
            self.run_loop.add_timer(Some(timer), common_modes());
        }
    }

    /// The first attempt: stores the states without telling `on_state`,
    /// which [`TapCore::announce`] does once the caller has been released.
    pub(crate) fn install_first(&mut self) {
        let states = self.install(TapMask::Full);
        info!(keyboard = ?states.keyboard, mouse = ?states.mouse, "event tap installed");
        self.states = states;
        self.state_cell.store(states);
    }

    /// Tells the service the first attempt's states.
    pub(crate) fn announce(&mut self) {
        (self.shared.on_state)(self.states);
    }

    /// Records `states` and tells the service, if they changed.
    fn report(&mut self, states: TapStates) {
        if states == self.states {
            return;
        }
        info!(keyboard = ?states.keyboard, mouse = ?states.mouse, "event tap state changed");
        self.states = states;
        self.state_cell.store(states);
        (self.shared.on_state)(states);
    }

    /// Replaces whatever is installed with the widest tap macOS allows, up
    /// to `ceiling`, and returns the resulting states.
    fn install(&mut self, ceiling: TapMask) -> TapStates {
        self.detach();
        let candidates: &[TapMask] = match ceiling {
            TapMask::Full => &[TapMask::Full, TapMask::MouseOnly],
            TapMask::MouseOnly => &[TapMask::MouseOnly],
        };
        let installed = candidates.iter().find_map(|&mask| self.attach(mask));
        let mask = installed.as_ref().map(|installed| installed.mask);
        self.installed = installed;
        if mask.is_some() {
            self.last_mask = mask;
        }
        let ax = mask != Some(TapMask::Full) && ax_trusted();
        installed_states(mask, ax)
    }

    /// Creates a tap with `mask`, adds it to this run loop and enables it.
    fn attach(&self, mask: TapMask) -> Option<Installed> {
        // SAFETY: `tap_callback` has the `CGEventTapCallBack` signature and
        // accepts every event type; `user_info` is this thread's leaked
        // core, which outlives every tap (`dismantle` invalidates them all
        // before the core is freed).
        let port = unsafe {
            CGEvent::tap_create(
                CGEventTapLocation::HIDEventTap,
                CGEventTapPlacement::HeadInsertEventTap,
                CGEventTapOptions::Default,
                mask.bits(),
                Some(tap_callback),
                self.user_info,
            )
        }?;
        let Some(source) = CFMachPort::new_run_loop_source(None, Some(&port), 0) else {
            port.invalidate();
            return None;
        };
        self.run_loop.add_source(Some(&source), common_modes());
        CGEvent::tap_enable(&port, true);
        Some(Installed { port, source, mask })
    }

    /// Disables, removes and invalidates the installed tap. Invalidation is
    /// what makes the window server forget it: CoreGraphics keeps its own
    /// reference, and a forgotten zombie tap slows input system-wide.
    fn detach(&mut self) {
        let Some(Installed {
            port,
            source,
            mask: _,
        }) = self.installed.take()
        else {
            return;
        };
        CGEvent::tap_enable(&port, false);
        self.run_loop.remove_source(Some(&source), common_modes());
        port.invalidate();
    }

    /// Starts the drag-scroll ticks when a middle press is held.
    fn arm_drag(&mut self) {
        if self.drag_armed {
            return;
        }
        if let Some(timer) = &self.drag_timer {
            timer.set_next_fire_date(CFAbsoluteTimeGetCurrent() + drag_scroll::TICK_SECONDS);
            self.drag_armed = true;
        }
    }

    /// Parks the drag-scroll ticks until the next middle press.
    fn disarm_drag(&mut self) {
        if !self.drag_armed {
            return;
        }
        if let Some(timer) = &self.drag_timer {
            timer.set_next_fire_date(CFAbsoluteTimeGetCurrent() + IDLE_SECONDS);
        }
        self.drag_armed = false;
    }

    /// macOS disabled the tap. Everything Isthmus holds is released (the
    /// releases of held keys may have been lost), then the tap is turned
    /// back on while the restart budget lasts.
    fn on_disabled(&mut self, ty: CGEventType) {
        let cause = if ty == CGEventType::TapDisabledByTimeout {
            "timeout"
        } else {
            "user input"
        };
        self.release_held();
        let Some(installed) = &self.installed else {
            return;
        };
        let mask = installed.mask;
        if self.restarts.try_take(monotonic_ns()) {
            CGEvent::tap_enable(&installed.port, true);
            warn!(cause, "macOS disabled the event tap; re-enabled it");
            let states = with_parts(mask, self.states, TapState::Running);
            self.report(states);
        } else {
            warn!(
                cause,
                "macOS keeps disabling the event tap; leaving it off for now"
            );
            let states = with_parts(mask, self.states, TapState::Failed);
            self.report(states);
        }
    }

    /// The switcher watchdog's tick.
    fn on_tick(&mut self) {
        if self.stopped {
            return;
        }
        if !self.keyboard.needs_ticks() {
            self.disarm_tick();
            return;
        }
        // Switched off mid-session: no key may arrive to notice, so the
        // watchdog releases what the session holds.
        if !self.shared.snapshot().keyboard {
            self.keyboard_switched_off();
            return;
        }
        let releases = self.keyboard.tick(monotonic_ns(), physical_alt_down());
        self.post_outside(&releases);
        if !self.keyboard.needs_ticks() {
            self.disarm_tick();
        }
    }

    /// The health check: re-creates a tap whose port died or that stays
    /// disabled, within the restart budget.
    fn on_health(&mut self) {
        if self.stopped {
            return;
        }
        let ceiling = match &self.installed {
            Some(installed) if installed.is_healthy() => return,
            Some(installed) => installed.mask,
            // Nothing installed: try again once the AX trust cache says
            // Accessibility is granted, which happens the moment the user
            // turns Isthmus on in System Settings. Never without that check,
            // since creating a tap can raise the system prompt on macOS 27.
            None if ax_trusted() => self.last_mask.unwrap_or(TapMask::Full),
            None => return,
        };
        if !self.restarts.try_take(monotonic_ns()) {
            if let Some(installed) = &self.installed {
                let states = with_parts(installed.mask, self.states, TapState::Failed);
                self.report(states);
            }
            return;
        }
        warn!("the event tap stopped working; re-creating it");
        self.release_held();
        let states = self.install(ceiling);
        self.report(states);
    }

    /// Installs whatever is missing. A healthy full tap is left alone.
    pub(crate) fn retry(&mut self) {
        if self.stopped {
            return;
        }
        let complete = self
            .installed
            .as_ref()
            .is_some_and(|installed| installed.mask == TapMask::Full && installed.is_healthy());
        if complete {
            return;
        }
        self.release_held();
        let states = self.install(TapMask::Full);
        self.report(states);
    }

    /// Secure Input toggled: key events stop (or start) arriving, so
    /// whatever was held is released and the switcher session ends.
    pub(crate) fn secure_input_changed(&mut self, on: bool) {
        info!(on, "Secure Input changed; releasing synthetic keys");
        self.release_held();
    }

    /// The keyboard section was switched off: release what it held.
    fn keyboard_switched_off(&mut self) {
        if self.keyboard_on {
            self.keyboard_on = false;
            self.release_held();
        }
    }

    /// Stops everything and then the run loop.
    pub(crate) fn shutdown(&mut self) {
        self.dismantle();
        self.run_loop.stop();
    }

    /// Releases held keys, removes the tap and the timers. Idempotent.
    pub(crate) fn dismantle(&mut self) {
        if self.stopped {
            return;
        }
        self.stopped = true;
        self.release_held();
        self.detach();
        for timer in [
            self.tick_timer.take(),
            self.health_timer.take(),
            self.drag_timer.take(),
        ]
        .into_iter()
        .flatten()
        {
            timer.invalidate();
        }
    }

    /// Ends every engine session and posts the releases.
    fn release_held(&mut self) {
        let releases = self.keyboard.release_all();
        self.post_outside(&releases);
        self.disarm_tick();
        self.mouse.cancel_drag();
        self.disarm_drag();
    }

    /// Starts the watchdog when the engine opens a session.
    fn sync_tick(&mut self) {
        if self.tick_armed || !self.keyboard.needs_ticks() {
            return;
        }
        if let Some(timer) = &self.tick_timer {
            timer.set_next_fire_date(CFAbsoluteTimeGetCurrent() + TICK_SECONDS);
            self.tick_armed = true;
        }
    }

    /// Parks the watchdog until the next session.
    fn disarm_tick(&mut self) {
        if !self.tick_armed {
            return;
        }
        if let Some(timer) = &self.tick_timer {
            timer.set_next_fire_date(CFAbsoluteTimeGetCurrent() + IDLE_SECONDS);
        }
        self.tick_armed = false;
    }
}
