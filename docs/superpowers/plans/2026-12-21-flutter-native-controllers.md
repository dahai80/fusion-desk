# Flutter Native Controllers Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver private-mesh native iOS, Android, and gated HarmonyOS controllers that share Flutter UI/session logic and use mandatory native H.264 hardware decoding.

**Architecture:** Keep the trusted Mac's `fusion-desk-web` as HTTPS/WSS gateway and Airhand QUIC controller. Add a versioned native bearer contract, one Dart protocol/session/input core, and narrow Swift/Kotlin/HarmonyOS video-storage-trust bridges. Implement and validate Android and iOS as independent vertical slices; release HarmonyOS only after its toolchain spike proves the required engine, decoder, trust, signing, and device path.

**Tech Stack:** Rust/Axum, Flutter/Dart, Swift/VideoToolbox, Kotlin/MediaCodec, selected HarmonyOS engine and native decoder, Flutter textures, secure platform storage, WireGuard/Headscale, shell packaging scripts.

**Spec:** `docs/superpowers/specs/2026-12-21-flutter-native-controllers-design.md`

## Global Constraints

- Preserve the existing browser controller, macOS host/relay/web trust boundary, loopback relay, mesh-only listener, and CrossDesk production path.
- No public listener, third-party relay, hosted controller, automatic updater, trust-all callback, TLS bypass, TOFU fallback, unapproved egress, or committed secret.
- First native release: one endpoint, one active desktop, stream zero, H.264 Annex-B, no audio/files/multi-display/virtual display/terminal/privacy/game controls/HEVC/AV1.
- Native hardware decoding is mandatory; decoder failure must be visible and must not silently become software video.
- Native bearer authentication never replaces Airhand control-code/pairing, safety-code, host-key, resume, or revocation behavior.
- ACK structurally valid video on receipt, coalesced every 8 ms, including unsupported codecs and dropped frames; never wait for decode or paint.
- Keyframe requests use a 500 ms per-stream gap; session generations invalidate every stale socket/decoder/input callback.
- Clipboard send/receive requires user action; cache only latest remote text in memory and clear it on disconnect/logout/generation change/process death.
- English-only comments/logs/errors/GitHub artifacts and `README.md`; Chinese product documentation belongs in `README_CN.md`.
- Four-space indentation multiples, no docstrings, operational logging without screen/input/clipboard/credential contents.
- Do not alter vendored Airhand bytes. Keep adapters, tests, fixtures, and application source outside `vendor/`. Rebase onto a clean owner-approved base before execution: the worktree now contains unrelated concurrent host/UI/vendor changes; stage only each task's listed files and never revert or commit those changes.
- Physical-device evidence, owner-approved numeric thresholds, the 72-hour real-training soak, and owner cutover approval are production gates; compilation/emulation is not completion.

## Review Focus

- Packets before `connect` returns a `sid`, unknown codecs, extended headers, and sequence wrap must still follow browser ACK/parser semantics; Task 3 pins golden cases.
- An old session's socket, decoder, key-up, pairing, or clipboard callback must not affect a new session; Task 6 and each platform task pin generation/disposal cases.
- Token expiry during an active WSS, native/browser header coexistence, password rotation, and logout races must fail closed; Task 2 pins server contracts.
- IME composition, gesture cancellation, backgrounding, and menus must not duplicate text or leave remote keys/buttons held; Tasks 7, 10, and 13 pin input/lifecycle cases.
- Private CA/hostname failures, decoder initialization failure, texture disposal, and mesh transitions must produce actionable states rather than bypasses; platform tasks pin these cases.

## File Map

- `crates/fusion-desk-web/src/auth.rs`: existing cookie auth plus hashed native bearer/ticket state and authorization checks.
- `crates/fusion-desk-web/tests/auth.rs`: native login/logout/expiry/WSS authorization/browser regression tests.
- `app/lib/src/protocol/`: immutable console/media models, JSON codec, binary parser, ACK/keyframe coalescers.
- `app/lib/src/auth/`: native HTTP client, token model, secure-store abstraction.
- `app/lib/src/session/`: WSS transport, request correlation, connection coordinator, reconnect and pairing policy.
- `app/lib/src/input/`: viewport coordinates, gesture state machine, keyboard/IME/clipboard policy.
- `app/lib/src/video/`: `NativeVideoController` interface, bounded frame admission, diagnostics.
- `app/lib/src/platform/`: method/event channel contracts, secure storage and OS clipboard/trust adapters.
- `app/lib/src/ui/`: connection/session/diagnostics views, English/Chinese strings, designed controls and dark mode.
- `app/android/`, `app/ios/`, selected HarmonyOS project path: native decoder, texture, storage, trust, lifecycle bridges.
- `app/test/`, `app/integration_test/`: shared unit/widget/golden tests and physical-device scenarios.
- `scripts/build-mobile-*.sh`: validated reproducible build wrappers, not substitutes for native implementations.
- `docs/mobile-controller.md`, `docs/mobile-verification.md`, `README.md`, `README_CN.md`: operator instructions, evidence, limitations.

## Delivery Order and Independence

Tasks 1-9 form the shared protocol/authentication/UI core and produce testable software without claiming mobile production completion. Tasks 10-11 deliver Android; Tasks 12-13 deliver iOS. Task 14 is a blocking HarmonyOS feasibility spike; Tasks 15-16 execute only if its evidence passes. Task 17 owns packaging, operator documentation, and release evidence across the enabled platforms. Each platform must work end to end before its release flag is enabled.

---

### Task 1: Pin Existing Protocol and Native Authentication Behavior

**Files:**
- Create: `docs/verification/flutter-protocol-spike.md`
- Create: `crates/fusion-desk-web/tests/fixtures/native-console-protocol.json`
- Test: `crates/fusion-desk-web/tests/protocol_fixtures.rs`

**Interfaces:**
- Produces: versioned fixture document with `fixtureVersion`, pinned Airhand revision, JSON commands/replies/events, binary media bytes, ACK bytes, and real pairing/reconnect traces.
- Preserves: existing `/ws` protocol and browser authentication; no behavior change in this task.

- [ ] **Step 1: Record authoritative protocol evidence**

Trace `vendor/airhand/crates/airhand-link/src/console.rs`, `airhand-proto` media encoding, `ConnectOptions`, and the TypeScript client. Capture real first pairing, reconnect, web restart, host-key change, and revocation against a test Mac without credentials or clipboard contents in artifacts.

- [ ] **Step 2: Write the failing fixture contract test**

Require `fixtureVersion == 1`, H.264 codec `0`, minimum header `24`, extended-header payload offset, malformed lengths, stream `0`, sequence `0xffffffff`, ACK `1 | sid u32 LE | seq u32 LE | stream u8`, and `audio:false`. Include pre-`sid` video, unknown codec `255`, and expected ACK behavior.

- [ ] **Step 3: Verify the test fails before fixtures exist**

Run: `cargo test -p fusion-desk-web --test protocol_fixtures`
Expected: FAIL because `tests/fixtures/native-console-protocol.json` is absent.

- [ ] **Step 4: Add deterministic fixtures and spike documentation**

Generate expected bytes from the pinned Rust implementation where available. Document the test revision/device/network, exact `ConnectOptions` fields, sanitized observed replies, retry/give-up results, and open WSS authorization-header evidence. Do not invent unobserved behavior.

- [ ] **Step 5: Verify fixture and existing server contracts**

Run: `cargo test -p fusion-desk-web --test protocol_fixtures && cargo test -p fusion-desk-web --test auth`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add docs/verification/flutter-protocol-spike.md crates/fusion-desk-web/tests/fixtures/native-console-protocol.json crates/fusion-desk-web/tests/protocol_fixtures.rs
git commit -m "test: pin native console protocol behavior"
```

### Task 2: Versioned Native Bearer and Single-Use WSS Tickets

**Files:**
- Modify: `crates/fusion-desk-web/src/auth.rs`
- Modify: `crates/fusion-desk-web/src/security.rs`
- Test: `crates/fusion-desk-web/tests/auth.rs`
- Test: `crates/fusion-desk-web/tests/security.rs`

**Interfaces:**
- Produces: `POST /api/native/v1/login` JSON `{password}` returning `{token, idleExpiresAt, absoluteExpiresAt, protocolVersion}`; `POST /api/native/v1/logout`; `POST /api/native/v1/ws-ticket` returning `{ticket, expiresAt}`.
- Produces: bearer validation for protected HTTPS and WSS; tickets valid for 30 seconds and exactly one successful WSS upgrade.
- Consumes: existing `Conn { tls }`, password comparison, listener and security-header middleware.

- [ ] **Step 1: Write failing native authentication tests**

Cover TLS-only login, UTF-8 password, wrong-password delay, 4096-byte body cap, malformed JSON, 64-character lowercase hex tokens, distinct tokens, hashed server keys, idle/absolute expiry, logout revocation, password rotation, service restart, and unchanged cookie login/logout. Assert no `Set-Cookie` or token-bearing URL/log.

- [ ] **Step 2: Verify tests fail**

Run: `cargo test -p fusion-desk-web --test auth native`
Expected: FAIL because native routes and bearer state do not exist.

- [ ] **Step 3: Implement native token state and routes**

Reuse 30-minute idle and 12-hour absolute defaults from `Auth::new`. Generate 32 random bytes, store only SHA-256 hashes plus `created`/`lastUsed`, return wall-clock RFC 3339 expiry values and protocol version `1`, and keep native token namespaces separate from browser cookies. Apply existing TLS, security headers, origin policy where relevant, request limits, and sanitized logs.

- [ ] **Step 4: Add WSS authorization fallback tests and implementation**

Test valid `Authorization: Bearer`, missing/malformed/reused tokens, native bearer coexistence with Basic parsing, expired tokens, and WSS failure after expiry. Only if Task 1 evidence shows a required client cannot send headers, enable the ticket route; bind each hashed ticket to the native session, expire after 30 seconds, consume atomically on upgrade, and prohibit reusable tokens in query strings.

- [ ] **Step 5: Run server and security regression tests**

Run: `cargo test -p fusion-desk-web && bash crates/fusion-desk-web/tests/web_security.sh`
Expected: PASS, including all pre-existing browser and listener tests.

- [ ] **Step 6: Commit**

```bash
git add crates/fusion-desk-web/src/auth.rs crates/fusion-desk-web/src/security.rs crates/fusion-desk-web/tests/auth.rs crates/fusion-desk-web/tests/security.rs
git commit -m "feat: add native controller authentication"
```

### Task 3: Dart Protocol Models, Binary Parser, ACK, and Keyframes

**Files:**
- Create: `app/pubspec.yaml`
- Create: `app/lib/src/protocol/models.dart`
- Create: `app/lib/src/protocol/console_codec.dart`
- Create: `app/lib/src/protocol/media_parser.dart`
- Create: `app/lib/src/protocol/ack_coalescer.dart`
- Create: `app/lib/src/protocol/keyframe_gate.dart`
- Copy at build/test time without editing: `crates/fusion-desk-web/tests/fixtures/native-console-protocol.json` to `app/test/fixtures/native-console-protocol.json`
- Test: `app/test/protocol/media_parser_test.dart`
- Test: `app/test/protocol/console_codec_test.dart`
- Test: `app/test/protocol/ack_coalescer_test.dart`

**Interfaces:**
- Produces: `MediaPacket parseConsoleBinary(Uint8List)`, `VideoHeader? parseVideo(Uint8List packet)`, `Uint8List encodeAck(int sid, int sequence, int stream)`.
- Produces: `AckCoalescer.flushAfter(Duration(milliseconds: 8))`, `KeyframeGate.allow(int stream, DateTime now)` with a 500 ms gap.
- Produces: `ConnectOptions` serialization containing `resume`, `hostKey`, `pairing`, H.264 `settings`, and `audio:false`.

- [ ] **Step 1: Create minimal Flutter package scaffolding**

Pin Flutter/Dart and test dependencies in `pubspec.yaml` and lockfile. Do not generate platform projects yet. Record selected versions in `docs/mobile-controller.md` and use four-space Dart formatting enforced by the project formatter configuration.

- [ ] **Step 2: Write failing golden tests**

Load every Task 1 fixture. Assert little-endian fields, 24-byte minimum, declared extended-header offset, kind/flags/codec/sequence/dimensions/stream/capture timestamp, sequence wrap, unknown codec `255`, truncated/extra-large lengths, and exact ACK bytes.

- [ ] **Step 3: Verify golden tests fail**

Run: `cd app && flutter test test/protocol`
Expected: FAIL because models and codecs do not exist.

- [ ] **Step 4: Implement minimal protocol codecs**

Use immutable typed models and explicit bounds checks. Return unknown codec rather than H.264. Never read outside a packet. Keep JSON camelCase and command IDs unchanged.

- [ ] **Step 5: Implement receipt-time ACK and keyframe gates**

Accept structurally valid video even when codec/header parsing later fails. Keep latest sequence per stream before `sid` exists, flush it once `sid` arrives, coalesce at 8 ms, stop after dispose, and never schedule an ACK from decoder/paint completion. Enforce 500 ms per-stream keyframe spacing with reset support.

- [ ] **Step 6: Verify and compare against upstream fixtures**

Run: `cd app && flutter test test/protocol`
Expected: PASS with zero parser assumptions outside Task 1 evidence.

- [ ] **Step 7: Commit**

```bash
git add app/pubspec.yaml app/pubspec.lock app/lib/src/protocol app/test/protocol app/test/fixtures/native-console-protocol.json docs/mobile-controller.md
git commit -m "feat: add Dart console protocol codecs"
```

### Task 4: Secure Native Authentication Client

**Files:**
- Create: `app/lib/src/auth/native_auth_models.dart`
- Create: `app/lib/src/auth/native_auth_client.dart`
- Create: `app/lib/src/platform/secure_store.dart`
- Test: `app/test/auth/native_auth_client_test.dart`

**Interfaces:**
- Consumes: Task 2 native HTTP contract.
- Produces: `Future<AuthSession> login(Uri endpoint, String password)`, `Future<void> logout(AuthSession)`, `abstract interface class SecureStore { read/write/delete }`.
- Produces: sanitized `AuthFailure` categories for network/TLS/version/credentials/expiry.

- [ ] **Step 1: Write failing HTTP and storage tests**

Use a fake HTTPS client/store. Assert correct paths/body/Bearer header, protocol-version rejection before session creation, expiry parsing, logout revocation handling, no cookies, no token in exception/log, and deletion on logout/expiry.

- [ ] **Step 2: Verify tests fail**

Run: `cd app && flutter test test/auth/native_auth_client_test.dart`
Expected: FAIL because the client and models do not exist.

- [ ] **Step 3: Implement the client**

Pin an HTTP/WebSocket library that supports per-connection Authorization headers on Android and iOS; record the HarmonyOS evidence requirement. Reject non-HTTPS endpoints except loopback test injection. Validate response sizes and types, fail visibly on version mismatch, and keep passwords out of retained state.

- [ ] **Step 4: Verify**

Run: `cd app && flutter test test/auth`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add app/lib/src/auth app/lib/src/platform/secure_store.dart app/test/auth app/pubspec.yaml app/pubspec.lock
git commit -m "feat: add native authentication client"
```

### Task 5: Bounded WSS Transport and Request Correlation

**Files:**
- Create: `app/lib/src/session/wss_transport.dart`
- Create: `app/lib/src/session/console_client.dart`
- Create: `app/lib/src/session/pending_calls.dart`
- Test: `app/test/session/wss_transport_test.dart`
- Test: `app/test/session/console_client_test.dart`

**Interfaces:**
- Consumes: Task 3 codecs and Task 4 bearer/session model.
- Produces: `ConsoleClient.connect(ConnectRequest)`, ordered JSON events, binary media stream, `sendCommand`, `sendBinary`, `dispose`.
- Produces: 15-second ping, 45-second idle timeout, at most 64 pending calls, 1024-message/32 MiB client outbox ceilings, 4 MiB maximum incoming JSON text, and explicit `TransportClosed`.

- [ ] **Step 1: Write failing fake-socket tests**

Cover Authorization header, TLS failure, protocol timeout, out-of-order replies, unknown reply IDs, malformed JSON, binary channel routing, ping/idle timeout, 1024-message/32 MiB outbox ceilings, cancellation, and disposal. Verify no parallel socket survives reconnect.

- [ ] **Step 2: Verify tests fail**

Run: `cd app && flutter test test/session/wss_transport_test.dart test/session/console_client_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement bounded transport**

Correlate calls by ID, fail all pending calls on close, preserve event order, emit sanitized diagnostics, and close visibly on outbox overflow rather than growing memory. Consume Task 1 evidence for server ping/idle semantics.

- [ ] **Step 4: Verify**

Run: `cd app && flutter test test/session test/protocol test/auth`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add app/lib/src/session app/test/session
git commit -m "feat: add bounded native WSS transport"
```

### Task 6: Session Coordinator, Pairing, Reconnect, and Clipboard

**Files:**
- Create: `app/lib/src/session/session_models.dart`
- Create: `app/lib/src/session/session_coordinator.dart`
- Create: `app/lib/src/session/reconnect_policy.dart`
- Create: `app/lib/src/session/host_identity_store.dart`
- Create: `app/lib/src/session/remote_clipboard_cache.dart`
- Test: `app/test/session/session_coordinator_test.dart`
- Test: `app/test/session/reconnect_policy_test.dart`
- Test: `app/test/session/remote_clipboard_cache_test.dart`

**Interfaces:**
- Consumes: Tasks 3-5 codecs, transport, secure storage.
- Produces: `Stream<SessionViewState>`, `connect(code, pairing?)`, `disconnect`, `resume`, `receiveRemoteText`, `sendLocalText`, `onAppBackground`, `onAppForeground`.
- Produces: protected host key/resume persistence and explicit pairing/safety-code/host-key-change states.

- [ ] **Step 1: Write failing session transition tests**

Cover first pairing, pairing required/failed/unavailable, safety code, stored host key/resume, service restart, revocation, `hostKeyChanged`, kicked, version incompatibility, invalid code/rate limit, network loss, host offline, foreground return, and logout. Assert `codeNotFound`, `rateLimited`, `invalidCode`, `kicked`, `hostKeyChanged`, pairing failures, and `peerIncompatible` never auto-retry.

- [ ] **Step 2: Write failing generation and clipboard tests**

Inject stale socket replies, key releases, pairing results, and media after reconnect; all must be ignored. Assert only latest remote text is retained, Receive returns that text, no event writes OS clipboard, empty/no event reports unavailable, and disconnect/logout/generation change clears it.

- [ ] **Step 3: Verify tests fail**

Run: `cd app && flutter test test/session`
Expected: FAIL on missing coordinator/policy/cache.

- [ ] **Step 4: Implement coordinator and retry policy**

Use monotonically increasing generation IDs and one active socket. Match the verified browser policy: ordinary failures retry at most 30 times with 1/2/4/8-second capped exponential delays and bounded jitter; `notConnected`, `serverLost`, `serverUnreachable`, and `consoleLost` retry every 5 seconds without consuming the 30-attempt budget; `hostOffline` enters `waiting`, retries on host-online notification or a 60-second check without consuming that budget. Cancellation, fresh keyframe/decoder reset on return, and explicit terminal errors are mandatory. Send initial `audio:false`, H.264 and stream-zero options from Task 3. Store host key/resume only through `SecureStore`.

- [ ] **Step 5: Implement latest-text clipboard policy**

Keep one in-memory value of at most 1 MiB in UTF-8 bytes tied to generation. Oversize remote text is discarded and counted, not truncated. Require explicit local read/send and remote Receive action through platform interfaces; no polling, persistence, history, freshness request, or automatic OS write.

- [ ] **Step 6: Verify shared suite**

Run: `cd app && flutter test`
Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add app/lib/src/session app/test/session
git commit -m "feat: coordinate native remote sessions"
```

### Task 7: Coordinates, Gestures, Keyboard, IME, and Release-All

**Files:**
- Create: `app/lib/src/input/coordinates.dart`
- Create: `app/lib/src/input/gesture_state.dart`
- Create: `app/lib/src/input/key_mapper.dart`
- Create: `app/lib/src/input/ime_bridge.dart`
- Create: `app/lib/src/input/input_controller.dart`
- Test: `app/test/input/coordinates_test.dart`
- Test: `app/test/input/gesture_state_test.dart`
- Test: `app/test/input/ime_bridge_test.dart`
- Test: `app/test/input/input_controller_test.dart`

**Interfaces:**
- Produces: normalized remote points, Airhand input commands, committed-text-only IME output, deterministic trackpad gestures, and `releaseAll(generation)`.

- [ ] **Step 1: Write failing coordinate/gesture tests**

Pin portrait/landscape, DPR, safe areas, fit/zoom/pan, aspect changes, edge clamping, and outside-video no-click behavior. Cover move/click/double/right/drag/two-finger scroll, gesture cancellation, and proof that pinch never becomes remote drag.

- [ ] **Step 2: Write failing IME/key/lifecycle tests**

Cover pinyin composition/candidate commit/emoji/cancel/focus loss, no duplicate Latin/Chinese, physical down/up/modifiers, reserved shortcuts, menu open, disconnect, generation change, and background release-all. Stale composition cannot target a new click/session.

- [ ] **Step 3: Verify tests fail**

Run: `cd app && flutter test test/input`
Expected: FAIL.

- [ ] **Step 4: Implement deterministic input state machines**

Map fitted viewport coordinates to clamped normalized protocol coordinates only inside the video. Use one gesture recognizer owner at a time, stable logical key IDs, explicit pressed sets, local visible composition, and committed Unicode text commands only; never use clipboard paste for typing.

- [ ] **Step 5: Verify**

Run: `cd app && flutter test test/input test/session`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add app/lib/src/input app/test/input
git commit -m "feat: add native controller input mapping"
```

### Task 8: Native Video Contract and Bounded Frame Admission

**Files:**
- Create: `app/lib/src/video/native_video_controller.dart`
- Create: `app/lib/src/video/frame_queue.dart`
- Create: `app/lib/src/video/video_statistics.dart`
- Create: `app/lib/src/platform/video_channel.dart`
- Test: `app/test/video/frame_queue_test.dart`
- Test: `app/test/video/video_channel_test.dart`

**Interfaces:**
- Produces: `prepare(Size) -> textureId`, `start(H264Config)`, `submit(sequence, captureUs, annexB)`, `reset`, `resize`, `statistics`, `dispose`, and `requestKeyframe` callback.
- Produces: `DecoderStatus.hardware/software/failed` diagnostics, with software never accepted for a supported release.

- [ ] **Step 1: Write failing queue/channel tests**

Pin count/byte ceilings, keyframe-only restart after reset, format changes, stale generation frames, duplicate/disordered callbacks, decode failure triggering throttled keyframe request, repeated failure becoming terminal, texture disposal, and ACK independence from admission/decode/paint.

- [ ] **Step 2: Verify tests fail**

Run: `cd app && flutter test test/video`
Expected: FAIL.

- [ ] **Step 3: Implement shared video contract**

Use a two-frame/64 MiB bounded latest-frame queue, replace an older queued frame atomically, and close/reset visibly when one declared packet exceeds the protocol's 32 MiB video ceiling or queue accounting overflows. Reset on resolution/format changes, drop stale generations, request keyframes through Task 3's gate, and expose sanitized hardware/failure statistics. Reject software fallback.

- [ ] **Step 4: Verify**

Run: `cd app && flutter test test/video test/protocol`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add app/lib/src/video app/lib/src/platform/video_channel.dart app/test/video
git commit -m "feat: define native video bridge contract"
```

### Task 9: Shared Flutter UI and Real-Gateway Vertical Slice

**Files:**
- Create: `app/lib/main.dart`
- Create: `app/lib/src/ui/connection_page.dart`
- Create: `app/lib/src/ui/session_page.dart`
- Create: `app/lib/src/ui/diagnostics_page.dart`
- Create: `app/lib/src/ui/components.dart`
- Create: `app/lib/src/ui/localization.dart`
- Create: `app/lib/src/ui/theme.dart`
- Create: `app/integration_test/gateway_session_test.dart`
- Test: `app/test/ui/connection_page_test.dart`
- Test: `app/test/ui/session_page_test.dart`

**Interfaces:**
- Consumes: Tasks 4-8 session/input/video abstractions.
- Produces: connection/pairing/safety-code/session/diagnostics flows in English and Simplified Chinese, light/dark themes, and a fake-texture vertical slice against a real test gateway.

- [ ] **Step 1: Write failing widget tests**

Cover password login, endpoint/trust display, pairing challenge, safety code, host-key-change recovery, expired session, actionable terminal errors, clipboard actions, decoder failure, IME composition area, reconnect status, accessibility labels, localization, and dark mode.

- [ ] **Step 2: Verify widget tests fail**

Run: `cd app && flutter test test/ui`
Expected: FAIL.

- [ ] **Step 3: Implement focused Flutter UI**

Use maintained designed Flutter controls and `lucide` icons, neutral slate/zinc tokens with an indigo accent, rounded responsive surfaces, restrained shadows, and complete dark mode. Do not reproduce unsupported upstream features or place platform conditionals in widgets.

- [ ] **Step 4: Run real-gateway integration slice**

Against a test Mac using Tasks 1-2 configuration, execute login, pairing, connect, pre-`sid` media handling, clipboard event caching, reconnect, host-key-change stop, and logout with a fake native video bridge. Record evidence in `docs/mobile-verification.md`; do not label it device acceptance.

- [ ] **Step 5: Verify shared app and server**

Run: `cd app && flutter analyze && flutter test && cd .. && cargo test -p fusion-desk-web`
Expected: PASS; real-gateway evidence saved with revision and no secrets.

- [ ] **Step 6: Commit**

```bash
git add app/lib app/test/ui app/integration_test docs/mobile-controller.md docs/mobile-verification.md
git commit -m "feat: add shared Flutter controller experience"
```

### Task 10: Android Native Decoder, Texture, Trust, and Secure Storage

**Files:**
- Create: `app/android/app/src/main/kotlin/com/fusion/desk/video/H264Decoder.kt`
- Create: `app/android/app/src/main/kotlin/com/fusion/desk/video/VideoTexture.kt`
- Create: `app/android/app/src/main/kotlin/com/fusion/desk/video/VideoPlugin.kt`
- Create: `app/android/app/src/main/kotlin/com/fusion/desk/platform/SecureStorePlugin.kt`
- Create: `app/android/app/src/main/kotlin/com/fusion/desk/platform/LifecyclePlugin.kt`
- Create: `app/android/app/src/main/res/xml/network_security_config.xml`
- Modify: generated Android manifests/Gradle files only for SDK floor, ABI, plugins, and network security configuration.
- Test: `app/android/app/src/test/kotlin/com/fusion/desk/video/AnnexBParserTest.kt`
- Test: `app/android/app/src/androidTest/kotlin/com/fusion/desk/video/H264DecoderInstrumentedTest.kt`
- Test: `app/integration_test/android_device_test.dart`

**Interfaces:**
- Implements: Task 8 `NativeVideoController`, Task 4 `SecureStore`, Task 6 lifecycle/clipboard hooks.
- Produces: MediaCodec H.264 output on a `SurfaceTexture` registered with Flutter, Keystore-backed token storage, strict private-CA TLS, and no software fallback.

- [ ] **Step 1: Pin Android toolchain and write failing parser tests**

Record Flutter/engine, JDK, Gradle, Android SDK/API floor and ABIs in `docs/mobile-controller.md`. Test Annex-B 3/4-byte start codes, SPS/PPS extraction, access-unit boundaries, malformed NALs, resolution changes, and stream-zero fixtures from Task 1.

- [ ] **Step 2: Verify parser tests fail**

Run: `cd app/android && ./gradlew testDebugUnitTest`
Expected: FAIL because native decoder/parser types do not exist.

- [ ] **Step 3: Implement MediaCodec and Flutter texture lifetime**

Configure hardware H.264 with `SurfaceTexture`, use monotonic presentation metadata only for ordering, handle flush/recreate/format changes, bound retained buffers, and release codec/surface/texture in an order that blocks dead-texture callbacks. Report decoder identity and hardware/failed status; fail visibly if hardware decode cannot initialize or recover.

- [ ] **Step 4: Implement Android security and lifecycle adapters**

Store bearer/host key/resume through Keystore-backed encrypted storage, never ordinary preferences. Validate chain/hostname/validity/key usage using the enrolled CA configuration; no trust-all or bypass flag. Obscure app-switcher previews where supported and invoke release-all/decoder reset on background.

- [ ] **Step 5: Run instrumented decoder/security tests**

Run: `cd app/android && ./gradlew testDebugUnitTest connectedDebugAndroidTest`
Expected: PASS on the selected physical device for synthetic H.264 decode, format change, reset, disposal, secure storage, and certificate rejection. Emulator results alone do not satisfy this step.

- [ ] **Step 6: Commit**

```bash
git add app/android app/pubspec.yaml app/pubspec.lock docs/mobile-controller.md
git commit -m "feat: add Android native video and platform bridge"
```

### Task 11: Android Physical End-to-End Acceptance

**Files:**
- Modify: `app/integration_test/android_device_test.dart`
- Create: `scripts/build-mobile-android.sh`
- Modify: `docs/mobile-verification.md`
- Modify: `docs/mobile-controller.md`

**Interfaces:**
- Consumes: Tasks 9-10 and a real test Mac with host/relay/web running.
- Produces: signed development/release Android artifacts and reproducible physical-device functional evidence.

- [ ] **Step 1: Define executable physical scenarios**

Automate login/logout/expiry, first pairing/reconnect/revocation/host-key change, H.264 display, resolution/keyframe recovery, all Task 7 gestures/keys/IME, clipboard send/Receive, lock/unlock, background/foreground, process death, certificate rejection, and Wi-Fi/cellular mesh transitions. Record manual steps only where Android automation cannot perform them.

- [ ] **Step 2: Run the real Android matrix**

Use selected physical models/API versions over direct WireGuard and private DERP where supported. Inject packet delay/loss, decoder stalls, host/web restart, token expiry, CA rotation, and repeated reconnects. Verify no background remote control promise and no leaked held input.

- [ ] **Step 3: Add build wrapper and verify from a clean checkout**

`scripts/build-mobile-android.sh` must run dependency resolution, `flutter analyze`, shared tests, Android unit tests, and `flutter build apk/appbundle` using externally supplied signing inputs. It must not download secrets or bypass certificate validation.

Run: `bash scripts/build-mobile-android.sh`
Expected: versioned APK/AAB plus logs; unsigned local development mode is explicitly labeled, never release evidence.

- [ ] **Step 4: Record results without claiming production**

Write exact device/OS/engine/host revisions, codec/hardware path, network path, results, failures, and logs. Android release availability remains off until Task 17 thresholds and soak pass.

- [ ] **Step 5: Commit**

```bash
git add app/integration_test/android_device_test.dart scripts/build-mobile-android.sh docs/mobile-verification.md docs/mobile-controller.md
git commit -m "test: verify Android controller on physical devices"
```

### Task 12: iOS Native Decoder, Texture, Trust, and Secure Storage

**Files:**
- Create: `app/ios/Runner/Video/AnnexBParser.swift`
- Create: `app/ios/Runner/Video/H264Decoder.swift`
- Create: `app/ios/Runner/Video/VideoTexture.swift`
- Create: `app/ios/Runner/Video/VideoPlugin.swift`
- Create: `app/ios/Runner/Platform/SecureStorePlugin.swift`
- Create: `app/ios/Runner/Platform/LifecyclePlugin.swift`
- Modify: generated Xcode project/pod or SPM configuration only for platform floor, signing inputs, and plugins.
- Test: `app/ios/RunnerTests/AnnexBParserTests.swift`
- Test: `app/ios/RunnerTests/H264DecoderTests.swift`
- Test: `app/integration_test/ios_device_test.dart`

**Interfaces:**
- Implements: the same Task 8 `NativeVideoController`, Task 4 `SecureStore`, and lifecycle hooks as Android.
- Produces: `VTDecompressionSession` real-time H.264 decoding to `CVPixelBuffer` through a Flutter texture; Keychain storage and strict enrolled-CA trust.

- [ ] **Step 1: Pin iOS toolchain and write failing parser tests**

Record Flutter/engine, Xcode, Swift, iOS floor, dependency manager, and signing team inputs. Test Annex-B conversion, SPS/PPS format descriptions, access units, malformed NALs, and format changes against Task 1 fixtures.

- [ ] **Step 2: Verify parser tests fail**

Run: `cd app/ios && xcodebuild test -scheme Runner -destination 'platform=iOS Simulator,name=iPhone 16'`
Expected: FAIL because native parser/decoder types do not exist; simulator is only a unit-test destination.

- [ ] **Step 3: Implement VideoToolbox and texture lifetime**

Convert Annex-B NAL units to length-prefixed samples, create/update `CMFormatDescription` from SPS/PPS, decode in real-time mode, and publish retained `CVPixelBuffer` frames. Decoder callbacks never block WSS receipt; reset/dispose releases buffers and blocks dead-texture callbacks. Hardware failure is terminal/actionable, never software fallback.

- [ ] **Step 4: Implement Keychain, trust, IME, and lifecycle adapters**

Store bearer/host key/resume in Keychain with accessibility suitable for foreground use, never preferences. Validate private CA chain/hostname/validity/key usage on device, document any operator root-trust prerequisite, obscure app-switcher content where supported, and release input/reset decoder on background/suspension.

- [ ] **Step 5: Run native tests and physical decoder checks**

Run simulator unit tests, then install the signed development build on selected physical iPhones/iPads and run recorded H.264 decode, format/reset/disposal, Keychain, certificate rejection, and texture lifetime tests. Only the physical run satisfies decoder acceptance.

- [ ] **Step 6: Commit**

```bash
git add app/ios app/pubspec.yaml app/pubspec.lock docs/mobile-controller.md
git commit -m "feat: add iOS native video and platform bridge"
```

### Task 13: iOS Physical End-to-End Acceptance

**Files:**
- Modify: `app/integration_test/ios_device_test.dart`
- Create: `scripts/build-mobile-ios.sh`
- Modify: `docs/mobile-verification.md`
- Modify: `docs/mobile-controller.md`

**Interfaces:**
- Consumes: Tasks 9 and 12.
- Produces: signed iOS archive/export and physical-device functional evidence equivalent to Android.

- [ ] **Step 1: Execute the full physical scenario matrix**

Repeat Task 11 Step 1 cases on selected physical models/iOS versions, including committed Chinese composition, physical keyboard, clipboard Receive, lock/sleep, process termination, network transition, host/web restart, pairing revocation, and certificate rejection. Document reserved shortcuts and platform paste/screenshot limitations.

- [ ] **Step 2: Verify network and failure paths**

Run direct WireGuard and supported private-DERP paths. Inject loss/delay, decoder stalls, token expiry, CA replacement, and reconnect loops. Assert no TLS bypass, stale input/frame, or indefinite background-control claim.

- [ ] **Step 3: Add build wrapper and verify clean release export**

`scripts/build-mobile-ios.sh` runs shared analysis/tests and `flutter build ipa` using externally supplied team/provisioning/signing inputs; TestFlight/store publication is a separate authorized operation.

Run: `bash scripts/build-mobile-ios.sh`
Expected: signed IPA/archive and logs, or a clearly labeled unsigned development build that cannot pass release gates.

- [ ] **Step 4: Record evidence**

Record exact model/OS/engine/host revision, VideoToolbox path, network path, failures, and sanitized logs. Keep iOS release availability off until Task 17 passes.

- [ ] **Step 5: Commit**

```bash
git add app/integration_test/ios_device_test.dart scripts/build-mobile-ios.sh docs/mobile-verification.md docs/mobile-controller.md
git commit -m "test: verify iOS controller on physical devices"
```

### Task 14: Blocking HarmonyOS Engine and Decoder Spike

**Files:**
- Create: `docs/verification/harmonyos-flutter-spike.md`
- Create only in a disposable spike directory outside the product source: HarmonyOS minimal Flutter/native proof project.
- Test: spike-owned decoder/texture/TLS/storage test artifacts.

**Interfaces:**
- Consumes: Task 1 protocol fixtures and Task 8 required video contract.
- Produces: a pass/fail evidence record selecting exact Flutter engine source/revision, HarmonyOS NEXT/OpenHarmony API, DevEco/SDK, ArkTS/native decoder, texture API, secure storage, private CA, signing, and physical-device distribution path.

- [ ] **Step 1: Establish reproducible toolchain evidence**

Document exact engine provenance/license/maintenance, DevEco and SDK versions, build commands, emulator versus physical device identity, and generated project layout. Do not assume an official Flutter/HarmonyOS combination exists.

- [ ] **Step 2: Prove the native vertical path on a physical device**

Decode the recorded H.264 fixture through hardware, display through the selected Flutter texture registry, survive reset/dispose, establish strict private-CA HTTPS/WSS with Authorization headers, and read/write/delete a secret in platform secure storage. Measure any native pixel-upload fallback; zero-copy is not assumed.

- [ ] **Step 3: Prove packaging and installation**

Build, sign with external test credentials, install, launch, background/foreground, and uninstall on the selected physical HarmonyOS device. Record supported package type and operator distribution path.

- [ ] **Step 4: Make the gate decision**

If any mandatory engine/decoder/texture/TLS/storage/signing/device capability is unavailable, mark HarmonyOS blocked and stop Tasks 15-16; do not substitute a WebView or software decoder. If passed, update `docs/mobile-controller.md` with exact pinned choices and the approved `app/ohos/` or engine-required layout.

- [ ] **Step 5: Clean and preserve evidence**

Remove the disposable project/build intermediates and credentials; preserve only the sanitized spike report, selected lock/manifests if adopted, and final logs.

- [ ] **Step 6: Commit evidence**

```bash
git add docs/verification/harmonyos-flutter-spike.md docs/mobile-controller.md
git commit -m "docs: record HarmonyOS Flutter feasibility evidence"
```

### Task 15: HarmonyOS Native Decoder, Texture, Trust, and Secure Storage

**Files:**
- Create: selected Task 14 project path under `app/ohos/` or engine-required equivalent.
- Create: native H.264 parser/decoder, Flutter texture plugin, secure store, trust, lifecycle, and IME adapters in that layout.
- Test: native unit tests plus `app/integration_test/harmonyos_device_test.dart`.

**Interfaces:**
- Implements: the same Task 8 video contract, Task 4 secure storage, Task 6 lifecycle, and Task 7 committed-text IME behavior as other platforms.
- Produces: physical-device hardware H.264 display with strict CA and secure credential storage.

- [ ] **Step 1: Write failing native tests in the selected toolchain**

Reuse Task 1 Annex-B/media cases, format/reset/disposal, secure storage, strict TLS, and lifecycle tests. Commands must be the exact validated Task 14 commands, not guessed `hvigorw` invocations.

- [ ] **Step 2: Implement native decoder and texture bridge**

Use the Task 14-proven hardware decoder and texture API, bound buffers, prevent dead-texture callbacks, expose hardware/failed diagnostics, and fail visibly on decoder inability. Apply an approved measured pixel-upload path only if the spike selected it.

- [ ] **Step 3: Implement trust, storage, IME, and lifecycle adapters**

Use secure platform storage for bearer/host key/resume, full TLS validation, explicit clipboard actions, committed Unicode text only, release-all on background, and decoder reset/fresh generation on return.

- [ ] **Step 4: Verify tests fail before implementation**

Run the selected native unit-test command from Task 14.
Expected: FAIL because the HarmonyOS parser/decoder and platform adapters do not exist.

- [ ] **Step 5: Verify native tests on the physical device**

Run the selected unit and instrumented suites. Expected: PASS for hardware decode, texture lifetime, secure storage, CA rejection, IME, and lifecycle; emulator-only evidence is insufficient.

- [ ] **Step 6: Commit**

```bash
git add app/ohos app/integration_test/harmonyos_device_test.dart docs/mobile-controller.md
git commit -m "feat: add HarmonyOS native controller bridge"
```

### Task 16: HarmonyOS Physical End-to-End Acceptance

**Files:**
- Modify: `app/integration_test/harmonyos_device_test.dart`
- Create: `scripts/build-mobile-harmonyos.sh`
- Modify: `docs/mobile-verification.md`
- Modify: `docs/mobile-controller.md`

**Interfaces:**
- Consumes: Tasks 9, 14, and 15.
- Produces: signed installable HarmonyOS artifact and equivalent physical functional/network evidence.

- [ ] **Step 1: Execute the full physical scenario matrix**

Repeat Task 11's login/pairing/video/input/IME/clipboard/lifecycle/network/failure cases using selected physical models and OS/API versions. Document OS-specific paste, screenshot, keyboard, and background restrictions.

- [ ] **Step 2: Verify direct and relayed mesh paths**

Run direct WireGuard and supported private-DERP paths, injected loss/delay, restarts, token/CA rotation, reconnect, decoder recovery, and revocation. No emulator substitution.

- [ ] **Step 3: Add validated build wrapper**

Wrap only Task 14's exact engine/DevEco/SDK commands, shared analysis/tests, native tests, and signed package generation with external secrets. Verify clean installation and launch.

- [ ] **Step 4: Record evidence and retain release gate**

Record exact engine/device/OS/codec/network revisions and results. HarmonyOS availability remains off until Task 17 passes; a blocked Task 14 keeps this platform unreleased.

- [ ] **Step 5: Commit**

```bash
git add app/integration_test/harmonyos_device_test.dart scripts/build-mobile-harmonyos.sh docs/mobile-verification.md docs/mobile-controller.md
git commit -m "test: verify HarmonyOS controller on physical devices"
```

### Task 17: Regression, Release Thresholds, 72-Hour Soak, and Production Gate

**Files:**
- Modify: `benchmarks/manifest.toml` and/or add a native-specific manifest preserving existing browser benchmarks.
- Create: `docs/verification/native-release-gate.md`
- Create: `docs/verification/native-soak-72h.md`
- Modify: `docs/mobile-verification.md`, `docs/mobile-controller.md`, `README.md`, `README_CN.md`, `CLAUDE.md`
- Modify: release configuration only after every applicable gate passes and owner approval is recorded.

**Interfaces:**
- Consumes: all completed platform evidence, existing production acceptance rules, owner-approved numeric thresholds.
- Produces: final verified commit ID, device/network/performance/resource results, recovery evidence, rollout/rollback instructions, and explicit release-or-blocked decision per platform.

- [ ] **Step 1: Run full regression before release measurements**

Run:

```bash
cargo check --workspace
cargo test --workspace
cargo clippy --workspace --all-targets -- -D warnings
cargo fmt --all --check
bash tests/source_boundary.sh
bash tests/spike_config.sh
bash crates/fusion-desk-web/tests/web_security.sh
cd web-ui && npm ci --no-audit --no-fund && npm run build && npm test
cd ../app && flutter analyze && flutter test
```

Expected: PASS with no unrelated failing test ignored. Run packaging/lifecycle scripts when server/package changes affect them.

- [ ] **Step 2: Propose and obtain owner approval for numeric limits**

Before final measurements, record per-device-class and per-network thresholds for frame cadence, input-to-visible median/p95, reconnect time, memory growth, CPU/battery where measurable, and crash-free session behavior. Use physical baselines, label direct WireGuard and DERP separately, and keep unavailable measurements blocked. Do not invent thresholds after seeing final results.

- [ ] **Step 3: Measure final physical performance**

Use the existing 1920x1080 H.264 static-desktop-cursor workload plus interactive input scenarios, at least 10 reconnect samples and 300 frame-interval samples. Use an external observer for input-to-visible latency; never infer it from simulator FPS/decoder counters. Compare results against the preapproved limits.

- [ ] **Step 4: Run the 72-hour real-training soak**

Run each candidate platform through periodic real control sessions beside an identifiable training process for at least 72 monotonic hours. Sample CPU/RSS/bandwidth/latency/reconnect/log volume at 1h/6h/24h/48h/72h, inject a fusion-desk outage and recovery, and prove training continued. Any candidate code change restarts relevant acceptance and soak clocks.

- [ ] **Step 5: Finalize operator/release documentation and clean artifacts**

Document enrollment, CA installation, WireGuard prerequisites, login/pairing, signing, installation, lifecycle limitations, diagnostics, recovery, upgrades, rollback, and known unsupported features. Keep English/Chinese docs synchronized. Remove process data and credentials; retain final artifacts, evidence, and sanitized logs.

- [ ] **Step 6: Decide release status honestly**

Enable each platform only after its physical matrix, thresholds, soak, security regression, documentation, and owner approval pass. Otherwise leave it unavailable and record blockers. Browser and CrossDesk remain production paths until separate cutover approval. Do not claim end-to-end production completion for an unenabled or untested platform.

- [ ] **Step 7: Commit final evidence and docs**

```bash
git add benchmarks docs/verification docs/mobile-controller.md docs/mobile-verification.md README.md README_CN.md CLAUDE.md
git commit -m "docs: record native controller release evidence"
```

## Final Review Checklist

- Verify every public interface against Tasks 3-8 before cross-platform integration.
- Review all native channel calls for generation checks, bounded buffers, cleanup order, and sanitized logs.
- Confirm ACK behavior against Task 1 fixtures, not decoder queue behavior.
- Confirm token/host-key/resume storage locations and absence from source, preferences, logs, URLs, and build artifacts.
- Confirm no vendored-byte changes, network boundary expansion, hidden software decoder, automatic clipboard write, or unsupported feature exposure.
- Confirm every release claim names physical devices and verified revision; preserve blocked results instead of estimating them.
