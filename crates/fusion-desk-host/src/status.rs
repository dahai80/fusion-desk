//! fusion-desk host status hub. Trimmed adaptation of the vendored status
//! module: only what the host engine reads and writes, no console/tray/UI
//! state. The runtime broadcasts these values as JSON events on the local
//! status socket (see `crate::runtime`).

use std::sync::Arc;

use airhand_link::ServerState;
use airhand_link::host::terminal::LocalTerm;
use airhand_proto::signal::Peer;
use serde::{Deserialize, Serialize};
use tokio::sync::watch;

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct AppStatus {
    /// The host engine is running (always true while fusion-desk-host lives)
    pub console: bool,
    /// The shared console (host side)
    pub host: HostStatus,
    /// macOS permissions not granted yet
    pub missing_permissions: Option<Permissions>,
}

/// Host state. Field set matches what the vendored host engine writes; JSON
/// is camelCase for the status socket consumers.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct HostStatus {
    pub server: ServerState,
    /// Control code (valid while connected)
    pub code: Option<u32>,
    /// Controllers currently connected
    pub controllers: Vec<Controller>,
    /// 6-digit pairing code (`None`: not known yet)
    #[serde(default)]
    pub pairing: Option<String>,
    /// Pairing is locked after repeated wrong pairing codes
    #[serde(default)]
    pub pairing_locked: bool,
    /// Number of paired controllers
    #[serde(default)]
    pub paired: usize,
    #[serde(default)]
    pub lock_on_end: Option<bool>,
    /// macOS: prevent automatic sleeping while hosting
    #[serde(default)]
    pub prevent_sleep: Option<bool>,
    #[serde(default)]
    pub remote_terminal: Option<bool>,
    #[serde(default)]
    pub view_only: Option<bool>,
    /// Windows only: USB keyboard/mouse control
    #[serde(default)]
    pub usb_keyboard_mouse: Option<bool>,
    /// Windows only: GPU preference for the virtual display
    #[serde(default)]
    pub virtual_display_gpu: Option<String>,
    /// Local terminals still running
    #[serde(default)]
    pub terminals: Vec<LocalTerm>,
    /// macOS/Windows: privacy (privacy-screen) settings
    #[serde(default)]
    pub privacy_settings: Option<PrivacySettings>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct Permissions {
    /// Missing "Screen & System Audio Recording"
    pub screen: bool,
    /// Missing "Accessibility"
    pub input: bool,
}

#[derive(Debug, Default, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PrivacySettings {
    #[serde(default)]
    pub policy: Option<crate::config::PrivacyPolicy>,
    /// `None`: this system cannot choose a privacy screen saver
    pub saver: Option<bool>,
    #[serde(default, rename = "saverUsb")]
    pub saver_usb: Option<bool>,
    pub image: bool,
    /// Bumped on every privacy-settings change
    #[serde(default)]
    pub revision: u32,
    /// Last save failed
    #[serde(default)]
    pub failed: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Controller {
    pub session_id: u64,
    pub peer: Peer,
    /// Present after the end-to-end handshake: the safety code
    #[serde(default)]
    pub safety: Option<String>,
    #[serde(default)]
    pub terminal: bool,
    #[serde(default)]
    pub application: bool,
    #[serde(default)]
    pub extension: bool,
    #[serde(default)]
    pub view_only: bool,
}

pub type StatusHub = Arc<watch::Sender<AppStatus>>;

pub fn new_hub() -> StatusHub {
    Arc::new(watch::Sender::new(AppStatus::default()))
}

impl Default for HostStatus {
    fn default() -> Self {
        Self {
            server: ServerState::Connecting,
            code: None,
            controllers: Vec::new(),
            pairing: None,
            pairing_locked: false,
            paired: 0,
            lock_on_end: None,
            prevent_sleep: None,
            remote_terminal: None,
            view_only: None,
            usb_keyboard_mouse: None,
            virtual_display_gpu: None,
            terminals: Vec::new(),
            privacy_settings: None,
        }
    }
}
