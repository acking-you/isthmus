//! Operating-system access for file sharing: the computer's name, the
//! Downloads folder, the network interfaces, showing a file in the file
//! manager and pinning a socket to an interface.
//!
//! This crate only carries out what the crates above decided: it reads what
//! the system says and makes the calls. Which path is best, where files go
//! and what a name may be are decided elsewhere. Only `macos.rs` and
//! `windows.rs` name an OS API; any other system gets `other.rs`, which does
//! the least that still works. `interfaces.rs` is the same on every system.

mod interfaces;
#[cfg(target_os = "macos")]
mod macos;
#[cfg(not(any(target_os = "macos", windows)))]
mod other;
#[cfg(windows)]
mod windows;

#[cfg(target_os = "macos")]
use macos as imp;
#[cfg(not(any(target_os = "macos", windows)))]
use other as imp;
#[cfg(windows)]
use windows as imp;

use std::net::IpAddr;
use std::path::{Path, PathBuf};

use isthmus_link_path::LocalInterface;
use isthmus_link_protocol::PeerOs;

use snafu::{ResultExt, Snafu};

pub use interfaces::local_interfaces;

/// A call into the system that failed.
#[derive(Debug, Snafu)]
pub enum Error {
    /// The file manager could not be opened at a path.
    #[snafu(display("could not show {}", path.display()))]
    Show {
        path: PathBuf,
        source: std::io::Error,
    },

    /// A socket could not be tied to an interface.
    #[snafu(display("could not pin the socket to {interface}"))]
    Pin {
        interface: String,
        source: std::io::Error,
    },
}

/// The system this build runs on, as other devices are told.
pub fn this_os() -> PeerOs {
    imp::OS
}

/// The name the user gave this computer, if the system says.
pub fn computer_name() -> Option<String> {
    imp::computer_name().filter(|name| !name.trim().is_empty())
}

/// The user's Downloads folder, if the system says where it is.
pub fn downloads_dir() -> Option<PathBuf> {
    imp::downloads_dir()
}

/// Shows `path` selected in the file manager.
pub fn reveal(path: &Path) -> Result<(), Error> {
    imp::reveal(path).context(ShowSnafu { path })
}

/// Opens the folder `path` in the file manager.
pub fn open_folder(path: &Path) -> Result<(), Error> {
    imp::open_folder(path).context(ShowSnafu { path })
}

/// Makes `socket` leave for `remote` through `interface`, so a self-assigned address
/// (which every cable has in the same 169.254/16) goes down the cable it
/// was seen on rather than whichever the routing table names first.
pub fn bind_to_interface(
    socket: &socket2::Socket,
    interface: &LocalInterface,
    remote: IpAddr,
) -> Result<(), Error> {
    imp::bind_to_interface(socket, interface, remote).context(PinSnafu {
        interface: &interface.name,
    })
}
