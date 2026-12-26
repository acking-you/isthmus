//! `translate.json`: the translator's choices, read by every later version.
//!
//! Like every Isthmus settings file, fields are added with defaults, keys
//! this version does not know survive a rewrite (the `unknown` maps), and a
//! file that cannot be read is an error, never silently the defaults. The
//! API key is not in here.
//!
//! This crate decides what the file holds, its defaults and what a saved
//! choice is tidied to. The service reads and replaces the file, and decides
//! when to save and what a change of address does to the key.

use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};
use snafu::Snafu;

use isthmus_language::Language;
use isthmus_translate_shortcut::Shortcut;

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

/// Why settings were refused before anything was saved.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Snafu)]
pub enum Invalid {
    /// The shortcut is a key other apps need for typing.
    #[snafu(display("the shortcut needs Ctrl, Alt, Command or a function key"))]
    Shortcut,

    /// The address is not one a request can go to.
    #[snafu(display("the address must start with http:// or https:// and name a server"))]
    Address,
}

impl TranslateSettings {
    /// What the settings say, tidied: an address in its canonical form, a
    /// target nothing translates into dropped, each excepted app once.
    /// Refuses an address no request can go to and a shortcut other apps
    /// need for typing.
    pub fn normalized(mut self) -> Result<Self, Invalid> {
        if !self.shortcut.valid() {
            return Err(Invalid::Shortcut);
        }
        self.custom.url = if self.custom.url.trim().is_empty() {
            String::new()
        } else {
            isthmus_responses::base_address(&self.custom.url).ok_or(Invalid::Address)?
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

#[cfg(test)]
mod tests {
    use super::*;

    /// A later version's keys survive a rewrite at every level, and its new
    /// choices read as today's defaults.
    #[test]
    fn unknown_keys_survive_and_new_choices_read_as_the_defaults() {
        let settings: TranslateSettings = serde_json::from_str(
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
        assert!(settings.enabled && settings.liftgate.auto_start);
        assert_eq!(settings.provider, Provider::Liftgate);
        assert_eq!(settings.without_selection, WithoutSelection::Ask);
        let settings = settings.normalized().unwrap();
        assert_eq!(settings.target, None);
        assert!(!settings.shortcut.control && settings.shortcut.option);
        let text = serde_json::to_string(&settings).unwrap();
        for key in ["glossary", "twice", "effort", "headers", "since"] {
            assert!(text.contains(key), "{key} was lost: {text}");
        }
        let again: TranslateSettings = serde_json::from_str(&text).unwrap();
        assert_eq!(again, settings);
    }
}
