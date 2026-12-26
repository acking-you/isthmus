//! The settings file: read whole, replaced whole, through
//! `isthmus-state-file`, with each failing step reported as the service's
//! own error.

use std::path::Path;

use crate::error::Error;
use crate::settings::Settings;

/// Reads the settings file: `None` when there is none yet. Anything
/// unreadable is an error the caller reports; it never silently becomes
/// the defaults here.
pub(crate) fn load_settings(path: &Path) -> Result<Option<Settings>, Error> {
    match isthmus_state_file::read::<Settings>(path) {
        Ok(settings) => Ok(settings.map(Settings::normalized)),
        Err(error) => Err(settings_error(path, error)),
    }
}

/// Writes the settings file atomically: never half written.
pub(crate) fn save_settings(path: &Path, settings: &Settings) -> Result<(), Error> {
    isthmus_state_file::write(path, settings).map_err(|error| settings_error(path, error))
}

/// A failure of the settings file as the service reports it: each step
/// keeps its own variant and its cause.
fn settings_error(path: &Path, error: isthmus_state_file::Error) -> Error {
    match error {
        isthmus_state_file::Error::Read { source, .. } => Error::ReadSettings {
            path: path.to_owned(),
            source,
        },
        isthmus_state_file::Error::Parse { source, .. } => Error::ParseSettings {
            path: path.to_owned(),
            source,
        },
        isthmus_state_file::Error::Encode { source, .. } => Error::Encode {
            what: "the settings",
            source,
        },
        isthmus_state_file::Error::Write { source } => Error::WriteFile {
            path: path.to_owned(),
            source,
        },
    }
}

#[cfg(test)]
mod tests {
    use isthmus_core::test_support::ScratchDir;
    use isthmus_state_file::set_aside;

    use super::*;

    /// No settings file yet is "nothing to load", not an error: start then
    /// writes the defaults.
    #[test]
    fn a_missing_settings_file_is_nothing_to_load() {
        let scratch = ScratchDir::new("settings-missing");
        let dir = scratch.path();
        assert!(load_settings(&dir.join("settings.json")).unwrap().is_none());
    }

    /// A file that does not parse is an error naming the file, and reading
    /// it leaves its bytes exactly as they were.
    #[test]
    fn an_unreadable_settings_file_is_an_error_and_stays_untouched() {
        let scratch = ScratchDir::new("settings-corrupt");
        let dir = scratch.path();
        let path = dir.join("settings.json");
        std::fs::write(&path, b"{ not json").unwrap();
        let error = load_settings(&path).unwrap_err();
        assert!(matches!(error, Error::ParseSettings { path: ref p, .. } if *p == path));
        assert_eq!(std::fs::read(&path).unwrap(), b"{ not json");
        let aside = set_aside(&path).unwrap();
        assert_eq!(std::fs::read(aside).unwrap(), b"{ not json");
        assert!(!path.exists());
    }

    /// What is saved reads back equal, keys a newer version wrote included.
    #[test]
    fn saved_settings_read_back_equal_with_unknown_keys_kept() {
        let scratch = ScratchDir::new("settings-round-trip");
        let dir = scratch.path();
        let path = dir.join("settings.json");
        let mut settings: Settings =
            serde_json::from_str(r#"{"enabled": true, "fromTheFuture": [1, 2]}"#).unwrap();
        settings.mouse.defaults.lines_per_notch = 5;
        save_settings(&path, &settings).unwrap();
        let back = load_settings(&path).unwrap().unwrap();
        assert_eq!(back, settings);
        assert!(back.unknown.contains_key("fromTheFuture"));
    }
}
