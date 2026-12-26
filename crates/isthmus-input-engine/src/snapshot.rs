//! Everything the tap callback reads, as one value.
//!
//! The service builds a snapshot whenever the settings, the app in front,
//! the devices or the user's hotkeys change, and replaces the old one
//! whole. The callback clones one `Arc` and never sees a half-changed
//! state. Building it is a plain function over plain data, so the rules it
//! holds (which mouse gets which profile, when keys are translated at all)
//! are tested on any host.

use std::collections::HashMap;

use isthmus_input_apps::AppProfile;
use isthmus_input_device::{Device, DeviceKind};
use isthmus_input_hidmap::HidProfile;
use isthmus_input_settings::{KeyboardStyle, MouseProfile, Settings, ShortcutGroups};

use crate::SystemHotkeys;

/// Everything the tap callback reads, replaced whole when anything changes.
/// The callback takes the read lock only to clone the `Arc`.
#[derive(Debug, Clone)]
pub struct TapSnapshot {
    /// Translate keys: Isthmus is on, the keyboard section is on, and at
    /// least one keyboard is in Windows style.
    pub keyboard: bool,
    /// Change wheel and side-button events: Isthmus and the mouse section
    /// are on.
    pub mouse: bool,
    pub app: AppProfile,
    pub hid_profile: HidProfile,
    pub groups: ShortcutGroups,
    pub hotkeys: SystemHotkeys,
    /// A lone Shift tap selects the previous input source: the setting is
    /// on and this user has an input method.
    pub shift_switches_input: bool,
    /// Holding the middle button and moving the mouse scrolls.
    pub drag_scroll: bool,
    /// The profile of a wheel event whose sender is not in `mouse_by_sender`.
    pub mouse_default: MouseProfile,
    /// Profiles by sending service registry id (CGEvent field 87).
    pub mouse_by_sender: HashMap<u64, MouseProfile>,
}

impl Default for TapSnapshot {
    /// Off: everything passes.
    fn default() -> Self {
        TapSnapshot {
            keyboard: false,
            mouse: false,
            app: AppProfile::default(),
            hid_profile: HidProfile::Positions,
            groups: ShortcutGroups::all(false),
            hotkeys: SystemHotkeys::default(),
            shift_switches_input: false,
            drag_scroll: false,
            mouse_default: MouseProfile::MAC,
            mouse_by_sender: HashMap::new(),
        }
    }
}

impl TapSnapshot {
    /// The profile of the mouse that sent an event, or the defaults for a
    /// sender the snapshot does not know.
    #[inline]
    pub fn profile_of(&self, sender: u64) -> &MouseProfile {
        self.mouse_by_sender
            .get(&sender)
            .unwrap_or(&self.mouse_default)
    }
}

/// The tap's view of everything: what to translate, for which app, and
/// each mouse's profile by the service that sends its events.
pub fn build_snapshot(
    active: bool,
    settings: &Settings,
    app: AppProfile,
    hid_profile: HidProfile,
    hotkeys: SystemHotkeys,
    input_method: bool,
    devices: &[Device],
) -> TapSnapshot {
    let any_windows_keyboard = devices
        .iter()
        .filter(|d| d.kind == DeviceKind::Keyboard)
        .any(|d| settings.keyboard.style_of(d.id.as_str()) == KeyboardStyle::Windows);
    let mut mouse_by_sender = HashMap::new();
    for device in devices {
        let profile = match device.kind {
            DeviceKind::Mouse => settings.mouse.profile_of(device.id.as_str()),
            // Never changed: an explicit Mac profile, not the defaults.
            DeviceKind::Trackpad => MouseProfile::MAC,
            DeviceKind::Keyboard => continue,
        };
        for service in &device.services {
            mouse_by_sender.insert(*service, profile);
        }
    }
    TapSnapshot {
        keyboard: active && settings.keyboard.enabled && any_windows_keyboard,
        mouse: active && settings.mouse.enabled,
        app,
        hid_profile,
        groups: settings.keyboard.groups,
        hotkeys,
        shift_switches_input: settings.keyboard.shift_switches_input && input_method,
        drag_scroll: settings.mouse.drag_scroll(),
        mouse_default: settings.mouse.defaults,
        mouse_by_sender,
    }
}

#[cfg(test)]
mod tests {
    use isthmus_input_device::{Confidence, DeviceId, Layout};
    use isthmus_input_settings::{KeyboardDeviceSettings, MouseDeviceSettings};

    use super::*;

    fn device(id: &str, kind: DeviceKind, services: Vec<u64>) -> Device {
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
            detected_layout: Layout::Pc,
            layout_confidence: Confidence::Medium,
            via_kvm: false,
            has_mode_switch: false,
        }
    }

    fn snapshot(active: bool, settings: &Settings, devices: &[Device]) -> TapSnapshot {
        build_snapshot(
            active,
            settings,
            AppProfile::default(),
            HidProfile::Windows,
            SystemHotkeys::default(),
            true,
            devices,
        )
    }

    /// Every service of a wheel mouse maps to that mouse's own profile,
    /// a trackpad's services to the Mac profile, and keyboards to
    /// nothing; an unknown sender falls back to the defaults.
    #[test]
    fn the_snapshot_maps_each_pointer_service_to_its_devices_profile() {
        let mut settings = Settings {
            enabled: true,
            ..Settings::default()
        };
        let mut slow = MouseProfile::WINDOWS;
        slow.pointer_speed = 4;
        settings.mouse.devices.push(MouseDeviceSettings {
            id: "mouse-a".into(),
            name: "A".into(),
            profile: slow,
            ..MouseDeviceSettings::default()
        });
        let devices = [
            device("mouse-a", DeviceKind::Mouse, vec![1, 2]),
            device("mouse-b", DeviceKind::Mouse, vec![3]),
            device("pad", DeviceKind::Trackpad, vec![4]),
            device("kbd", DeviceKind::Keyboard, vec![5]),
        ];
        let snap = snapshot(true, &settings, &devices);
        assert_eq!(snap.mouse_by_sender.get(&1), Some(&slow));
        assert_eq!(snap.mouse_by_sender.get(&2), Some(&slow));
        assert_eq!(snap.mouse_by_sender.get(&3), Some(&MouseProfile::WINDOWS));
        assert_eq!(snap.mouse_by_sender.get(&4), Some(&MouseProfile::MAC));
        assert_eq!(snap.mouse_by_sender.get(&5), None);
        assert_eq!(snap.mouse_default, settings.mouse.defaults);
        assert!(snap.mouse);
    }

    /// Keys are translated only while Isthmus is active, the keyboard
    /// section is on, and some connected keyboard is in Windows style.
    #[test]
    fn keys_are_translated_only_with_a_windows_style_keyboard_while_active() {
        let mut settings = Settings {
            enabled: true,
            ..Settings::default()
        };
        let keyboard = [device("kbd", DeviceKind::Keyboard, vec![5])];
        assert!(snapshot(true, &settings, &keyboard).keyboard);
        assert!(!snapshot(false, &settings, &keyboard).keyboard);
        assert!(!snapshot(true, &settings, &[]).keyboard);
        settings.keyboard.devices.push(KeyboardDeviceSettings {
            id: "kbd".into(),
            style: KeyboardStyle::Mac,
            ..KeyboardDeviceSettings::default()
        });
        assert!(!snapshot(true, &settings, &keyboard).keyboard);
        let off = snapshot(false, &settings, &keyboard);
        assert!(!off.mouse && !off.keyboard);
    }

    /// A wheel event from an unknown sender gets the default profile, a
    /// known one its own.
    #[test]
    fn unknown_senders_get_the_default_mouse_profile() {
        let mut snapshot = TapSnapshot {
            mouse_default: MouseProfile::MAC,
            ..TapSnapshot::default()
        };
        snapshot
            .mouse_by_sender
            .insert(0x1_0000_6091, MouseProfile::WINDOWS);
        assert_eq!(*snapshot.profile_of(0x1_0000_6091), MouseProfile::WINDOWS);
        assert_eq!(*snapshot.profile_of(7), MouseProfile::MAC);
    }
}
