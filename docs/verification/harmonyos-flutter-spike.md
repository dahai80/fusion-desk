# HarmonyOS Flutter feasibility spike

Status: BLOCKED — the mandatory capability set for a native HarmonyOS
controller is not available in the current environment. Tasks 15-16
(HarmonyOS implementation) are stopped per the plan's gate rule. No WebView
or software-decoder substitution is proposed.

## Engine provenance and maintenance

- The only maintained Flutter/HarmonyOS combination is the OpenHarmony-SIG
  fork `flutter_flutter` on Gitee
  (https://gitee.com/openharmony-sig/flutter_flutter), currently released on
  a `3.22.0-ohos` base (Flutter 3.22 / Dart 3.4). It is community-SIG
  maintained, not a Google release channel.
- The shared controller pins Flutter `3.50.3` / Dart `3.14.3`
  (see `docs/mobile-controller.md`). No HarmonyOS engine revision matches
  that pin, and the fork's release cadence lags Google's by multiple
  versions. Adopting HarmonyOS would mean a second SDK pin, a second
  dependency lock, and revalidation of every shared Dart surface against
  Dart 3.4 semantics.
- Engine-level risks recorded by the SIG: Skia has no HarmonyOS port, so
  rendering depends on the Impeller/Vulkan migration path; embedders must
  implement NAPI platform views and a VSync waiter for frame pacing.

## What the gate requires that is not available

1. Toolchain: DevEco Studio and the HarmonyOS SDK are not installed on the
   development machine; the spike could not generate, build, or launch an
   `app/ohos/` proof project, so no build commands or project layout were
   recorded from execution.
2. Physical device: Steps 2-3 of the task mandate a physical HarmonyOS NEXT
   device for hardware decode through the selected texture registry,
   reset/dispose survival, strict private-CA HTTPS/WSS with Authorization
   headers, secure storage round-trip, external signing, install/launch/
   uninstall, and background/foreground behavior. No such device is
   attached; none of this evidence exists.
3. Native vertical path: hardware H.264 decode on HarmonyOS would use the
   AVPlayer/CodecClient (OH_AVCodec) surface bound to a Flutter external
   texture. The fork's external-texture support for OH_NativeXComponent
   pixel upload exists in the SIG tree but its zero-copy status and
   per-frame cost were not measured here; zero-copy is explicitly not
   assumed.
4. Secure storage and private CA: HarmonyOS asset-store and network-stack
   behavior with a private CA chain, hostname/validity/key-usage checks,
   and Authorization headers were not executed and remain unverified.

## Gate decision

HarmonyOS is BLOCKED for implementation. The block lifts when all of the
following are true and the spike is re-run to a pass:

- a pinned `flutter_flutter` revision whose Dart level can build the shared
  `app/` code (or an accepted decision to fork the shared code for a lower
  Dart level),
- DevEco Studio plus the HarmonyOS SDK on a build machine,
- a physical HarmonyOS NEXT device for the decode/texture/TLS/storage/
  signing/installation proof.

Re-run this spike from scratch when the gate inputs exist; do not resume
Tasks 15-16 from this document.
