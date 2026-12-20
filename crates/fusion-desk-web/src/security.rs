//! Extra transport security on top of the vendored console: HSTS on TLS
//! responses, and a same-origin guard for state-changing endpoints.

use axum::extract::Request;
use axum::http::header::{HOST, ORIGIN, STRICT_TRANSPORT_SECURITY};
use axum::http::{HeaderMap, HeaderValue};
use axum::middleware::Next;
use axum::response::Response;

use crate::http::Conn;

pub async fn strict_headers(req: Request, next: Next) -> Response {
    let tls = req.extensions().get::<Conn>().is_some_and(|c| c.tls);
    let mut res = next.run(req).await;
    if tls {
        res.headers_mut().insert(
            STRICT_TRANSPORT_SECURITY,
            HeaderValue::from_static("max-age=31536000; includeSubDomains"),
        );
    }
    res
}

/// Same-origin check for state-changing requests (logout): a cross-site
/// form post cannot ride an existing session. Mirrors the vendored
/// WebSocket check (Origin against Host / X-Forwarded-Host).
pub fn same_origin(headers: &HeaderMap) -> bool {
    let Some(origin) = headers.get(ORIGIN) else {
        // Not a browser request (no CSRF risk without ambient credentials
        // on SameSite=Strict cookies, but the WebSocket path already
        // enforces this for browsers).
        return true;
    };
    let Some(origin) = origin
        .to_str()
        .ok()
        .and_then(|o| o.split_once("://"))
        .map(|(_, host)| host)
    else {
        return false;
    };
    [HOST.as_str(), "x-forwarded-host"]
        .into_iter()
        .filter_map(|h| headers.get(h)?.to_str().ok())
        .filter_map(|v| v.split(',').next())
        .any(|h| h.trim().eq_ignore_ascii_case(origin))
}
