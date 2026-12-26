//! The macOS shell: the threads and what moves between them.
//!
//! The coordinator thread (`isthmus-utility`) receives the HID thread's
//! summaries and the tap's states, polls Accessibility, Secure Event Input
//! and the system hotkeys, and is the only place tap retries are decided.
//! Everything else here swaps values under the service's lock or queues a
//! message.

use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::sync::{Arc, OnceLock, Weak};
use std::time::{Duration, Instant};

use parking_lot::{Mutex, RwLock};
use tracing::{info, warn};

use isthmus_input_hid_plan::{Desired, HidSummary, JournalStore, with_keyboard_unmapped};
use isthmus_macos_hid::{AFTER_WAKE, HidStart, HidThread};
use isthmus_macos_prefs::{display, hotkeys, input_sources};
use isthmus_macos_session::permissions::{self, RawAccess, RetryStage, TapAction};
use isthmus_macos_session::workspace::{self, Observers, WorkspaceEvent};
use isthmus_macos_session::{login, secure};
use isthmus_macos_tap::{TapShared, TapStates, TapThread};

use super::Shared;
use crate::context::{AppClass, AppProfile};
use crate::engine::{TapSnapshot, build_snapshot};
use crate::error::Error;
use crate::hidmap;
use crate::journal::JournalStart;
use crate::state::{State, classified};
use crate::status::{Change, LoginItem, PermissionState, TapState};

/// How long start waits for the HID thread's first reconcile.
const HID_START: Duration = Duration::from_secs(3);
/// How long a restore waits for the HID thread.
const RESTORE: Duration = Duration::from_millis(1200);
/// How long shutdown waits for a thread to finish.
const JOIN: Duration = Duration::from_millis(300);
/// Secure Event Input has no notification; once a second is prompt
/// enough for a badge and to reset the tap's held keys.
const SECURE_POLL: Duration = Duration::from_secs(1);
/// Accessibility is read from tccd (blocking IPC) this often.
const PERMISSION_POLL: Duration = Duration::from_secs(2);
/// How often Accessibility is read while the keyboard tap waits for it.
const GRANT_POLL: Duration = Duration::from_millis(500);
/// How often the utility loop checks tccd's change notification while
/// the keyboard tap waits for Accessibility.
const GRANT_WATCH: Duration = Duration::from_millis(250);
/// The least time between two retries of a refused tap.
const RETRY_SPACING: Duration = Duration::from_secs(1);
/// The user rebinds system hotkeys rarely; a minute is soon enough.
const HOTKEY_RELOAD: Duration = Duration::from_secs(60);
/// The coordinator thread's name, also how shutdown knows it runs there.
const COORDINATOR: &str = "isthmus-utility";

/// What reaches the coordinator from other threads.
pub(super) enum Coord {
    /// The HID thread's new summary.
    Hid(Box<HidSummary>),
    /// The taps' new states, from the tap thread.
    Taps(TapStates),
    /// Read Accessibility now rather than at the next poll.
    CheckPermission,
    /// Shutdown.
    Stop,
}

/// The threads of a running service.
pub(super) struct Runtime {
    /// What the tap reads; shared with the tap thread.
    tap_shared: Arc<TapShared>,
    /// The tap thread, while a tap is wanted.
    tap: Mutex<Option<TapThread>>,
    /// The HID thread, once started.
    hid: OnceLock<HidThread>,
    /// Taken at shutdown to tell the coordinator to stop.
    coordinator: Mutex<Option<Sender<Coord>>>,
    /// The coordinator's end, until it is spawned.
    inbox: Mutex<Option<Receiver<Coord>>>,
    /// Disconnects when the coordinator has finished.
    coordinator_exited: Mutex<Option<Receiver<()>>>,
    /// The workspace observers, once installed.
    observers: OnceLock<Observers>,
    /// Accessibility went away under a running tap, which was stopped;
    /// it comes back only once access is granted again.
    tap_held: AtomicBool,
    /// A grant has been followed by a tap retry.
    tap_retried: AtomicBool,
}

impl Runtime {
    /// The channels and the tap's shared state; no thread yet. The
    /// tap's state callback only queues a message: it runs on the tap
    /// thread, which must never wait. So the queue is unbounded; it holds
    /// changes of state and the HID thread's debounced summaries, which the
    /// coordinator takes as they come.
    pub(super) fn new() -> Runtime {
        let (sender, inbox) = mpsc::channel();
        let to_coordinator = sender.clone();
        let tap_shared = Arc::new(TapShared {
            snapshot: RwLock::new(Arc::new(TapSnapshot::default())),
            on_state: Box::new(move |states| {
                let _ = to_coordinator.send(Coord::Taps(states));
            }),
        });
        Runtime {
            tap_shared,
            tap: Mutex::new(None),
            hid: OnceLock::new(),
            coordinator: Mutex::new(Some(sender)),
            inbox: Mutex::new(Some(inbox)),
            coordinator_exited: Mutex::new(None),
            observers: OnceLock::new(),
            tap_held: AtomicBool::new(false),
            tap_retried: AtomicBool::new(false),
        }
    }
}

/// Starts the threads of a service that owns the machine.
pub(super) fn launch(shared: &Arc<Shared>, dir: &Path) {
    let runtime = &shared.runtime;
    let initial_access = permissions::probe();
    {
        let mut state = shared.state.lock();
        state.permission = permissions::assess(None, initial_access);
        state.secure_input = secure::enabled();
        state.hotkeys = hotkeys::load();
        state.input_method = input_sources::has_input_method();
    }
    spawn_coordinator(shared, initial_access);
    shared.ensure_tap();
    shared.refresh();

    let journal_path = isthmus_core::paths::journal_file(dir);
    let journal = crate::journal::load_journal(&journal_path);
    let boot = isthmus_core::boot::boot_session_id();
    let recover = match crate::journal::journal_start(&journal, boot.as_deref()) {
        JournalStart::Fresh => false,
        JournalStart::Recover => true,
        JournalStart::Discard => {
            crate::journal::discard_journal(&journal_path);
            false
        }
    };
    let journal = if recover {
        journal
    } else {
        crate::journal::Journal::default()
    };
    let to_coordinator = runtime.coordinator.lock().clone();
    let start = HidStart {
        journal: JournalStore::new(journal_path, journal, boot.unwrap_or_default()),
        recover,
        desired: shared.desired(&shared.state.lock()),
        on_summary: Box::new(move |summary| {
            if let Some(sender) = &to_coordinator {
                let _ = sender.send(Coord::Hid(Box::new(summary)));
            }
        }),
    };
    if let Some((hid, first)) = HidThread::start(start, HID_START) {
        // Every summary also reaches the coordinator, in order; fill in
        // the first only if none has arrived, never over a newer one.
        let mut state = shared.state.lock();
        if state.hid == HidSummary::default() {
            state.hid = first;
        }
        drop(state);
        let _ = runtime.hid.set(hid);
    }
    shared.refresh();

    let weak = Arc::downgrade(shared);
    let observers = Observers::install(Arc::new(move |event| {
        if let Some(shared) = weak.upgrade() {
            shared.on_workspace(event);
        }
    }));
    let _ = runtime.observers.set(observers);
}

/// Starts the coordinator, which holds only a weak reference: the
/// service ends when its last handle is dropped, not when this thread
/// does.
fn spawn_coordinator(shared: &Arc<Shared>, initial: RawAccess) {
    let runtime = &shared.runtime;
    let Some(inbox) = runtime.inbox.lock().take() else {
        return;
    };
    let (exited_tx, exited_rx) = mpsc::channel::<()>();
    *runtime.coordinator_exited.lock() = Some(exited_rx);
    let weak = Arc::downgrade(shared);
    let spawned = std::thread::Builder::new()
        .name(COORDINATOR.into())
        .spawn(move || {
            coordinate(&weak, &inbox, initial);
            drop(exited_tx);
        });
    if let Err(error) = spawned {
        warn!(
            ?error,
            "could not start the utility thread; permissions and Secure Input are not watched"
        );
    }
}

/// The coordinator's loop: messages as they come, polls when due.
fn coordinate(shared: &Weak<Shared>, inbox: &Receiver<Coord>, initial: RawAccess) {
    let mut access = initial;
    // tccd posts after every permission write: a grant is seen within a
    // turn of this loop instead of at the next poll.
    let tcc = permissions::TccWatch::new();
    if tcc.is_none() {
        warn!("could not watch tccd's changes; a grant is seen at the next poll");
    }
    let mut last_retry: Option<Instant> = None;
    let now = Instant::now();
    let (mut next_secure, mut next_permission, mut next_hotkeys) = (
        now + SECURE_POLL,
        now + PERMISSION_POLL,
        now + HOTKEY_RELOAD,
    );
    loop {
        // While the keyboard tap waits for Accessibility, turn often so
        // the grant takes effect the moment it is given.
        let awaiting = shared
            .upgrade()
            .is_some_and(|shared| shared.awaiting_grant());
        let mut wake = next_secure.min(next_permission).min(next_hotkeys);
        if awaiting {
            wake = wake.min(Instant::now() + GRANT_WATCH);
        }
        let message = inbox.recv_timeout(wake.saturating_duration_since(Instant::now()));
        let Some(shared) = shared.upgrade() else {
            return;
        };
        match message {
            Ok(Coord::Hid(summary)) => shared.on_hid_summary(*summary),
            // A tap thread that was stopped may still report its last
            // attempt; with no thread running, the state is already
            // decided (Off, or held after a revocation) and must stay.
            Ok(Coord::Taps(states)) => {
                let running = shared.runtime.tap.lock().is_some();
                if running {
                    shared.set_taps(states);
                }
            }
            Ok(Coord::CheckPermission) => next_permission = Instant::now(),
            Ok(Coord::Stop) | Err(RecvTimeoutError::Disconnected) => return,
            Err(RecvTimeoutError::Timeout) => {}
        }
        if tcc.as_ref().is_some_and(permissions::TccWatch::changed) {
            next_permission = Instant::now();
        }
        if shared.shut_down.load(Ordering::Acquire) {
            return;
        }
        let now = Instant::now();
        if now >= next_secure {
            shared.poll_secure_input();
            shared.expire_layout_probe();
            next_secure = now + SECURE_POLL;
        }
        if now >= next_permission {
            access = shared.poll_permission(access, &mut last_retry);
            next_permission = now
                + if shared.awaiting_grant() {
                    GRANT_POLL
                } else {
                    PERMISSION_POLL
                };
        }
        if now >= next_hotkeys {
            shared.reload_hotkeys();
            next_hotkeys = now + HOTKEY_RELOAD;
        }
    }
}

impl Shared {
    /// What the HID side should make true now.
    fn desired(&self, state: &State) -> Desired {
        let settings = match &state.layout_probe {
            Some((id, _)) => with_keyboard_unmapped(state.settings.clone(), id),
            None => state.settings.clone(),
        };
        Desired {
            active: state.active(self.owner),
            settings,
            hid_profile: state.hid_profile,
            display_scale: display::main_display_scale(),
        }
    }

    /// Recomputes the HID profile, sends the HID thread what it should
    /// make true and the tap its snapshot. Everything here is a value
    /// swap or a queued message, so it runs under the lock: two
    /// refreshes can never publish out of order.
    pub(super) fn refresh(&self) {
        let mut state = self.state.lock();
        let class = state
            .front
            .as_ref()
            .map_or(AppClass::Standard, |f| f.profile.class);
        state.hid_profile = hidmap::profile_for(class, state.keyboard_tap == TapState::Running);
        let active = state.active(self.owner);
        let app = state
            .front
            .as_ref()
            .map_or_else(AppProfile::default, |f| f.profile);
        let snapshot = build_snapshot(
            active,
            &state.settings,
            app,
            state.hid_profile,
            state.hotkeys,
            state.input_method,
            &state.hid.devices,
        );
        if let Some(hid) = self.runtime.hid.get() {
            hid.set_desired(self.desired(&state));
        }
        self.runtime.tap_shared.publish(snapshot);
    }

    /// Starts the tap thread when it is wanted and stops it when not:
    /// "off" removes the event tap rather than leaving it to pass
    /// everything through.
    fn ensure_tap(&self) {
        let wanted = {
            let state = self.state.lock();
            state.active(self.owner)
                && (state.settings.keyboard.enabled || state.settings.mouse.enabled)
                && !self.runtime.tap_held.load(Ordering::Acquire)
        };
        let mut slot = self.runtime.tap.lock();
        match (wanted, slot.is_some()) {
            (true, false) => {
                let thread = TapThread::start(Arc::clone(&self.runtime.tap_shared));
                let states = thread.states();
                *slot = Some(thread);
                drop(slot);
                self.set_taps(states);
            }
            (false, true) => {
                if let Some(thread) = slot.take() {
                    drop(slot);
                    thread.stop();
                }
                self.set_taps(TapStates {
                    keyboard: TapState::Off,
                    mouse: TapState::Off,
                });
            }
            (true, true) | (false, false) => {}
        }
    }

    /// Records the taps' states; a keyboard tap starting or stopping
    /// changes which mapping the keyboards may have.
    fn set_taps(&self, states: TapStates) {
        let profile_matters = {
            let mut state = self.state.lock();
            let was = state.keyboard_tap == TapState::Running;
            let mut changed =
                state.keyboard_tap != states.keyboard || state.mouse_tap != states.mouse;
            state.keyboard_tap = states.keyboard;
            state.mouse_tap = states.mouse;
            // A running keyboard tap is the grant reaching this process:
            // no relaunch is needed, and the next permission poll that
            // would say so is up to two seconds away.
            if states.keyboard == TapState::Running && std::mem::take(&mut state.relaunch_needed) {
                changed = true;
            }
            if !changed {
                return;
            }
            was != (states.keyboard == TapState::Running)
        };
        if profile_matters {
            self.refresh();
        }
        self.emit(&[Change::Status]);
    }

    /// After a settings change: tap on or off, then everything else.
    pub(super) fn apply(&self) {
        self.ensure_tap();
        self.refresh();
    }

    /// Switched off: the tap goes, and the HID side puts everything
    /// back before this returns (or the wait runs out).
    pub(super) fn restore_system(&self) {
        self.ensure_tap();
        self.refresh();
        if let Some(hid) = self.runtime.hid.get()
            && hid.restore_all(RESTORE).is_none()
        {
            warn!("the HID thread did not finish restoring in time");
        }
    }

    /// A new HID summary: new devices change the tap's per-mouse
    /// profiles.
    fn on_hid_summary(&self, summary: HidSummary) {
        let devices_changed = {
            let mut state = self.state.lock();
            let changed =
                state.hid.devices != summary.devices || state.hid.applied != summary.applied;
            state.hid = summary;
            changed
        };
        if devices_changed {
            self.refresh();
            self.emit(&[Change::Devices, Change::Status]);
        } else {
            self.emit(&[Change::Status]);
        }
    }

    /// An event from the main thread's observers. Quick: it only swaps
    /// values and queues messages.
    fn on_workspace(&self, event: WorkspaceEvent) {
        if self.shut_down.load(Ordering::Acquire) {
            return;
        }
        match event {
            WorkspaceEvent::Activated(app) => {
                {
                    let mut state = self.state.lock();
                    let same = state
                        .front
                        .as_ref()
                        .is_some_and(|f| f.pid == app.pid && f.bundle_id == app.bundle_id);
                    if same {
                        return;
                    }
                    state.front = Some(classified(
                        app.bundle_id,
                        app.name,
                        app.pid,
                        &state.settings,
                    ));
                }
                self.refresh();
                self.emit(&[Change::FrontApp, Change::Status]);
            }
            WorkspaceEvent::DidWake => {
                if let Some(hid) = self.runtime.hid.get() {
                    hid.reconcile_after(AFTER_WAKE);
                }
            }
            WorkspaceEvent::SessionResigned | WorkspaceEvent::SessionActivated => {
                let active = event == WorkspaceEvent::SessionActivated;
                self.state.lock().session_active = active;
                self.refresh();
                self.emit(&[Change::Status]);
            }
        }
    }

    /// Follows Secure Event Input: the tap releases its held keys when
    /// it starts or ends, since key events stop arriving meanwhile.
    fn poll_secure_input(&self) {
        let on = secure::enabled();
        let changed = {
            let mut state = self.state.lock();
            std::mem::replace(&mut state.secure_input, on) != on
        };
        if changed {
            if let Some(tap) = self.runtime.tap.lock().as_ref() {
                tap.secure_input_changed(on);
            }
            self.emit(&[Change::Status]);
        }
    }

    /// Asks the tap thread to install whatever is missing, or starts one
    /// when there is none. Returns whether the retry was only queued (its
    /// outcome reaches the state later, as a `Coord::Taps`).
    fn retry_tap(&self) -> bool {
        self.runtime.tap_held.store(false, Ordering::Release);
        let existing = self.runtime.tap.lock().as_ref().map(|tap| {
            tap.retry();
            tap.states()
        });
        let queued = match existing {
            Some(states) => {
                self.set_taps(states);
                true
            }
            None => {
                self.ensure_tap();
                false
            }
        };
        self.runtime.tap_retried.store(true, Ordering::Release);
        queued
    }

    /// Whether the keyboard tap is wanted and still waits for
    /// Accessibility, which is when permissions are watched closely.
    pub(super) fn awaiting_grant(&self) -> bool {
        let state = self.state.lock();
        state.active(self.owner)
            && state.settings.keyboard.enabled
            && matches!(
                state.keyboard_tap,
                TapState::NeedsPermission | TapState::Failed
            )
    }

    /// Ends a layout probe the app left running past its limit.
    fn expire_layout_probe(&self) {
        let expired = {
            let mut state = self.state.lock();
            let late = state
                .layout_probe
                .as_ref()
                .is_some_and(|(_, since)| since.elapsed() >= super::LAYOUT_PROBE_LIMIT);
            if late {
                state.layout_probe = None;
            }
            late
        };
        if expired {
            warn!("a layout probe ran past its limit; mapping the keyboard again");
            self.apply();
        }
    }

    /// Has the utility thread read Accessibility now: the UI is up, or
    /// the user just asked for the grant.
    pub(super) fn check_permission_soon(&self) {
        if let Some(sender) = self.runtime.coordinator.lock().as_ref() {
            let _ = sender.send(Coord::CheckPermission);
        }
    }

    /// Reads Accessibility; acts on a change (retry the tap, or stop it
    /// at once); flags a needed relaunch. Returns what the next poll is
    /// judged against: the reading, except that a revocation holds while
    /// tccd says "unknown" ([`permissions::carried`]).
    fn poll_permission(&self, previous: RawAccess, last_retry: &mut Option<Instant>) -> RawAccess {
        let reading = permissions::probe();
        let now = permissions::assess(Some(previous), reading);
        if reading != previous {
            info!(
                trusted = reading.trusted,
                post = ?reading.post,
                assessed = ?now,
                "Accessibility reading changed"
            );
        }
        let (before, tap_running) = {
            let state = self.state.lock();
            (
                state.permission,
                state.keyboard_tap == TapState::Running || state.mouse_tap == TapState::Running,
            )
        };
        let mut changed = before != now;
        // A retry of an existing tap only queues work on the tap thread;
        // its outcome reaches the state later, as a `Coord::Taps`.
        let mut retry_queued = false;
        if changed {
            self.state.lock().permission = now;
            match permissions::on_change(before, now, tap_running) {
                TapAction::Retry => {
                    retry_queued = self.retry_tap();
                    *last_retry = Some(Instant::now());
                }
                TapAction::Stop => {
                    warn!("Accessibility was revoked; stopping the event tap");
                    self.runtime.tap_held.store(true, Ordering::Release);
                    let stopped = self.runtime.tap.lock().take();
                    if let Some(tap) = stopped {
                        tap.stop();
                    }
                    self.set_taps(TapStates {
                        keyboard: TapState::NeedsPermission,
                        mouse: TapState::NeedsPermission,
                    });
                }
                TapAction::Nothing => {}
            }
        }
        // A grant does not always read as a change (tccd and the AX cache
        // lag, or disagree with each other): whenever the keyboard tap is
        // refused and a no-prompt check says it may now be allowed, try
        // it again, at most once a second. Its creation is the answer.
        if !retry_queued && last_retry.is_none_or(|at| at.elapsed() >= RETRY_SPACING) {
            let (wanted, keyboard) = {
                let state = self.state.lock();
                (
                    state.active(self.owner) && state.settings.keyboard.enabled,
                    state.keyboard_tap,
                )
            };
            let may_be_allowed = now == PermissionState::Granted || permissions::preflight();
            if permissions::should_retry(wanted, keyboard, may_be_allowed) {
                info!("Accessibility may be granted; trying the event tap again");
                retry_queued = self.retry_tap();
                *last_retry = Some(Instant::now());
            }
        }
        {
            let mut state = self.state.lock();
            let wanted = state.active(self.owner) && state.settings.keyboard.enabled;
            let retry = if retry_queued {
                RetryStage::Queued
            } else if self.runtime.tap_retried.load(Ordering::Acquire) {
                RetryStage::Done
            } else {
                RetryStage::NotYet
            };
            if let Some(relaunch) =
                permissions::relaunch_needed(now, wanted, retry, state.keyboard_tap)
                && relaunch != state.relaunch_needed
            {
                state.relaunch_needed = relaunch;
                changed = true;
            }
        }
        if changed {
            self.emit(&[Change::Status]);
        }
        permissions::carried(previous, reading)
    }

    /// Re-reads the user's system hotkeys (the tap posts what they
    /// bind) and whether they have an input method (the Shift tap's
    /// condition).
    fn reload_hotkeys(&self) {
        let hotkeys = hotkeys::load();
        let input_method = input_sources::has_input_method();
        let changed = {
            let mut state = self.state.lock();
            let hotkeys_changed = std::mem::replace(&mut state.hotkeys, hotkeys) != hotkeys;
            let method_changed =
                std::mem::replace(&mut state.input_method, input_method) != input_method;
            hotkeys_changed || method_changed
        };
        if changed {
            self.refresh();
        }
    }

    /// Stops the observers, the coordinator and the tap, puts back every
    /// HID change, and stops the HID thread. Bounded: each wait is short
    /// and nothing waits on the main thread (this may run on it).
    pub(super) fn stop_runtime(&self) {
        let runtime = &self.runtime;
        if let Some(observers) = runtime.observers.get() {
            observers.remove();
        }
        if let Some(sender) = runtime.coordinator.lock().take() {
            let _ = sender.send(Coord::Stop);
        }
        // The coordinator itself may be dropping the last handle; it
        // must not wait for its own exit.
        let on_coordinator = std::thread::current().name() == Some(COORDINATOR);
        let exited = runtime.coordinator_exited.lock().take();
        if let Some(exited) = exited
            && !on_coordinator
        {
            let _ = exited.recv_timeout(JOIN);
        }
        let tap = runtime.tap.lock().take();
        if let Some(tap) = tap {
            tap.stop();
        }
        runtime.tap_shared.publish(TapSnapshot::default());
        if let Some(hid) = runtime.hid.get() {
            hid.set_desired(Desired::inactive());
            if hid.restore_all(RESTORE).is_none() {
                warn!(
                    "the HID thread did not finish restoring before shutdown; the journal keeps the rest"
                );
            }
            hid.stop(JOIN);
        }
        let mut state = self.state.lock();
        state.keyboard_tap = TapState::Off;
        state.mouse_tap = TapState::Off;
    }
}

/// Running apps as (bundle id, name, pid).
pub(super) fn running_apps() -> impl Iterator<Item = (String, String, i32)> {
    workspace::running_apps()
        .into_iter()
        .map(|app| (app.bundle_id, app.name, app.pid))
}

/// Opens a URL with `/usr/bin/open`, which hands System Settings deep
/// links to the right pane without AppKit.
pub(super) fn open_url(url: &str) -> Result<(), Error> {
    let status = std::process::Command::new("/usr/bin/open")
        .arg(url)
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status();
    match status {
        Ok(status) if status.success() => Ok(()),
        Ok(status) => Err(Error::System {
            what: "opening System Settings",
            status: i64::from(status.code().unwrap_or(-1)),
        }),
        Err(error) => {
            warn!(?error, "could not run /usr/bin/open");
            Err(Error::System {
                what: "opening System Settings",
                status: i64::from(error.raw_os_error().unwrap_or(-1)),
            })
        }
    }
}

/// The login item's state.
pub(super) fn login_item() -> LoginItem {
    login::state()
}

/// Registers or removes the login item.
pub(super) fn set_login_item(enabled: bool) -> Result<LoginItem, Error> {
    login::set(enabled).map_err(|error| match error {
        login::Error::NotBundled => Error::Unsupported {
            what: "launch at login outside an app bundle",
        },
        login::Error::Register { status } => Error::System {
            what: "registering the login item",
            status,
        },
        login::Error::Remove { status } => Error::System {
            what: "removing the login item",
            status,
        },
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::settings::Settings;

    /// A keyboard tap that comes up running clears a relaunch flagged
    /// earlier at once, rather than at the next permission poll: the
    /// grant has reached this process after all.
    #[test]
    fn a_running_keyboard_tap_clears_a_flagged_relaunch() {
        let dir = std::env::temp_dir();
        let service = crate::service::tests::detached_service(
            dir.join("isthmus-never-written").join("settings.json"),
            Settings {
                enabled: true,
                ..Settings::default()
            },
            false,
        );
        let shared = &service.inner;
        {
            let mut state = shared.state.lock();
            state.keyboard_tap = TapState::NeedsPermission;
            state.relaunch_needed = true;
        }
        shared.set_taps(TapStates {
            keyboard: TapState::NeedsPermission,
            mouse: TapState::Running,
        });
        assert!(shared.state.lock().relaunch_needed);
        shared.set_taps(TapStates {
            keyboard: TapState::Running,
            mouse: TapState::Running,
        });
        assert!(!shared.state.lock().relaunch_needed);
    }
}
