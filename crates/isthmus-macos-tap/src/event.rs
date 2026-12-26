//! Reading a `CGEvent` into the engine's terms and writing its answer
//! back: key phases, wheel fields, the sender, and the clock both use.

use isthmus_input_engine::{Fate, KeyPhase, ScrollEvent, TapSnapshot};
use isthmus_input_keys::{Flags, KeyCode, kc};
use isthmus_input_settings::MouseProfile;
use objc2_core_graphics::{
    CGEvent, CGEventField, CGEventSource, CGEventSourceStateID, CGEventType,
};

use crate::synth::field;

/// What happened to a key, from the event's type.
pub(crate) fn key_phase(ty: CGEventType) -> Option<KeyPhase> {
    match ty {
        CGEventType::KeyDown => Some(KeyPhase::Down),
        CGEventType::KeyUp => Some(KeyPhase::Up),
        CGEventType::FlagsChanged => Some(KeyPhase::FlagsChanged),
        _ => None,
    }
}

/// Buttons 4 and 5 (`kCGMouseEventButtonNumber` 3 and 4): the only other
/// buttons the mouse engine decides. The middle button and beyond pass.
pub(crate) const fn is_side_button(button: i64) -> bool {
    matches!(button, 3 | 4)
}

/// What becomes of the key event the callback holds, before any OS call.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Disposition {
    /// Returned as it is.
    Original,
    /// Returned with these flags: a modifier change edits the event in
    /// place, which keeps its characters right.
    OriginalWithFlags(Flags),
    /// Replaced by a new key event: a changed keycode needs a new event,
    /// because an event keeps the characters of the key it was made for.
    Replacement { keycode: KeyCode, flags: Flags },
    /// Swallowed.
    Nothing,
}

/// The disposition of a key event with `keycode` whose fate is `fate`.
pub(crate) fn disposition(keycode: KeyCode, fate: Fate) -> Disposition {
    match fate {
        Fate::Pass => Disposition::Original,
        Fate::Rewrite {
            keycode: new,
            flags,
        } if new == keycode => Disposition::OriginalWithFlags(flags),
        Fate::Rewrite {
            keycode: new,
            flags,
        } => Disposition::Replacement {
            keycode: new,
            flags,
        },
        Fate::Drop => Disposition::Nothing,
    }
}

/// One field write on a wheel event.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) enum FieldWrite {
    Int(CGEventField, i64),
    /// The fixed-point deltas, which are 16.16 numbers that CoreGraphics
    /// converts from a double.
    Double(CGEventField, f64),
}

/// The writes that give a wheel event new deltas, in the only order that
/// works: continuous off first, then the line deltas (setting one makes
/// macOS recompute the fixed-point and pixel deltas from it), then the
/// fixed-point and pixel deltas over what macOS computed.
pub(crate) fn scroll_writes(line: [i64; 2], fixed: [f64; 2], point: [i64; 2]) -> [FieldWrite; 7] {
    let [line_1, line_2] = line;
    let [fixed_1, fixed_2] = fixed;
    let [point_1, point_2] = point;
    [
        FieldWrite::Int(field::SCROLL_IS_CONTINUOUS, 0),
        FieldWrite::Int(field::SCROLL_LINE_1, line_1),
        FieldWrite::Int(field::SCROLL_LINE_2, line_2),
        FieldWrite::Double(field::SCROLL_FIXED_1, fixed_1),
        FieldWrite::Double(field::SCROLL_FIXED_2, fixed_2),
        FieldWrite::Int(field::SCROLL_POINT_1, point_1),
        FieldWrite::Int(field::SCROLL_POINT_2, point_2),
    ]
}

/// Applies `writes` to `event`, in order.
pub(crate) fn apply_writes(event: &CGEvent, writes: &[FieldWrite]) {
    for write in writes {
        match *write {
            FieldWrite::Int(written, value) => {
                CGEvent::set_integer_value_field(Some(event), written, value);
            }
            FieldWrite::Double(written, value) => {
                CGEvent::set_double_value_field(Some(event), written, value);
            }
        }
    }
}

/// The registry id of the HID service that sent `event` (field 87), 0 for
/// software. The field is a `uint64` that CoreGraphics hands out as an
/// `int64`; the cast takes the bits back.
pub(crate) fn sender_of(event: &CGEvent) -> u64 {
    CGEvent::integer_value_field(Some(event), field::SENDER_ID) as u64
}

/// Reads a wheel event into the engine's terms.
pub(crate) fn read_scroll(event: &CGEvent) -> ScrollEvent {
    let int = |read| CGEvent::integer_value_field(Some(event), read);
    let double = |read| CGEvent::double_value_field(Some(event), read);
    ScrollEvent {
        continuous: int(field::SCROLL_IS_CONTINUOUS) != 0,
        scroll_phase: int(field::SCROLL_PHASE),
        momentum_phase: int(field::SCROLL_MOMENTUM_PHASE),
        line: [int(field::SCROLL_LINE_1), int(field::SCROLL_LINE_2)],
        fixed: [double(field::SCROLL_FIXED_1), double(field::SCROLL_FIXED_2)],
        point: [int(field::SCROLL_POINT_1), int(field::SCROLL_POINT_2)],
        inverted: int(field::SCROLL_INVERTED) != 0,
        sender: sender_of(event),
        flags: Flags(CGEvent::flags(Some(event)).0),
    }
}

/// The profile of the mouse that sent an event, or the defaults for a
/// sender the snapshot does not know.
pub(crate) fn profile_of(snapshot: &TapSnapshot, sender: u64) -> &MouseProfile {
    snapshot
        .mouse_by_sender
        .get(&sender)
        .unwrap_or(&snapshot.mouse_default)
}

/// Nanoseconds since boot, not counting sleep: the clock for both key
/// events and watchdog ticks. Isthmus reads its own clock rather than the
/// event's timestamp because the unit of `CGEventTimestamp` on Apple silicon
/// is not settled (eventtap.md §3.4), and the engine compares the two.
pub(crate) fn monotonic_ns() -> u64 {
    let mut now = libc::timespec {
        tv_sec: 0,
        tv_nsec: 0,
    };
    // SAFETY: `now` is a valid, writable timespec for the call to fill.
    if unsafe { libc::clock_gettime(libc::CLOCK_UPTIME_RAW, &mut now) } != 0 {
        return 0;
    }
    let seconds = u64::try_from(now.tv_sec).unwrap_or(0);
    let nanos = u64::try_from(now.tv_nsec).unwrap_or(0);
    seconds.saturating_mul(1_000_000_000).saturating_add(nanos)
}

/// Whether either Alt (Option) key is physically down, for the switcher
/// watchdog: it must not depend on seeing the release, which Secure Input or
/// a disabled tap can hide.
pub(crate) fn physical_alt_down() -> bool {
    let state = CGEventSourceStateID::HIDSystemState;
    CGEventSource::key_state(state, kc::OPTION) || CGEventSource::key_state(state, kc::RIGHT_OPTION)
}

#[cfg(test)]
mod tests {
    use objc2_core_graphics::CGScrollEventUnit;

    use super::*;

    /// A rewrite that keeps the keycode edits the event in place; one that
    /// changes it needs a new event; pass and drop map straight through.
    #[test]
    fn rewrites_edit_in_place_only_when_the_keycode_stays() {
        let flags = Flags::COMMAND | Flags::DEV_LCMD;
        assert_eq!(
            disposition(
                kc::C,
                Fate::Rewrite {
                    keycode: kc::C,
                    flags
                }
            ),
            Disposition::OriginalWithFlags(flags)
        );
        assert_eq!(
            disposition(
                kc::HOME,
                Fate::Rewrite {
                    keycode: kc::LEFT,
                    flags
                }
            ),
            Disposition::Replacement {
                keycode: kc::LEFT,
                flags
            }
        );
        assert_eq!(disposition(kc::A, Fate::Pass), Disposition::Original);
        assert_eq!(disposition(kc::A, Fate::Drop), Disposition::Nothing);
    }

    /// Wheel deltas are written continuous first, then lines, then fixed
    /// point, then pixels: each line write makes macOS recompute the others.
    #[test]
    fn wheel_writes_go_line_then_fixed_then_pixels() {
        let writes = scroll_writes([1, 0], [3.0, 0.0], [30, 0]);
        let order: Vec<u32> = writes
            .iter()
            .map(|write| match *write {
                FieldWrite::Int(written, _) | FieldWrite::Double(written, _) => written.0,
            })
            .collect();
        assert_eq!(order, [88, 11, 12, 93, 94, 96, 97]);
        assert_eq!(writes[0], FieldWrite::Int(field::SCROLL_IS_CONTINUOUS, 0));
        assert_eq!(writes[3], FieldWrite::Double(field::SCROLL_FIXED_1, 3.0));
    }

    /// Why the order matters: setting a line delta overwrites the fixed and
    /// pixel deltas, so they must be written after it. Checked on an
    /// in-memory event; nothing is posted.
    #[test]
    fn setting_a_line_delta_recomputes_the_other_two() {
        let event = CGEvent::new_scroll_wheel_event2(None, CGScrollEventUnit::Line, 1, 1, 0, 0)
            .expect("an in-memory scroll event");
        CGEvent::set_double_value_field(Some(&event), field::SCROLL_FIXED_1, 3.0);
        CGEvent::set_integer_value_field(Some(&event), field::SCROLL_LINE_1, 1);
        assert_eq!(
            CGEvent::double_value_field(Some(&event), field::SCROLL_FIXED_1),
            1.0
        );
    }

    /// Applying the writes gives a notched-wheel event with exactly the
    /// engine's deltas, and reading it back yields them again.
    #[test]
    fn applied_wheel_writes_read_back_as_written() {
        let event = CGEvent::new_scroll_wheel_event2(None, CGScrollEventUnit::Pixel, 2, 7, 5, 0)
            .expect("an in-memory scroll event");
        apply_writes(&event, &scroll_writes([-1, 0], [-3.0, 0.0], [-30, 0]));
        let read = read_scroll(&event);
        assert!(!read.continuous);
        assert_eq!(read.line, [-1, 0]);
        assert_eq!(read.fixed, [-3.0, 0.0]);
        assert_eq!(read.point, [-30, 0]);
        assert_eq!(read.sender, 0, "software events have no sender");
    }

    /// Key event types map to phases; anything else is not a key.
    #[test]
    fn event_types_map_to_key_phases() {
        assert_eq!(key_phase(CGEventType::KeyDown), Some(KeyPhase::Down));
        assert_eq!(key_phase(CGEventType::KeyUp), Some(KeyPhase::Up));
        assert_eq!(
            key_phase(CGEventType::FlagsChanged),
            Some(KeyPhase::FlagsChanged)
        );
        assert_eq!(key_phase(CGEventType::ScrollWheel), None);
    }

    /// Only buttons 4 and 5 reach the mouse engine; the middle button and
    /// higher buttons pass.
    #[test]
    fn only_buttons_four_and_five_are_side_buttons() {
        assert!(is_side_button(3));
        assert!(is_side_button(4));
        assert!(!is_side_button(2));
        assert!(!is_side_button(5));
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
        assert_eq!(*profile_of(&snapshot, 0x1_0000_6091), MouseProfile::WINDOWS);
        assert_eq!(*profile_of(&snapshot, 7), MouseProfile::MAC);
    }

    /// The clock moves forward and is in nanoseconds since boot.
    #[test]
    fn the_monotonic_clock_moves_forward() {
        let first = monotonic_ns();
        let second = monotonic_ns();
        assert!(first > 0);
        assert!(second >= first);
    }
}
