//! Reading and writing the properties of live services, and the two jobs
//! that need no thread: listing the services and recovering a journal.

use std::collections::BTreeMap;

use isthmus_input_device::HidService;
use isthmus_input_hid_plan::{
    self as devices, ExecReport, JournalStore, Observed, PropKey, PropertyIo,
};
use isthmus_input_journal::{self as journal, PropertyValue};
use isthmus_input_status::HidBackend;
use objc2_core_foundation::{CFDictionary, CFRetained};
use objc2_io_kit::{
    IOHIDServiceClient, IOObjectRelease, IORegistryEntryCreateCFProperty,
    IORegistryEntryIDMatching, IOServiceGetMatchingService,
};

use crate::Error;
use crate::cf::{self, CfValue};
use crate::client::{HidClient, PAGE_GENERIC_DESKTOP, USAGE_KEYBOARD, USAGE_MOUSE, USAGE_POINTER};

/// Reads what Isthmus needs to know about one service.
pub(crate) fn read_service(service: &IOHIDServiceClient, registry_id: u64) -> HidService {
    let text = |key: &str| {
        service
            .property(&cf::string(key))
            .and_then(|v| cf::as_string(&v))
            .unwrap_or_default()
    };
    let int = |key: &str| {
        service
            .property(&cf::string(key))
            .and_then(|v| cf::as_i64(&v))
    };
    let u32_of = |key: &str| int(key).and_then(|v| u32::try_from(v).ok()).unwrap_or(0);
    HidService {
        registry_id,
        vendor_id: u32_of("VendorID"),
        product_id: u32_of("ProductID"),
        location_id: u32_of("LocationID"),
        product: text("Product"),
        manufacturer: text("Manufacturer"),
        serial_number: text("SerialNumber"),
        transport: text("Transport"),
        built_in: int("Built-In").is_some_and(|v| v != 0),
        primary_usage_page: u32_of("PrimaryUsagePage"),
        primary_usage: u32_of("PrimaryUsage"),
        is_keyboard: service.conforms_to(PAGE_GENERIC_DESKTOP, USAGE_KEYBOARD),
        is_pointer: service.conforms_to(PAGE_GENERIC_DESKTOP, USAGE_MOUSE)
            || service.conforms_to(PAGE_GENERIC_DESKTOP, USAGE_POINTER),
        scroll_acceleration_type: text("HIDScrollAccelerationType"),
        pointer_acceleration_type: text("HIDPointerAccelerationType"),
    }
}

/// The driver's `HIDEventServiceProperties` dictionary in the IORegistry,
/// where values pushed to a service land. The event system does not hand
/// every key back through `IOHIDServiceClientCopyProperty` (the keyboard
/// filter returns neither `UserKeyMapping` nor the System Settings modifier
/// map), so this is the second place a read looks.
fn registry_properties(registry_id: u64) -> Option<CFRetained<CFDictionary>> {
    // SAFETY: builds a matching dictionary; nothing else.
    let matching = unsafe { IORegistryEntryIDMatching(registry_id) }?;
    // SAFETY: a mutable dictionary is a dictionary.
    let matching: CFRetained<CFDictionary> = unsafe { CFRetained::cast_unchecked(matching) };
    // SAFETY: port 0 is the default main port; the dictionary is consumed.
    let entry = unsafe { IOServiceGetMatchingService(0, Some(matching)) };
    if entry == 0 {
        return None;
    }
    let key = cf::string("HIDEventServiceProperties");
    // SAFETY: a valid registry entry and key; the result is +1 or NULL.
    let value = unsafe { IORegistryEntryCreateCFProperty(entry, Some(&key), None, 0) };
    let _ = IOObjectRelease(entry);
    value?.downcast::<CFDictionary>().ok()
}

/// Reads one property: the event system's answer first, the registry's
/// when the event system gives none.
fn read_property(
    service: &IOHIDServiceClient,
    registry: &mut Option<Option<CFRetained<CFDictionary>>>,
    registry_id: u64,
    key: &str,
) -> Option<PropertyValue> {
    let key_string = cf::string(key);
    if let Some(value) = service.property(&key_string) {
        return cf::property_value(key, &value);
    }
    let dictionary = registry.get_or_insert_with(|| registry_properties(registry_id));
    let value = cf::dictionary_value(dictionary.as_ref()?, &key_string)?;
    cf::property_value(key, &value)
}

/// What reconciling needs to know about one service now.
pub(crate) fn observe(
    service: &IOHIDServiceClient,
    info: &HidService,
    backend: HidBackend,
) -> Observed {
    let rid = info.registry_id;
    let mut registry = None;
    let mut values = BTreeMap::new();
    let mut keys = Vec::new();
    if info.is_keyboard {
        keys.extend([PropKey::UserKeyMapping, PropKey::FKeyMode]);
    }
    if info.is_pointer {
        keys.extend([PropKey::LinearScaling, PropKey::MouseAcceleration]);
    }
    for key in keys {
        if let Some(value) = read_property(service, &mut registry, rid, key.name()) {
            values.insert(key, value);
        }
    }
    // Only the event system's own answer says the service supports linear
    // scaling: the registry carries a copy of every global on every service.
    let publishes_linear = info.is_pointer
        && backend == HidBackend::Full
        && service
            .property(&cf::string(PropKey::LinearScaling.name()))
            .is_some();
    let system_modifier_keys = info.is_keyboard
        && matches!(
            read_property(service, &mut registry, rid, "HIDKeyboardModifierMappingPairs"),
            Some(PropertyValue::KeyMapping(pairs)) if !pairs.is_empty()
        );
    Observed {
        service: info.clone(),
        values,
        publishes_linear,
        system_modifier_keys,
    }
}

/// A service being tracked: the object to write through, and what was
/// read from it when it appeared (identity and kind do not change).
pub(crate) struct Tracked {
    pub(crate) service: CFRetained<IOHIDServiceClient>,
    pub(crate) info: HidService,
}

/// Property reads and writes on the tracked services, through the client
/// that sees them.
pub(crate) struct LiveIo<'a> {
    pub(crate) client: &'a HidClient,
    pub(crate) tracked: &'a BTreeMap<u64, Tracked>,
}

impl PropertyIo for LiveIo<'_> {
    /// Verification asks the event system only: the registry copy may lag
    /// a write, and a stale copy must not make a good write look failed.
    fn read(&mut self, registry_id: u64, key: &str) -> Option<PropertyValue> {
        let tracked = self.tracked.get(&registry_id)?;
        let value = tracked.service.property(&cf::string(key))?;
        cf::property_value(key, &value)
    }

    fn write(&mut self, registry_id: u64, key: &str, value: &PropertyValue) -> bool {
        let (Some(tracked), Some(value)) = (self.tracked.get(&registry_id), CfValue::of(value))
        else {
            return false;
        };
        // SAFETY: numbers are CFNumbers and key mappings arrays of
        // source/destination dictionaries of 64-bit CFNumbers: the types the
        // HID filters read these keys as.
        unsafe {
            tracked
                .service
                .set_property(&cf::string(key), value.as_type())
        }
    }

    fn global(&mut self, key: &str) -> Option<i64> {
        self.client.global(key)
    }
}

/// Every keyboard, mouse and trackpad service, read once by a client of its
/// own. Reads only.
pub fn list_services() -> Result<Vec<HidService>, Error> {
    let client = HidClient::open().ok_or(Error::Unavailable)?;
    Ok(client
        .services()
        .into_iter()
        .map(|(rid, service)| read_service(&service, rid))
        .filter(|s| s.is_keyboard || s.is_pointer)
        .collect())
}

/// Puts back everything `store` journals, with a client of its own and no
/// thread: the CLI's recovery after a crash.
pub fn recover_once(store: &mut JournalStore) -> Result<ExecReport, Error> {
    let client = HidClient::open().ok_or(Error::Unavailable)?;
    let tracked: BTreeMap<u64, Tracked> = client
        .services()
        .into_iter()
        .map(|(rid, service)| {
            let info = read_service(&service, rid);
            (rid, Tracked { service, info })
        })
        .collect();
    let observed = tracked
        .iter()
        .map(|(rid, t)| (*rid, observe(&t.service, &t.info, client.backend)))
        .collect();
    let steps = devices::restore_everything(&observed, &store.journal);
    let mut io = LiveIo {
        client: &client,
        tracked: &tracked,
    };
    Ok(devices::execute(steps, &mut io, store, journal::recover))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Observing services only reads, and reads only the keys of the
    /// service's kind: keyboards their mapping and F-key mode, pointers
    /// their linear flag and acceleration. Run with `--nocapture` to see
    /// this Mac's current values and the system-wide ones.
    #[test]
    fn observing_reads_only_the_keys_of_each_services_kind() {
        let client = HidClient::open().expect("the HID event system answers a read-only client");
        for key in [
            "HIDMouseAcceleration",
            "HIDUseLinearScalingMouseAcceleration",
            "HIDFKeyMode",
        ] {
            println!("global {key} = {:?}", client.global(key));
        }
        for (rid, service) in client.services() {
            let info = read_service(&service, rid);
            let seen = observe(&service, &info, client.backend());
            println!(
                "{rid:#x} {:?}: values={:?} linear={} modifierKeys={}",
                info.product, seen.values, seen.publishes_linear, seen.system_modifier_keys
            );
            let pointer_keys = [PropKey::LinearScaling, PropKey::MouseAcceleration];
            let keyboard_keys = [PropKey::UserKeyMapping, PropKey::FKeyMode];
            if !info.is_pointer {
                assert!(pointer_keys.iter().all(|k| !seen.values.contains_key(k)));
                assert!(!seen.publishes_linear);
            }
            if !info.is_keyboard {
                assert!(keyboard_keys.iter().all(|k| !seen.values.contains_key(k)));
            }
        }
    }
}
