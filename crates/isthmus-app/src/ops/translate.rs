//! The translator's ops: its choices and key, one text made into a request,
//! and the clipboard borrowed for a copy or a paste.

use isthmus_translate::{Language, TranslateSettings};
use serde_json::{Value, json};

use super::{arg, optional_arg};
use crate::envelope::Reply;
use crate::error::CtlError;
use crate::host::Host;
use crate::translate::{self, Private};

/// One variant per row of this subject in the ops table of
/// docs/architecture.md, carrying that op's arguments.
#[derive(Debug)]
pub(super) enum Op {
    /// The translator's choices, and what it found to translate with.
    Status,
    SettingsSet(Box<TranslateSettings>),
    /// Keep the key of the user's own service, or forget it.
    KeySet(Option<Private>),
    /// The request that translates a text, or without one, the request that
    /// checks the service.
    Prepare {
        text: Option<Private>,
        target: Option<Language>,
    },
    /// Run `lg up`.
    LiftgateStart,
    /// The apps that could keep the shortcut.
    Apps,
    /// Copy the selection of the app in front, leaving the clipboard as it
    /// was.
    Copy,
    /// Read the clipboard, letting macOS ask the user only when told to.
    Clipboard {
        ask: bool,
    },
    /// What is copied from now on is the user's.
    OwnCopy,
    /// Paste over the selection of the app in front.
    Paste(Private),
}

impl Op {
    /// `name` as one of these ops, with its arguments read from `request`.
    /// `None` when it names none of them.
    pub(super) fn parse(name: &str, request: &Value) -> Result<Option<Op>, CtlError> {
        let op = match name {
            "translate_status" => Op::Status,
            "translate_settings_set" => Op::SettingsSet(Box::new(arg(request, name, "settings")?)),
            "translate_key_set" => Op::KeySet(optional_arg(request, "key")?),
            "translate_prepare" => Op::Prepare {
                text: optional_arg(request, "text")?,
                target: optional_arg(request, "target")?,
            },
            "translate_liftgate_start" => Op::LiftgateStart,
            "translate_apps" => Op::Apps,
            "translate_copy" => Op::Copy,
            "translate_clipboard" => Op::Clipboard {
                ask: optional_arg(request, "ask")?.unwrap_or(false),
            },
            "translate_own_copy" => Op::OwnCopy,
            "translate_paste" => Op::Paste(arg(request, name, "text")?),
            _ => return Ok(None),
        };
        Ok(Some(op))
    }

    /// Runs the op against `host`.
    pub(super) fn run(self, host: &Host) -> Result<Reply, CtlError> {
        match self {
            Op::Status => Reply::data(host.translate()?.status()),
            Op::SettingsSet(settings) => Reply::data(
                host.translate()?
                    .update(*settings)
                    .map_err(CtlError::from_translate)?,
            ),
            Op::KeySet(key) => Reply::data(
                host.translate()?
                    .set_key(key.as_ref().map(|key| key.0.as_str()))
                    .map_err(CtlError::from_translate)?,
            ),
            Op::Prepare { text, target } => {
                let translator = host.translate()?;
                Reply::data(
                    match &text {
                        Some(text) => translator.prepare(&text.0, target),
                        None => translator.probe(),
                    }
                    .map_err(CtlError::from_translate)?,
                )
            }
            Op::LiftgateStart => {
                host.translate()?
                    .start_liftgate()
                    .map_err(CtlError::from_translate)?;
                Ok(Reply::Message("the gateway is up".into()))
            }
            Op::Apps => {
                let listed = host.running()?.running_apps();
                Reply::data(if listed.is_empty() {
                    isthmus_translate::running_apps()
                } else {
                    listed
                        .into_iter()
                        .map(|app| isthmus_translate::App {
                            name: app.name,
                            id: app.bundle_id,
                        })
                        .collect()
                })
            }
            Op::Copy => Reply::data(host.with_clipboard(translate::copy)?),
            Op::Clipboard { ask } => Reply::data(translate::clipboard(&*host.pasteboard()?, ask)?),
            Op::OwnCopy => {
                host.stop_awaiting_copy()?;
                Ok(Reply::Message("what is copied now is the user's".into()))
            }
            Op::Paste(text) => {
                let pasted = host.with_clipboard(|lent| translate::replace(lent, &text.0))??;
                Reply::data(json!({ "pasted": pasted }))
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use super::*;
    use crate::test_support::{FakeLink, FakeService, host_with_link, reply};

    /// The translator end to end: nothing set up is a code of its own, the
    /// user's service is asked with their key, and neither the key nor the
    /// text shows in a status or in the request's debug form.
    #[test]
    fn the_translate_ops_prepare_a_request_and_keep_the_key_quiet() {
        let link = Arc::new(FakeLink::default());
        let (host, _) = host_with_link(Arc::new(FakeService::default()), Ok(link.clone()));
        reply(host, r#"{"op": "start"}"#);

        let status = reply(host, r#"{"op": "translate_status"}"#)["data"].take();
        assert_eq!(status["settings"]["shortcut"]["key"], "Backquote");
        assert_eq!(status["liftgate"], Value::Null, "{status}");
        let nowhere = reply(host, r#"{"op": "translate_prepare", "text": "Hello"}"#);
        assert_eq!(nowhere["code"], "NOT_CONFIGURED", "{nowhere}");

        let mut settings = status["settings"].clone();
        settings["provider"] = "custom".into();
        settings["custom"] = json!({"url": "ftp://x", "model": "small"});
        let request = |settings: &Value| {
            json!({"op": "translate_settings_set", "settings": settings}).to_string()
        };
        assert_eq!(reply(host, &request(&settings))["code"], "INVALID_ARGUMENT");
        settings["custom"]["url"] = "https://api.example.com/v1".into();
        let saved = reply(host, &request(&settings));
        assert_eq!(saved["data"]["keySaved"], false, "{saved}");
        let saved = reply(host, r#"{"op": "translate_key_set", "key": "sk-1"}"#);
        assert_eq!(saved["data"]["keySaved"], true, "{saved}");
        assert!(!saved.to_string().contains("sk-1"));

        let prepared = reply(
            host,
            r#"{"op": "translate_prepare", "text": "你好", "target": "ja"}"#,
        );
        let data = &prepared["data"];
        assert_eq!(data["request"]["key"], "sk-1", "{prepared}");
        assert_eq!(data["direction"]["target"], "ja");
        assert_eq!(data["direction"]["source"]["language"], "zh");
        assert_eq!(data["service"]["base"], "https://api.example.com/v1");
        let probe = reply(host, r#"{"op": "translate_prepare"}"#);
        assert_eq!(probe["data"]["direction"], Value::Null, "{probe}");

        let op = super::super::Op::parse(r#"{"op": "translate_key_set", "key": "sk-1"}"#).unwrap();
        assert!(!format!("{op:?}").contains("sk-1"));

        // Without permission nothing is read until the user asks for it.
        let taken = reply(host, r#"{"op": "translate_clipboard"}"#);
        assert_eq!(taken["data"]["access"], "ask", "{taken}");
        assert_eq!(taken["data"]["concealed"], false, "it was not read");
        let asked = reply(host, r#"{"op": "translate_clipboard", "ask": true}"#);
        assert_eq!(asked["data"]["concealed"], true, "{asked}");
        assert_eq!(asked["data"]["text"], Value::Null);
        let copied = reply(host, r#"{"op": "translate_copy"}"#);
        assert_eq!(copied["data"]["text"], Value::Null, "{copied}");
        let own = reply(host, r#"{"op": "translate_own_copy"}"#);
        assert_eq!(own["success"], true, "{own}");
        assert_eq!(
            *link.calls.lock(),
            [
                "read clipboard",
                "read clipboard",
                "borrow clipboard",
                "stop awaiting copy"
            ]
        );

        let forgotten = reply(host, r#"{"op": "translate_key_set", "key": null}"#);
        assert_eq!(forgotten["data"]["keySaved"], false);
    }
}
