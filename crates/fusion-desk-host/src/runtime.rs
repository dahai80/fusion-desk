//! Host runtime: starts the vendored host engine, publishes status events on
//! a loopback-only local socket (Unix socket on macOS/Linux, named pipe on
//! Windows), holds the single-instance lock, and shuts down gracefully.

use std::sync::Arc;

use anyhow::{Context, Result};
use serde_json::json;
use tokio::sync::broadcast;

use crate::config::Config;
use crate::host::{HostCode, HostService};
use crate::status::{AppStatus, StatusHub};

/// Single-instance lock.
#[cfg(unix)]
struct InstanceLock {
    _file: std::fs::File,
}

#[cfg(unix)]
impl InstanceLock {
    fn acquire(state_dir: &std::path::Path) -> Result<Self> {
        use std::os::unix::fs::OpenOptionsExt;
        use std::os::unix::io::AsRawFd;
        let path = state_dir.join("host.lock");
        let file = std::fs::OpenOptions::new()
            .create(true)
            .write(true)
            .truncate(true)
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

#[cfg(windows)]
struct InstanceLock {
    _file: std::fs::File,
}

#[cfg(windows)]
impl InstanceLock {
    fn acquire(state_dir: &std::path::Path) -> Result<Self> {
        let path = state_dir.join("host.lock");
        let file = std::fs::OpenOptions::new()
            .create(true)
            .write(true)
            .open(&path)
            .with_context(|| format!("can't open the instance lock {}", path.display()))?;
        // On Windows, opening the file exclusively is the lock mechanism.
        // A second process trying to open the same file for write will fail
        // if the first process holds it open without FILE_SHARE_WRITE.
        // We use a simpler approach: write our PID and keep the file open.
        use std::io::Write;
        let mut file = file;
        writeln!(file, "{}", std::process::id())?;
        file.sync_all()?;
        Ok(Self { _file: file })
    }
}

/// Run the host until shutdown signal. Returns after a graceful stop.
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

    wait_for_shutdown().await?;
    crate::EXITING.store(true, std::sync::atomic::Ordering::Release);
    drop(_host);
    Ok(())
}

#[cfg(unix)]
async fn wait_for_shutdown() -> Result<()> {
    let mut term = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())
        .context("can't install the SIGTERM handler")?;
    let mut int = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::interrupt())
        .context("can't install the SIGINT handler")?;
    tokio::select! {
        _ = term.recv() => tracing::info!("SIGTERM received, shutting down"),
        _ = int.recv() => tracing::info!("SIGINT received, shutting down"),
    }
    Ok(())
}

#[cfg(windows)]
async fn wait_for_shutdown() -> Result<()> {
    tokio::signal::ctrl_c()
        .await
        .context("can't install the Ctrl+C handler")?;
    tracing::info!("Ctrl+C received, shutting down");
    Ok(())
}

/// Loopback-only status socket.
/// Unix: a Unix socket under the state directory, mode 0600.
/// Windows: a named pipe under `\\.\pipe\fusion-desk-{hash}`.
struct StatusSocket;

#[cfg(unix)]
impl StatusSocket {
    async fn serve(path: &std::path::Path, hub: StatusHub) -> Result<()> {
        let _ = std::fs::remove_file(path);
        let listener = tokio::net::UnixListener::bind(path)
            .with_context(|| format!("can't bind the status socket {}", path.display()))?;
        restrict_file(path).context("can't restrict the status socket permissions")?;
        serve_loop(listener, hub).await;
        Ok(())
    }
}

#[cfg(windows)]
impl StatusSocket {
    async fn serve(path: &std::path::Path, hub: StatusHub) -> Result<()> {
        use tokio::net::windows::named_pipe::ServerOptions;
        let pipe_name = format!(
            r"\\.\pipe\fusion-desk-{}",
            path.file_name()
                .and_then(|n| n.to_str())
                .unwrap_or("status")
        );
        let server = ServerOptions::new()
            .first_pipe_instance(true)
            .create(&pipe_name)
            .with_context(|| format!("can't create the named pipe {pipe_name}"))?;
        tracing::info!("status named pipe: {pipe_name}");
        let (tx, _keepalive) = broadcast::channel::<Arc<String>>(64);
        spawn_publisher(hub.clone(), tx.clone());
        tokio::spawn(async move {
            let mut server = server;
            loop {
                if server.connect().await.is_err() {
                    break;
                }
                let rx = tx.subscribe();
                let snapshot = events(&hub.borrow().clone());
                tokio::spawn(serve_client_windows(server, snapshot, rx));
                server = match ServerOptions::new().create(&pipe_name) {
                    Ok(s) => s,
                    Err(e) => {
                        tracing::warn!("named pipe create failed: {e}");
                        break;
                    }
                };
            }
        });
        Ok(())
    }
}

#[cfg(unix)]
async fn serve_loop(listener: tokio::net::UnixListener, hub: StatusHub) {
    let (tx, _keepalive) = broadcast::channel::<Arc<String>>(64);
    spawn_publisher(hub.clone(), tx.clone());
    tokio::spawn(async move {
        loop {
            match listener.accept().await {
                Ok((stream, _addr)) => {
                    let rx = tx.subscribe();
                    let snapshot = events(&hub.borrow().clone());
                    tokio::spawn(serve_client_unix(stream, snapshot, rx));
                }
                Err(e) => {
                    tracing::warn!("status socket accept failed: {e}");
                    break;
                }
            }
        }
    });
}

fn spawn_publisher(hub: StatusHub, tx: broadcast::Sender<Arc<String>>) {
    tokio::spawn(async move {
        let mut rx = hub.subscribe();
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
                let _ = tx.send(Arc::new(event));
            }
        }
    });
}

#[cfg(unix)]
async fn serve_client_unix(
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

#[cfg(windows)]
async fn serve_client_windows(
    mut stream: tokio::net::windows::named_pipe::NamedPipeServer,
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

#[cfg(unix)]
fn restrict_file(path: &std::path::Path) -> Result<()> {
    use std::os::unix::fs::PermissionsExt;
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?;
    Ok(())
}

/// The status event kinds derived from a snapshot.
fn events(st: &AppStatus) -> Vec<String> {
    let mut out = Vec::new();
    let host = &st.host;
    let perms = st
        .missing_permissions
        .unwrap_or(crate::status::Permissions {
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
