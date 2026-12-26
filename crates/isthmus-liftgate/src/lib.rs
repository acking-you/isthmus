//! Finding Liftgate (`lg`), the user's local model gateway, and starting it.
//!
//! Liftgate keeps its state in one directory: `daemon.json` says where the
//! gateway listens and with which key, `settings.json` whether this
//! computer uses a gateway elsewhere, and `title-model` names the fast
//! model it titles conversations with. These are read, never written, and
//! read afresh each time, so a gateway that moved is followed at once.
//! Whether the gateway answers is the app's to find out: this crate opens
//! no connection.
//!
//! Every file is optional and every field is read leniently, since a newer
//! Liftgate may write more. The rules for keys are Liftgate's own: a key
//! belongs to one origin, and a paired device's token travels only over
//! HTTPS.
//!
//! This crate decides where the gateway is, which key goes to it and how
//! `lg up` is run. A key it reads is handed on as a [`Key`], which never
//! shows in a log. Which model and which provider the user chose is the
//! settings', and building the request is `isthmus-responses`'.

use std::ffi::{OsStr, OsString};
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use serde_json::Value;
use snafu::Snafu;

use isthmus_responses::{Key, base_address, origin};

/// Where the gateway listens until told otherwise.
const DEFAULT_LISTEN: SocketAddr = SocketAddr::new(IpAddr::V4(Ipv4Addr::LOCALHOST), 8787);

/// The model Liftgate titles conversations with until told otherwise.
const DEFAULT_TITLE_MODEL: &str = "gemini-4-hydrogen-low";

/// What a paired device's token starts with.
const DEVICE_TOKEN_PREFIX: &str = "lgc_";

/// How long `lg up` may take: it waits for its provider to come up.
const START_TIMEOUT: Duration = Duration::from_secs(60);

/// The most read of any state file.
const MAX_FILE: u64 = 1024 * 1024;

/// The parts of the environment that say where Liftgate is, taken once so
/// the search can be tested on made-up places.
#[derive(Debug, Clone, Default)]
pub struct Environment {
    /// `LIFTGATE_HOME`.
    pub state_dir: Option<OsString>,
    pub home: Option<OsString>,
    /// `%LOCALAPPDATA%`.
    pub local_app_data: Option<OsString>,
    pub path: Option<OsString>,
}

impl Environment {
    /// This process's own.
    pub fn current() -> Self {
        let home = if cfg!(windows) { "USERPROFILE" } else { "HOME" };
        Self {
            state_dir: std::env::var_os("LIFTGATE_HOME"),
            home: std::env::var_os(home),
            local_app_data: std::env::var_os("LOCALAPPDATA"),
            path: std::env::var_os("PATH"),
        }
    }

    fn state_dir(&self) -> Option<PathBuf> {
        fn set(value: &Option<OsString>) -> Option<&OsStr> {
            value.as_deref().filter(|value| !value.is_empty())
        }
        set(&self.state_dir)
            .map(PathBuf::from)
            .or_else(|| Some(Path::new(set(&self.home)?).join(".liftgate")))
    }

    /// The `lg` program. An app started from the Finder has a bare `PATH`,
    /// so the installer's own folders come first. `lg` is a short name, so
    /// it only counts beside `liftgate`, as the installer leaves them.
    fn program(&self) -> Option<PathBuf> {
        let home = self.home.as_ref().filter(|home| !home.is_empty());
        let home = home.map(|home| Path::new(home).join(".local").join("bin"));
        let local = self.local_app_data.as_ref().filter(|dir| !dir.is_empty());
        let local = local.map(|local| Path::new(local).join("Programs").join("liftgate-cli"));
        let shared: &[&str] = if cfg!(windows) {
            &[]
        } else {
            &["/opt/homebrew/bin", "/usr/local/bin"]
        };
        // An empty or relative entry of `PATH` would run whatever is in the
        // current folder.
        let path = self
            .path
            .iter()
            .flat_map(std::env::split_paths)
            .filter(|folder| folder.is_absolute());
        let suffix = std::env::consts::EXE_SUFFIX;
        let (lg, liftgate) = (format!("lg{suffix}"), format!("liftgate{suffix}"));
        // Walked in this order, and no further than the first folder that
        // has both.
        home.into_iter()
            .chain(local)
            .chain(shared.iter().map(PathBuf::from))
            .chain(path)
            .find_map(|folder| {
                let lg = folder.join(&lg);
                (lg.is_file() && folder.join(&liftgate).is_file()).then_some(lg)
            })
    }
}

/// Liftgate as it is set up on this computer.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Liftgate {
    /// The gateway's address, without `/v1`.
    pub url: String,
    /// The gateway runs on another computer.
    pub remote: bool,
    pub key: Option<Key>,
    /// Its fast model, the translator's default.
    pub model: String,
    /// The program, for starting a stopped gateway. `None` when only its
    /// state was found.
    pub program: Option<PathBuf>,
}

impl Liftgate {
    /// Starts this computer's stopped gateway with `lg up`. Blocking.
    pub fn start(&self) -> Result<(), StartError> {
        if self.remote {
            return Err(StartError::Remote);
        }
        start(self.program.as_deref().ok_or(StartError::NoProgram)?)
    }
}

/// Looks for Liftgate. `None` when neither its program nor its state is
/// here.
pub fn find(environment: &Environment) -> Option<Liftgate> {
    let program = environment.program();
    let state = environment.state_dir()?;
    let daemon = read_json(&state.join("daemon.json"));
    let settings = read_json(&state.join("settings.json"));
    if program.is_none() && daemon.is_none() && settings.is_none() {
        return None;
    }
    let (url, remote, key) = settings
        .as_ref()
        .and_then(remote_gateway)
        .unwrap_or_else(|| local_gateway(daemon.as_ref()));
    Some(Liftgate {
        url,
        remote,
        key,
        model: title_model(&state),
        program,
    })
}

/// The gateway `lg use` pointed this computer at, when it is elsewhere.
fn remote_gateway(settings: &Value) -> Option<(String, bool, Option<Key>)> {
    if settings["target_mode"] != "remote" {
        return None;
    }
    let url = endpoint(settings["remote_endpoint"].as_str()?)?;
    let saved = settings["remotes"]
        .as_object()
        .into_iter()
        .flat_map(|remotes| remotes.values())
        .find(|remote| remote["endpoint"].as_str().and_then(endpoint).as_deref() == Some(&url))
        .and_then(|remote| remote["credential"].as_str());
    let https = url.starts_with("https://");
    let key = saved
        .or_else(|| settings["remote_api_key"].as_str())
        .and_then(Key::new)
        // A device token only over HTTPS, and nothing else there.
        .filter(|key| key.expose().starts_with(DEVICE_TOKEN_PREFIX) == https);
    Some((url, true, key))
}

/// The gateway on this computer, where `daemon.json` last saw it.
fn local_gateway(daemon: Option<&Value>) -> (String, bool, Option<Key>) {
    let field = |name: &str| daemon.and_then(|daemon| daemon[name].as_str());
    let listen = field("listen")
        .and_then(|listen| listen.parse().ok())
        .unwrap_or(DEFAULT_LISTEN);
    let url = format!("http://{}", reachable(listen));
    (url, false, field("api_key").and_then(Key::new))
}

/// Listening on every interface is not an address to connect to.
fn reachable(listen: SocketAddr) -> SocketAddr {
    let ip = match listen.ip() {
        IpAddr::V4(ip) if ip.is_unspecified() => Ipv4Addr::LOCALHOST.into(),
        IpAddr::V6(ip) if ip.is_unspecified() => Ipv6Addr::LOCALHOST.into(),
        ip => ip,
    };
    SocketAddr::new(ip, listen.port())
}

/// A gateway's address as Liftgate saves it, down to its origin. It also
/// takes a bare `host:port`, which means HTTP.
fn endpoint(text: &str) -> Option<String> {
    let base = if text.contains("://") {
        base_address(text)
    } else {
        base_address(&format!("http://{text}"))
    };
    base.map(|base| origin(&base).to_owned())
}

fn title_model(state: &Path) -> String {
    read_bounded(&state.join("title-model"))
        .and_then(|bytes| String::from_utf8(bytes).ok())
        .map(|model| model.trim().to_owned())
        .filter(|model| {
            (1..=256).contains(&model.len()) && model.bytes().all(|byte| byte.is_ascii_graphic())
        })
        .unwrap_or_else(|| DEFAULT_TITLE_MODEL.to_owned())
}

/// A state file as JSON. A broken one counts as missing, since Liftgate
/// says what is wrong with it better than Isthmus could.
///
/// Read as a tree and not into a struct, on purpose: the files are another
/// program's, at most [`MAX_FILE`] long, and each field is taken or passed
/// over by itself. A struct would refuse the whole file for one field of
/// another type, or for a file that is not an object, where today the rest
/// is still used.
fn read_json(path: &Path) -> Option<Value> {
    let bytes = read_bounded(path)?;
    match serde_json::from_slice(&bytes) {
        Ok(value) => Some(value),
        Err(error) => {
            // The position only: the file holds keys.
            tracing::warn!(path = %path.display(), line = error.line(), "a Liftgate file is not JSON");
            None
        }
    }
}

fn read_bounded(path: &Path) -> Option<Vec<u8>> {
    use std::io::Read;
    let mut bytes = Vec::new();
    std::fs::File::open(path)
        .ok()?
        .take(MAX_FILE)
        .read_to_end(&mut bytes)
        .ok()?;
    Some(bytes)
}

/// Why `lg up` did not get the gateway running.
#[derive(Debug, Snafu)]
pub enum StartError {
    /// Only this computer's own gateway can be started from here.
    #[snafu(display("the gateway runs on another computer"))]
    Remote,

    /// Liftgate's state is here and its program is not.
    #[snafu(display("the lg command was not found"))]
    NoProgram,

    /// The program could not be run or waited for.
    #[snafu(transparent)]
    Run { source: std::io::Error },

    /// It ran and said that it failed.
    #[snafu(display("{status}"))]
    Exited { status: std::process::ExitStatus },

    /// It was still running when the wait ran out, and was ended.
    #[snafu(display("it took too long"))]
    TimedOut,
}

/// Runs `lg up` and waits for it. It leaves the gateway running on its own,
/// so nothing here owns it afterwards.
pub fn start(program: &Path) -> Result<(), StartError> {
    start_within(program, START_TIMEOUT)
}

fn start_within(program: &Path, timeout: Duration) -> Result<(), StartError> {
    let mut command = Command::new(program);
    // No pipes: the gateway it leaves behind would hold them open.
    command
        .arg("up")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    without_window(&mut command);
    let mut child = command.spawn()?;
    let deadline = Instant::now() + timeout;
    loop {
        match child.try_wait() {
            Ok(Some(status)) if status.success() => return Ok(()),
            Ok(Some(status)) => return Err(StartError::Exited { status }),
            Ok(None) if Instant::now() < deadline => {
                std::thread::sleep(Duration::from_millis(50));
            }
            Ok(None) => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(StartError::TimedOut);
            }
            Err(source) => return Err(StartError::Run { source }),
        }
    }
}

/// Keeps a console window from flashing up.
#[cfg(windows)]
fn without_window(command: &mut Command) {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    command.creation_flags(CREATE_NO_WINDOW);
}

#[cfg(not(windows))]
fn without_window(_: &mut Command) {}

#[cfg(test)]
mod tests {
    use super::*;
    use isthmus_core::test_support::ScratchDir;

    fn environment(home: &Path) -> Environment {
        Environment {
            home: Some(home.into()),
            ..Environment::default()
        }
    }

    fn state(home: &ScratchDir, file: &str, text: &str) {
        let dir = home.path().join(".liftgate");
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join(file), text).unwrap();
    }

    fn install(folder: &Path, names: &[&str]) {
        std::fs::create_dir_all(folder).unwrap();
        for name in names {
            let file = format!("{name}{}", std::env::consts::EXE_SUFFIX);
            std::fs::write(folder.join(file), "").unwrap();
        }
    }

    /// Nothing of Liftgate's means it is not here, and another program
    /// called `lg` does not count as it.
    #[test]
    fn it_is_missing_without_its_program_or_state() {
        let home = ScratchDir::new("lg-missing");
        assert_eq!(find(&environment(home.path())), None);
        let bin = home.path().join(".local").join("bin");
        install(&bin, &["lg"]);
        assert_eq!(find(&environment(home.path())), None);
        install(&bin, &["liftgate"]);
        let found = find(&environment(home.path())).unwrap();
        assert_eq!(found.url, "http://127.0.0.1:8787");
        assert!(!found.remote && found.key.is_none());
        assert_eq!(found.model, DEFAULT_TITLE_MODEL);
        assert!(found.program.unwrap().starts_with(&bin));
    }

    /// The running gateway's own address, key and fast model are used, a
    /// gateway listening everywhere is reached on this computer, and
    /// `LIFTGATE_HOME` moves all of it.
    #[test]
    fn a_local_gateway_is_followed() {
        let home = ScratchDir::new("lg-local");
        state(
            &home,
            "daemon.json",
            r#"{"pid": 7, "listen": "0.0.0.0:9000", "api_key": "local-key", "phase": "new_phase"}"#,
        );
        state(&home, "settings.json", r#"{"target_mode": "local"}"#);
        state(&home, "title-model", "quick-one\n");
        let found = find(&environment(home.path())).unwrap();
        assert_eq!(found.url, "http://127.0.0.1:9000");
        assert_eq!(found.key.as_ref().map(Key::expose), Some("local-key"));
        assert_eq!(found.model, "quick-one");
        assert_eq!(found.program, None);

        let elsewhere = Environment {
            state_dir: Some(home.path().join(".liftgate").into()),
            ..Environment::default()
        };
        assert_eq!(find(&elsewhere).unwrap().url, found.url);

        state(&home, "daemon.json", "{broken");
        assert_eq!(
            find(&environment(home.path())).unwrap().url,
            "http://127.0.0.1:8787"
        );
    }

    /// A gateway elsewhere gets only the credential saved for exactly its
    /// origin, and a device token never leaves over plain HTTP.
    #[test]
    fn a_remote_gateway_gets_only_its_own_credential() {
        let home = ScratchDir::new("lg-remote");
        let remote = |endpoint: &str| {
            state(
                &home,
                "settings.json",
                &format!(
                    r#"{{
                        "target_mode": "remote",
                        "remote_endpoint": "{endpoint}",
                        "remotes": {{
                            "work": {{"endpoint": "https://gate.example", "credential": "lgc_work"}},
                            "lan": {{"endpoint": "http://10.0.0.5:8787", "credential": "lan-key"}},
                            "bad": {{"endpoint": "http://10.0.0.6:8787", "credential": "lgc_bad"}}
                        }}
                    }}"#
                ),
            );
            let found = find(&environment(home.path())).unwrap();
            assert!(found.remote);
            (found.url, found.key.map(|key| key.expose().to_owned()))
        };
        assert_eq!(
            remote("https://gate.example"),
            ("https://gate.example".into(), Some("lgc_work".into()))
        );
        assert_eq!(
            remote("http://10.0.0.5:8787/v1"),
            ("http://10.0.0.5:8787".into(), Some("lan-key".into()))
        );
        assert_eq!(remote("http://10.0.0.6:8787").1, None);
        assert_eq!(remote("https://gate.example:8443").1, None);
    }

    /// A start that fails or hangs ends in an error, never in a wait.
    #[cfg(unix)]
    #[test]
    fn a_start_reports_failure_and_gives_up_in_time() {
        use std::os::unix::fs::PermissionsExt;
        let scratch = ScratchDir::new("lg-start");
        let script = |name: &str, body: &str| {
            let path = scratch.path().join(name);
            std::fs::write(&path, format!("#!/bin/sh\n{body}\n")).unwrap();
            std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).unwrap();
            path
        };
        let long = Duration::from_secs(20);
        assert!(start_within(&script("up", r#"test "$1" = up"#), long).is_ok());
        assert!(start_within(&script("fail", "exit 3"), long).is_err());
        assert!(start_within(&script("hang", "exec sleep 30"), Duration::ZERO).is_err());
        assert!(start_within(&scratch.path().join("absent"), long).is_err());
    }
}
