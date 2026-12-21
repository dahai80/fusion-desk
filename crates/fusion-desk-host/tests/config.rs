//! Configuration contract for the headless macOS host.
//!
//! Every error path must be an English, operator-actionable message; the
//! relay must be loopback-only; the state directory must exist and be
//! private (mode 0700); the status socket binds loopback only.

use std::path::Path;
use std::time::Duration;

use fusion_desk_host::config::Config;

fn write_config(dir: &Path, relay: &str, state_dir: &Path) -> std::path::PathBuf {
    let path = dir.join("host.toml");
    std::fs::write(
        &path,
        format!(
            "relay_addr = '{relay}'\nstate_dir = '{}'\n",
            state_dir.display()
        ),
    )
    .unwrap();
    path
}

#[test]
fn version_reports_fusion_desk_without_upstream_brand() {
    let v = fusion_desk_host::VERSION;
    assert!(v.starts_with("fusion-desk"), "VERSION = {v:?}");
    assert!(!v.to_lowercase().contains("airhand"));
}

#[test]
fn valid_minimal_config_loads_with_loopback_defaults() {
    let tmp = tempfile::tempdir().unwrap();
    let state = tmp.path().join("state");
    std::fs::create_dir_all(&state).unwrap();
    // 0700 so the loader accepts it
    set_mode(&state, 0o700);
    let path = write_config(tmp.path(), "127.0.0.1:14433", &state);
    let cfg = Config::load(&path).expect("minimal config must load");
    assert_eq!(cfg.relay_addr, "127.0.0.1:14433");
    // Status socket defaults to a private, loopback-only endpoint
    assert!(
        cfg.status_socket_is_loopback(),
        "status socket must be loopback-only"
    );
    assert!(
        cfg.status_permissions_strict(),
        "status socket permissions must be restrictive"
    );
}

#[test]
fn non_loopback_relay_is_rejected_with_english_error() {
    let tmp = tempfile::tempdir().unwrap();
    let state = tmp.path().join("state");
    std::fs::create_dir_all(&state).unwrap();
    set_mode(&state, 0o700);
    let path = write_config(tmp.path(), "relay.example.com:14433", &state);
    let err = Config::load(&path).expect_err("non-loopback relay must be rejected");
    let msg = format!("{err:#}");
    assert!(
        msg.contains("loopback"),
        "error must name the loopback rule: {msg}"
    );
    assert!(msg.is_ascii(), "errors must be English: {msg}");
}

#[test]
fn missing_relay_is_rejected() {
    let tmp = tempfile::tempdir().unwrap();
    let state = tmp.path().join("state");
    std::fs::create_dir_all(&state).unwrap();
    set_mode(&state, 0o700);
    let path = tmp.path().join("host.toml");
    std::fs::write(&path, format!("state_dir = '{}'\n", state.display())).unwrap();
    let err = Config::load(&path).expect_err("missing relay must be rejected");
    assert!(format!("{err:#}").contains("relay"));
}

#[test]
fn missing_state_dir_is_rejected() {
    let tmp = tempfile::tempdir().unwrap();
    let state = tmp.path().join("does-not-exist");
    let path = write_config(tmp.path(), "127.0.0.1:14433", &state);
    let err = Config::load(&path).expect_err("missing state dir must be rejected");
    let msg = format!("{err:#}");
    assert!(msg.contains("state directory"), "{msg}");
    assert!(msg.is_ascii());
}

#[test]
fn world_readable_state_dir_is_rejected() {
    let tmp = tempfile::tempdir().unwrap();
    let state = tmp.path().join("state");
    std::fs::create_dir_all(&state).unwrap();
    set_mode(&state, 0o755);
    let path = write_config(tmp.path(), "127.0.0.1:14433", &state);
    let err = Config::load(&path).expect_err("non-0700 state dir must be rejected");
    let msg = format!("{err:#}");
    assert!(
        msg.contains("0700"),
        "error must state the required mode: {msg}"
    );
}

#[test]
fn config_ignores_unknown_keys_for_forward_compat() {
    let tmp = tempfile::tempdir().unwrap();
    let state = tmp.path().join("state");
    std::fs::create_dir_all(&state).unwrap();
    set_mode(&state, 0o700);
    let path = tmp.path().join("host.toml");
    std::fs::write(
        &path,
        format!(
            "relay_addr = '127.0.0.1:14433'\nstate_dir = '{}'\nfuture_key = 'x'\n",
            state.display()
        ),
    )
    .unwrap();
    Config::load(&path).expect("unknown keys must not fail the load");
}

#[test]
fn status_socket_path_is_bounded_under_state_dir() {
    let tmp = tempfile::tempdir().unwrap();
    let state = tmp.path().join("state");
    std::fs::create_dir_all(&state).unwrap();
    set_mode(&state, 0o700);
    let path = write_config(tmp.path(), "127.0.0.1:14433", &state);
    let cfg = Config::load(&path).unwrap();
    let sock = cfg.status_socket_path();
    assert!(
        sock.starts_with(&state),
        "socket must live under the state dir: {sock:?}"
    );
    assert!(
        sock.to_string_lossy().len() < 104,
        "unix socket path must stay under sun_path: {sock:?}"
    );
}

// ── helpers ─────────────────────────────────────────────────────────────

#[cfg(unix)]
fn set_mode(path: &Path, mode: u32) {
    use std::os::unix::fs::PermissionsExt;
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(mode)).unwrap();
}

#[cfg(not(unix))]
fn set_mode(_path: &Path, _mode: u32) {}

// keep Duration import used on all platforms (socket timeouts documented below)
#[allow(dead_code)]
const TIMEOUT: Duration = Duration::from_secs(5);

#[test]
fn remote_terminal_defaults_off() {
    let cfg = fusion_desk_host::config::Settings::default();
    assert!(
        !cfg.remote_terminal,
        "remote shell must be off by default in fusion-desk"
    );
}
