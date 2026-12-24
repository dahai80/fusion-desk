# iOS / Android typical-issue sweep (2026-12-24)

Scope: static audit of the shared Flutter controller (`app/`) against
typical platform issue classes. Evidence is deep-linked `app/` paths at
sweep time; 348/348 widget tests passed on the sweep revision. This is
a code audit — items marked "device" still need physical confirmation
(scope) before any production claim.

## Android findings

### HIGH

1. `fusiondesk://` deep links are dead on Android cold and warm:
   `android/app/src/main/AndroidManifest.xml` declares no view
   intent-filter for the scheme, MainActivity has no onNewIntent
   handling, no `app_links` dep. The URI parser
   (`lib/src/session/import_payload.dart:31-80`) is reachable only via
   QR/manual input. Same decision needed as iOS #1 (scheme registration
   + delivery mechanism + cold-start delivery).

2. Popping SessionPage does not disconnect or release input (same gap
   as iOS #2): no PopScope on either page; pop leaves a live session
   with held input; `connection_page.dart` keeps `_connectedHandedOff`
   so the coordinator is not reconnected either. Needs a decision:
   pop = disconnect, or pop = return with live session and banner.

3. Foreground after an explicit disconnect/logout revives the ended
   session: `session_coordinator.dart` keeps `_code` set after
   `disconnect()`/`logout()`, and `onAppForeground` (362-369) reconnects
   whenever `_code != null && !_connected`. FIXED this sweep: explicit
   termination now clears `_code`/`_pairing`, foreground/host-online
   auto-resume stops (tests `foreground after explicit disconnect does
   not revive the session`, `foreground after logout does not revive
   the session`).

4. Warm import reuses the old gateway socket (same root as iOS #3):
   coordinator `_attempt` reuses any open `_link`; new code/pairing
   can be sent over the old endpoint's transport. FIXED this sweep:
   logout closes and nulls the link (test `logout closes the live link
   so imports cannot reuse it`); disconnect leaves the link open but
   ends the session — import-then-connect creates a fresh attempt that
   re-resolves the endpoint per attempt (link factory reads
   `_auth.endpoint` dynamically).
   NOTE: disconnect-only warm import still reuses the socket; if the
   owner wants disconnect to close the link too, that is a follow-up.

5. UI logout does not delete the Keychain token (same root as iOS #4):
   main.dart `_onLogout` called only `coordinator.logout`. FIXED this
   sweep: `_uiLogout` revokes the server session and deletes the native
   token, ConnectionPage drops its retained `_session` on SessionIdle
   (test `ui logout deletes the native token and returns to login`).

6. H.265 accepted by Dart, Android decoder capability unknown/HEVC
   unclear: main.dart accepted h264/h265 for all platforms. FIXED this
   sweep: codec gate in `_onMedia` — default drops h265 on iOS, drops
   av1 everywhere, injectable `codecGate` for tests (tests `codec gate
   drops h265 packets before decoder start`, `default gate rejects av1
   without an injected gate`). Android HEVC support is a device-gated
   decision, not asserted here (device item).

### MEDIUM

7. Shift+Tab not atomic on the wire: four `_send` calls produced four
   input commands. FIXED this sweep: single batched send (test `key
   bar shift+tab arrives as one input batch`).

8. Cert "pinning" is not strict (same as iOS #7): only
   `badCertificateCallback`; a CA-valid certificate with the wrong
   identity is accepted without fingerprint comparison. Strict-pin
   design is security-sensitive, owner sign-off required.

9. INTERNET permission implicit: the manifest declared only CAMERA;
   connectivity relied on transitive Google datatransport manifest
   merge. FIXED this sweep: explicit
   `<uses-permission android:name="android.permission.INTERNET" />`.

10. FLAG_SECURE / screenshot blocking not enabled: remote desktop
    content is not protected from screenshots/recents thumbnail. Needs
    a decision (default off for debuggability vs on for privacy).

11. Background video lifecycle: after backgrounding, the decoder and
    texture are not torn down on background nor restarted on return;
    frames keep flowing if the host keeps sending. Needs device
    verification of actual behavior before deciding a fix; listed as
    audit item, not asserted defect.

### PASSED

- Back gesture during an active session: coordinator auto-resume
  (timers, host-online) still reaches the session; a system back press
  that pops the session view does not kill the coordinator-owned
  session (the pop-semantics decision, A2 above, covers this).
- Camera: mobile_scanner runtime prompt handled; denial fallback in
  `scan_page.dart`.
- Keyboard: `adjustResize` + `resizeToAvoidBottomInset` + Flutter key
  bar; IME commit path wired (`system_ime_client.dart`).
- Token storage: Android Keystore-backed EncryptedSharedPreferences
  via `secure_store.dart` platform channel; no token in logs.
- Resume-token entropy and session expiry/revocation handled in
  `native_auth_client.dart` / web crate; unchanged by this sweep.

## iOS findings

### HIGH

1. `fusiondesk://` deep links are dead on iOS, cold and warm.
   `ios/Runner/Info.plist` has no `CFBundleURLTypes`, AppDelegate/
   SceneDelegate have no URL callbacks, no `app_links` dep. The URI
   parser (`lib/src/session/import_payload.dart:31-80`) is reachable
   only via QR/manual input. Fix: register the scheme + deliver to
   Flutter (app_links or a method channel), handle cold start.

2. Popping SessionPage does not disconnect or release input.
   `lib/src/ui/session_page.dart:84-91` tears down IME/timer/focus
   only; no PopScope. Only the explicit Disconnect callback
   (`lib/main.dart:518-522`) disconnects. Pop leaves a live session
   and held input; `connection_page.dart:124-139` keeps
   `_connectedHandedOff` so the session is not reopened either.
   NOTE: keep-session-on-pop may be the intended handoff UX; the bug
   is that the state then describes neither "connected page" nor
   "freed session". Needs a decision: pop = disconnect, or pop =
   return with live session and explicit banner.

3. Warm import reuses the old gateway socket. `lib/main.dart:556-579`
   tears down nothing: `session_coordinator.dart:209-226` never
   closes/nulls `_link`; `_attempt` (376-400) reuses any open link.
   New code/pairing can be sent over the old gateway. Fix: close and
   null `_link` in the coordinator teardown path.

4. UI Logout does not delete the Keychain token. `lib/main.dart:523-527`
   calls only `coordinator.logout`; `NativeAuthClient.logout`
   (`native_auth_client.dart:94-118`) is never reached, and
   ConnectionPage keeps its retained `_session`. Fix: call
   `NativeAuthClient.logout` + clear `_session` in the UI logout path.

5. H.265 accepted by Dart, iOS decoder is H.264-only.
   `lib/main.dart:345-357` accepts h264/h265;
   `method_video_channel.dart:28-34` forwards the codec; but
   `ios/Runner/Video/VideoPlugin.swift:12-15` builds an H.264 parser
   + `H264Decoder` and `start` (61-82) ignores the codec → possible
   black/non-decoding stream that still reports readiness (94-111).
   Short fix: negotiate H.264 only on iOS. Real HEVC decode is a
   separate feature.

### MEDIUM

6. Shift+Tab is not atomic on the wire: four separate `_send` calls
   (`session_page.dart:294-300`) produce four input commands
   (`session_coordinator.dart:319-337`); the existing test flattens
   events and never asserts one command.

7. Cert "pinning" is not strict: `lib/main.dart:74-87` uses only
   `badCertificateCallback`, which fires solely on validation failure.
   A CA-valid certificate with the wrong identity is accepted without
   any fingerprint comparison. No `SecurityContext.setTrustedCertificates`
   path exists. Needs a strict-pin design (peer-cert DER check) —
   security-sensitive, owner sign-off required.

8. App-switcher masking is plumbed but never enabled:
   `ios/Runner/Platform/LifecyclePlugin.swift:13-15` defaults
   `obscureEnabled=false`; product code never calls `setObscurePreviews`
   (only the integration test does). Privacy feature needs a settings
   toggle + default decision.

9. Deployment target mismatch: project sets iOS 15.0
   (`project.pbxproj:473,601,653`), locked mobile_scanner 6.0.11
   requires 15.5. Align to 15.5.

### PASSED

- ATS: no exception needed — Dart sockets (`wss_transport.dart:129-141`)
  bypass URLSession; plaintext restricted to loopback
  (112-125, `connection_settings.dart:92-114`).
- Camera: `NSCameraUsageDescription` present; mobile_scanner handles
  the runtime prompt; denial fallback handled (`scan_page.dart`).
- Keyboard: `resizeToAvoidBottomInset`, Flutter-drawn key bar (no
  inputAccessoryView gap), SafeArea around chrome, IME commit path
  wired (`system_ime_client.dart:68-127`).
- Token storage: Keychain via MethodChannel,
  `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` — correct class.
- Lifecycle reconnect exists for a coordinator already marked
  disconnected; resume does not probe connections marked connected
  (minor, listed as note).

## Triage

Fixed this sweep (each fix TDD, RED before GREEN):
- warm-import link teardown on logout (iOS #3 / Android #4)
- UI logout revokes session + deletes native token (iOS #4 / Android #5)
- foreground after explicit end does not revive (Android #3)
- Shift+Tab single batched send (iOS #6 / Android #7)
- iOS deployment target 15.5 (iOS #9)
- H.265 iOS gate + av1 default reject (iOS #5 / Android #6)

Second fix batch (owner decisions taken 2026-12-24, each Flutter-side
fix TDD, RED before GREEN; native wiring is device-gated):
- deep link: scheme registered on both platforms, MethodChannel
  'fusion.desk/deep_link' with cold-start buffering; Dart applies the
  payload through the normal import path (test 'warm deep link applies
  the import payload'). iOS/Android native delivery needs device
  verification.
- pop semantics: keep-alive chosen. Popping the session page releases
  held input but keeps the session (tests 'pop releases held remote
  input but keeps the session live'); the connection page shows a
  'Return to session' banner while a session is live (test 'popping
  the session shows a reopen banner and the session stays live').
- switcher masking: default ON. The controller calls
  setObscurePreviews(true) at startup on both platforms (test
  'controller enables switcher masking at startup'). Android gets
  FLAG_SECURE through the same call. A settings toggle is deferred.
- strict pinning: design only, awaiting owner sign-off -
  docs/superpowers/specs/2026-12-24-strict-cert-pinning-design.md.

Still open (device-gated or future):
- Android HEVC decode support (Android #6 device item)
- background video lifecycle behavior (Android #11 device item)
- deep link native delivery on real devices
- HarmonyOS QR scan: the mobile_scanner plugin ships no OHOS
  implementation (Android/iOS/web only; no SIG adaptation exists, only
  camera_ohos). RESOLVED this sweep: ScanPage on OHOS now routes through
  the system scanner - a `fusion.desk/scan` platform channel bridges to
  @kit.ScanKit's startScanForResult (QR only, album enabled); cancel and
  failure both resolve null and keep the page usable, and a channel
  error falls back to manual import. Tests: 'unsupported camera
  platform offers the system scanner and delivers its payload',
  'system scanner cancel keeps the page usable', 'system scanner
  failure shows the manual fallback', 'system scan client returns the
  scanned string over the channel'. Device gate: real Scan Kit scan on
  the SGT-AL10 still pending.
- strict pinning: implemented (see Strict cert pinning above); device
  gate (mitmproxy with a trusted CA must fail) still pending on real
  hardware.
