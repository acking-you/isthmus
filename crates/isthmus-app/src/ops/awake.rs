//! The keep-awake ops: the choice and whether it is in effect.

use serde_json::Value;

use super::arg;
use crate::envelope::Reply;
use crate::error::CtlError;
use crate::host::Host;

/// One variant per row of this subject in the ops table of
/// docs/architecture.md, carrying that op's arguments.
#[derive(Debug)]
pub(super) enum Op {
    /// Keep-awake's choice and whether it is in effect.
    Status,
    /// Turn keeping the computer awake on or off.
    Set(bool),
}

impl Op {
    /// `name` as one of these ops, with its arguments read from `request`.
    /// `None` when it names none of them.
    pub(super) fn parse(name: &str, request: &Value) -> Result<Option<Op>, CtlError> {
        let op = match name {
            "awake_status" => Op::Status,
            "awake_set" => Op::Set(arg(request, name, "enabled")?),
            _ => return Ok(None),
        };
        Ok(Some(op))
    }

    /// Runs the op against `host`.
    pub(super) fn run(self, host: &Host) -> Result<Reply, CtlError> {
        match self {
            Op::Status => Reply::data(host.awake()?.status()),
            Op::Set(enabled) => {
                Reply::data(host.awake()?.set(enabled).map_err(CtlError::from_awake)?)
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;
    use std::sync::atomic::Ordering;

    use crate::test_support::{FakeAwake, FakeLink, FakeService, host_with_parts, reply};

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
        reply(host, r#"{"op": "start"}"#);
        let status = reply(host, r#"{"op": "awake_status"}"#);
        assert_eq!(status["data"]["enabled"], false, "{status}");
        let on = reply(host, r#"{"op": "awake_set", "enabled": true}"#);
        assert_eq!(on["data"]["enabled"], true, "{on}");
        assert_eq!(on["data"]["active"], true, "{on}");
        assert!(awake.enabled.load(Ordering::SeqCst));
        reply(host, r#"{"op": "shutdown"}"#);
        assert_eq!(awake.shutdowns.load(Ordering::SeqCst), 1);
    }
}
