//! fusion-desk web: the hardened browser controller service. The vendored
//! console modules are mounted with a session revocation hook and headers;
//! the product layer replaces the authentication module with expiring
//! random server-side sessions and enforces the private-deployment policy
//! (pinned relay fingerprint, deployment TLS certs, non-wildcard listener).

pub mod auth;
pub mod config;
mod credentials;
mod login;
mod mobile;
pub mod security;
pub mod update;
pub mod voice;

#[rustfmt::skip]
#[path = "../../../vendor/airhand/web/src/console.rs"]
pub mod console;
#[rustfmt::skip]
#[path = "../../../vendor/airhand/web/src/http.rs"]
pub mod http;
#[rustfmt::skip]
#[path = "../../../vendor/airhand/web/src/identity.rs"]
pub mod identity;
// Vendored tree is byte-pinned; the deprecated rustls provider choice is
// silenced at the mount site rather than by editing upstream sources.
#[allow(deprecated)]
#[rustfmt::skip]
#[path = "../../../vendor/airhand/web/src/tls.rs"]
pub mod tls;
#[rustfmt::skip]
#[path = "../../../vendor/airhand/web/src/trust.rs"]
pub mod trust;
