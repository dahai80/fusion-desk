# Flutter Native Controllers Design

Status: Proposed
Date: 2026-12-21
Approach selected by owner: Flutter shared frontend, existing WSS gateway, native video decoding

## Intent

Add native iOS, Android, and HarmonyOS controller applications for fusion-desk. The applications control the existing logged-in macOS console through the private Headscale/WireGuard mesh. They do not turn phones into controlled hosts.

Flutter reduces duplicated UI and session code. It does not replace platform media, certificate, input, lifecycle, signing, or distribution work. The existing browser controller remains supported.

## Success criteria

- One shared Dart application provides connection setup, session state, protocol parsing, gestures, input mapping, settings, diagnostics, and English/Chinese UI.
- Physical iOS and Android devices can authenticate, connect to a real fusion-desk Mac over WireGuard, display H.264 video through native hardware decoding, control mouse and keyboard input, commit Chinese IME text, synchronize text clipboard, and recover from interruption.
- HarmonyOS is released only after its selected Flutter engine, native decoder, texture bridge, private CA trust, signing, and physical-device behavior pass the same functional gates.
- Existing macOS host, relay, web controller, certificate boundary, and browser UI keep working.
- No public listener, third-party relay, hosted controller, automatic updater, disabled TLS verification, or unapproved egress is introduced.
- Training jobs on the controlled Mac continue independently of controller availability.
- Production completion requires physical-device evidence and the repository's existing real-training soak gate. Compilation, simulator tests, WebView demos, or disabled features do not count.

## Non-goals

- Android, iOS, or HarmonyOS as controlled hosts.
- Replacing the Airhand session or media stack with another remote-desktop protocol.
- Direct Flutter-to-relay QUIC, pairing, E2EE identity, or resume-token implementation.
- Public Internet access or moving the plaintext web controller off the trusted Mac.
- Audio, microphone forwarding, file transfer, multi-display, virtual display, terminal, privacy mode, game controls, HEVC, or AV1 in the first native release.
- A WebView wrapper presented as the native implementation.
- Automatic application updates.

## Constraints

- `fusion-desk-web` remains on the controlled Mac and remains the Airhand QUIC controller and plaintext trust point.
- Native applications connect only to its HTTPS/WSS listener through the private mesh.
- Relay access remains loopback-only between web, relay, and host on that Mac.
- CrossDesk remains the production path until all existing cutover gates pass and the owner approves cutover.
- Vendored Airhand bytes are not modified to build the Flutter application. Protocol fixtures and adapters live outside `vendor/` unless a deliberate upstream import updates them.
- Secrets, private keys, identity material, console passwords, tokens, and real deployment certificates never enter source control.
- Source comments, logs, errors, GitHub artifacts, and `README.md` remain English-only. `README_CN.md` carries Chinese product documentation.
- Native applications use explicit logging without screen contents, typed text, clipboard contents, credentials, tokens, or private keys.

## Approaches considered

### Selected: Flutter plus existing WSS gateway plus native decoding

The shared Dart frontend uses the existing `/ws` console protocol. A common video interface delegates H.264 decoding and presentation to Swift, Kotlin, and HarmonyOS native implementations.

This preserves the deployed security boundary and avoids porting Airhand QUIC/E2EE to Dart. Its main cost is three native media bridges and platform lifecycle work.

### Rejected as final product: Flutter shell plus WebView

This reuses the browser UI quickly but keeps WebCodecs, WebView, DOM input, and browser lifecycle dependencies. It does not establish native decoder or texture support and leaves iOS and HarmonyOS browser capabilities as product dependencies. It may be used only as a separately labeled compatibility experiment, not as acceptance evidence.

### Rejected for first release: Flutter plus Rust Airhand controller direct QUIC

This could remove the WSS hop but would move controller identity, pairing, encrypted sessions, resume, congestion, UDP behavior, and FFI lifecycle onto every phone. It creates a second deployment topology and substantially increases security and mobile networking scope.

## Functional scope

First release supports:

- One configured Mac controller endpoint and one active desktop session.
- Native password login, explicit logout, session expiry, and reauthentication.
- Host control-code lookup plus the existing host pairing-code challenge, safety-code display, and host-key-change handling; native bearer authentication does not replace Airhand host pairing.
- H.264 Annex-B video, stream zero, including resolution changes and keyframe recovery.
- Fit-to-screen display, pinch zoom, pan, and correct remote coordinate mapping.
- Trackpad-style touch input: move, click, double-click, right-click, drag, and two-finger scroll.
- Physical keys, modifiers, and a small macOS shortcut toolbar.
- Local IME composition with only committed Unicode text sent remotely.
- User-initiated text clipboard send and explicit remote clipboard receive; no silent clipboard polling.
- Connection state, reconnect, keyframe requests, bounded queues, decoder recovery, and actionable errors.
- English and Simplified Chinese UI, light/dark system themes, and accessibility labels.

Unsupported codecs, audio packets, extra streams, file messages, and unsupported commands must be handled explicitly rather than guessed or silently treated as H.264.

## Architecture

```text
Shared Dart application
  views and localization
  session coordinator and lifecycle state
  native authentication client and secure token storage abstraction
  WSS console protocol and binary codec
  touch, keyboard, IME, and clipboard semantics
  metrics and sanitized diagnostics
                         |
              NativeControllerPlatform
          /              |               \
 iOS Swift plugin   Android Kotlin    HarmonyOS ArkTS/native
 VideoToolbox       MediaCodec         selected native decoder
 Flutter texture    SurfaceTexture     Flutter texture bridge
 Keychain           Keystore           platform secure storage
 network trust      network trust      network trust
                         |
               HTTPS / WSS to Mac
              fusion-desk-web /ws
                         |
             loopback relay + macOS host
```

The Dart session coordinator owns connection generations. Every socket callback, decoder callback, key release, queued input event, and reconnect result carries a generation and is discarded when stale. This prevents old sessions from injecting input or frames into a new connection.

Platform conditionals belong in dependency injection and plugin implementations, not throughout widgets or protocol code.

## Source layout

The implementation will add a focused `app/` Flutter project without changing the Rust workspace or Vite application:

```text
app/
  lib/
    main.dart
    src/auth/
    src/protocol/
    src/session/
    src/input/
    src/video/
    src/platform/
    src/ui/
  test/
  integration_test/
  ios/
  android/
  ohos/                    # only if the selected engine uses this layout
scripts/
  build-mobile-ios.sh
  build-mobile-android.sh
  build-mobile-harmonyos.sh
docs/
  mobile-controller.md
  mobile-verification.md
```

The exact HarmonyOS project layout and script entry point are confirmed by the toolchain spike before application scaffolding. No second copy of the Airhand protocol implementation is added under `vendor/`.

## Authentication and connection lifecycle

The current web service accepts TLS-only Basic credentials and issues an in-memory HttpOnly cookie. That browser behavior is not suitable as a hidden native dependency.

Add a versioned native authentication contract to `fusion-desk-web`:

- `POST /api/native/v1/login` accepts a UTF-8 password over HTTPS and returns a cryptographically random bearer token, expiry, and protocol version.
- Tokens are stored only as hashes in server memory, have idle and absolute expiry, and are revoked by logout, password rotation, or service restart.
- `POST /api/native/v1/logout` revokes the presented token.
- WSS upgrade accepts the native bearer token using the WebSocket authorization mechanism supported by the selected client. If cross-platform header support fails the spike, use a short-lived, single-use WSS ticket rather than putting a reusable token in a URL.
- Existing browser Basic/cookie authentication remains unchanged.
- Native endpoints receive the same security headers, listener restrictions, request-size limits, rate limiting, and sanitized operational logging as browser routes.
- The token goes into Keychain, Android Keystore-backed storage, or the HarmonyOS equivalent. It is never written to ordinary preferences or logs.

The native protocol version is negotiated before session creation. Incompatible versions fail visibly and never fall back to unencrypted or unauthenticated transport.

Native authentication and Airhand host pairing are separate gates. The user supplies the host control code and, when requested, its pairing code. The application preserves the host public key and any server-issued resume credential in protected storage, displays the session safety code, and refuses automatic reconnection after `hostKeyChanged`. These values belong to the existing Airhand session layer; they are not replaced by the web bearer token. The protocol spike must capture a real first pairing, subsequent reconnect, service restart, host-key change, and revocation to pin the exact `ConnectOptions` behavior before UI implementation.

## WSS and media protocol

The Dart transport implements the existing console protocol documented in `vendor/airhand/crates/airhand-link/src/console.rs` and the media packet format in `airhand-proto`:

- JSON commands and replies retain camelCase fields, command IDs, ordering, timeouts, and bounded pending calls.
- Incoming binary messages begin with `ch u32 little-endian`, followed by an Airhand media packet.
- Media headers honor their declared header length, minimum length, kind, flags, codec, sequence, dimensions, stream, and capture timestamp.
- Outgoing video acknowledgements use `1 | sid u32 LE | seq u32 LE | stream u8`, coalesced at the same 8 ms cadence as the browser client.
- Acknowledgement follows the existing browser semantics: coalesce the packet sequence as soon as a structurally valid video packet is received, including unsupported codecs or frames that will be dropped. Packets arriving before the `connect` reply retain the latest sequence per stream and are acknowledged when `sid` becomes known. Do not delay acknowledgement for native queue admission, decoding, or Flutter painting; native queue bounds and keyframe recovery provide backpressure instead.
- The client requests a keyframe on initial subscription, decoder reset, unrecoverable decode failure, and resume, with a 500 ms per-stream request gap.
- Socket outbox, decoder input, pending calls, and retained frames have explicit byte/count limits. Overload closes or resets the affected path visibly instead of growing memory indefinitely.
- Unknown codecs and malformed packets produce counters and sanitized diagnostics. Unknown video is never guessed as H.264.

The first release requests H.264 and stream zero. Audio and unsupported streams are acknowledged or discarded according to protocol requirements without creating decoders.

Shared golden fixtures are generated from the pinned Rust implementation and consumed by Dart tests. They cover JSON commands/events, little-endian boundaries, extended media headers, malformed lengths, keyframes, resolution changes, acknowledgements, and sequence wrap behavior.

## Native video interface

A narrow platform interface owns decoder and texture lifetime:

```text
prepare(surface size) -> texture id
start(H.264 configuration)
submit(sequence, capture timestamp, Annex-B payload)
reset()
requestKeyframe signal
resize(width, height)
statistics()
dispose()
```

### iOS

Swift converts Annex-B NAL units to length-prefixed samples, builds and updates `CMFormatDescription` from SPS/PPS, decodes using `VTDecompressionSession` in real-time mode, and publishes `CVPixelBuffer` frames through a Flutter texture implementation. Decoder callbacks do not block the WSS receive path. Pixel buffers are retained only as required by Flutter and released on reset/dispose.

### Android

Kotlin configures `MediaCodec` for H.264 with a `SurfaceTexture`-backed output surface and registers the texture with Flutter. Input buffers use monotonic presentation metadata derived for ordering only; capture timestamps remain protocol data. Codec flush/recreate behavior covers keyframe recovery and format changes. Release order prevents decoder callbacks from referencing dead textures.

### HarmonyOS

The toolchain spike selects an engine and documents the exact native decode and texture APIs before production implementation. ArkTS or native code adapts H.264 output to that engine's texture registry. If zero-copy texture output is unavailable, a measured native pixel upload fallback may be proposed with memory, CPU, frame-rate, and latency evidence; it is not assumed acceptable automatically.

Hardware H.264 decoding is mandatory for a supported native release. If the hardware decoder cannot be initialized or recovered, video stops with an actionable unsupported-device or decoder-error state; the application must not silently continue through software decoding. A diagnostic must identify the active decoder path. Any future software fallback is a separate owner-approved feature with its own CPU, memory, battery, latency, and device-eligibility gates.

## Input and IME

The shared input mapper transforms viewport coordinates into normalized remote coordinates after fit, zoom, and pan. Events outside the displayed video do not generate clicks. Tests cover portrait, landscape, device pixel ratio, aspect-ratio changes, and safe areas.

Touch gestures use a deterministic state machine. A gesture cannot simultaneously zoom the local viewport and drag the remote pointer. Opening a menu, disconnecting, changing session generation, or backgrounding releases all held keys and buttons.

The native text-input bridge presents a hidden accessible input connection near the active remote input location. Composition stays local and visible above the shortcut bar. Only committed text is sent as text input; composing pinyin, candidate selection, emoji, cancellation, focus loss, and stale composition events must not leak into another click location or session. Clipboard paste is not used to implement typing.

Physical keys use stable logical key mappings and explicit down/up state. Reserved system shortcuts that cannot be captured are documented and offered through the shortcut toolbar where possible.

## Clipboard and privacy

Clipboard synchronization is opt-in per session. Sending local text requires a user action and reads the current local clipboard only at that action. The existing Airhand session pushes remote text changes but has no fetch-current-clipboard request, so this design adds no host or gateway clipboard protocol.

The Dart session keeps only the most recent remote text for the active connection, with the existing protocol size limit, a visible availability indicator, and no persistent clipboard history. The Receive action copies that latest cached text to the OS clipboard on every supported platform; an event does not itself write the OS clipboard. An empty event clears availability. Disconnect, logout, session-generation change, or process death clears the cache. There is no on-demand freshness claim, background clipboard polling, automatic clipboard write, or file clipboard support. If no remote text has arrived, Receive reports that no text is available.

Connection setup shows the mesh endpoint and certificate trust state. Settings and diagnostics exclude screen contents, input text, clipboard data, authorization headers, tokens, and passwords. Operating-system screenshots and app-switcher previews are obscured where the platform supports it, with remaining platform limitations documented.

## TLS and private PKI

Each controller enrolls only the console CA/public certificate using the existing enrollment process. Relay private state, web TLS private keys, host identities, and console passwords are never embedded in an application package.

The TLS implementation validates the full chain, hostname, validity period, and key usage. There is no trust-all callback, certificate bypass build flag, or TOFU fallback. CA removal or server certificate replacement fails closed and provides a re-enrollment path.

The implementation must verify private CA behavior on physical devices, including Android network security configuration, iOS installed/root certificate trust limitations, and the selected HarmonyOS networking stack. Device VPN/WireGuard installation and CA installation are operator prerequisites, not permissions the application silently grants itself.

## Application lifecycle and networking

- Foreground: normal session and input behavior.
- Background: release held input immediately; stop video submission and decoder work where required by the OS.
- Return: revalidate authentication, reconnect WSS, establish a fresh session generation, request a keyframe, and reset decoder state before accepting frames.
- Network transition: bounded exponential backoff with jitter, cancellation on logout/dispose, and no parallel reconnect loops.
- iOS suspension and Android/HarmonyOS process termination are treated as normal conditions; no promise of indefinite background remote control is made.
- WireGuard/DERP remains outside the application transport implementation. The application reports reachability without confusing mesh failure, TLS failure, authentication failure, and host offline states.

## UI structure

```text
Connection
  Mac endpoint / enrollment status / Connect / Settings

Session
  native video texture
  connection and decoder status
  zoom/pan surface
  shortcut bar and IME composition area
  clipboard and disconnect controls

Diagnostics
  protocol/app versions
  mesh reachability and authentication state
  codec, resolution, FPS, decode time, queue depths
  reconnect/reset counters and exportable sanitized log
```

Fusion-owned Flutter UI uses designed reusable controls and `lucide` icons. It follows restrained neutral color tokens, four-space indentation, responsive spacing, accessible focus/contrast, and dark mode. It does not reproduce the entire upstream browser feature set.

## Verification

### Shared automated tests

- Dart unit tests for protocol codecs, authentication state, session generations, reconnect backoff, queue bounds, keyframe throttling, coordinate mapping, gestures, and IME commit semantics.
- Rust tests for native login/logout/token expiry/revocation, WSS authorization, browser-auth compatibility, request limits, and security headers.
- Golden protocol compatibility tests against the pinned Rust fixtures.
- Flutter widget tests for connection, session, error, expiry, localization, and dark-mode states.
- Existing Rust, web, source-boundary, packaging, and lifecycle tests remain required for server changes.

### Platform integration tests

- Decoder tests feed recorded synthetic H.264 fixtures and verify format changes, reset, disposal, and texture lifetime.
- Physical-device tests cover authentication, certificate rejection, H.264 display, input, Chinese composition, clipboard, lock/unlock, background/foreground, Wi-Fi/cellular mesh transitions, and process death.
- Each platform runs direct WireGuard and private-DERP network paths where supported by the deployment.
- Tests include packet delay/loss, decoder stalls, host restart, web restart, token expiry, CA rotation, and repeated reconnects.

### Production evidence

The final matrix records physical model, OS/API version, Flutter engine revision, host revision, codec path, network path, and results. Frame interval and input-to-visible latency use a real-device/external-observer method; values are never inferred from simulator FPS or decoder counters.

Before the physical-device test stage, the implementation plan must define owner-approved numeric pass/fail thresholds for frame cadence, input-to-visible median and p95 latency, reconnect time, and memory growth. The existing repository defines measurement methods and the 72-hour duration, but not these numeric limits. Thresholds must be fixed per device class and network path before results are collected; missing measurements remain blocked rather than estimated. Direct WireGuard and private-DERP results are reported separately, with any different threshold explicitly justified by measured baseline evidence. These limits are release evidence requirements, not performance claims made by this design.

The selected applications must pass the repository's existing 72-hour real-training soak expectation, including memory stability, recovery, logs, and proof that training continued. A simulator or emulated Pixel test is not physical-device evidence. HarmonyOS remains unreleased until its equivalent evidence exists.

Reconnect behavior preserves the existing Airhand session policy. Network and console loss use bounded exponential retry with session-generation guards. `codeNotFound`, `rateLimited`, `invalidCode`, `kicked`, `hostKeyChanged`, pairing failures, and peer-version incompatibility stop automatic retries and require user-visible recovery. A native process restart must not silently repeat a rejected pairing or changed-host-key decision.

## Build and release

Packaging scripts wrap validated toolchains; they do not replace native implementation:

- iOS: pinned Flutter/Dart and Xcode, CocoaPods or SPM as selected, development signing, TestFlight/release export, and documented team/provisioning inputs.
- Android: pinned Flutter/Dart, Gradle/JDK/Android SDK, ABI matrix, APK/AAB signing through external secret inputs, and installation tests.
- HarmonyOS: pinned engine/DevEco/SDK, ArkTS/native build, signed HAP/App Pack as applicable, and physical-device installation.
- CI runs shared analysis/tests and available compilation checks. Physical-device gates and signing remain explicit release stages.

Versions and lockfiles are committed where appropriate. Signing material comes from CI or operator secret stores, never repository files. Build logs and test artifacts exclude credentials.

## Rollout and rollback

1. Land protocol fixtures and native authentication behind existing private listener rules; verify browser compatibility.
2. Prove shared Dart WSS/session behavior against a real test Mac.
3. Complete Android physical-device vertical slice.
4. Complete iOS physical-device vertical slice.
5. Resolve HarmonyOS engine and decoder spike, then implement its vertical slice.
6. Expand lifecycle, network, security, and soak verification.
7. Publish operator enrollment, installation, recovery, and known-limitation documentation.

Each application is independently feature-flagged by release availability, not by silently disabling a feature inside a claimed release. Browser controllers and CrossDesk remain available. Rolling back a mobile release does not require rolling back host training workloads; incompatible server authentication changes must be backward compatible or explicitly versioned.

## Builder decisions

The builder may choose state-management and native Flutter plugin libraries after checking maintenance, platform support, binary-size impact, and license compatibility. Pin the selected versions and record them in the implementation plan.

The builder may choose exact widget composition, internal Dart module names, platform test framework details, and CI job decomposition without changing the protocol or security boundaries.

The HarmonyOS engine/version, minimum iOS/Android/HarmonyOS versions, device matrix, final decoder texture API, and distribution channels require evidence from the corresponding spikes and are recorded before implementation of those platform stages.

## Builder decisions

The builder may choose state-management and native Flutter plugin libraries after checking maintenance, platform support, binary-size impact, and license compatibility. Pin the selected versions and record them in the implementation plan.

The builder may choose exact widget composition, internal Dart module names, platform test framework details, and CI job decomposition without changing the protocol or security boundaries.

The builder must define clipboard cache bounds, error-copy wording, stale-event tests, and decoder-failure diagnostics from the behavior specified above. These are implementation details, not new product behavior.

The HarmonyOS engine/version, minimum iOS/Android/HarmonyOS versions, device matrix, final decoder texture API, and distribution channels require evidence from the corresponding spikes and are recorded before implementation of those platform stages.

## Open product decisions

The selected architecture and clipboard/decoder behavior need no further product choice. Release timing, store accounts, signing identities, supported device models, minimum OS versions, and numeric performance/resource thresholds remain owner approval decisions. The implementation plan must propose the threshold matrix using measured baselines and must not start the final acceptance soak until the owner approves those limits.
