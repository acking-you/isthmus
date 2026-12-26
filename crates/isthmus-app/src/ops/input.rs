//! The keyboard and mouse ops: the input service's status, settings,
//! devices, permissions and login item.

use isthmus_input::status::{PermissionKind, SettingsPane};
use isthmus_input::{Preset, PresetTarget, Settings};
use serde_json::{Value, json};

use super::{arg, optional_arg};
use crate::envelope::Reply;
use crate::error::CtlError;
use crate::host::Host;

/// One variant per row of this subject in the ops table of
/// docs/architecture.md, carrying that op's arguments.
#[derive(Debug)]
pub(super) enum Op {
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
}

impl Op {
    /// `name` as one of these ops, with its arguments read from `request`.
    /// `None` when it names none of them.
    pub(super) fn parse(name: &str, request: &Value) -> Result<Option<Op>, CtlError> {
        let op = match name {
            "status" => Op::Status,
            "settings_get" => Op::SettingsGet,
            "settings_set" => Op::SettingsSet(Box::new(arg(request, name, "settings")?)),
            "preset_apply" => Op::PresetApply {
                preset: arg(request, name, "preset")?,
                // `all` when left out: the one-click switch is the common case.
                target: optional_arg(request, "target")?.unwrap_or(PresetTarget::All),
            },
            "devices" => Op::Devices,
            "running_apps" => Op::RunningApps,
            "permission_request" => Op::PermissionRequest(arg(request, name, "kind")?),
            "open_settings_pane" => Op::OpenSettingsPane(arg(request, name, "pane")?),
            "restore" => Op::Restore,
            "layout_probe_begin" => Op::LayoutProbeBegin(arg(request, name, "deviceId")?),
            "layout_probe_end" => Op::LayoutProbeEnd,
            "login_item_get" => Op::LoginItemGet,
            "login_item_set" => Op::LoginItemSet(arg(request, name, "enabled")?),
            _ => return Ok(None),
        };
        Ok(Some(op))
    }

    /// Runs the op against `host`.
    pub(super) fn run(self, host: &Host) -> Result<Reply, CtlError> {
        match self {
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
        }
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;
    use std::sync::atomic::Ordering;

    use isthmus_input::settings::{KeyboardStyle, ProfileStyle};

    use super::*;
    use crate::test_support::{FakeService, host_with, reply};

    /// The op table end to end against a fake: each op reaches the service
    /// with its arguments and answers with the documented shape.
    #[test]
    fn every_op_reaches_the_service_with_its_arguments() {
        let fake = Arc::new(FakeService::default());
        let (host, _) = host_with(fake.clone());

        let status = reply(host, r#"{"op": "start"}"#);
        assert_eq!(status["success"], true, "{status}");
        assert_eq!(status["data"]["version"], "fake");
        assert_eq!(reply(host, r#"{"op": "start"}"#)["data"], status["data"]);
        assert_eq!(reply(host, r#"{"op": "status"}"#)["data"], status["data"]);

        let saved = reply(
            host,
            r#"{"op": "settings_set", "settings": {"enabled": true, "keyboard": {"defaultStyle": "mac"}}}"#,
        );
        assert_eq!(saved["data"]["enabled"], true, "{saved}");
        assert_eq!(
            fake.settings.lock().keyboard.default_style,
            KeyboardStyle::Mac
        );
        assert_eq!(
            reply(host, r#"{"op": "settings_get"}"#)["data"],
            saved["data"]
        );

        let preset = reply(
            host,
            r#"{"op": "preset_apply", "preset": "windows", "target": "keyboard"}"#,
        );
        assert_eq!(
            preset["data"]["keyboard"]["defaultStyle"], "windows",
            "{preset}"
        );
        reply(host, r#"{"op": "preset_apply", "preset": "mac"}"#);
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

        assert_eq!(reply(host, r#"{"op": "devices"}"#)["data"], json!([]));
        assert_eq!(
            reply(host, r#"{"op": "running_apps"}"#)["data"][0]["bundleId"],
            "com.apple.finder"
        );
        let asked = reply(
            host,
            r#"{"op": "permission_request", "kind": "accessibility"}"#,
        );
        assert_eq!(asked["data"]["version"], "fake");
        assert_eq!(
            *fake.permissions.lock(),
            vec![PermissionKind::Accessibility]
        );

        let opened = reply(
            host,
            r#"{"op": "open_settings_pane", "pane": "loginItems"}"#,
        );
        assert_eq!(opened["success"], true);
        assert!(opened["message"].is_string() && opened.get("data").is_none());
        assert_eq!(*fake.panes.lock(), vec![SettingsPane::LoginItems]);

        assert_eq!(
            reply(host, r#"{"op": "restore"}"#)["data"]["enabled"],
            false
        );

        assert_eq!(
            reply(host, r#"{"op": "login_item_get"}"#)["data"],
            json!({"state": "disabled"})
        );
        assert_eq!(
            reply(host, r#"{"op": "login_item_set", "enabled": true}"#)["data"],
            json!({"state": "enabled"})
        );

        let stopped = reply(host, r#"{"op": "shutdown"}"#);
        assert_eq!(stopped["success"], true);
        assert!(stopped["message"].is_string());
        assert_eq!(fake.shutdowns.load(Ordering::SeqCst), 1);
        assert_eq!(reply(host, r#"{"op": "status"}"#)["code"], "NOT_RUNNING");
    }

    /// The service's own failures keep their code across the boundary.
    #[test]
    fn a_service_failure_keeps_its_code() {
        let fake = Arc::new(FakeService::default());
        fake.fail_login_item.store(true, Ordering::SeqCst);
        let (host, _) = host_with(fake);
        reply(host, r#"{"op": "start"}"#);
        let reply = reply(host, r#"{"op": "login_item_set", "enabled": true}"#);
        assert_eq!(reply["success"], false);
        assert_eq!(reply["code"], "UNSUPPORTED", "{reply}");
    }
}
