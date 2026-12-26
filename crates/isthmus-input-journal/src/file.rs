//! The journal as a file: what one found at start means, reading it,
//! writing it and throwing a stale one away.
//!
//! The journal is only ever read at start, by the one process that holds
//! the instance lock, and it must never stop that process: a missing one is
//! empty, and an unreadable one is set aside and read as empty, since
//! nothing it says can be trusted. Unreadable includes bytes that are not
//! UTF-8: the file is read through `isthmus-state-file`, which parses bytes. Writing is the opposite. A record that
//! did not reach the disk is an error, because the property write it
//! protects must then not happen.

use std::path::{Path, PathBuf};

use isthmus_state_file::{Error as FileError, set_aside};
use snafu::{ResultExt, Snafu};
use tracing::{info, warn};

use crate::Journal;

/// Why the journal file could not be brought up to date.
#[derive(Debug, Snafu)]
#[snafu(visibility(pub))]
pub enum SaveError {
    /// The file could not be encoded or replaced, and holds what it held.
    #[snafu(display("could not save the journal {}", path.display()))]
    Write { path: PathBuf, source: FileError },

    /// Nothing is journalled any more, and the file could not be removed.
    #[snafu(display("could not remove the empty journal {}", path.display()))]
    Remove {
        path: PathBuf,
        source: std::io::Error,
    },
}

/// What a journal found at start means.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum JournalStart {
    /// Nothing journalled.
    Fresh,
    /// A previous run of this boot left changes: put them back.
    Recover,
    /// Written in another boot (or the boot is unknown): the restart
    /// already undid every change, and a registry id from then may name a
    /// different service now.
    Discard,
}

/// What to do with a journal found at start, given this boot's session.
pub fn journal_start(journal: &Journal, boot_session: Option<&str>) -> JournalStart {
    if journal.entries.is_empty() {
        return JournalStart::Fresh;
    }
    match boot_session {
        Some(boot) if !boot.is_empty() && boot == journal.boot_session => JournalStart::Recover,
        Some(_) | None => JournalStart::Discard,
    }
}

/// Reads the journal; a missing one is empty, an unreadable one is set
/// aside and read as empty (nothing it says can be trusted).
pub fn load_journal(path: &Path) -> Journal {
    match isthmus_state_file::read(path) {
        Ok(Some(journal)) => journal,
        Ok(None) => Journal::default(),
        Err(FileError::Parse { source: error, .. }) => {
            warn!(?error, "the journal is unreadable; setting it aside");
            set_aside(path);
            Journal::default()
        }
        Err(FileError::Read { source: error, .. }) => {
            warn!(?error, "could not read the journal");
            Journal::default()
        }
        // A read neither encodes nor writes. Should it ever, the journal is
        // as unknown as one that could not be read.
        Err(error @ (FileError::Encode { .. } | FileError::Write { .. })) => {
            warn!(?error, "could not read the journal");
            Journal::default()
        }
    }
}

/// Deletes a journal whose changes are already gone.
pub fn discard_journal(path: &Path) {
    match std::fs::remove_file(path) {
        Ok(()) => info!("discarded a journal from another boot"),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
        Err(error) => warn!(?error, "could not delete a stale journal"),
    }
}

/// Writes `journal` to `path` atomically.
pub fn write_journal(path: &Path, journal: &Journal) -> Result<(), SaveError> {
    isthmus_state_file::write(path, journal).context(WriteSnafu { path })
}

#[cfg(test)]
mod tests {
    use isthmus_core::test_support::ScratchDir;

    use super::*;
    use crate::{JournalEntry, PropertyValue};

    fn journal_with(boot: &str, entries: usize) -> Journal {
        let entry = JournalEntry {
            registry_id: 1,
            vendor_id: 0,
            product_id: 0,
            location_id: 0,
            key: "UserKeyMapping".into(),
            original: PropertyValue::Absent,
            applied: PropertyValue::KeyMapping(vec![(1, 2)]),
        };
        Journal {
            version: Journal::VERSION,
            boot_session: boot.into(),
            entries: vec![entry; entries],
        }
    }

    /// A journal of this boot is recovered; one of another boot, or of a
    /// boot that cannot be told, is discarded (the restart undid it and its
    /// registry ids may name other services now); an empty one is nothing.
    #[test]
    fn only_a_journal_of_this_boot_is_recovered() {
        assert_eq!(
            journal_start(&journal_with("A", 1), Some("A")),
            JournalStart::Recover
        );
        assert_eq!(
            journal_start(&journal_with("A", 1), Some("B")),
            JournalStart::Discard
        );
        assert_eq!(
            journal_start(&journal_with("", 1), None),
            JournalStart::Discard
        );
        assert_eq!(
            journal_start(&journal_with("", 1), Some("")),
            JournalStart::Discard
        );
        assert_eq!(
            journal_start(&journal_with("A", 0), Some("B")),
            JournalStart::Fresh
        );
    }

    /// A journal that does not parse is set aside and read as empty, so the
    /// next record never mixes with what it held.
    #[test]
    fn an_unreadable_journal_is_set_aside_and_read_as_empty() {
        let scratch = ScratchDir::new("journal");
        let dir = scratch.path();
        let path = dir.join("journal.json");
        assert_eq!(load_journal(&path), Journal::default());
        std::fs::write(&path, b"[").unwrap();
        assert_eq!(load_journal(&path), Journal::default());
        assert!(!path.exists());
        assert!(dir.join("journal.unreadable.json").exists());
    }
}
