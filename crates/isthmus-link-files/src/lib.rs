//! Files on both ends of a transfer: what a send collects, and how a
//! receiver turns names from the network into safe places on disk.
//!
//! An offer is a flat list of entries with `/`-separated relative paths, a
//! folder first and its contents after it. The receiver trusts none of it:
//! every path is rebuilt component by component under its own staging
//! folder, refusing `..`, absolute paths and anything empty, and replacing
//! characters Windows cannot store, so a name that is fine on a Mac still
//! lands on a PC. Files arrive in a hidden staging folder beside their
//! destination and move into place, under a free name, only once all of
//! them are complete; a staging folder left by a dropped connection is what
//! a resumed transfer continues from.
//!
//! This crate decides what a send holds, what a name from the network
//! becomes on this disk, where a transfer is staged and when a staging
//! folder is stale. It leaves the connection, the progress and the choice of
//! the receive folder to the service.

mod plan;

use std::collections::{HashMap, HashSet};
use std::fs::Metadata;
use std::path::{Path, PathBuf};
use std::time::Duration;

use isthmus_link_protocol::hex;
pub use isthmus_link_protocol::{Entry, MAX_ENTRIES};
use snafu::{ResultExt, Snafu};
use tracing::warn;

pub use plan::{Placing, Plan};

/// What went wrong with the files of a transfer, by the step that failed.
#[derive(Debug, Snafu)]
pub enum Error {
    /// The list of files was empty, or held only things that are skipped.
    #[snafu(display("there is nothing to send"))]
    NothingToSend,

    /// A file or folder to send could not be read.
    #[snafu(display("could not read {}", path.display()))]
    Source {
        path: PathBuf,
        source: std::io::Error,
    },

    /// A send is capped so the offer stays a bounded message.
    #[snafu(display("too many files to send at once (at most {limit})"))]
    TooManyFiles { limit: usize },

    /// The system's random source gave nothing, so no transfer id was made.
    #[snafu(display("the system gave no random bytes"))]
    Random { source: getrandom::Error },

    /// The folder chosen for received files cannot take them.
    #[snafu(display("could not receive files in {}", path.display()))]
    ReceiveDir {
        path: PathBuf,
        source: std::io::Error,
    },

    /// A transfer's staging folder could not be made or measured.
    #[snafu(display("could not stage received files in {}", path.display()))]
    Stage {
        path: PathBuf,
        source: std::io::Error,
    },
}

/// The longest relative path accepted, in bytes.
const MAX_PATH_BYTES: usize = 1024;

/// The longest single name accepted, in bytes (what most file systems take).
const MAX_NAME_BYTES: usize = 255;

/// The staging folder's prefix; the transfer id follows.
pub const STAGING_PREFIX: &str = ".isthmus-";

/// Names never sent: Finder's and Explorer's per-folder bookkeeping.
const SKIPPED_NAMES: &[&str] = &[".DS_Store", "Thumbs.db", "desktop.ini"];

/// What a send collected: the entries and, for each, the file to read
/// (`None` for a folder).
#[derive(Debug, Default)]
pub struct Collected {
    pub entries: Vec<Entry>,
    pub sources: Vec<Option<PathBuf>>,
}

impl Collected {
    /// The bytes all files add up to.
    pub fn total(&self) -> u64 {
        self.entries.iter().map(|entry| entry.size).sum()
    }

    /// How many files (not folders) there are.
    pub fn files(&self) -> u32 {
        u32::try_from(self.entries.iter().filter(|entry| !entry.dir).count()).unwrap_or(u32::MAX)
    }

    fn push(&mut self, entry: Entry, source: Option<PathBuf>) -> Result<(), Error> {
        if self.entries.len() >= MAX_ENTRIES {
            return Err(Error::TooManyFiles { limit: MAX_ENTRIES });
        }
        self.entries.push(entry);
        self.sources.push(source);
        Ok(())
    }
}

/// Collects `paths` (files and folders the user dropped) into entries.
/// Folders are walked in name order; links inside them are skipped so a
/// link cannot pull in a file outside what the user chose or loop forever,
/// while a link the user dropped directly is followed. Items of the same name
/// are numbered, as they would land on each other.
pub fn collect(paths: &[PathBuf]) -> Result<Collected, Error> {
    let mut collected = Collected::default();
    let mut names = Names::default();
    for path in paths {
        let metadata = std::fs::metadata(path).map_err(|source| Error::Source {
            path: path.clone(),
            source,
        })?;
        let Some(name) = path
            .file_name()
            .map(|name| name.to_string_lossy().into_owned())
        else {
            continue;
        };
        let free = names.free("", &name, metadata.is_dir());
        add(&mut collected, path, &free, &metadata)?;
    }
    if collected.entries.is_empty() {
        return Err(Error::NothingToSend);
    }
    Ok(collected)
}

/// The names given out so far, as a receiver will call them on a disk that
/// ignores case.
#[derive(Debug, Default)]
pub struct Names {
    taken: HashSet<String>,
    /// The number to try next for a name asked for again, so that many of
    /// one name take no longer than as many different ones.
    next: HashMap<String, u32>,
}

impl Names {
    /// `name` for an item in `folder`, numbered if it would land on another.
    pub fn free(&mut self, folder: &str, name: &str, is_dir: bool) -> String {
        let key = |name: &str| {
            let safe = safe_name(name).unwrap_or_else(|| name.to_owned());
            format!("{folder}/{safe}").to_lowercase()
        };
        let wanted = key(name);
        if !self.taken.contains(&wanted) {
            self.taken.insert(wanted);
            return name.to_owned();
        }
        let next = self.next.entry(wanted).or_insert(1);
        loop {
            let free = numbered(name, is_dir, *next);
            *next = next.saturating_add(1);
            if self.taken.insert(key(&free)) {
                return free;
            }
        }
    }
}

fn add(
    collected: &mut Collected,
    path: &Path,
    relative: &str,
    metadata: &Metadata,
) -> Result<(), Error> {
    if metadata.is_dir() {
        collected.push(
            Entry {
                path: relative.to_owned(),
                size: 0,
                dir: true,
            },
            None,
        )?;
        let read = std::fs::read_dir(path).map_err(|source| Error::Source {
            path: path.to_path_buf(),
            source,
        })?;
        let mut children: Vec<_> = read.filter_map(Result::ok).collect();
        children.sort_by_key(std::fs::DirEntry::file_name);
        let mut names = Names::default();
        for child in children {
            let name = child.file_name().to_string_lossy().into_owned();
            if SKIPPED_NAMES.contains(&name.as_str()) {
                continue;
            }
            let Ok(kind) = child.file_type() else {
                continue;
            };
            if kind.is_symlink() {
                continue;
            }
            let child_path = child.path();
            let Ok(child_metadata) = child.metadata() else {
                continue;
            };
            let name = names.free("", &name, child_metadata.is_dir());
            add(
                collected,
                &child_path,
                &format!("{relative}/{name}"),
                &child_metadata,
            )?;
        }
        Ok(())
    } else if metadata.is_file() {
        collected.push(
            Entry {
                path: relative.to_owned(),
                size: metadata.len(),
                dir: false,
            },
            Some(path.to_path_buf()),
        )
    } else {
        // Sockets, pipes and devices are not files to send.
        Ok(())
    }
}

/// `path` from an offer as a relative path that stays inside the folder it
/// is joined to, or `None` if it cannot be made safe.
pub fn safe_relative(path: &str) -> Option<PathBuf> {
    if path.is_empty() || path.len() > MAX_PATH_BYTES {
        return None;
    }
    let mut safe = PathBuf::new();
    for component in path.split('/') {
        safe.push(safe_name(component)?);
    }
    Some(safe)
}

/// One name from an offer made safe on every system Isthmus runs on, or
/// `None` for an empty name, `.`, `..` or one too long.
pub fn safe_name(name: &str) -> Option<String> {
    if name.is_empty() || name == "." || name == ".." || name.len() > MAX_NAME_BYTES {
        return None;
    }
    let mut safe: String = name
        .chars()
        .map(|c| match c {
            '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|' => '_',
            c if c.is_control() => '_',
            c => c,
        })
        .collect();
    // Windows drops trailing dots and spaces, which would merge names.
    while safe.ends_with('.') || safe.ends_with(' ') {
        safe.pop();
    }
    if safe.is_empty() {
        return None;
    }
    let stem = safe
        .split('.')
        .next()
        .unwrap_or_default()
        .to_ascii_uppercase();
    let reserved = matches!(stem.as_str(), "CON" | "PRN" | "AUX" | "NUL")
        || ((stem.starts_with("COM") || stem.starts_with("LPT"))
            && stem.len() == 4
            && stem.as_bytes().get(3).is_some_and(u8::is_ascii_digit));
    if reserved {
        safe.insert(0, '_');
    }
    Some(safe)
}

/// The first component of an entry's path: what lands in the receive
/// folder.
pub fn top_level(path: &str) -> &str {
    path.split('/').next().unwrap_or(path)
}

/// A name in `dir` not yet taken: `name`, then `name (1)`, `name (2)`…
/// with the number before the extension of a file.
pub fn free_destination(dir: &Path, name: &str, is_dir: bool) -> PathBuf {
    let first = dir.join(name);
    if !first.exists() {
        return first;
    }
    let mut number = 1u32;
    loop {
        let candidate = dir.join(numbered(name, is_dir, number));
        if !candidate.exists() {
            return candidate;
        }
        number = number.saturating_add(1);
    }
}

/// `name` with `number` before its extension: `photo (1).jpg`. The stem is
/// cut where the whole would be too long a name.
fn numbered(name: &str, is_dir: bool, number: u32) -> String {
    let (stem, extension) = match name.rfind('.') {
        // A long rest is no extension, just a name with a dot.
        Some(dot) if dot > 0 && !is_dir && name.len() - dot < 32 => name.split_at(dot),
        _ => (name, ""),
    };
    let end = format!(" ({number}){extension}");
    let room = MAX_NAME_BYTES.saturating_sub(end.len());
    let stem = &stem[..stem.floor_char_boundary(room)];
    format!("{stem}{end}")
}

/// The staging folder for transfer `id` in `receive_dir`.
pub fn staging_dir(receive_dir: &Path, id: &str) -> PathBuf {
    receive_dir.join(format!("{STAGING_PREFIX}{id}"))
}

/// Whether `dir`, just chosen for received files, can take them: an
/// existing folder named by its full path, in which a staging folder can be
/// made and a file moved out of it into place. The root of a Windows drive
/// often allows the first alone. What is made to find out is removed again
/// where the folder allows it.
pub fn check_receive_dir(dir: &Path) -> Result<(), Error> {
    let id = new_transfer_id()?;
    probe_receive_dir(dir, &id).context(ReceiveDirSnafu { path: dir })
}

fn probe_receive_dir(dir: &Path, id: &str) -> std::io::Result<()> {
    if !dir.is_absolute() {
        return Err(std::io::ErrorKind::InvalidInput.into());
    }
    if !std::fs::metadata(dir)?.is_dir() {
        return Err(std::io::ErrorKind::NotADirectory.into());
    }
    let probe = staging_dir(dir, id);
    std::fs::create_dir(&probe)?;
    let (staged, landed) = (probe.join("probe"), probe.with_extension("probe"));
    let result = std::fs::write(&staged, b"").and_then(|()| std::fs::rename(&staged, &landed));
    let _ = std::fs::remove_file(&landed);
    let _ = std::fs::remove_dir_all(&probe);
    result
}

/// A transfer id: 32 lowercase hex digits from the system's random source.
pub fn new_transfer_id() -> Result<String, Error> {
    let mut bytes = [0; 16];
    getrandom::fill(&mut bytes).context(RandomSnafu)?;
    Ok(hex::encode(&bytes))
}

/// Whether `id` looks like a transfer id, before it names a folder.
pub fn valid_transfer_id(id: &str) -> bool {
    id.len() == 32
        && id
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

/// What to call a transfer in a list: its one item's name, or the first
/// item's.
pub fn summary_name(entries: &[Entry]) -> String {
    entries
        .first()
        .map(|entry| top_level(&entry.path).to_owned())
        .unwrap_or_default()
}

/// Removes the staging folders in `dir` untouched for `age`.
pub fn sweep_staging(dir: &Path, age: Duration) {
    for (id, untouched) in staging_in(dir) {
        if untouched >= age {
            let _ = std::fs::remove_dir_all(staging_dir(dir, &id));
        }
    }
}

/// The transfers with a staging folder in `dir`, and how long each has been
/// untouched. A folder that is gone has none.
pub fn staging_in(dir: &Path) -> Vec<(String, Duration)> {
    let entries = match std::fs::read_dir(dir) {
        Ok(entries) => entries,
        Err(error) => {
            if error.kind() != std::io::ErrorKind::NotFound {
                warn!(dir = %dir.display(), %error, "a receive folder cannot be read");
            }
            return Vec::new();
        }
    };
    let staged = |entry: std::fs::DirEntry| {
        let name = entry.file_name();
        let id = name.to_str()?.strip_prefix(STAGING_PREFIX)?;
        if !valid_transfer_id(id) {
            return None;
        }
        // Writing into a file touches the file, not the folder it is in.
        let inside = std::fs::read_dir(entry.path()).into_iter().flatten();
        let modified = inside
            .filter_map(Result::ok)
            .chain([entry])
            .filter_map(|entry| entry.metadata().and_then(|data| data.modified()).ok())
            .max();
        let untouched = modified.and_then(|modified| modified.elapsed().ok());
        Some((id.to_owned(), untouched.unwrap_or_default()))
    };
    entries.filter_map(Result::ok).filter_map(staged).collect()
}

#[cfg(test)]
mod tests {
    use isthmus_core::test_support::ScratchDir;

    use super::*;

    /// Nothing from the network can climb out of the folder it is joined
    /// to: `..`, empty components and absolute paths are refused, and
    /// separators inside a name are replaced, not followed.
    #[test]
    fn offered_paths_cannot_escape() {
        assert!(safe_relative("../etc/passwd").is_none());
        assert!(safe_relative("a/../../b").is_none());
        assert!(safe_relative("/etc/passwd").is_none());
        assert!(safe_relative("a//b").is_none());
        assert!(safe_relative("").is_none());
        assert_eq!(
            safe_relative("a\\..\\b").unwrap(),
            PathBuf::from("a_.._b"),
            "a backslash is a character, never a separator"
        );
        assert_eq!(
            safe_relative("photos/2026/a.jpg").unwrap(),
            Path::new("photos/2026/a.jpg")
        );
    }

    /// Names a Windows receiver cannot store are made storable there.
    #[test]
    fn names_are_made_portable() {
        assert_eq!(safe_name("CON").unwrap(), "_CON");
        assert_eq!(safe_name("com1.txt").unwrap(), "_com1.txt");
        assert_eq!(safe_name("a:b?.txt").unwrap(), "a_b_.txt");
        assert_eq!(safe_name("notes. ").unwrap(), "notes");
        assert!(safe_name("...").is_none());
        assert_eq!(safe_name("console.log").unwrap(), "console.log");
    }

    /// A taken name gets a number before its extension; a folder's dots are
    /// part of its name.
    #[test]
    fn a_taken_name_gets_the_next_free_number() {
        let scratch = ScratchDir::new("free-name");
        let dir = scratch.path();
        assert_eq!(free_destination(dir, "a.txt", false), dir.join("a.txt"));
        std::fs::write(dir.join("a.txt"), b"").unwrap();
        std::fs::write(dir.join("a (1).txt"), b"").unwrap();
        assert_eq!(free_destination(dir, "a.txt", false), dir.join("a (2).txt"));
        std::fs::create_dir(dir.join("v1.2")).unwrap();
        assert_eq!(free_destination(dir, "v1.2", true), dir.join("v1.2 (1)"));
    }

    /// A dropped folder becomes the folder then its contents in name order,
    /// without Finder's bookkeeping files or links inside it.
    #[test]
    fn a_folder_is_collected_in_order_without_bookkeeping() {
        let scratch = ScratchDir::new("collect");
        let root = scratch.path().join("Trip");
        std::fs::create_dir_all(root.join("day 1")).unwrap();
        std::fs::write(root.join("b.jpg"), b"bb").unwrap();
        std::fs::write(root.join("day 1").join("a.jpg"), b"a").unwrap();
        std::fs::write(root.join(".DS_Store"), b"x").unwrap();
        #[cfg(unix)]
        std::os::unix::fs::symlink("/etc/hosts", root.join("hosts")).unwrap();
        let collected = collect(&[root]).unwrap();
        let paths: Vec<&str> = collected.entries.iter().map(|e| e.path.as_str()).collect();
        assert_eq!(
            paths,
            vec!["Trip", "Trip/b.jpg", "Trip/day 1", "Trip/day 1/a.jpg"]
        );
        assert_eq!(collected.total(), 3);
        assert_eq!(collected.files(), 2);
        assert!(collected.sources[0].is_none());
    }

    /// Files of one name from two folders are sent under two names.
    #[test]
    fn items_of_one_name_are_numbered() {
        let scratch = ScratchDir::new("collect-same");
        let paths = ["a", "b"].map(|dir| {
            std::fs::create_dir(scratch.path().join(dir)).unwrap();
            scratch.path().join(dir).join("report.pdf")
        });
        for path in &paths {
            std::fs::write(path, b"x").unwrap();
        }
        let collected = collect(&paths).unwrap();
        let names: Vec<&str> = collected.entries.iter().map(|e| e.path.as_str()).collect();
        assert_eq!(names, vec!["report.pdf", "report (1).pdf"]);

        let long = numbered(&format!("{}.pdf", "名".repeat(83)), false, 1);
        assert!(long.len() <= MAX_NAME_BYTES && long.ends_with("名 (1).pdf"));
    }

    /// A missing path is an error naming it; an empty selection has
    /// nothing to send.
    #[test]
    fn missing_or_empty_selections_are_errors() {
        let scratch = ScratchDir::new("collect-missing");
        let missing = scratch.path().join("gone.txt");
        assert!(matches!(collect(&[missing]), Err(Error::Source { .. })));
        assert!(matches!(collect(&[]), Err(Error::NothingToSend)));
    }

    /// Clearing old partial files touches nothing Isthmus did not make, nor
    /// a staging folder that may still be resumed.
    #[test]
    fn a_sweep_spares_recent_partial_files_and_the_users_own() {
        let scratch = ScratchDir::new("sweep");
        let id = "a".repeat(32);
        let staging = staging_dir(scratch.path(), &id);
        std::fs::create_dir(&staging).unwrap();
        let users = [".isthmus-notes", "photo.jpg"].map(|name| scratch.path().join(name));
        for path in &users {
            std::fs::create_dir(path).unwrap();
        }
        assert_eq!(staging_in(scratch.path())[0].0, id);
        assert_eq!(staging_in(scratch.path()).len(), 1);
        sweep_staging(scratch.path(), Duration::from_secs(3 * 24 * 60 * 60));
        assert!(staging.exists());
        sweep_staging(scratch.path(), Duration::ZERO);
        assert!(!staging.exists());
        assert!(users.iter().all(|path| path.exists()));
    }
}
