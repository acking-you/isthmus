//! The contracts of the three steps, on fakes: no HID service is touched.

use std::path::PathBuf;

use isthmus_input_status::Issue;

use super::*;
use isthmus_input_device::Layout;
use isthmus_input_keys::usage;

const KB: u64 = 0x1000_013E4;
const MOUSE: u64 = 0x1000_06091;

fn service(registry_id: u64, keyboard: bool) -> HidService {
    HidService {
        registry_id,
        vendor_id: 0x046D,
        product_id: 0xC54D,
        location_id: 0x0013_3000,
        is_keyboard: keyboard,
        is_pointer: !keyboard,
        pointer_acceleration_type: MOUSE_ACCELERATION_TYPE.into(),
        ..HidService::default()
    }
}

/// (registry id, is a keyboard, values read back).
type Seen = (u64, bool, Vec<(PropKey, PropertyValue)>);

fn observed(entries: Vec<Seen>) -> BTreeMap<u64, Observed> {
    entries
        .into_iter()
        .map(|(rid, keyboard, values)| {
            (
                rid,
                Observed {
                    service: service(rid, keyboard),
                    values: values.into_iter().collect(),
                    publishes_linear: !keyboard,
                    system_modifier_keys: false,
                },
            )
        })
        .collect()
}

fn entry(rid: u64, key: PropKey, original: PropertyValue, applied: PropertyValue) -> JournalEntry {
    JournalEntry {
        registry_id: rid,
        vendor_id: 0x046D,
        product_id: 0xC54D,
        location_id: 0x0013_3000,
        key: key.name().into(),
        original,
        applied,
    }
}

fn journal(entries: Vec<JournalEntry>) -> Journal {
    Journal {
        version: Journal::VERSION,
        boot_session: "boot".into(),
        entries,
    }
}

fn mapping(pairs: &[(u64, u64)]) -> PropertyValue {
    PropertyValue::KeyMapping(pairs.to_vec())
}

fn intent(rid: u64, targets: Vec<(PropKey, PropertyValue)>) -> ServiceIntent {
    ServiceIntent {
        registry_id: rid,
        targets,
        role: None,
    }
}

/// A value already in place is not written again, whether it was read
/// back or, unreadable, is what the journal says Isthmus wrote; so a
/// reconcile on every hint never rewrites anything.
#[test]
fn values_already_in_place_are_not_rewritten() {
    let ours = mapping(&[(0x7_0000_00E0, 0x7_0000_00E7)]);
    let seen = observed(vec![
        (KB, true, vec![]),
        (
            MOUSE,
            false,
            vec![(PropKey::MouseAcceleration, PropertyValue::Number(65_536))],
        ),
    ]);
    let journal = journal(vec![entry(
        KB,
        PropKey::UserKeyMapping,
        PropertyValue::Absent,
        ours.clone(),
    )]);
    let intents = vec![
        intent(KB, vec![(PropKey::UserKeyMapping, ours)]),
        intent(
            MOUSE,
            vec![(PropKey::MouseAcceleration, PropertyValue::Number(65_536))],
        ),
    ];
    assert_eq!(
        diff(
            &intents,
            &seen,
            &journal,
            &BTreeSet::new(),
            &BTreeSet::new()
        ),
        vec![]
    );
}

/// An empty target mapping on a keyboard Isthmus never touched needs no
/// write (absent and empty map nothing alike), and mapping order never
/// counts as a difference.
#[test]
fn absent_and_empty_mappings_and_reordered_ones_are_the_same() {
    let a = mapping(&[(1, 2), (3, 4)]);
    let b = mapping(&[(3, 4), (1, 2)]);
    assert!(same_value(PropKey::UserKeyMapping, &a, &b));
    assert!(same_value(
        PropKey::UserKeyMapping,
        &PropertyValue::Absent,
        &mapping(&[])
    ));
    let seen = observed(vec![(KB, true, vec![])]);
    let intents = vec![intent(KB, vec![(PropKey::UserKeyMapping, mapping(&[]))])];
    assert_eq!(
        diff(
            &intents,
            &seen,
            &journal(vec![]),
            &BTreeSet::new(),
            &BTreeSet::new()
        ),
        vec![]
    );
}

/// A pointer service gets the linear flag before the gain, and each
/// write carries what the property held before as its original.
#[test]
fn pointer_writes_come_flag_first_with_their_originals() {
    let seen = observed(vec![(
        MOUSE,
        false,
        vec![
            (PropKey::LinearScaling, PropertyValue::Number(0)),
            (PropKey::MouseAcceleration, PropertyValue::Number(131_072)),
        ],
    )]);
    let intents = vec![intent(
        MOUSE,
        vec![
            (PropKey::MouseAcceleration, PropertyValue::Number(52_429)),
            (PropKey::LinearScaling, PropertyValue::Number(1)),
        ],
    )];
    let steps = diff(
        &intents,
        &seen,
        &journal(vec![]),
        &BTreeSet::new(),
        &BTreeSet::new(),
    );
    let keys: Vec<(PropKey, PropertyValue)> = steps
        .iter()
        .map(|s| match s {
            Step::Apply { key, original, .. } => (*key, original.clone()),
            other => panic!("unexpected {other:?}"),
        })
        .collect();
    assert_eq!(
        keys,
        vec![
            (PropKey::LinearScaling, PropertyValue::Number(0)),
            (PropKey::MouseAcceleration, PropertyValue::Number(131_072)),
        ]
    );
}

/// After a system-wide push (System Settings' tracking speed), an
/// unreadable value is no longer trusted to be ours and is rewritten.
#[test]
fn a_forced_key_is_rewritten_when_it_cannot_be_read_back() {
    let gain = PropertyValue::Number(65_536);
    let seen = observed(vec![(MOUSE, false, vec![])]);
    let journal = journal(vec![entry(
        MOUSE,
        PropKey::MouseAcceleration,
        PropertyValue::Absent,
        gain.clone(),
    )]);
    let intents = vec![intent(MOUSE, vec![(PropKey::MouseAcceleration, gain)])];
    assert!(
        diff(
            &intents,
            &seen,
            &journal,
            &BTreeSet::new(),
            &BTreeSet::new()
        )
        .is_empty()
    );
    let force = BTreeSet::from([PropKey::MouseAcceleration]);
    assert_eq!(
        diff(&intents, &seen, &journal, &force, &BTreeSet::new()).len(),
        1
    );
}

/// A journalled key the intent no longer lists goes back (switching a
/// keyboard to Mac style, a mouse to the system pointer), and a service
/// that is gone is forgotten rather than written.
#[test]
fn untargeted_keys_are_restored_and_vanished_services_forgotten() {
    let seen = observed(vec![(KB, true, vec![])]);
    let journal = journal(vec![
        entry(
            KB,
            PropKey::UserKeyMapping,
            PropertyValue::Absent,
            mapping(&[(1, 2)]),
        ),
        entry(
            KB,
            PropKey::FKeyMode,
            PropertyValue::Number(0),
            PropertyValue::Number(1),
        ),
        entry(
            MOUSE,
            PropKey::MouseAcceleration,
            PropertyValue::Number(131_072),
            PropertyValue::Number(65_536),
        ),
    ]);
    let steps = diff(&[], &seen, &journal, &BTreeSet::new(), &BTreeSet::new());
    assert!(
        matches!(&steps[0], Step::Restore { entry, current: None } if entry.key == "UserKeyMapping")
    );
    assert!(matches!(&steps[1], Step::Restore { entry, .. } if entry.key == "HIDFKeyMode"));
    assert_eq!(steps[2], Step::ForgetService { registry_id: MOUSE });
    assert_eq!(steps.len(), 3);
}

/// Restored values: an absent mapping becomes an empty array; a key
/// with a system-wide value takes that value over a stale original; the
/// original serves when the system-wide one cannot be read.
#[test]
fn restores_prefer_the_system_value_for_keys_macos_keeps_one_of() {
    assert_eq!(
        restore_value(
            "UserKeyMapping",
            &PropertyValue::Absent,
            &PropertyValue::Absent,
            None
        ),
        Some(mapping(&[]))
    );
    assert_eq!(
        restore_value(
            "HIDMouseAcceleration",
            &PropertyValue::Number(131_072),
            &PropertyValue::Absent,
            Some(98_304)
        ),
        Some(PropertyValue::Number(98_304))
    );
    assert_eq!(
        restore_value(
            "HIDMouseAcceleration",
            &PropertyValue::Number(131_072),
            &PropertyValue::Absent,
            None
        ),
        Some(PropertyValue::Number(131_072))
    );
    assert_eq!(
        restore_value(
            "HIDUseLinearScalingMouseAcceleration",
            &PropertyValue::Absent,
            &PropertyValue::Absent,
            None
        ),
        Some(PropertyValue::Number(0))
    );
    assert_eq!(
        restore_value(
            "SomethingNewer",
            &PropertyValue::Absent,
            &PropertyValue::Absent,
            None
        ),
        None
    );
}

/// A key mapping goes back to its original's modifier entries, while
/// every other source keeps what it holds now: an entry the user added
/// or changed with `hidutil` while Isthmus ran survives the restore, and
/// one the user removed meanwhile does not come back.
#[test]
fn a_restored_key_mapping_keeps_entries_someone_else_set_meanwhile() {
    let caps_to_escape = (usage::CAPS_LOCK, 0x7_0000_0029);
    let caps_to_control = (usage::CAPS_LOCK, usage::LEFT_CONTROL);
    let users_swap = (usage::LEFT_ALT, usage::LEFT_GUI);
    let ours = (usage::LEFT_CONTROL, usage::RIGHT_GUI);
    let key = PropKey::UserKeyMapping.name();
    assert_eq!(
        restore_value(
            key,
            &PropertyValue::Absent,
            &mapping(&[caps_to_escape, ours]),
            None
        ),
        Some(mapping(&[caps_to_escape]))
    );
    assert_eq!(
        restore_value(
            key,
            &mapping(&[caps_to_control, users_swap]),
            &mapping(&[caps_to_escape, ours]),
            None
        ),
        Some(mapping(&[caps_to_escape, users_swap]))
    );
    assert_eq!(
        restore_value(key, &mapping(&[caps_to_control]), &mapping(&[ours]), None),
        Some(mapping(&[]))
    );

    // The whole path: a keyboard with no mapping at start, the user's
    // CapsLock → Escape merged in by a later reconcile, then a quit.
    let e = entry(
        KB,
        PropKey::UserKeyMapping,
        PropertyValue::Absent,
        mapping(&[caps_to_escape, ours]),
    );
    let (mut io, mut sink) = (FakeIo::default(), FakeJournal::default());
    let steps = vec![Step::Restore {
        entry: e,
        current: Some(mapping(&[ours, caps_to_escape])),
    }];
    let report = execute(steps, &mut io, &mut sink, isthmus_input_journal::recover);
    assert_eq!(report.restored, 1);
    assert_eq!(
        io.values.get(&(KB, key.to_owned())),
        Some(&mapping(&[caps_to_escape]))
    );
}

/// A service that is both a keyboard and a pointer belongs to a keyboard
/// and a mouse device, and gets the key mapping and the Windows pointer
/// speed both, not only whichever device sorts first.
#[test]
fn a_service_that_is_keyboard_and_pointer_gets_both_intents() {
    let combo = HidService {
        product: "Wireless Touch Keyboard K400 Plus".into(),
        is_keyboard: true,
        is_pointer: true,
        ..service(KB, true)
    };
    let seen = BTreeMap::from([(
        KB,
        Observed {
            service: combo.clone(),
            values: BTreeMap::new(),
            publishes_linear: true,
            system_modifier_keys: false,
        },
    )]);
    let devices = device::group_services(&[combo]);
    let kinds: Vec<DeviceKind> = devices.iter().map(|d| d.kind).collect();
    assert_eq!(kinds, [DeviceKind::Keyboard, DeviceKind::Mouse]);
    let desired = Desired {
        active: true,
        settings: Settings::default(),
        hid_profile: HidProfile::Windows,
        display_scale: 1.0,
    };
    let none = journal(vec![]);
    let wanted = intents(&devices, &seen, &none, &desired);
    let steps = diff(&wanted, &seen, &none, &BTreeSet::new(), &BTreeSet::new());
    let keys: Vec<PropKey> = steps
        .iter()
        .map(|s| match s {
            Step::Apply { key, .. } => *key,
            other => panic!("unexpected {other:?}"),
        })
        .collect();
    assert_eq!(
        keys,
        [
            PropKey::UserKeyMapping,
            PropKey::LinearScaling,
            PropKey::MouseAcceleration
        ]
    );
    assert_eq!(
        in_place(&wanted, &ExecReport::default()),
        (BTreeSet::from([KB]), 1, 1)
    );
}

/// A Windows-style Apple keyboard gets its F-keys as F-keys over
/// Bluetooth (Apple's Bluetooth vendor id, 0x004C) as over USB (0x05AC);
/// another vendor's keyboard, whose F-keys already are, is not touched.
#[test]
fn apple_keyboards_get_standard_f_keys_over_bluetooth_and_usb() {
    let desired = Desired {
        active: true,
        settings: Settings::default(),
        hid_profile: HidProfile::Windows,
        display_scale: 1.0,
    };
    for (vendor_id, transport, f_keys) in [
        (0x004C, "Bluetooth", true),
        (0x05AC, "USB", true),
        (0x046D, "USB", false),
    ] {
        let keyboard = HidService {
            vendor_id,
            transport: transport.into(),
            product: "Magic Keyboard".into(),
            ..service(KB, true)
        };
        let seen = BTreeMap::from([(
            KB,
            Observed {
                service: keyboard.clone(),
                values: BTreeMap::new(),
                publishes_linear: false,
                system_modifier_keys: false,
            },
        )]);
        let devices = device::group_services(&[keyboard]);
        let wanted = intents(&devices, &seen, &journal(vec![]), &desired);
        let has_f_keys = wanted.iter().any(|i| {
            i.targets
                .contains(&(PropKey::FKeyMode, PropertyValue::Number(1)))
        });
        assert_eq!(has_f_keys, f_keys, "{vendor_id:#06x}");
    }
}

/// A write that failed last time is made again even when the value
/// cannot be read back and the journal says Isthmus wrote it: a refused
/// write never changed the property, so the journal cannot vouch for it.
#[test]
fn a_failed_write_of_an_unreadable_key_is_retried_rather_than_trusted() {
    let ours = mapping(&[(usage::LEFT_CONTROL, usage::RIGHT_GUI)]);
    let seen = observed(vec![(KB, true, vec![])]);
    let journal = journal(vec![entry(
        KB,
        PropKey::UserKeyMapping,
        PropertyValue::Absent,
        ours.clone(),
    )]);
    let intents = vec![intent(KB, vec![(PropKey::UserKeyMapping, ours)])];
    let none = BTreeSet::new();
    assert!(diff(&intents, &seen, &journal, &none, &BTreeSet::new()).is_empty());
    let retry = BTreeSet::from([(KB, PropKey::UserKeyMapping.name())]);
    let steps = diff(&intents, &seen, &journal, &none, &retry);
    assert!(
        matches!(
            &steps[..],
            [Step::Apply {
                key: PropKey::UserKeyMapping,
                ..
            }]
        ),
        "{steps:?}"
    );
}

/// A record the journal file cannot take is taken back in memory too,
/// so the same write asked for again fails again rather than finding
/// "nothing new to save" and going through with nothing on disk.
#[test]
fn a_record_that_cannot_be_saved_never_lets_a_later_write_through() {
    let missing = std::env::temp_dir()
        .join(format!("isthmus-no-such-dir-{}", std::process::id()))
        .join("journal.json");
    assert!(missing.parent().is_some_and(|dir| !dir.exists()));
    let before = vec![entry(
        KB,
        PropKey::UserKeyMapping,
        PropertyValue::Absent,
        mapping(&[(usage::LEFT_CONTROL, usage::RIGHT_GUI)]),
    )];
    let mut store = JournalStore::new(missing, journal(before.clone()), "boot".into());
    let mut io = FakeIo::default();
    for _ in 0..2 {
        let report = execute(
            vec![
                apply(
                    MOUSE,
                    PropKey::MouseAcceleration,
                    PropertyValue::Number(65_536),
                ),
                apply(KB, PropKey::UserKeyMapping, mapping(&[])),
            ],
            &mut io,
            &mut store,
            restore_if_unchanged,
        );
        assert_eq!(report.failed.len(), 2, "{report:?}");
    }
    assert!(io.log.is_empty(), "{:?}", io.log);
    assert_eq!(store.journal.entries, before);
}

#[derive(Default)]
struct FakeIo {
    log: Vec<String>,
    values: BTreeMap<(u64, String), PropertyValue>,
    refuse: bool,
    global: Option<i64>,
}

impl PropertyIo for FakeIo {
    fn read(&mut self, rid: u64, key: &str) -> Option<PropertyValue> {
        self.values.get(&(rid, key.to_owned())).cloned()
    }
    fn write(&mut self, rid: u64, key: &str, value: &PropertyValue) -> bool {
        self.log.push(format!("write {key}"));
        if !self.refuse {
            self.values.insert((rid, key.to_owned()), value.clone());
        }
        !self.refuse
    }
    fn global(&mut self, _key: &str) -> Option<i64> {
        self.global
    }
}

#[derive(Default)]
struct FakeJournal {
    log: Vec<String>,
    broken: bool,
}

impl JournalSink for FakeJournal {
    fn record(&mut self, entry: JournalEntry) -> Result<(), SaveError> {
        if self.broken {
            return Err(SaveError::Remove {
                path: PathBuf::from("journal.json"),
                source: std::io::ErrorKind::PermissionDenied.into(),
            });
        }
        self.log.push(format!("record {}", entry.key));
        Ok(())
    }
    fn forget(&mut self, _rid: u64, key: &str) {
        self.log.push(format!("forget {key}"));
    }
    fn forget_service(&mut self, rid: u64) {
        self.log.push(format!("forget service {rid}"));
    }
}

fn apply(rid: u64, key: PropKey, value: PropertyValue) -> Step {
    Step::Apply {
        service: service(rid, key == PropKey::UserKeyMapping),
        key,
        value,
        original: PropertyValue::Absent,
    }
}

fn restore_if_unchanged(entry: &JournalEntry, current: Option<&PropertyValue>) -> Option<Recovery> {
    match current {
        Some(now) if *now == entry.applied => Some(Recovery::Restore(entry.original.clone())),
        Some(_) => Some(Recovery::Leave),
        None => None,
    }
}

/// Every write is journalled first; when the journal cannot be saved the
/// property is not written at all, so a crash can never leave a change
/// the next start does not know about.
#[test]
fn writes_happen_only_after_the_journal_has_them() {
    let (mut io, mut sink) = (FakeIo::default(), FakeJournal::default());
    let report = execute(
        vec![apply(
            MOUSE,
            PropKey::MouseAcceleration,
            PropertyValue::Number(65_536),
        )],
        &mut io,
        &mut sink,
        restore_if_unchanged,
    );
    assert_eq!(sink.log, vec!["record HIDMouseAcceleration"]);
    assert_eq!(io.log, vec!["write HIDMouseAcceleration"]);
    assert_eq!(report.applied, 1);

    let (mut io, mut sink) = (
        FakeIo::default(),
        FakeJournal {
            broken: true,
            ..FakeJournal::default()
        },
    );
    let report = execute(
        vec![apply(
            MOUSE,
            PropKey::MouseAcceleration,
            PropertyValue::Number(65_536),
        )],
        &mut io,
        &mut sink,
        restore_if_unchanged,
    );
    assert!(io.log.is_empty());
    assert!(report.failed.contains(&(MOUSE, "HIDMouseAcceleration")));
}

/// A refused write, or one that reads back different, is a failure and
/// keeps the service out of the applied set and the counts.
#[test]
fn refused_or_unverified_writes_do_not_count_as_applied() {
    let (mut io, mut sink) = (
        FakeIo {
            refuse: true,
            ..FakeIo::default()
        },
        FakeJournal::default(),
    );
    let report = execute(
        vec![apply(
            MOUSE,
            PropKey::MouseAcceleration,
            PropertyValue::Number(65_536),
        )],
        &mut io,
        &mut sink,
        restore_if_unchanged,
    );
    let intents = vec![ServiceIntent {
        registry_id: MOUSE,
        targets: vec![],
        role: Some(Role::TunedPointer),
    }];
    assert_eq!(in_place(&intents, &report), (BTreeSet::new(), 0, 0));
    assert_eq!(
        in_place(&intents, &ExecReport::default()),
        (BTreeSet::from([MOUSE]), 0, 1)
    );
}

/// A restore writes back only over a value still as Isthmus left it (an
/// unreadable one counts as that), forgets the entry once written, keeps
/// it when the write fails, and leaves someone else's value alone.
#[test]
fn restores_respect_foreign_changes_and_keep_failures_journalled() {
    let ours = PropertyValue::Number(65_536);
    let e = entry(
        MOUSE,
        PropKey::MouseAcceleration,
        PropertyValue::Number(131_072),
        ours.clone(),
    );

    let (mut io, mut sink) = (FakeIo::default(), FakeJournal::default());
    let steps = vec![Step::Restore {
        entry: e.clone(),
        current: None,
    }];
    let report = execute(steps, &mut io, &mut sink, restore_if_unchanged);
    assert_eq!(report.restored, 1);
    assert_eq!(
        io.values.get(&(MOUSE, "HIDMouseAcceleration".into())),
        Some(&PropertyValue::Number(131_072))
    );
    assert_eq!(sink.log, vec!["forget HIDMouseAcceleration"]);

    let (mut io, mut sink) = (FakeIo::default(), FakeJournal::default());
    let steps = vec![Step::Restore {
        entry: e.clone(),
        current: Some(PropertyValue::Number(7)),
    }];
    let report = execute(steps, &mut io, &mut sink, restore_if_unchanged);
    assert_eq!((report.left, report.restored), (1, 0));
    assert!(io.log.is_empty());

    let (mut io, mut sink) = (
        FakeIo {
            refuse: true,
            ..FakeIo::default()
        },
        FakeJournal::default(),
    );
    let steps = vec![Step::Restore {
        entry: e,
        current: Some(ours),
    }];
    let report = execute(steps, &mut io, &mut sink, restore_if_unchanged);
    assert_eq!(report.restore_failed, 1);
    assert!(sink.log.is_empty());
}

/// Karabiner's virtual keyboard and System Settings modifier mappings
/// show as issues, the latter named by the device's name.
#[test]
fn karabiner_and_system_modifier_keys_become_issues() {
    let mut seen = observed(vec![(KB, true, vec![])]);
    if let Some(o) = seen.get_mut(&KB) {
        o.system_modifier_keys = true;
    }
    let mut karabiner = service(7, true);
    karabiner.manufacturer = "pqrs.org".into();
    seen.insert(
        7,
        Observed {
            service: karabiner,
            values: BTreeMap::new(),
            publishes_linear: false,
            system_modifier_keys: false,
        },
    );
    let device = Device {
        id: isthmus_input_device::DeviceId("kbd".into()),
        kind: DeviceKind::Keyboard,
        name: "Keychron K8".into(),
        manufacturer: String::new(),
        vendor_id: 0,
        product_id: 0,
        transport: "USB".into(),
        built_in: false,
        services: vec![KB],
        detected_layout: Layout::Mac,
        layout_confidence: isthmus_input_device::Confidence::Medium,
        via_kvm: false,
        has_mode_switch: false,
    };
    assert_eq!(
        device_issues(&[device], &seen),
        vec![
            Issue::KarabinerActive,
            Issue::SystemModifierKeys {
                device: "Keychron K8".into()
            }
        ]
    );
}

/// The user's layout choice wins over detection; Auto takes detection.
#[test]
fn a_chosen_layout_wins_over_the_detected_one() {
    assert_eq!(effective_layout(LayoutChoice::Pc, Layout::Mac), Layout::Pc);
    assert_eq!(
        effective_layout(LayoutChoice::Auto, Layout::Mac),
        Layout::Mac
    );
}

/// Probing a keyboard puts only that keyboard in Mac style (no
/// mapping), whether or not it had an entry, and leaves the saved
/// settings and every other keyboard as they were.
#[test]
fn a_probed_keyboard_alone_goes_unmapped() {
    let mut settings = Settings::default();
    settings.keyboard.devices.push(KeyboardDeviceSettings {
        id: "keyboard:usb:05ac:024f:loc=00112000".into(),
        style: KeyboardStyle::Windows,
        layout: LayoutChoice::Mac,
        ..Default::default()
    });
    let probed = with_keyboard_unmapped(settings.clone(), "keyboard:usb:05ac:024f:loc=00112000");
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

    let fresh = with_keyboard_unmapped(Settings::default(), "keyboard:new");
    assert_eq!(fresh.keyboard.style_of("keyboard:new"), KeyboardStyle::Mac);
    assert_eq!(settings.keyboard.devices.len(), 1);
}
