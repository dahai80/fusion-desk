# iOS-Style GUI + One-Tap Import Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Re-skin the Flutter controller shell in the approved iOS design language, add a settings page backed by secure storage, and ship QR/link one-tap import (app scanner + macOS `fusion-desk-qr` helper) so first install needs no hand-copied parameters except the password.

**Architecture:** Theme tokens and grouped-list components replace the Material shell in place; a `ConnectionSettings` model persisted via `SecureStore` feeds endpoint/cert/code defaults; an `ImportPayload` pure-Dart parser validates `fusiondesk://connect` URIs from QR or paste; a shell helper on the Mac prints the QR/link from live config.

**Tech Stack:** Flutter/Dart (`material_ui`, `crypto`, `mobile_scanner`), Kotlin/Swift untouched except Info.plist/Gradle additions, macOS shell helper with `qrencode` fallback.

**Spec:** docs/superpowers/specs/2026-12-22-flutter-ios-style-gui-design.md

## Global Constraints

- Code comments/log messages English-only; user-facing UI strings bilingual via `UiStrings`.
- 4-space-multiple indentation, no docstrings on new code (match file style), logging on new failure paths (`debugPrint`).
- Colors/typography/radii exactly as the spec token table; dark mode both palettes.
- Existing widget test keys stay valid unless a step renames them explicitly and updates the tests in the same commit.
- Password never enters the import payload; clipboard read only on explicit tap; camera permission purpose string required.
- Plan/spec files stay untracked; no commits on main; work continues in the flutter-native-controllers worktree branch.
- iOS physical-device and release gates remain pending from the parent plan — this plan does not claim production completion.

## Review Focus

- Import payload with huge/hostile query strings or percent-encoding tricks — validator must reject without throwing.
- Stored endpoint edited to `http://` non-loopback — connect path must still enforce TLS at login (NativeAuthClient._requireTls), not only in the UI.
- QR scan while a session is connected — import must not silently reconnect or leak the old session token to a new endpoint.
- Theme swap must not break existing connection/session/diagnostics widget tests (keys preserved).
- Scanner permission denied — page must show a usable fallback (manual entry / paste import), not a dead screen.

---

### Task 1: iOS design tokens

**Files:**
- Modify: `app/lib/src/ui/theme.dart`
- Test: `app/test/ui/theme_test.dart` (new)

**Interfaces:**
- Produces: `final class FusionColors` with static light/dark token getters (`background`, `card`, `separator`, `accent`, `destructive`, `success`, `warning`, `label`, `secondaryLabel`), each `Color Function(Brightness)`; `ThemeData fusionTheme(Brightness)` updated to iOS tokens; `TextTheme fusionTextTheme(Brightness)` with the SF scale (34/22/17/17/13/12).

- [ ] **Step 1: Write the failing test**

```dart
test('iOS tokens: backgrounds, accent, radii', () {
    final light = fusionTheme(Brightness.light);
    final dark = fusionTheme(Brightness.dark);
    expect(light.scaffoldBackgroundColor, const Color(0xFFF2F2F7));
    expect(dark.scaffoldBackgroundColor, const Color(0xFF000000));
    expect(light.colorScheme.primary, const Color(0xFF0A84FF));
    expect(light.cardTheme.shape, isA<RoundedRectangleBorder>());
    expect(light.filledButtonTheme.style?.minimumSize?.resolve({}),
        const Size(64, 50));
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd app && ../.tooling/flutter/bin/flutter test test/ui/theme_test.dart`
Expected: FAIL (old indigo/slate values)

- [ ] **Step 3: Implement tokens in theme.dart**

Replace indigo/slate constants with spec values; card radius 10, elevation 0; button 12 radius / 50 height; `FusionColors` static token accessors; `fusionTextTheme` scale. Destructive/success/warning differ per brightness per spec table.

- [ ] **Step 4: Run theme test + existing UI tests**

Run: `cd app && ../.tooling/flutter/bin/flutter test test/ui/`
Expected: all pass (component tests do not assert colors)

- [ ] **Step 5: Commit**

```bash
git add app/lib/src/ui/theme.dart app/test/ui/theme_test.dart
git commit -m "feat(app): iOS design tokens for controller theme"
```

### Task 2: Grouped-list components

**Files:**
- Modify: `app/lib/src/ui/components.dart`
- Test: `app/test/ui/components_test.dart` (new)

**Interfaces:**
- Produces: `GroupedCard({String? title, String? footer, List<Widget> children, Key? cardKey})`; `SettingsRow({required String label, Widget? trailing, Widget? leading, VoidCallback? onTap, Key? rowKey})`; `FieldRow({required TextEditingController controller, required String label, required String semanticsLabel, bool obscure, TextInputType? keyboardType, void Function(String)? onSubmitted, Key? fieldKey})`; `StatusPill({required String text, required String semanticsLabel, bool ok})`; `PrimaryButton({required String label, VoidCallback? onPressed, Key? buttonKey})`; `GlassButton({required Widget child, VoidCallback onPressed, Key? buttonKey})`; `StatRow({required String label, required String value})`. Existing `StatusBanner`, `LabeledField`, `InfoCard` kept (pages migrate in later tasks).

- [ ] **Step 1: Write the failing tests** — GroupedCard renders title/footer caps + children; SettingsRow 44-height hit target fires onTap; FieldRow obscure + semantics; PrimaryButton disabled when onPressed null; GlassButton translucent fill; StatRow tabular figures style.

- [ ] **Step 2: Run to verify fail**

Run: `cd app && ../.tooling/flutter/bin/flutter test test/ui/components_test.dart`
Expected: FAIL (classes undefined)

- [ ] **Step 3: Implement components** per spec shapes (10-radius card, hairline separators between rows via `Container` borders, glass fill `Color(0xB81C1C1E)` dark / `Color(0xD9FFFFFF)` light, 20 radius).

- [ ] **Step 4: Run tests** — Expected: PASS all new + existing ui tests.

- [ ] **Step 5: Commit** `feat(app): grouped-list iOS components`

### Task 3: ConnectionSettings model + secure-store persistence

**Files:**
- Create: `app/lib/src/session/connection_settings.dart`
- Test: `app/test/session/connection_settings_test.dart` (new)

**Interfaces:**
- Produces: `final class ConnectionSettings { final Uri? endpoint; final String certSha256; final String defaultCode; final String defaultPairing; }`; `final class ConnectionSettingsStore { ConnectionSettingsStore(SecureStore store); Future<ConnectionSettings> load(); Future<void> save(ConnectionSettings); Future<void> reset(); }` using keys `settings.endpoint`, `settings.web_cert_sha256`, `settings.default_code`, `settings.default_pairing`; static validation `String? validateEndpoint(String)`, `String? validateCertSha256(String)` returning error keys or null. Cert stored lowercase; empty cert allowed.

- [ ] **Step 1: Write failing tests** — round-trip load/save; missing keys → defaults (endpoint null); invalid endpoint strings rejected (non-https non-loopback, no host); cert must be 64 hex or empty; reset deletes all four keys (FakeSecureStore from existing test support).

- [ ] **Step 2: Run to verify fail** — Expected: FAIL (file missing)

- [ ] **Step 3: Implement** — reuse loopback rules from `NativeAuthClient._requireTls` semantics (https, or http loopback only).

- [ ] **Step 4: Run tests** — Expected: PASS

- [ ] **Step 5: Commit** `feat(app): persisted connection settings`

### Task 4: ImportPayload parser

**Files:**
- Create: `app/lib/src/session/import_payload.dart`
- Test: `app/test/session/import_payload_test.dart` (new)

**Interfaces:**
- Produces: `final class ImportPayload { final Uri endpoint; final String code; final String certSha256; }`; `ImportPayload parseImportPayload(String text)` throwing `FormatException` with English message on any violation. Accepts `fusiondesk://connect?...` URI or bare query string; requires `v=1`, endpoint https (http loopback only), `code` 1–10 digits, `cert` 64 hex (case-insensitive, stored lowercase). Rejects unknown extra critical param `v`≠1, oversized input (>2048 chars), embedded credentials in endpoint (`userInfo` non-empty).

- [ ] **Step 1: Write failing tests** — happy path URI; bare query; each rejection case (bad version, http remote, short cert, letters in code, userinfo, oversize, missing keys); percent-encoded values accepted.

- [ ] **Step 2: Run to verify fail** — Expected: FAIL

- [ ] **Step 3: Implement parser** with `Uri.parse` + manual checks; log rejects via `debugPrint('import: rejected ...')`.

- [ ] **Step 4: Run tests** — Expected: PASS

- [ ] **Step 5: Commit** `feat(app): fusiondesk://connect import payload parser`

### Task 5: Settings page + pin-from-store wiring in main.dart

**Files:**
- Create: `app/lib/src/ui/settings_page.dart`
- Modify: `app/lib/main.dart`, `app/lib/src/ui/localization.dart`
- Test: `app/test/ui/settings_page_test.dart` (new)

**Interfaces:**
- Consumes: `ConnectionSettingsStore` (Task 3), `FusionColors` (Task 1), components (Task 2).
- Produces: `SettingsPage({required ConnectionSettingsStore store, required UiStrings strings, required Future<String?> Function() onVerifyFingerprint})`; main.dart builds store from `MethodSecureStore`, loads settings before `runApp`, sets `HttpOverrides.global` pin from stored cert (falling back to `FUSION_DESK_CERT_SHA256` define), passes `ConnectionSettingsStore` + initial settings into `ConnectionPage`.

- [ ] **Step 1: Write failing tests** — fields prefill from fake store; save button persists validated values; invalid endpoint shows error text and does not save; reset identity row calls store.reset after confirm.

- [ ] **Step 2: Run to verify fail** — Expected: FAIL

- [ ] **Step 3: Implement SettingsPage + localization strings (en/zh) + main.dart wiring**. Endpoint changes take effect on next login: `NativeAuthClient.endpoint` updated from settings at login time (existing mutable field). Keep `FUSION_DESK_WEB` define as fallback default only.

- [ ] **Step 4: Run tests** — Expected: PASS settings + existing suite

- [ ] **Step 5: Commit** `feat(app): settings page with secure-store persistence and store-driven cert pinning`

### Task 6: Connection page re-skin + import entry points

**Files:**
- Modify: `app/lib/src/ui/connection_page.dart`, `app/lib/src/ui/localization.dart`
- Test: `app/test/ui/connection_page_test.dart` (update)

**Interfaces:**
- Consumes: `ConnectionSettings` (3), components (2).
- Produces: `ConnectionPage` gains optional `ConnectionSettings? settings`, `VoidCallback? onOpenSettings`, `VoidCallback? onScanQr`, `Future<void> Function(String text)? onImportText`; large-title header; SERVER card (gateway row, trust row with green check when cert pinned), SESSION card (password, code, pairing-when-required), Scan QR / Paste import rows; Connect disabled until endpoint+password+code present.

- [ ] **Step 1: Update/write failing widget tests** — server card shows configured endpoint host; empty settings → "Not configured" + disabled connect; paste-import row invokes callback with clipboard text (inject via callback, no real clipboard in test); existing login/connect flows still pass with keys `login.password`, `login.submit`, `connect.code`, `connect.submit`, `connect.endpoint`.

- [ ] **Step 2: Run to verify fail** — Expected: FAIL on new structure

- [ ] **Step 3: Rebuild page** with GroupedCard/FieldRow/PrimaryButton, preserving all session-state views (pairing/hostkey/failed/reconnecting) and their keys.

- [ ] **Step 4: Run full ui tests** — Expected: PASS

- [ ] **Step 5: Commit** `feat(app): iOS-style connection page with import entry points`

### Task 7: QR scanner page + import integration

**Files:**
- Create: `app/lib/src/ui/scan_page.dart`
- Modify: `app/lib/main.dart`, `app/pubspec.yaml`, `app/ios/Runner/Info.plist`, `app/android/app/src/main/AndroidManifest.xml`, `app/lib/src/ui/localization.dart`
- Test: `app/test/ui/scan_page_test.dart` (new, parser-level; camera mocked)

**Interfaces:**
- Consumes: `parseImportPayload` (4), `ConnectionSettingsStore` (3).
- Produces: `ScanPage({required UiStrings strings, required void Function(ImportPayload) onPayload})`; `mobile_scanner: ^7.0.0` dependency; `NSCameraUsageDescription` and Android `CAMERA` permission; main.dart `onImportText`/`onScanQr` handlers validate, save endpoint/code/cert to store, update in-memory settings, show "Imported — enter your password" toast. Permission-denied state shows manual-entry fallback button.

- [ ] **Step 1: Write failing test** — ScanPage shows fallback when permission denied (inject `bool Function() permissionGranted` seam); valid payload detection calls onPayload once (feed via injected stream, no real camera).

- [ ] **Step 2: Run to verify fail** — Expected: FAIL

- [ ] **Step 3: Implement ScanPage + dependency + permissions + main.dart import handlers**. Scanner starts only after permission grant; duplicate detections debounced (first wins, page pops).

- [ ] **Step 4: Run tests + analyze** — Expected: PASS; `flutter analyze` clean

- [ ] **Step 5: Commit** `feat(app): QR scanner and one-tap import flow`

### Task 8: Session + diagnostics re-skin

**Files:**
- Modify: `app/lib/src/ui/session_page.dart`, `app/lib/src/ui/diagnostics_page.dart`, `app/lib/src/ui/localization.dart`
- Test: `app/test/ui/session_page_test.dart` (update), `app/test/ui/diagnostics_page_test.dart` (update if exists else new)

**Interfaces:**
- Consumes: GlassButton, StatRow, GroupedCard, FusionColors.
- Produces: session chrome auto-hide after 3 s idle (tap toggles), stats micro-pill, GlassButton keyboard/fullscreen; diagnostics as grouped StatRow cards. All existing behavior keys preserved.

- [ ] **Step 1: Update failing widget tests** — chrome hidden after 3 s fake-async elapse; tap shows; diagnostics rows render values.

- [ ] **Step 2: Run to verify fail** — Expected: FAIL

- [ ] **Step 3: Implement re-skins** (no logic changes to input/video wiring).

- [ ] **Step 4: Run full app test suite** — Expected: PASS all (previous 208+ new)

- [ ] **Step 5: Commit** `feat(app): session and diagnostics iOS re-skin`

### Task 9: macOS fusion-desk-qr helper

**Files:**
- Create: `scripts/fusion-desk-qr.sh`
- Test: `tests/fusion_desk_qr.sh` (new shell contract test)

**Interfaces:**
- Produces: installed as `~/.fusion-desk/bin/fusion-desk-qr`; reads `~/.fusion-desk/etc/web.toml` (listen, cert path) + `host.toml` (code), computes cert SHA-256 via `openssl x509 -outform der | shasum -a 256`, prints `fusiondesk://connect?v=1&...` link and QR (`qrencode -t ANSIUTF8` when available, else link-only notice). `FUSION_DESK_HOME` override respected.

- [ ] **Step 1: Write failing shell test** — fixture etc/ with sample web.toml/host.toml + self-signed cert; assert link contains endpoint, code, 64-hex cert; missing files → nonzero exit + English error.

- [ ] **Step 2: Run to verify fail** — `bash tests/fusion_desk_qr.sh` Expected: FAIL (script missing)

- [ ] **Step 3: Implement script** (set -euo pipefail, English logs, 0600 not needed—read-only).

- [ ] **Step 4: Run test** — Expected: PASS; run real `bash scripts/fusion-desk-qr.sh` against live `~/.fusion-desk` and confirm printed code matches host.toml.

- [ ] **Step 5: Commit** `feat(scripts): fusion-desk-qr one-tap import helper`

### Task 10: Packaging, docs, full verification

**Files:**
- Modify: `scripts/package-macos.sh` (ship fusion-desk-qr), `README.md`, `README_CN.md`, `docs/mobile-verification.md`
- Test: full suites

- [ ] **Step 1: Add helper to packaging + document first-install flow (EN+CN): QR on Mac → scan → type password.**

- [ ] **Step 2: Run `cd app && ../.tooling/flutter/bin/flutter test` and `flutter analyze`** — Expected: all pass, clean

- [ ] **Step 3: Run `bash tests/fusion_desk_qr.sh` and `bash scripts/check-source-boundary.sh`** — Expected: PASS

- [ ] **Step 4: Build Android debug APK + unsigned iOS** — Expected: both succeed (release/physical-device gates stay tracked in mobile-verification.md, not claimed here)

- [ ] **Step 5: Commit** `docs: first-install QR flow and iOS GUI verification`
