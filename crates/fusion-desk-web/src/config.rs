//! Deployment configuration for the hardened web controller. Fails closed:
//! a missing password, a missing relay fingerprint, wildcard listeners, or
//! absent deployment certificates refuse startup instead of falling back
//! to unsafe defaults.

use std::net::SocketAddr;
use std::path::{Path, PathBuf};

use anyhow::{Context, Result};
use serde::Deserialize;

#[derive(Deserialize)]
pub struct Config {
    /// Relay address (UDP), loopback only: web and relay share the host.
    pub relay_addr: String,
    /// Relay certificate fingerprint (64 hex chars). Required: no TOFU.
    pub relay_fingerprint: String,
    /// Listener: a specific (non-wildcard) address, the mesh IP or loopback.
    pub web_listen: String,
    // Older installations used only a password, with any Basic user.
    pub username: Option<String>,
    #[serde(default)]
    pub password: String,
    pub password_hash: Option<String>,
    /// Deployment TLS certificate/private key. Required, never generated.
    pub cert: PathBuf,
    pub key: PathBuf,
    /// Persistent end-to-end identity file (0600).
    pub identity: PathBuf,
    /// Console web root (the built SPA, must contain index.html).
    pub web_root: PathBuf,
    /// fusion-osagent voice control socket (UDS). Optional: the voice lane
    /// is disabled entirely when absent (fail-closed default).
    #[serde(default)]
    pub osagent_voice_sock: Option<PathBuf>,
    /// fusion-speech audio WS endpoint (loopback ws:// URL, /stream/audio).
    /// Optional: the audio lane is disabled entirely when absent.
    #[serde(default)]
    pub speech_audio_ws: Option<String>,
    /// Release checks against the deployment's own GitHub repository.
    #[serde(default)]
    pub update: crate::update::UpdateConfig,
}

impl Config {
    pub fn load(path: &Path) -> Result<Config> {
        let raw = std::fs::read_to_string(path)
            .with_context(|| format!("can't read the web config {}", path.display()))?;
        Self::from_str(&raw)
            .with_context(|| format!("can't parse the web config {}", path.display()))
    }

    #[allow(clippy::should_implement_trait)]
    pub fn from_str(raw: &str) -> Result<Config> {
        // TOML parser diagnostics can include a line containing a secret.
        let cfg: Config = toml::from_str(raw).map_err(|_| anyhow::anyhow!("invalid web config"))?;
        cfg.validate()?;
        Ok(cfg)
    }

    fn validate(&self) -> Result<()> {
        if let Some(name) = &self.username
            && (name.trim().is_empty()
                || name.len() > 128
                || name.contains(':')
                || name.chars().any(char::is_control))
        {
            anyhow::bail!("invalid console username");
        }
        if let Some(hash) = &self.password_hash {
            if !self.password.is_empty() || !crate::credentials::valid_hash(hash) {
                anyhow::bail!("set only one web password or a valid Argon2id password_hash");
            }
        } else if self.password.is_empty() {
            anyhow::bail!("web password is required: set password or password_hash");
        } else if self.password == "change-me" {
            anyhow::bail!("web password is still the example placeholder: set a strong password");
        }
        if self.relay_fingerprint.len() != 64
            || !self
                .relay_fingerprint
                .bytes()
                .all(|b| b.is_ascii_hexdigit())
        {
            anyhow::bail!(
                "relay_fingerprint must be the relay certificate's 64-character SHA-256 hex fingerprint (printed by the relay at startup); TOFU trust is not accepted"
            );
        }
        let addr: SocketAddr = self
            .relay_addr
            .parse()
            .with_context(|| format!("invalid relay_addr '{}'", self.relay_addr))?;
        if !addr.ip().is_loopback() {
            anyhow::bail!(
                "relay_addr must be a loopback address (the web controller and the relay share the host)"
            );
        }
        let listen: SocketAddr = self
            .web_listen
            .parse()
            .with_context(|| format!("invalid web_listen '{}'", self.web_listen))?;
        if listen.ip().is_unspecified() {
            anyhow::bail!(
                "web_listen must be a specific address (the mesh IP or loopback), not a wildcard address"
            );
        }
        for (role, path) in [("cert", &self.cert), ("key", &self.key)] {
            if !path.is_file() {
                anyhow::bail!(
                    "TLS {role} file not found: {} (provide the deployment certificate; no self-signed certificate is generated in production)",
                    path.display()
                );
            }
        }
        if !self.web_root.join("index.html").is_file() {
            anyhow::bail!(
                "the console isn't built: {} has no index.html",
                self.web_root.display()
            );
        }
        if let Some(sock) = &self.osagent_voice_sock
            && !sock.is_absolute()
        {
            anyhow::bail!("osagent_voice_sock must be an absolute Unix socket path");
        }
        if let Some(url) = &self.speech_audio_ws {
            let ok = ["ws://127.0.0.1", "ws://localhost", "ws://[::1]"]
                .iter()
                .any(|prefix| url.starts_with(prefix));
            if !ok {
                anyhow::bail!("speech_audio_ws must be a loopback ws:// URL");
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn config_with_password(password: &str) -> Config {
        Config {
            relay_addr: "127.0.0.1:14433".into(),
            relay_fingerprint: "0".repeat(64),
            web_listen: "127.0.0.1:8443".into(),
            username: Some("admin".into()),
            password: password.into(),
            password_hash: None,
            cert: "/etc/fusion-desk/web.crt".into(),
            key: "/etc/fusion-desk/web.key".into(),
            identity: "/var/lib/fusion-desk/web-identity.json".into(),
            web_root: "/usr/local/share/fusion-desk/web".into(),
            osagent_voice_sock: None,
            speech_audio_ws: None,
            update: Default::default(),
        }
    }

    #[test]
    fn placeholder_password_refuses_startup() {
        let error = config_with_password("change-me").validate().unwrap_err();
        assert!(error.to_string().contains("placeholder"));
    }

    #[test]
    fn real_password_passes_validation() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("file");
        std::fs::write(&file, "").unwrap();
        let root = dir.path().join("dist");
        std::fs::create_dir(&root).unwrap();
        std::fs::write(root.join("index.html"), "").unwrap();
        let mut cfg = config_with_password("test-initial");
        cfg.cert = file.clone();
        cfg.key = file.clone();
        cfg.identity = file.clone();
        cfg.web_root = root;
        cfg.validate().unwrap();
    }

    #[test]
    fn voice_socket_is_optional_but_must_be_absolute() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("file");
        std::fs::write(&file, "").unwrap();
        let root = dir.path().join("dist");
        std::fs::create_dir(&root).unwrap();
        std::fs::write(root.join("index.html"), "").unwrap();
        let mut cfg = config_with_password("test-initial");
        cfg.cert = file.clone();
        cfg.key = file.clone();
        cfg.identity = file.clone();
        cfg.web_root = root;
        assert!(
            cfg.osagent_voice_sock.is_none(),
            "voice disabled by default"
        );
        cfg.osagent_voice_sock = Some("relative/voice.sock".into());
        let error = cfg.validate().unwrap_err();
        assert!(error.to_string().contains("osagent_voice_sock"));
        cfg.osagent_voice_sock = Some("/var/fusion-osagent/voice.sock".into());
        cfg.validate().unwrap();
        // Audio endpoint: loopback ws:// only.
        cfg.speech_audio_ws = Some("ws://10.0.0.5:11465/stream/audio".into());
        let error = cfg.validate().unwrap_err();
        assert!(error.to_string().contains("speech_audio_ws"));
        cfg.speech_audio_ws = Some("ws://127.0.0.1:11465/stream/audio".into());
        cfg.validate().unwrap();
    }
}
