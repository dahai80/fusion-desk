# fusion-desk

Private observation and control of an existing logged-in macOS desktop from Android, macOS, and Windows browsers.

## Status

The repository is being initialized. No application source or runnable release is available yet.

The planned design uses the reviewed, MIT-licensed Airhand 0.5.3 source base with a headless macOS host, a private relay, and a browser controller service on the controlled Mac. Access stays within the existing Headscale/WireGuard network. H.264 is the initial browser interoperability baseline.

The production target is reliable remote observation and intervention beside long-running training jobs. Completion requires real-device acceptance and a 72-hour workload run; it does not mean replacing CrossDesk before every acceptance gate passes and the owner approves cutover.

## Security

The MVP requires mandatory authentication, private HTTPS, protected controller identities, relay certificate pinning, device pairing and revocation, restricted private listeners, and disabled unapproved external egress. The browser controller service terminates end-to-end session encryption and must run on the trusted controlled Mac.

Secrets, certificates, and private keys must remain on deployment hosts and must never be committed.

## License

fusion-desk is licensed under the Apache License 2.0. See [LICENSE](LICENSE).

Retained third-party source remains under its original license and notices. The selected Airhand source base is MIT-licensed.
