# Operations runbook

## Daily

- `bash start.sh status` — all three services should report running
  (the host only after an operator started it on the console).
- `bash start.sh logs relay|web|host` — stream logs.

## Recovery

| Symptom | Check | Action |
|---|---|---|
| Web console unreachable | `start.sh status`; `lsof -nP -iTCP:<port> -sTCP:LISTEN` | `start.sh restart web`; verify `etc/web.toml` paths |
| Relay down | relay.log; `lsof -nP -iUDP:<port>` | `start.sh restart relay`; confirm `bin/airhand-server` exists |
| "loopback" refusal at startup | listen address in config | listen must be 127.0.0.1 or the mesh IP — never 0.0.0.0 |
| Console refuses to start: "password is required" | `etc/web.toml` | set `password`; restart |
| "fingerprint ... not pinned" | `etc/web.toml` | copy the fingerprint the relay printed at startup |
| Controller shows certificate error | cert expiry / new cert | re-export the console cert, re-trust on the device |
| Host shows no controllers | pairing revoked? host running? | re-pair on the host console; `start.sh restart host` after TCC grants |
| Training job active | none — remote desktop is independent | the host never restarts the machine or other services |

## Upgrades

1. `bash tests/package.sh && bash tests/lifecycle.sh` on the build host.
2. Copy the new tarball to the target host over the mesh (scp).
3. `bash scripts/install-local.sh <tarball>` — previous release is
   preserved under `~/.fusion-desk/versions/`.
4. `bash start.sh restart relay web`.
5. Roll back: `cp -R ~/.fusion-desk/versions/<old>/bin/* ~/.fusion-desk/bin/`
   and restart.

## Log rotation

Logs are append-only 0600 files. Trim or archive them periodically:

```bash
# keep the last 10 MiB of each log
for f in ~/.fusion-desk/var/logs/*.log; do
    tail -c 10485760 "$f" > "$f.tmp" && mv "$f.tmp" "$f" && chmod 600 "$f"
done
```

## Hygiene

- Never commit `etc/*.toml` (real hosts), `var/` contents, or any
  fingerprint-adjacent private key. Only `*.example.toml` travel.
- After any certificate rotation, update the pinned fingerprint in
  `etc/web.toml` before restarting the web console.
