use std::path::PathBuf;

fn main() {
    // Prime the NSScreen display-name cache while still on the main thread.
    // The main thread later becomes a tokio reactor that never pumps the
    // dispatch main queue, so blocking hops from session threads would hang.
    #[cfg(target_os = "macos")]
    fusion_desk_host::prime_display_names();

    let mut args = std::env::args().skip(1);
    let mut config_path: Option<PathBuf> = None;
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--config" => match args.next() {
                Some(p) => config_path = Some(PathBuf::from(p)),
                None => {
                    eprintln!("error: --config requires a path argument");
                    std::process::exit(2);
                }
            },
            "--version" => {
                println!("{}", fusion_desk_host::VERSION);
                return;
            }
            "--help" | "-h" => {
                println!("fusion-desk-host — headless macOS console service");
                println!("usage: fusion-desk-host --config <host.toml>");
                println!("       fusion-desk-host --version");
                return;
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

    let cfg = match fusion_desk_host::config::Config::load(&config_path) {
        Ok(cfg) => cfg,
        Err(e) => {
            eprintln!("error: {e:#}");
            std::process::exit(1);
        }
    };

    let runtime = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .expect("can't build the tokio runtime");
    if let Err(e) = runtime.block_on(fusion_desk_host::runtime::run(cfg)) {
        eprintln!("error: {e:#}");
        std::process::exit(1);
    }
}
