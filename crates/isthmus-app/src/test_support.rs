//! What this crate's tests share, and through the `test-support` feature the
//! tests of the C ABI: a fake service, hosts built around it, and reading an
//! op's answer. The real service touches the keyboard and mouse of the
//! machine running the tests, so no test ever starts it.

#![expect(
    clippy::unwrap_used,
    clippy::expect_used,
    reason = "a fake that cannot be built, or an answer that is not JSON, has failed the test"
)]

use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, OnceLock};

use isthmus_awake::{AwakeStatus, Error as AwakeError};
use isthmus_clipboard::borrow::{Borrowed, Saved};
use isthmus_clipboard::{Access, Contents, Error as ClipboardError, Pasteboard};
use isthmus_core::test_support::ScratchDir;
use isthmus_input::context::FrontApp;
use isthmus_input::hidmap::HidProfile;
use isthmus_input::status::{
    DeviceEntry, HidBackend, HidStatus, LoginItem, PermissionKind, PermissionState, Permissions,
    SettingsPane, TapState,
};
use isthmus_input::{Error as ServiceError, Preset, PresetTarget, Settings, Status};
use isthmus_link::status::{ClipboardView, Me};
use isthmus_link::store::PeerOs;
use isthmus_link::{DeviceId, Error as LinkError, LinkStatus};
use isthmus_translate::liftgate::Environment;
use isthmus_translate::request::Key;
use isthmus_translate::{TranslateOptions, TranslateService, Vault, VaultError};
use parking_lot::Mutex;

use crate::awake::Awake;
use crate::envelope::envelope;
use crate::error::CtlError;
use crate::host::Host;
use crate::input::Service;
use crate::link::{ClipboardAccess, ClipboardState, Link};
use crate::ops::call;
use crate::translate::{self, Taken, Translator};

/// A service that keeps its settings in memory and records what it was
/// asked, with switches for the failures a test needs.
#[derive(Default)]
pub struct FakeService {
    /// The next start fails as an unreadable settings file would.
    pub fail_start: AtomicBool,
    /// `status` panics.
    pub panic_on_status: AtomicBool,
    /// `set_login_item` fails as outside an app bundle.
    pub fail_login_item: AtomicBool,
    pub settings: Mutex<Settings>,
    pub permissions: Mutex<Vec<PermissionKind>>,
    pub panes: Mutex<Vec<SettingsPane>>,
    pub login_item: Mutex<Option<LoginItem>>,
    pub shutdowns: AtomicUsize,
    /// Runs inside `shutdown`, for a test that holds a shutdown open.
    pub on_shutdown: Mutex<Option<Box<dyn Fn() + Send>>>,
}

impl Service for FakeService {
    fn status(&self) -> Status {
        assert!(
            !self.panic_on_status.load(Ordering::SeqCst),
            "the fake was told to panic"
        );
        Status {
            version: "fake".into(),
            enabled: self.settings.lock().enabled,
            running: false,
            another_instance: false,
            permissions: Permissions {
                accessibility: PermissionState::Unknown,
            },
            keyboard_tap: TapState::Off,
            mouse_tap: TapState::Off,
            secure_input: false,
            hid: HidStatus {
                backend: HidBackend::Unavailable,
                keyboards_mapped: 0,
                mice_tuned: 0,
            },
            front_app: None,
            hid_profile: HidProfile::Positions,
            issues: Vec::new(),
        }
    }

    fn settings(&self) -> Settings {
        self.settings.lock().clone()
    }

    fn update_settings(&self, settings: Settings) -> Result<Settings, ServiceError> {
        let saved = settings.normalized();
        *self.settings.lock() = saved.clone();
        Ok(saved)
    }

    fn apply_preset(&self, preset: Preset, target: PresetTarget) -> Result<Settings, ServiceError> {
        let mut settings = self.settings.lock();
        settings.apply_preset(preset, target);
        Ok(settings.clone())
    }

    fn devices(&self) -> Vec<DeviceEntry> {
        Vec::new()
    }

    fn running_apps(&self) -> Vec<FrontApp> {
        vec![FrontApp {
            bundle_id: "com.apple.finder".into(),
            name: "Finder".into(),
            pid: 1,
            profile: Default::default(),
        }]
    }

    fn request_permission(&self, kind: PermissionKind) -> Status {
        self.permissions.lock().push(kind);
        self.status()
    }

    fn open_settings_pane(&self, pane: SettingsPane) -> Result<(), ServiceError> {
        self.panes.lock().push(pane);
        Ok(())
    }

    fn restore(&self) -> Result<Settings, ServiceError> {
        let mut settings = self.settings.lock();
        settings.enabled = false;
        Ok(settings.clone())
    }

    fn begin_layout_probe(&self, _device_id: &str) -> Result<(), ServiceError> {
        Ok(())
    }

    fn end_layout_probe(&self) {}

    fn login_item(&self) -> LoginItem {
        self.login_item.lock().unwrap_or(LoginItem::Disabled)
    }

    fn set_login_item(&self, enabled: bool) -> Result<LoginItem, ServiceError> {
        if self.fail_login_item.load(Ordering::SeqCst) {
            return Err(ServiceError::Unsupported {
                what: "launch at login",
            });
        }
        let state = if enabled {
            LoginItem::Enabled
        } else {
            LoginItem::Disabled
        };
        *self.login_item.lock() = Some(state);
        Ok(state)
    }

    fn shutdown(&self) {
        if let Some(hook) = &*self.on_shutdown.lock() {
            hook();
        }
        self.shutdowns.fetch_add(1, Ordering::SeqCst);
    }
}

/// File sharing that records each call as a line of text.
#[derive(Default)]
pub struct FakeLink {
    pub calls: Mutex<Vec<String>>,
    pub shutdowns: AtomicUsize,
}

impl FakeLink {
    fn record(&self, call: String) {
        self.calls.lock().push(call);
    }
}

impl Link for FakeLink {
    fn status(&self) -> LinkStatus {
        LinkStatus {
            me: Me {
                id: DeviceId::try_from("fedcba9876543210".to_owned()).unwrap(),
                name: "Fake Mac".into(),
                os: PeerOs::Macos,
                port: 47821,
                paths: Vec::new(),
            },
            receive_dir: "/fake/Downloads".into(),
            receive_dir_chosen: false,
            peers: Vec::new(),
            pairing: None,
            transfers: Vec::new(),
            clipboard: ClipboardView {
                enabled: true,
                last: None,
            },
        }
    }

    fn pair(&self, peer: &DeviceId) -> Result<(), LinkError> {
        self.record(format!("pair {peer}"));
        Ok(())
    }

    fn pair_address(&self, address: &str) -> Result<(), LinkError> {
        self.record(format!("pair at {address}"));
        Ok(())
    }

    fn enter_code(&self, code: &str) -> Result<(), LinkError> {
        self.record(format!("code {code}"));
        Ok(())
    }

    fn accept_pairing(&self) -> Result<(), LinkError> {
        self.record("accept pairing".into());
        Ok(())
    }

    fn set_receive_dir(&self, dir: Option<PathBuf>) -> Result<(), LinkError> {
        let dir = dir.map_or_else(|| "-".to_owned(), |dir| dir.display().to_string());
        self.record(format!("receive dir {dir}"));
        Ok(())
    }

    fn set_clipboard_sharing(&self, enabled: bool) -> Result<(), LinkError> {
        self.record(format!("clipboard {enabled}"));
        Ok(())
    }

    fn clipboard(&self) -> ClipboardState {
        ClipboardState {
            supported: true,
            access: ClipboardAccess::Ask,
            blocked: 2,
        }
    }

    fn request_clipboard_access(&self) {
        self.record("clipboard access".into());
    }

    /// Lends an empty clipboard, never the user's.
    fn copy_selection(&self) -> Taken {
        self.record("borrow clipboard".into());
        translate::copy(&Borrowed::new(&EmptyPasteboard))
    }

    /// Lends an empty clipboard, which takes no text, so no key is pressed.
    fn paste(&self, text: &str) -> Result<bool, CtlError> {
        self.record("borrow clipboard".into());
        translate::replace(&Borrowed::new(&EmptyPasteboard), text)
    }

    fn stop_awaiting_copy(&self) {
        self.record("stop awaiting copy".into());
    }

    fn read_clipboard(&self, ask: bool) -> Result<Taken, CtlError> {
        self.record("read clipboard".into());
        translate::clipboard(&EmptyPasteboard, ask)
    }

    fn cancel_pairing(&self) {
        self.record("cancel pairing".into());
    }

    fn unpair(&self, peer: &DeviceId) -> Result<(), LinkError> {
        self.record(format!("unpair {peer}"));
        Ok(())
    }

    fn send(&self, peer: &DeviceId, paths: Vec<PathBuf>) -> Result<String, LinkError> {
        let paths: Vec<String> = paths.iter().map(|p| p.display().to_string()).collect();
        self.record(format!("send {peer} {}", paths.join("|")));
        Ok("fake-transfer".into())
    }

    fn cancel_transfer(&self, id: &str) -> Result<(), LinkError> {
        self.record(format!("cancel {id}"));
        Ok(())
    }

    fn clear_transfers(&self) {
        self.record("clear".into());
    }

    fn rename(&self, name: &str) -> Result<(), LinkError> {
        self.record(format!("rename {name}"));
        Ok(())
    }

    fn reveal(&self, id: Option<&str>) -> Result<(), LinkError> {
        self.record(format!("reveal {}", id.unwrap_or("-")));
        Ok(())
    }

    fn shutdown(&self) {
        self.shutdowns.fetch_add(1, Ordering::SeqCst);
    }
}

/// A clipboard this copy may not read without asking, so nothing is pressed
/// or read.
struct EmptyPasteboard;

impl Pasteboard for EmptyPasteboard {
    fn change_count(&self) -> Option<u64> {
        None
    }

    fn access(&self) -> Access {
        Access::Ask
    }

    fn read(&self) -> Result<Contents, ClipboardError> {
        Ok(Contents::Concealed)
    }

    fn write(&self, _: &str) -> Result<(), ClipboardError> {
        Err(ClipboardError("read only".into()))
    }

    fn save(&self) -> Result<Saved, ClipboardError> {
        Ok(Saved::default())
    }

    fn restore(&self, _: &Saved) -> Result<(), ClipboardError> {
        Ok(())
    }

    fn write_passing(&self, text: &str) -> Result<(), ClipboardError> {
        self.write(text)
    }

    fn holds_an_unselected_line(&self) -> bool {
        false
    }
}

/// Keep-awake that only remembers the choice, and how often it was let go.
#[derive(Default)]
pub struct FakeAwake {
    pub enabled: AtomicBool,
    pub shutdowns: AtomicUsize,
}

impl Awake for FakeAwake {
    fn status(&self) -> AwakeStatus {
        let enabled = self.enabled.load(Ordering::SeqCst);
        AwakeStatus {
            enabled,
            active: enabled,
            supported: true,
            error: None,
        }
    }

    fn set(&self, enabled: bool) -> Result<AwakeStatus, AwakeError> {
        self.enabled.store(enabled, Ordering::SeqCst);
        Ok(self.status())
    }

    fn shutdown(&self) {
        self.shutdowns.fetch_add(1, Ordering::SeqCst);
    }
}

/// An API key kept in memory, never in the user's Keychain.
#[derive(Default)]
struct FakeVault(Mutex<Option<Key>>);

impl Vault for FakeVault {
    fn load(&self) -> Result<Option<Key>, VaultError> {
        Ok(self.0.lock().clone())
    }

    fn save(&self, key: &Key) -> Result<(), VaultError> {
        *self.0.lock() = Some(key.clone());
        Ok(())
    }

    fn forget(&self) -> Result<(), VaultError> {
        *self.0.lock() = None;
        Ok(())
    }
}

/// A host whose starter hands out `fake`, and the number of starts it made.
/// Leaked, as the process's own host lives for the whole process.
pub fn host_with(fake: Arc<FakeService>) -> (&'static Host, Arc<AtomicUsize>) {
    host_with_link(fake, Ok(Arc::new(FakeLink::default())))
}

/// [`host_with`], with file sharing that starts as `link` says.
pub fn host_with_link(
    fake: Arc<FakeService>,
    link: Result<Arc<FakeLink>, CtlError>,
) -> (&'static Host, Arc<AtomicUsize>) {
    host_with_parts(fake, link, Arc::new(FakeAwake::default()))
}

/// [`host_with_link`], with `awake` for keeping the computer awake.
pub fn host_with_parts(
    fake: Arc<FakeService>,
    link: Result<Arc<FakeLink>, CtlError>,
    awake: Arc<FakeAwake>,
) -> (&'static Host, Arc<AtomicUsize>) {
    let starts = Arc::new(AtomicUsize::new(0));
    let counted = starts.clone();
    let scratch = OnceLock::new();
    let link_starter = Box::new(move || {
        link.clone().map(|link| {
            let link: Arc<dyn Link> = link;
            link
        })
    });
    let host = Host::new(
        Box::new(move || {
            counted.fetch_add(1, Ordering::SeqCst);
            if fake.fail_start.load(Ordering::SeqCst) {
                return Err(ServiceError::ReadSettings {
                    path: PathBuf::from("/fake/settings.json"),
                    source: std::io::Error::from(std::io::ErrorKind::PermissionDenied),
                });
            }
            let service: Arc<dyn Service> = fake.clone();
            Ok(service)
        }),
        link_starter,
        Box::new(move || {
            let awake: Arc<dyn Awake> = awake.clone();
            Ok(awake)
        }),
        Box::new(move || {
            // A directory of its own, for a translator that may write its
            // settings. It lives as long as the host, which is leaked.
            let data_dir = scratch.get_or_init(|| ScratchDir::new("app"));
            TranslateService::start(
                TranslateOptions {
                    data_dir: data_dir.path().into(),
                    on_change: None,
                    remote_desktops: Vec::new(),
                    code_editors: Vec::new(),
                },
                FakeVault::default(),
                // Nowhere to find a real Liftgate, or its key, on the
                // machine running the tests.
                Environment::default(),
            )
            .map(|service| -> Arc<dyn Translator> { Arc::new(service) })
            .map_err(CtlError::from_translate)
        }),
    );
    (Box::leak(Box::new(host)), starts)
}

/// A host for a test that never reaches the service.
pub fn fake_host() -> &'static Host {
    host_with(Arc::new(FakeService::default())).0
}

/// What the window would read for `request`: the op run against `host`,
/// and its envelope parsed back.
pub fn reply(host: &Host, request: &str) -> serde_json::Value {
    let text = envelope(&call(host, request)).expect("an answer must serialize");
    serde_json::from_str(&text).expect("answers are JSON")
}
