//! macOS: ⌘C and ⌘V as events.

use objc2_core_graphics::{
    CGEvent, CGEventField, CGEventFlags, CGEventSource, CGEventSourceStateID, CGEventTapLocation,
};

use crate::{Keystroke, PressError};

/// `kVK_ANSI_C` and `kVK_ANSI_V`.
const KEY_C: u16 = 0x08;
const KEY_V: u16 = 0x09;

/// `kCGEventSourceUserData`.
const SOURCE_USER_DATA: CGEventField = CGEventField(42);

/// The key that types `letter` with ⌘ in the user's keyboard layout, such as
/// Dvorak, where C and V are elsewhere. A layout that has none keeps the
/// usual place.
fn key_for(source: Option<&CGEventSource>, letter: u8, usual: u16) -> u16 {
    /// The letters lie among the first 50 of the virtual key codes.
    const LETTERS: std::ops::Range<u16> = 0..50;
    let types = |keycode: u16| {
        let Some(event) = CGEvent::new_keyboard_event(source, keycode, true) else {
            return false;
        };
        CGEvent::set_flags(Some(&event), CGEventFlags::MaskCommand);
        let (mut length, mut unit) = (0, 0_u16);
        // SAFETY: room for one unit, as stated, and a valid length pointer.
        unsafe {
            CGEvent::keyboard_get_unicode_string(Some(&event), 1, &mut length, &mut unit);
        }
        length == 1 && unit == u16::from(letter)
    };
    if types(usual) {
        return usual;
    }
    LETTERS.into_iter().find(|&key| types(key)).unwrap_or(usual)
}

/// Posts ⌘C or ⌘V. The flags are set whole, so the shortcut's own keys,
/// still held down, do not turn it into another chord, and the events carry
/// Isthmus's tag, so its own tap leaves them alone.
pub(crate) fn press(keystroke: Keystroke) -> Result<(), PressError> {
    if !objc2_core_graphics::CGPreflightPostEventAccess() {
        return Err(PressError::NoAccessibility);
    }
    let source = CGEventSource::new(CGEventSourceStateID::Private);
    let keycode = match keystroke {
        Keystroke::Copy => key_for(source.as_deref(), b'c', KEY_C),
        Keystroke::Paste => key_for(source.as_deref(), b'v', KEY_V),
    };
    for down in [true, false] {
        let event = CGEvent::new_keyboard_event(source.as_deref(), keycode, down)
            .ok_or(PressError::NoEvent)?;
        CGEvent::set_flags(Some(&event), CGEventFlags::MaskCommand);
        CGEvent::set_integer_value_field(
            Some(&event),
            SOURCE_USER_DATA,
            isthmus_core::SYNTHETIC_EVENT_TAG,
        );
        CGEvent::post(CGEventTapLocation::SessionEventTap, Some(&event));
    }
    Ok(())
}
