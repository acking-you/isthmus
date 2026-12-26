//! Windows: the user's Credential Manager.

use windows_sys::Win32::Foundation::{ERROR_NOT_FOUND, FILETIME, GetLastError};
use windows_sys::Win32::Security::Credentials::{
    CRED_PERSIST_LOCAL_MACHINE, CRED_TYPE_GENERIC, CREDENTIALW, CredDeleteW, CredFree, CredReadW,
    CredWriteW,
};

use isthmus_responses::Key;

use crate::{Vault, VaultError};

/// The credential's name, as the Credential Manager lists it.
const TARGET: &str = "Isthmus translator";

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(Some(0)).collect()
}

/// The user's Credential Manager.
#[derive(Debug, Clone, Copy, Default)]
pub struct SystemVault;

/// The last call's failure: `None` when there was no such credential.
fn failure() -> Option<VaultError> {
    // SAFETY: reads this thread's last error.
    let code = unsafe { GetLastError() };
    (code != ERROR_NOT_FOUND).then(|| VaultError::Credential {
        source: std::io::Error::from_raw_os_error(code.cast_signed()),
    })
}

impl Vault for SystemVault {
    fn load(&self) -> Result<Option<Key>, VaultError> {
        let target = wide(TARGET);
        let mut found: *mut CREDENTIALW = std::ptr::null_mut();
        // SAFETY: a NUL-terminated name and a valid out pointer.
        if unsafe { CredReadW(target.as_ptr(), CRED_TYPE_GENERIC, 0, &mut found) } == 0 {
            return failure().map_or(Ok(None), Err);
        }
        // SAFETY: the call succeeded, so `found` is a credential whose blob
        // has the size it states, both valid until `CredFree`.
        let bytes = unsafe {
            let credential = &*found;
            let blob = credential.CredentialBlob;
            if blob.is_null() {
                Vec::new()
            } else {
                std::slice::from_raw_parts(blob, credential.CredentialBlobSize as usize).to_vec()
            }
        };
        // SAFETY: from `CredReadW`, freed once.
        unsafe { CredFree(found.cast()) };
        Ok(String::from_utf8(bytes)
            .ok()
            .and_then(|text| Key::new(&text)))
    }

    fn save(&self, key: &Key) -> Result<(), VaultError> {
        let mut target = wide(TARGET);
        let mut user = wide("api-key");
        let mut blob = key.expose().as_bytes().to_vec();
        let size = u32::try_from(blob.len()).map_err(|_| VaultError::TooLong)?;
        let credential = CREDENTIALW {
            Flags: 0,
            Type: CRED_TYPE_GENERIC,
            TargetName: target.as_mut_ptr(),
            Comment: std::ptr::null_mut(),
            LastWritten: FILETIME {
                dwLowDateTime: 0,
                dwHighDateTime: 0,
            },
            CredentialBlobSize: size,
            CredentialBlob: blob.as_mut_ptr(),
            Persist: CRED_PERSIST_LOCAL_MACHINE,
            AttributeCount: 0,
            Attributes: std::ptr::null_mut(),
            TargetAlias: std::ptr::null_mut(),
            UserName: user.as_mut_ptr(),
        };
        // SAFETY: every pointer is valid for the call, which copies them.
        if unsafe { CredWriteW(&credential, 0) } == 0 {
            return Err(std::io::Error::last_os_error().into());
        }
        Ok(())
    }

    fn forget(&self) -> Result<(), VaultError> {
        let target = wide(TARGET);
        // SAFETY: a NUL-terminated name.
        if unsafe { CredDeleteW(target.as_ptr(), CRED_TYPE_GENERIC, 0) } == 0 {
            return failure().map_or(Ok(()), Err);
        }
        Ok(())
    }
}
