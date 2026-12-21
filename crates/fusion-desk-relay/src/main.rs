//! fusion-desk relay: a thin, policy-enforcing wrapper around the pinned
//! vendored relay server. The vendored binary accepts any listen address;
//! this wrapper rejects every non-loopback one before a socket exists —
//! the relay never gets a public port, remote access rides the WireGuard
//! mesh. Secrets (cert, key, db) live inside the state directory.

use std::io::BufRead;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::sync::mpsc;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use anyhow::{Context, Result};
use serde::Deserialize;

#[derive(Deserialize)]
struct Config {
    listen: String,
    state_dir: PathBuf,
    server_bin: PathBuf,
}

fn check_loopback(listen: &str) -> Result<SocketAddr> {
    let addr: SocketAddr = listen
        .parse()
        .with_context(|| format!("relay listen '{listen}' is not a valid address; relay_addr must be a loopback address (the relay never gets a public port; remote access rides the WireGuard mesh)"))?;
    if !addr.ip().is_loopback() {
        anyhow::bail!(
            "relay listen '{listen}' is not a loopback address (the relay never gets a public port; remote access rides the WireGuard mesh)"
        );
    }
    Ok(addr)
}

fn load_config(path: &Path) -> Result<Config> {
    let raw = std::fs::read_to_string(path)
        .with_context(|| format!("can't read the relay config {}", path.display()))?;
    let cfg: Config = toml::from_str(&raw)
        .with_context(|| format!("can't parse the relay config {}", path.display()))?;
    Ok(cfg)
}

fn ensure_state_dir(dir: &Path) -> Result<()> {
    std::fs::create_dir_all(dir)
        .with_context(|| format!("can't create the relay state directory {}", dir.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700))?;
    }
    Ok(())
}

/// Resolves when a stop signal arrives: SIGTERM/SIGINT on Unix, Ctrl+C
/// on Windows.
#[cfg(unix)]
async fn stop_signal() {
    let mut term = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())
        .expect("can't install the SIGTERM handler");
    let mut int = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::interrupt())
        .expect("can't install the SIGINT handler");
    tokio::select! {
        _ = term.recv() => eprintln!("fusion-desk relay: SIGTERM received, stopping"),
        _ = int.recv() => eprintln!("fusion-desk relay: SIGINT received, stopping"),
    }
}

#[cfg(windows)]
async fn stop_signal() {
    tokio::signal::ctrl_c()
        .await
        .expect("can't install the Ctrl+C handler");
    eprintln!("fusion-desk relay: Ctrl+C received, stopping");
}

fn main() -> Result<()> {
    let mut args = std::env::args().skip(1);
    let mut config_path: Option<PathBuf> = None;
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--config" => {
                config_path = Some(PathBuf::from(
                    args.next().context("--config requires a path argument")?,
                ))
            }
            "--help" | "-h" => {
                println!("fusion-desk-relay — loopback-only private relay");
                println!("usage: fusion-desk-relay --config <relay.toml>");
                return Ok(());
            }
            "--version" | "-V" => {
                println!("fusion-desk/{}", env!("CARGO_PKG_VERSION"));
                return Ok(());
            }
            other => {
                eprintln!("error: unknown argument '{other}' (expected --config <path>)");
                std::process::exit(2);
            }
        }
    }
    let Some(config_path) = config_path else {
        eprintln!("error: --config <path> is required");
        std::process::exit(2);
    };

    let cfg = load_config(&config_path)?;
    let listen = check_loopback(&cfg.listen)?;
    if !cfg.server_bin.is_file() {
        anyhow::bail!(
            "relay server binary not found at {} (build the vendored relay first)",
            cfg.server_bin.display()
        );
    }
    ensure_state_dir(&cfg.state_dir)?;
    run(cfg, listen)
}

fn run(cfg: Config, listen: SocketAddr) -> Result<()> {
    let state = cfg.state_dir.clone();
    let child = Arc::new(Mutex::new(
        std::process::Command::new(&cfg.server_bin)
            .env("AIRHAND_LISTEN", listen.to_string())
            .env("AIRHAND_CERT", state.join("cert.pem"))
            .env("AIRHAND_KEY", state.join("key.pem"))
            .env("AIRHAND_DB", state.join("relay.db"))
            // The vendored server logs to stdout (tracing default); both
            // streams are piped and forwarded.
            .stdout(std::process::Stdio::piped())
            .stderr(std::process::Stdio::piped())
            .spawn()
            .with_context(|| {
                format!("can't start the relay server {}", cfg.server_bin.display())
            })?,
    ));

    eprintln!("fusion-desk relay policy: loopback-only listen at {listen}");

    // Forward the child's log verbatim; announce readiness in the product's
    // own words when the vendored server reports it is up.
    let stdout = child
        .lock()
        .unwrap()
        .stdout
        .take()
        .context("relay server has no stdout")?;
    let stderr = child
        .lock()
        .unwrap()
        .stderr
        .take()
        .context("relay server has no stderr")?;
    let forward = std::thread::spawn(move || {
        let announce = |line: &str| {
            if line.contains("started on udp://") {
                eprintln!("fusion-desk relay listening on {listen}");
            }
            eprintln!("{line}");
        };
        let err = std::thread::spawn(move || {
            let reader = std::io::BufReader::new(stderr);
            for line in reader.lines() {
                match line {
                    Ok(line) => eprintln!("{line}"),
                    Err(_) => break,
                }
            }
        });
        let reader = std::io::BufReader::new(stdout);
        for line in reader.lines() {
            match line {
                Ok(line) => announce(&line),
                Err(_) => break,
            }
        }
        let _ = err.join();
    });

    // Watcher: reports how the child ended (exit status or wait error).
    let (status_tx, status_rx) = mpsc::channel();
    let watcher_child = Arc::clone(&child);
    let watcher = std::thread::spawn(move || {
        loop {
            let mut child = watcher_child.lock().unwrap();
            match child.try_wait() {
                Ok(Some(status)) => {
                    let _ = status_tx.send(Ok(status));
                    break;
                }
                Ok(None) => {
                    drop(child);
                    std::thread::sleep(Duration::from_millis(100));
                }
                Err(e) => {
                    let _ = status_tx.send(Err(e));
                    break;
                }
            }
        }
    });

    // Signals: stop the child on SIGTERM/SIGINT. The child exiting on its
    // own ends the wait the same way.
    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()?;
    let signal_child = Arc::clone(&child);
    let final_status = runtime.block_on(async move {
        let mut final_status: Option<Result<std::process::ExitStatus, std::io::Error>> = None;
        tokio::select! {
            _ = stop_signal() => {
                let _ = signal_child.lock().unwrap().kill();
            }
            _ = async {
                loop {
                    match status_rx.try_recv() {
                        Ok(status) => {
                            final_status = Some(status);
                            break;
                        }
                        Err(mpsc::TryRecvError::Empty) => {
                            tokio::time::sleep(Duration::from_millis(100)).await;
                        }
                        Err(mpsc::TryRecvError::Disconnected) => break,
                    }
                }
            } => {}
        }
        final_status
    });

    let _ = forward.join();
    let _ = watcher.join();

    match final_status {
        Some(Ok(status)) if status.success() => Ok(()),
        Some(Ok(status)) => anyhow::bail!("relay server exited with {status}"),
        Some(Err(e)) => Err(e).context("relay server wait failed"),
        None => Ok(()),
    }
}
