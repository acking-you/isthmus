//! The journal file and its copy in memory, kept in step.

use std::path::PathBuf;

use isthmus_input_journal::{self as journal, Journal, JournalEntry, SaveError};
use tracing::warn;

use crate::JournalSink;

/// The journal file and its in-memory copy, kept in step: every record is
/// on disk before the property it protects is written.
pub struct JournalStore {
    path: PathBuf,
    /// What is journalled now, as last saved.
    pub journal: Journal,
    boot_session: String,
}

impl JournalStore {
    pub fn new(path: PathBuf, journal: Journal, boot_session: String) -> JournalStore {
        JournalStore {
            path,
            journal,
            boot_session,
        }
    }

    /// Writes the journal, or removes the file once nothing is journalled:
    /// an empty journal is the same as none, and no file is less to explain.
    fn save(&mut self) -> Result<(), SaveError> {
        if self.journal.entries.is_empty() {
            return match std::fs::remove_file(&self.path) {
                Ok(()) => Ok(()),
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
                Err(source) => Err(SaveError::Remove {
                    path: self.path.clone(),
                    source,
                }),
            };
        }
        self.journal.version = Journal::VERSION;
        self.journal.boot_session.clone_from(&self.boot_session);
        journal::write_journal(&self.path, &self.journal)
    }
}

impl JournalSink for JournalStore {
    /// A record that cannot be saved is taken back in memory too. Kept, it
    /// would make the next record of the same value look like no change,
    /// skip the save and let the write through with nothing on disk; and an
    /// unreadable key would be taken to hold the unsaved `applied` already.
    fn record(&mut self, entry: JournalEntry) -> Result<(), SaveError> {
        let before = self.journal.entries.clone();
        if self.journal.record(entry)
            && let Err(error) = self.save()
        {
            self.journal.entries = before;
            return Err(error);
        }
        Ok(())
    }

    fn forget(&mut self, registry_id: u64, key: &str) {
        if self.journal.forget(registry_id, key)
            && let Err(error) = self.save()
        {
            warn!(?error, "could not save the journal after a restore");
        }
    }

    fn forget_service(&mut self, registry_id: u64) {
        if self.journal.forget_service(registry_id)
            && let Err(error) = self.save()
        {
            warn!(?error, "could not save the journal after a service left");
        }
    }
}
