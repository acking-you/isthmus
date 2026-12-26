//! `translate.json`: the translator's choices, read by every later version.
//!
//! Like every Isthmus settings file, fields are added with defaults, keys
//! this version does not know survive a rewrite (the `unknown` maps), and a
//! file that cannot be read is an error, never silently the defaults. The
//! API key is not in here.

use std::path::Path;

use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};
use snafu::ResultExt;

use crate::error::{Error, ParseSettingsSnafu, ReadSettingsSnafu, WriteSettingsSnafu};
use crate::language::Language;
use crate::shortcut::Shortcut;

/// The file in the data directory.
pub const SETTINGS_FILE: &str = "translate.json";

/// Everything the user chose about the translator.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct TranslateSettings {
    /// The shortcut is registered.
    pub enabled: bool,
    pub shortcut: Shortcut,
    pub provider: Provider,
    pub liftgate: LiftgateChoice,
    pub custom: CustomService,
    /// The language the user chose to keep; none for the automatic rule.
    pub target: Option<Language>,
    /// Where a text in neither Chinese nor English goes.
    pub other_target: Language,
    pub without_selection: WithoutSelection,
    /// Remote desktops and virtual machines keep the shortcut: a key
    /// pressed there belongs to the computer on screen.
    pub remote_desktops: bool,
    /// Other apps that keep it.
    pub exceptions: Vec<AppException>,
    /// The popup has asked once whether VS Code should keep it.
    pub vscode_asked: bool,
    /// Keys a later version wrote.
    #[serde(flatten)]
    pub unknown: Map<String, Value>,
}

impl Default for TranslateSettings {
    fn default() -> Self {
        Self {
            enabled: true,
            shortcut: Shortcut::default(),
            provider: Provider::Liftgate,
            liftgate: LiftgateChoice::default(),
            custom: CustomService::default(),
            target: None,
            other_target: Language::Zh,
            without_selection: WithoutSelection::Ask,
            remote_desktops: true,
            exceptions: Vec::new(),
            vscode_asked: false,
            unknown: Map::new(),
        }
    }
}

/// Which service translates.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Provider {
    /// The user's own address and key.
    Custom,
    /// The Liftgate gateway of this computer, found on its own.
    #[serde(other)]
    Liftgate,
}

/// What to use of Liftgate.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct LiftgateChoice {
    /// Empty for the model Liftgate titles conversations with, its fast one.
    pub model: String,
    /// Run `lg up` when a translation finds the gateway stopped.
    pub auto_start: bool,
    #[serde(flatten)]
    pub unknown: Map<String, Value>,
}

impl Default for LiftgateChoice {
    fn default() -> Self {
        Self {
            model: String::new(),
            auto_start: true,
            unknown: Map::new(),
        }
    }
}

/// The user's own service, which must speak the Responses API.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct CustomService {
    /// The API's base address; `/responses` is added to it.
    pub url: String,
    pub model: String,
    #[serde(flatten)]
    pub unknown: Map<String, Value>,
}

/// What the popup does when nothing is selected.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum WithoutSelection {
    /// Translate the clipboard's text at once.
    Clipboard,
    /// Open the input box, with the clipboard offered under it.
    #[serde(other)]
    Ask,
}

/// An app that keeps the shortcut for itself: a macOS bundle identifier or
/// the name of a Windows program.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AppException {
    pub id: String,
    #[serde(default)]
    pub name: String,
    #[serde(flatten)]
    pub unknown: Map<String, Value>,
}

impl TranslateSettings {
    /// What the settings say, tidied: an address in its canonical form, a
    /// target nothing translates into dropped, each excepted app once.
    /// Refuses an address no request can go to and a shortcut other apps
    /// need for typing.
    pub(crate) fn normalized(mut self) -> Result<Self, Error> {
        if !self.shortcut.valid() {
            return Err(Error::InvalidShortcut);
        }
        self.custom.url = if self.custom.url.trim().is_empty() {
            String::new()
        } else {
            crate::request::base_address(&self.custom.url).ok_or(Error::InvalidAddress)?
        };
        self.custom.model = self.custom.model.trim().to_owned();
        self.liftgate.model = self.liftgate.model.trim().to_owned();
        self.target = self.target.filter(|target| target.is_target());
        if !self.other_target.is_target() {
            self.other_target = Language::Zh;
        }
        let mut seen = Vec::new();
        self.exceptions.retain(|app| {
            let id = app.id.trim().to_lowercase();
            let new = !id.is_empty() && !seen.contains(&id);
            seen.push(id);
            new
        });
        Ok(self)
    }
}

/// The settings at `path`, or the defaults when there is no file yet.
pub(crate) fn load(path: &Path) -> Result<TranslateSettings, Error> {
    let bytes = match std::fs::read(path) {
        Ok(bytes) => bytes,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            return Ok(TranslateSettings::default());
        }
        Err(source) => return Err(source).context(ReadSettingsSnafu { path }),
    };
    serde_json::from_slice(&bytes).context(ParseSettingsSnafu { path })
}

/// Replaces `path` with `settings`, atomically.
pub(crate) fn save(path: &Path, settings: &TranslateSettings) -> Result<(), Error> {
    let mut bytes = serde_json::to_vec_pretty(settings).context(ParseSettingsSnafu { path })?;
    bytes.push(b'\n');
    if let Some(dir) = path.parent() {
        // The data directory exists once anything ran; a fresh one is made.
        let _ = std::fs::create_dir_all(dir);
    }
    isthmus_core::durable_file::replace_contents(path, &bytes).context(WriteSettingsSnafu)
}

#[cfg(test)]
mod tests {
    use super::*;
    use isthmus_core::test_support::ScratchDir;

    /// A later version's keys survive a rewrite at every level, its new
    /// choices read as today's defaults, and a broken file is an error.
    #[test]
    fn unknown_keys_survive_and_a_broken_file_is_an_error() {
        let scratch = ScratchDir::new("settings");
        let path = scratch.path().join(SETTINGS_FILE);
        std::fs::write(
            &path,
            r#"{
                "glossary": ["Isthmus"],
                "provider": "somethingNew",
                "withoutSelection": "somethingNew",
                "target": "tlh",
                "shortcut": {"key": "KeyT", "option": true, "twice": true},
                "liftgate": {"effort": "low"},
                "custom": {"headers": {}},
                "exceptions": [{"id": "com.example.app", "since": 3}]
            }"#,
        )
        .unwrap();
        let settings = load(&path).unwrap();
        assert!(settings.enabled && settings.liftgate.auto_start);
        assert_eq!(settings.provider, Provider::Liftgate);
        assert_eq!(settings.without_selection, WithoutSelection::Ask);
        let settings = settings.normalized().unwrap();
        assert_eq!(settings.target, None);
        assert!(!settings.shortcut.control && settings.shortcut.option);
        save(&path, &settings).unwrap();
        let text = std::fs::read_to_string(&path).unwrap();
        for key in ["glossary", "twice", "effort", "headers", "since"] {
            assert!(text.contains(key), "{key} was lost: {text}");
        }
        assert_eq!(load(&path).unwrap(), settings);

        std::fs::write(&path, "{not json").unwrap();
        assert!(matches!(load(&path), Err(Error::ParseSettings { .. })));
    }
}
