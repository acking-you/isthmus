//! The file sharing ops: pairing, sending, the receive folder and sharing
//! the clipboard.

use std::path::PathBuf;

use isthmus_link::DeviceId;
use isthmus_link::LinkStatus;
use serde::Serialize;
use serde_json::json;

use super::{Args, arg, optional_arg};
use crate::envelope::Reply;
use crate::error::CtlError;
use crate::host::Host;
use crate::link::{ClipboardState, Link};

/// One variant per row of this subject in the ops table of
/// docs/architecture.md, carrying that op's arguments.
#[derive(Debug)]
pub(super) enum Op {
    /// File sharing's snapshot.
    Status,
    /// Ask a device to pair; it shows a code.
    Pair(DeviceId),
    /// Ask the device at an address to pair, for a network that hides it.
    PairAddress(String),
    /// The code read off the other device.
    PairCode(String),
    /// Accept the pairing another device asked for, or confirm the digits of
    /// one this device asked for by address.
    PairAccept,
    /// Cancel or dismiss the pairing shown.
    PairCancel,
    Unpair(DeviceId),
    Send {
        peer: DeviceId,
        paths: Vec<PathBuf>,
    },
    TransferCancel(String),
    TransfersClear,
    Rename(String),
    /// Show a received transfer (or, without an id, the receive folder) in
    /// the file manager.
    Reveal(Option<String>),
    /// Put received files in a folder, or (without one) back in Downloads.
    ReceiveDirSet(Option<PathBuf>),
    /// Share the clipboard with paired devices, or stop.
    ClipboardSet(bool),
    /// Raise macOS's clipboard prompt once.
    ClipboardRequestAccess,
}

impl Op {
    /// `name` as one of these ops, with its arguments read from `request`.
    /// `None` when it names none of them.
    pub(super) fn parse(name: &str, request: &mut Args) -> Result<Option<Op>, CtlError> {
        let op = match name {
            "link_status" => Op::Status,
            "link_pair" => Op::Pair(arg(request, name, "peerId")?),
            "link_pair_address" => Op::PairAddress(arg(request, name, "address")?),
            "link_pair_code" => Op::PairCode(arg(request, name, "code")?),
            "link_pair_accept" => Op::PairAccept,
            "link_pair_cancel" => Op::PairCancel,
            "link_unpair" => Op::Unpair(arg(request, name, "peerId")?),
            "link_send" => Op::Send {
                peer: arg(request, name, "peerId")?,
                paths: arg(request, name, "paths")?,
            },
            "link_transfer_cancel" => Op::TransferCancel(arg(request, name, "id")?),
            "link_transfers_clear" => Op::TransfersClear,
            "link_rename" => Op::Rename(arg(request, name, "name")?),
            "link_reveal" => Op::Reveal(optional_arg(request, "id")?),
            "link_receive_dir_set" => Op::ReceiveDirSet(optional_arg(request, "path")?),
            "link_clipboard_set" => Op::ClipboardSet(arg(request, name, "enabled")?),
            "clipboard_request_access" => Op::ClipboardRequestAccess,
            _ => return Ok(None),
        };
        Ok(Some(op))
    }

    /// Runs the op against `host`.
    pub(super) fn run(self, host: &Host) -> Result<Reply, CtlError> {
        match self {
            Op::Status => link_status(&*host.link()?),
            Op::Pair(peer) => {
                host.link()?.pair(&peer).map_err(CtlError::from_link)?;
                Ok(Reply::Message("the other device shows a code".into()))
            }
            Op::PairAddress(address) => {
                host.link()?
                    .pair_address(&address)
                    .map_err(CtlError::from_link)?;
                Ok(Reply::Message("reaching the address".into()))
            }
            Op::PairCode(code) => {
                host.link()?
                    .enter_code(&code)
                    .map_err(CtlError::from_link)?;
                Ok(Reply::Message("checking the code".into()))
            }
            Op::PairAccept => {
                host.link()?.accept_pairing().map_err(CtlError::from_link)?;
                Ok(Reply::Message("accepted".into()))
            }
            Op::PairCancel => {
                host.link()?.cancel_pairing();
                Ok(Reply::Message("the pairing is closed".into()))
            }
            Op::Unpair(peer) => {
                host.link()?.unpair(&peer).map_err(CtlError::from_link)?;
                Ok(Reply::Message("unpaired".into()))
            }
            Op::Send { peer, paths } => {
                let id = host
                    .link()?
                    .send(&peer, paths)
                    .map_err(CtlError::from_link)?;
                Reply::data(json!({ "id": id }))
            }
            Op::TransferCancel(id) => {
                host.link()?
                    .cancel_transfer(&id)
                    .map_err(CtlError::from_link)?;
                Ok(Reply::Message("canceling".into()))
            }
            Op::TransfersClear => {
                host.link()?.clear_transfers();
                Ok(Reply::Message("cleared".into()))
            }
            Op::Rename(name) => {
                host.link()?.rename(&name).map_err(CtlError::from_link)?;
                link_status(&*host.link()?)
            }
            Op::Reveal(id) => {
                host.link()?
                    .reveal(id.as_deref())
                    .map_err(CtlError::from_link)?;
                Ok(Reply::Message("shown".into()))
            }
            Op::ReceiveDirSet(dir) => {
                host.link()?
                    .set_receive_dir(dir)
                    .map_err(CtlError::from_link)?;
                link_status(&*host.link()?)
            }
            Op::ClipboardSet(enabled) => {
                host.link()?
                    .set_clipboard_sharing(enabled)
                    .map_err(CtlError::from_link)?;
                link_status(&*host.link()?)
            }
            Op::ClipboardRequestAccess => {
                host.link()?.request_clipboard_access();
                Ok(Reply::Message("macOS asks now".into()))
            }
        }
    }
}

/// File sharing's snapshot with what this computer's clipboard allows
/// beside it (`clipboardAccess`): one read for the Devices page, and a
/// choice made in System Settings shows as a change of it.
fn link_status(link: &dyn Link) -> Result<Reply, CtlError> {
    /// The snapshot's own fields, with one more beside them.
    #[derive(Serialize)]
    #[serde(rename_all = "camelCase")]
    struct WithClipboard {
        #[serde(flatten)]
        status: LinkStatus,
        clipboard_access: ClipboardState,
    }
    Reply::data(WithClipboard {
        status: link.status(),
        clipboard_access: link.clipboard(),
    })
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;
    use std::sync::atomic::Ordering;

    use serde_json::Value;

    use super::*;
    use crate::error::ErrorCode;
    use crate::test_support::{FakeLink, FakeService, host_with_link, reply};

    /// The link ops reach file sharing with their arguments and answer with
    /// the documented shapes.
    #[test]
    fn every_link_op_reaches_file_sharing_with_its_arguments() {
        let link = Arc::new(FakeLink::default());
        let (host, _) = host_with_link(Arc::new(FakeService::default()), Ok(link.clone()));
        reply(host, r#"{"op": "start"}"#);

        let status = reply(host, r#"{"op": "link_status"}"#);
        assert_eq!(status["data"]["me"]["name"], "Fake Mac", "{status}");
        let peer = "0123456789abcdef";
        let ok = |reply: Value| assert_eq!(reply["success"], true, "{reply}");
        ok(reply(
            host,
            &format!(r#"{{"op": "link_pair", "peerId": "{peer}"}}"#),
        ));
        ok(reply(
            host,
            r#"{"op": "link_pair_code", "code": "123 456"}"#,
        ));
        ok(reply(
            host,
            r#"{"op": "link_pair_address", "address": "192.168.1.20"}"#,
        ));
        ok(reply(host, r#"{"op": "link_pair_accept"}"#));
        ok(reply(
            host,
            r#"{"op": "link_clipboard_set", "enabled": false}"#,
        ));
        let status = reply(host, r#"{"op": "link_status"}"#);
        let access = &status["data"]["clipboardAccess"];
        assert_eq!(access["access"], "ask", "{status}");
        assert_eq!(access["blocked"], 2, "{status}");
        ok(reply(host, r#"{"op": "clipboard_request_access"}"#));
        ok(reply(host, r#"{"op": "link_pair_cancel"}"#));
        let sent = reply(
            host,
            &format!(
                r#"{{"op": "link_send", "peerId": "{peer}", "paths": ["/tmp/a", "/tmp/b c"]}}"#
            ),
        );
        assert_eq!(sent["data"]["id"], "fake-transfer", "{sent}");
        ok(reply(
            host,
            r#"{"op": "link_transfer_cancel", "id": "fake-transfer"}"#,
        ));
        ok(reply(host, r#"{"op": "link_transfers_clear"}"#));
        ok(reply(host, r#"{"op": "link_reveal"}"#));
        ok(reply(
            host,
            r#"{"op": "link_reveal", "id": "fake-transfer"}"#,
        ));
        let moved = reply(host, r#"{"op": "link_receive_dir_set", "path": "/tmp/in"}"#);
        assert_eq!(moved["data"]["receiveDir"], "/fake/Downloads", "{moved}");
        assert_eq!(moved["data"]["receiveDirChosen"], false, "{moved}");
        ok(reply(host, r#"{"op": "link_receive_dir_set"}"#));
        let renamed = reply(host, r#"{"op": "link_rename", "name": "Desk"}"#);
        assert_eq!(renamed["data"]["me"]["name"], "Fake Mac");
        ok(reply(
            host,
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
        reply(host, r#"{"op": "shutdown"}"#);
        assert_eq!(link.shutdowns.load(Ordering::SeqCst), 1);
    }

    /// File sharing that cannot start leaves the keyboard and mouse
    /// running, and the link ops say why with the failure's own code.
    #[test]
    fn a_link_that_cannot_start_leaves_the_rest_running() {
        let failure = CtlError::new(ErrorCode::Unavailable, "no network");
        let (host, _) = host_with_link(Arc::new(FakeService::default()), Err(failure));
        assert_eq!(reply(host, r#"{"op": "start"}"#)["success"], true);
        assert_eq!(reply(host, r#"{"op": "status"}"#)["success"], true);
        let reply = reply(host, r#"{"op": "link_status"}"#);
        assert_eq!(reply["code"], "UNAVAILABLE", "{reply}");
    }
}
