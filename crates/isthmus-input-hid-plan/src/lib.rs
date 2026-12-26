//! What each HID service should carry, and getting it there safely.
//!
//! This crate decides which properties each keyboard and pointer service
//! gets, which writes and restores that takes, their order against the
//! journal, and what the result means for the status. It leaves the
//! properties themselves to whoever implements [`PropertyIo`] (the macOS
//! HID thread, or a fake in a test), and names no operating-system API, so
//! all of it is tested on any host.
//!
//! Reconciling is three steps, so the decisions are tested without IOKit:
//!
//! 1. [`intents`]: from the settings, the app profile and the devices, the
//!    values each service should carry (key mapping, F-key mode, pointer
//!    gain). A key a service should not carry is simply not listed.
//! 2. [`diff`]: against what the services hold now and what the journal
//!    says Isthmus wrote, the writes and restores still needed. Only
//!    differences are written, so reconciling is idempotent and may run on
//!    every hint (hot-plug, wake, a global property change).
//! 3. [`execute`]: each write is journalled, durably, before it is made and
//!    read back after; each restore puts back the first original (of a key
//!    mapping, only the modifier entries: the others stay as they are now),
//!    or the system-wide value for keys macOS keeps one of, and only over a
//!    value still as Isthmus left it.
//!
//! Reading a property back is not always possible (the keyboard filter does
//! not return `UserKeyMapping`), so an unreadable value is taken to be what
//! the journal says Isthmus wrote, or absent when Isthmus never wrote it.

mod store;
mod summary;
#[cfg(test)]
mod tests;

use std::collections::{BTreeMap, BTreeSet};

use isthmus_input_device::{self as device, Device, DeviceKind, HidService, Layout};
use isthmus_input_hidmap::{self as hidmap, HidProfile, KeyMapping};
use isthmus_input_journal::{Journal, JournalEntry, PropertyValue, Recovery, SaveError};
use isthmus_input_pointer::{self as pointer, PointerPlan};
use isthmus_input_settings::{
    FunctionKeys, KeyboardDeviceSettings, KeyboardStyle, LayoutChoice, Settings,
};
use tracing::{debug, warn};

pub use store::JournalStore;
pub use summary::{HidSummary, device_issues, in_place, is_karabiner_virtual};

/// The acceleration type under which linear pointer scaling works.
const MOUSE_ACCELERATION_TYPE: &str = "HIDMouseAcceleration";

/// The fixed-point value that switches pointer acceleration off (-1.0).
const RAW_ACCELERATION: i64 = -65_536;

/// The acceleration macOS ships with (0.6875), written back only when
/// neither the system-wide value nor a journalled original is known.
const FALLBACK_ACCELERATION: i64 = 45_056;

/// A property Isthmus writes. The order is the order of writes to one
/// service: the linear flag before the acceleration, because the pointer
/// filter rebuilds its accelerator on each and must see the flag first.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum PropKey {
    /// The per-keyboard modifier mapping.
    UserKeyMapping,
    /// F1–F12 as F-keys (1) or media keys (0) on Apple-vendor keyboards.
    FKeyMode,
    /// Linear pointer scaling (macOS 14+): acceleration off, gain as speed.
    LinearScaling,
    /// The pointer gain (linear) or curve index (otherwise), 16.16.
    MouseAcceleration,
}

impl PropKey {
    /// Every key, in write order.
    pub const ALL: [PropKey; 4] = [
        PropKey::UserKeyMapping,
        PropKey::FKeyMode,
        PropKey::LinearScaling,
        PropKey::MouseAcceleration,
    ];

    /// The HID property name.
    pub const fn name(self) -> &'static str {
        match self {
            PropKey::UserKeyMapping => "UserKeyMapping",
            PropKey::FKeyMode => "HIDFKeyMode",
            PropKey::LinearScaling => "HIDUseLinearScalingMouseAcceleration",
            PropKey::MouseAcceleration => "HIDMouseAcceleration",
        }
    }

    /// The key a journal entry names; `None` for one a newer Isthmus wrote.
    pub fn from_name(name: &str) -> Option<PropKey> {
        PropKey::ALL.into_iter().find(|key| key.name() == name)
    }

    /// Whether macOS keeps a system-wide value of this key (System Settings
    /// pushes it to every service). A restore prefers that value to the
    /// journalled original, which goes stale when the user moves the
    /// System Settings slider while Isthmus runs.
    pub const fn has_global(self) -> bool {
        match self {
            PropKey::UserKeyMapping => false,
            PropKey::FKeyMode | PropKey::LinearScaling | PropKey::MouseAcceleration => true,
        }
    }
}

/// What the HID thread should make true.
#[derive(Debug, Clone, PartialEq)]
pub struct Desired {
    /// Isthmus is on, owns the machine (instance lock), and the user's
    /// session is the active one. Off restores everything.
    pub active: bool,
    /// The keyboard and mouse sections, normalized.
    pub settings: Settings,
    /// The mapping Windows-style keyboards get now.
    pub hid_profile: HidProfile,
    /// The main display's panel pixels per point, which divides the Windows
    /// pointer gain (see [`isthmus_input_pointer::plan`]).
    pub display_scale: f64,
}

impl Desired {
    /// Nothing applied: what the HID thread starts from and what a restore
    /// leaves.
    pub fn inactive() -> Desired {
        Desired {
            active: false,
            settings: Settings::default(),
            hid_profile: HidProfile::Positions,
            display_scale: 1.0,
        }
    }
}

/// `settings` with keyboard `id` in Mac style, which gets no mapping: what
/// the HID side applies while that keyboard is probed.
pub fn with_keyboard_unmapped(mut settings: Settings, id: &str) -> Settings {
    match settings.keyboard.devices.iter_mut().find(|d| d.id == id) {
        Some(device) => device.style = KeyboardStyle::Mac,
        None => settings.keyboard.devices.push(KeyboardDeviceSettings {
            id: id.to_owned(),
            style: KeyboardStyle::Mac,
            ..Default::default()
        }),
    }
    settings
}

/// One service as reconciling sees it now.
#[derive(Debug, Clone, PartialEq)]
pub struct Observed {
    /// Identity and kind, read when the service appeared.
    pub service: HidService,
    /// Values read back, by key; a key missing here could not be read.
    pub values: BTreeMap<PropKey, PropertyValue>,
    /// The service itself publishes `HIDUseLinearScalingMouseAcceleration`
    /// (macOS 14+, and a client that may see it).
    pub publishes_linear: bool,
    /// System Settings › Modifier Keys has a mapping on this service.
    pub system_modifier_keys: bool,
}

/// Why a service counts in the status, when its intent is in place.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Role {
    /// It carries a Windows key mapping.
    MappedKeyboard,
    /// It carries a Windows pointer speed, or acceleration off.
    TunedPointer,
}

/// The values one service should carry.
#[derive(Debug, Clone, PartialEq)]
pub struct ServiceIntent {
    /// The service, as the event system and the journal name it.
    pub registry_id: u64,
    /// Values by key, in write order. A key not listed goes back to what it
    /// was before Isthmus wrote it.
    pub targets: Vec<(PropKey, PropertyValue)>,
    /// How the service counts in the status once its targets are in place.
    pub role: Option<Role>,
}

/// The layout a keyboard is treated as: the user's choice, else detection.
pub fn effective_layout(choice: LayoutChoice, detected: Layout) -> Layout {
    match choice {
        LayoutChoice::Mac => Layout::Mac,
        LayoutChoice::Pc => Layout::Pc,
        LayoutChoice::Auto => detected,
    }
}

/// Step 1: what every observed service should carry.
pub fn intents(
    devices: &[Device],
    observed: &BTreeMap<u64, Observed>,
    journal: &Journal,
    desired: &Desired,
) -> Vec<ServiceIntent> {
    let keyboard_on = desired.active && desired.settings.keyboard.enabled;
    let mouse_on = desired.active && desired.settings.mouse.enabled;
    let mut out = Vec::new();
    for device in devices {
        let id = device.id.as_str();
        match device.kind {
            DeviceKind::Keyboard => {
                let keyboard = &desired.settings.keyboard;
                let style = if keyboard_on {
                    keyboard.style_of(id)
                } else {
                    KeyboardStyle::Mac
                };
                let own = keyboard.device(id);
                let layout = effective_layout(
                    own.map_or(LayoutChoice::Auto, |d| d.layout),
                    device.detected_layout,
                );
                let function_keys = own.map_or(FunctionKeys::Standard, |d| d.function_keys);
                let ours = hidmap::key_mapping(style, layout, desired.hid_profile);
                for rid in &device.services {
                    let Some(seen) = observed.get(rid).filter(|o| o.service.is_keyboard) else {
                        continue;
                    };
                    let mut targets = Vec::new();
                    if style == KeyboardStyle::Windows {
                        let current = current_mapping(seen, journal);
                        let merged = hidmap::merge(&current, &ours);
                        targets.push((PropKey::UserKeyMapping, mapping_value(&merged)));
                        // Apple's keyboards (and the clones that borrow its
                        // vendor id) send media keys on F1–F12 unless told
                        // not to, over USB and Bluetooth alike.
                        if function_keys == FunctionKeys::Standard
                            && device::is_apple_vendor(seen.service.vendor_id)
                        {
                            targets.push((PropKey::FKeyMode, PropertyValue::Number(1)));
                        }
                    }
                    let role = (style == KeyboardStyle::Windows && !ours.is_empty())
                        .then_some(Role::MappedKeyboard);
                    out.push(ServiceIntent {
                        registry_id: *rid,
                        targets,
                        role,
                    });
                }
            }
            DeviceKind::Mouse => {
                for rid in &device.services {
                    let Some(seen) = observed.get(rid).filter(|o| o.service.is_pointer) else {
                        continue;
                    };
                    let plan = if mouse_on {
                        let profile = desired.settings.mouse.profile_of(id);
                        pointer::plan(&profile, supports_linear(seen), desired.display_scale)
                    } else {
                        PointerPlan::System
                    };
                    out.push(pointer_intent(*rid, plan));
                }
            }
            // Trackpads and the Magic Mouse are shown, never changed; any
            // journalled value on them goes back.
            DeviceKind::Trackpad => {}
        }
    }
    out
}

/// Linear pointer scaling works only on a service that publishes the flag
/// and accelerates as a mouse; trackpads use another acceleration key.
pub fn supports_linear(seen: &Observed) -> bool {
    seen.publishes_linear && seen.service.pointer_acceleration_type == MOUSE_ACCELERATION_TYPE
}

/// The targets of a pointer plan, linear flag first.
pub fn pointer_intent(registry_id: u64, plan: PointerPlan) -> ServiceIntent {
    let (targets, role) = match plan {
        PointerPlan::System => (Vec::new(), None),
        PointerPlan::Linear { gain } => (
            vec![
                (PropKey::LinearScaling, PropertyValue::Number(1)),
                (
                    PropKey::MouseAcceleration,
                    PropertyValue::Number(i64::from(pointer::to_fixed(gain))),
                ),
            ],
            Some(Role::TunedPointer),
        ),
        PointerPlan::Raw => (
            vec![(
                PropKey::MouseAcceleration,
                PropertyValue::Number(RAW_ACCELERATION),
            )],
            Some(Role::TunedPointer),
        ),
    };
    ServiceIntent {
        registry_id,
        targets,
        role,
    }
}

/// The key mapping a keyboard service holds now, as far as Isthmus can
/// tell: read back, else what Isthmus last wrote, else nothing.
fn current_mapping(seen: &Observed, journal: &Journal) -> Vec<KeyMapping> {
    seen.values
        .get(&PropKey::UserKeyMapping)
        .or_else(|| {
            journal_entry(
                journal,
                seen.service.registry_id,
                PropKey::UserKeyMapping.name(),
            )
            .map(|e| &e.applied)
        })
        .map_or_else(Vec::new, key_mappings)
}

/// The entries of a `UserKeyMapping` value; none for an absent one, or for a
/// value that is not a key mapping at all.
fn key_mappings(value: &PropertyValue) -> Vec<KeyMapping> {
    match value {
        PropertyValue::KeyMapping(pairs) => pairs
            .iter()
            .map(|&(src, dst)| KeyMapping { src, dst })
            .collect(),
        PropertyValue::Absent | PropertyValue::Number(_) => Vec::new(),
    }
}

/// `mappings` as the `UserKeyMapping` value to write.
fn mapping_value(mappings: &[KeyMapping]) -> PropertyValue {
    PropertyValue::KeyMapping(mappings.iter().map(|m| (m.src, m.dst)).collect())
}

fn journal_entry<'a>(
    journal: &'a Journal,
    registry_id: u64,
    key: &str,
) -> Option<&'a JournalEntry> {
    journal
        .entries
        .iter()
        .find(|e| e.registry_id == registry_id && e.key == key)
}

/// Whether two values of `key` are the same setting. An absent key mapping
/// and an empty one are the same (the filter maps nothing either way), and
/// mapping order does not matter, so a reordering read-back never causes a
/// rewrite.
pub fn same_value(key: PropKey, a: &PropertyValue, b: &PropertyValue) -> bool {
    match key {
        PropKey::UserKeyMapping => mapping_set(a) == mapping_set(b),
        PropKey::FKeyMode | PropKey::LinearScaling | PropKey::MouseAcceleration => a == b,
    }
}

fn mapping_set(value: &PropertyValue) -> Option<BTreeSet<(u64, u64)>> {
    match value {
        PropertyValue::Absent => Some(BTreeSet::new()),
        PropertyValue::KeyMapping(pairs) => Some(pairs.iter().copied().collect()),
        PropertyValue::Number(_) => None,
    }
}

/// One change reconciling still needs.
#[derive(Debug, Clone, PartialEq)]
pub enum Step {
    /// Journal, then write `value`. `original` is what the property holds
    /// now (absent when unreadable); the journal keeps the first original.
    Apply {
        service: HidService,
        key: PropKey,
        value: PropertyValue,
        original: PropertyValue,
    },
    /// Put back what the journal entry says, if the property is still as
    /// Isthmus left it. `current` is the read-back, `None` if unreadable.
    Restore {
        entry: JournalEntry,
        current: Option<PropertyValue>,
    },
    /// The service is gone and took its properties with it.
    ForgetService { registry_id: u64 },
}

/// Step 2: the writes and restores needed to make the observed services
/// carry their intents. `force` names keys whose unreadable values must not
/// be trusted to be what Isthmus wrote: a system-wide push (System Settings,
/// another tool) has just overwritten them on every service. `retry` names
/// the (service, key) writes that failed last time ([`ExecReport::failed`]):
/// the journal may say Isthmus wrote them although the property never
/// changed, so an unreadable one is written again rather than trusted.
pub fn diff(
    intents: &[ServiceIntent],
    observed: &BTreeMap<u64, Observed>,
    journal: &Journal,
    force: &BTreeSet<PropKey>,
    retry: &BTreeSet<(u64, &'static str)>,
) -> Vec<Step> {
    let mut steps = Vec::new();
    for (rid, seen) in observed {
        // A service that is both a keyboard and a pointer (a combo receiver,
        // a Bluetooth keyboard with a touchpad, a mouse with a keyboard
        // collection) belongs to two devices and has an intent from each: it
        // carries the targets of both. Their keys never overlap.
        let targets: Vec<&(PropKey, PropertyValue)> = intents
            .iter()
            .filter(|i| i.registry_id == *rid)
            .flat_map(|i| &i.targets)
            .collect();
        for key in PropKey::ALL {
            let entry = journal_entry(journal, *rid, key.name());
            let read = seen.values.get(&key);
            match targets.iter().find(|(k, _)| *k == key) {
                Some((_, target)) => {
                    let in_place = match (read, entry) {
                        (Some(now), _) => same_value(key, now, target),
                        (None, _) if force.contains(&key) => false,
                        (None, _) if retry.contains(&(*rid, key.name())) => false,
                        (None, Some(entry)) => same_value(key, &entry.applied, target),
                        (None, None) => same_value(key, &PropertyValue::Absent, target),
                    };
                    if !in_place {
                        steps.push(Step::Apply {
                            service: seen.service.clone(),
                            key,
                            value: target.clone(),
                            original: read.cloned().unwrap_or(PropertyValue::Absent),
                        });
                    }
                }
                None => {
                    if let Some(entry) = entry {
                        steps.push(Step::Restore {
                            entry: entry.clone(),
                            current: read.cloned(),
                        });
                    }
                }
            }
        }
        // Keys a newer Isthmus journalled go back too: this one writes none
        // of them.
        for entry in journal.entries.iter().filter(|e| e.registry_id == *rid) {
            if PropKey::from_name(&entry.key).is_none() {
                steps.push(Step::Restore {
                    entry: entry.clone(),
                    current: None,
                });
            }
        }
    }
    let gone: BTreeSet<u64> = journal
        .entries
        .iter()
        .map(|e| e.registry_id)
        .filter(|rid| !observed.contains_key(rid))
        .collect();
    steps.extend(
        gone.into_iter()
            .map(|registry_id| Step::ForgetService { registry_id }),
    );
    steps
}

/// Restores for every journalled entry: what a restore-all and a crash
/// recovery do. Entries of services that are gone are forgotten.
pub fn restore_everything(observed: &BTreeMap<u64, Observed>, journal: &Journal) -> Vec<Step> {
    diff(&[], observed, journal, &BTreeSet::new(), &BTreeSet::new())
}

/// The value a restore writes for `key`, given its journalled original and
/// its value now (`current`, what Isthmus wrote when it cannot be read).
///
/// A key mapping gets the original's entries for the modifier sources back,
/// and keeps every other source's entries as they are now: those belong to
/// someone else, who may have changed them while Isthmus ran, and putting
/// back the original whole would undo that. It is always an array (an
/// empty one for nothing: a property cannot be unset). A key macOS keeps a
/// system-wide value of goes back to that value when it can be read, else
/// to the original, else to macOS's default.
pub fn restore_value(
    key: &str,
    original: &PropertyValue,
    current: &PropertyValue,
    global: Option<i64>,
) -> Option<PropertyValue> {
    let fallback = |prop: PropKey| match prop {
        PropKey::MouseAcceleration => FALLBACK_ACCELERATION,
        // Linear scaling and the F-key mode are off by default.
        PropKey::UserKeyMapping | PropKey::FKeyMode | PropKey::LinearScaling => 0,
    };
    match PropKey::from_name(key) {
        Some(PropKey::UserKeyMapping) => {
            let ours_before: Vec<KeyMapping> = key_mappings(original)
                .into_iter()
                .filter(|m| hidmap::is_managed_source(m.src))
                .collect();
            let restored = hidmap::merge(&key_mappings(current), &ours_before);
            Some(mapping_value(&restored))
        }
        Some(prop @ (PropKey::FKeyMode | PropKey::LinearScaling | PropKey::MouseAcceleration)) => {
            let value = match (global, original) {
                (Some(global), _) => global,
                (None, PropertyValue::Number(n)) => *n,
                (None, PropertyValue::Absent | PropertyValue::KeyMapping(_)) => fallback(prop),
            };
            Some(PropertyValue::Number(value))
        }
        // A key a newer Isthmus wrote goes back to its original, when there
        // is one to write.
        None => match original {
            PropertyValue::Absent => None,
            other => Some(other.clone()),
        },
    }
}

/// Reads and writes HID properties of live services.
pub trait PropertyIo {
    /// The current value, `None` when it cannot be read.
    fn read(&mut self, registry_id: u64, key: &str) -> Option<PropertyValue>;
    /// Writes `value`; whether the event system accepted it.
    fn write(&mut self, registry_id: u64, key: &str, value: &PropertyValue) -> bool;
    /// The system-wide value of `key`, if any.
    fn global(&mut self, key: &str) -> Option<i64>;
}

/// Where journal changes go. Recording must be durable before it returns
/// `Ok`: the property write follows only then.
pub trait JournalSink {
    /// Notes that `entry.key` is about to become `entry.applied`, on disk.
    fn record(&mut self, entry: JournalEntry) -> Result<(), SaveError>;
    /// The property is back (or someone else owns it now).
    fn forget(&mut self, registry_id: u64, key: &str);
    /// The service is gone, with every property Isthmus set on it.
    fn forget_service(&mut self, registry_id: u64);
}

/// The decision a restore follows (normally [`isthmus_input_journal::recover`]):
/// passed in so the execution order is tested on its own.
pub type Decide = fn(&JournalEntry, Option<&PropertyValue>) -> Option<Recovery>;

/// What [`execute`] did.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ExecReport {
    /// Writes made and, where readable, verified.
    pub applied: u32,
    /// Properties put back.
    pub restored: u32,
    /// Restores skipped because someone else changed the value meanwhile.
    pub left: u32,
    /// (registry id, key) of writes that did not take, or were not made
    /// because the journal could not be saved first.
    pub failed: BTreeSet<(u64, &'static str)>,
    /// Restores that could not be written; their entries stay journalled.
    pub restore_failed: u32,
}

/// Step 3: carries out `steps` in order.
pub fn execute(
    steps: Vec<Step>,
    io: &mut impl PropertyIo,
    journal: &mut impl JournalSink,
    decide: Decide,
) -> ExecReport {
    let mut report = ExecReport::default();
    for step in steps {
        match step {
            Step::Apply {
                service,
                key,
                value,
                original,
            } => {
                let entry = JournalEntry {
                    registry_id: service.registry_id,
                    vendor_id: service.vendor_id,
                    product_id: service.product_id,
                    location_id: service.location_id,
                    key: key.name().to_owned(),
                    original,
                    applied: value.clone(),
                };
                if let Err(error) = journal.record(entry) {
                    warn!(
                        ?error,
                        key = key.name(),
                        "not writing a property the journal could not record"
                    );
                    report.failed.insert((service.registry_id, key.name()));
                    continue;
                }
                if !io.write(service.registry_id, key.name(), &value) {
                    warn!(
                        registry_id = service.registry_id,
                        key = key.name(),
                        "the HID event system refused a property"
                    );
                    report.failed.insert((service.registry_id, key.name()));
                    continue;
                }
                match io.read(service.registry_id, key.name()) {
                    Some(now) if !same_value(key, &now, &value) => {
                        warn!(
                            registry_id = service.registry_id,
                            key = key.name(),
                            "a written property reads back different"
                        );
                        report.failed.insert((service.registry_id, key.name()));
                    }
                    Some(_) | None => report.applied += 1,
                }
            }
            Step::Restore { entry, current } => {
                // Unreadable means "as Isthmus left it": recovery must not
                // depend on read-back, which some drivers never offer.
                let current = current.unwrap_or_else(|| entry.applied.clone());
                match decide(&entry, Some(&current)) {
                    Some(Recovery::Restore(original)) => {
                        let global = PropKey::from_name(&entry.key)
                            .filter(|k| k.has_global())
                            .and_then(|_| io.global(&entry.key));
                        match restore_value(&entry.key, &original, &current, global) {
                            // Nothing this build can write back (a newer
                            // key that was unset): keeping it would only
                            // show as pending forever.
                            None => {
                                journal.forget(entry.registry_id, &entry.key);
                                report.left += 1;
                            }
                            Some(value) if io.write(entry.registry_id, &entry.key, &value) => {
                                journal.forget(entry.registry_id, &entry.key);
                                report.restored += 1;
                            }
                            Some(_) => {
                                warn!(registry_id = entry.registry_id, key = %entry.key, "could not restore a property; it stays journalled");
                                report.restore_failed += 1;
                            }
                        }
                    }
                    Some(Recovery::Leave) => {
                        debug!(registry_id = entry.registry_id, key = %entry.key, "someone else changed a property; leaving it");
                        journal.forget(entry.registry_id, &entry.key);
                        report.left += 1;
                    }
                    None => journal.forget(entry.registry_id, &entry.key),
                }
            }
            Step::ForgetService { registry_id } => journal.forget_service(registry_id),
        }
    }
    report
}
