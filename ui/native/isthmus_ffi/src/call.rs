//! One export for every operation: `isthmus_call_json` takes
//! `{"op": "…", …camelCase args}` and answers with the envelope.
//!
//! A request is parsed whole into an [`Op`] before anything runs, so a
//! malformed one is `INVALID_ARGUMENT` whatever state the service is in, and
//! [`run`] matches every op with no catch-all: a new op is a new variant,
//! and the compiler points at the arm it needs. A new operation is an op
//! here (and in the Dart client, its implementation and its fake), never a
//! new export.

use std::ffi::c_char;
use std::path::PathBuf;

use isthmus_input::status::{PermissionKind, SettingsPane};
use isthmus_input::{Preset, PresetTarget, Settings};
use isthmus_link::DeviceId;
use isthmus_translate::{Language, TranslateSettings};
use serde::de::DeserializeOwned;
use serde_json::{Value, json};

use crate::error::{CtlError, ErrorCode};
use crate::handle::IsthmusHandle;
use crate::host::{Host, Link, Shutdown};
use crate::response::{Reply, parse_c_string, respond};
use crate::translate::{self, Private};
use crate::update;

/// A request, parsed and validated: one variant per row of the ops table in
/// docs/architecture.md, carrying that op's arguments.
#[derive(Debug)]
enum Op {
    Start,
    Status,
    SettingsGet,
    /// Boxed: the settings dwarf every other op.
    SettingsSet(Box<Settings>),
    PresetApply {
        preset: Preset,
        target: PresetTarget,
    },
    Devices,
    RunningApps,
    PermissionRequest(PermissionKind),
    OpenSettingsPane(SettingsPane),
    Restore,
    /// Lift one keyboard's mapping so the app can see which key it sends
    /// beside the space bar (its Mac/Windows mode).
    LayoutProbeBegin(String),
    LayoutProbeEnd,
    LoginItemGet,
    LoginItemSet(bool),
    Shutdown,
    /// File sharing's snapshot.
    LinkStatus,
    /// Ask a device to pair; it shows a code.
    LinkPair(DeviceId),
    /// Ask the device at an address to pair, for a network that hides it.
    LinkPairAddress(String),
    /// The code read off the other device.
    LinkPairCode(String),
    /// Accept the pairing another device asked for, or confirm the digits of
    /// one this device asked for by address.
    LinkPairAccept,
    /// Cancel or dismiss the pairing shown.
    LinkPairCancel,
    LinkUnpair(DeviceId),
    LinkSend {
        peer: DeviceId,
        paths: Vec<PathBuf>,
    },
    LinkTransferCancel(String),
    LinkTransfersClear,
    LinkRename(String),
    /// Show a received transfer (or, without an id, the receive folder) in
    /// the file manager.
    LinkReveal(Option<String>),
    /// Put received files in a folder, or (without one) back in Downloads.
    LinkReceiveDirSet(Option<PathBuf>),
    /// Share the clipboard with paired devices, or stop.
    LinkClipboardSet(bool),
    /// Raise macOS's clipboard prompt once.
    ClipboardRequestAccess,
    /// Keep-awake's choice and whether it is in effect.
    AwakeStatus,
    /// Turn keeping the computer awake on or off.
    AwakeSet(bool),
    /// The translator's choices, and what it found to translate with.
    TranslateStatus,
    TranslateSettingsSet(Box<TranslateSettings>),
    /// Keep the key of the user's own service, or forget it.
    TranslateKeySet(Option<Private>),
    /// The request that translates a text, or without one, the request that
    /// checks the service.
    TranslatePrepare {
        text: Option<Private>,
        target: Option<Language>,
    },
    /// Run `lg up`.
    TranslateLiftgateStart,
    /// The apps that could keep the shortcut.
    TranslateApps,
    /// Copy the selection of the app in front, leaving the clipboard as it
    /// was.
    TranslateCopy,
    /// Read the clipboard, letting macOS ask the user only when told to.
    TranslateClipboard {
        ask: bool,
    },
    /// What is copied from now on is the user's.
    TranslateOwnCopy,
    /// Paste over the selection of the app in front.
    TranslatePaste(Private),
    /// Whether a release manifest carries the release key's signature.
    UpdateVerify {
        key: isthmus_update_signature::PublicKey,
        message: Vec<u8>,
        signature: Vec<u8>,
    },
}

impl Op {
    /// Reads a request's text. Anything but a JSON object with a known `op`
    /// and that op's arguments is `INVALID_ARGUMENT`.
    fn parse(text: &str) -> Result<Op, CtlError> {
        let request: Value = serde_json::from_str(text).map_err(|error| {
            CtlError::invalid_argument(format!("the request is not JSON: {error}"))
        })?;
        let name = request
            .get("op")
            .and_then(Value::as_str)
            .ok_or_else(|| CtlError::invalid_argument("the request has no `op`"))?;
        let op = match name {
            "start" => Op::Start,
            "status" => Op::Status,
            "settings_get" => Op::SettingsGet,
            "settings_set" => Op::SettingsSet(Box::new(arg(&request, name, "settings")?)),
            "preset_apply" => Op::PresetApply {
                preset: arg(&request, name, "preset")?,
                // `all` when left out: the one-click switch is the common case.
                target: optional_arg(&request, "target")?.unwrap_or(PresetTarget::All),
            },
            "devices" => Op::Devices,
            "running_apps" => Op::RunningApps,
            "permission_request" => Op::PermissionRequest(arg(&request, name, "kind")?),
            "open_settings_pane" => Op::OpenSettingsPane(arg(&request, name, "pane")?),
            "restore" => Op::Restore,
            "layout_probe_begin" => Op::LayoutProbeBegin(arg(&request, name, "deviceId")?),
            "layout_probe_end" => Op::LayoutProbeEnd,
            "login_item_get" => Op::LoginItemGet,
            "login_item_set" => Op::LoginItemSet(arg(&request, name, "enabled")?),
            "shutdown" => Op::Shutdown,
            "link_status" => Op::LinkStatus,
            "link_pair" => Op::LinkPair(arg(&request, name, "peerId")?),
            "link_pair_address" => Op::LinkPairAddress(arg(&request, name, "address")?),
            "link_pair_code" => Op::LinkPairCode(arg(&request, name, "code")?),
            "link_pair_accept" => Op::LinkPairAccept,
            "link_pair_cancel" => Op::LinkPairCancel,
            "link_unpair" => Op::LinkUnpair(arg(&request, name, "peerId")?),
            "link_send" => Op::LinkSend {
                peer: arg(&request, name, "peerId")?,
                paths: arg(&request, name, "paths")?,
            },
            "link_transfer_cancel" => Op::LinkTransferCancel(arg(&request, name, "id")?),
            "link_transfers_clear" => Op::LinkTransfersClear,
            "link_rename" => Op::LinkRename(arg(&request, name, "name")?),
            "link_reveal" => Op::LinkReveal(optional_arg(&request, "id")?),
            "link_receive_dir_set" => Op::LinkReceiveDirSet(optional_arg(&request, "path")?),
            "link_clipboard_set" => Op::LinkClipboardSet(arg(&request, name, "enabled")?),
            "clipboard_request_access" => Op::ClipboardRequestAccess,
            "awake_status" => Op::AwakeStatus,
            "awake_set" => Op::AwakeSet(arg(&request, name, "enabled")?),
            "translate_status" => Op::TranslateStatus,
            "translate_settings_set" => {
                Op::TranslateSettingsSet(Box::new(arg(&request, name, "settings")?))
            }
            "translate_key_set" => Op::TranslateKeySet(optional_arg(&request, "key")?),
            "translate_prepare" => Op::TranslatePrepare {
                text: optional_arg(&request, "text")?,
                target: optional_arg(&request, "target")?,
            },
            "translate_liftgate_start" => Op::TranslateLiftgateStart,
            "translate_apps" => Op::TranslateApps,
            "translate_copy" => Op::TranslateCopy,
            "translate_clipboard" => Op::TranslateClipboard {
                ask: optional_arg(&request, "ask")?.unwrap_or(false),
            },
            "translate_own_copy" => Op::TranslateOwnCopy,
            "translate_paste" => Op::TranslatePaste(arg(&request, name, "text")?),
            "update_verify" => {
                let bytes = |field: &str| -> Result<Vec<u8>, CtlError> {
                    let text: String = arg(&request, name, field)?;
                    update::decode(field, &text)
                };
                Op::UpdateVerify {
                    key: update::public_key(&bytes("publicKey")?)?,
                    message: bytes("message")?,
                    signature: bytes("signature")?,
                }
            }
            other => {
                return Err(CtlError::invalid_argument(format!("unknown op `{other}`")));
            }
        };
        Ok(op)
    }
}

/// A required argument of `op`.
fn arg<T: DeserializeOwned>(request: &Value, op: &str, name: &str) -> Result<T, CtlError> {
    optional_arg(request, name)?
        .ok_or_else(|| CtlError::invalid_argument(format!("`{op}` needs `{name}`")))
}

/// An argument that may be left out; present but malformed is an error.
fn optional_arg<T: DeserializeOwned>(request: &Value, name: &str) -> Result<Option<T>, CtlError> {
    match request.get(name) {
        None | Some(Value::Null) => Ok(None),
        Some(value) => T::deserialize(value)
            .map(Some)
            .map_err(|error| CtlError::invalid_argument(format!("`{name}` is not valid: {error}"))),
    }
}

/// Runs `op` against `host`. Every op but `start`, `shutdown` and
/// `update_verify` needs the service running.
fn run(host: &Host, op: Op) -> Result<Reply, CtlError> {
    match op {
        Op::Start => Reply::data(host.start()?.status()),
        Op::Status => Reply::data(host.running()?.status()),
        Op::SettingsGet => Reply::data(host.running()?.settings()),
        Op::SettingsSet(settings) => Reply::data(
            host.running()?
                .update_settings(*settings)
                .map_err(CtlError::from_service)?,
        ),
        Op::PresetApply { preset, target } => Reply::data(
            host.running()?
                .apply_preset(preset, target)
                .map_err(CtlError::from_service)?,
        ),
        Op::Devices => Reply::data(host.running()?.devices()),
        Op::RunningApps => Reply::data(host.running()?.running_apps()),
        Op::PermissionRequest(kind) => Reply::data(host.running()?.request_permission(kind)),
        Op::OpenSettingsPane(pane) => {
            host.running()?
                .open_settings_pane(pane)
                .map_err(CtlError::from_service)?;
            Ok(Reply::Message("System Settings is open".into()))
        }
        Op::Restore => Reply::data(host.running()?.restore().map_err(CtlError::from_service)?),
        Op::LayoutProbeBegin(device_id) => {
            host.running()?
                .begin_layout_probe(&device_id)
                .map_err(CtlError::from_service)?;
            Ok(Reply::Message("the keyboard's mapping is lifted".into()))
        }
        Op::LayoutProbeEnd => {
            host.running()?.end_layout_probe();
            Ok(Reply::Message("the keyboard is mapped again".into()))
        }
        Op::LoginItemGet => Reply::data(json!({"state": host.running()?.login_item()})),
        Op::LoginItemSet(enabled) => {
            let state = host
                .running()?
                .set_login_item(enabled)
                .map_err(CtlError::from_service)?;
            Reply::data(json!({ "state": state }))
        }
        Op::LinkStatus => link_status(&*host.link()?),
        Op::LinkPair(peer) => {
            host.link()?.pair(&peer).map_err(CtlError::from_link)?;
            Ok(Reply::Message("the other device shows a code".into()))
        }
        Op::LinkPairAddress(address) => {
            host.link()?
                .pair_address(&address)
                .map_err(CtlError::from_link)?;
            Ok(Reply::Message("reaching the address".into()))
        }
        Op::LinkPairCode(code) => {
            host.link()?
                .enter_code(&code)
                .map_err(CtlError::from_link)?;
            Ok(Reply::Message("checking the code".into()))
        }
        Op::LinkPairAccept => {
            host.link()?.accept_pairing().map_err(CtlError::from_link)?;
            Ok(Reply::Message("accepted".into()))
        }
        Op::LinkPairCancel => {
            host.link()?.cancel_pairing();
            Ok(Reply::Message("the pairing is closed".into()))
        }
        Op::LinkUnpair(peer) => {
            host.link()?.unpair(&peer).map_err(CtlError::from_link)?;
            Ok(Reply::Message("unpaired".into()))
        }
        Op::LinkSend { peer, paths } => {
            let id = host
                .link()?
                .send(&peer, paths)
                .map_err(CtlError::from_link)?;
            Reply::data(json!({ "id": id }))
        }
        Op::LinkTransferCancel(id) => {
            host.link()?
                .cancel_transfer(&id)
                .map_err(CtlError::from_link)?;
            Ok(Reply::Message("canceling".into()))
        }
        Op::LinkTransfersClear => {
            host.link()?.clear_transfers();
            Ok(Reply::Message("cleared".into()))
        }
        Op::LinkRename(name) => {
            host.link()?.rename(&name).map_err(CtlError::from_link)?;
            link_status(&*host.link()?)
        }
        Op::LinkReveal(id) => {
            host.link()?
                .reveal(id.as_deref())
                .map_err(CtlError::from_link)?;
            Ok(Reply::Message("shown".into()))
        }
        Op::LinkReceiveDirSet(dir) => {
            host.link()?
                .set_receive_dir(dir)
                .map_err(CtlError::from_link)?;
            link_status(&*host.link()?)
        }
        Op::LinkClipboardSet(enabled) => {
            host.link()?
                .set_clipboard_sharing(enabled)
                .map_err(CtlError::from_link)?;
            link_status(&*host.link()?)
        }
        Op::ClipboardRequestAccess => {
            host.link()?.request_clipboard_access();
            Ok(Reply::Message("macOS asks now".into()))
        }
        Op::AwakeStatus => Reply::data(host.awake()?.status()),
        Op::AwakeSet(enabled) => {
            Reply::data(host.awake()?.set(enabled).map_err(CtlError::from_awake)?)
        }
        Op::TranslateStatus => Reply::data(host.translate()?.status()),
        Op::TranslateSettingsSet(settings) => Reply::data(
            host.translate()?
                .update(*settings)
                .map_err(CtlError::from_translate)?,
        ),
        Op::TranslateKeySet(key) => Reply::data(
            host.translate()?
                .set_key(key.as_ref().map(|key| key.0.as_str()))
                .map_err(CtlError::from_translate)?,
        ),
        Op::TranslatePrepare { text, target } => {
            let translator = host.translate()?;
            Reply::data(
                match &text {
                    Some(text) => translator.prepare(&text.0, target),
                    None => translator.probe(),
                }
                .map_err(CtlError::from_translate)?,
            )
        }
        Op::TranslateLiftgateStart => {
            host.translate()?
                .start_liftgate()
                .map_err(CtlError::from_translate)?;
            Ok(Reply::Message("the gateway is up".into()))
        }
        Op::TranslateApps => {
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
        Op::TranslateCopy => Reply::data(host.with_clipboard(translate::copy)?),
        Op::TranslateClipboard { ask } => {
            Reply::data(translate::clipboard(&*host.pasteboard()?, ask)?)
        }
        Op::TranslateOwnCopy => {
            host.stop_awaiting_copy()?;
            Ok(Reply::Message("what is copied now is the user's".into()))
        }
        Op::TranslatePaste(text) => {
            let pasted = host.with_clipboard(|lent| translate::replace(lent, &text.0))??;
            Reply::data(json!({ "pasted": pasted }))
        }
        Op::UpdateVerify {
            key,
            message,
            signature,
        } => Reply::data(json!({ "valid": key.verifies(&message, &signature) })),
        Op::Shutdown => Ok(Reply::Message(
            match host.shutdown() {
                Shutdown::Stopped => "Isthmus stopped and put everything back",
                Shutdown::NeverStarted => "Isthmus was not running",
                Shutdown::AlreadyStopped => "Isthmus had already stopped",
            }
            .into(),
        )),
    }
}

/// File sharing's snapshot with what this computer's clipboard allows
/// beside it (`clipboardAccess`): one read for the Devices page, and a
/// choice made in System Settings shows as a change of it.
fn link_status(link: &dyn Link) -> Result<Reply, CtlError> {
    let mut status = serde_json::to_value(link.status())
        .map_err(|error| CtlError::new(ErrorCode::Internal, error.to_string()))?;
    let access = serde_json::to_value(link.clipboard())
        .map_err(|error| CtlError::new(ErrorCode::Internal, error.to_string()))?;
    if let Value::Object(fields) = &mut status {
        fields.insert("clipboardAccess".into(), access);
    }
    Reply::data(status)
}

/// Runs one operation and answers with the envelope, which the caller frees
/// with `isthmus_free_string`. Blocking: Dart calls it on a worker isolate.
///
/// # Safety
/// `handle` must be null or a live handle from `isthmus_create`; `request`
/// null or a NUL-terminated string, both valid for the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn isthmus_call_json(
    handle: *mut IsthmusHandle,
    request: *const c_char,
) -> *mut c_char {
    // SAFETY: null or live for the call, as the caller guarantees.
    respond(unsafe { handle.as_ref() }, |handle| {
        // SAFETY: null or NUL-terminated and live, as the caller guarantees.
        let text = unsafe { parse_c_string(request, "request") }?;
        run(handle.host, Op::parse(&text)?)
    })
}

#[cfg(test)]
mod tests {
    use std::ffi::CString;
    use std::sync::Arc;
    use std::sync::atomic::Ordering;

    use isthmus_input::settings::{KeyboardStyle, ProfileStyle};

    use super::*;
    use crate::error::ErrorCode;
    use crate::handle::{isthmus_create, isthmus_destroy};
    use crate::test_support::{
        FakeAwake, FakeLink, FakeService, host_with, host_with_link, host_with_parts, take_reply,
    };

    /// Calls the export as Dart does, with a handle on `handle`'s host.
    fn call(handle: *mut IsthmusHandle, request: &str) -> Value {
        let request = CString::new(request).unwrap();
        // SAFETY: a live handle and a NUL-terminated request.
        take_reply(unsafe { isthmus_call_json(handle, request.as_ptr()) })
    }

    /// A handle on a host whose service is `fake`; freed by the caller with
    /// `isthmus_destroy`.
    fn fake_handle(fake: Arc<FakeService>) -> *mut IsthmusHandle {
        let (host, _) = host_with(fake);
        Box::into_raw(Box::new(IsthmusHandle::new(host)))
    }

    fn destroy(handle: *mut IsthmusHandle) {
        // SAFETY: from `Box::into_raw`, no call in flight.
        unsafe { isthmus_destroy(handle) };
    }

    /// Malformed requests are refused before anything runs, on the
    /// process's real handle, whose service the tests never start.
    #[test]
    fn malformed_requests_are_invalid_arguments() {
        let handle = isthmus_create();
        for request in [
            "not json",
            "[1, 2]",
            r#"{"noop": 1}"#,
            r#"{"op": 5}"#,
            r#"{"op": "explode"}"#,
            r#"{"op": "preset_apply"}"#,
            r#"{"op": "preset_apply", "preset": "linux"}"#,
            r#"{"op": "preset_apply", "preset": "windows", "target": "trackpad"}"#,
            r#"{"op": "settings_set"}"#,
            r#"{"op": "settings_set", "settings": 7}"#,
            r#"{"op": "permission_request", "kind": "camera"}"#,
            r#"{"op": "open_settings_pane", "pane": "displays"}"#,
            r#"{"op": "login_item_set", "enabled": "yes"}"#,
            r#"{"op": "link_pair"}"#,
            r#"{"op": "link_pair", "peerId": "../../etc"}"#,
            r#"{"op": "link_send", "peerId": "0123456789abcdef"}"#,
            r#"{"op": "link_send", "peerId": "0123456789abcdef", "paths": "a"}"#,
            r#"{"op": "link_pair_code", "code": 123456}"#,
            r#"{"op": "link_pair_address"}"#,
            r#"{"op": "link_reveal", "id": 5}"#,
            r#"{"op": "link_receive_dir_set", "path": 5}"#,
            r#"{"op": "awake_set"}"#,
            r#"{"op": "awake_set", "enabled": 1}"#,
            r#"{"op": "translate_settings_set"}"#,
            r#"{"op": "translate_key_set", "key": 5}"#,
            r#"{"op": "translate_prepare", "text": ["a"]}"#,
            r#"{"op": "translate_paste"}"#,
            r#"{"op": "update_verify", "message": "", "signature": ""}"#,
            r#"{"op": "update_verify", "message": "!", "signature": "", "publicKey": "LxkcyLr5tYLTchPoLCqIE1Jl3lylRM3/SAZ6wZ+6no8="}"#,
            r#"{"op": "update_verify", "message": "", "signature": "", "publicKey": "AAAA"}"#,
        ] {
            let reply = call(handle, request);
            assert_eq!(reply["success"], false, "{request}");
            assert_eq!(reply["code"], "INVALID_ARGUMENT", "{request}: {reply}");
        }
        // SAFETY: a live handle; null is allowed for the request.
        let reply = take_reply(unsafe { isthmus_call_json(handle, std::ptr::null()) });
        assert_eq!(reply["code"], "INVALID_ARGUMENT");
        destroy(handle);
    }

    /// A call without a handle never reaches the service.
    #[test]
    fn a_null_handle_is_an_invalid_argument() {
        let reply = call(std::ptr::null_mut(), r#"{"op": "status"}"#);
        assert_eq!(reply["success"], false);
        assert_eq!(reply["code"], "INVALID_ARGUMENT");
    }

    /// Before `start`, every op that needs the service says it is not
    /// running, on the process's real handle, whose service the tests never
    /// start.
    #[test]
    fn ops_before_start_are_not_running() {
        let handle = isthmus_create();
        for request in [
            r#"{"op": "status"}"#,
            r#"{"op": "settings_get"}"#,
            r#"{"op": "settings_set", "settings": {}}"#,
            r#"{"op": "preset_apply", "preset": "windows", "target": "all"}"#,
            r#"{"op": "devices"}"#,
            r#"{"op": "running_apps"}"#,
            r#"{"op": "permission_request", "kind": "accessibility"}"#,
            r#"{"op": "open_settings_pane", "pane": "loginItems"}"#,
            r#"{"op": "restore"}"#,
            r#"{"op": "login_item_get"}"#,
            r#"{"op": "login_item_set", "enabled": true}"#,
            r#"{"op": "link_status"}"#,
            r#"{"op": "link_transfers_clear"}"#,
            r#"{"op": "awake_status"}"#,
            r#"{"op": "awake_set", "enabled": true}"#,
            r#"{"op": "translate_status"}"#,
            r#"{"op": "translate_prepare", "text": "a"}"#,
            r#"{"op": "translate_copy"}"#,
        ] {
            let reply = call(handle, request);
            assert_eq!(reply["success"], false, "{request}");
            assert_eq!(reply["code"], "NOT_RUNNING", "{request}: {reply}");
        }
        destroy(handle);
    }

    /// The op table end to end against a fake: each op reaches the service
    /// with its arguments and answers with the documented shape.
    #[test]
    fn every_op_reaches_the_service_with_its_arguments() {
        let fake = Arc::new(FakeService::default());
        let handle = fake_handle(fake.clone());

        let status = call(handle, r#"{"op": "start"}"#);
        assert_eq!(status["success"], true, "{status}");
        assert_eq!(status["data"]["version"], "fake");
        assert_eq!(call(handle, r#"{"op": "start"}"#)["data"], status["data"]);
        assert_eq!(call(handle, r#"{"op": "status"}"#)["data"], status["data"]);

        let saved = call(
            handle,
            r#"{"op": "settings_set", "settings": {"enabled": true, "keyboard": {"defaultStyle": "mac"}}}"#,
        );
        assert_eq!(saved["data"]["enabled"], true, "{saved}");
        assert_eq!(
            fake.settings.lock().keyboard.default_style,
            KeyboardStyle::Mac
        );
        assert_eq!(
            call(handle, r#"{"op": "settings_get"}"#)["data"],
            saved["data"]
        );

        let preset = call(
            handle,
            r#"{"op": "preset_apply", "preset": "windows", "target": "keyboard"}"#,
        );
        assert_eq!(
            preset["data"]["keyboard"]["defaultStyle"], "windows",
            "{preset}"
        );
        call(handle, r#"{"op": "preset_apply", "preset": "mac"}"#);
        let settings = fake.settings.lock().clone();
        assert_eq!(
            settings.keyboard.style(),
            ProfileStyle::Mac,
            "no target means all"
        );
        assert_eq!(
            settings.mouse.style(),
            ProfileStyle::Mac,
            "no target means all"
        );

        assert_eq!(call(handle, r#"{"op": "devices"}"#)["data"], json!([]));
        assert_eq!(
            call(handle, r#"{"op": "running_apps"}"#)["data"][0]["bundleId"],
            "com.apple.finder"
        );
        let asked = call(
            handle,
            r#"{"op": "permission_request", "kind": "accessibility"}"#,
        );
        assert_eq!(asked["data"]["version"], "fake");
        assert_eq!(
            *fake.permissions.lock(),
            vec![PermissionKind::Accessibility]
        );

        let opened = call(
            handle,
            r#"{"op": "open_settings_pane", "pane": "loginItems"}"#,
        );
        assert_eq!(opened["success"], true);
        assert!(opened["message"].is_string() && opened.get("data").is_none());
        assert_eq!(*fake.panes.lock(), vec![SettingsPane::LoginItems]);

        assert_eq!(
            call(handle, r#"{"op": "restore"}"#)["data"]["enabled"],
            false
        );

        assert_eq!(
            call(handle, r#"{"op": "login_item_get"}"#)["data"],
            json!({"state": "disabled"})
        );
        assert_eq!(
            call(handle, r#"{"op": "login_item_set", "enabled": true}"#)["data"],
            json!({"state": "enabled"})
        );

        let stopped = call(handle, r#"{"op": "shutdown"}"#);
        assert_eq!(stopped["success"], true);
        assert!(stopped["message"].is_string());
        assert_eq!(fake.shutdowns.load(Ordering::SeqCst), 1);
        assert_eq!(call(handle, r#"{"op": "status"}"#)["code"], "NOT_RUNNING");
        destroy(handle);
    }

    /// The link ops reach file sharing with their arguments and answer with
    /// the documented shapes.
    #[test]
    fn every_link_op_reaches_file_sharing_with_its_arguments() {
        let link = Arc::new(FakeLink::default());
        let (host, _) = host_with_link(Arc::new(FakeService::default()), Ok(link.clone()));
        let handle = Box::into_raw(Box::new(IsthmusHandle::new(host)));
        call(handle, r#"{"op": "start"}"#);

        let status = call(handle, r#"{"op": "link_status"}"#);
        assert_eq!(status["data"]["me"]["name"], "Fake Mac", "{status}");
        let peer = "0123456789abcdef";
        let ok = |reply: Value| assert_eq!(reply["success"], true, "{reply}");
        ok(call(
            handle,
            &format!(r#"{{"op": "link_pair", "peerId": "{peer}"}}"#),
        ));
        ok(call(
            handle,
            r#"{"op": "link_pair_code", "code": "123 456"}"#,
        ));
        ok(call(
            handle,
            r#"{"op": "link_pair_address", "address": "192.168.1.20"}"#,
        ));
        ok(call(handle, r#"{"op": "link_pair_accept"}"#));
        ok(call(
            handle,
            r#"{"op": "link_clipboard_set", "enabled": false}"#,
        ));
        let status = call(handle, r#"{"op": "link_status"}"#);
        let access = &status["data"]["clipboardAccess"];
        assert_eq!(access["access"], "ask", "{status}");
        assert_eq!(access["blocked"], 2, "{status}");
        ok(call(handle, r#"{"op": "clipboard_request_access"}"#));
        ok(call(handle, r#"{"op": "link_pair_cancel"}"#));
        let sent = call(
            handle,
            &format!(
                r#"{{"op": "link_send", "peerId": "{peer}", "paths": ["/tmp/a", "/tmp/b c"]}}"#
            ),
        );
        assert_eq!(sent["data"]["id"], "fake-transfer", "{sent}");
        ok(call(
            handle,
            r#"{"op": "link_transfer_cancel", "id": "fake-transfer"}"#,
        ));
        ok(call(handle, r#"{"op": "link_transfers_clear"}"#));
        ok(call(handle, r#"{"op": "link_reveal"}"#));
        ok(call(
            handle,
            r#"{"op": "link_reveal", "id": "fake-transfer"}"#,
        ));
        let moved = call(
            handle,
            r#"{"op": "link_receive_dir_set", "path": "/tmp/in"}"#,
        );
        assert_eq!(moved["data"]["receiveDir"], "/fake/Downloads", "{moved}");
        assert_eq!(moved["data"]["receiveDirChosen"], false, "{moved}");
        ok(call(handle, r#"{"op": "link_receive_dir_set"}"#));
        let renamed = call(handle, r#"{"op": "link_rename", "name": "Desk"}"#);
        assert_eq!(renamed["data"]["me"]["name"], "Fake Mac");
        ok(call(
            handle,
            &format!(r#"{{"op": "link_unpair", "peerId": "{peer}"}}"#),
        ));

        assert_eq!(
            *link.calls.lock(),
            vec![
                format!("pair {peer}"),
                "code 123 456".to_owned(),
                "pair at 192.168.1.20".to_owned(),
                "accept pairing".to_owned(),
                "clipboard false".to_owned(),
                "clipboard access".to_owned(),
                "cancel pairing".to_owned(),
                format!("send {peer} /tmp/a|/tmp/b c"),
                "cancel fake-transfer".to_owned(),
                "clear".to_owned(),
                "reveal -".to_owned(),
                "reveal fake-transfer".to_owned(),
                "receive dir /tmp/in".to_owned(),
                "receive dir -".to_owned(),
                "rename Desk".to_owned(),
                format!("unpair {peer}"),
            ]
        );
        call(handle, r#"{"op": "shutdown"}"#);
        assert_eq!(link.shutdowns.load(Ordering::SeqCst), 1);
        destroy(handle);
    }

    /// File sharing that cannot start leaves the keyboard and mouse
    /// running, and the link ops say why with the failure's own code.
    #[test]
    fn a_link_that_cannot_start_leaves_the_rest_running() {
        let failure = CtlError::new(ErrorCode::Unavailable, "no network");
        let (host, _) = host_with_link(Arc::new(FakeService::default()), Err(failure));
        let handle = Box::into_raw(Box::new(IsthmusHandle::new(host)));
        assert_eq!(call(handle, r#"{"op": "start"}"#)["success"], true);
        assert_eq!(call(handle, r#"{"op": "status"}"#)["success"], true);
        let reply = call(handle, r#"{"op": "link_status"}"#);
        assert_eq!(reply["code"], "UNAVAILABLE", "{reply}");
        destroy(handle);
    }

    /// The service's own failures keep their code across the boundary.
    #[test]
    fn a_service_failure_keeps_its_code() {
        let fake = Arc::new(FakeService::default());
        fake.fail_login_item.store(true, Ordering::SeqCst);
        let handle = fake_handle(fake);
        call(handle, r#"{"op": "start"}"#);
        let reply = call(handle, r#"{"op": "login_item_set", "enabled": true}"#);
        assert_eq!(reply["success"], false);
        assert_eq!(reply["code"], "UNSUPPORTED", "{reply}");
        destroy(handle);
    }

    /// A panic in the service is an `INTERNAL` answer through the real
    /// export, and the service keeps answering afterwards.
    #[test]
    fn a_panicking_service_is_an_internal_failure() {
        let fake = Arc::new(FakeService::default());
        let handle = fake_handle(fake.clone());
        call(handle, r#"{"op": "start"}"#);
        fake.panic_on_status.store(true, Ordering::SeqCst);
        let reply = call(handle, r#"{"op": "status"}"#);
        assert_eq!(reply["success"], false);
        assert_eq!(reply["code"], "INTERNAL");
        fake.panic_on_status.store(false, Ordering::SeqCst);
        assert_eq!(call(handle, r#"{"op": "status"}"#)["success"], true);
        destroy(handle);
    }

    /// The translator end to end: nothing set up is a code of its own, the
    /// user's service is asked with their key, and neither the key nor the
    /// text shows in a status or in the request's debug form.
    #[test]
    fn the_translate_ops_prepare_a_request_and_keep_the_key_quiet() {
        let link = Arc::new(FakeLink::default());
        let (host, _) = host_with_link(Arc::new(FakeService::default()), Ok(link.clone()));
        let handle = Box::into_raw(Box::new(IsthmusHandle::new(host)));
        call(handle, r#"{"op": "start"}"#);

        let status = call(handle, r#"{"op": "translate_status"}"#)["data"].take();
        assert_eq!(status["settings"]["shortcut"]["key"], "Backquote");
        assert_eq!(status["liftgate"], Value::Null, "{status}");
        let nowhere = call(handle, r#"{"op": "translate_prepare", "text": "Hello"}"#);
        assert_eq!(nowhere["code"], "NOT_CONFIGURED", "{nowhere}");

        let mut settings = status["settings"].clone();
        settings["provider"] = "custom".into();
        settings["custom"] = json!({"url": "ftp://x", "model": "small"});
        let request = |settings: &Value| {
            json!({"op": "translate_settings_set", "settings": settings}).to_string()
        };
        assert_eq!(
            call(handle, &request(&settings))["code"],
            "INVALID_ARGUMENT"
        );
        settings["custom"]["url"] = "https://api.example.com/v1".into();
        let saved = call(handle, &request(&settings));
        assert_eq!(saved["data"]["keySaved"], false, "{saved}");
        let saved = call(handle, r#"{"op": "translate_key_set", "key": "sk-1"}"#);
        assert_eq!(saved["data"]["keySaved"], true, "{saved}");
        assert!(!saved.to_string().contains("sk-1"));

        let prepared = call(
            handle,
            r#"{"op": "translate_prepare", "text": "你好", "target": "ja"}"#,
        );
        let data = &prepared["data"];
        assert_eq!(data["request"]["key"], "sk-1", "{prepared}");
        assert_eq!(data["direction"]["target"], "ja");
        assert_eq!(data["direction"]["source"]["language"], "zh");
        assert_eq!(data["service"]["base"], "https://api.example.com/v1");
        let probe = call(handle, r#"{"op": "translate_prepare"}"#);
        assert_eq!(probe["data"]["direction"], Value::Null, "{probe}");

        let op = Op::parse(r#"{"op": "translate_key_set", "key": "sk-1"}"#).unwrap();
        assert!(!format!("{op:?}").contains("sk-1"));

        // Without permission nothing is read until the user asks for it.
        let taken = call(handle, r#"{"op": "translate_clipboard"}"#);
        assert_eq!(taken["data"]["access"], "ask", "{taken}");
        assert_eq!(taken["data"]["concealed"], false, "it was not read");
        let asked = call(handle, r#"{"op": "translate_clipboard", "ask": true}"#);
        assert_eq!(asked["data"]["concealed"], true, "{asked}");
        assert_eq!(asked["data"]["text"], Value::Null);
        let copied = call(handle, r#"{"op": "translate_copy"}"#);
        assert_eq!(copied["data"]["text"], Value::Null, "{copied}");
        let own = call(handle, r#"{"op": "translate_own_copy"}"#);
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

        let forgotten = call(handle, r#"{"op": "translate_key_set", "key": null}"#);
        assert_eq!(forgotten["data"]["keySaved"], false);
        destroy(handle);
    }

    /// The awake ops reach keep-awake and answer with its status; the quit
    /// lets go of the request.
    #[test]
    fn the_awake_ops_reach_keep_awake() {
        let awake = Arc::new(FakeAwake::default());
        let (host, _) = host_with_parts(
            Arc::new(FakeService::default()),
            Ok(Arc::new(FakeLink::default())),
            awake.clone(),
        );
        let handle = Box::into_raw(Box::new(IsthmusHandle::new(host)));
        call(handle, r#"{"op": "start"}"#);
        let status = call(handle, r#"{"op": "awake_status"}"#);
        assert_eq!(status["data"]["enabled"], false, "{status}");
        let on = call(handle, r#"{"op": "awake_set", "enabled": true}"#);
        assert_eq!(on["data"]["enabled"], true, "{on}");
        assert_eq!(on["data"]["active"], true, "{on}");
        assert!(awake.enabled.load(Ordering::SeqCst));
        call(handle, r#"{"op": "shutdown"}"#);
        assert_eq!(awake.shutdowns.load(Ordering::SeqCst), 1);
        destroy(handle);
    }

    /// The signature check needs no service: on the process's real handle,
    /// never started, it answers whether the signature holds.
    #[test]
    fn update_verify_answers_without_the_service() {
        let handle = isthmus_create();
        let request = |message: &str| {
            format!(
                r#"{{"op": "update_verify", "publicKey": "LxkcyLr5tYLTchPoLCqIE1Jl3lylRM3/SAZ6wZ+6no8=", "message": "{message}", "signature": "8vQ6kYlaBYhrJTFbeSHGXaaTZctQLJpP2qc45kzdGcPqCSgTi+cyxillCpBek3jEiil7IC6pncii43sIa+XXBg=="}}"#
            )
        };
        let good = call(
            handle,
            &request("eyJ2ZXJzaW9uIjoiMC4xLjAiLCJhc3NldHMiOltdfQo="),
        );
        assert_eq!(good["data"]["valid"], true, "{good}");
        let bad = call(
            handle,
            &request("eyJ2ZXJzaW9uIjoiMC45LjAiLCJhc3NldHMiOltdfQo="),
        );
        assert_eq!(bad["data"]["valid"], false, "{bad}");
        destroy(handle);
    }
}
