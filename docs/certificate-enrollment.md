# Certificate enrollment and trust

## Trust chain overview

- **Relay certificate** — self-signed by the relay on first start into
  its state dir. Its SHA-256 fingerprint is printed at startup and
  pinned into `web.toml` (`relay_fingerprint`). TOFU is refused by the
  web console: the fingerprint must be pinned before the console
  starts. Rotate by regenerating the relay cert and updating the pin.
- **Web console certificate** — issued for the console's HTTPS
  listener. Controllers connect over the mesh URL, so a private CA or
  a per-host certificate both work.

## Controller enrollment (Android / macOS / Windows Chrome)

1. Copy the console certificate (public cert only) to the controller
   over the mesh — never over a public channel.
2. Trust it:
   - **Android**: Settings → Security → Install a certificate → CA
     certificate. Chrome then validates the console without warnings.
   - **macOS**: double-click the `.crt`, add to the login keychain,
     then set it to Always Trust for SSL.
   - **Windows**: double-click → Install Certificate → Current User →
     Trusted Root Certification Authorities.
3. Open `https://<host-mesh-ip>:<web-port>` in Chrome and log in with
   the console password. The session cookie is HttpOnly, Secure,
   SameSite=Strict, expires server-side (30 min idle / 12 h absolute).

Never import the relay state dir, the web TLS key, or the console
password onto a controller — only the public console certificate
travels.

## Revocation

- Remove a controller's access by changing the console password
  (restart the web service afterwards; all sessions are in memory and
  die with the process) and, if the device is compromised, by issuing
  a new console certificate and re-enrolling the remaining devices.
- Pairing codes for controllers are created and revoked on the host
  console (fusion-desk host settings); revocation requires
  authenticated confirmation in the UI.
