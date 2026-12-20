//! Hardened access authentication: random server-side sessions with idle
//! and absolute expiry, logout, TLS-only Basic login, and a constant-time
//! password check. Sessions live only in memory: restarting the service or
//! rotating the password invalidates every session.

use std::collections::HashMap;
use std::sync::Arc;
use std::time::{Duration, Instant};

use axum::extract::{Request, State};
use axum::http::header::{AUTHORIZATION, COOKIE, SET_COOKIE, WWW_AUTHENTICATE};
use axum::http::{HeaderMap, HeaderValue, StatusCode};
use axum::middleware::Next;
use axum::response::{IntoResponse, Response};
use base64::Engine;
use rand::Rng;
use sha2::{Digest, Sha256};

use crate::http::{App, Conn};

const COOKIE_NAME: &str = "fusion_desk_auth";
const WRONG_PASSWORD_DELAY: Duration = Duration::from_millis(500);

struct Session {
    created: Instant,
    last_used: Instant,
}

pub struct Auth {
    password: String,
    idle: Duration,
    absolute: Duration,
    sessions: std::sync::Mutex<HashMap<String, Session>>,
}

impl Auth {
    pub fn new(password: String) -> Self {
        Self::with_timeouts(
            password,
            Duration::from_secs(30 * 60),
            Duration::from_secs(12 * 60 * 60),
        )
    }

    pub fn with_timeouts(password: String, idle: Duration, absolute: Duration) -> Self {
        Self {
            password,
            idle,
            absolute,
            sessions: std::sync::Mutex::new(HashMap::new()),
        }
    }

    fn new_token() -> String {
        let mut bytes = [0u8; 32];
        rand::rng().fill_bytes(&mut bytes);
        hex(&bytes)
    }

    /// The cookie's session token is valid: known, within the idle window,
    /// and within the absolute lifetime. Sliding idle window updates.
    fn cookie_ok(&self, headers: &HeaderMap) -> bool {
        let Some(token) = cookie_token(headers) else {
            return false;
        };
        let mut sessions = self.sessions.lock().unwrap();
        let Some(session) = sessions.get_mut(&token) else {
            return false;
        };
        let now = Instant::now();
        if now.duration_since(session.created) > self.absolute
            || now.duration_since(session.last_used) > self.idle
        {
            sessions.remove(&token);
            return false;
        }
        session.last_used = now;
        true
    }

    /// Test/deployment helper: does this cookie header carry a live session?
    pub fn accepts(&self, headers: &HeaderMap) -> bool {
        self.cookie_ok(headers)
    }

    /// Basic credentials; only trusted over TLS (enforced by the caller).
    fn basic(&self, headers: &HeaderMap) -> Option<bool> {
        let value = headers.get(AUTHORIZATION)?.to_str().ok()?;
        let (scheme, encoded) = value.trim().split_once(' ')?;
        if !scheme.eq_ignore_ascii_case("basic") {
            return None;
        }
        let decoded = base64::engine::general_purpose::STANDARD
            .decode(encoded.trim())
            .ok()?;
        let decoded = String::from_utf8_lossy(&decoded);
        let password = decoded.split_once(':').map_or("", |(_, p)| p);
        Some(same(password, &self.password))
    }

    fn login(&self) -> HeaderValue {
        let token = Self::new_token();
        let now = Instant::now();
        self.sessions
            .lock()
            .unwrap()
            .insert(token.clone(), Session {
                created: now,
                last_used: now,
            });
        HeaderValue::from_str(&format!(
            "{COOKIE_NAME}={token}; Path=/; HttpOnly; SameSite=Strict; Secure"
        ))
        .expect("valid cookie")
    }

    fn logout(&self, headers: &HeaderMap) -> bool {
        let Some(token) = cookie_token(headers) else {
            return false;
        };
        self.sessions.lock().unwrap().remove(&token).is_some()
    }

    fn clear_cookie() -> HeaderValue {
        HeaderValue::from_str(&format!(
            "{COOKIE_NAME}=; Path=/; HttpOnly; SameSite=Strict; Secure; Max-Age=0"
        ))
        .expect("valid cookie")
    }
}

fn cookie_token(headers: &HeaderMap) -> Option<String> {
    headers
        .get_all(COOKIE)
        .iter()
        .filter_map(|v| v.to_str().ok())
        .flat_map(|v| v.split(';'))
        .filter_map(|kv| {
            kv.trim()
                .strip_prefix(COOKIE_NAME)?
                .strip_prefix('=')?
                .to_string()
                .into()
        })
        .next()
}

/// Middleware: validates sessions, performs TLS-only Basic logins, and
/// handles POST /logout (same-origin checked in [`crate::security`]).
pub async fn check(State(app): State<Arc<App>>, req: Request, next: Next) -> Response {
    let Some(auth) = &app.auth else {
        // Config enforces a password; an absent Auth never authenticates.
        return unauthorized();
    };
    let tls = req.extensions().get::<Conn>().is_some_and(|c| c.tls);

    if req.method() == axum::http::Method::POST && req.uri().path() == "/logout" {
        // CSRF guard: a cross-site form post must not ride an existing
        // session cookie to log the operator out.
        if !crate::security::same_origin(req.headers()) {
            return StatusCode::FORBIDDEN.into_response();
        }
        let logged_out = auth.logout(req.headers());
        let mut res = (if logged_out {
            StatusCode::OK
        } else {
            StatusCode::UNAUTHORIZED
        })
        .into_response();
        res.headers_mut()
            .append(SET_COOKIE, Auth::clear_cookie());
        return res;
    }

    if auth.cookie_ok(req.headers()) {
        return next.run(req).await;
    }
    if !tls {
        // Basic credentials are only accepted over TLS: the same port
        // serves plain HTTP, and credentials on it could be observed.
        // Verification over plain HTTP takes a constant delay whether the
        // password is right or wrong, so response timing carries no signal
        // that could be replayed against the TLS side.
        if auth.basic(req.headers()).is_some() {
            tokio::time::sleep(WRONG_PASSWORD_DELAY).await;
        }
        return unauthorized();
    }
    match auth.basic(req.headers()) {
        Some(true) => {
            let mut res = next.run(req).await;
            res.headers_mut().append(SET_COOKIE, auth.login());
            res
        }
        Some(false) => {
            tokio::time::sleep(WRONG_PASSWORD_DELAY).await;
            unauthorized()
        }
        None => unauthorized(),
    }
}

fn unauthorized() -> Response {
    (
        StatusCode::UNAUTHORIZED,
        [(
            WWW_AUTHENTICATE,
            HeaderValue::from_static(r#"Basic realm="fusion-desk", charset="UTF-8""#),
        )],
        "fusion-desk: password required",
    )
        .into_response()
}

/// Comparison independent of time and content (hash both, compare bytes).
fn same(a: &str, b: &str) -> bool {
    let (a, b) = (Sha256::digest(a.as_bytes()), Sha256::digest(b.as_bytes()));
    a.iter()
        .zip(b.iter())
        .fold(0u8, |acc, (x, y)| acc | (x ^ y))
        == 0
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}
