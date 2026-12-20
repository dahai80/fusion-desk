//! Host runtime: starts the vendored host engine, publishes status events on
//! a loopback-only Unix socket, holds the single-instance lock, and shuts
//! down gracefully on SIGTERM.

use std::sync::Arc;

use anyhow::{Context, Result};
use serde_json::json;
use tokio::sync::broadcast;

use crate::config::Config;
use crate::host::{HostCode, HostService};
use crate::status::{AppStatus, StatusHub};

/// Single-instance lock: an exclusive flock on a file inside the state dir.
struct InstanceLock {
    _file: std::fs::File,
}

impl InstanceLock {
    fn acquire(state_dir: &std::path::Path) -> Result<Self> {
        use std::os::unix::io::AsRawFd;
        use std::os::unix::fs::OpenOptionsExt;
        let path = state_dir.join("host.lock");
        let file = std::fs::OpenOptions::new()
            .create(true)
            .write(true)
            .mode(0o600)
            .open(&path)
            .with_context(|| format!("can't open the instance lock {}", path.display()))?;
        let rc = unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) };
        if rc != 0 {
            anyhow::bail!(
                "another fusion-desk-host instance is already running with this state directory (lock: {})",
                path.display()
            );
        }
        Ok(Self { _file: file })
    }
}

/// Run the host until SIGTERM/SIGINT. Returns after a graceful stop.
pub async fn run(cfg: Config) -> Result<()> {
    let _lock = InstanceLock::acquire(&cfg.state_dir)?;
    crate::config::init_state_dir(&cfg.state_dir)?;
    crate::config::apply_relay_override(&cfg.relay_addr, &cfg.relay_fp);

    let hub = crate::status::new_hub();
    let socket_path = cfg.status_socket_path();
    StatusSocket::serve(&socket_path, hub.clone())
        .await
        .context("can't serve the status socket")?;

    let code = HostCode::default();
    let _host = HostService::start(hub.clone(), code);

    tracing::info!("fusion-desk host started, version {}", crate::VERSION);

    let mut term =
        tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())
            .context("can't install the SIGTERM handler")?;
    let mut int =
        tokio::signal::unix::signal(tokio::signal::unix::SignalKind::interrupt())
            .context("can't install the SIGINT handler")?;
    tokio::select! {
        _ = term.recv() => tracing::info!("SIGTERM received, shutting down"),
        _ = int.recv() => tracing::info!("SIGINT received, shutting down"),
    }
    crate::EXITING.store(true, std::sync::atomic::Ordering::Release);
    // Dropping HostService aborts the engine task and releases sessions.
    drop(_host);
    Ok(())
}

/// Loopback-only status socket: a Unix socket under the state directory,
/// mode 0600; one JSON event per line, broadcast to every connected client.
struct StatusSocket;

impl StatusSocket {
    async fn serve(path: &std::path::Path, hub: StatusHub) -> Result<()> {
        let _ = std::fs::remove_file(path);
        let listener = tokio::net::UnixListener::bind(path)
            .with_context(|| format!("can't bind the status socket {}", path.display()))?;
        restrict_file(path).context("can't restrict the status socket permissions")?;

        let (tx, _keepalive) = broadcast::channel::<Arc<String>>(64);

        // Publisher: every status change becomes JSON events, deduplicated
        // against the recent window so clients don't see repeats.
        let publisher_tx = tx.clone();
        let publisher_hub = hub.clone();
        tokio::spawn(async move {
            let mut rx = publisher_hub.subscribe();
            let mut recent: Vec<String> = Vec::new();
            loop {
                if rx.changed().await.is_err() {
                    break;
                }
                let st = rx.borrow_and_update().clone();
                for event in events(&st) {
                    if recent.contains(&event) {
                        continue;
                    }
                    recent.push(event.clone());
                    if recent.len() > 32 {
                        recent.remove(0);
                    }
                    let _ = publisher_tx.send(Arc::new(event));
                }
            }
        });

        // Accept loop: one task per client, snapshot first, then broadcast.
        let accept_hub = hub;
        tokio::spawn(async move {
            loop {
                match listener.accept().await {
                    Ok((stream, _addr)) => {
                        let rx = tx.subscribe();
                        let snapshot = events(&accept_hub.borrow().clone());
                        tokio::spawn(serve_client(stream, snapshot, rx));
                    }
                    Err(e) => {
                        tracing::warn!("status socket accept failed: {e}");
                        break;
                    }
                }
            }
        });
        Ok(())
    }
}

async fn serve_client(
    mut stream: tokio::net::UnixStream,
    snapshot: Vec<String>,
    mut rx: broadcast::Receiver<Arc<String>>,
) {
    use tokio::io::AsyncWriteExt;
    for event in snapshot {
        if stream.write_all(event.as_bytes()).await.is_err()
            || stream.write_all(b"\n").await.is_err()
        {
            return;
        }
    }
    loop {
        match rx.recv().await {
            Ok(event) => {
                if stream.write_all(event.as_bytes()).await.is_err()
                    || stream.write_all(b"\n").await.is_err()
                {
                    break;
                }
            }
            Err(broadcast::error::RecvError::Lagged(_)) => continue,
            Err(_) => break,
        }
    }
}

fn restrict_file(path: &std::path::Path) -> Result<()> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?;
    }
    Ok(())
}

/// The status event kinds derived from a snapshot.
fn events(st: &AppStatus) -> Vec<String> {
    let mut out = Vec::new();
    let host = &st.host;
    // Always present: true means the permission is still missing.
    let perms = st.missing_permissions.unwrap_or(crate::status::Permissions {
        screen: false,
        input: false,
    });
    out.push(json!({
        "event": "permissions",
        "screen": perms.screen,
        "input": perms.input,
    }));
    if let Some(code) = host.code {
        out.push(json!({
            "event": "connection",
            "code": code,
            "server": &host.server,
        }));
    }
    out.push(json!({
        "event": "pairing",
        "pairing": &host.pairing,
        "pairingLocked": host.pairing_locked,
        "paired": host.paired,
    }));
    out.push(json!({
        "event": "controllers",
        "controllers": host
            .controllers
            .iter()
            .map(|c| json!({
                "id": c.session_id,
                "name": &c.peer.name,
                "safety": &c.safety,
                "viewOnly": c.view_only,
            }))
            .collect::<Vec<_>>(),
    }));
    out.push(json!({
        "event": "revision",
        "revision": crate::VERSION,
    }));
    out.into_iter().map(|v| v.to_string()).collect()
}
