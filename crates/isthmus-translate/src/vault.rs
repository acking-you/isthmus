//! Where the API key is kept, and why it could not be.

use snafu::Snafu;

use crate::request::Key;

/// Where the API key is kept: the macOS Keychain, the Windows Credential
/// Manager, or a test's memory.
pub trait Vault: Send + Sync {
    /// The key, or `None` when none is saved.
    fn load(&self) -> Result<Option<Key>, VaultError>;

    /// Saves `key`, replacing the one before it.
    fn save(&self, key: &Key) -> Result<(), VaultError>;

    /// Forgets the key. Forgetting none is fine.
    fn forget(&self) -> Result<(), VaultError>;
}

/// Why the Keychain or the Credential Manager did not do as asked.
#[derive(Debug, Snafu)]
pub enum VaultError {
    /// The Keychain answered with a status other than success. `message`
    /// is the system's own sentence for it.
    #[snafu(display("{message}"))]
    Keychain { status: i32, message: String },

    /// The Credential Manager failed the call.
    #[snafu(transparent)]
    Credential { source: std::io::Error },

    /// The key is longer than a credential may be.
    #[snafu(display("the key is too long"))]
    TooLong,

    /// This system has no place to keep a key.
    #[snafu(display("this system has no key store Isthmus knows"))]
    Unavailable,
}
