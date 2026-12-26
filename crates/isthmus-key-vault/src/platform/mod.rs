//! The system's key store. Only `macos.rs` and `windows.rs` name an OS
//! API; any other system gets `other.rs`, which keeps nothing.

#[cfg(target_os = "macos")]
mod macos;
#[cfg(not(any(target_os = "macos", windows)))]
mod other;
#[cfg(windows)]
mod windows;

#[cfg(target_os = "macos")]
pub use macos::SystemVault;
#[cfg(not(any(target_os = "macos", windows)))]
pub use other::SystemVault;
#[cfg(windows)]
pub use windows::SystemVault;
