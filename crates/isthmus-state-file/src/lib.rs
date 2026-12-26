//! One JSON state file: read whole, replaced whole.
//!
//! Every feature keeps its choices in a file of its own under the data
//! directory, and all of them follow the same rules. A missing file is
//! [`None`], so the caller decides what nothing means. A file that cannot be
//! read or parsed is an error, never quietly the defaults, because the next
//! save would overwrite what the user had. A write goes through
//! [`isthmus_core::durable_file`], so a reader sees the old file or the new
//! one. A file that turned out unreadable is moved aside by [`set_aside`]
//! before the next save, so what it held can still be recovered by hand.
//!
//! What a file holds, its defaults and the keys it keeps for later versions
//! belong to the crate that owns the type.

use std::path::{Path, PathBuf};

use serde::Serialize;
use serde::de::DeserializeOwned;
use snafu::{ResultExt, Snafu};
use tracing::warn;

/// What went wrong with a state file, by the step that failed.
#[derive(Debug, Snafu)]
pub enum Error {
    /// The file is there and could not be read.
    #[snafu(display("could not read {}", path.display()))]
    Read {
        path: PathBuf,
        source: std::io::Error,
    },

    /// The file is not what this version can read. It is left alone.
    #[snafu(display("{} is not valid", path.display()))]
    Parse {
        path: PathBuf,
        source: serde_json::Error,
    },

    /// The value has no JSON form, so nothing was written.
    #[snafu(display("could not encode {}", path.display()))]
    Encode {
        path: PathBuf,
        source: serde_json::Error,
    },

    /// The file could not be replaced and holds what it held.
    #[snafu(transparent)]
    Write { source: isthmus_core::Error },
}

/// The value at `path`, or `None` when there is no file yet.
pub fn read<T: DeserializeOwned>(path: &Path) -> Result<Option<T>, Error> {
    match std::fs::read(path) {
        Ok(bytes) => serde_json::from_slice(&bytes)
            .map(Some)
            .context(ParseSnafu { path }),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(source) => Err(source).context(ReadSnafu { path }),
    }
}

/// Replaces `path` with `value`, atomically. Its directory must exist.
pub fn write<T: Serialize>(path: &Path, value: &T) -> Result<(), Error> {
    let mut bytes = serde_json::to_vec_pretty(value).context(EncodeSnafu { path })?;
    bytes.push(b'\n');
    Ok(isthmus_core::durable_file::replace_contents(path, &bytes)?)
}

/// Moves an unreadable state file out of the way rather than overwriting
/// it, so whatever it held can still be recovered by hand.
pub fn set_aside(path: &Path) -> Option<PathBuf> {
    let aside = path.with_extension("unreadable.json");
    match std::fs::rename(path, &aside) {
        Ok(()) => Some(aside),
        // Nothing there: an earlier save already set it aside, then failed.
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => None,
        Err(error) => {
            warn!(?error, path = %path.display(), "could not set an unreadable file aside");
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use isthmus_core::test_support::ScratchDir;

    use super::*;

    /// Nothing there is not an error, a damaged file is one and stays as it
    /// was, and what is written reads back.
    #[test]
    fn a_missing_file_is_nothing_and_a_damaged_one_an_error() {
        let scratch = ScratchDir::new("state-file");
        let path = scratch.path().join("state.json");
        assert!(read::<Vec<u32>>(&path).unwrap().is_none());
        std::fs::write(&path, b"{").unwrap();
        assert!(matches!(
            read::<Vec<u32>>(&path),
            Err(Error::Parse { path: ref named, .. }) if *named == path
        ));
        assert_eq!(std::fs::read(&path).unwrap(), b"{");
        write(&path, &vec![1, 2]).unwrap();
        assert_eq!(read::<Vec<u32>>(&path).unwrap(), Some(vec![1, 2]));
    }
}
