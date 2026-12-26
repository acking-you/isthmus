//! Any other system: no place to keep a key.

use isthmus_responses::Key;

use crate::{Vault, VaultError};

/// No place to keep a key.
#[derive(Debug, Clone, Copy, Default)]
pub struct SystemVault;

impl Vault for SystemVault {
    fn load(&self) -> Result<Option<Key>, VaultError> {
        Ok(None)
    }

    fn save(&self, _: &Key) -> Result<(), VaultError> {
        Err(VaultError::Unavailable)
    }

    fn forget(&self) -> Result<(), VaultError> {
        Ok(())
    }
}
