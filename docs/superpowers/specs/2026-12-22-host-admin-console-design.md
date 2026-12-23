# Host Admin Console (Local Web) Design

Status: draft — awaiting owner approval
Date: 2026-12-22

## Intent

Operators of the controlled Mac must manage fusion-desk without the command
line. Today every management action — generating the one-tap import QR code,
changing the HTTPS port or certificate, reading the session/pairing code,
starting/stopping relay/web/host — requires editing TOML and running
`start.sh`. This design adds a local web admin console, served by the existing
`fusion-desk-web` process and shipped inside the same package, so an operator
opens a browser on the controlled Mac and manages everything from a page.

## Goals

- One-tap import QR code displayed (and downloadable as PNG) from the page.
- View the live session code, pairing code, and connected controllers.
- Edit HTTPS listen port, certificate, and relay settings via the page.
- Start / stop / restart relay, web, and host services from the page.
- Zero new distributed app: the console is part of the existing web process
  and the existing `.pkg`; no second download, no separate desktop app.

## Non-goals

- No standalone desktop/tray application.
- No remote administration: the console is for the local operator only.
- No replacement of the remote-control session UI (the controller-facing
  React console stays as-is).
- No exposing or exporting the access password in any form.
- No multi-user admin roles; a single admin credential already exists.

## Anti-goals (what would make this a failure even if it works)

- The admin API reachable from a non-loopback address (would let a remote
  controller reconfigure or stop the host).
- The access password shown, logged, or downloadable anywhere in the console.
- A second installer or a separately-launched admin binary.
- Breaking the existing controller session flow or native-controller auth.

## Constraints

- Ships inside the existing `fusion-desk-web` binary and `.pkg`; no new app.
- Must not weaken existing auth: Argon2 verification, `HASH_SLOTS`, token
  entropy, session expiry/revocation, TLS, foreign-Origin rejection.
- English-only code comments, logs, errors, and event payloads.
- Frontend follows existing `web-ui` stack: React 19, TypeScript, Tailwind 4,
  shadcn-style components, `lucide-react` icons, neutral tokens, dark mode.
- Service control goes through the existing launchd user agents
  (`com.fusion.desk.{relay,web,host}`); never spawn a second instance.
- The console must keep working after the operator changes the port it is
  itself being served on (detect + guide reconnect).

## Approaches

### A. Local web admin console (CHOSEN)

Add an `/admin` front-end route to `web-ui` and a set of `/api/admin/*`
endpoints to `fusion-desk-web`, restricted to loopback sources and gated by
the existing cookie admin session.

- QR: backend computes the same `fusiondesk://connect` payload as
  `scripts/fusion-desk-qr.sh` and returns it as a PNG/SVG; the page renders it.
- Config: read/write the TOML files the services already load; surface
  validation errors from the existing `Config::load` path.
- Service control: invoke the existing launchd agents via `launchctl`
  (list/kickstart/bootout) scoped to the install's label prefix.
- Trades: a local web page, not a standalone window; needs localhost TLS
  trust (already required by the product); changing the serving port forces a
  page reconnect.

### B. Menu-bar desktop app in the same package

A `Fusion Desk.app` (Tauri) bundled with the services in one `.pkg`. Native
feel, but a new app binary to build/sign/notarize, and the owner explicitly
ruled out a separate app. Rejected on scope and packaging cost.

### C. Extend the Flutter app with a local-admin mode

One codebase, but managing the local macOS services from Flutter requires
awkward host privileges and a Mac Flutter install on the controlled machine.
Rejected.

## Design (chosen approach A)

### Listener model (decided: dual listener, no vendored changes)

Real deployments bind `fusion-desk-web` to the Headscale mesh IP
(`web_listen = "100.64.0.2:8443"`), so the process is **not** reachable on
loopback today. The admin console therefore runs on a **second, dedicated
loopback-only listener inside the same `fusion-desk-web` process**:

- `main.rs` binds a second `TcpListener` on `127.0.0.1:<admin_port>`
  (default `admin_port = 18443`, configurable) that serves **only** the admin
  router (`/admin` UI + `/api/admin/*`). It never serves `/ws` or the
  controller console, so no remote-control or native traffic can reach it.
- This second listener is built and served entirely in
  `crates/fusion-desk-web` (its own small axum `Router` + TLS accept loop).
  **No change to `vendor/airhand/web/src/http.rs` or any vendored file** —
  the source boundary is untouched, no `import-airhand.sh`/manifest churn.
- The controller-facing listener on the mesh IP is unchanged; the one-tap QR
  endpoint and the remote console keep advertising `https://<mesh-ip>:<port>`
  exactly as `scripts/fusion-desk-qr.sh` does today (the admin listener is
  never advertised in QR/import data).
- The admin listener uses a certificate valid for `localhost`. Because the
  page is opened by the local operator on the controlled Mac, a locally
  trusted localhost cert (or the existing deployment cert if it covers
  localhost) is used; the console documents the one-time trust step.
- `admin_port` and an `admin_enabled` opt-in flag live in `web.toml`
  (`[admin]` section). Default `admin_enabled = true` for the local operator
  workflow; setting it `false` disables the loopback listener entirely.

This resolves the builder's Q1/Q2/Q3: admin UI is reached at
`https://localhost:<admin_port>/admin`, the QR/reconnect endpoint stays on
the mesh IP, and no vendored code is modified.

### Install layout source of truth (decided)

The admin backend derives what it needs at startup, without new CLI flags:

- `FUSION_DESK_HOME` is derived from the `--config` path
  (`<home>/etc/web.toml` → `<home>`); the host state dir is
  `<home>/state/host`, the status socket path comes from the existing config.
- The launchd label prefix defaults to `com.fusion.desk` and is overridable
  via an optional `[admin].label_prefix` key; the test prefix used by
  `tests/lifecycle.sh` is never used unless explicitly configured.
- The LaunchAgents directory is `$HOME/Library/LaunchAgents` of the user the
  web process runs as (the launchd user agent's user).

### Backend: `/api/admin/*` on `fusion-desk-web`

New module `crates/fusion-desk-web/src/admin.rs`, served on the dedicated
loopback-only admin listener (above), behind the same auth credential store
that guards the console. Every handler enforces two gates:

1. Loopback source only: the admin listener is bound to `127.0.0.1`, so every
   connection is loopback by construction; the handler still asserts the peer
   address is `127.0.0.1`/`::1` as defense-in-depth and returns 403 otherwise.
2. A valid admin cookie session (the same credential store used for browser
   login). State-changing admin routes also require the strict same-origin
   check already used for account actions.

Endpoints:

- `GET  /api/admin/overview` — service states (relay/web/host running,
  uptime), current listen port, cert fingerprint, session code, pairing code,
  connected controllers, missing macOS permissions. Session/pairing codes are
  read from the live host status socket and host state config; the password
  is never read into any response.
- `GET  /api/admin/qr.png` — render the one-tap import payload as a PNG QR
  code (same `fusiondesk://connect?v=1&endpoint=...&code=...&cert=...` format
  and percent-encoding rules as the QR script; password never encoded).
- `GET  /api/admin/config` — current editable config (port, cert path, relay)
  with secrets redacted.
- `POST /api/admin/config` — validate and write config atomically (0700 dir /
  0600 file, `toml_edit` semantics mirroring the host config module). On
  success, report which services need a restart for the change to take
  effect. Never accepts a password field through this endpoint.
- `POST /api/admin/service` — body `{service, action}` where service ∈
  {relay, web, host} and action ∈ {start, stop, restart}. Runs the matching
  `launchctl` command against the install's label prefix, with a timeout and
  captured stderr surfaced in the response/log. **Self-restart of `web`
  (decided):** the handler returns `200 {restarting:true}` first, then
  schedules `launchctl kickstart -k gui/<uid>/<label>` asynchronously after a
  short delay (detached child) so the HTTP response flushes before the
  process is replaced. Stopping `web` from its own handler likewise responds
  first, then schedules the bootout; the client treats the subsequent
  disconnect as expected. The frontend reconnects on the (possibly new) port.
- `POST /api/admin/password` — thin loopback-gated alias over the **existing**
  credential rotation path (`Auth::change`): Argon2id hash written, never
  plaintext, and all sessions revoked. The existing `/account/password`
  endpoint and the controller console's `AccountPanel` are left untouched;
  this endpoint adds no new credential logic, only the loopback gate, so the
  controller session flow is not at risk.

### Frontend: `/admin` route in `web-ui` — macOS-native UI/UX spec

The admin console must look and feel like a native macOS System Settings
pane, not a generic web dashboard. It reuses the existing `web-ui` stack
(React 19, TypeScript, Tailwind 4, shadcn-style components, `lucide-react`,
dark mode) but applies a macOS design language on top. Target UI/UX
polish level: production-grade, indistinguishable in spirit from a bundled
Apple utility.

#### Layout: source-list sidebar + detail pane

```
┌──────────────────────────────────────────────────────────────┐
│  Fusion Desk                                    [v0.3.0]      │  toolbar (translucent)
├───────────────┬──────────────────────────────────────────────┤
│ ▸ Overview    │                                              │
│ ▸ One-Tap     │            < selected detail pane >           │
│   Import      │                                              │
│ ▸ Settings    │                                              │
│ ▸ Services    │                                              │
│ ▸ Account     │                                              │
│               │                                              │
│ ──────────    │                                              │
│ ● All systems │                                              │
│   normal      │                                              │
└───────────────┴──────────────────────────────────────────────┘
   220px sidebar        flexible, scrollable content
```

- Left source list (220px, fixed) with SF-style section rows; the active row
  uses the accent-tinted selection background. An overall health summary sits
  pinned at the bottom of the sidebar.
- Right detail pane swaps per selection; content is grouped into inset
  grouped-list cards (the macOS "inset grouped" UITableView look).
- Window min size ~760×520; the layout is single-column and collapses the
  sidebar to icons below ~640px width.

#### Design tokens (light + dark)

Neutral, low-saturation palette; no pure saturated red/green/blue. Both modes
mandatory.

| Token            | Light                 | Dark                  |
|------------------|-----------------------|-----------------------|
| Window bg        | `#F5F5F7` (zinc-50ish) | `#1E1E20`             |
| Sidebar bg       | `#EDEDEF` translucent  | `#252527` translucent |
| Grouped card bg  | `#FFFFFF`             | `#2C2C2E`             |
| Row separator    | `zinc-200/70`         | `zinc-700/50`         |
| Primary label    | `zinc-900`            | `zinc-100`            |
| Secondary label  | `zinc-500`            | `zinc-400`            |
| Accent           | `#0A84FF` systemBlue  | `#0A84FF`             |
| Success          | `#30D158` systemGreen | `#30D158`             |
| Warning          | `#FF9F0A` systemOrange| `#FF9F0A`             |
| Error            | `#FF453A` systemRed   | `#FF453A`             |

- Radius: grouped cards `rounded-xl` (12px); inline controls `rounded-lg`
  (8px); small pills `rounded-md`.
- Shadows: cards `shadow-sm` with a hairline `border border-zinc-200/70`
  (dark: `border-zinc-700/40`); floating toolbars `shadow-md shadow-zinc-900/5`.
- Typography: system font stack (`-apple-system`, SF), 13px base for row
  labels, 11px for secondary/caption, 15px semibold for pane titles.
- Sidebar/toolbar use a translucent backdrop blur (`backdrop-blur-xl` with a
  semi-opaque bg) to mimic NSVisualEffectView.

#### Components

- **Grouped list card**: inset rounded card with hairline row separators;
  each row = left label, right value/control. Used for settings and account.
- **Status pill**: dot + label; colors from the token table
  (running=success, stopped=zinc, degraded=warning, error=error).
- **Service row**: icon, service name, status pill, and a trailing
  start/stop/restart control (icon buttons with tooltips; destructive stop
  uses a confirmation popover).
- **QR card**: centered QR image on a white rounded card (always white
  behind the QR for scan reliability in dark mode), a caption with the
  endpoint + session code, and Copy Link / Download PNG buttons.
- **Key-value row**: for session code / pairing code / cert fingerprint, with
  a copy button; long values use a monospaced font and ellipsis with
  click-to-reveal. The password is never rendered in any row.
- **Inline notice**: the "restart required" banner (warning tint, icon +
  text + inline "Restart now" action).
- **Native-feel form controls**: text fields and the port field use the
  macOS bordered-input look; toggles (e.g. prevent-sleep, view-only if later
  exposed) use the macOS switch style, all built on shadcn primitives.

#### Interaction / motion

- Pane transitions: subtle 120–150ms cross-fade; no heavy animations.
- Copy actions show a transient "Copied" check that fades after 1.2s.
- All async actions (save, restart, password change) show a spinner in the
  triggering control and disable it until resolved; errors surface as an
  inline error banner with the server's message.
- Full keyboard navigation and visible focus rings (accent outline); every
  icon button has an accessible label.
- Dark mode follows the OS appearance automatically; no manual toggle needed
  (respects `prefers-color-scheme`).

#### Panes

- **Overview**: overall health card, three service status pills, session
  code, pairing code, connected controllers list, missing-permission warning
  card (with a "How to grant" link to `docs/certificate-enrollment.md` /
  TCC steps).
- **One-Tap Import**: the QR card, Copy Link, Download PNG, and a short
  "scan with the Fusion Desk controller; enter the password on the device"
  hint. Password is never shown.
- **Settings**: port, certificate path, relay address grouped cards with
  inline validation; saving shows the restart-required notice.
- **Services**: one service row per {relay, web, host} with live status and
  start/stop/restart controls.
- **Account**: change-password grouped card (current + new + confirm),
  strength hint, submit; on success all sessions are revoked and the page
  returns to login.

Accessed at `https://localhost:<admin_port>/admin` on the controlled Mac
(default admin_port `18443`). The controller-facing console on the mesh IP
listener is untouched; the admin listener serves only this admin UI and its
`/api/admin/*` endpoints.

### Service-control safety

- Service commands target only the install's own launchd labels; the test
  label prefix used by `tests/lifecycle.sh` is never touched.
- Restarting the `web` service drops the admin page's own connection; the UI
  detects the disconnect and shows a reconnect prompt with the (possibly new)
  URL.
- All management actions emit structured `tracing` logs for later diagnosis.

## What is left to the builder

- Exact field set exposed in `GET/POST /api/admin/config` (start with port,
  cert path, relay address; expand only as needed).
- QR rendering crate choice (e.g. `qrcode` + PNG encoding) — keep it offline,
  no network calls.
- Whether config writes trigger an automatic restart of the affected service
  or only surface a "restart required" action (default: surface, let the
  operator restart explicitly).
- Front-end routing mechanism (the current `web-ui` has no router library;
  add a minimal one or gate the admin view on the `/admin` path).

## Acceptance

- With the controller-facing listener bound to the mesh IP (unchanged), the
  operator opens `https://localhost:18443/admin` on the controlled Mac, logs
  in, sees a scannable QR code (advertising the mesh-IP endpoint) that imports
  into the Flutter controller (password entered manually), changes the
  controller-facing port, restarts web from the page (response returns, then
  the service restarts), and reconnects — all without touching a shell.
- The admin listener is bound to `127.0.0.1`; no admin route is served on the
  mesh-IP listener, and any non-loopback source is refused.
- No password value appears in any admin response, log line, or QR payload.
- Existing controller session flow, native-controller auth, and the full
  workspace test suite remain green.
