//! Isthmus between computers: other Isthmus computers on the local network,
//! paired once with a short code and trusted on sight after that, and files
//! sent to them over the best path there is.
//!
//! The decisions that shape the crate:
//!
//! - **Discovery finds; it never trusts.** mDNS (`_isthmus._tcp`) on every
//!   interface says where a device id answers. Only a key pinned by pairing
//!   makes that device a peer, and every connection must prove that key.
//! - **One handshake for everything.** Every connection is TCP with a Noise
//!   XX handshake (X25519, ChaChaPoly, BLAKE2s). A device's static key is its
//!   identity and its id is a hash of that key. Noise over TLS because it
//!   needs no certificates and its crates are pure Rust, so the Windows build
//!   compiles anywhere.
//! - **Pairing is a PAKE on a six-digit code** shown on the device being
//!   added (SPAKE2, bound to the Noise handshake hash): a man in the middle
//!   gets one guess per attempt and an eavesdropper none.
//! - **Paths are ranked.** A direct cable (an interface with only
//!   self-assigned addresses, such as a USB Ethernet adapter on a KVM's hub
//!   cabled straight to the other computer) comes before the shared network.
//!   Connects race the candidates in that order, staggered, so the cable wins
//!   whenever it works; a session on the network moves to the cable when it
//!   appears, and a transfer that loses its path resumes on the next one.
//! - **Plain data above `platform/`.** The OS shows up only there: the
//!   computer's name, the Downloads folder, revealing a file, binding a
//!   socket to an interface.

pub mod error;
pub mod service;
pub mod status;

#[cfg(test)]
mod tests;

pub use isthmus_link_discovery as discovery;
pub use isthmus_link_files as files;
pub use isthmus_link_identity as identity;
pub use isthmus_link_pairing as pairing;
use isthmus_link_platform as platform;
use isthmus_link_protocol::hex;
pub use isthmus_link_store as store;
pub use isthmus_link_wire as wire;

/// Which way to reach a peer: [`isthmus_link_path`], with the reading of
/// this computer's interfaces beside it as before the two were split.
pub mod path {
    pub use isthmus_link_path::*;
    pub use isthmus_link_platform::local_interfaces;
}

pub use error::Error;
pub use identity::DeviceId;
pub use service::{ChangeSink, ClipboardSink, LinkOptions, LinkService};
pub use status::LinkStatus;
