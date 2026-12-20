# fusion-desk competitive assessment (internal, honest)

Date: 2026-12-20. Method: `benchmarks/run.sh` (deterministic collection) +
`benchmarks/analyze.py` (deterministic statistics) + `benchmarks/manifest.toml`
(condition and comparator definitions). Results: `benchmarks/results/<rev>/`.

## What was measured

fusion-desk 0.1.0-dev @ rev 71aa928, relay + vendored server on loopback,
conditions per manifest (1920x1080, h264, static-desktop-cursor, loopback).

| metric | median | p95 | 95% CI | n |
|---|---|---|---|---|
| reconnect_ms | 56.15 | 57.0 | [54.5, 56.5] | 10 |
| cpu_percent | 0.0 | 0.0 | [0.0, 0.0] | 58 |
| rss_mb | 7.44 | 7.44 | [7.44, 7.44] | 58 |
| bandwidth_mbps | 2.05 | 2.05 | [2.05, 2.05] | 1 |

Known measurement limitations (stated, not hidden):

- `bandwidth_mbps` uses lo0 interface counters over the sampling window; other
  loopback traffic on the machine during the window is included. Machine was
  otherwise idle; treat as an upper bound.
- `cpu_percent`/`rss_mb` sample the relay and its vendored server child, the
  always-on components between sessions, with no client connected — this is the
  idle baseline, not load behavior. The capturer (host) requires Aqua-session
  TCC and is not part of this headless run.
- `reconnect_ms` measures relay kill-to-listener-again on its UDP port, which
  bounds the server-side share of reconnect latency; client-side rejoin is not
  included.

## What was NOT measured, and why

- **CrossDesk (production comparator)**: production path on the owner's
  machines. Measuring it requires a dedicated window that cannot destabilize
  the live environment (Task 8). Blocked, per manifest `blocked-production`.
- **Browser alternatives (device matrix)**: requires the owner's Android /
  Windows devices with real Chrome; emulation is not a substitute (Task 8).
  Blocked, per manifest `blocked-devices`.
- **frame_interval_ms, input_to_visible_ms**: not locally measurable without
  the Task 8 rig (status-socket proxy / high-speed camera). Not estimated —
  the analyzer rejects unlabelled estimates and none were produced.

## What can be claimed

Only the measured rows above, for fusion-desk, under loopback conditions.
No leadership claim against any comparator is supported by this document.

## Design-level properties (not benchmark evidence)

These are properties of the architecture, not measurements: private-mesh-only
transport (no third-party relay, no cloud tunnel, no public port), pinned-cert
TOFU refusal, hardened session auth (sliding 30 min / absolute 12 h, TLS-gated
Basic, same-origin logout), fail-closed config validation, MIT licensing with
fully vendored upstream, launchd lifecycle with owner-private file modes. They
differentiate fusion-desk from commercial products at the design level, but
they are not performance results and are not claimed as such.

## Acceptance status

Comparative measurement gates remain open until Task 8 supplies the CrossDesk
window and the device matrix. This document is the honest interim record.
