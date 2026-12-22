//! Host configuration, two layers:
//!
//! 1. The product config (`host.toml`, passed with `--config`): relay address,
//!    state directory, status socket. Validated by [`Config::load`].
//! 2. The persistent host state (`config.toml` inside the state directory):
//!    control code, end-to-end identity, pairing, host preferences. Mirrors the
//!    vendored config semantics (toml_edit, atomic writes, 0700 dir / 0600 file)
//!    so the pinned host engine code works unchanged, but lives under the
//!    fusion-desk state directory, never an Airhand path.

use std::path::{Path, PathBuf};
use std::sync::{Arc, LazyLock, OnceLock};
use std::time::Duration;

use airhand_link::LinkConfig;
use airhand_link::net::{MemoryTrust, Trust, TrustStore, format_fingerprint, parse_fingerprint};
use airhand_proto::signal::Reclaim;
use anyhow::{Result, bail};
use serde::{Deserialize, Serialize};
use tokio::sync::watch;
use tracing::{error, info, warn};

pub use airhand_link::host::{Paired, PairingState};

/// Linux hardware encoder preference.
#[cfg(target_os = "linux")]
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum HwEncoderPref {
    #[default]
    Auto,
    Vaapi,
    Nvenc,
    Software,
}

#[cfg(target_os = "linux")]
impl HwEncoderPref {
    pub fn parse(s: &str) -> Option<Self> {
        match s.trim().to_ascii_lowercase().as_str() {
            "auto" => Some(Self::Auto),
            "vaapi" => Some(Self::Vaapi),
            "nvenc" => Some(Self::Nvenc),
            "software" | "cpu" | "off" => Some(Self::Software),
            _ => None,
        }
    }
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Auto => "auto",
            Self::Vaapi => "vaapi",
            Self::Nvenc => "nvenc",
            Self::Software => "software",
        }
    }
}

/// Wayland sharing policy: portal (default), remember grants, or wlr direct.
#[cfg(target_os = "linux")]
pub mod wayland {
    use std::collections::HashMap;
    use std::sync::{LazyLock, Mutex};

    use airhand_link::secure::hex;
    use anyhow::Result;
    use serde::{Deserialize, Serialize};
    use toml_edit::{ArrayOfTables, DocumentMut, Item, Table, value};

    use super::edit;

    type Slot = (String, &'static str);
    const VIEW: &str = "wayland_view";
    const DESKTOP: &str = "wayland_desktop";
    const CAST: &str = "wayland_cast";
    static ACTIVE: LazyLock<Mutex<HashMap<Slot, u64>>> =
        LazyLock::new(|| Mutex::new(HashMap::new()));

    #[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
    #[serde(rename_all = "lowercase")]
    pub enum Mode {
        #[default]
        Portal,
        Remember,
        Wlr,
    }

    // Mirrors upstream config/wayland.rs: the process-wide sharing policy,
    // read by the Wayland host when a controller confirms the handshake.
    static MODE: LazyLock<Mutex<Mode>> = LazyLock::new(|| Mutex::new(Mode::default()));

    pub fn current() -> Mode {
        *MODE.lock().unwrap()
    }

    pub struct Grant {
        slot: Slot,
        id: u64,
        pub token: Option<String>,
    }

    impl Grant {
        pub fn take(key: &[u8; 32], view_only: bool, desktop: bool) -> Result<Option<Self>> {
            let mut result = None;
            edit(|doc| {
                result = Self::take_from(doc, key, view_only, desktop);
                Ok(())
            })?;
            Ok(result)
        }

        fn take_from(
            doc: &mut DocumentMut,
            key: &[u8; 32],
            view_only: bool,
            desktop: bool,
        ) -> Option<Self> {
            let field = if view_only {
                VIEW
            } else if desktop {
                DESKTOP
            } else {
                CAST
            };
            let key = hex(key);
            let paired = entry(doc, &key)?;
            let token = paired
                .remove(field)
                .and_then(|v| v.as_str().filter(|s| !s.is_empty()).map(str::to_owned));
            let slot = (key, field);
            let id = rand::random();
            ACTIVE.lock().unwrap().insert(slot.clone(), id);
            Some(Self { slot, id, token })
        }

        pub fn replace(&self, token: Option<&str>) -> Result<()> {
            edit(|doc| {
                if ACTIVE.lock().unwrap().get(&self.slot) == Some(&self.id)
                    && let Some(paired) = entry(doc, &self.slot.0)
                {
                    let field = self.slot.1;
                    if let Some(token) = token.filter(|s| !s.is_empty()) {
                        paired[field] = value(token);
                    } else {
                        paired.remove(field);
                    }
                }
                Ok(())
            })
        }
    }

    impl Drop for Grant {
        fn drop(&mut self) {
            let mut active = ACTIVE.lock().unwrap();
            if active.get(&self.slot) == Some(&self.id) {
                active.remove(&self.slot);
            }
        }
    }

    fn entry<'a>(doc: &'a mut DocumentMut, key: &str) -> Option<&'a mut Table> {
        if matches!(
            doc.get("wayland_mode").and_then(Item::as_str),
            None | Some("portal")
        ) {
            return None;
        }
        doc.get_mut("paired")?
            .as_array_of_tables_mut()?
            .iter_mut()
            .find(|t| {
                t.get("key")
                    .and_then(Item::as_str)
                    .is_some_and(|k| k == key)
            })
    }
}

// ───────────────────────────── product config (host.toml) ─────────────────────────────

/// `host.toml` schema. All errors are English and operator-actionable.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Config {
    /// Relay address `host:port` (UDP). Must be loopback in this release:
    /// external access rides the WireGuard mesh, the relay never gets a
    /// public port.
    pub relay_addr: String,
    /// Relay certificate fingerprint (64 hex, `:`/space tolerated). Empty:
    /// remember the server's certificate on first use.
    pub relay_fp: String,
    /// Directory for the persistent state and the status socket (mode 0700).
    pub state_dir: PathBuf,
}

impl Config {
    pub fn load(path: &Path) -> Result<Self> {
        let text = std::fs::read_to_string(path)
            .map_err(|e| anyhow::anyhow!("can't read the config file {}: {e}", path.display()))?;
        Self::parse(&text)
    }

    pub fn parse(text: &str) -> Result<Self> {
        let doc: toml_edit::DocumentMut = text
            .parse()
            .map_err(|e| anyhow::anyhow!("config file isn't valid TOML: {e}"))?;
        let get = |k: &str| {
            doc.get(k)
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
        };

        let relay_addr = get("relay_addr").ok_or_else(|| {
            anyhow::anyhow!("config must set relay_addr = 'host:port' (the private relay address)")
        })?;
        check_relay(relay_addr)?;

        let state_dir = get("state_dir").ok_or_else(|| {
            anyhow::anyhow!(
                "config must set state_dir = '/path/to/state' (a private directory for host state)"
            )
        })?;
        let state_dir = PathBuf::from(state_dir);
        check_state_dir(&state_dir)?;

        let relay_fp = get("relay_fp").unwrap_or_default();
        if !relay_fp.is_empty() {
            parse_fingerprint(relay_fp).map_err(|e| anyhow::anyhow!("invalid relay_fp: {e:#}"))?;
        }

        Ok(Self {
            relay_addr: relay_addr.to_string(),
            relay_fp: relay_fp.to_string(),
            state_dir,
        })
    }

    /// The status socket binds the loopback filesystem namespace only: a Unix
    /// socket under the state directory, never a TCP port.
    pub fn status_socket_path(&self) -> PathBuf {
        self.state_dir.join("status.sock")
    }

    pub fn status_socket_is_loopback(&self) -> bool {
        // Unix domain sockets are filesystem-local by construction.
        true
    }

    pub fn status_permissions_strict(&self) -> bool {
        // The socket lives in the 0700 state dir and is created 0600.
        check_state_dir(&self.state_dir).is_ok()
    }
}

fn check_relay(addr: &str) -> Result<()> {
    let Some((host, port)) = addr.rsplit_once(':') else {
        bail!("relay_addr must be host:port, got {addr:?}");
    };
    if port.is_empty()
        || !port.bytes().all(|b| b.is_ascii_digit())
        || port
            .parse::<u16>()
            .map_err(|_| anyhow::anyhow!("invalid relay port {port:?}"))?
            == 0
    {
        bail!("invalid relay port {port:?}");
    }
    let host = host.trim_matches(|c| c == '[' || c == ']');
    let is_loopback = host == "localhost"
        || host.split('.').next() == Some("localhost")
        || host
            .parse::<std::net::IpAddr>()
            .map(|ip| ip.is_loopback())
            .unwrap_or(false);
    if !is_loopback {
        bail!(
            "relay_addr must be a loopback address (the relay never gets a public port; remote access rides the WireGuard mesh), got {addr:?}"
        );
    }
    Ok(())
}

fn check_state_dir(dir: &Path) -> Result<()> {
    let meta = std::fs::metadata(dir).map_err(|e| {
        anyhow::anyhow!(
            "state directory {} is not usable: {e}; create it first with mode 0700",
            dir.display()
        )
    })?;
    if !meta.is_dir() {
        bail!("state_dir {} is not a directory", dir.display());
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mode = meta.permissions().mode() & 0o777;
        if mode != 0o700 {
            bail!(
                "state directory {} must have mode 0700, got {:o}; fix it with: chmod 700 {}",
                dir.display(),
                mode,
                dir.display()
            );
        }
    }
    Ok(())
}

// ───────────────────────────── persistent state (config.toml) ─────────────────────────────

pub const FILE_NAME: &str = "config.toml";
const BUNDLE_ID: &str = "com.fusion.desk";

/// Protocol-facing product version (Hello.version). The product banner lives
/// in `crate::VERSION`.
pub const VERSION: &str = concat!("fusion-desk/", env!("CARGO_PKG_VERSION"));

/// Product config location, set by `main` after loading `host.toml`.
static STATE_DIR: OnceLock<PathBuf> = OnceLock::new();

/// Install the state directory (called once from `main` after `Config::load`).
pub fn init_state_dir(dir: &Path) -> Result<()> {
    std::fs::create_dir_all(dir)
        .map_err(|e| anyhow::anyhow!("can't create the state directory {}: {e}", dir.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700))?;
    }
    STATE_DIR
        .set(dir.to_path_buf())
        .map_err(|_| anyhow::anyhow!("state directory already initialized"))?;
    Ok(())
}

fn state_dir() -> Option<PathBuf> {
    STATE_DIR
        .get()
        .cloned()
        .or_else(|| dirs::config_dir().map(|base| base.join(BUNDLE_ID)))
}

/// The persistent state file path (`config.toml` under the state directory).
pub fn path() -> Option<PathBuf> {
    state_dir().map(|d| d.join(FILE_NAME))
}

/// The control code survives restarts (we always have a state directory).
pub fn persistent() -> bool {
    path().is_some()
}

#[cfg(test)]
thread_local! {
    pub static TEST_PATH: std::cell::RefCell<Option<PathBuf>> = const { std::cell::RefCell::new(None) };
}

/// Privacy-screen policy (matches the vendored semantics; camelCase in JSON).
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PrivacyPolicy {
    Disabled,
    #[default]
    Manual,
    Automatic,
}

/// Settings read once at process start. Only host-relevant fields.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Settings {
    pub server: String,
    pub server_fp: String,
    pub software_cursor: bool,
    pub play_remote_sound: bool,
    pub privacy_policy: PrivacyPolicy,
    pub lock_on_end: bool,
    pub remote_terminal: bool,
    pub host_view_only: bool,
    pub terminal_shell: Option<String>,
    pub prevent_sleep: bool,
    pub pause_awdl: bool,
    #[cfg(target_os = "linux")]
    pub wayland_mode: wayland::Mode,
    #[cfg(target_os = "linux")]
    pub hw_encoder: HwEncoderPref,
    #[cfg(target_os = "linux")]
    pub vaapi_device: Option<String>,
    #[cfg(windows)]
    pub usb_keyboard_mouse: bool,
    #[cfg(windows)]
    pub privacy_saver: bool,
    #[cfg(windows)]
    pub privacy_saver_usb: bool,
    #[cfg(windows)]
    pub virtual_display_gpu: Option<String>,
    saved_code: Option<(i64, String)>,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            server: DEFAULT_SERVER.to_string(),
            server_fp: DEFAULT_SERVER_FP.to_string(),
            software_cursor: false,
            play_remote_sound: true,
            privacy_policy: PrivacyPolicy::Manual,
            lock_on_end: false,
            remote_terminal: false,
            host_view_only: false,
            terminal_shell: None,
            prevent_sleep: false,
            pause_awdl: false,
            #[cfg(target_os = "linux")]
            wayland_mode: wayland::Mode::default(),
            #[cfg(target_os = "linux")]
            hw_encoder: HwEncoderPref::default(),
            #[cfg(target_os = "linux")]
            vaapi_device: None,
            #[cfg(windows)]
            usb_keyboard_mouse: true,
            #[cfg(windows)]
            privacy_saver: true,
            #[cfg(windows)]
            privacy_saver_usb: false,
            #[cfg(windows)]
            virtual_display_gpu: None,
            saved_code: None,
        }
    }
}

impl Settings {
    pub fn code(&self) -> Option<Reclaim> {
        let (code, secret) = self.saved_code.as_ref()?;
        match (u32::try_from(*code), secret::open(secret)) {
            (Ok(code), Ok(secret)) => Some(Reclaim { code, secret }),
            (_, Err(e)) => {
                warn!("can't use the saved control code ({e:#}), getting a new one");
                None
            }
            _ => {
                warn!("invalid saved control code {code}, getting a new one");
                None
            }
        }
    }
}

/// Compiled-in relay defaults. `FUSION_DESK_RELAY` / `FUSION_DESK_RELAY_FP`
/// override at compile time; runtime overrides come from `host.toml`.
pub const DEFAULT_SERVER: &str = match std::option_env!("FUSION_DESK_RELAY") {
    Some(v) => v,
    None => "127.0.0.1:14433",
};

pub const DEFAULT_SERVER_FP: &str = match std::option_env!("FUSION_DESK_RELAY_FP") {
    Some(v) => v,
    None => "",
};

/// Runtime relay override from `host.toml` (applied by `main` before the host
/// engine starts; `settings()` server fields mirror it for restarts).
static OVERRIDE_SERVER: OnceLock<(String, String)> = OnceLock::new();

pub fn apply_relay_override(addr: &str, fp: &str) {
    let _ = OVERRIDE_SERVER.set((addr.to_string(), fp.to_string()));
}

pub fn settings() -> &'static Settings {
    static SETTINGS: LazyLock<Settings> = LazyLock::new(|| {
        let Some(path) = path() else {
            return Settings::default();
        };
        match std::fs::read_to_string(&path) {
            Ok(text) => parse(&text).unwrap_or_else(|e| {
                error!("{}: {e:#}; using the defaults", path.display());
                Settings::default()
            }),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Settings::default(),
            Err(e) => {
                error!("can't read {}: {e}; using the defaults", path.display());
                Settings::default()
            }
        }
    });
    &SETTINGS
}

fn parse(text: &str) -> Result<Settings> {
    let doc: toml_edit::DocumentMut = text.parse()?;
    let mut s = Settings {
        server: doc
            .get("server")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(DEFAULT_SERVER)
            .to_owned(),
        ..Settings::default()
    };
    if let Some(v) = doc.get("server_fp").and_then(|v| v.as_str()) {
        s.server_fp = v.to_string();
    }
    if let Some(v) = doc.get("software_cursor").and_then(|v| v.as_bool()) {
        s.software_cursor = v;
    }
    if let Some(v) = doc.get("play_remote_sound").and_then(|v| v.as_bool()) {
        s.play_remote_sound = v;
    }
    s.privacy_policy = if doc.get("privacy_mode").and_then(|v| v.as_bool()) == Some(false) {
        PrivacyPolicy::Disabled
    } else if doc.get("privacy_on_start").and_then(|v| v.as_bool()) == Some(true) {
        PrivacyPolicy::Automatic
    } else {
        PrivacyPolicy::Manual
    };
    for (key, set) in [
        ("lock_on_end", 0u8),
        ("remote_terminal", 1),
        ("host_view_only", 2),
        ("prevent_sleep", 3),
        ("pause_awdl", 4),
    ] {
        if let Some(v) = doc.get(key).and_then(|v| v.as_bool()) {
            match set {
                0 => s.lock_on_end = v,
                1 => s.remote_terminal = v,
                2 => s.host_view_only = v,
                3 => s.prevent_sleep = v,
                _ => s.pause_awdl = v,
            }
        }
    }
    if let Some(v) = doc.get("terminal_shell").and_then(|v| v.as_str())
        && !v.trim().is_empty()
    {
        s.terminal_shell = Some(v.trim().to_string());
    }
    if let Some(t) = doc.get("code").and_then(|v| v.as_table_like()) {
        let code = t.get("code").and_then(|v| v.as_integer());
        let secret = t.get("secret").and_then(|v| v.as_str());
        if let (Some(code), Some(secret)) = (code, secret) {
            s.saved_code = Some((code, secret.to_string()));
        }
    }
    Ok(s)
}

static LINK: LazyLock<watch::Sender<Arc<LinkConfig>>> = LazyLock::new(|| {
    let (server, fp) = OVERRIDE_SERVER
        .get()
        .cloned()
        .unwrap_or_else(|| (settings().server.clone(), settings().server_fp.clone()));
    watch::Sender::new(new_link(&server, &fp))
});

fn new_link(server: &str, fp: &str) -> Arc<LinkConfig> {
    let (name, os) = crate::sysinfo::host_identity();
    Arc::new(
        LinkConfig::new(server, fp, name.clone(), os.clone())
            .map(|l| l.with_store(Arc::new(FileTrust::default())))
            .unwrap_or_else(|e| {
                error!("invalid relay fingerprint ({e:#}), refusing to connect");
                LinkConfig {
                    server: server.to_string(),
                    trust: Trust::Pinned([0; 32]),
                    name,
                    os,
                }
            }),
    )
}

pub fn link() -> Arc<LinkConfig> {
    LINK.borrow().clone()
}

pub fn watch_link() -> watch::Receiver<Arc<LinkConfig>> {
    LINK.subscribe()
}

/// First-use certificate trust, remembered in `config.toml` `[server_trust]`.
#[derive(Default)]
struct FileTrust(MemoryTrust);

impl TrustStore for FileTrust {
    fn load(&self, server: &str) -> Option<[u8; 32]> {
        let fp = read_text()
            .as_deref()
            .and_then(|t| saved_trust(t, server))
            .or_else(|| self.0.load(server))?;
        self.0.save(server, fp);
        Some(fp)
    }

    fn save(&self, server: &str, fp: [u8; 32]) {
        self.0.save(server, fp);
        if let Err(e) = edit(|doc| {
            let item = doc
                .entry("server_trust")
                .or_insert_with(|| Item::Table(toml_edit::Table::new()));
            if !item.is_table() {
                *item = Item::Table(toml_edit::Table::new());
            }
            item["server"] = toml_edit::value(server);
            item["fp"] = toml_edit::value(format_fingerprint(&fp));
            Ok(())
        }) {
            info!("can't save the relay certificate fingerprint ({e:#}), keeping it in memory");
        }
    }
}

fn saved_trust(text: &str, server: &str) -> Option<[u8; 32]> {
    let doc: toml_edit::DocumentMut = text.parse().ok()?;
    let t = doc.get("server_trust")?.as_table_like()?;
    if t.get("server")?.as_str()?.trim() != server {
        return None;
    }
    parse_fingerprint(t.get("fp")?.as_str()?).ok()?
}

fn read_text() -> Option<String> {
    std::fs::read_to_string(path()?).ok()
}

use toml_edit::{DocumentMut, Item};

fn edit(f: impl FnOnce(&mut DocumentMut) -> Result<()>) -> Result<()> {
    match path() {
        Some(path) => edit_at(&path, f),
        None => Ok(()),
    }
}

fn edit_at(path: &Path, f: impl FnOnce(&mut DocumentMut) -> Result<()>) -> Result<()> {
    let mut doc = match std::fs::read_to_string(path) {
        Ok(text) => text.parse::<DocumentMut>().map_err(|e| {
            anyhow::anyhow!("{} isn't valid TOML, leaving it alone: {e}", path.display())
        })?,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => DocumentMut::new(),
        Err(e) => return Err(e.into()),
    };
    f(&mut doc)?;
    write_atomic(path, doc.to_string().as_bytes())
}

/// Write via temp file + rename; the state dir stays 0700, the file 0600.
fn write_atomic(path: &Path, data: &[u8]) -> Result<()> {
    use std::io::Write;
    let tmp = path.with_added_extension("tmp");
    let _ = std::fs::remove_file(&tmp);
    let mut options = std::fs::OpenOptions::new();
    options.create_new(true).write(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options
        .open(&tmp)
        .map_err(|e| anyhow::anyhow!("can't write {}: {e}", tmp.display()))?;
    file.write_all(data)?;
    file.sync_all()?;
    drop(file);
    std::fs::rename(&tmp, path)?;
    Ok(())
}

/// Save the relay-assigned control code; `None` releases the old one.
pub fn save_code(code: Option<Reclaim>) -> Result<()> {
    edit(|doc| {
        let table = doc
            .entry("code")
            .or_insert(toml_edit::table())
            .as_table_mut()
            .ok_or_else(|| anyhow::anyhow!("`code` in config.toml must be a table"))?;
        match code {
            Some(r) => {
                table["code"] = toml_edit::value(i64::from(r.code));
                table["secret"] = toml_edit::value(secret::seal(&r.secret)?);
            }
            None => {
                table.remove("code");
                table.remove("secret");
            }
        }
        Ok(())
    })
}

/// This computer's end-to-end identity as a host (`[host]`, `[[paired]]`).
#[derive(Debug, Default)]
pub struct HostSecurity {
    pub key: Option<[u8; 32]>,
    pub pairing: PairingState,
}

pub fn host_security() -> HostSecurity {
    let Some(doc) = read_text().and_then(|t| t.parse::<DocumentMut>().ok()) else {
        return HostSecurity::default();
    };
    let mut s = HostSecurity::default();
    if let Some(t) = doc.get("host").and_then(Item::as_table_like) {
        let open = |k: &str| {
            t.get(k)?
                .as_str()
                .and_then(|text| secret::open_bytes(text, secret::Kind::HostKey).ok())
        };
        s.key = open("key").and_then(|b| <[u8; 32]>::try_from(b).ok());
        s.pairing.code = open("pairing")
            .and_then(|b| String::from_utf8(b).ok())
            .and_then(|p| airhand_proto::parse_pairing(&p))
            .unwrap_or_default();
        s.pairing.locked = t
            .get("pairing_locked")
            .and_then(Item::as_bool)
            .unwrap_or(false);
    }
    if let Some(arr) = doc.get("paired").and_then(Item::as_array_of_tables) {
        s.pairing.paired = arr
            .iter()
            .filter_map(|t| {
                let key = t.get("key")?.as_str()?.trim().to_ascii_lowercase();
                airhand_link::secure::unhex32(&key)?;
                Some(Paired {
                    key,
                    name: t
                        .get("name")
                        .and_then(|v| v.as_str())
                        .unwrap_or_default()
                        .chars()
                        .take(64)
                        .collect(),
                    since: t.get("since").and_then(|v| v.as_integer()).unwrap_or(0),
                })
            })
            .collect();
    }
    s
}

pub fn save_host_key(key: &[u8; 32]) -> Result<()> {
    let sealed = secret::seal_bytes(key, secret::Kind::HostKey)?;
    edit(|doc| {
        let table = doc
            .entry("host")
            .or_insert(toml_edit::table())
            .as_table_mut()
            .ok_or_else(|| anyhow::anyhow!("`host` in config.toml must be a table"))?;
        table["key"] = toml_edit::value(sealed);
        Ok(())
    })
}

pub fn save_pairing_state(s: &PairingState) -> Result<()> {
    let sealed = secret::seal_bytes(s.code.as_bytes(), secret::Kind::Pairing)?;
    edit(|doc| {
        let table = doc
            .entry("host")
            .or_insert(toml_edit::table())
            .as_table_mut()
            .ok_or_else(|| anyhow::anyhow!("`host` in config.toml must be a table"))?;
        table["pairing"] = toml_edit::value(sealed);
        table["pairing_locked"] = toml_edit::value(s.locked);
        let _ = doc.remove("paired");
        if !s.paired.is_empty() {
            let mut arr = toml_edit::ArrayOfTables::new();
            for p in &s.paired {
                let mut t = toml_edit::Table::new();
                t["key"] = toml_edit::value(p.key.clone());
                t["name"] = toml_edit::value(p.name.clone());
                t["since"] = toml_edit::value(p.since);
                arr.push(t);
            }
            doc["paired"] = toml_edit::Item::ArrayOfTables(arr);
        }
        Ok(())
    })
}

/// Simple boolean settings, written with an English comment the first time.
macro_rules! bool_setting {
    ($save:ident, $key:literal, $comment:literal) => {
        pub fn $save(on: bool) -> Result<()> {
            edit(|doc| {
                let mut v = toml_edit::Value::from(on);
                v.decor_mut().set_prefix(concat!("\n# ", $comment, "\n"));
                let slot = doc.entry($key).or_insert(toml_edit::Item::None);
                *slot = toml_edit::Item::Value(v);
                Ok(())
            })
        }
    };
}

bool_setting!(
    save_lock_on_end,
    "lock_on_end",
    "Lock the screen when the remote control ends."
);
bool_setting!(
    save_remote_terminal,
    "remote_terminal",
    "Allow remote terminal: paired controllers can open a terminal as the signed-in user."
);
bool_setting!(
    save_host_view_only,
    "host_view_only",
    "View only: block remote input, clipboard sync, terminals, apps and wireless displays."
);
bool_setting!(
    save_prevent_sleep,
    "prevent_sleep",
    "Prevent automatic sleeping (macOS) while hosting on AC power."
);
bool_setting!(
    save_pause_awdl,
    "pause_awdl",
    "Pause AWDL during remote control (requires the privileged helper, not installed in fusion-desk)."
);
bool_setting!(
    save_software_cursor,
    "software_cursor",
    "Draw a software cursor instead of the system pointer on the controller."
);
bool_setting!(
    save_play_remote_sound,
    "play_remote_sound",
    "Play remote sound when connecting (on by default)."
);

pub fn save_privacy_policy(policy: PrivacyPolicy) -> Result<()> {
    edit(|doc| {
        doc["privacy_mode"] = toml_edit::value(!matches!(policy, PrivacyPolicy::Disabled));
        doc["privacy_on_start"] = toml_edit::value(matches!(policy, PrivacyPolicy::Automatic));
        Ok(())
    })
}

#[cfg(windows)]
bool_setting!(
    save_usb_keyboard_mouse,
    "usb_keyboard_mouse",
    "Allow virtual USB keyboard/mouse injection (Windows)."
);

#[cfg(windows)]
bool_setting!(
    save_privacy_saver,
    "privacy_saver",
    "Turn the screen dark on the host while a controller watches (Windows)."
);

#[cfg(windows)]
bool_setting!(
    save_privacy_saver_usb,
    "privacy_saver_usb",
    "Keep USB input devices active while the privacy saver is on (Windows)."
);

#[cfg(windows)]
pub fn save_virtual_display_gpu(gpu: &str) -> Result<()> {
    edit(|doc| {
        doc["virtual_display_gpu"] = toml_edit::value(gpu);
        Ok(())
    })
}

// ───────────────────────────── secrets (macOS: base64, file is 0600) ─────────────────────────────

pub(crate) mod secret {
    use anyhow::{Result, bail};
    use base64::Engine;
    use base64::engine::general_purpose::STANDARD;

    #[derive(Debug, Clone, Copy)]
    pub enum Kind {
        HostKey,
        Pairing,
    }

    pub fn seal_bytes(data: &[u8], _kind: Kind) -> Result<String> {
        Ok(STANDARD.encode(data))
    }

    pub fn open_bytes(text: &str, _kind: Kind) -> Result<Vec<u8>> {
        Ok(STANDARD.decode(text.trim())?)
    }

    pub fn seal(secret: &[u8; 16]) -> Result<String> {
        Ok(STANDARD.encode(secret))
    }

    pub fn open(text: &str) -> Result<[u8; 16]> {
        let raw = STANDARD.decode(text.trim())?;
        match <[u8; 16]>::try_from(raw.as_slice()) {
            Ok(s) => Ok(s),
            Err(_) => bail!("the secret has the wrong length"),
        }
    }
}

// keep Duration imported for future keep-alive checks
#[allow(dead_code)]
const _KEEP_CHECK: Duration = Duration::from_secs(3);
