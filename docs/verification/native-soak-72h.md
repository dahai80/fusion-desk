# Native controller 72-hour soak record

Status: NOT RUN. No native platform has passed its physical acceptance
gate, so no soak candidate exists. This placeholder records the soak
contract so the eventual run is comparable, and it must be replaced with
measured results before any release decision.

## Soak contract (per candidate platform)

- Workload: periodic real control sessions driving the controlled Mac,
  running beside an identifiable real-training process for at least 72
  monotonic hours. Training must continue independently of
  remote-desktop availability.
- Samples at 1h/6h/24h/48h/72h: CPU, RSS, bandwidth, session latency,
  reconnect count and time, log volume (sanitized; never screen content,
  typed text, clipboard content, credentials, tokens, or keys).
- Failure injection: one fusion-desk outage with recovery; evidence that
  training continued through it.
- Clock rule: any candidate code change restarts the relevant acceptance
  gates and the soak clock.

## Results

Empty by design. No numbers are estimated or projected.
