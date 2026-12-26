//! Any other system: no translator.

use std::process::Command;

use super::{App, Keystroke, PressError};
use crate::request::Key;
use crate::vault::{Vault, VaultError};

/// Whether this system has a translator.
pub const SUPPORTED: bool = false;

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

pub(super) fn press(_: Keystroke) -> Result<(), PressError> {
    Err(PressError::Unavailable)
}

pub(super) fn running_apps() -> Vec<App> {
    Vec::new()
}

pub(crate) fn without_window(_: &mut Command) {}
