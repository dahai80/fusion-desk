use std::path::PathBuf;
use std::sync::Arc;

use airhand_link::LinkConfig;
use anyhow::{Context, Result};
use axum::middleware;

use fusion_desk_web::{auth, config::Config, http, identity, security, tls};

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
                println!("fusion-desk-web — hardened private browser controller");
                println!("usage: fusion-desk-web --config <web.toml>");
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

    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| tracing_subscriber::EnvFilter::new("info")),
        )
        .with_writer(std::io::stderr)
        .init();

    let runtime = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .context("can't build the tokio runtime")?;
    runtime.block_on(run(config_path))
}

async fn run(config_path: PathBuf) -> Result<()> {
    let cfg = Config::load(&config_path)?;

    let os = format!("{} (fusion-desk web)", std::env::consts::OS);
    let link = LinkConfig::new(
        cfg.relay_addr.trim(),
        &cfg.relay_fingerprint,
        "fusion-desk web".to_string(),
        os,
    )
    .context("invalid relay_fingerprint")?;
    anyhow::ensure!(
        link.pinned(),
        "the relay fingerprint is not pinned: refusing to start (TOFU trust is not accepted)"
    );

    let tls = tls::load_or_generate(&cfg.cert, &cfg.key, &[])
        .context("can't load the TLS certificate")?;
    let identity = identity::load(Some(&cfg.identity));

    let app = Arc::new(http::App {
        link: Arc::new(link),
        auth: Some(auth::Auth::configured(&cfg, config_path.canonicalize()?)),
        identity,
    });

    // Quiet release detection: log a newer release and expose it to signed-in
    // controllers. Never downloads or restarts anything.
    let update = Arc::new(fusion_desk_web::update::UpdateMonitor::new(env!(
        "CARGO_PKG_VERSION"
    )));
    update.spawn(
        cfg.update.enabled,
        std::time::Duration::from_secs(cfg.update.interval_hours.saturating_mul(3600)),
    );

    // Browser voice lanes: same cookie-session auth as the SPA, same-origin
    // WS handshake guard inside the endpoints, fail-closed when unconfigured.
    fusion_desk_web::voice::configure(cfg.osagent_voice_sock.clone(), cfg.speech_audio_ws.clone());
    let router = fusion_desk_web::update::status_router(app.clone(), update)
        .merge(
            fusion_desk_web::voice::router()
                .layer(middleware::from_fn_with_state(app.clone(), auth::check)),
        )
        .merge(http::router(app.clone(), &cfg.web_root))
        .layer(middleware::from_fn(security::strict_headers));

    let listener = tokio::net::TcpListener::bind(&cfg.web_listen)
        .await
        .with_context(|| format!("can't listen on {}", cfg.web_listen))?;
    tracing::info!(
        "fusion-desk web listening on {} (HTTPS), relay {} (pinned)",
        cfg.web_listen,
        app.link.server
    );

    // Drop the bootstrap password before serving requests.
    drop(cfg);
    let shutdown = shutdown_signal();
    http::serve(listener, router, tls.acceptor, shutdown).await;
    tracing::info!("shutting down");
    Ok(())
}

#[cfg(unix)]
async fn shutdown_signal() {
    let mut term = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())
        .expect("can't install the SIGTERM handler");
    tokio::select! {
        _ = tokio::signal::ctrl_c() => {},
        _ = term.recv() => {},
    }
}

#[cfg(windows)]
async fn shutdown_signal() {
    tokio::signal::ctrl_c()
        .await
        .expect("can't install the Ctrl+C handler");
}
