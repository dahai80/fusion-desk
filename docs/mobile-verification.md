# Mobile Controller Verification Record

Status: development verification only. This is not device acceptance and not
a production completion claim. Physical iOS/Android/HarmonyOS control, signed
releases, and the 72-hour real-training soak remain open acceptance gates.

Revision: task 9 of the shared Flutter controller plan, cut from commit
`8972e85` (native video bridge contract). Unit counts below refer to that
tree.

## What ran live (real gateway slice)

`app/integration_test/gateway_session_test.dart` runs against a private,
loopback-only stack (own relay, own `fusion-desk-web`, installed host binary,
throwaway password and certificates, temporary home). Nothing in the log or
in this record identifies a production deployment. Steps exercised end to
end on the real `fusion-desk-web` WSS path:

1. Password login through `NativeAuthClient` over HTTPS.
2. Pairing with the six-digit pairing code; identity stored in memory.
3. Direct connect with the fixed host control code.
4. Session bring-up: `SessionConnected`, encoder capability event, display
   geometry event, continuous stats events.
5. Clipboard: real macOS pasteboard changes on the host machine arrive as
   clipboard events and are cached client-side. The test writes a fresh
   unique marker every 500 ms across the wait window because the host only
   reports changes made after its clipboard syncer starts, and encoder init
   delays that start by an unpredictable amount. Four consecutive runs
   passed, each with its own marker observed on the wire.
6. Explicit disconnect and reconnect with the stored identity: no pairing
   challenge the second time.
7. Logout clears the stored identity.

Runs: `flutter test -d flutter-tester integration_test/gateway_session_test.dart`
— passed 4/4. A man-in-the-middle logging proxy on loopback confirmed the
clipboard event frames reached the client (diagnostic only, not part of the
product).

## What is unit-covered, not live

- Pre-`sid` media gating and host-key-change stop: covered by widget/unit
  tests in `app/test/` (Task 1 spike confirmed the WSS-frame contract).
- Remote pointer, keyboard, key bar, and touch gesture dispatch: covered by
  widget tests against fakes (`app/test/ui/`, 190 tests total, all green).
- Not-connected retry policy and pairing-or-direct connect flexibility:
  covered by coordinator unit tests.

## Results at this revision

- `flutter analyze`: no issues.
- `flutter test`: 190/190 passed.
- `cargo test -p fusion-desk-web`: 33/33 passed.
- Gateway slice: 4/4 passed (see above).

## Known behavior notes

- The host pins its clipboard sequence at session start and does not report
  pasteboard changes made before it. This matches the web controller and is
  upstream vendored behavior, not a Fusion regression.
- The host logs `session failed: the controller stopped acknowledging video`
  near the end of test sessions that do not ack video frames. This does not
  affect clipboard or control traffic in the slice and is expected for a
  client that consumes no video.
