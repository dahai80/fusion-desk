# Native Controller Protocol Evidence

## Scope and revision

This is protocol evidence for the Flutter controller implementation, not mobile-device or production acceptance. The pinned upstream revision is `7834ffd7855463e7c22e3084f14ab77ebc048b93` (Airhand 0.5.3). No vendored source was modified.

The 2026-12-21 web probes ran on the existing macOS test machine: Apple Silicon, Darwin 25.6.0, macOS 26.6.2 (25G83). They used an isolated `fusion-desk-web` process, loopback-only TCP, a one-day private test certificate with hostname verification and an independently checked leaf SHA-256 fingerprint, and a pinned but non-listening loopback relay address. No real console credentials, screen contents, clipboard contents, identity keys, or session tokens are included here. The temporary test service and secrets were removed after the probe.

The older native observations below are explicitly attributed to the existing 2026-12-19 report (`docs/verification/spike-2026-12-19.md`). They are not presented as new 2026-12-21 mobile evidence.

## Protocol boundary

A native controller keeps the existing `/ws` JSON and binary protocol. Bearer authentication to `fusion-desk-web` is a separate layer and never replaces Airhand pairing.

The first `connect` command carries the client-selected `ch`, `code`, `clipboard`, `resume`, `hostKey`, `pairing`, and `settings`. For the first native release:

- `audio` is `false`;
- `settings.codec` is H.264;
- only stream zero is admitted;
- the client retains the paired host public key and the current resume token, if one exists;
- JSON commands with an `id` are correlated to replies; input messages without an `id` do not have a reply.

An example sanitized command shape, not an observed live pairing message:

```json
{
  "type": "connect",
  "ch": 7,
  "code": "<operator-supplied-code>",
  "clipboard": true,
  "resume": null,
  "hostKey": null,
  "pairing": "<operator-supplied-code>",
  "settings": {
    "codec": "h264",
    "fps": 30,
    "bitrateKbps": 8000,
    "maxShort": 720
  },
  "audio": false
}
```

The console may forward binary media before the `connect` reply containing `sid`. The chosen channel therefore cannot depend on `sid`. Incoming binary data is `ch u32 little-endian | media packet`. A media packet has at least 24 bytes:

| Bytes | Meaning |
| --- | --- |
| 0 | kind: 1 video, 2 cursor, 3 audio |
| 1 | flags |
| 2 | codec: 0 H.264, 1 H.265, 2 AV1 |
| 3 | declared header length |
| 4..7 | sequence, unsigned 32-bit little-endian |
| 8..9 | width, unsigned 16-bit little-endian |
| 10..11 | height, unsigned 16-bit little-endian |
| 12 | stream |
| 16..23 | capture timestamp, unsigned 64-bit little-endian microseconds |

Payload starts at the declared header length. Reject lengths below 24 or greater than the packet. An unknown codec does not produce a decodable video header and must never be guessed as H.264. Its valid packet structure still receives an ACK.

The exact deterministic H.264, extended-header, malformed-length, sequence-wrap, unknown-codec, pre-`sid`, and ACK bytes are in `crates/fusion-desk-web/tests/fixtures/native-console-protocol.json`. The accompanying Rust test executes those contracts. These bytes pin the wire format; they are not fabricated captures of a Flutter session.

## ACK and keyframe behavior

ACK bytes are exactly `1 | sid u32 LE | sequence u32 LE | stream u8` (10 bytes). Coalesce for 8 milliseconds, sending the latest sequence per stream. ACK when a structurally valid video packet arrives, including unknown codecs and frames that native admission subsequently drops. Do not wait for native queue insertion, decoding, or painting.

Before `sid` is known, retain the latest pending sequence per stream and send it after the `connect` reply supplies `sid`. Request a keyframe no more often than once per 500 milliseconds per stream. Clear pending ACKs and timers on disposal.

The console retains a 4 MiB maximum JSON message, a 1024-message/32 MiB outbox, 15-second ping, 45-second idle timeout, and 64 connecting-call bound. Native transport bounds must not silently enlarge this boundary.

## Observed native pairing and recovery

The existing 2026-12-19 test-Mac spike observed a real relay connection, first pairing, end-to-end handshake, matching safety code, controller-to-host and host-to-controller text clipboard round trips, 231 video frames, VideoToolbox H.264 hardware encoding, and `KickAll` producing `Bye(Kicked)`. Its `e2e-roundtrip` process ultimately failed the separate audio assertion (`e2e.rs:543`, zero audio packets); that failed result remains recorded and is not relabeled as a pass.

Its real `e2e-reconnect` test passed host stop/start, relay kill/restart after a detected outage, and control-code rotation. This is host/relay recovery evidence, not a web-service restart.

On 2026-12-21 the pinned upstream executable handshake tests also passed:

```text
cargo test --manifest-path vendor/airhand/Cargo.toml -p airhand-link --lib secure::tests::a_different_host_key_needs_pairing_again -- --exact
1 passed; 0 failed

cargo test --manifest-path vendor/airhand/Cargo.toml -p airhand-link --lib host::session::tests::kicked -- --exact
1 passed; 0 failed
```

The identity test observes a changed host key producing `HostKeyChanged`, a wrong pairing code producing `PairingFailed`, and the correct code pairing the new identity. It does not authorize automatic trust of the new key. The host-session test observes `CodeChanged` revocation producing a terminal `Bye(CodeChanged)` for both known and paired admissions. Together with the real native `KickAll` trace, these pin revocation and host-key behavior without storing credentials.

The controller maps `codeNotFound`, `rateLimited`, `invalidCode`, `kicked`, `hostKeyChanged`, pairing failures, and `peerIncompatible` to terminal, user-visible states with no automatic retry. `notConnected`, `serverLost`, `serverUnreachable`, and `consoleLost` retry every 5 seconds without consuming the ordinary 30-attempt budget. `hostOffline` waits for a host-online notification or a 60-second check without consuming that budget. Other retryable failures use capped 1/2/4/8-second delays, at most 30 attempts. These rules come from the pinned client and protocol implementation, not a claim that Flutter already implements them.

## Real WSS authentication and web restart

The 2026-12-21 probe sent TLS 1.3 WebSocket Upgrade requests to the actual hardened `fusion-desk-web` router. It verified the certificate hostname and the expected leaf fingerprint; no trust bypass was used. Values below are observed HTTP results, with credential and token material omitted:

| Request | Before restart | After restart |
| --- | --- | --- |
| No authentication | 401 | 401 |
| Correct HTTPS Basic credentials | 101 Switching Protocols, session issued | 101, new session issued |
| Unsupported `Authorization: Bearer` | 401 | 401 |
| Arbitrary unrelated cookie | 401 | 401 |
| Session cookie issued before restart | 101 Switching Protocols | 401 |

This proves that the current service accepts Basic on the native WSS Upgrade request and invalidates in-memory browser sessions across a web restart. It also proves that native bearer authentication does not yet exist; Task 2 must add it without enabling URL bearer tokens or changing Airhand pairing semantics. The probe used Node's client-side TLS/WebSocket request support, not an Android, iOS, or HarmonyOS physical client.

## Verification limits

`cargo test -p fusion-desk-web --test protocol_fixtures` (6 passed) and `cargo test -p fusion-desk-web --test auth` (9 passed) pass for this task. The initial isolated workspace baseline failed compiling the host's path-mounted clipboard module because nested `clipboard/image.rs` was not found at the host module's expected path. Commit `6ecab5f` corrected the host adapter to mount the unchanged upstream source directory; no vendored bytes changed. The subsequent full `cargo test --workspace` passed, including 130 host unit tests (14 ignored), 9 web authentication tests, 6 protocol fixture tests, and 4 web security tests.

No physical Android/iOS/HarmonyOS device, native hardware decoder, real mobile mesh path, release build, 72-hour soak, or production cutover is covered by this document. CrossDesk remains the production path.
