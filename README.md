# fusion-desk


Part of the **Fusion** ecosystem: local-first AI infrastructure for Apple Silicon. Local-first remote desktop over Headscale/WireGuard: zero public ports, fail-closed security. macOS host; Web & mobile clients incl. HarmonyOS (in testing). Apache 2.0. Explore the full stack on the [dahai80 GitHub profile](https://github.com/dahai80).
<!-- readme-search-keywords -->
[![License](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](LICENSE)
[![Release](https://img.shields.io/badge/Release-v0.4.3-0f172a)](https://github.com/dahai80/fusion-desk/releases)
[![Clients](https://img.shields.io/badge/Clients-Web_%7C_Android_%7C_iOS_%7C_HarmonyOS*_-0284c7)](#platform-support)
[![Stack](https://img.shields.io/badge/Part_of-Fusion_Local_AI_Stack-10b981)](https://github.com/dahai80)

**Local-first remote desktop over Headscale/WireGuard — zero public ports, fail-closed security. Control your existing logged-in macOS desktop from a browser or a phone.**

[中文说明 (README_CN.md)](README_CN.md) · [Why fusion-desk](#why-fusion-desk) · [Platform Support](#platform-support) · [Installation](#installation) · [Security](#security-posture) · [Fusion Ecosystem](https://github.com/dahai80)

> fusion-desk is the remote control surface of the **[Fusion 100% local-first AI stack](https://github.com/dahai80)**: watch long-running local model training or coding-agent sessions from your phone in **View-only** mode, or intervene with full keyboard/mouse — without creating a virtual display, spawning an extra user session, or exposing a single public port.

## Why fusion-desk?

- **Existing logged-in desktop, zero overhead**: watches and intervenes in the physical desktop console a machine is already logged into — no second virtual display, no duplicate user session.
- **Private mesh only, zero cloud relays**: all access rides your existing Headscale/WireGuard tailnet. The relay listens strictly on loopback (`127.0.0.1`); fusion-desk opens zero public ports and uses no third-party servers.
- **Fail-closed security by default**: mandatory HTTPS, random revocable in-memory sessions, strict certificate and relay fingerprint pinning (TOFU refused), wildcard listens refused, passwords never encoded in QR links, optional lock-on-disconnect.
- **Built for AI training and CLI workflows**: instant *View-only / Remote desktop* switch, five live-switchable quality presets (Data saver to Original), and a mobile key bar with `Esc`, `Tab`, and atomic `Shift+Tab` for remote CLI permission-mode toggles.
- **Apache 2.0 licensed**: permissive and commercial-friendly. Hardened and rebranded from the MIT-licensed Airhand source base; see [`third_party/NOTICE`](third_party/NOTICE).

## What it looks like

The browser console (desktop):

![fusion-desk console home](docs/screenshots/console-home.png)

The same console on a phone (Android Chrome layout):

![fusion-desk console on mobile](docs/screenshots/console-mobile.png)

*Screenshots show the console UI. Live-session captures on Android/iOS/Windows devices are added as the real-device acceptance matrix progresses.*

## Comparison with alternatives

Each tool below is strong in its own niche. fusion-desk intentionally trades broad all-in-one features for a permissive Apache 2.0 license, strict fail-closed security over private meshes, and local-AI workflow ergonomics.

| Dimension | fusion-desk | CrossDesk | TailRemote | RustDesk |
|---|---|---|---|---|
| License | **Apache 2.0** (permissive) | AGPL-3.0 | AGPL-3.0 | AGPL-3.0 (+ paid Server Pro) |
| Network model | Private mesh only (Headscale/WireGuard); loopback-only relay; zero public ports | Public or self-hosted signaling; direct LAN mode | P2P over Tailscale/LAN (also Headscale, NetBird, ZeroTier, custom WireGuard) | Public or self-hosted `hbbs`/`hbbr` relay |
| Transport security | Mandatory HTTPS, strict cert/relay pinning (TOFU refused) | Encrypted sessions; ID + password | WireGuard transport; Tailscale HTTPS certs | E2E encryption; direct-IP mode unencrypted |
| Browser client | Built-in hardened web console | Built-in web client | Built-in (WebRTC, up to 120 fps) | Web console gated behind Server Pro |
| HarmonyOS client | First-party Flutter fork (in development) | None | None | Community port (unofficial) |
| Desktop session model | Attaches to the existing logged-in desktop | Physical desktop | Native ~0.5 MB host streams the logged-in desktop | Physical desktop, unattended, login screen |
| Focus | Local AI training supervision + remote CLI work; part of the Fusion stack | Rust cross-platform control; MCP server for AI agents | Minimal binary, 120 fps HEVC WebRTC, benchmarks-first | TeamViewer alternative, IT fleet management |
| Maturity | 0.4.x; macOS host production, Linux/Windows hosts and native clients in progress | Cross-platform releases | Shipped apps across macOS/Windows/Linux hosts and iPad/Android/desktop/Steam Deck clients | Very mature, large community |

When to choose what:

- **fusion-desk** — you want an Apache 2.0 codebase you can freely audit or embed, you refuse public relays/TOFU/wildcard listens, you watch local AI training in View-only mode over Headscale/WireGuard, or you need a path to native HarmonyOS control.
- **CrossDesk** — you want Rust-based P2P remote control with an MCP server so AI agents can drive sessions.
- **TailRemote** — you want the smallest host binary (~0.5 MB) and 120 fps HEVC streaming over Tailscale, and AGPL-3.0 is acceptable.
- **RustDesk** — you need a battle-tested TeamViewer alternative with file transfer and fleet management.

## Platform support

The table reflects exact current validation status; production claims are made only after real-hardware verification.

| Layer | macOS (Apple Silicon) | Linux (x86_64) | Windows | HarmonyOS / Android / iOS |
|---|---|---|---|---|
| Host (`fusion-desk-host`) | **Production** (0.4.x) | Experimental (compiles via musl; real-machine acceptance pending) | Experimental (compiles via mingw; real-machine acceptance pending) | — |
| Browser console (`web-ui`) | **Validated** (Chrome) | Expected (Chrome/Edge) | Expected (Chrome/Edge) | Expected (Chrome on Android, Safari on iOS, HarmonyOS browser) |
| Native app (`app/`, Flutter) | — | — | — | In active development; see [Native mobile controllers](#native-mobile-controllers-in-development) |

## Architecture

All remote traffic terminates inside your private WireGuard/Headscale mesh. The vendored relay is wrapped to bind loopback only, and strict TLS with fingerprint pinning is enforced end to end:

```mermaid
flowchart LR
  C["Browser / Native client\n(Web · Android · iOS · HarmonyOS)"] -->|"Private mesh only\n(Headscale / WireGuard)"| W["fusion-desk-web\nHTTPS · auth · cert pinning"]
  W -->|"127.0.0.1 loopback"| R["fusion-desk-relay\npinned vendored relay wrapper"]
  R --> H["fusion-desk-host\nexisting logged-in desktop"]
```

| Crate / app | Role |
|---|---|
| `fusion-desk-host` | Headless desktop console service (screen capture, input injection, pairing) |
| `fusion-desk-relay` | Loopback-only wrapper around the pinned vendored relay server |
| `fusion-desk-web` | Hardened HTTPS browser controller (auth, sessions, security headers) |
| `web-ui` | Focused fusion-desk browser console (React/Tailwind, dark mode) |
| `app/` | Shared Flutter controller with native Android/iOS video decoding (under development; not released) |

## Installation

### Option A — macOS installer (recommended)

Download `fusion-desk-<version>.pkg` from [GitHub Releases](https://github.com/dahai80/fusion-desk/releases), then clear the quarantine attribute (the package is currently unsigned) and install:

```bash
# Clear the Gatekeeper quarantine flag
xattr -d com.apple.quarantine ~/Downloads/fusion-desk-*.pkg
# then double-click, or install directly (skips the Gatekeeper prompt):
sudo installer -pkg ~/Downloads/fusion-desk-*.pkg -target /
```

Without the terminal: System Settings → Privacy & Security → "Open Anyway" after the blocked-download dialog appears.

The installer puts binaries in `/opt/fusion-desk`, copies the runtime home to `~/.fusion-desk`, and registers user LaunchAgents (`com.fusion.desk.{host,relay,web}`). Nothing auto-starts except at your next login; see *First run* below.

### Option B — macOS from source

Requires Rust (stable, aarch64) and Node/Bun for the web UI:

```bash
git clone https://github.com/dahai80/fusion-desk.git
cd fusion-desk
bash scripts/build.sh              # binaries + web UI
bash scripts/package-macos.sh      # versioned tarball
bash scripts/install-local.sh build/fusion-desk-*.tar.gz
```

### Option C — Linux (Ubuntu, x86_64) — experimental

Linux host support compiles but is **not yet validated on a real machine**; treat as experimental until the acceptance run lands.

```bash
bash scripts/build-linux.sh        # musl static binaries (needs musl toolchain)
bash scripts/package-linux.sh      # tarball with systemd user units
bash scripts/install-linux-local.sh build/fusion-desk-*-linux-x86_64.tar.gz
# one-time root step (X11 session env import), then:
sudo cp ~/.fusion-desk/share/systemd/95fusion-desk-import /etc/X11/Xsession.d/
systemctl --user enable --now fusion-desk-relay.service fusion-desk-web.service
systemctl --user start fusion-desk-host.service   # inside the X11 session
```

### Option D — Windows — experimental

Windows host support compiles (mingw cross-check) but is **not yet validated on a real machine**.

```powershell
# build on macOS/Linux cross or natively:
bash scripts/build-windows.sh
# on the Windows machine, from a plain PowerShell:
powershell -ExecutionPolicy Bypass -File packaging\windows\install.ps1 -Pkg fusion-desk-*.tar.gz
```

`install.ps1` registers logon Scheduled Tasks (`FusionDeskHost` never auto-restarts after a crash; `FusionDeskRelay`/`FusionDeskWeb` restart).

## First run

### 1. Pair the host

Copy the config examples and fill them in:

```bash
mkdir -p ~/.fusion-desk/etc
cp ~/.fusion-desk/share/config/*.example.toml ~/.fusion-desk/etc/
# edit etc/host.toml, etc/relay.toml, etc/web.toml
```

The host generates a 6-digit control code and pairing secret on first start; secrets stay in `~/.fusion-desk` and are never synced anywhere.

### 2. Start the services (macOS)

```bash
bash ~/.fusion-desk/bin/start.sh start relay web
# the host runs in your GUI session:
launchctl load ~/Library/LaunchAgents/com.fusion.desk.host.plist
launchctl start com.fusion.desk.host
```

### 3. Trust the web certificate

Enroll and trust the web TLS certificate on each controller device. See [docs/certificate-enrollment.md](docs/certificate-enrollment.md).

### 4. Connect

Open `https://<host-mesh-ip>:<web-port>` in Chrome on your phone or another computer, sign in with the username from `web.toml` (default `admin`) and the web password, enter the host's 6-digit control code, and pick a quality preset.

## Daily use

- **Observe**: open the console, pick *View only* to watch the training run without touching the session.
- **Intervene**: pick *Remote desktop* for full keyboard/mouse; the session rides the mesh, so it works from anywhere your tailnet reaches.
- **Quality presets (live-switchable)**: *Balanced* (1080p·30fps·4 Mbps) suits supervision; *HD* or *Original* when you need to read small text; *Data saver* over weak links. A resolution cap and adaptive bitrate are available; choices apply live without reconnecting.
- **Touch** — Tap to click. Pan a zoomed view with one finger and pinch to zoom. In the browser, hold until the ring appears and drag to select text. Lift and tap **Copy** or **Paste**. For a single word, hold and release, then tap **Select word**. Double-tap a zoomed view to fit it again.
- **Typing** — Tap an editable field on a Mac with Accessibility access, or use the keyboard button in the toolbar. Composing text stays local (underlined) and is sent only when confirmed; password and unconfirmed fields are masked.
- **Clipboard** — On a Mac with Accessibility access, tap an editable field to select a word or paste at the caret. The native app also selects a word on a half-second hold. Copy and Paste use the remote editor’s shortcuts. Local clipboard access requires platform permission. With browser clipboard sync off, the shortcuts use the host clipboard. Each text transfer is limited to 1 MiB of UTF-8. A compatible host acknowledges a completed write before Paste and any queued keystrokes are sent. Older hosts only confirm queueing.
- **Direct terminal**: shell into the host without a full desktop stream (disabled by default; enable in `host.toml`).
- **Session end**: closing the tab ends the session; the host can lock the screen on disconnect (`lock_on_end`).

### Web account and sessions

The sign-in form works with the browser's password manager. Remembering this device is on by default: it keeps the session for up to seven days and prefills the username for 30 days — uncheck it on a shared device. Signing out clears both cookies. The web service keeps sessions in memory, so restarting it requires another sign-in.

In **Settings → General → Web account**, choose **Change password** (15–128 characters). Saving signs out every browser immediately and leaves the host pairing code alone. See [recovery and upgrades](docs/operations.md#web-account).

## Native mobile controllers (in development)

The **browser console remains the production controller**. In parallel, a shared Flutter controller (`app/`) with native hardware video decoding is under active development for **Android**, **iOS**, and **HarmonyOS**:

- **Android (verified on a physical device)**: first frame, dual-display switching, remote input, system-IME text commit, key bar, quality presets, and cross-device clipboard sync are verified against a macOS host.
- **HarmonyOS**: built on a self-maintained Flutter fork (stock 3.22.1 + OpenHarmony SIG delta) that builds debug HAPs and passes the shared controller test suite (419/419); device-side signing and native Scan Kit QR import are verified on hardware.
- **iOS**: the simulator builds and reaches the sign-in UI.
- **Developer-focused mobile UX**: whole-gesture pinch-vs-scroll disambiguation, single-connection multi-display switching, system-IME passthrough for navigation keys, and a key bar above the keyboard (`Esc`, `Tab`, atomic `Shift+Tab`, latching Ctrl/Alt/Cmd, arrows).

Hold for half a second to select a word, then drag to extend the selection. Release and use **Copy** or **Paste** in the bottom toolbar. A tap in an editable field still opens the caret menu.

After the first picture appears, two consecutive control timeouts trigger a fresh connection. Input stays paused until a new picture arrives. The app never resends unconfirmed taps or text. With the automatic mobile default, a connection that takes at least 1.5 seconds to open or recovers from this stall starts on **Saver** (720p, 24 fps, 1.2 Mbps). A saved or manually selected quality takes precedence.

### Manual app updates

**Settings → Check for updates** on the sign-in screen runs the same check on demand. The app shows the installed version and build, then looks for a newer stable release with a matching mobile package. It never sends the gateway URL, credentials or pairing data to GitHub.

Mobile apps also check once, quietly, right after the sign-in screen settles: a newer release opens the same dialog; up-to-date installs and any failure stay silent.

- **Android** — Download the APK, open it and confirm the system prompt. Updating in place requires the same application ID and signing key.
- **iOS** — Use a configured [SideStore](https://docs.sidestore.io/docs/advanced/url-schema) to sign and install the IPA, or download it for manual signing. Device-specific personal builds are skipped.
- **HarmonyOS** — Download a matching signed HAP and use your deployment tools. A device-specific signature must include your phone. Unsigned HAPs are skipped.

If there is no compatible package, the release notes are still available. This feature first requires installing a build that includes it.

The web service also watches the same feed: after startup it reads the repository's latest release every `[update] interval_hours` (default 12), logs what it found, and answers `GET /api/server/update-status` for signed-in controllers. Set `[update] enabled = false` to turn the outbound check off; the server never downloads or replaces itself.

### One-tap QR and deep-link import

After fusion-desk is installed and running on your Mac, generate a one-tap import link and QR code:

```bash
~/.fusion-desk/bin/fusion-desk-qr
```

The helper reads the live gateway address, the current host session code, and the web TLS certificate, then prints a `fusiondesk://connect` link and an ANSI QR code (`brew install qrencode` for the QR; without it the link is still printed for manual paste). In the Flutter app, tap **Scan QR** (HarmonyOS uses the system Scan Kit over a platform channel), point the camera at the terminal, then enter your access password. **The password is never encoded in the QR or the link** — only the endpoint, session code, and certificate fingerprint travel.

> **Release gate status**: native apps are **not released for production use**. Physical-device scenario matrices, iOS hardware evidence, the HarmonyOS mitmproxy negative-pinning and deep-link gates, signed mobile releases, and the 72-hour continuous training soak remain open.
>
> Details: [docs/mobile-controller.md](docs/mobile-controller.md) · [docs/mobile-verification.md](docs/mobile-verification.md) · [docs/verification/native-release-gate.md](docs/verification/native-release-gate.md)

## Operations and rollback

- Deployment runbook: [docs/deployment.md](docs/deployment.md)
- Recovery, upgrades, rollback: [docs/operations.md](docs/operations.md)
- Certificate trust enrollment: [docs/certificate-enrollment.md](docs/certificate-enrollment.md)

Upgrades: install the new tarball over the old one — the installer keeps the previous release under `~/.fusion-desk/versions/` for instant rollback.

## Security posture

fusion-desk is built to **fail closed everywhere**:

- **Zero public exposure**: loopback-only relay; external access travels strictly over your private mesh. No public ports are opened by fusion-desk.
- **No TOFU, no wildcards**: relay fingerprint pinning is strictly enforced; wildcard interface listens and missing TLS certificates are refused at startup.
- **Hardened browser sessions**: mandatory HTTPS sign-in with random, revocable in-memory sessions. Without remembering the device, sessions expire after 30 minutes idle or 12 hours total. Account changes require a matching HTTPS Origin.
- **Zero-secret QR**: pairing secrets stay in `~/.fusion-desk` and are never synced or committed; QR import links never encode your access password.
- **Minimal attack surface**: no background dev updater, no privileged helper, no third-party relay or hosted client. Optional automatic screen lock on disconnect (`lock_on_end`).

## Feedback and ecosystem

fusion-desk is open source and actively evolving. Download it, try it on your local setup, and share feedback:

- Issues and feature requests: [github.com/dahai80/fusion-desk/issues](https://github.com/dahai80/fusion-desk/issues)
- Contact: 121743945@qq.com
- Explore the full 100% local-first AI stack: [github.com/dahai80](https://github.com/dahai80)

## License

fusion-desk is licensed under the Apache License 2.0. See [LICENSE](LICENSE).

Retained third-party source remains under its original license and notices. The Airhand source base is MIT-licensed (see [`third_party/AIRHAND-LICENSE`](third_party/AIRHAND-LICENSE) and [`third_party/NOTICE`](third_party/NOTICE)).




