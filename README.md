# fusion-desk

Private observation and control of an existing logged-in desktop, from a browser on your phone or another computer.

fusion-desk watches and intervenes in the desktop console a machine is already logged into — no second display, no extra user session, no public exposure. Access rides an existing Headscale/WireGuard mesh only. Built on the MIT-licensed Airhand source base, hardened and rebranded; see `third_party/NOTICE`.

> 中文说明见 [README_CN.md](README_CN.md)。

## What it looks like

The browser console (desktop):

![fusion-desk console home](docs/screenshots/console-home.png)

The same console on a phone (Android Chrome layout):

![fusion-desk console on mobile](docs/screenshots/console-mobile.png)

*Screenshots show the console UI. Live-session captures on Android/iOS/Windows devices are added as the real-device acceptance matrix progresses.*

## Components

| Crate / app | Role |
|---|---|
| `fusion-desk-host` | Headless desktop console service (screen capture, input injection, pairing) |
| `fusion-desk-relay` | Loopback-only wrapper around the pinned vendored relay server |
| `fusion-desk-web` | Hardened HTTPS browser controller (auth, sessions, security headers) |
| `web-ui` | Focused fusion-desk browser console (React/Tailwind, dark mode) |
| `app/` | Shared Flutter controller with native Android/iOS video decoding (under development; not released) |

## Native mobile apps (under development)

A shared Flutter controller with native hardware video decoding is being
built for Android and iOS. For HarmonyOS, a self-maintained Flutter fork
(stock 3.22.1 + OpenHarmony SIG delta) now builds debug HAPs and runs the
shared controller test suite (407/407); device-side signing and Scan Kit scan/import verified on device, and the two-finger pinch-zoom gesture is verified on an Android physical device; mitmproxy negative gate and deep link still pending on
validation are still open. The browser console remains the production
controller. Native apps are unavailable for production use —
physical-device acceptance, signed releases, and the 72-hour soak are
still open. See `docs/mobile-controller.md`,
`docs/verification/native-release-gate.md`,
`docs/verification/harmonyos-flutter-spike.md`, and
`docs/verification/ios-android-typical-issues.md`.

### First-install import (QR and deep link)

Import links use the `fusiondesk://` scheme on both mobile platforms:
scanning the QR (camera) or opening a link from any app applies the
same one-tap import, tearing down any previous session and token first.
On HarmonyOS, where the mobile_scanner plugin has no OHOS build, QR
scanning runs through the system Scan Kit over a platform channel, with
a manual paste fallback. Strict certificate pinning is implemented
per `docs/superpowers/specs/2026-12-24-strict-cert-pinning-design.md`
(device gate still pending on real hardware).

After fusion-desk is installed and running on your Mac, generate a one-tap
import link and QR code:

```bash
~/.fusion-desk/bin/fusion-desk-qr
```

The helper reads the live gateway address, the current host session code,
and the web TLS certificate, then prints a `fusiondesk://connect` link and
an ANSI QR code (install `qrencode` via `brew install qrencode` for the QR;
without it the link is still printed for manual paste). In the Flutter app,
tap **Scan QR**, point the camera at the terminal, then enter your access
password. The password is never encoded in the QR or the link — only the
endpoint, session code, and certificate fingerprint travel. Settings can
also be edited by hand under **Settings** (gateway URL, certificate
SHA-256, default session and pairing codes).

In a development session, tap the toolbar's keyboard button to open the
system IME. Candidate text stays local; committed text is sent as remote
input. While the system keyboard is open, navigation and editing keys
(backspace, delete, escape, tab, arrows, home/end, page up/down) are
passed through to the remote host so Gboard-style IMEs cannot swallow
them. A key bar above the keyboard provides escape, tab, shift+tab,
latching Ctrl/Alt/Cmd modifiers, and arrow keys; shift+tab is sent as an
atomic chord (used for switching permission modes in a remote Claude Code
CLI). The video preserves the remote aspect ratio in the space remaining
above the keyboard. Pinch uses whole-gesture intent recognition so gradual
zooms are not turned into remote scrolling. On a host with multiple displays,
the session toolbar offers Display 1, Display 2, and so on; selecting one
replaces the single remote view through the existing host `view` command,
without opening another connection. A picture-quality sheet offers the same
presets as the browser console (saver/balanced/smooth/HD/native), a
resolution cap, and an adaptive-bitrate switch; the choice applies live to
the current session via the link settings command and resets on reconnect.
These code paths are covered by Flutter tests. On a physical Android
device the first frame, dual-display switching, remote input, system-IME
text commit, key bar, and quality presets have been verified against the
macOS host; the iOS Simulator builds and reaches the sign-in UI. The
signed Android release pipeline is in place, physical scenario matrices,
iOS device evidence, and the 72-hour soak remain open; no production
release is claimed.

## Installation

### Option A — macOS installer (recommended)

Download `fusion-desk-<version>.pkg` from
[GitHub Releases](https://github.com/dahai80/fusion-desk/releases), then:

```bash
# The pkg is unsigned (no Apple Developer ID yet), so Gatekeeper blocks
# a plain double-click. Clear the quarantine flag first:
xattr -d com.apple.quarantine ~/Downloads/fusion-desk-*.pkg
# then double-click, or install directly (skips the Gatekeeper prompt):
sudo installer -pkg fusion-desk-*.pkg -target /
```

Alternative without the terminal: System Settings → Privacy & Security →
"Open Anyway" after the blocked-download dialog appears.

The installer puts binaries in `/opt/fusion-desk`, copies the runtime
home to `~/.fusion-desk`, and registers user LaunchAgents
(`com.fusion.desk.{host,relay,web}`). Nothing auto-starts except at your
next login; see *First run* below.

### Option B — macOS from source

Requires Rust (stable, aarch64) and Node/Bun for the web UI:

```bash
git clone https://github.com/dahai80/fusion-desk.git
cd fusion-desk
bash scripts/build.sh              # binaries + web UI
bash scripts/package-macos.sh      # versioned tarball
bash scripts/install-local.sh build/fusion-desk-*.tar.gz
```

### Option C — Linux (Ubuntu, x86_64) — in progress

Linux host support compiles but is **not yet validated on a real
machine**; treat as experimental until the acceptance run lands.

```bash
bash scripts/build-linux.sh        # musl static binaries (needs musl toolchain)
bash scripts/package-linux.sh      # tarball with systemd user units
bash scripts/install-linux-local.sh build/fusion-desk-*-linux-x86_64.tar.gz
# one-time root step (X11 session env import), then:
sudo cp ~/.fusion-desk/share/systemd/95fusion-desk-import /etc/X11/Xsession.d/
systemctl --user enable --now fusion-desk-relay.service fusion-desk-web.service
systemctl --user start fusion-desk-host.service   # inside the X11 session
```

### Option D — Windows — in progress

Windows host support compiles (mingw cross-check) but is **not yet
validated on a real machine**.

```powershell
# build on macOS/Linux cross or natively:
bash scripts/build-windows.sh
# on the Windows machine, from a plain PowerShell:
powershell -ExecutionPolicy Bypass -File packaging\windows\install.ps1 -Pkg fusion-desk-*.tar.gz
```

`install.ps1` registers logon Scheduled Tasks (`FusionDeskHost` never
auto-restarts after a crash; `FusionDeskRelay`/`FusionDeskWeb` restart).

## First run

1. **Pair the host.** Copy the config examples and fill them in:

   ```bash
   mkdir -p ~/.fusion-desk/etc
   cp ~/.fusion-desk/share/config/*.example.toml ~/.fusion-desk/etc/
   # edit etc/host.toml, etc/relay.toml, etc/web.toml
   ```

   The host generates a 6-digit control code and pairing secret on first
   start; secrets stay in `~/.fusion-desk` and are never synced anywhere.

2. **Start the services** (macOS):

   ```bash
   bash ~/.fusion-desk/bin/start.sh start relay web
   # the host runs in your GUI session:
   launchctl load ~/Library/LaunchAgents/com.fusion.desk.host.plist
   launchctl start com.fusion.desk.host
   ```

3. **Trust the web certificate** on each controller device — see
   [docs/certificate-enrollment.md](docs/certificate-enrollment.md).

4. **Connect.** Open `https://<host-mesh-ip>:<web-port>` in Chrome on
   your phone or another computer, sign in with the username from
   `web.toml` (default `admin`) and the web password, enter
   the host's 6-digit control code, and pick a quality preset.

## Web account

The sign-in form works with the browser's password manager. Remembering
this device is on by default. It keeps the session for up to seven days
and prefills the username for 30 days. Clear the checkbox on a shared
device. Signing out clears both cookies. The web service keeps sessions
in memory, so restarting it requires another sign-in.

In **Settings → General → Web account**, choose **Change password**,
enter the current password and confirm a different one (15–128 characters).
Saving signs out every browser immediately and leaves the host pairing
code alone. See [recovery and upgrades](docs/operations.md#web-account).

## Daily use

- **Observe**: open the console, pick *View only* to watch the training
  run without touching the session.
- **Intervene**: pick *Remote desktop* for full keyboard/mouse; the
  session rides the mesh, so it works from anywhere your tailnet reaches.
- **Touch** — Tap to click. Slide one finger to pan a zoomed view, or
  hold until the ring appears (400 ms) and move to drag with the left
  mouse button. Pinch to zoom. Double-tap a zoomed view to fit it again.
- **Typing** — Tap an editable field on a Mac with Accessibility access.
  The touch client requests the keyboard on release using a recent field
  map or a live hit test. If the browser blocks a late request or an
  app hides its controls, use the keyboard button in the toolbar.
- **Input preview** — The line above the shortcut keys shows recent local
  input. Underlined text is still being composed. It is sent only when
  confirmed. Passwords and unconfirmed fields are masked. The line clears
  when focus leaves the keyboard. It cannot show existing remote text.
- **Quality**: *Balanced* (1080p·30fps·4 Mbps) suits supervision; *HD* or
  *Original* when you need to read small text; *Data saver* over weak
  links.
- **Terminal**: direct shell into the host without a full desktop
  session (disabled by default; enable in host config).
- **End**: closing the tab ends the session; the host can lock the
  screen on disconnect (`lock_on_end`).

## Operations

- Full runbook: [docs/deployment.md](docs/deployment.md)
- Recovery, upgrades, rollback: [docs/operations.md](docs/operations.md)
- Certificate trust: [docs/certificate-enrollment.md](docs/certificate-enrollment.md)

Upgrades: install the new tarball over the old one — the installer keeps
the previous release under `~/.fusion-desk/versions/` for rollback.

## Security posture

- Mandatory HTTPS sign-in and random, revocable sessions. Without
  remembering the device, sessions expire after 30 minutes idle or
  12 hours total. Account changes require a matching HTTPS Origin.
- Relay fingerprint pinning enforced; TOFU refused. Wildcard listens
  refused. Missing certificates refused. Fail closed everywhere.
- Loopback-only relay; external access only over the private mesh. No
  public ports are opened by fusion-desk.
- No dev updater, no privileged helper, no third-party relay or hosted
  client. Secrets stay on the deployment host, never in git.

## Status

0.1.x: macOS (Apple Silicon) host with hardened browser controllers;
Linux/Windows hosts compile but are pending real-machine acceptance.
Controller browsers expected to work: Chrome/Edge on macOS and Windows,
Chrome on Android, Safari on iOS, and the HarmonyOS browser — validated
so far only on macOS Chrome; the real-device matrix and a 72-hour
real-training soak are still pending. The owner approved the cutover
from CrossDesk to the native Flutter controller on 2026-12-24; the
72-hour soak and real-device matrix gates remain tracked as open items.

## License

fusion-desk is licensed under the Apache License 2.0. See [LICENSE](LICENSE).

Retained third-party source remains under its original license and notices. The Airhand source base is MIT-licensed (see `third_party/AIRHAND-LICENSE`).
