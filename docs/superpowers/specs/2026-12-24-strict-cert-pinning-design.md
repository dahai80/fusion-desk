# Strict Certificate Pinning — Design (owner sign-off required)

Status: IMPLEMENTED 2026-12-24 (owner approved). Deviations from the
draft: the enrolled DER lives in the settings store (public key
material, no secrecy requirement) rather than the Keychain; a
hand-edited digest after verify drops the DER instead of pairing it
with the wrong certificate; the dedicated PinMismatch failure copy is
deferred - strict-mode mismatch surfaces as the generic connection
failure because Dart cannot distinguish handshake causes. Device gate:
mitmproxy with a trusted CA must fail against a pinned endpoint.

## Problem

The shared controller pins certificates in `app/lib/main.dart`
(`_PinnedOverrides`): `badCertificateCallback` compares the peer
certificate's SHA-256 with the configured `certSha256`. The callback
fires **only when platform trust validation fails** (self-signed,
untrusted CA, expired, hostname mismatch). A certificate that is valid
for a CA the device trusts but issued to a different identity is
accepted **without any fingerprint comparison** — the pin never runs.
An attacker holding (or a CA mis-issuing) a trusted certificate for the
gateway hostname passes today's "pinning".

Secondary gaps:

- WebSocket transport (`wss_transport.dart`) uses Dart sockets and
  inherits the same `HttpOverrides.global` behavior, so the gap applies
  to the session path as well as auth.
- There is no user-visible failure path: a pin mismatch silently
  surfaces as a generic connection failure.

## Goals

1. A configured pin must match the actual peer certificate **before any
   application data is sent**, regardless of platform trust outcome.
2. First enrollment (TOFU): when no pin is configured, the operator
   confirms out-of-band (existing fingerprint-verify flow in Settings)
   and the pin is stored.
3. Pin mismatch is loud: a distinct error state and copy, not a generic
   failure.
4. Rotation: an explicit, deliberate re-enrollment path (Settings →
   verify fingerprint → replace pin), protected by requiring an active
   authenticated session.

## Non-goals

- Certificate transparency, OCSP, or any online revocation.
- Pinning intermediate certificates or SPKI hashes of public CA chains
  (deployment TLS is operator-controlled; leaf DER pinning matches the
  existing stored `certSha256` format).
- Changing the web crate's server-side TLS configuration.

## Approach

Replace the trust-conditional check with an unconditional handshake
verification on both transports:

1. **Dart `HttpOverrides` path (auth + WSS).** Keep `HttpOverrides`
   but move the comparison into `badCertificateCallback` **plus** set
   `SecurityContext` so that platform-valid certificates are also
   verified: the callback alone cannot intercept certificates that pass
   platform trust. Concrete mechanism: custom
   `HttpClient` with `connectionFactory`/`SecurityContext` is not
   sufficient cross-platform; instead pin at the socket layer — wrap the
   `SecureSocket` in the existing `wss_transport.dart` TLS connect with
   an explicit `peerCertificate` check immediately after the handshake
   and before any frame is sent, closing the socket on mismatch. For
   the auth path (`package:http` or raw `HttpClient`), switch
   `badCertificateCallback` to always validate the pin, and add a
   post-handshake `request.certificate`/response socket check is NOT
   available on `HttpClient` — therefore the auth client moves onto the
   same explicit `SecureSocket.connect(onBadCertificate: never)` +
   manual TLS peer check used by the WSS transport, or (preferred,
   smaller) `HttpClient` with `badCertificateCallback` that **accepts
   nothing** and `SecurityContext.setTrustedCertificatesBytes(der)`
   loaded from the stored pin, making the platform itself enforce the
   pin: any certificate not matching the pinned DER fails handshake.
   This is the strictest available option and uses only public APIs.

2. **Peer identity, not just digest format.** Stored value stays
   SHA-256 hex of the leaf DER (`settingsCert`), so no migration is
   needed; enforcement changes from best-effort to structural.

3. **Failure surfacing.** New `SessionHostKeyChanged`-style UI state or
   a dedicated `PinMismatch` failure kind with copy: "The controller
   certificate does not match the one enrolled on this device. If the
   Mac operator re-enrolled, re-verify the fingerprint in Settings."
   Logged with host only, never cert contents.

4. **Rotation.** Settings already offers verify-fingerprint; extend it
   to overwrite the stored pin after showing the new fingerprint for
   explicit confirmation. Requires an authenticated session (expired
   session → login first) so a network attacker cannot push a new pin
   through the app.

## Test plan (TDD)

- Unit: strict client rejects a CA-valid certificate whose digest does
  not match the pin (adversarial server fixture).
- Unit: strict client accepts the pinned certificate regardless of CA
  trust (self-signed deployment path keeps working).
- Widget: pin mismatch produces the dedicated failure copy, not the
  generic one.
- Widget: rotation overwrite requires an authenticated session.
- Device: HTTPS interception (mitmproxy with a trusted CA) fails against
  a pinned endpoint — this is the acceptance gate the current code
  fails.

## Risks

- `SecurityContext.setTrustedCertificatesBytes` requires the pinned
  cert in DER; stored value is a hex digest, so enrollment must also
  store the DER bytes (Keychain/EncryptedSharedPreferences, same
  protection class as the token). Migration: re-enroll once; the app
  treats missing DER as "strict mode not yet enrolled" and falls back
  to digest-compare + visible warning banner, never silent.
- Vendored code is untouched; all changes stay in `app/lib` and native
  settings storage.
