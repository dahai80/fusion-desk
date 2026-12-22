# Operations runbook

## Daily

- `bash start.sh status` — all three services should report running
  (the host only after an operator started it on the console).
- `bash start.sh logs relay|web|host` — stream logs.

## Web account

- The web console has one account. Set `username` and a strong initial
  `password` in `etc/web.toml`. With no `username`, the browser uses
  `admin` and legacy Basic clients can still use any username. Setting it
  explicitly enforces the name on both paths.
- The sign-in form lets the browser's password manager save credentials.
  The app stores no password in browser storage. Signing out removes
  the session and saved username cookies. Remove saved passwords in
  the browser if the device is no longer trusted.
- Change the password under **Settings → General → Web account**. The
  service must be able to replace `web.toml` in its directory. A successful
  change removes the initial `password`, saves a salted Argon2id
  `password_hash` and disconnects all browsers. Failure to replace the
  file leaves the active password and sessions unchanged.
- To recover a forgotten password or roll back to an older version
  without hash support, use trusted local access to replace
  `password_hash` with a new strong `password` in the private configuration.
  Keep only one of these keys. Restart the web service and sign in again.
  This is separate from host pairing and relay credentials.
- Reverse proxies must preserve the original Host or set X-Forwarded-Host
  and connect to the HTTPS listener. POST requests to sign in, sign out
  or change the password require a matching HTTPS Origin.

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
