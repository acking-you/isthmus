//! The keyboard-and-mouse service: settings in, system changes out.
//!
//! One per process, and one process per Mac: the instance lock decides
//! which. The service owns the settings file and the journal, runs the
//! event-tap thread, the HID thread (devices, mappings, pointer speed,
//! hot-plug, wake) and the frontmost-app observer, and puts every change
//! back on [`InputService::shutdown`]. Every method is safe to call from
//! any thread; none blocks on the event tap.
//!
//! **Decisions are plain functions.** Reading and writing the settings
//! file (`settings_file`), deciding what a journal left at start means,
//! assembling the status and listing devices (`state`) and building the
//! tap's snapshot take values and return values, so they are tested on any
//! host. The rest is a thin shell that moves those values between threads:
//! `service/macos.rs` on a Mac, `service/other.rs`, which applies nothing,
//! elsewhere.
//!
//! **Threads never wait on each other under the service's lock.** The tap
//! and HID threads never take it: they post tap states and HID summaries
//! to a coordinator thread (`isthmus-utility`), which also polls
//! Accessibility (2 s), Secure Event Input (1 s) and the system hotkeys
//! (60 s). The main thread's observers take the lock only to swap values.
//! A synchronous restore waits on the HID thread with the lock released.
//!
//! **A service that does not own the machine changes nothing.** Without the
//! instance lock (another build, or the CLI, is running) the service starts
//! no thread, reports `another_instance`, and refuses every change.

#[cfg(target_os = "macos")]
#[path = "service/macos.rs"]
mod runtime;
#[cfg(not(target_os = "macos"))]
#[path = "service/other.rs"]
mod runtime;

use std::collections::BTreeSet;
use std::path::PathBuf;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use isthmus_input_hid_plan::HidSummary;
use isthmus_state_file::set_aside;
use parking_lot::Mutex;
use tracing::{info, warn};

use crate::context::FrontApp;
use crate::device;
use crate::error::Error;
use crate::settings::{KeyboardStyle, Preset, PresetTarget, Settings};
use crate::settings_file::{load_settings, save_settings};
use crate::state::{State, assemble_status, classified, device_entries};
use crate::status::{Change, DeviceEntry, LoginItem, PermissionKind, SettingsPane, Status};

/// Receives change hints, on an arbitrary thread. It must not block.
pub type ChangeSink = Arc<dyn Fn(Change) + Send + Sync>;

/// How to start the service.
pub struct ServiceOptions {
    /// Where `settings.json`, `journal.json` and `instance.lock` live:
    /// normally [`isthmus_core::paths::data_dir`].
    pub data_dir: PathBuf,
    pub on_change: Option<ChangeSink>,
}

/// The running service. Cheap to clone; every clone is the same service.
#[derive(Clone)]
pub struct InputService {
    inner: Arc<Shared>,
}

/// Whether this build can apply anything at all.
const SUPPORTED: bool = cfg!(target_os = "macos");

/// The longest a layout probe leaves a keyboard unmapped, should the app
/// never end it (closed mid-question, say).
pub const LAYOUT_PROBE_LIMIT: std::time::Duration = std::time::Duration::from_secs(20);

/// `settings` with keyboard `id` in Mac style, which gets no mapping: what
/// the HID side applies while that keyboard is probed.
#[cfg_attr(
    all(not(target_os = "macos"), not(test)),
    expect(dead_code, reason = "no mapping to lift off macOS")
)]
fn with_keyboard_unmapped(mut settings: Settings, id: &str) -> Settings {
    match settings.keyboard.devices.iter_mut().find(|d| d.id == id) {
        Some(device) => device.style = KeyboardStyle::Mac,
        None => settings
            .keyboard
            .devices
            .push(crate::settings::KeyboardDeviceSettings {
                id: id.to_owned(),
                style: KeyboardStyle::Mac,
                ..Default::default()
            }),
    }
    settings
}

/// The System Settings deep link of a pane.
pub(crate) const fn pane_url(pane: SettingsPane) -> &'static str {
    match pane {
        SettingsPane::Accessibility => {
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        }
        SettingsPane::LoginItems => {
            "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
        }
        SettingsPane::Keyboard => "x-apple.systempreferences:com.apple.preference.keyboard",
        SettingsPane::Mouse => "x-apple.systempreferences:com.apple.preference.mouse",
        SettingsPane::Trackpad => "x-apple.systempreferences:com.apple.preference.trackpad",
    }
}

/// The service's shared half: what every clone of [`InputService`] and
/// every thread of the service refer to.
struct Shared {
    /// `settings.json` in the data directory.
    settings_path: PathBuf,
    /// This process holds the instance lock.
    owner: bool,
    /// Held for the service's life; the kernel releases it if the process
    /// dies, so a crash never leaves a stale lock.
    _lock: Option<isthmus_core::instance::InstanceLock>,
    sink: Option<ChangeSink>,
    state: Mutex<State>,
    /// Serializes changing the settings (read, modify, save, apply), so the
    /// file and the state never disagree about which of two concurrent
    /// changes won, and neither is lost.
    save_lock: Mutex<()>,
    /// [`InputService::shutdown`] has begun; it runs once.
    shut_down: AtomicBool,
    /// The threads (macOS), or nothing.
    #[cfg_attr(
        not(target_os = "macos"),
        expect(dead_code, reason = "no threads off macOS")
    )]
    runtime: runtime::Runtime,
}

impl Shared {
    /// Sends change hints to the UI's sink, if there is one. Called with no
    /// lock held, since the sink runs on this thread.
    fn emit(&self, changes: &[Change]) {
        if let Some(sink) = &self.sink {
            for change in changes {
                sink(*change);
            }
        }
    }

    /// Changes are refused without the lock, and after shutdown.
    fn check_writable(&self) -> Result<(), Error> {
        if !self.owner {
            return Err(Error::AnotherInstance);
        }
        if self.shut_down.load(Ordering::Acquire) {
            return Err(Error::NotRunning);
        }
        Ok(())
    }

    /// Saves `settings` (normalized) and makes them the service's, without
    /// applying them. An unreadable file from start is set aside first, and
    /// reported until a save works. Callers hold `save_lock`.
    fn store(&self, settings: Settings) -> Result<Settings, Error> {
        let settings = settings.normalized();
        let unreadable = self.state.lock().settings_unreadable;
        if unreadable && let Some(aside) = set_aside(&self.settings_path) {
            info!(path = %aside.display(), "set the unreadable settings file aside");
        }
        save_settings(&self.settings_path, &settings)?;
        let mut state = self.state.lock();
        state.settings_unreadable = false;
        state.front = state
            .front
            .take()
            .map(|f| classified(f.bundle_id, f.name, f.pid, &settings));
        state.settings = settings.clone();
        Ok(settings)
    }

    /// Changes the settings: `change` gets the current ones and returns the
    /// new ones, which are saved and then applied. Reading and saving
    /// happen under one lock, so concurrent changes never undo each other.
    /// New settings that switch Isthmus off switch it off even when they
    /// cannot be saved (see [`Shared::store_or_switch_off`]).
    fn update(&self, change: impl FnOnce(Settings) -> Settings) -> Result<Settings, Error> {
        self.check_writable()?;
        let _serial = self.save_lock.lock();
        let current = self.state.lock().settings.clone();
        let wanted = change(current);
        let saved = if wanted.enabled {
            self.store(wanted)?
        } else {
            match self.store_or_switch_off(wanted) {
                Ok(settings) => settings,
                Err(error) => {
                    self.apply();
                    self.emit(&[Change::Settings, Change::Status]);
                    return Err(error);
                }
            }
        };
        self.apply();
        self.emit(&[Change::Settings, Change::Status, Change::FrontApp]);
        Ok(saved)
    }

    /// Saves `settings`, which switch Isthmus off. When the file cannot be
    /// written, Isthmus is switched off in memory anyway and the write error
    /// returned: the control that puts the system back must never fail
    /// closed for a reason that has nothing to do with the system. The file
    /// keeps what it said, which the next start reads again.
    fn store_or_switch_off(&self, settings: Settings) -> Result<Settings, Error> {
        let saved = self.store(settings);
        if saved.is_err() {
            self.state.lock().settings.enabled = false;
        }
        saved
    }

    /// Stops applying and puts everything back, once.
    fn shutdown(&self) {
        if self.shut_down.swap(true, Ordering::AcqRel) {
            return;
        }
        self.state.lock().stopped = true;
        self.stop_runtime();
        self.emit(&[Change::Status]);
    }
}

impl Drop for Shared {
    /// A service dropped without [`InputService::shutdown`] still puts the
    /// system back: HID changes outlive the process otherwise.
    fn drop(&mut self) {
        self.shutdown();
    }
}

impl InputService {
    /// Loads the settings, takes the instance lock (without it the service
    /// runs but changes nothing), recovers the journal of a previous run
    /// that did not finish, and applies the settings. Must be called on a
    /// thread other than the one running the AppKit main loop only if that
    /// loop is running (the frontmost-app observer is registered on it
    /// asynchronously).
    ///
    /// A settings file that cannot be read does not fail the start: the
    /// service runs with the defaults (switched off), logs
    /// [`Error::ParseSettings`] or [`Error::ReadSettings`], reports
    /// [`crate::status::Issue::SettingsUnreadable`] in the status so the user learns why,
    /// and leaves the file untouched until the user saves.
    pub fn start(options: ServiceOptions) -> Result<InputService, Error> {
        let dir = options.data_dir;
        std::fs::create_dir_all(&dir).map_err(|source| Error::DataDir {
            source: isthmus_core::Error::CreateDir {
                path: dir.clone(),
                source,
            },
        })?;
        let settings_path = isthmus_core::paths::settings_file(&dir);
        let lock = isthmus_core::instance::InstanceLock::try_acquire(
            &isthmus_core::paths::lock_file(&dir),
        )
        .map_err(|source| Error::DataDir { source })?;
        let owner = lock.is_some();
        if !owner {
            warn!("another Isthmus owns the keyboard and mouse; this one changes nothing");
        }
        let (settings, unreadable) = match load_settings(&settings_path) {
            Ok(Some(settings)) => (settings, false),
            Ok(None) => {
                let settings = Settings::default();
                if owner && let Err(error) = save_settings(&settings_path, &settings) {
                    warn!(?error, "could not write the default settings");
                }
                (settings, false)
            }
            Err(error) => {
                warn!(
                    ?error,
                    "the settings file is unreadable; running with the defaults, switched off"
                );
                (Settings::default(), true)
            }
        };
        let mut state = State::new(settings);
        state.settings_unreadable = unreadable;
        let shared = Arc::new(Shared {
            settings_path,
            owner,
            _lock: lock,
            sink: options.on_change,
            state: Mutex::new(state),
            save_lock: Mutex::new(()),
            shut_down: AtomicBool::new(false),
            runtime: runtime::Runtime::new(),
        });
        if owner {
            runtime::launch(&shared, &dir);
        }
        Ok(InputService { inner: shared })
    }

    /// The state of everything, for the overview.
    pub fn status(&self) -> Status {
        // The UI asks while its window is up, which is when a grant is
        // likely: check at once rather than at the next poll.
        self.inner.check_permission_soon();
        assemble_status(&self.inner.state.lock(), self.inner.owner, SUPPORTED)
    }

    /// The settings in effect (as saved, normalized).
    pub fn settings(&self) -> Settings {
        self.inner.state.lock().settings.clone()
    }

    /// Normalizes, saves and applies `settings`; returns what was saved.
    pub fn update_settings(&self, settings: Settings) -> Result<Settings, Error> {
        self.inner.update(|_| settings)
    }

    /// Applies a one-click preset, then saves and applies.
    pub fn apply_preset(&self, preset: Preset, target: PresetTarget) -> Result<Settings, Error> {
        self.inner.update(|mut settings| {
            settings.apply_preset(preset, target);
            settings
        })
    }

    /// Connected keyboards, mice and trackpads, plus remembered ones that
    /// have settings of their own.
    pub fn devices(&self) -> Vec<DeviceEntry> {
        let (hid, settings) = {
            let state = self.inner.state.lock();
            (state.hid.clone(), state.settings.clone())
        };
        let hid = if self.inner.owner {
            hid
        } else {
            // No HID thread runs without the lock; a one-off read still
            // shows what is connected.
            let services = crate::platform::list_services().unwrap_or_default();
            HidSummary {
                devices: device::group_services(&services),
                services,
                ..HidSummary::default()
            }
        };
        device_entries(&hid, &settings)
    }

    /// Running apps with a bundle id and a window, for the app-rule picker.
    pub fn running_apps(&self) -> Vec<FrontApp> {
        let settings = self.settings();
        let mut apps: Vec<FrontApp> = runtime::running_apps()
            .into_iter()
            .map(|(bundle_id, name, pid)| classified(bundle_id, name, pid, &settings))
            .collect();
        apps.sort_by_key(|app| app.name.to_lowercase());
        let mut seen = BTreeSet::new();
        apps.retain(|app| seen.insert(app.bundle_id.clone()));
        apps
    }

    /// Opens the permission's pane in System Settings, where the app's
    /// drag-to-authorize card adds Isthmus to the list. The system's own
    /// prompt is not raised: it would stack a second dialog on the same
    /// pane, and it appears only once per app anyway.
    pub fn request_permission(&self, kind: PermissionKind) -> Status {
        match kind {
            PermissionKind::Accessibility => {
                if let Err(error) = self.open_settings_pane(SettingsPane::Accessibility) {
                    warn!(?error, "could not open the Accessibility pane");
                }
                self.inner.check_permission_soon();
            }
        }
        self.status()
    }

    /// Lifts `device_id`'s key mapping for at most [`LAYOUT_PROBE_LIMIT`],
    /// so the key beside the space bar arrives as the keyboard sends it:
    /// Command in Mac mode, Option (Alt) in Windows mode. The app asks the
    /// user to press it and saves the layout that follows; firmware mode
    /// switches tell macOS nothing, so this one key press is how a
    /// keyboard's mode is found. Starting a probe ends any other.
    pub fn begin_layout_probe(&self, device_id: &str) -> Result<(), Error> {
        self.inner.check_writable()?;
        self.inner.state.lock().layout_probe =
            Some((device_id.to_owned(), std::time::Instant::now()));
        self.inner.apply();
        Ok(())
    }

    /// Puts the probed keyboard's mapping back. Harmless with no probe.
    pub fn end_layout_probe(&self) {
        let ended = self.inner.state.lock().layout_probe.take().is_some();
        if ended {
            self.inner.apply();
        }
    }

    /// Opens a System Settings pane the UI links to.
    pub fn open_settings_pane(&self, pane: SettingsPane) -> Result<(), Error> {
        runtime::open_url(pane_url(pane))
    }

    /// Switches Isthmus off and puts everything back now; the settings keep
    /// `enabled = false`. When they cannot be saved, everything is put back
    /// all the same and the write error returned.
    pub fn restore(&self) -> Result<Settings, Error> {
        let shared = &self.inner;
        shared.check_writable()?;
        let _serial = shared.save_lock.lock();
        let mut settings = shared.state.lock().settings.clone();
        settings.enabled = false;
        let saved = shared.store_or_switch_off(settings);
        shared.restore_system();
        shared.emit(&[Change::Settings, Change::Status]);
        saved
    }

    /// Whether Isthmus launches at login.
    pub fn login_item(&self) -> LoginItem {
        runtime::login_item()
    }

    /// Registering a login item is a change like any other: refused without
    /// the instance lock, so a second build never points it at itself.
    pub fn set_login_item(&self, enabled: bool) -> Result<LoginItem, Error> {
        self.inner.check_writable()?;
        runtime::set_login_item(enabled)
    }

    /// Puts every system change back and stops the threads, without
    /// touching the settings. Idempotent; bounded (a few property writes).
    /// The app calls it from `applicationWillTerminate`.
    pub fn shutdown(&self) {
        self.inner.shutdown();
    }
}

#[cfg(test)]
mod tests {
    use isthmus_core::test_support::ScratchDir;

    use super::*;
    use crate::settings::LayoutChoice;
    use crate::status::Issue;

    /// A service over `settings_path` that owns the machine but starts no
    /// thread, and whose console session is inactive, so it never installs
    /// a tap or touches HID even if a change wrongly left it enabled: only
    /// the settings file, the settings and the status move.
    pub(super) fn detached_service(
        settings_path: PathBuf,
        settings: Settings,
        settings_unreadable: bool,
    ) -> InputService {
        let mut state = State::new(settings);
        state.settings_unreadable = settings_unreadable;
        state.session_active = false;
        InputService {
            inner: Arc::new(Shared {
                settings_path,
                owner: true,
                _lock: None,
                sink: None,
                state: Mutex::new(state),
                save_lock: Mutex::new(()),
                shut_down: AtomicBool::new(false),
                runtime: runtime::Runtime::new(),
            }),
        }
    }

    fn enabled() -> Settings {
        Settings {
            enabled: true,
            ..Settings::default()
        }
    }

    /// An unreadable settings file is reported in the status, not silently
    /// replaced by the defaults; a save that fails keeps reporting it, and
    /// the first save that works sets the file aside and clears the issue.
    #[test]
    fn an_unreadable_settings_file_is_reported_until_a_save_works() {
        let scratch = ScratchDir::new("service-unreadable-issue");
        let dir = scratch.path();
        let unwritable = detached_service(
            dir.join("missing").join("settings.json"),
            Settings::default(),
            true,
        );
        assert!(unwritable.update_settings(Settings::default()).is_err());
        assert!(
            unwritable
                .status()
                .issues
                .contains(&Issue::SettingsUnreadable)
        );

        let path = dir.join("settings.json");
        std::fs::write(&path, b"{ not json").unwrap();
        let service = detached_service(path.clone(), Settings::default(), true);
        assert!(service.status().issues.contains(&Issue::SettingsUnreadable));
        let mut changed = Settings::default();
        changed.mouse.defaults.lines_per_notch = 5;
        service.update_settings(changed.clone()).unwrap();
        assert!(!service.status().issues.contains(&Issue::SettingsUnreadable));
        assert_eq!(
            std::fs::read(dir.join("settings.unreadable.json")).unwrap(),
            b"{ not json"
        );
        assert_eq!(load_settings(&path).unwrap(), Some(changed.normalized()));
    }

    /// Restore switches Isthmus off and puts the system back even when the
    /// settings file cannot be written, and still returns the write error:
    /// the control that undoes everything never fails closed over the disk.
    #[test]
    fn restore_switches_off_even_when_the_settings_cannot_be_saved() {
        let scratch = ScratchDir::new("service-restore-unsaved");
        let dir = scratch.path();
        let service = detached_service(dir.join("missing").join("settings.json"), enabled(), false);
        let error = service.restore().unwrap_err();
        assert!(matches!(error, Error::WriteFile { .. }));
        assert!(!service.settings().enabled);
        assert!(!service.status().enabled);
    }

    /// Switching Isthmus off takes effect even when it cannot be saved;
    /// any other change that cannot be saved changes nothing.
    #[test]
    fn switching_off_works_without_the_disk_but_other_changes_need_it() {
        let scratch = ScratchDir::new("service-update-unsaved");
        let dir = scratch.path();
        let service = detached_service(dir.join("missing").join("settings.json"), enabled(), false);
        let mut faster = enabled();
        faster.mouse.defaults.lines_per_notch = 5;
        assert!(matches!(
            service.update_settings(faster),
            Err(Error::WriteFile { .. })
        ));
        assert_eq!(service.settings(), enabled().normalized());

        assert!(matches!(
            service.update_settings(Settings::default()),
            Err(Error::WriteFile { .. })
        ));
        assert!(!service.settings().enabled);
    }

    /// Probing a keyboard puts only that keyboard in Mac style (no
    /// mapping), whether or not it had an entry, and leaves the saved
    /// settings and every other keyboard as they were.
    #[test]
    fn a_probed_keyboard_alone_goes_unmapped() {
        let mut settings = Settings::default();
        settings
            .keyboard
            .devices
            .push(crate::settings::KeyboardDeviceSettings {
                id: "keyboard:usb:05ac:024f:loc=00112000".into(),
                style: KeyboardStyle::Windows,
                layout: LayoutChoice::Mac,
                ..Default::default()
            });
        let probed =
            super::with_keyboard_unmapped(settings.clone(), "keyboard:usb:05ac:024f:loc=00112000");
        assert_eq!(
            probed
                .keyboard
                .style_of("keyboard:usb:05ac:024f:loc=00112000"),
            KeyboardStyle::Mac
        );
        assert_eq!(
            probed
                .keyboard
                .device("keyboard:usb:05ac:024f:loc=00112000")
                .map(|d| d.layout),
            Some(LayoutChoice::Mac)
        );
        assert_eq!(
            probed.keyboard.style_of("keyboard:usb:1a86:e010"),
            KeyboardStyle::Windows
        );

        let fresh = super::with_keyboard_unmapped(Settings::default(), "keyboard:new");
        assert_eq!(fresh.keyboard.style_of("keyboard:new"), KeyboardStyle::Mac);
        assert_eq!(settings.keyboard.devices.len(), 1);
    }
}
