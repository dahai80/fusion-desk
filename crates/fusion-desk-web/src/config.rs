//! Deployment configuration for the hardened web controller. Fails closed:
//! a missing password, a missing relay fingerprint, wildcard listeners, or
//! absent deployment certificates refuse startup instead of falling back
//! to unsafe defaults.

use std::net::SocketAddr;
use std::path::{Path, PathBuf};

use anyhow::{Context, Result};
use serde::Deserialize;

#[derive(Debug, Deserialize)]
pub struct Config {
    /// Relay address (UDP), loopback only: web and relay share the host.
    pub relay_addr: String,
    /// Relay certificate fingerprint (64 hex chars). Required: no TOFU.
    pub relay_fingerprint: String,
    /// Listener: a specific (non-wildcard) address, the mesh IP or loopback.
    pub web_listen: String,
    /// Access password. Required.
    pub password: String,
    /// Deployment TLS certificate/private key. Required, never generated.
    pub cert: PathBuf,
    pub key: PathBuf,
    /// Persistent end-to-end identity file (0600).
    pub identity: PathBuf,
    /// Console web root (the built SPA, must contain index.html).
    pub web_root: PathBuf,
}

impl Config {
    pub fn load(path: &Path) -> Result<Config> {
        let raw = std::fs::read_to_string(path)
            .with_context(|| format!("can't read the web config {}", path.display()))?;
        Self::parse(&raw).with_context(|| format!("can't parse the web config {}", path.display()))
    }

    pub fn parse(raw: &str) -> Result<Config> {
        let cfg: Config = toml::from_str(raw).context("invalid web config")?;
        cfg.validate()?;
        Ok(cfg)
    }

    fn validate(&self) -> Result<()> {
        if self.password.is_empty() {
            anyhow::bail!(
                "web password is required: set `password` in the config (an open console is not accepted)"
            );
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
        Ok(())
    }
}
