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

## Fusion clipboard initial sync

`ClipSync::new_syncing_current()` (`client/src-tauri/src/clipboard.rs`) is a
variant constructor whose `last_seq` baseline is zero, so the first
clipboard tick after `enable_input` treats the pre-session host clipboard
as a change and pushes it once. `host/session.rs` uses it instead of
`ClipSync::new()`. Upstream request: sqlpxc/airhand#398. Drop this patch
if upstream ships an equivalent.

## Fusion touch input

The Mac adapter consumes three optional input events before injection.
Older hosts skip unknown events in the open input vector. Stale probes
alone cannot release a pressed key or interrupt a drag.

- `ProbeTextTarget` (11) checks a point in the mouse injector's coordinate
  system. `TextTarget` (28) returns a request ID, editability and an
  optional permission for plaintext preview. An absent flag means masked.
- `ProbeTextAreas` (12) requests up to 24 normalized field rectangles on
  the shared displays. `TextAreas` (29) contains geometry and a request
  ID only. Scans are limited to the front window, with a traversal budget,
  a single worker slot, and a cooldown independent of point checks.
- `ProbeTextFocus` (13) requests a fresh `TextTarget` for preview after
  keyboard navigation or manual opening. It cannot open the keyboard.

Only an active touch controller prefetches areas. The client consumes
a snapshot once, within 1.2 seconds of its request. An exact miss on
contact takes precedence. A quick tap can focus the IME on release before
a round trip completes. Slow matches can request focus while activation
lasts, then fall back to a hint or the toolbar. At most one post-click
check is sent. No reply repeats a click. View-only, background and
disconnected sessions cannot use the snapshot.

The preview retains up to 96 committed graphemes and the current local
composition in memory. It masks unknown and protected targets before
updating React state, clears on blur and never reads remote values or
uses the clipboard. Only the existing IME commit path sends text.
