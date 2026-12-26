//! Posting the keys. Only `macos.rs` and `windows.rs` name an OS API; any
//! other system gets `other.rs`, which says it cannot.

#[cfg(target_os = "macos")]
mod macos;
#[cfg(not(any(target_os = "macos", windows)))]
mod other;
#[cfg(windows)]
mod windows;

#[cfg(target_os = "macos")]
pub(crate) use macos::press;
#[cfg(not(any(target_os = "macos", windows)))]
pub(crate) use other::press;
#[cfg(windows)]
pub(crate) use windows::press;
