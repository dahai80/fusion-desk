# fusion-desk deployment (macOS host)

Private remote access to an existing logged-in macOS console. All
traffic rides the private Headscale/WireGuard mesh; the relay never
gets a public port. No third-party relay, hosted client, or cloud
tunnel is involved.

## Prerequisites

- macOS host (Apple Silicon) that stays logged in to the Aqua console.
- The machine is a member of the private tailnet (Headscale).
- The controller devices reach the host over the mesh only.

## Build and package

```bash
bash scripts/build.sh          # release binaries + web UI
bash scripts/package-macos.sh  # build/fusion-desk-<version>-<rev>.tar.gz
bash tests/package.sh          # package contract
bash tests/lifecycle.sh        # install/lifecycle contract
```

## Install

Two equivalent paths:

**Double-click installer (.pkg)** — `fusion-desk-<version>-<rev>-macos.pkg`
from the release page. It installs the payload to `/opt/fusion-desk`
(admin password required), then copies a working tree into the console
user's `~/.fusion-desk` and renders user LaunchAgents. The package is
unsigned; macOS shows a warning — right-click → Open to proceed.

**Tarball (scripted)** —

```bash
bash scripts/install-local.sh build/fusion-desk-<version>-<rev>.tar.gz
```

Defaults: home `~/.fusion-desk`, launchd labels `com.fusion.desk.*`.
Both are user-level: no root, no privileged helper, no updater. Other
products on the machine (including a production CrossDesk install) are
never touched: separate service names, runtime directories, and ports.

## Configure

Copy the examples and fill them in on the host; secrets stay in these
files on disk (0700 directories, 0600 files), never in git:

```bash
cd ~/.fusion-desk
mkdir -p etc var/relay
cp share/config/relay.example.toml etc/relay.toml
cp share/config/web.example.toml etc/web.toml
cp share/config/host.example.toml etc/host.toml
```

- `etc/relay.toml` — loopback listen address, state dir, vendored
  server binary path.
- `etc/web.toml` — relay address, the relay certificate's SHA-256 hex
  fingerprint (printed by the relay at startup), HTTPS listen address
  (mesh IP or loopback, never wildcard), console password, TLS
  cert/key paths, web root. See `docs/certificate-enrollment.md`.
- `etc/host.toml` — host-side pairing and safety settings.

## Run

```bash
bash start.sh start relay web   # host is started on the console after
                                # screen-recording/input permissions
bash start.sh status
bash start.sh restart relay web
bash start.sh stop relay web
bash start.sh logs relay        # stream (Ctrl-C to exit)
```

The host service is a GUI-session LaunchAgent and is not kept alive on
purpose: a crash must not silently respawn a console capturer.

## Logs and evidence

- `~/.fusion-desk/var/logs/{relay,web,host}.log` — created 0600.
- Relay startup prints the certificate fingerprint to pin.
- Web startup refuses wildcard listens, missing passwords, unpinned
  fingerprints, and missing certificates (fail closed).

## Upgrade and rollback

`install-local.sh` copies the previous `bin/` and `share/` into
`~/.fusion-desk/versions/<old-version>/` before replacing anything.
Roll back by copying that directory's `bin/` back, or by reinstalling
an older package tarball. Configuration and identity in `etc/` and
`var/` are never modified by install.

## Known limitations

- After a reboot the host waits for an operator to start it (or grant
  TCC permissions) on the console; remote-desktop availability is not
  part of boot. Long training jobs on the machine are unaffected.
- macOS sleep suspends console capture; disable App Nap/sleep for a
  dedicated training host.
- Screen-recording and input-permission (TCC) grants must be renewed
  from the console after macOS upgrades.
