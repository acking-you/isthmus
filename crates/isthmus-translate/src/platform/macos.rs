//! macOS: the login Keychain and ⌘C and ⌘V as events.
//!
//! The Keychain is reached through Security's four `SecItem` functions,
//! declared here over the Core Foundation types of the pinned objc2 family.

use std::process::Command;
use std::ptr::NonNull;

use objc2_core_foundation::{CFBoolean, CFData, CFDictionary, CFRetained, CFString, CFType};
use objc2_core_graphics::{
    CGEvent, CGEventField, CGEventFlags, CGEventSource, CGEventSourceStateID, CGEventTapLocation,
};

use super::{App, Keystroke, PressError};
use crate::request::Key;
use crate::vault::{Vault, VaultError};

/// Whether this system has a translator.
pub const SUPPORTED: bool = true;

/// The item's service and account, as Keychain Access lists it.
const SERVICE: &str = "Isthmus translator";
const ACCOUNT: &str = "api-key";

type OsStatus = i32;
/// `errSecSuccess`.
const SUCCESS: OsStatus = 0;
/// `errSecItemNotFound`.
const NOT_FOUND: OsStatus = -25300;
/// `errSecDuplicateItem`.
const DUPLICATE: OsStatus = -25299;

#[link(name = "Security", kind = "framework")]
unsafe extern "C" {
    static kSecClass: &'static CFString;
    static kSecClassGenericPassword: &'static CFString;
    static kSecAttrService: &'static CFString;
    static kSecAttrAccount: &'static CFString;
    static kSecValueData: &'static CFString;
    static kSecReturnData: &'static CFString;

    fn SecItemCopyMatching(query: &CFDictionary, result: *mut *const CFType) -> OsStatus;
    fn SecItemAdd(attributes: &CFDictionary, result: *mut *const CFType) -> OsStatus;
    fn SecItemUpdate(query: &CFDictionary, changes: &CFDictionary) -> OsStatus;
    fn SecItemDelete(query: &CFDictionary) -> OsStatus;
    fn SecCopyErrorMessageString(
        status: OsStatus,
        reserved: *const std::ffi::c_void,
    ) -> *const CFString;
}

/// The login Keychain.
#[derive(Debug, Clone, Copy, Default)]
pub struct SystemVault;

/// The query for the one item, with `more` in it.
fn item(more: &[(&CFString, &CFType)]) -> CFRetained<CFDictionary<CFString, CFType>> {
    // SAFETY: constant strings Security exports for the process's life.
    let (class, password, service, account) = unsafe {
        (
            kSecClass,
            kSecClassGenericPassword,
            kSecAttrService,
            kSecAttrAccount,
        )
    };
    let (service_name, account_name) = (
        CFString::from_static_str(SERVICE),
        CFString::from_static_str(ACCOUNT),
    );
    let mut keys = vec![class, service, account];
    let mut values: Vec<&CFType> = vec![password, &service_name, &account_name];
    for (key, value) in more {
        keys.push(key);
        values.push(value);
    }
    CFDictionary::from_slices(&keys, &values)
}

/// `status` as a failure, with the system's sentence for it.
fn failure(status: OsStatus) -> VaultError {
    // SAFETY: any status is allowed; the string is returned retained.
    let text = unsafe {
        NonNull::new(SecCopyErrorMessageString(status, std::ptr::null()).cast_mut())
            .map(|text| CFRetained::from_raw(text))
    };
    let message = text.map_or_else(|| format!("status {status}"), |text| text.to_string());
    VaultError::Keychain { status, message }
}

impl Vault for SystemVault {
    fn load(&self) -> Result<Option<Key>, VaultError> {
        // SAFETY: a constant string.
        let query = item(&[(unsafe { kSecReturnData }, CFBoolean::new(true).as_ref())]);
        let mut found: *const CFType = std::ptr::null();
        // SAFETY: a valid query and out pointer; the result is retained.
        let status = unsafe { SecItemCopyMatching(query.as_opaque(), &mut found) };
        // SAFETY: null or an object this call retained for us.
        let found =
            NonNull::new(found.cast_mut()).map(|found| unsafe { CFRetained::from_raw(found) });
        match status {
            SUCCESS => Ok(found
                .and_then(|found| found.downcast::<CFData>().ok())
                .and_then(|data| String::from_utf8(data.to_vec()).ok())
                .and_then(|text| Key::new(&text))),
            NOT_FOUND => Ok(None),
            status => Err(failure(status)),
        }
    }

    fn save(&self, key: &Key) -> Result<(), VaultError> {
        let data = CFData::from_bytes(key.expose().as_bytes());
        // SAFETY: a constant string.
        let value: (&CFString, &CFType) = (unsafe { kSecValueData }, data.as_ref());
        // SAFETY: a valid dictionary; no result is asked for.
        let mut status = unsafe { SecItemAdd(item(&[value]).as_opaque(), std::ptr::null_mut()) };
        if status == DUPLICATE {
            let changes = CFDictionary::from_slices(&[value.0], &[value.1]);
            // SAFETY: valid dictionaries.
            status = unsafe { SecItemUpdate(item(&[]).as_opaque(), changes.as_opaque()) };
        }
        match status {
            SUCCESS => Ok(()),
            status => Err(failure(status)),
        }
    }

    fn forget(&self) -> Result<(), VaultError> {
        // SAFETY: a valid query.
        match unsafe { SecItemDelete(item(&[]).as_opaque()) } {
            SUCCESS | NOT_FOUND => Ok(()),
            status => Err(failure(status)),
        }
    }
}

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
pub(super) fn press(keystroke: Keystroke) -> Result<(), PressError> {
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

/// The input crate lists a Mac's apps.
pub(super) fn running_apps() -> Vec<App> {
    Vec::new()
}

pub(crate) fn without_window(_: &mut Command) {}
