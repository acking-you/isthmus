//! An offer on the receiving side: checked, staged and put in place.
//!
//! Nothing here trusts the sender. The offer's paths are made safe before
//! anything is created, files of one name are kept apart, what is already
//! staged is measured so a resumed transfer carries on from there, and
//! nothing moves into the receive folder until every file is whole.

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};

use snafu::{ResultExt, Snafu};

use crate::{
    Entry, Error, MAX_ENTRIES, Names, StageSnafu, free_destination, safe_relative,
    valid_transfer_id,
};

/// An offer, checked: every entry with a safe relative path.
#[derive(Clone)]
pub struct Plan {
    entries: Vec<Entry>,
    relative: Vec<PathBuf>,
}

/// Why the files could not be put in place.
#[derive(Debug, Snafu)]
pub enum Placing {
    /// A file is shorter than offered: the sender's `done` came early.
    #[snafu(display("a received file is shorter than offered"))]
    Incomplete,

    /// The disk refused a file's length or a move.
    #[snafu(display("could not put the received files in place"))]
    Disk { source: std::io::Error },
}

impl Plan {
    /// The entries as offered.
    pub fn entries(&self) -> &[Entry] {
        &self.entries
    }

    /// Each entry's safe path under the staging folder, in the same order.
    pub fn relative(&self) -> &[PathBuf] {
        &self.relative
    }

    /// The offer checked: a well-formed id, a bounded count, and every path
    /// safe; files of one name are numbered.
    pub fn new(id: &str, entries: Vec<Entry>) -> Option<Self> {
        if !valid_transfer_id(id) || entries.is_empty() || entries.len() > MAX_ENTRIES {
            return None;
        }
        let mut relative = entries
            .iter()
            .map(|entry| safe_relative(&entry.path))
            .collect::<Option<Vec<_>>>()?;
        // Two items of one name would be written over each other. Senders
        // number them, except for old versions, whose folders of one name
        // are merged and whose files are numbered here.
        let mut names = Names::default();
        let mut folders = HashSet::new();
        for file in [false, true] {
            for (entry, path) in entries.iter().zip(&mut relative) {
                if entry.dir == file {
                    continue;
                }
                let folder = path.parent()?.to_string_lossy().into_owned();
                let name = path.file_name()?.to_string_lossy().into_owned();
                if file {
                    path.set_file_name(names.free(&folder, &name, false));
                } else if folders.insert(path.to_string_lossy().to_lowercase()) {
                    names.free(&folder, &name, true);
                }
            }
        }
        Some(Self { entries, relative })
    }

    /// Creates the staging tree and answers how many bytes of each entry it
    /// already holds; a file longer than offered starts again.
    pub fn prepare(&self, staging: &Path) -> Result<Vec<u64>, Error> {
        self.stage(staging).context(StageSnafu { path: staging })
    }

    fn stage(&self, staging: &Path) -> std::io::Result<Vec<u64>> {
        // The staging folder alone: a receive folder that is gone, perhaps a
        // drive not mounted now, is not made up in its place.
        match std::fs::create_dir(staging) {
            Err(error) if error.kind() != std::io::ErrorKind::AlreadyExists => return Err(error),
            _ => {}
        }
        let mut offsets = Vec::with_capacity(self.entries.len());
        for (entry, relative) in self.entries.iter().zip(&self.relative) {
            let path = staging.join(relative);
            if entry.dir {
                std::fs::create_dir_all(&path)?;
                offsets.push(0);
                continue;
            }
            if let Some(parent) = path.parent() {
                std::fs::create_dir_all(parent)?;
            }
            let offset = match std::fs::metadata(&path) {
                Ok(metadata) if metadata.is_file() && metadata.len() <= entry.size => {
                    metadata.len()
                }
                Ok(metadata) if metadata.is_dir() => {
                    return Err(std::io::ErrorKind::AlreadyExists.into());
                }
                Ok(_) => {
                    std::fs::File::create(&path)?;
                    0
                }
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                    std::fs::File::create(&path)?;
                    0
                }
                Err(error) => return Err(error),
            };
            offsets.push(offset);
        }
        Ok(offsets)
    }

    /// Checks every file is whole, then moves each top-level item into
    /// `receive_dir` under a free name. Answers the one item, or the folder
    /// when there are several.
    pub fn place(&self, staging: &Path, receive_dir: &Path) -> Result<PathBuf, Placing> {
        for (entry, relative) in self.entries.iter().zip(&self.relative) {
            if entry.dir {
                continue;
            }
            let length = std::fs::metadata(staging.join(relative))
                .context(DiskSnafu)?
                .len();
            if length != entry.size {
                return Err(Placing::Incomplete);
            }
        }
        let mut tops: Vec<(PathBuf, bool)> = Vec::new();
        let mut positions = HashMap::new();
        for (entry, relative) in self.entries.iter().zip(&self.relative) {
            let mut components = relative.components();
            let Some(first) = components.next() else {
                continue;
            };
            let is_dir = entry.dir || components.next().is_some();
            let first = PathBuf::from(first.as_os_str());
            let position = *positions.entry(first.clone()).or_insert(tops.len());
            match tops.get_mut(position) {
                Some((_, dir)) => *dir |= is_dir,
                None => tops.push((first, is_dir)),
            }
        }
        let mut saved = Vec::with_capacity(tops.len());
        for (top, is_dir) in tops {
            let name = top.to_string_lossy();
            let destination = free_destination(receive_dir, &name, is_dir);
            let staged = staging.join(&top);
            if is_dir && !saved.is_empty() && !staged.exists() && staging.is_dir() {
                // On this disk its name was that of one already moved.
                continue;
            }
            if let Err(error) = std::fs::rename(&staged, &destination) {
                // All or nothing: what is reported as failed is not there.
                for (staged, destination) in saved {
                    let _ = std::fs::rename(destination, staged);
                }
                return Err(Placing::Disk { source: error });
            }
            saved.push((staged, destination));
        }
        let _ = std::fs::remove_dir_all(staging);
        Ok(match saved.len() {
            1 => saved.remove(0).1,
            _ => receive_dir.to_path_buf(),
        })
    }
}

#[cfg(test)]
mod tests {
    use isthmus_core::test_support::ScratchDir;

    use super::*;
    use crate::staging_dir;

    const ID: &str = "0123456789abcdef0123456789abcdef";

    fn entry(path: &str, size: u64, dir: bool) -> Entry {
        Entry {
            path: path.to_owned(),
            size,
            dir,
        }
    }

    /// A resumed transfer continues from the bytes already staged; a file
    /// longer than offered (from another transfer, or changed) starts over,
    /// and a missing one starts at zero.
    #[test]
    fn prepare_reports_what_is_already_staged() {
        let scratch = ScratchDir::new("prepare");
        let staging = scratch.path().join("stage");
        std::fs::create_dir_all(staging.join("A")).unwrap();
        std::fs::write(staging.join("A").join("part.bin"), b"12345").unwrap();
        std::fs::write(staging.join("A").join("long.bin"), b"123456789").unwrap();
        let plan = Plan::new(
            ID,
            vec![
                entry("A", 0, true),
                entry("A/part.bin", 10, false),
                entry("A/long.bin", 4, false),
                entry("A/new/fresh.bin", 3, false),
            ],
        )
        .unwrap();
        assert_eq!(plan.prepare(&staging).unwrap(), vec![0, 5, 0, 0]);
        assert_eq!(
            std::fs::metadata(staging.join("A/long.bin")).unwrap().len(),
            0
        );
        assert!(staging.join("A/new/fresh.bin").is_file());
    }

    /// Nothing moves until every file is whole; then each top-level item
    /// lands under a free name and the staging folder is gone.
    #[test]
    fn place_moves_only_complete_transfers() {
        let scratch = ScratchDir::new("place");
        let receive = scratch.path().join("in");
        std::fs::create_dir(&receive).unwrap();
        let staging = staging_dir(&receive, ID);
        let plan = Plan::new(ID, vec![entry("a.txt", 3, false), entry("b.txt", 1, false)]).unwrap();
        plan.prepare(&staging).unwrap();
        std::fs::write(staging.join("a.txt"), b"abc").unwrap();
        assert!(matches!(
            plan.place(&staging, &receive),
            Err(Placing::Incomplete)
        ));
        std::fs::write(staging.join("b.txt"), b"b").unwrap();
        std::fs::write(receive.join("a.txt"), b"older").unwrap();
        assert_eq!(plan.place(&staging, &receive).unwrap(), receive);
        assert_eq!(std::fs::read(receive.join("a (1).txt")).unwrap(), b"abc");
        assert_eq!(std::fs::read(receive.join("a.txt")).unwrap(), b"older");
        assert!(!staging.exists());
    }

    /// An older sender's files of one name are kept apart, also from a
    /// folder of that name, however they are ordered.
    #[test]
    fn files_of_one_name_are_numbered() {
        let entries = vec![
            entry("Notes", 1, false),
            entry("a.txt", 1, false),
            entry("A.txt", 1, false),
            entry("a.txt", 1, false),
            entry("notes", 0, true),
            entry("notes/a.txt", 1, false),
        ];
        let plan = Plan::new(ID, entries).unwrap();
        let names: Vec<_> = plan
            .relative
            .iter()
            .map(|path| path.to_str().unwrap())
            .collect();
        assert_eq!(names[..3], ["Notes (1)", "a.txt", "A (1).txt"]);
        assert_eq!(names[3..5], ["a (2).txt", "notes"]);
        assert_eq!(plan.relative[5], Path::new("notes").join("a.txt"));
    }

    /// An offer with a bad id or an unsafe path is refused whole.
    #[test]
    fn unsafe_offers_are_refused() {
        assert!(Plan::new("../x", vec![entry("a", 1, false)]).is_none());
        assert!(Plan::new(ID, vec![entry("../a", 1, false)]).is_none());
        assert!(Plan::new(ID, Vec::new()).is_none());
    }
}
