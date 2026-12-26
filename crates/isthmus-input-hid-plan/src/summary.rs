//! What a reconcile made true, as the service and the status see it.

use std::collections::{BTreeMap, BTreeSet};

use isthmus_input_device::{Device, DeviceKind, HidService};
use isthmus_input_status::{HidBackend, Issue};

use crate::{ExecReport, Observed, Role, ServiceIntent};

/// What the HID thread last made true, for the status and the device
/// lists.
#[derive(Debug, Clone, PartialEq)]
pub struct HidSummary {
    /// Which client the HID thread has, if any.
    pub backend: HidBackend,
    /// Keyboard and pointer services, as read.
    pub services: Vec<HidService>,
    /// The services grouped into devices.
    pub devices: Vec<Device>,
    /// Registry ids of the services carrying Isthmus's mapping or speed.
    pub applied: BTreeSet<u64>,
    /// Keyboard services carrying a Windows mapping.
    pub keyboards_mapped: u32,
    /// Pointer services carrying a Windows speed.
    pub mice_tuned: u32,
    /// Karabiner, System Settings modifier keys.
    pub issues: Vec<Issue>,
    /// Journalled changes that could not be put back yet.
    pub restore_pending: u32,
}

impl Default for HidSummary {
    /// Nothing known yet.
    fn default() -> Self {
        HidSummary {
            backend: HidBackend::Unavailable,
            services: Vec::new(),
            devices: Vec::new(),
            applied: BTreeSet::new(),
            keyboards_mapped: 0,
            mice_tuned: 0,
            issues: Vec::new(),
            restore_pending: 0,
        }
    }
}

/// The registry ids carrying Isthmus's intent now, and the counts the
/// status shows: services whose intent has a role and whose writes all
/// took.
pub fn in_place(intents: &[ServiceIntent], report: &ExecReport) -> (BTreeSet<u64>, u32, u32) {
    let failed: BTreeSet<u64> = report.failed.iter().map(|(rid, _)| *rid).collect();
    let mut applied = BTreeSet::new();
    let (mut keyboards, mut pointers) = (0, 0);
    for intent in intents {
        let Some(role) = intent.role else { continue };
        if failed.contains(&intent.registry_id) {
            continue;
        }
        applied.insert(intent.registry_id);
        match role {
            Role::MappedKeyboard => keyboards += 1,
            Role::TunedPointer => pointers += 1,
        }
    }
    (applied, keyboards, pointers)
}

/// Karabiner-Elements' virtual keyboard: present when Karabiner has seized
/// keyboards, whose events then no longer pass through their own services.
pub fn is_karabiner_virtual(service: &HidService) -> bool {
    service.manufacturer == "pqrs.org" || service.product.starts_with("Karabiner")
}

/// The issues the services show: Karabiner's virtual keyboard, and System
/// Settings modifier mappings on a keyboard (named by its device).
pub fn device_issues(devices: &[Device], observed: &BTreeMap<u64, Observed>) -> Vec<Issue> {
    let mut issues = Vec::new();
    if observed.values().any(|o| is_karabiner_virtual(&o.service)) {
        issues.push(Issue::KarabinerActive);
    }
    for device in devices.iter().filter(|d| d.kind == DeviceKind::Keyboard) {
        let modified = device.services.iter().any(|rid| {
            observed
                .get(rid)
                .is_some_and(|o| o.service.is_keyboard && o.system_modifier_keys)
        });
        if modified {
            issues.push(Issue::SystemModifierKeys {
                device: device.name.clone(),
            });
        }
    }
    issues
}
