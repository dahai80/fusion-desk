#!/usr/bin/env bash
# Reproducible x86_64 Windows build (gnu toolchain) of the three binaries.
# Cross-builds from macOS with mingw-w64; on Windows use the same command
# with the native toolchain.
# Output: target/x86_64-pc-windows-gnu/release/{fusion-desk-host,web,relay}.exe.
set -eu
cd "$(dirname "$0")/.."

SRC="vendor/airhand/client/src-tauri/src"
[ -e "$SRC/image.rs" ] || ln -s clipboard/image.rs "$SRC/image.rs"

export CC_x86_64_pc_windows_gnu=x86_64-w64-mingw32-gcc
export AR_x86_64_pc_windows_gnu=x86_64-w64-mingw32-ar
export CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER=x86_64-w64-mingw32-gcc

echo "building rust binaries (release, x86_64-pc-windows-gnu)"
CARGO_TARGET_DIR="$PWD/target" cargo build --release --target x86_64-pc-windows-gnu \
    -p fusion-desk-host -p fusion-desk-web -p fusion-desk-relay

echo "building vendored relay server (pinned revision)"
(cd vendor/airhand && \
    CC_x86_64_pc_windows_gnu=x86_64-w64-mingw32-gcc \
    AR_x86_64_pc_windows_gnu=x86_64-w64-mingw32-ar \
    CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER=x86_64-w64-mingw32-gcc \
    CARGO_TARGET_DIR="$OLDPWD/build/airhand-target" \
    cargo build --release --target x86_64-pc-windows-gnu -p airhand-server)
cp build/airhand-target/x86_64-pc-windows-gnu/release/airhand-server.exe \
   target/x86_64-pc-windows-gnu/release/airhand-server.exe

echo "windows build complete (web UI is platform-independent: run scripts/build.sh once or reuse web-ui/dist)"
