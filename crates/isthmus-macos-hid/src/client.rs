//! The HID event-system client: which one this system gives, the private
//! functions it has, and the services it lists.

use std::ffi::c_void;
use std::ptr::{self, NonNull};

use isthmus_input_status::HidBackend;
use objc2_core_foundation::{
    CFArray, CFDictionary, CFNumber, CFRetained, CFRunLoop, CFString, CFType,
};
use objc2_io_kit::{IOHIDEventSystemClient, IOHIDServiceClient};
use tracing::{info, warn};

use crate::cf;

/// The private client type that may read and set service properties
/// without an entitlement.
const CLIENT_TYPE_PASSIVE: i32 = 2;

/// The Generic Desktop usage page, where keyboards and mice live.
pub(crate) const PAGE_GENERIC_DESKTOP: u32 = 0x01;
/// Generic Desktop Pointer: what some mice and every trackpad conform to.
pub(crate) const USAGE_POINTER: u32 = 0x01;
/// Generic Desktop Mouse.
pub(crate) const USAGE_MOUSE: u32 = 0x02;
/// Generic Desktop Keyboard; a keyboard's consumer-control service lists it
/// among its usage pairs too, so it gets the same mapping.
pub(crate) const USAGE_KEYBOARD: u32 = 0x06;

/// `IOHIDEventSystemClientCreateWithType(allocator, type, attributes)`.
type CreateWithTypeFn =
    unsafe extern "C" fn(*const c_void, i32, *const c_void) -> *mut IOHIDEventSystemClient;
/// `IOHIDServiceClientCallback(target, refcon, service)` (`hidobjcbase.h`).
type ServiceCallback = unsafe extern "C" fn(*mut c_void, *mut c_void, *mut IOHIDServiceClient);
/// `IOHIDEventSystemClientRegisterDeviceMatchingCallback`.
type RegisterMatchingFn =
    unsafe extern "C" fn(*mut IOHIDEventSystemClient, ServiceCallback, *mut c_void, *mut c_void);
/// `IOHIDServiceClientRegisterRemovalCallback`.
type RegisterRemovalFn =
    unsafe extern "C" fn(*mut IOHIDServiceClient, ServiceCallback, *mut c_void, *mut c_void);
/// `IOHIDEventSystemClientPropertyChangedCallback(target, context, key, value)`.
type PropertyCallback =
    unsafe extern "C" fn(*mut c_void, *mut c_void, *const CFString, *const CFType);
/// `IOHIDEventSystemClientRegisterPropertyChangedCallback`.
type RegisterPropertyFn = unsafe extern "C" fn(
    *mut IOHIDEventSystemClient,
    *const CFString,
    PropertyCallback,
    *mut c_void,
    *mut c_void,
);
/// `IOHIDEventSystemClientScheduleWithRunLoop(client, run loop, mode)`.
type ScheduleFn =
    unsafe extern "C" fn(*mut IOHIDEventSystemClient, *const CFRunLoop, *const CFString);
/// `IOHIDEventSystemClientSetMatchingMultiple(client, array of criteria)`.
type SetMatchingMultipleFn = unsafe extern "C" fn(*mut IOHIDEventSystemClient, *const CFArray);

#[link(name = "IOKit", kind = "framework")]
unsafe extern "C" {
    /// Declared here because `objc2-io-kit` panics when it returns NULL.
    fn IOHIDEventSystemClientCreateSimpleClient(
        allocator: *const c_void,
    ) -> *mut IOHIDEventSystemClient;
    /// Declared here because `objc2-io-kit` panics when it returns NULL.
    fn IOHIDServiceClientGetRegistryID(service: *mut IOHIDServiceClient) -> *const CFType;
}

/// The private event-system functions, where this system exports them.
/// Each is optional: a missing one turns off only what needs it.
#[derive(Clone, Copy)]
pub(crate) struct Spi {
    pub(crate) create_with_type: Option<CreateWithTypeFn>,
    pub(crate) register_matching: Option<RegisterMatchingFn>,
    pub(crate) register_removal: Option<RegisterRemovalFn>,
    pub(crate) register_property: Option<RegisterPropertyFn>,
    pub(crate) schedule: Option<ScheduleFn>,
    pub(crate) set_matching_multiple: Option<SetMatchingMultipleFn>,
}

impl Spi {
    /// Looks every function up once.
    fn load() -> Spi {
        // SAFETY: each symbol, where present, has the C signature Apple's
        // own IOKit headers (IOHIDEventSystemClientPrivate.h,
        // hidobjcbase.h) give it, which these function types spell out.
        unsafe {
            Spi {
                create_with_type: cf::function(c"IOHIDEventSystemClientCreateWithType")
                    .map(|p| std::mem::transmute::<*mut c_void, CreateWithTypeFn>(p.as_ptr())),
                register_matching: cf::function(
                    c"IOHIDEventSystemClientRegisterDeviceMatchingCallback",
                )
                .map(|p| std::mem::transmute::<*mut c_void, RegisterMatchingFn>(p.as_ptr())),
                register_removal: cf::function(c"IOHIDServiceClientRegisterRemovalCallback")
                    .map(|p| std::mem::transmute::<*mut c_void, RegisterRemovalFn>(p.as_ptr())),
                register_property: cf::function(
                    c"IOHIDEventSystemClientRegisterPropertyChangedCallback",
                )
                .map(|p| std::mem::transmute::<*mut c_void, RegisterPropertyFn>(p.as_ptr())),
                schedule: cf::function(c"IOHIDEventSystemClientScheduleWithRunLoop")
                    .map(|p| std::mem::transmute::<*mut c_void, ScheduleFn>(p.as_ptr())),
                set_matching_multiple: cf::function(c"IOHIDEventSystemClientSetMatchingMultiple")
                    .map(|p| std::mem::transmute::<*mut c_void, SetMatchingMultipleFn>(p.as_ptr())),
            }
        }
    }
}

/// One HID event-system client.
pub(crate) struct HidClient {
    pub(crate) client: CFRetained<IOHIDEventSystemClient>,
    /// Full for the Passive client, Limited for the public simple one.
    pub(crate) backend: HidBackend,
    /// The private functions this system has, for hot-plug and matching.
    pub(crate) spi: Spi,
}

impl HidClient {
    /// The Passive client, else the public simple one; `None` when the HID
    /// event system refuses both.
    ///
    /// The client is opened once per session, so a wrong fallback lasts until
    /// Isthmus restarts. A Passive client that lists nothing is not
    /// necessarily broken: the event system answers a match with no services
    /// with NULL rather than an empty list, which is what happens when no
    /// keyboard or mouse is attached at start (a desktop Mac whose KVM
    /// points at another computer). See [`keeps_passive`].
    pub(crate) fn open() -> Option<HidClient> {
        let spi = Spi::load();
        let Some(passive) = HidClient::open_passive(spi) else {
            info!("the private HID client is unavailable; pointer speed and hot-plug are limited");
            return HidClient::open_simple(spi);
        };
        let passive_lists = passive.client.services().is_some();
        // The simple client is asked only to judge a Passive client that
        // lists nothing, and only reads.
        let simple = if passive_lists {
            None
        } else {
            HidClient::open_simple(spi)
        };
        let simple_lists_input = simple.as_ref().is_some_and(HidClient::lists_input);
        if keeps_passive(passive_lists, simple_lists_input) {
            if !passive_lists {
                info!("no keyboard or pointer is attached yet; keeping the Passive HID client");
            }
            return Some(passive);
        }
        warn!(
            "the Passive HID client misses keyboards or pointers the simple client lists; \
             using the simple client, with pointer speed and hot-plug limited"
        );
        simple
    }

    /// The Passive client, narrowed to keyboards and pointers; `None` when
    /// this system lacks it or the event system refuses it.
    fn open_passive(spi: Spi) -> Option<HidClient> {
        let create = spi.create_with_type?;
        // SAFETY: NULL allocator and attributes are the documented
        // defaults; the result is +1 or NULL.
        let raw = NonNull::new(unsafe { create(ptr::null(), CLIENT_TYPE_PASSIVE, ptr::null()) })?;
        let opened = HidClient {
            // SAFETY: a +1 reference from a Create function.
            client: unsafe { CFRetained::from_raw(raw) },
            backend: HidBackend::Full,
            spi,
        };
        opened.match_keyboards_and_pointers();
        Some(opened)
    }

    /// The public simple client: every system has it, but it sees neither
    /// serial numbers nor the linear pointer flag.
    fn open_simple(spi: Spi) -> Option<HidClient> {
        // SAFETY: a NULL allocator is the default; the result is +1 or NULL.
        let raw = NonNull::new(unsafe { IOHIDEventSystemClientCreateSimpleClient(ptr::null()) })?;
        Some(HidClient {
            // SAFETY: a +1 reference from a Create function.
            client: unsafe { CFRetained::from_raw(raw) },
            backend: HidBackend::Limited,
            spi,
        })
    }

    /// Whether this client lists a keyboard, mouse or pointer service: what
    /// tells a Passive client that cannot see them from one that has
    /// nothing to see.
    fn lists_input(&self) -> bool {
        self.services().iter().any(|(_, service)| {
            [USAGE_KEYBOARD, USAGE_MOUSE, USAGE_POINTER]
                .into_iter()
                .any(|usage| service.conforms_to(PAGE_GENERIC_DESKTOP, usage))
        })
    }

    /// The client as the private C functions take it.
    pub(crate) fn raw(&self) -> *mut IOHIDEventSystemClient {
        CFRetained::as_ptr(&self.client).as_ptr()
    }

    /// Which client this is, for the status and for what it can set.
    pub(crate) fn backend(&self) -> HidBackend {
        self.backend
    }

    /// Hot-plug notifications need the private matching, removal and
    /// scheduling functions, and the Passive client.
    pub(crate) fn hot_plug(&self) -> bool {
        self.backend == HidBackend::Full
            && self.spi.register_matching.is_some()
            && self.spi.register_removal.is_some()
            && self.spi.schedule.is_some()
    }

    /// Narrows the client to keyboards, mice and pointers, so listing and
    /// matching skip the hundred-odd other services (audio, sensors).
    fn match_keyboards_and_pointers(&self) {
        let Some(set_matching) = self.spi.set_matching_multiple else {
            return;
        };
        let (page_key, usage_key) = (cf::string("DeviceUsagePage"), cf::string("DeviceUsage"));
        let page = CFNumber::new_i32(PAGE_GENERIC_DESKTOP.cast_signed());
        let criteria: Vec<CFRetained<CFDictionary<CFString, CFNumber>>> =
            [USAGE_KEYBOARD, USAGE_MOUSE, USAGE_POINTER]
                .into_iter()
                .map(|usage| {
                    let usage = CFNumber::new_i32(usage.cast_signed());
                    CFDictionary::from_slices(&[&*page_key, &*usage_key], &[&*page, &*usage])
                })
                .collect();
        let array = CFArray::from_retained_objects(&criteria);
        // SAFETY: the client is valid and the array holds matching
        // dictionaries; the client copies what it keeps.
        unsafe { set_matching(self.raw(), CFRetained::as_ptr(&array).as_ptr().cast()) };
    }

    /// Every service the client sees, with its registry id.
    pub(crate) fn services(&self) -> Vec<(u64, CFRetained<IOHIDServiceClient>)> {
        let Some(array) = self.client.services() else {
            return Vec::new();
        };
        // SAFETY: `IOHIDEventSystemClientCopyServices` returns an array of
        // `IOHIDServiceClientRef`.
        let typed: CFRetained<CFArray<IOHIDServiceClient>> =
            unsafe { CFRetained::cast_unchecked(array) };
        let mut out: Vec<(u64, CFRetained<IOHIDServiceClient>)> = typed
            .iter()
            .filter_map(|service| registry_id(&service).map(|rid| (rid, service)))
            .collect();
        out.sort_by_key(|(rid, _)| *rid);
        out
    }

    /// The system-wide value of a numeric key.
    pub(crate) fn global(&self, key: &str) -> Option<i64> {
        self.client
            .property(&cf::string(key))
            .and_then(|value| cf::as_i64(&value))
    }
}

/// Whether a Passive client is kept: when it lists services, and also when
/// it lists none and the simple client sees no keyboard or pointer either,
/// because then nothing is attached yet and the Passive client will see the
/// devices, with hot-plug, serial numbers and linear scaling, once they
/// come. Only a Passive client blind to input the simple client sees is
/// given up.
pub(crate) fn keeps_passive(passive_lists_services: bool, simple_lists_input: bool) -> bool {
    passive_lists_services || !simple_lists_input
}

/// A service's registry id, which the event-tap callback also sees as the
/// sender of each event (CGEvent field 87).
fn registry_id(service: &IOHIDServiceClient) -> Option<u64> {
    let raw = ptr::from_ref(service).cast_mut();
    // SAFETY: a valid service; the result is +0 (Get rule) or NULL.
    let value = unsafe { IOHIDServiceClientGetRegistryID(raw) };
    // SAFETY: a +0 CF object owned by the service, used before it returns.
    let value = unsafe { value.as_ref() }?;
    cf::as_i64(value).map(i64::cast_unsigned)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A Passive client that lists nothing is kept while the simple client
    /// sees no keyboard or pointer either (nothing attached at start, say
    /// behind a KVM switched away), and given up only when the simple client
    /// sees input the Passive one cannot.
    #[test]
    fn a_silent_passive_client_is_given_up_only_for_input_it_cannot_see() {
        assert!(keeps_passive(true, true));
        assert!(keeps_passive(true, false));
        assert!(keeps_passive(false, false));
        assert!(!keeps_passive(false, true));
    }
}
