fn main() {
    // Compile the vendored host's platform-specific C/ObjC sources.
    // Paths are relative to this crate; the sources stay byte-pinned
    // in the vendor tree (no copies).
    let vendor = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../vendor/airhand/client/src-tauri");
    let vendor = vendor
        .canonicalize()
        .expect("vendored airhand source tree must exist");
    let host = vendor.join("src/host");

    match std::env::var("CARGO_CFG_TARGET_OS").as_deref() {
        Ok("macos") => {
            println!("cargo:rerun-if-changed=src/text_target.c");
            cc::Build::new().file("src/text_target.c").compile("text_target");
            println!("cargo:rustc-link-lib=framework=ApplicationServices");
            let output = host.join("audio/output.c");
            println!("cargo:rerun-if-changed={}", output.display());
            cc::Build::new().file(&output).compile("airhand_output");
            println!(
                "cargo:rerun-if-changed={}",
                host.join("mic/pcm.h").display()
            );
            println!(
                "cargo:rerun-if-changed={}",
                host.join("mic/tap.m").display()
            );
            cc::Build::new()
                .std("gnu11")
                .flag("-fobjc-arc")
                .flag("-fblocks")
                .file(host.join("mic/tap.m"))
                .compile("airhand_mic");
            let vd = host.join("virtual_display/mac.m");
            println!("cargo:rerun-if-changed={}", vd.display());
            cc::Build::new()
                .std("gnu11")
                .flag("-fobjc-arc")
                .flag("-fblocks")
                .file(&vd)
                .compile("airhand_vd");
            let curtain = host.join("virtual_display/curtain.m");
            let annotation = host.join("annotation/macos.m");
            println!("cargo:rerun-if-changed={}", curtain.display());
            println!("cargo:rerun-if-changed={}", annotation.display());
            cc::Build::new()
                .std("gnu11")
                .flag("-fobjc-arc")
                .flag("-fblocks")
                .file(&curtain)
                .file(&annotation)
                .compile("airhand_curtain");
            for framework in [
                "AppKit",
                "AVFAudio",
                "CoreAudio",
                "CoreGraphics",
                "CoreMedia",
                "CoreVideo",
                "Foundation",
                "Metal",
                "MetalPerformanceShaders",
                "QuartzCore",
                "VideoToolbox",
            ] {
                println!("cargo:rustc-link-lib=framework={framework}");
            }
        }
        Ok("linux") => {
            // audio/output.c is macOS CoreAudio-only; Linux audio uses
            // pure-Rust crates (libpulse-binding, GStreamer).
        }
        Ok("windows") => {
            // audio/output.c is macOS CoreAudio-only; Windows audio uses
            // pure-Rust crates via the `windows` crate.
        }
        other => panic!("fusion-desk-host: unsupported target OS {other:?}"),
    }
}
