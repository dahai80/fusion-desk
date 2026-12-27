# fusion-desk Native Controller — iOS-Style GUI Design

Status: draft for approval
Date: 2026-12-22
Scope: the shared Flutter controller UI (`app/lib/src/ui`), one design for
iOS first, carried unchanged to Android and (later) HarmonyOS. The remote
video surface and input engine are untouched; this redesigns the shell
around them.

## Intent and why

The controller's UI is currently a thin Material shell (indigo accent,
slate surfaces) that grew task by task. It works but reads generic. The
owner wants a complete, coherent iOS-style GUI: settings for server,
certificate, and keys live in the UI (no build-time constants), and the
whole flow should feel native on an iPhone.

Goals

- One visual system, iOS design language, implemented as a Fusion theme
  layer — not a `CupertinoApp` rewrite. Same widgets stay portable to
  Android/HarmonyOS by re-skinning, not re-architecting.
- Every deployment parameter (endpoint, certificate fingerprint, pairing
  code default, password) is user-configurable in-app and persisted in
  the Keystore-backed secure store. No baked-in hosts.
- First install is one scan: a QR code printed on the controlled Mac
  fills in server, session code and certificate fingerprint. Password
  is always typed by hand, never encoded.
- Session-first layout: video is the page; controls float.

Non-goals

- Replacing the video texture path or vendored input handling.
- Adaptive/responsive tablet layouts (later, after phone acceptance).
- A settings subtree beyond the deployment parameters the protocol needs.

## Design tokens

| Token | Light | Dark |
|---|---|---|
| background | `#F2F2F7` (systemGroupedBackground) | `#000000` |
| card surface | `#FFFFFF` | `#1C1C1E` |
| separator | `rgba(60,60,67,0.12)` | `rgba(84,84,88,0.65)` |
| accent | `#0A84FF` (systemBlue) | `#0A84FF` |
| destructive | `#FF3B30` | `#FF453A` |
| success | `#34C759` | `#30D158` |
| warning | `#FF9500` | `#FF9F0A` |
| label | `#000000` | `#FFFFFF` |
| secondary label | `rgba(60,60,67,0.6)` | `rgba(235,235,245,0.6)` |

Typography (SF-style scale; platform font stack, SF Pro on iOS)

- Large title 34/700; title2 22/700; headline 17/600; body 17/400;
  footnote 13/400; caption 12/400. Tabular figures for statistics.

Shape and depth

- Cards: 10 pt continuous-feel corners (`BorderRadius.circular(10)`),
  flat (elevation 0), separated by hairline separators inside grouped
  lists; no drop shadows except floating controls.
- Floating controls over video: 20 pt corner radius, 0.5 pt hairline
  border, `rgba(28,28,30,0.72)` translucent fill (dark) /
  `rgba(255,255,255,0.85)` (light) — materials, not shadows.
- Row height 44 pt minimum; grouped-list inset margin 16 pt.

Motion

- 250 ms ease-in-out page pushes; 150 ms control-state fades. No
  springy overlays. Connection-state banner changes crossfade.

Dark mode: both palettes ship; system setting decides; video area always
black.

## Components inventory (replaces current shell)

- `GroupedCard` — inset grouped list card (replaces `InfoCard`), title
  in footnote caps above, optional footer text below.
- `SettingsRow` — 44 pt row: leading label, trailing value/stepper/chevron;
  optional icon tile 29×29 pt rounded 6 pt.
- `FieldRow` — inline text field inside a row (replaces `LabeledField`
  inside cards), placeholder as secondary label.
- `StatusPill` — compact state capsule (replaces full-width
  `StatusBanner` for transient states; banner kept for errors).
- `PrimaryButton` — filled accent, 50 pt height, 12 pt radius (replaces
  `FilledButton` styling).
- `GlassButton` — translucent floating button over video (fullscreen
  exit, keyboard toggle, menu).
- `StatRow` — tabular-figure key/value row for diagnostics.
- Reused unchanged: `StatusBanner` (error variant only), session view
  internals, video texture widget.

## Screens

### 1. Connect (home) — large-title list

```
┌──────────────────────────────┐
│ Connect              ⚙︎      │  large title 34, gear opens Settings
│                              │
│ ┌─ SERVER ─────────────────┐ │
│ │ Gateway   100.64.0.2:8443│ │  SettingsRow, tap → edit field
│ │ Trust     SHA-256 ✓ 0A…34│ │  green check when pinned+verified
│ └──────────────────────────┘ │
│ ┌─ SESSION ────────────────┐ │
│ │ Password   ••••••••      │ │  FieldRow, secure entry
│ │ Code       [______]      │ │  6-digit, digit-keyboard
│ │ Pairing    optional      │ │  only shown when host requires it
│ │ [ Connect ]              │ │  PrimaryButton, 50 pt
│ └──────────────────────────┘ │
│ ┌──────────────────────────┐ │
│ │ ● Connected to host 342… │ │  StatusPill / state history
│ └──────────────────────────┘ │
└──────────────────────────────┘
```

- Values load from secure store on open; empty state shows placeholder
  rows with "Not configured" secondary labels and Connect disabled.
- First-install shortcut: a **Scan QR** row above SERVER opens the
  camera scanner (below). A **Paste import link** row accepts the same
  payload from the clipboard.
- Connect disabled until gateway + password + code present. Inline
  validation: endpoint must parse as https URL (http allowed for
  loopback only), fingerprint 64 hex or empty.
- Error banner appears inline above the button on auth/host-key errors,
  host-key-changed shows destructive banner + Recover action (existing
  logout flow).

### 2. Settings — pushed page, grouped list

```
┌──────────────────────────────┐
│ ‹ Connect   Settings         │
│ ┌─ SERVER ─────────────────┐ │
│ │ Gateway URL     [field]  │ │
│ │ Certificate SHA-256 [..] │ │
│ │   Verify fingerprint     │ │  PrimaryButton, shows computed SHA
│ └──────────────────────────┘ │
│ ┌─ SESSION ────────────────┐ │
│ │ Default code    [field]  │ │
│ │ Default pairing [field]  │ │
│ └──────────────────────────┘ │
│ ┌──────────────────────────┐ │
│ │ Reset stored identity    │ │  destructive row, confirm sheet
│ └──────────────────────────┘ │
│         Saved ✓ (toast)      │
└──────────────────────────────┘
```

- Persisted keys: `settings.endpoint`, `settings.web_cert_sha256`,
  `settings.default_code`, `settings.default_pairing` in
  `MethodSecureStore`.
- Certificate verification computes the SHA-256 of the leaf the server
  presents and stores it; from then on every connection pins it (the
  `_PinnedOverrides` path, now fed from the store instead of a
  build-time define).
- Build-time `FUSION_DESK_WEB` remains the initial default only when no
  stored endpoint exists.

### 2b. One-tap import (QR / link) — first-install flow

The host side gains a console command that prints a QR code plus the
same payload as a copyable link:

```bash
fusion-desk-qr        # new helper on the controlled Mac
```

It reads `~/.fusion-desk/etc/web.toml` (listen address, TLS cert) and
`~/.fusion-desk/etc/host.toml` (current session code) and emits:

```
fusiondesk://connect?v=1&endpoint=https://100.64.0.2:8443
    &code=342666&cert=<64-hex-sha256>
```

- **Password is never in the QR/link.** After import the user still
  types it on the Connect page (stored in Keystore afterwards).
- QR content is exactly the link text (URI, no binary wrapper), so any
  camera app can also read it.
- Payload rules: `v=1` required (unknown versions rejected with a
  clear message); `endpoint` must be https (http allowed for loopback
  only); `code` 1–10 digits; `cert` exactly 64 lowercase hex chars.
  A malformed or tampered payload shows an error banner and stores
  nothing.
- Scanner page: full-screen camera viewfinder, accent-corner reticle,
  Cancel in the navigation bar, "Enter manually instead" footer that
  returns to the Connect page. Camera permission is requested on first
  open with a purpose string ("Scan the code shown on your Mac to fill
  in server, session code and certificate").
- On a successful scan the fields are validated, saved to the secure
  store, and the app returns to Connect with everything filled in and
  the password field focused. A short toast: "Imported — enter your
  password to connect".
- Paste-import uses the same validator and the same result path; the
  clipboard is not read in the background (only on explicit tap).
- Pairing code is deliberately **not** part of the payload: it is
  short-lived and only needed when the host demands pairing; it stays
  a manual field.
- Regenerating: running `fusion-desk-qr` again always reflects the
  current host.toml code and the certificate on disk, so re-scanning
  after a cert rotation re-pins automatically (old pin is replaced
  only after the new payload validates).

### 3. Session — video-first, floating chrome

```
┌──────────────────────────────┐
│                              │
│         VIDEO SURFACE        │  black, letterboxed, aspect-fit
│                              │
│        [  25 fps ▸ 4.1 Mb ]  │  stats micro-pill, fades after 3 s
│                              │
│   [⌨︎]                [⛶]    │  GlassButtons bottom corners
└──────────────────────────────┘
```

- Tap video toggles chrome visibility (auto-hide after 3 s idle).
- Keyboard GlassButton toggles the key bar (current behavior kept,
  restyled); Minimize/exit GlassButton top-right during fullscreen.
- Disconnect/back via navigation bar; system back gesture works.

### 4. Diagnostics — grouped stats

```
┌──────────────────────────────┐
│ ‹ Session    Diagnostics     │
│ ┌─ DECODER ────────────────┐ │
│ │ Status        hardware   │ │  StatRow rows, tabular figures
│ │ Decoder       OMX.qcom   │ │
│ │ Submitted     1 204      │ │
│ │ Dropped       3          │ │
│ └──────────────────────────┘ │
│ ┌─ TRANSPORT ──────────────┐ │
│ │ Queued frames 0 / 0 B    │ │
│ │ RTT           12 ms      │ │
│ └──────────────────────────┘ │
└──────────────────────────────┘
```

Same data as today (`readStatistics`, coordinator diagnostics),
re-skinned; sanitized counters only, unchanged contract.

## States and accessibility

- Every screen has empty (unconfigured), loading (progress in row
  trailing), error (destructive banner + retry), and normal states.
- Minimum 44 pt hit targets; dynamic type: layout holds to 1.3×
  (fields wrap, buttons keep height); VoiceOver labels on all controls
  (existing semantics keys preserved and extended to new rows).
- Haptics: light impact on connect/disconnect success, warning on
  host-key change. No sound.

## Implementation approach

1. Tokens: new `fusionTheme` (light/dark) + `FusionColors` constants —
   pure theme swap, all pages pick it up.
2. Components: `components.dart` gains the eight components above;
   existing call sites migrate in the same pass (mechanical).
3. Settings: new `settings_page.dart` + secure-store keys; connect page
   reads stored config; pinning moves from build define to store value.
4. Import: payload parser + validator (pure Dart, unit-tested), QR
   scanner page (`mobile_scanner`), paste-import, and the macOS-side
   `fusion-desk-qr` helper (shell script using `qrencode` when present,
   always printing the plain link as fallback).
5. Session/diagnostics re-skins float over existing logic.
6. Tests: widget tests updated for new keys (existing key names kept
   where behavior is unchanged); new tests for settings persistence,
   fingerprint validation, and import payload accept/reject cases.

Out of scope of the design, decided during planning: exact secure-store
key names may shift when Task 4's `AuthSession` layout is revisited.
