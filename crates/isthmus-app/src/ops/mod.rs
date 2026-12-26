//! One entry for every operation: [`call`] takes
//! `{"op": "…", …camelCase args}` and answers with what the envelope
//! carries. The C ABI's `isthmus_call_json` is that entry behind a handle.
//!
//! A request is parsed whole into an [`Op`] before anything runs, so a
//! malformed one is `INVALID_ARGUMENT` whatever state the service is in, and
//! each subject's `run` matches its ops with no catch-all: a new op is a new
//! variant, and the compiler points at the arm it needs. The table is split
//! by subject, one module each, and this one holds what they share: reading
//! a request, the two ops that are the host's own, and the way in. A new
//! operation is an op here (and in the Dart client, its implementation and
//! its fake), never a new export.

mod awake;
mod input;
mod link;
mod translate;
mod update;

use serde::de::DeserializeOwned;
use serde_json::{Map, Value};

use crate::envelope::Reply;
use crate::error::CtlError;
use crate::host::{Host, Shutdown};

/// A request, parsed and validated: the host's own two ops, or one of a
/// subject's.
#[derive(Debug)]
enum Op {
    /// Start the services, once.
    Start,
    /// Put everything back and stop, for good.
    Shutdown,
    Input(input::Op),
    Link(link::Op),
    Awake(awake::Op),
    Translate(translate::Op),
    Update(update::Op),
}

impl Op {
    /// Reads a request's text. Anything but a JSON object with a known `op`
    /// and that op's arguments is `INVALID_ARGUMENT`.
    fn parse(text: &str) -> Result<Op, CtlError> {
        let request: Value = serde_json::from_str(text).map_err(|error| {
            CtlError::invalid_argument(format!("the request is not JSON: {error}"))
        })?;
        let no_op = || CtlError::invalid_argument("the request has no `op`");
        let Value::Object(mut request) = request else {
            return Err(no_op());
        };
        let Some(Value::String(name)) = request.remove("op") else {
            return Err(no_op());
        };
        let (name, request) = (name.as_str(), &mut request);
        let op = match name {
            "start" => Op::Start,
            "shutdown" => Op::Shutdown,
            // Each subject knows its own names, and no name is in two.
            _ => {
                if let Some(op) = input::Op::parse(name, request)? {
                    Op::Input(op)
                } else if let Some(op) = link::Op::parse(name, request)? {
                    Op::Link(op)
                } else if let Some(op) = awake::Op::parse(name, request)? {
                    Op::Awake(op)
                } else if let Some(op) = translate::Op::parse(name, request)? {
                    Op::Translate(op)
                } else if let Some(op) = update::Op::parse(name, request)? {
                    Op::Update(op)
                } else {
                    return Err(CtlError::invalid_argument(format!("unknown op `{name}`")));
                }
            }
        };
        Ok(op)
    }
}

/// A request's arguments by name, once its `op` is taken out.
pub(super) type Args = Map<String, Value>;

/// A required argument of `op`.
pub(super) fn arg<T: DeserializeOwned>(
    request: &mut Args,
    op: &str,
    name: &str,
) -> Result<T, CtlError> {
    optional_arg(request, name)?
        .ok_or_else(|| CtlError::invalid_argument(format!("`{op}` needs `{name}`")))
}

/// An argument that may be left out; present but malformed is an error. It
/// is taken out of the request, so a long text or the whole settings move
/// into the op and are not copied. An op reads each argument once.
pub(super) fn optional_arg<T: DeserializeOwned>(
    request: &mut Args,
    name: &str,
) -> Result<Option<T>, CtlError> {
    match request.remove(name) {
        None | Some(Value::Null) => Ok(None),
        Some(value) => serde_json::from_value(value)
            .map(Some)
            .map_err(|error| CtlError::invalid_argument(format!("`{name}` is not valid: {error}"))),
    }
}

/// Runs `op` against `host`. Every op but `start`, `shutdown` and
/// `update_verify` needs the service running.
fn run(host: &Host, op: Op) -> Result<Reply, CtlError> {
    match op {
        Op::Start => Reply::data(host.start()?.status()),
        Op::Shutdown => Ok(Reply::Message(
            match host.shutdown() {
                Shutdown::Stopped => "Isthmus stopped and put everything back",
                Shutdown::NeverStarted => "Isthmus was not running",
                Shutdown::AlreadyStopped => "Isthmus had already stopped",
            }
            .into(),
        )),
        Op::Input(op) => op.run(host),
        Op::Link(op) => op.run(host),
        Op::Awake(op) => op.run(host),
        Op::Translate(op) => op.run(host),
        Op::Update(op) => op.run(),
    }
}

/// Runs the operation `request` asks for against `host`: the text of
/// `{"op": "…", …}` in, what the envelope will carry out. Blocking.
pub fn call(host: &Host, request: &str) -> Result<Reply, CtlError> {
    run(host, Op::parse(request)?)
}

#[cfg(test)]
mod tests {
    use crate::test_support::{fake_host, reply};

    /// Malformed requests are refused before anything runs, on a host whose
    /// service never starts.
    #[test]
    fn malformed_requests_are_invalid_arguments() {
        let host = fake_host();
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
            let reply = reply(host, request);
            assert_eq!(reply["success"], false, "{request}");
            assert_eq!(reply["code"], "INVALID_ARGUMENT", "{request}: {reply}");
        }
    }

    /// Before `start`, every op that needs the service says it is not
    /// running.
    #[test]
    fn ops_before_start_are_not_running() {
        let host = fake_host();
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
            let reply = reply(host, request);
            assert_eq!(reply["success"], false, "{request}");
            assert_eq!(reply["code"], "NOT_RUNNING", "{request}: {reply}");
        }
    }
}
