# fusion-desk

Private observation and control of an existing logged-in macOS desktop from Android, macOS, and Windows browsers.

fusion-desk watches and intervenes in the Aqua console a training Mac is already logged into — no second display, no extra user session, no public exposure. Access rides the existing Headscale/WireGuard mesh only. Built on the MIT-licensed Airhand 0.5.3 source base, hardened and rebranded; see `third_party/NOTICE`.

## Components

| Crate / app | Role |
|---|---|
| `fusion-desk-host` | Headless macOS console service (screen capture, input injection, pairing) |
| `fusion-desk-relay` | Loopback-only wrapper around the pinned vendored relay server |
| `fusion-desk-web` | Hardened HTTPS browser controller (auth, sessions, security headers) |
| `web-ui` | Focused fusion-desk browser console (React/Tailwind, dark mode) |

## Quick start

```bash
bash scripts/build.sh
bash scripts/package-macos.sh      # tarball
bash scripts/package-installer.sh  # double-click .pkg (or use the release asset)
bash scripts/install-local.sh build/fusion-desk-*.tar.gz
# copy share/config/*.example.toml to etc/, fill in, then:
bash start.sh start relay web
```

See [docs/deployment.md](docs/deployment.md) for the full runbook,
[docs/certificate-enrollment.md](docs/certificate-enrollment.md) for
controller trust, and [docs/operations.md](docs/operations.md) for
recovery, upgrades, and rollback. 中文文档见 [README_CN.md](README_CN.md).

## Security posture

- Mandatory password auth; random in-memory sessions (30 min idle /
  12 h absolute), logout, CSRF-guarded, delayed wrong-password
  attempts, constant-time comparison.
- Relay fingerprint pinning enforced; TOFU refused. Wildcard listens
  refused. Missing certificates refused. Fail closed everywhere.
- Loopback-only relay; external access only over the private mesh.
- No dev updater, no privileged helper, no third-party relay or
  hosted client. Secrets stay on the deployment host, never in git.

## Status

0.1.0: macOS (Apple Silicon) host with hardened browser controllers.
Controller browsers expected to work: Chrome/Edge on macOS and Windows,
Chrome on Android, Safari on iOS, and the HarmonyOS browser — validated
so far only on macOS Chrome; the real-device matrix and a 72-hour
real-training soak are still pending. CrossDesk stays the production
path until every acceptance gate passes and the owner approves cutover.

## License

fusion-desk is licensed under the Apache License 2.0. See [LICENSE](LICENSE).

Retained third-party source remains under its original license and notices. The Airhand source base is MIT-licensed (see `third_party/AIRHAND-LICENSE`).
