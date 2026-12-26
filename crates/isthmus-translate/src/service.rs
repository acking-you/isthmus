//! The translator as the app uses it: its choices, its key, and one text at
//! a time turned into a request.

use std::path::{Path, PathBuf};
use std::sync::Arc;

use isthmus_core::Causes;
use parking_lot::Mutex;
use serde::Serialize;
use snafu::ResultExt;

use crate::error::{Error, VaultSnafu};
use crate::language::{Direction, Language, direction};
use crate::liftgate::{self, Environment, Liftgate};
use crate::request::{Endpoint, Key, Request, origin};
use crate::settings::{Provider, SETTINGS_FILE, TranslateSettings};
use crate::{SystemVault, Vault, VaultError};

/// Called after anything the window shows has changed.
///
/// A stored callback whose type only the caller knows, hence `dyn`.
pub type ChangeSink = Arc<dyn Fn() + Send + Sync>;

/// What the translator is started with.
pub struct TranslateOptions {
    pub data_dir: PathBuf,
    pub on_change: Option<ChangeSink>,
    /// The remote desktops and virtual machines that keep the shortcut, as
    /// the input crate knows them on a Mac. A trailing `*` matches a prefix.
    pub remote_desktops: Vec<String>,
    /// VS Code and its relatives, where Ctrl+` opens the terminal.
    pub code_editors: Vec<String>,
}

/// What the app shows of the translator. It carries no key.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TranslateStatus {
    /// Whether this system has a translator at all.
    pub supported: bool,
    pub settings: TranslateSettings,
    /// The number the runner registers the shortcut's key by.
    pub shortcut_code: Option<u16>,
    /// The apps that keep the shortcut now, by identifier or program name.
    pub kept_by: Vec<String>,
    pub code_editors: Vec<String>,
    /// Liftgate as it was found just now, or nothing.
    pub liftgate: Option<LiftgateView>,
    /// Whether a key is saved for the user's own service.
    pub key_saved: bool,
    /// Why the system could not say, when it could not.
    pub key_error: Option<String>,
}

/// Liftgate, for the window.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LiftgateView {
    pub url: String,
    pub remote: bool,
    /// The model used until the user picks one.
    pub model: String,
    /// `lg up` can be run here.
    pub can_start: bool,
}

impl From<&Liftgate> for LiftgateView {
    fn from(found: &Liftgate) -> Self {
        Self {
            url: found.url.clone(),
            remote: found.remote,
            model: found.model.clone(),
            can_start: found.program.is_some() && !found.remote,
        }
    }
}

/// One text ready to be sent, and the service it goes to.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Translation {
    pub request: Request,
    /// `None` for a check of the service.
    pub direction: Option<Direction>,
    pub service: ServiceView,
}

/// The service a [`Translation`] goes to.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ServiceView {
    pub provider: Provider,
    /// The API's base address; its models are listed at `/models`.
    pub base: String,
    pub model: String,
    /// Answers at once when a Liftgate gateway is up.
    pub health: Option<String>,
    /// A stopped gateway may be started without asking.
    pub auto_start: bool,
}

impl ServiceView {
    /// The service as one request is sent to it, with `key`.
    fn endpoint(&self, key: Option<Key>) -> Endpoint<'_> {
        Endpoint {
            base: &self.base,
            key,
            model: &self.model,
        }
    }
}

/// The translator's choices and key. Generic over where the key is kept,
/// so the tests keep it in memory and the app pays for no indirection.
pub struct TranslateService<V: Vault = SystemVault> {
    file: PathBuf,
    vault: V,
    environment: Environment,
    on_change: Option<ChangeSink>,
    remote_desktops: Vec<String>,
    code_editors: Vec<String>,
    /// Held across a write, so two changes cannot pass each other.
    state: Mutex<State>,
}

struct State {
    settings: TranslateSettings,
    /// What the vault said last; `None` until it is first asked, since
    /// asking may raise a system prompt.
    key_saved: Option<Result<bool, VaultError>>,
    stopped: bool,
}

impl<V: Vault> TranslateService<V> {
    /// Reads the choices in the data directory. A file that cannot be read
    /// is an error: the defaults would overwrite it.
    pub fn start(
        options: TranslateOptions,
        vault: V,
        environment: Environment,
    ) -> Result<Self, Error> {
        let file = options.data_dir.join(SETTINGS_FILE);
        let settings: TranslateSettings = isthmus_state_file::read(&file)?.unwrap_or_default();
        Ok(Self {
            file,
            vault,
            environment,
            on_change: options.on_change,
            remote_desktops: options.remote_desktops,
            code_editors: options.code_editors,
            state: Mutex::new(State {
                settings,
                key_saved: None,
                stopped: false,
            }),
        })
    }

    /// Everything the window shows.
    pub fn status(&self) -> TranslateStatus {
        let mut state = self.state.lock();
        let key = state
            .key_saved
            .get_or_insert_with(|| self.vault.load().map(|key| key.is_some()));
        let key_saved = matches!(key, Ok(true));
        let key_error = key.as_ref().err().map(|error| Causes(error).to_string());
        let settings = state.settings.clone();
        drop(state);
        let kept_by = settings
            .exceptions
            .iter()
            .map(|app| app.id.clone())
            .chain(
                self.remote_desktops
                    .iter()
                    .filter(|_| settings.remote_desktops)
                    .cloned(),
            )
            .collect();
        TranslateStatus {
            supported: crate::SUPPORTED,
            shortcut_code: settings.shortcut.native_code(),
            kept_by,
            code_editors: self.code_editors.clone(),
            liftgate: liftgate::find(&self.environment).as_ref().map(Into::into),
            key_saved,
            key_error,
            settings,
        }
    }

    /// Saves `next`. Moving the user's service to another server forgets
    /// its key first: a key typed for one must never reach another.
    pub fn update(&self, next: TranslateSettings) -> Result<TranslateStatus, Error> {
        let next = next.normalized()?;
        {
            let mut state = self.state.lock();
            if state.stopped {
                return Err(Error::ShutDown);
            }
            if state.settings != next {
                let mut forgotten = None;
                if origin(&state.settings.custom.url) != origin(&next.custom.url) {
                    forgotten = self.vault.load().ok().flatten();
                    self.forget_key(&mut state)?;
                }
                if let Err(source) = save(&self.file, &next) {
                    // The old address stays, so its key does too.
                    if forgotten.is_some_and(|key| self.vault.save(&key).is_ok()) {
                        state.key_saved = Some(Ok(true));
                    }
                    return Err(Error::Settings { source });
                }
                state.settings = next;
            }
        }
        self.changed();
        Ok(self.status())
    }

    /// Saves the key for the user's service, or forgets it.
    pub fn set_key(&self, key: Option<&str>) -> Result<TranslateStatus, Error> {
        let key = key
            .map(|key| Key::new(key).ok_or(Error::InvalidKey))
            .transpose()?;
        {
            let mut state = self.state.lock();
            if state.stopped {
                return Err(Error::ShutDown);
            }
            match key {
                Some(key) => {
                    if state.settings.custom.url.is_empty() {
                        // There is no server for it to belong to yet.
                        return Err(Error::InvalidAddress);
                    }
                    self.vault.save(&key).context(VaultSnafu)?;
                    state.key_saved = Some(Ok(true));
                }
                None => self.forget_key(&mut state)?,
            }
        }
        self.changed();
        Ok(self.status())
    }

    fn forget_key(&self, state: &mut State) -> Result<(), Error> {
        self.vault.forget().context(VaultSnafu)?;
        state.key_saved = Some(Ok(false));
        Ok(())
    }

    /// The request that translates `text`, into `once` when the user picked
    /// a language for it alone.
    pub fn prepare(&self, text: &str, once: Option<Language>) -> Result<Translation, Error> {
        if text.trim().is_empty() {
            return Err(Error::NoText);
        }
        // Held while the key is read, so it is the one for this address.
        let state = self.state.lock();
        let settings = &state.settings;
        let direction = direction(text, once, settings.target, settings.other_target);
        let (service, key) = self.service(settings)?;
        drop(state);
        if service.model.is_empty() {
            return Err(Error::NoService);
        }
        Ok(Translation {
            request: service.endpoint(key).translate(
                text,
                direction.source.language,
                direction.target,
            ),
            direction: Some(direction),
            service,
        })
    }

    /// The smallest request that shows whether the chosen service works. A
    /// service without a model yet can still be asked for its list.
    pub fn probe(&self) -> Result<Translation, Error> {
        let state = self.state.lock();
        let (service, key) = self.service(&state.settings)?;
        drop(state);
        Ok(Translation {
            request: service.endpoint(key).probe(),
            direction: None,
            service,
        })
    }

    /// Starts this computer's stopped gateway with `lg up`. Blocking.
    pub fn start_liftgate(&self) -> Result<(), Error> {
        let found = liftgate::find(&self.environment).ok_or(Error::LiftgateMissing)?;
        Ok(found.start()?)
    }

    /// Changes nothing more, for the quit.
    pub fn shutdown(&self) {
        self.state.lock().stopped = true;
    }

    /// The chosen service and its key. The key is read from the vault here
    /// and nowhere else, so it is in memory only while a request is made.
    fn service(&self, settings: &TranslateSettings) -> Result<(ServiceView, Option<Key>), Error> {
        match settings.provider {
            Provider::Liftgate => {
                let found = liftgate::find(&self.environment).ok_or(Error::NoService)?;
                let model = if settings.liftgate.model.is_empty() {
                    found.model
                } else {
                    settings.liftgate.model.clone()
                };
                let service = ServiceView {
                    provider: Provider::Liftgate,
                    base: format!("{}/v1", found.url),
                    model,
                    health: Some(format!("{}/healthz", found.url)),
                    auto_start: settings.liftgate.auto_start
                        && found.program.is_some()
                        && !found.remote,
                };
                Ok((service, found.key))
            }
            Provider::Custom => {
                let custom = &settings.custom;
                if custom.url.is_empty() {
                    return Err(Error::NoService);
                }
                let key = self.vault.load().context(VaultSnafu)?;
                let service = ServiceView {
                    provider: Provider::Custom,
                    base: custom.url.clone(),
                    model: custom.model.clone(),
                    health: None,
                    auto_start: false,
                };
                Ok((service, key))
            }
        }
    }

    fn changed(&self) {
        if let Some(on_change) = &self.on_change {
            on_change();
        }
    }
}

/// Replaces `path` with `settings`, atomically.
fn save(path: &Path, settings: &TranslateSettings) -> Result<(), isthmus_state_file::Error> {
    if let Some(dir) = path.parent() {
        // The data directory exists once anything ran; a fresh one is made.
        let _ = std::fs::create_dir_all(dir);
    }
    isthmus_state_file::write(path, settings)
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicBool, Ordering};

    use super::*;
    use isthmus_core::test_support::ScratchDir;

    /// A vault in memory, which refuses on command.
    #[derive(Clone, Default)]
    struct FakeVault {
        key: Arc<Mutex<Option<Key>>>,
        refuse: Arc<AtomicBool>,
    }

    impl FakeVault {
        fn check(&self) -> Result<(), VaultError> {
            if self.refuse.load(Ordering::SeqCst) {
                Err(VaultError::Unavailable)
            } else {
                Ok(())
            }
        }

        fn held(&self) -> Option<String> {
            self.key.lock().as_ref().map(|key| key.expose().to_owned())
        }
    }

    impl Vault for FakeVault {
        fn load(&self) -> Result<Option<Key>, VaultError> {
            self.check()?;
            Ok(self.key.lock().clone())
        }

        fn save(&self, key: &Key) -> Result<(), VaultError> {
            self.check()?;
            *self.key.lock() = Some(key.clone());
            Ok(())
        }

        fn forget(&self) -> Result<(), VaultError> {
            self.check()?;
            *self.key.lock() = None;
            Ok(())
        }
    }

    fn start(scratch: &ScratchDir, vault: FakeVault) -> Result<TranslateService<FakeVault>, Error> {
        TranslateService::start(
            TranslateOptions {
                data_dir: scratch.path().into(),
                on_change: None,
                remote_desktops: vec!["remote.exe".into()],
                code_editors: vec!["code.exe".into()],
            },
            vault,
            Environment {
                home: Some(scratch.path().into()),
                ..Environment::default()
            },
        )
    }

    fn service(scratch: &ScratchDir) -> (TranslateService<FakeVault>, FakeVault) {
        let vault = FakeVault::default();
        (start(scratch, vault.clone()).unwrap(), vault)
    }

    /// A file this version cannot read stops the translator and stays as it
    /// is. The defaults would overwrite it at the next change.
    #[test]
    fn a_broken_settings_file_is_an_error_and_is_left_alone() {
        let scratch = ScratchDir::new("translate-broken");
        let path = scratch.path().join(SETTINGS_FILE);
        std::fs::write(&path, "{not json").unwrap();
        assert!(matches!(
            start(&scratch, FakeVault::default()),
            Err(Error::Settings { .. })
        ));
        assert_eq!(std::fs::read(&path).unwrap(), b"{not json");
    }

    fn custom(url: &str) -> TranslateSettings {
        let mut settings = TranslateSettings {
            provider: Provider::Custom,
            ..TranslateSettings::default()
        };
        settings.custom.url = url.into();
        settings.custom.model = "small".into();
        settings
    }

    /// A key typed for one server never reaches another: moving the
    /// address forgets it, before the new address is saved, and a vault
    /// that will not forget keeps the old address.
    #[test]
    fn a_key_belongs_to_the_server_it_was_typed_for() {
        let scratch = ScratchDir::new("key");
        let (service, vault) = service(&scratch);
        assert!(
            service.set_key(Some("early")).is_err(),
            "no server to belong to"
        );
        service.update(custom("https://one.example/v1")).unwrap();
        assert!(service.set_key(Some("sk-one")).unwrap().key_saved);
        let sent = service.prepare("Hello", None).unwrap();
        assert_eq!(sent.request.key.unwrap().expose(), "sk-one");
        assert_eq!(sent.request.url, "https://one.example/v1/responses");

        // Another path on the same server is the same service.
        assert!(
            service
                .update(custom("https://one.example/v2/"))
                .unwrap()
                .key_saved
        );

        vault.refuse.store(true, Ordering::SeqCst);
        assert!(service.update(custom("https://two.example/v1")).is_err());
        assert_eq!(
            service.status().settings.custom.url,
            "https://one.example/v2"
        );
        vault.refuse.store(false, Ordering::SeqCst);

        let moved = service.update(custom("https://two.example/v1")).unwrap();
        assert!(!moved.key_saved);
        assert_eq!(vault.held(), None);
        assert_eq!(service.prepare("Hello", None).unwrap().request.key, None);

        let file = std::fs::read_to_string(scratch.path().join(SETTINGS_FILE)).unwrap();
        assert!(!file.contains("sk-one"));

        // An address that could not be saved keeps the old one's key.
        service.set_key(Some("sk-two")).unwrap();
        let settings = scratch.path().join(SETTINGS_FILE);
        std::fs::remove_file(&settings).unwrap();
        std::fs::create_dir_all(settings.join("in the way")).unwrap();
        assert!(service.update(custom("https://three.example/v1")).is_err());
        assert!(service.status().key_saved);
        assert_eq!(vault.held().as_deref(), Some("sk-two"));
    }

    /// Liftgate is used as soon as it is found, with its own fast model
    /// until the user picks one, and nothing is sent anywhere without a
    /// service.
    #[test]
    fn liftgate_is_used_once_it_is_found() {
        let scratch = ScratchDir::new("auto");
        let (service, _) = service(&scratch);
        assert!(service.status().liftgate.is_none());
        assert!(matches!(
            service.prepare("你好", None),
            Err(Error::NoService)
        ));

        let state = scratch.path().join(".liftgate");
        std::fs::create_dir_all(&state).unwrap();
        std::fs::write(
            state.join("daemon.json"),
            r#"{"listen": "127.0.0.1:9001", "api_key": "daemon-key"}"#,
        )
        .unwrap();
        std::fs::write(state.join("title-model"), "quick").unwrap();
        let status = serde_json::to_string(&service.status()).unwrap();
        assert!(status.contains("127.0.0.1:9001"));
        assert!(!status.contains("daemon-key"), "a status shows no key");

        let sent = service.prepare("你好", None).unwrap();
        assert_eq!(sent.request.url, "http://127.0.0.1:9001/v1/responses");
        assert_eq!(sent.request.body["model"], "quick");
        assert_eq!(sent.direction.unwrap().target, Language::En);
        assert_eq!(
            sent.service.health.as_deref(),
            Some("http://127.0.0.1:9001/healthz")
        );
        assert!(!sent.service.auto_start, "there is no program to run");

        let mut settings = service.status().settings;
        settings.liftgate.model = "careful".into();
        service.update(settings).unwrap();
        assert_eq!(service.probe().unwrap().request.body["model"], "careful");
        assert!(matches!(service.prepare(" \n", None), Err(Error::NoText)));
    }

    /// Remote desktops keep the shortcut until the user says otherwise,
    /// beside the apps they added, and a refused change saves nothing.
    #[test]
    fn excepted_apps_keep_the_shortcut() {
        let scratch = ScratchDir::new("exceptions");
        let (service, _) = service(&scratch);
        assert_eq!(service.status().kept_by, ["remote.exe"]);
        let mut settings = service.status().settings;
        settings.remote_desktops = false;
        let app = |id: &str| crate::settings::AppException {
            id: id.into(),
            name: "Code".into(),
            unknown: serde_json::Map::new(),
        };
        settings.exceptions = vec![app("Code.exe"), app("code.exe"), app(" ")];
        assert_eq!(service.update(settings).unwrap().kept_by, ["Code.exe"]);

        let mut settings = service.status().settings;
        settings.shortcut.control = false;
        assert!(matches!(
            service.update(settings),
            Err(Error::InvalidShortcut)
        ));
        assert!(service.status().settings.shortcut.control);
        service.shutdown();
        assert!(matches!(
            service.update(TranslateSettings::default()),
            Err(Error::ShutDown)
        ));
    }
}
