//! Any other system: no translator.

use std::process::Command;

use super::{App, Keystroke};
use crate::request::Key;
use crate::service::Vault;

/// Whether this system has a translator.
pub const SUPPORTED: bool = false;

/// No place to keep a key.
#[derive(Debug, Clone, Copy, Default)]
pub struct SystemVault;

const NONE: &str = "this system has no key store Isthmus knows";

impl Vault for SystemVault {
    fn load(&self) -> Result<Option<Key>, String> {
        Ok(None)
    }

    fn save(&self, _: &Key) -> Result<(), String> {
        Err(NONE.into())
    }

    fn forget(&self) -> Result<(), String> {
        Ok(())
    }
}

pub(super) fn press(_: Keystroke) -> Result<(), String> {
    Err("not available on this system".into())
}

pub(super) fn running_apps() -> Vec<App> {
    Vec::new()
}

pub(crate) fn without_window(_: &mut Command) {}
