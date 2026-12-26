//! What the service knows at one moment, and what the UI sees of it.
//!
//! [`State`] is every value the status, the device lists and the tap's
//! snapshot are made from; the service keeps one under its lock. The
//! functions here turn it into what crosses the FFI. They take values and
//! return values, so they are tested on any host.

use std::collections::BTreeSet;

use isthmus_input_hid_plan::{HidSummary, effective_layout};

use crate::context::{self, FrontApp};
use crate::device::{Confidence, Device, DeviceId, DeviceKind, Layout};
use crate::engine::SystemHotkeys;
use crate::hidmap::HidProfile;
use crate::settings::{LayoutChoice, Settings};
use crate::status::{
    DeviceEntry, HidStatus, Issue, PermissionState, Permissions, Status, TapState,
};

/// Everything the status and the tap snapshot are made from.
pub(crate) struct State {
    pub(crate) settings: Settings,
    /// The settings file could not be read at start, so the defaults are in
    /// effect: the status says so until a save works. The file is left as
    /// it was until the user saves, and then set aside rather than
    /// overwritten.
    pub(crate) settings_unreadable: bool,
    /// The app in front, classified under the user's rules.
    pub(crate) front: Option<FrontApp>,
    pub(crate) hid: HidSummary,
    /// The mapping Windows-style keyboards should have now.
    pub(crate) hid_profile: HidProfile,
    pub(crate) keyboard_tap: TapState,
    pub(crate) mouse_tap: TapState,
    /// Accessibility, as last polled.
    pub(crate) permission: PermissionState,
    pub(crate) secure_input: bool,
    /// A grant that macOS will apply only after a relaunch.
    pub(crate) relaunch_needed: bool,
    /// This user's session is the one on the console.
    #[cfg_attr(
        all(not(target_os = "macos"), not(test)),
        expect(dead_code, reason = "only macOS follows session switches")
    )]
    pub(crate) session_active: bool,
    /// The user's system hotkeys, for the tap.
    #[cfg_attr(
        not(target_os = "macos"),
        expect(dead_code, reason = "only the macOS tap posts hotkeys")
    )]
    pub(crate) hotkeys: SystemHotkeys,
    /// The user has an input method, so a Shift tap has somewhere to go.
    #[cfg_attr(
        not(target_os = "macos"),
        expect(dead_code, reason = "only the macOS tap switches input sources")
    )]
    pub(crate) input_method: bool,
    /// [`InputService::shutdown`] ran.
    pub(crate) stopped: bool,
    /// A keyboard whose mapping is lifted while the app asks the user to
    /// press the key beside the space bar, and when that began.
    pub(crate) layout_probe: Option<(String, std::time::Instant)>,
}

impl State {
    /// Before anything is known: no app, no devices, taps off.
    pub(crate) fn new(settings: Settings) -> State {
        State {
            settings,
            settings_unreadable: false,
            front: None,
            hid: HidSummary::default(),
            hid_profile: HidProfile::Positions,
            keyboard_tap: TapState::Off,
            mouse_tap: TapState::Off,
            permission: PermissionState::Unknown,
            secure_input: false,
            relaunch_needed: false,
            session_active: true,
            hotkeys: SystemHotkeys::default(),
            input_method: false,
            stopped: false,
            layout_probe: None,
        }
    }

    /// Isthmus should be changing the system now.
    #[cfg_attr(
        all(not(target_os = "macos"), not(test)),
        expect(dead_code, reason = "nothing is applied off macOS")
    )]
    pub(crate) fn active(&self, owner: bool) -> bool {
        owner && self.settings.enabled && self.session_active && !self.stopped
    }
}

/// The status as the UI shows it.
pub(crate) fn assemble_status(state: &State, owner: bool, supported: bool) -> Status {
    let running = state.settings.enabled && owner && supported && !state.stopped;
    let tap = |s: TapState| if running { s } else { TapState::Off };
    let mut issues = Vec::new();
    if state.settings_unreadable {
        // First: it explains why everything else is off.
        issues.push(Issue::SettingsUnreadable);
    }
    issues.extend(state.hid.issues.iter().cloned());
    if state.relaunch_needed {
        issues.push(Issue::RelaunchNeeded);
    }
    if state.hid.restore_pending > 0 {
        issues.push(Issue::RestorePending {
            count: state.hid.restore_pending,
        });
    }
    Status {
        version: env!("CARGO_PKG_VERSION").to_owned(),
        enabled: state.settings.enabled,
        running,
        another_instance: !owner,
        permissions: Permissions {
            // A tap macOS let Isthmus install is the grant, whatever tccd's
            // answers lag behind at.
            accessibility: if state.keyboard_tap == TapState::Running
                || state.mouse_tap == TapState::Running
            {
                PermissionState::Granted
            } else {
                state.permission
            },
        },
        keyboard_tap: tap(state.keyboard_tap),
        mouse_tap: tap(state.mouse_tap),
        secure_input: state.secure_input,
        hid: HidStatus {
            backend: state.hid.backend,
            keyboards_mapped: state.hid.keyboards_mapped,
            mice_tuned: state.hid.mice_tuned,
        },
        front_app: state.front.clone(),
        hid_profile: state.hid_profile,
        issues,
    }
}

/// A device the settings remember that is not connected now.
fn remembered(id: &str, name: &str, kind: DeviceKind, layout: Layout) -> Device {
    Device {
        id: DeviceId(id.to_owned()),
        kind,
        name: name.to_owned(),
        manufacturer: String::new(),
        vendor_id: 0,
        product_id: 0,
        transport: String::new(),
        built_in: false,
        services: Vec::new(),
        detected_layout: layout,
        layout_confidence: Confidence::Low,
        via_kvm: false,
        has_mode_switch: false,
    }
}

/// The device lists: connected devices first, as the HID thread grouped
/// them, then the remembered ones that have settings of their own.
pub(crate) fn device_entries(hid: &HidSummary, settings: &Settings) -> Vec<DeviceEntry> {
    let layout_of = |device: &Device| match device.kind {
        DeviceKind::Keyboard => {
            let choice = settings
                .keyboard
                .device(device.id.as_str())
                .map_or(LayoutChoice::Auto, |d| d.layout);
            effective_layout(choice, device.detected_layout)
        }
        DeviceKind::Mouse | DeviceKind::Trackpad => device.detected_layout,
    };
    let connected: BTreeSet<&str> = hid.devices.iter().map(|d| d.id.as_str()).collect();
    let mut entries: Vec<DeviceEntry> = hid
        .devices
        .iter()
        .map(|device| DeviceEntry {
            device: device.clone(),
            connected: true,
            layout: layout_of(device),
            applied: device.services.iter().any(|s| hid.applied.contains(s)),
        })
        .collect();
    let mut away: Vec<Device> = settings
        .keyboard
        .devices
        .iter()
        .filter(|d| !connected.contains(d.id.as_str()))
        .map(|d| {
            let layout = if d.layout == LayoutChoice::Mac {
                Layout::Mac
            } else {
                Layout::Pc
            };
            remembered(&d.id, &d.name, DeviceKind::Keyboard, layout)
        })
        .chain(
            settings
                .mouse
                .devices
                .iter()
                .filter(|d| !connected.contains(d.id.as_str()))
                .map(|d| remembered(&d.id, &d.name, DeviceKind::Mouse, Layout::Pc)),
        )
        .collect();
    away.sort_by_key(|d| d.name.to_lowercase());
    entries.extend(away.into_iter().map(|device| DeviceEntry {
        layout: layout_of(&device),
        device,
        connected: false,
        applied: false,
    }));
    entries
}

/// The frontmost app with its class under the user's rules.
pub(crate) fn classified(
    bundle_id: String,
    name: String,
    pid: i32,
    settings: &Settings,
) -> FrontApp {
    let profile = context::classify(&bundle_id, &settings.keyboard.app_rules);
    FrontApp {
        bundle_id,
        name,
        pid,
        profile,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::settings::{KeyboardDeviceSettings, MouseDeviceSettings};

    fn running_state() -> State {
        let mut state = State::new(Settings {
            enabled: true,
            ..Settings::default()
        });
        state.keyboard_tap = TapState::Running;
        state.mouse_tap = TapState::Running;
        state
    }

    /// Running means enabled, owning the lock, on a supported platform and
    /// not shut down; while not running both taps read as off.
    #[test]
    fn the_status_runs_only_when_enabled_owned_supported_and_not_stopped() {
        let state = running_state();
        let status = assemble_status(&state, true, true);
        assert!(status.running && !status.another_instance);
        assert_eq!(status.keyboard_tap, TapState::Running);
        assert_eq!(status.version, env!("CARGO_PKG_VERSION"));

        let second = assemble_status(&state, false, true);
        assert!(!second.running && second.another_instance);
        assert_eq!(
            (second.keyboard_tap, second.mouse_tap),
            (TapState::Off, TapState::Off)
        );

        assert!(!assemble_status(&state, true, false).running);
        let mut stopped = running_state();
        stopped.stopped = true;
        assert!(!assemble_status(&stopped, true, true).running);
        let mut off = running_state();
        off.settings.enabled = false;
        assert!(!assemble_status(&off, true, true).running);
    }

    /// An unreadable settings file comes first, since it explains why
    /// Isthmus is off; then the HID side's issues, a needed relaunch and the
    /// count of changes still waiting to be put back.
    #[test]
    fn the_status_lists_unreadable_settings_hid_issues_a_needed_relaunch_and_pending_restores() {
        let mut state = running_state();
        state.settings_unreadable = true;
        state.hid.issues = vec![Issue::KarabinerActive];
        state.hid.restore_pending = 2;
        state.relaunch_needed = true;
        assert_eq!(
            assemble_status(&state, true, true).issues,
            vec![
                Issue::SettingsUnreadable,
                Issue::KarabinerActive,
                Issue::RelaunchNeeded,
                Issue::RestorePending { count: 2 }
            ]
        );
    }

    fn device(id: &str, kind: DeviceKind, services: Vec<u64>, layout: Layout) -> Device {
        Device {
            id: DeviceId(id.into()),
            kind,
            name: id.into(),
            manufacturer: String::new(),
            vendor_id: 0,
            product_id: 0,
            transport: "USB".into(),
            built_in: false,
            services,
            detected_layout: layout,
            layout_confidence: Confidence::Medium,
            via_kvm: false,
            has_mode_switch: false,
        }
    }

    /// Connected devices come first with the layout in effect (the user's
    /// choice over detection) and whether Isthmus's values are on any of
    /// their services; then disconnected devices with settings of their
    /// own, by name.
    #[test]
    fn device_lists_show_connected_then_remembered_devices() {
        let hid = HidSummary {
            devices: vec![
                device("kbd", DeviceKind::Keyboard, vec![10, 11], Layout::Mac),
                device("mouse", DeviceKind::Mouse, vec![20], Layout::Pc),
            ],
            applied: BTreeSet::from([11]),
            ..HidSummary::default()
        };
        let mut settings = Settings::default();
        settings.keyboard.devices = vec![
            KeyboardDeviceSettings {
                id: "kbd".into(),
                layout: LayoutChoice::Pc,
                ..KeyboardDeviceSettings::default()
            },
            KeyboardDeviceSettings {
                id: "away-kbd".into(),
                name: "Zed".into(),
                layout: LayoutChoice::Mac,
                ..KeyboardDeviceSettings::default()
            },
        ];
        settings.mouse.devices = vec![MouseDeviceSettings {
            id: "away-mouse".into(),
            name: "Alpha".into(),
            ..MouseDeviceSettings::default()
        }];
        let entries = device_entries(&hid, &settings);
        let summary: Vec<(&str, bool, Layout, bool)> = entries
            .iter()
            .map(|e| (e.device.id.as_str(), e.connected, e.layout, e.applied))
            .collect();
        assert_eq!(
            summary,
            vec![
                ("kbd", true, Layout::Pc, true),
                ("mouse", true, Layout::Pc, false),
                ("away-mouse", false, Layout::Pc, false),
                ("away-kbd", false, Layout::Mac, false),
            ]
        );
    }

    /// Without the instance lock, and after shutdown, active is false: a
    /// second Isthmus and a stopped one change nothing.
    #[test]
    fn only_an_owning_running_session_is_active() {
        let state = running_state();
        assert!(state.active(true));
        assert!(!state.active(false));
        let mut away = running_state();
        away.session_active = false;
        assert!(!away.active(true));
    }
}
