//! fusion-desk host: a headless macOS console service built on the pinned
//! vendored host engine. This crate provides the crate-root context the
//! vendored `host` subtree expects (config/status/clipboard/... resolved to
//! fusion-desk shims), plus the product runtime (status socket, lifecycle).

use std::sync::atomic::AtomicBool;

pub mod config;
pub mod runtime;
pub mod status;
#[cfg(target_os = "macos")]
mod text_target;

// The vendored host subtree refers to the Tauri app's async runtime with a
// bare `use tauri::...` (an extern crate upstream). Expose this crate itself
// as `tauri` so the same paths resolve to the `async_runtime` shim below.
extern crate self as tauri;

mod awdl;
mod clipfiles;

/// Stub for the Windows service agent module. fusion-desk does not run as a
/// SYSTEM service; it runs in the logged-in user's session.
#[cfg(windows)]
pub(crate) mod winsvc {
    pub fn is_agent() -> bool {
        false
    }
    pub(crate) mod clip {
        use std::path::PathBuf;
        use std::sync::Arc;
        pub async fn provider(
            _paths: Vec<PathBuf>,
        ) -> Option<Arc<dyn airhand_link::files::Provider>> {
            None
        }
        /// No SYSTEM-agent tray process exists in fusion-desk, so there is
        /// never a tray-side clipboard reader to ask.
        pub fn copied_files() -> Option<Result<Option<Vec<PathBuf>>, arboard::Error>> {
            None
        }
    }
}

#[path = "tauri.rs"]
pub mod async_runtime;

#[path = "../../../vendor/airhand/client/src-tauri/src/clipboard.rs"]
mod clipboard;
#[path = "../../../vendor/airhand/client/src-tauri/src/sysinfo.rs"]
mod sysinfo;
#[path = "../../../vendor/airhand/client/src-tauri/src/host/mod.rs"]
pub mod host;

pub use config::VERSION;

/// Set while exiting: suppress prompts that would block a graceful shutdown.
pub static EXITING: AtomicBool = AtomicBool::new(false);

/// Vendored unit tests reference the Tauri app's `Action` enum; only the
/// privacy-settings variant is exercised there.
#[cfg(test)]
#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
#[serde(tag = "cmd", rename_all = "camelCase")]
pub enum Action {
    SetPrivacySettings {
        change: crate::host::virtual_display::settings::Change,
    },
}
