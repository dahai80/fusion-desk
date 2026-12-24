# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Current State

This is a new, Apache-2.0-licensed repository for fusion-desk. The local working directory contains project guidance but no application source, dependency manifests, build scripts, or tests yet. Do not invent `cargo`, `bun`, `npm`, or service commands until the corresponding manifests and scripts exist. Record the actual commands here when those components land.

The implementation design is maintained outside this repository at `/Users/dahai/fusion/architecture/fusion-desk-archi-1219.md`. Read it before implementing product behavior. The design is dated 2026-12-19 and requires design approval before implementation.

## Product and Delivery

fusion-desk observes and controls an existing logged-in macOS Aqua console from Android, macOS, and Windows browsers, plus native Android/iOS controller apps under development in `app/` (shared Flutter frontend, native hardware decoding; see `docs/mobile-controller.md`). It targets long-running training workloads, not gaming, virtual sessions, pre-login access, or general device management.

The owner approved the cutover from CrossDesk to the native Flutter controller on 2026-12-24; production completion still requires real-device acceptance and a 72-hour run beside a real training workload, which remain tracked as open gates. A compiling tree, disabled feature, localhost-only demo, or passing unit tests alone is not completion. Keep training independent of remote-desktop availability.

## Intended Architecture

Use Airhand revision `7834ffd7855463e7c22e3084f14ab77ebc048b93` (version `0.5.3`, MIT) as the single reviewed source base. Preserve its MIT notices and keep reusable upstream modules identifiable and patchable. Do not combine Airhand with TailRemote, nnDesk, FreeRDP, MeshCentral, or other media/session stacks. Upstream behavior is statically reviewed only; its performance and stability remain unverified.

The three product components are:

- `fusion-desk-host`: headless macOS host separated from the upstream Tauri console. ScreenCaptureKit captures the existing console and cursor, VideoToolbox encodes H.264, CGEvent injects input, and NSPasteboard handles text clipboard. It retains pairing, revocation, reconnect, frame recovery, congestion control, permission handling, and a minimal local status/control surface.
- `fusion-desk-web`: Rust QUIC controller service and same-origin HTTPS/WSS web application on the controlled Mac. The browser uses WebCodecs, media workers, and canvas rendering. The service terminates the end-to-end session encryption, so it is a plaintext trust point and must run on the trusted controlled Mac.
- `fusion-desk-relay`: private Airhand relay on the controlled Mac, retaining host registration, pairing, session forwarding, resume tokens, and rate limits. Its MVP listener is loopback-only.

Android, macOS, and Windows browsers reach `fusion-desk-web` over Headscale/WireGuard. The web service connects to the relay over loopback; the macOS host connects to that same private relay. Host, web, and relay must build from one pinned revision and upgrade together because they share protocol/link code.

The intended MVP removes non-macOS hosts, Tauri playback, public STUN/hole punching, hosted relays, automatic updates, remote terminal, file transfer, power actions, virtual displays, USB/gamepad/microphone forwarding, and fleet administration. Native mobile controllers are being built in `app/` (Flutter + native Android/iOS decoders; HarmonyOS blocked per `docs/verification/harmonyos-flutter-spike.md`) and stay off until their physical-device, release, and soak gates pass. Prefer target-specific dependencies, feature flags, and thin patches over wholesale upstream deletion. Choose either pinned path dependencies or a vendored source tree after proving maintainability; do not maintain both patterns.

## Security and Network Boundaries

Never expose a new public service port. Do not use third-party relays, hosted controllers, cloud tunnels, or unapproved external egress. DERP carries the outer WireGuard connection; it is not a WebRTC TURN service.

Require non-empty web authentication, private HTTPS with explicit certificate enrollment, protected persistent controller identities, pinned relay certificate fingerprints, paired-device revocation, and visible active-controller state. Limit Headscale ACLs to approved devices and the destination port. Production listeners must be mesh-only or loopback-only; a `0.0.0.0` listener requires an enforced interface/ACL design.

Secrets, identity keys, tokens, certificates, and private keys stay on deployment hosts and out of source control. Disable upstream GitHub update checks/downloads and other unapproved egress. Keep H.264 available across supported browsers; do not require HEVC or AV1.

## Implementation Order

1. Run a disposable, privately deployed spike of the pinned unmodified upstream on a non-production profile; prove macOS capture/input and all three browser classes.
2. Establish the minimal Fusion source boundary and reproducible same-revision host/web/relay builds with meaningful tests.
3. Implement the private production profile: mandatory authentication, HTTPS, protected identities, pinned trust, restricted listeners, ACL configuration, disabled egress, and auditable logs.
4. Deliver focused browser UX, pairing/revocation, diagnostics, permission guidance, and bilingual user-facing documentation where needed.
5. Run real-device, network, security, failure-recovery, and 72-hour workload acceptance. Record latency, CPU, memory, bandwidth, disconnects, recovery, and evidence that training survives remote-desktop failure. Cut over only with explicit owner approval after every gate passes.

Resolve final private port assignments, certificate enrollment, authentication adapter, source-boundary strategy, and browser support through implementation verification rather than assumptions. If Airhand proves unsuitable, reopen the architecture review instead of introducing an unreviewed hybrid.

## Repository Conventions

- English-only GitHub operations, code comments, logs, errors, and event payloads. `README.md` is English-only; `README_CN.md` holds Chinese documentation.
- Keep each component independently buildable and testable, with single-component and single-test commands documented beside the full-suite commands once implemented.
- Follow the host language's established formatter and linter settings. Match upstream style inside retained modules; keep Fusion adapters thin.
- No docstrings. Use four-space-multiple indentation where the language permits it. Add structured operational logging to new lifecycle, network, authentication, and failure-handling paths.
- For new browser UI, use React, Tailwind CSS, shadcn/ui or a comparably designed component library, and `lucide-react`; support dark mode and neutral, restrained design tokens.
- `fusion-remote` remains deployment/configuration-only. Do not place application source there or modify other Fusion projects from this repository.
