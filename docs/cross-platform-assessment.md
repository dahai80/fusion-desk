# Cross-platform host assessment (Ubuntu + Windows)

Date: 2026-12-20. Recon on the fusion-desk tree (host crate + vendored
Airhand host sources). Goal: same private-mesh product, Ubuntu and
Windows controlled hosts alongside the macOS host.

## What the vendored upstream already provides

The vendored host modules are genuinely cross-platform:
- Capture: `capture/dxgi.rs` (Windows), `capture/x11.rs` + `wayland.rs` +
  `wlr.rs` (Linux), `capture/sck.rs` (macOS).
- Input injection: `input/windows.rs`, `input/linux.rs` (uinput/evdev),
  `input/wayland.rs`, `input/x11.rs`, `input/macos.rs`.
- Encoders: `encoder/mf.rs` (Media Foundation), `encoder/linux.rs`,
  `encoder/software.rs` (OpenH264 fallback), `encoder/vt.rs` (VideoToolbox).
- `clipboard.rs` has cfg branches for windows/linux/macos; `sysinfo.rs`
  likewise. `host/mod.rs` and `host/session.rs` carry ~35 cfg(windows)
  sites and zero hard macOS-only dependencies at the top level.

So capture/encode/input does NOT need to be written — it needs to be
mounted, built, and hardened, mirroring the macOS extraction pattern.

## What fusion-desk owns and must port

1. **Host crate Cargo manifest** — currently unconditional macOS
   dependencies (16 objc2-* crates). Must move to
   `[target.'cfg(target_os = "macos")'.dependencies]` and add the
   vendored Windows sections (`windows` 0.62 with Graphics_Capture etc.,
   `winreg`, `windows-core`) and Linux sections (Wayland/pipewire stack,
   `pkg-config`, optional FUSE for clipfiles). Small, mechanical.
2. **build.rs** — currently compiles only Objective-C sources. Windows
   needs no C compilation for DXGI/MF (pure `windows` crate bindings);
   Linux may need pipewire/wayland system libs discovered via
   pkg-config. Small.
3. **config.rs hardening** — state-dir permission checks are `#[cfg(unix)]`
   (works on Linux as-is). Windows needs ACL-based equivalents or an
   explicit documented deviation (owner-only profile dir). Status socket
   is a Unix domain socket: fine on Linux; Windows needs a loopback TCP
   port with the same 0600-equivalent protection or named pipe. Medium.
4. **runtime.rs / main.rs** — mostly portable (tokio). Signal handling
   `#[cfg(unix)]` exists; Windows service stop must map to the same
   graceful shutdown. Medium.
5. **Lifecycle** — the biggest NEW work:
   - Ubuntu: systemd user service units (or system service + PAM session
     for the console), replacing launchd plists; install script variant.
   - Windows: a user-session tray-less agent started via Task Scheduler
     at logon (capturing the interactive console requires running in the
     user's session, not Session 0). Vendored `winsvc/user.rs` shows the
     upstream pattern for reaching the logged-in user.
6. **Installers** — .deb (or tarball + systemd units) for Ubuntu, .msi
   or zip+script for Windows. pkgbuild equivalent: dpkg-deb (easy),
   WiX/MSI (medium; zip + scheduled-task script is cheaper).
7. **Verification** — CI cross-compilation gates plus real-device
   sessions. Linux capture paths (X11 vs Wayland) behave differently;
   Wayland needs the portal permission flow. Windows needs a real
   Windows machine for end-to-end proof — no substitute.

## Risks

- Vendored `virtual_display` on Windows uses a driver (winreg settings);
  it stays disabled per the scope patch — verify the macOS-only patch
  does not accidentally enable it on other platforms (patch is
  `cfg(target_os = "macos")`-gated, so other platforms keep upstream
  behavior: `available()` on Windows still calls `device::usable()`.
  Must extend the scope patch to all platforms).
- Wayland capture on Ubuntu 24.04 defaults to Wayland; the X11 path is
  the safer first target (X11 session or XWayland fallback documented).
- Windows capture of the secure desktop / lock screen is out of scope,
  same as macOS loginwindow.

## Effort estimate

| Workstream | Ubuntu | Windows |
|---|---|---|
| Manifest/build port | 0.5 d | 0.5 d |
| Config/status hardening port | 0.5 d | 1.5 d (ACL + pipe) |
| Lifecycle (systemd / Task Scheduler) | 1 d | 2 d |
| Installers (.deb / zip+script) | 0.5 d | 0.5 d |
| Build + unit tests green | 0.5 d | 0.5 d |
| Real-device E2E + hardening fixes | 1–2 d | 2–3 d |
| **Total** | **4–5 d** | **7–8 d** |

Sequencing: Ubuntu first (shares Unix config/status/permissions code
with macOS), Windows second. Real-device E2E needs an Ubuntu machine
(or VM with an X11 desktop) and a Windows machine on the mesh.
