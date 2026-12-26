//! The keyboard and mouse service as the ops reach it.

use std::sync::Arc;

use isthmus_input::context::FrontApp;
use isthmus_input::status::{DeviceEntry, LoginItem, PermissionKind, SettingsPane};
use isthmus_input::{
    ChangeSink, Error as ServiceError, InputService, Preset, PresetTarget, ServiceOptions,
    Settings, Status,
};

use crate::events::{Hint, HintSink};

/// What the ops need from the service: [`InputService`]'s methods, as a
/// trait so the tests can stand in a fake. Used as `Arc<dyn Service>`: it is
/// a test seam crossed once per operation of the window, and a type
/// parameter would run through the host and the handle.
pub(crate) trait Service: Send + Sync {
    fn status(&self) -> Status;
    fn settings(&self) -> Settings;
    fn update_settings(&self, settings: Settings) -> Result<Settings, ServiceError>;
    fn apply_preset(&self, preset: Preset, target: PresetTarget) -> Result<Settings, ServiceError>;
    fn devices(&self) -> Vec<DeviceEntry>;
    fn running_apps(&self) -> Vec<FrontApp>;
    fn request_permission(&self, kind: PermissionKind) -> Status;
    fn open_settings_pane(&self, pane: SettingsPane) -> Result<(), ServiceError>;
    fn restore(&self) -> Result<Settings, ServiceError>;
    fn begin_layout_probe(&self, device_id: &str) -> Result<(), ServiceError>;
    fn end_layout_probe(&self);
    fn login_item(&self) -> LoginItem;
    fn set_login_item(&self, enabled: bool) -> Result<LoginItem, ServiceError>;
    fn shutdown(&self);
}

impl Service for InputService {
    fn status(&self) -> Status {
        InputService::status(self)
    }

    fn settings(&self) -> Settings {
        InputService::settings(self)
    }

    fn update_settings(&self, settings: Settings) -> Result<Settings, ServiceError> {
        InputService::update_settings(self, settings)
    }

    fn apply_preset(&self, preset: Preset, target: PresetTarget) -> Result<Settings, ServiceError> {
        InputService::apply_preset(self, preset, target)
    }

    fn devices(&self) -> Vec<DeviceEntry> {
        InputService::devices(self)
    }

    fn running_apps(&self) -> Vec<FrontApp> {
        InputService::running_apps(self)
    }

    fn request_permission(&self, kind: PermissionKind) -> Status {
        InputService::request_permission(self, kind)
    }

    fn open_settings_pane(&self, pane: SettingsPane) -> Result<(), ServiceError> {
        InputService::open_settings_pane(self, pane)
    }

    fn restore(&self) -> Result<Settings, ServiceError> {
        InputService::restore(self)
    }

    fn begin_layout_probe(&self, device_id: &str) -> Result<(), ServiceError> {
        InputService::begin_layout_probe(self, device_id)
    }

    fn end_layout_probe(&self) {
        InputService::end_layout_probe(self)
    }

    fn login_item(&self) -> LoginItem {
        InputService::login_item(self)
    }

    fn set_login_item(&self, enabled: bool) -> Result<LoginItem, ServiceError> {
        InputService::set_login_item(self, enabled)
    }

    fn shutdown(&self) {
        InputService::shutdown(self)
    }
}

/// Starts [`InputService`] on the user's data directory, with its change
/// hints going to `on_hint`.
pub(crate) fn start(on_hint: HintSink) -> Result<Arc<dyn Service>, ServiceError> {
    let data_dir =
        isthmus_core::paths::data_dir().map_err(|source| ServiceError::DataDir { source })?;
    let on_change: ChangeSink = Arc::new(move |change| on_hint(Hint::Input(change)));
    let service = InputService::start(ServiceOptions {
        data_dir,
        on_change: Some(on_change),
    })?;
    Ok(Arc::new(service))
}
