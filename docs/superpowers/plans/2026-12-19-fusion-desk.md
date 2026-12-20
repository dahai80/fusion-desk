# fusion-desk 0.1.0 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver and verify a private, Airhand-derived macOS remote console for Android/macOS/Windows Chrome without displacing production CrossDesk prematurely.

**Architecture:** One pinned Airhand protocol/source revision supplies a headless macOS host, loopback relay, and same-origin HTTPS/WSS web controller on the controlled Mac. Headscale/WireGuard is the only external path. Thin Fusion-owned adapters harden authentication, lifecycle, deployment, and focused browser UX.

**Tech Stack:** Rust/Tokio/QUIC, ScreenCaptureKit, VideoToolbox, CGEvent, React/TypeScript/Vite, Tailwind CSS, shadcn/ui, lucide-react, WebCodecs, shell/launchd.

**Spec:** `/Users/dahai/fusion/architecture/fusion-desk-archi-1219.md`

## Global Constraints

- Upstream source: `https://github.com/sqlpxc/airhand`, version `0.5.3`, commit `7834ffd7855463e7c22e3084f14ab77ebc048b93`, MIT.
- Controlled host is macOS only; control the existing logged-in Aqua console.
- Browser controllers: Android Chrome, macOS browser, Windows Chrome.
- No third-party relay, hosted controller, cloud tunnel, or new public port.
- Relay listens on loopback; browser traffic uses existing Headscale/WireGuard and private DERP.
- H.264 is mandatory; HEVC/AV1 must never be required.
- Mandatory non-empty authentication, explicit relay fingerprint pinning, protected persistent identity, pairing/revocation, visible active controllers.
- No automatic updates, telemetry, remote terminal, arbitrary file transfer, power actions, virtual/privacy display, USB/gamepad/microphone in MVP.
- Secrets, certificates, keys, pairing data, and private addresses never enter source control.
- CrossDesk stays operational until all gates pass; owner separately approves cutover and `0.1.0` release.
- Training continues when remote desktop fails.
- GitHub, source comments, logs, errors, and event payloads are English-only. `README.md` is English; `README_CN.md` may be Chinese.
- Four-space-multiple indentation where applicable, no docstrings, structured operational logging.
- Do not modify study checkouts or unrelated project source. Deployment ACL/registry changes use their owning repository after separate authorization boundary review.
- Build host, web, and relay from one revision and upgrade together.
- No claim of competitive leadership without reproducible same-environment evidence.

## Review Focus

- Unauthenticated or stale-session access: fresh credentials, revocation, origin, and expiry must reject old/cross-origin requests.
- Android touch/IME/codec variability: H.264 and Chinese text must work without desktop-only assumptions.
- Lock/display/network transitions: no stuck modifiers, phantom input, stale control code, or silent capture failure.
- Interrupted process/network: bounded backoff, clean shutdown, session resume/re-pair behavior, and no training-process impact.
- Long idle/control sessions: memory/file-descriptor growth, reconnect storms, and disk growth must stay within measured budgets.

---

### Task 1: Audited Source Import and Baseline

**Files:**
- Create: `vendor/airhand/` from the pinned upstream revision
- Create: `scripts/import-airhand.sh`
- Create: `scripts/check-source-boundary.sh`
- Create: `docs/upstream.md`
- Create: `third_party/AIRHAND-LICENSE`
- Create: `third_party/NOTICE`
- Test: `tests/source_boundary.bats` or `tests/source_boundary.sh`

**Interfaces:**
- Produces: `AIRHAND_REVISION=7834ffd7855463e7c22e3084f14ab77ebc048b93` in `upstream.env`; one reproducible vendor import; `scripts/check-source-boundary.sh` exits nonzero on revision/license drift.
- Consumes: reviewed read-only checkout at `/Users/dahai/harness/airhand`; does not modify it.

- [ ] **Step 1: Write failing source-boundary tests**
  Assert exact revision, MIT license checksum/content, required `crates/airhand-proto`, `crates/airhand-link`, `client/src-tauri`, `web`, `server`, no nested `.git`, no study-checkout absolute paths, and no secret material.
- [ ] **Step 2: Run tests and verify missing-tree failure**
  Run: `bash tests/source_boundary.sh`
  Expected: FAIL naming missing vendored source.
- [ ] **Step 3: Implement deterministic import**
  Use `git -C /Users/dahai/harness/airhand archive <revision>` into a new empty staging directory, inspect archive paths, then atomically install `vendor/airhand`; never execute upstream scripts during import. Keep Fusion files outside the upstream tree where practical and maintain `patches/` only when an adapter cannot live outside.
- [ ] **Step 4: Import source, preserve notices, record SHA-256 manifest**
  Do not import native mobile apps, hosted deployment examples, updater release artifacts, or upstream Git history. Preserve upstream source license headers and provide MIT license verbatim.
- [ ] **Step 5: Run source tests and commit**
  Run: `bash tests/source_boundary.sh`
  Expected: PASS.
  Commit: `chore: import audited Airhand source base`

### Task 2: Disposable Upstream Feasibility Gate

**Files:**
- Create: `scripts/spike-upstream.sh`
- Create: `scripts/verify-spike.sh`
- Create: `docs/verification/spike-2026-12-19.md`
- Test: existing upstream offline tests plus `tests/spike_config.sh`

**Interfaces:**
- Produces: measured build/runtime feasibility, named real-device blockers, go/no-go evidence. No production replacement.
- Consumes: Task 1 source import.

- [ ] **Step 1: Write failing configuration tests**
  Assert spike uses private loopback relay, explicit non-production runtime directory, no updater invocation, H.264 preference, bounded logs, and never changes CrossDesk processes/configuration.
- [ ] **Step 2: Run config test before script exists**
  Run: `bash tests/spike_config.sh`
  Expected: FAIL missing script.
- [ ] **Step 3: Implement inspected build/run wrapper**
  Commands: root `cargo test`, `cargo test -p airhand-link --no-default-features`, `cargo test` in `web`, `npm test` in `client`, `cargo test --lib` in `client/src-tauri`. Use pinned toolchain/dependency lockfiles and isolated `CARGO_TARGET_DIR`/runtime state.
- [ ] **Step 4: Execute offline suites and fix/report failures**
  Every failing test is diagnosed. General upstream defect: file an English upstream issue before maintaining a Fusion patch.
- [ ] **Step 5: Run private native E2E**
  Build relay and `examples/headless_host.rs`; run ignored `e2e_roundtrip`, `e2e_reconnect`, `mac_move_to_center`, and capture tests from the logged-in console with permissions. Record skips explicitly; a skip is not a pass.
- [ ] **Step 6: Exercise browser spike and dispose state**
  Verify real available browser classes, record unsupported/unavailable devices without fabrication, stop spike processes, remove temporary credentials/media/test data, retain final logs/report.
- [ ] **Step 7: Commit feasibility evidence**
  Commit: `test: record private upstream feasibility`

### Task 3: Product Workspace and Headless macOS Host

**Files:**
- Create: `Cargo.toml`, `crates/fusion-desk-host/Cargo.toml`, `crates/fusion-desk-host/src/main.rs`
- Create: `crates/fusion-desk-host/src/config.rs`, `runtime.rs`, `status.rs`
- Modify: `vendor/airhand/client/src-tauri/examples/headless_host.rs` only if necessary, tracked as a narrow patch
- Create: `config/host.example.toml`
- Test: `crates/fusion-desk-host/tests/config.rs`, `tests/host_lifecycle.sh`

**Interfaces:**
- Consumes: Airhand `HostService::start(hub, HostCode)` and `status::new_hub()` exposed by the pinned host library.
- Produces: `fusion-desk-host --config <path>`; loopback-only status socket; status events `permissions`, `pairing`, `controllers`, `connection`, `revision`; SIGTERM graceful shutdown.

- [ ] **Step 1: Write failing config/lifecycle tests**
  Cover loopback relay requirement, missing/non-secure state directory, absent status socket, non-macOS compile guard, duplicate startup, SIGTERM, English errors, no updater/native-controller initialization.
- [ ] **Step 2: Run tests and verify missing binary**
  Run: `cargo test -p fusion-desk-host`
  Expected: FAIL unresolved crate/binary.
- [ ] **Step 3: Implement host adapter using upstream headless seam**
  Do not duplicate SCK/VideoToolbox/CGEvent code. Supply isolated config/status state; enable only macOS host dependencies and required capture/input/clipboard features. Add local status/control socket with restrictive permissions.
- [ ] **Step 4: Add permission and active-controller reporting**
  Surface Screen Recording/Accessibility denial separately from transport failure; expose pairing and connected-controller identifiers without secrets.
- [ ] **Step 5: Run tests plus real host smoke**
  Run: `cargo test -p fusion-desk-host && bash tests/host_lifecycle.sh`
  Expected: PASS, including real capture/input where permission is available.
- [ ] **Step 6: Commit**
  Commit: `feat(host): add headless macOS console service`

### Task 4: Relay-Only Private Transport

**Files:**
- Create: `crates/fusion-desk-relay/` or pinned thin binary wrapper around upstream `server`
- Create: `config/relay.example.env`
- Create: `scripts/check-listeners.sh`
- Test: `tests/relay_private.sh`, upstream relay/link tests

**Interfaces:**
- Produces: `fusion-desk-relay --config <path>`; fixed loopback UDP endpoint, certificate fingerprint output to protected log, no public address observation/STUN/direct-public negotiation.
- Consumes: same Task 1 Airhand protocol/link revision as host/web.

- [ ] **Step 1: Write failing listener/routing tests**
  Assert `0.0.0.0`, `::`, and public UDP 4433 are rejected; loopback accepted; host direct/public path disabled; matching protocol revision enforced.
- [ ] **Step 2: Run and verify current unsafe-default failure**
  Run: `bash tests/relay_private.sh`
  Expected: FAIL on missing/unsafe production profile.
- [ ] **Step 3: Implement thin relay configuration**
  Set explicit `AIRHAND_LISTEN=127.0.0.1:<allocated-private-port>`, persistent private cert paths supplied at deployment, and relay-only host/controller connect options. Keep source patch minimal if env configuration is insufficient.
- [ ] **Step 4: Verify actual sockets and relay-only session**
  Use `lsof`/`netstat` and protocol connection evidence; test no public UDP listener and reconnect after relay restart.
- [ ] **Step 5: Commit**
  Commit: `feat(relay): enforce loopback-only private transport`

### Task 5: Hardened Web Controller and Authentication

**Files:**
- Create: `crates/fusion-desk-web/src/main.rs`, `config.rs`, `auth.rs`, `security.rs`
- Reuse/wrap: `vendor/airhand/web/src` and shared protocol code
- Create: `config/web.example.env`
- Test: `crates/fusion-desk-web/tests/auth.rs`, `security.rs`, `tests/web_security.sh`

**Interfaces:**
- Produces: same-origin HTTPS/WSS service on `100.64.0.2:<allocated-private-port>`; required password-file/secret environment, expiring random server-side sessions, `Secure; HttpOnly; SameSite=Strict` cookie, persistent identity path, required `AIRHAND_SERVER_FP`, loopback `AIRHAND_SERVER`.
- Consumes: Task 4 relay and existing Airhand browser WebSocket semantics.

- [ ] **Step 1: Write failing authentication/security tests**
  Cases: empty/missing password fails startup; password never logged; random session secret; idle/absolute expiry; logout; password rotation invalidates sessions; failed-login delay/rate limit; secure cookie; foreign Origin and cross-site WebSocket rejected; CSRF/state-changing endpoint protection; security headers; identity permissions; missing relay pin/listener mismatch fails closed.
- [ ] **Step 2: Run against upstream defaults**
  Run: `cargo test -p fusion-desk-web`
  Expected: FAIL proving optional password/TOFU are not accepted.
- [ ] **Step 3: Implement minimal hardening adapter**
  Prefer random session identifiers held in memory with expiry over upstream deterministic password-derived cookie. Preserve upstream Basic login compatibility only inside protected HTTPS login endpoint; no secrets in URLs.
- [ ] **Step 4: Enforce private listener and TLS**
  Bind exactly configured mesh address, not wildcard; require deployment cert/key and explicit relay fingerprint; no generated unenrolled production certificate fallback.
- [ ] **Step 5: Run security/integration tests**
  Include live curl/WebSocket negative tests and WebSocket authenticated session through real relay/host.
- [ ] **Step 6: Commit**
  Commit: `feat(web): harden private browser controller`

### Task 6: Focused fusion-desk Browser Experience

**Files:**
- Create: `web-ui/package.json`, `web-ui/src/App.tsx`, `components/`, `lib/`, worker/media modules reused from pinned `client/src`
- Create: `web-ui/tailwind.config.*`, shadcn configuration
- Test: `web-ui/tests/*.test.ts`, `web-ui/e2e/*.spec.ts`

**Interfaces:**
- Consumes: Task 5 authenticated same-origin WebSocket protocol and Airhand media/input semantics.
- Produces: Fusion-branded responsive console, pairing/connect/disconnect, active-controller/permission status, diagnostics, keyboard/touch/IME/clipboard controls, H.264 capability fallback, dark mode.

- [ ] **Step 1: Write failing UI/protocol tests**
  Cover pointer coordinates after scale, right-click, wheel, modifier release on blur/disconnect, touch drag/pinch/scroll, IME composition (no duplicate Latin/Chinese), clipboard permission denial, H.264 unsupported state, reconnect state, and accessible buttons.
- [ ] **Step 2: Run tests before UI exists**
  Run: `npm test --prefix web-ui`
  Expected: FAIL missing application.
- [ ] **Step 3: Build focused React/Tailwind/shadcn/lucide UI**
  Reuse tested upstream worker, WebCodecs, jitter/input logic rather than rewriting protocol. Neutral Zinc/Slate tokens, restrained Indigo accent, rounded/shadow system, full dark mode, responsive Android controls.
- [ ] **Step 4: Add operator diagnostics and safe controls**
  Show host/transport/codec/latency/reconnect state and local permission guidance. No remote terminal/files/power/privacy display. Pairing revocation requires authenticated confirmation.
- [ ] **Step 5: Run unit/build and real browser E2E**
  Run: `npm test --prefix web-ui && npm run build --prefix web-ui`
  Then Playwright Chromium desktop/mobile emulation plus real-device manual checks; emulation does not substitute for Android/Windows acceptance.
- [ ] **Step 6: Commit**
  Commit: `feat(ui): deliver focused browser console`

### Task 7: Packaging, Lifecycle, and Operations

**Files:**
- Create: `scripts/build.sh`, `scripts/package-macos.sh`, `scripts/install-local.sh`, `start.sh`
- Create: `packaging/launchd/*.plist`, `config/*.example.*`
- Create: `docs/deployment.md`, `docs/certificate-enrollment.md`, `docs/operations.md`, `README_CN.md`
- Modify: `README.md`
- Test: `tests/package.sh`, `tests/lifecycle.sh`

**Interfaces:**
- Produces: versioned macOS package containing same-revision host/web/relay/UI, non-secret examples, launchd lifecycle, log rotation, upgrade/rollback commands, explicit permission/certificate enrollment.
- Consumes: Tasks 3–6 binaries and private configuration.

- [ ] **Step 1: Write failing package/lifecycle tests**
  Assert binaries/UI present, revision consistency, no dev updater, no secrets/runtime identities in package, shell syntax, idempotent install, service start/stop/restart, log permissions, and rollback preservation.
- [ ] **Step 2: Run and verify missing package failure**
  Run: `bash tests/package.sh && bash tests/lifecycle.sh`
  Expected: FAIL missing artifacts.
- [ ] **Step 3: Implement reproducible build/package and supervised services**
  Never overwrite production CrossDesk or training jobs. Use separate service names/runtime directories. No privileged AWDL helper or updater.
- [ ] **Step 4: Document only commands that now exist**
  Document Android/macOS/Windows certificate trust, Headscale-only URL, pairing/revocation, recovery, known reboot/sleep limitations, evidence/log locations.
- [ ] **Step 5: Install non-production profile and verify lifecycle**
  Verify actual listeners, HTTPS, logs, clean restart, and retained host identity. Clean temporary test identities/certs after evidence capture.
- [ ] **Step 6: Commit**
  Commit: `build: add private macOS deployment lifecycle`

### Task 8: Security, Recovery, and Device Acceptance

**Files:**
- Create: `scripts/acceptance/run.sh`, modular browser/network checks
- Create: `docs/verification/device-matrix.md`, `security.md`, `recovery.md`
- Test: automated security/recovery suite plus recorded real-device runs

**Interfaces:**
- Produces: pass/fail evidence for spec §11 items 1–10 and 13, with explicit blocked items rather than implied passes.
- Consumes: installed Task 7 package.

- [ ] **Step 1: Encode acceptance checks and expected evidence**
  Each check records timestamp, device/browser/build, action, expected result, actual result, and log/metric artifact. No screenshot reading; logs and structured measurements are authoritative.
- [ ] **Step 2: Run macOS and Windows Chrome matrix**
  Mouse, right-click, scroll, keyboard/modifiers, clipboard, Chinese text, multi-display if available, reconnect.
- [ ] **Step 3: Run Android Chrome matrix**
  Touch/drag/scroll/scale/soft keyboard/Chinese IME; verify negotiated H.264 and successful decoding without HEVC/AV1.
- [ ] **Step 4: Run permission and session-transition tests**
  Deny/grant Screen Recording and Accessibility; lock/unlock; sleep/wake without promising remote wake; reboot limitation; stuck-key prevention.
- [ ] **Step 5: Run network/security tests**
  Direct WireGuard and forced private-DERP outer path; unapproved mesh device/port denied through owning Headscale ACL config; public listener scan; authentication/expiry/revocation; egress capture during startup/session/restart.
- [ ] **Step 6: Verify failure recovery and CrossDesk health**
  Kill/restart only fusion-desk processes, interrupt relay/web/network, verify bounded recovery and no training impact. Confirm production CrossDesk remains usable; do not cut over.
- [ ] **Step 7: Fix every failure and rerun affected plus regression suites**
  No accepted red tests. Upstream issues/patches documented.
- [ ] **Step 8: Commit final evidence scripts/reports**
  Commit: `test: complete device and security acceptance`

### Task 9: Reproducible Competitive Assessment

**Files:**
- Create: `benchmarks/manifest.toml`, `benchmarks/run.sh`, `benchmarks/analyze.py`
- Create: `docs/verification/competitive-assessment.md`
- Test: `tests/benchmarks.sh`

**Interfaces:**
- Produces: reproducible measurements for fusion-desk and legally installable relevant competitors on identical host/controller/network/workload; explicit feature/license/privacy comparison separately from measured performance.
- Consumes: passing Task 8 build; CrossDesk baseline and other competitors only where installation does not destabilize production.

- [ ] **Step 1: Define metrics before running**
  Median/p95 input-to-visible latency, glass-to-glass where measurable, frame cadence, reconnect time, CPU/RSS, bandwidth, 30-minute stability, Android/desktop input completeness, mesh/DERP behavior, authentication/private deployment, license/maintenance. Fixed resolution/codec/workload and repeated samples.
- [ ] **Step 2: Write failing result-validation tests**
  Reject missing samples, unequal conditions, unlabelled estimates, or claims of leadership where a comparator was not measured.
- [ ] **Step 3: Implement deterministic collection/analysis**
  Use code for aggregation/confidence intervals; do not infer benchmark results with language judgment.
- [ ] **Step 4: Measure and fix fusion-desk weaknesses**
  Compare at minimum production CrossDesk and the strongest practically testable browser alternative. Keep vendor advertised numbers labelled unverified, never evidence.
- [ ] **Step 5: Publish honest internal assessment**
  “Leading” only on dimensions with measured/reproducible evidence; unresolved gaps remain release blockers against the owner’s comprehensive-leadership requirement.
- [ ] **Step 6: Commit**
  Commit: `test: add reproducible competitive assessment`

### Task 10: 72-Hour Training Workload Soak and Release Candidate

**Files:**
- Create: `scripts/soak.sh`, `scripts/collect-metrics.sh`
- Create: `docs/verification/soak-72h.md`, `docs/verification/release-gate.md`
- Create: `CHANGELOG.md`
- Test: `tests/soak.sh`

**Interfaces:**
- Produces: continuous >=72-hour evidence, release-gate checklist, final verified commit identifier. Does not create a release.
- Consumes: Tasks 8 and 9 passing candidate.

- [ ] **Step 1: Write failing soak-validation tests**
  Require monotonic >=72 hours, real identifiable training process, periodic control sessions, CPU/RSS/bandwidth/latency/reconnect/log-volume samples, injected fusion-desk outage, and uninterrupted training evidence.
- [ ] **Step 2: Start candidate beside real workload**
  Do not invent a training job or substitute sleep for training. Use existing owner workload when present; if none exists, mark gate blocked rather than claim completion.
- [ ] **Step 3: Inject remote-desktop failure during soak**
  Stop/restart fusion-desk services and interrupt network; prove training PID/progress continues and remote access recovers within measured target.
- [ ] **Step 4: Monitor checkpoints and repair regressions**
  Checkpoint at 1h/6h/24h/48h/72h. Any candidate code change restarts relevant acceptance and soak clock; preserve logs.
- [ ] **Step 5: Run final full verification**
  Source/unit/integration/UI/package/security/device/competitive/soak checks all green. Verify CrossDesk still operational.
- [ ] **Step 6: Clean temporary artifacts and prepare release candidate**
  Remove temporary creds, test media, caches not needed for reproduction; retain final binaries/logs/reports. Update English/Chinese docs and changelog with actual results.
- [ ] **Step 7: Commit release candidate without tagging/releasing**
  Commit: `docs: record 0.1.0 release candidate acceptance`
- [ ] **Step 8: Request owner acceptance**
  Present evidence, remaining limitations, comparative results, and exact verified commit. Wait for explicit approval before cutover, tag `v0.1.0`, GitHub release, or retirement of CrossDesk.

## Plan Self-Review

- Spec coverage: source strategy (Tasks 1–3), slices 1–5 (Tasks 2, 3–7, 8–10), security §7 (Tasks 4–5, 8), browser/macOS §8 (Tasks 3, 6), acceptance §11 items 1–10/13 (Task 8), 11–12 (Task 10).
- Type/interface consistency: one vendored revision and `upstream.env`; host/web/relay names and explicit private endpoints flow through build/package/acceptance.
- Review focus: auth/Task 5, Android/Task 6+8, transitions/Task 8, interruptions/Task 8+10, resource growth/Task 10.
- Open implementation values deliberately resolved during Tasks 4–5: private ports and cert paths, then recorded in config/docs/registry-owner change; no wildcard fallback.
- Evidence rule: skipped/unavailable real devices or absent real training workload block final completion; they are never reported as passing.
