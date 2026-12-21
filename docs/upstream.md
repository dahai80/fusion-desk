# Airhand Upstream Boundary

fusion-desk uses one vendored Airhand source revision for the macOS host, private relay, protocol/link libraries, and browser controller. The source revision is recorded in `upstream.env`; file integrity is recorded in `third_party/airhand-files.sha256`.

## Why vendored

Airhand uses separate root, desktop-client, and web Cargo workspaces. The host library also carries desktop application configuration/status dependencies. External path patches across those roots would be harder to reproduce and audit than one source snapshot with explicit Fusion changes. fusion-desk does not maintain a second submodule or path-dependency pattern.

## Fusion web account

The web HTTP wrapper restricts login-page resources and caching. The
WebSocket upgrade observes the lifetime of the authenticated session.
General settings accepts the product account panel, and the title bar
uses the login form's inline monitor mark so packaged builds need no
upstream `icon.svg`. The login page, account API and credential handling
live in `crates/fusion-desk-web` and `web-ui`.

## Import rules

- Import only with `scripts/import-airhand.sh` from the exact reviewed commit and a clean source checkout.
- Never run upstream scripts during import.
- Native mobile applications, hosted release automation, credentials, and Git metadata are excluded.
- Retain upstream MIT license and source notices. Fusion-owned changes are Apache-2.0 unless a file retains its upstream notice.
- Record every later in-tree upstream modification and, for a general defect, open an upstream English issue.
- Build host, web, and relay from the same revision. Updating one component alone is forbidden.

Run `bash scripts/check-source-boundary.sh` before builds and releases.

## Fusion touch input

The client focus hooks and session view separate touch control from IME
focus. The desktop host consumes the optional `ProbeTextTarget` input
event (11) without injecting it. The Mac adapter uses the same coordinates
as the mouse injector and replies with `TextTarget` (28) over the existing
control lane. Older hosts skip the probe in the open input vector. The
reply contains the request ID and a boolean only. The host, link queue,
controller and TypeScript event types are tracked in the vendor manifest.

The touch toolbar provides a direct keyboard action independent of host
detection. The IME can regain focus in the same gesture if the OS hid
the keyboard while leaving the field active. After an inconclusive tap,
the web UI sends at most one additional read-only probe at the same
point. Late replies only offer a button and never move focus or replay
the click.
