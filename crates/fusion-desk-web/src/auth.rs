//! Hardened access authentication: random server-side sessions with idle
//! and absolute expiry, logout, TLS-only Basic login, and a constant-time
//! password check. Sessions live only in memory: restarting the service or
//! rotating the password invalidates every session.

use std::collections::HashMap;
use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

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
const NATIVE_LOGIN_PATH: &str = "/api/native/v1/login";
const NATIVE_LOGOUT_PATH: &str = "/api/native/v1/logout";
const NATIVE_BODY_LIMIT: usize = 4096;

struct Session {
    created: Instant,
    last_used: Instant,
}

pub struct Auth {
    password: String,
    idle: Duration,
    absolute: Duration,
    sessions: std::sync::Mutex<HashMap<String, Session>>,
    native_sessions: std::sync::Mutex<HashMap<[u8; 32], Session>>,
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
            native_sessions: std::sync::Mutex::new(HashMap::new()),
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
        self.sessions.lock().unwrap().insert(
            token.clone(),
            Session {
                created: now,
                last_used: now,
            },
        );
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

    fn bearer(headers: &HeaderMap) -> Option<&str> {
        let value = headers.get(AUTHORIZATION)?.to_str().ok()?;
        let (scheme, token) = value.split_once(' ')?;
        if !scheme.eq_ignore_ascii_case("bearer")
            || token.len() != 64
            || !token
                .bytes()
                .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
        {
            return None;
        }
        Some(token)
    }

    fn bearer_ok(&self, headers: &HeaderMap) -> bool {
        let Some(token) = Self::bearer(headers) else {
            return false;
        };
        let hash: [u8; 32] = Sha256::digest(token.as_bytes()).into();
        let mut sessions = self.native_sessions.lock().unwrap();
        let Some(session) = sessions.get_mut(&hash) else {
            return false;
        };
        let now = Instant::now();
        if now.duration_since(session.created) > self.absolute
            || now.duration_since(session.last_used) > self.idle
        {
            sessions.remove(&hash);
            return false;
        }
        session.last_used = now;
        true
    }

    fn native_login(&self) -> Response {
        let token = Self::new_token();
        let hash: [u8; 32] = Sha256::digest(token.as_bytes()).into();
        let now = Instant::now();
        self.native_sessions.lock().unwrap().insert(
            hash,
            Session {
                created: now,
                last_used: now,
            },
        );
        tracing::info!("native controller session issued");
        (
            [(axum::http::header::CONTENT_TYPE, "application/json")],
            serde_json::to_string(&serde_json::json!({
                "token": token,
                "idleExpiresAt": rfc3339(SystemTime::now() + self.idle),
                "absoluteExpiresAt": rfc3339(SystemTime::now() + self.absolute),
                "protocolVersion": 1,
            }))
            .expect("native session response is serializable"),
        )
            .into_response()
    }

    fn native_logout(&self, headers: &HeaderMap) -> bool {
        let Some(token) = Self::bearer(headers) else {
            return false;
        };
        let hash: [u8; 32] = Sha256::digest(token.as_bytes()).into();
        self.native_sessions.lock().unwrap().remove(&hash).is_some()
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

    if req.method() == axum::http::Method::POST && req.uri().path() == NATIVE_LOGIN_PATH {
        if req.headers().contains_key(AUTHORIZATION) {
            return unauthorized();
        }
        if !tls {
            tokio::time::sleep(WRONG_PASSWORD_DELAY).await;
            return unauthorized();
        }
        let (_, body) = req.into_parts();
        let Ok(bytes) = axum::body::to_bytes(body, NATIVE_BODY_LIMIT).await else {
            return StatusCode::PAYLOAD_TOO_LARGE.into_response();
        };
        #[derive(serde::Deserialize)]
        struct Login {
            password: String,
        }
        let Ok(login) = serde_json::from_slice::<Login>(&bytes) else {
            return StatusCode::BAD_REQUEST.into_response();
        };
        if !same(&login.password, &auth.password) {
            tokio::time::sleep(WRONG_PASSWORD_DELAY).await;
            return unauthorized();
        }
        return auth.native_login();
    }

    if req.method() == axum::http::Method::POST && req.uri().path() == NATIVE_LOGOUT_PATH {
        if !tls {
            return unauthorized();
        }
        if !crate::security::same_origin(req.headers()) {
            return StatusCode::FORBIDDEN.into_response();
        }
        return if auth.native_logout(req.headers()) {
            tracing::info!("native controller session revoked");
            StatusCode::NO_CONTENT.into_response()
        } else {
            unauthorized()
        };
    }

    if auth.bearer_ok(req.headers()) {
        return if tls {
            next.run(req).await
        } else {
            unauthorized()
        };
    }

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
        res.headers_mut().append(SET_COOKIE, Auth::clear_cookie());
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

fn rfc3339(time: SystemTime) -> String {
    let seconds = time.duration_since(UNIX_EPOCH).unwrap().as_secs();
    let days = (seconds / 86_400) as i64;
    let (year, month, day) = civil_from_days(days);
    let seconds = seconds % 86_400;
    format!(
        "{year:04}-{month:02}-{day:02}T{:02}:{:02}:{:02}Z",
        seconds / 3600,
        seconds % 3600 / 60,
        seconds % 60
    )
}

fn civil_from_days(days: i64) -> (i64, u32, u32) {
    let z = days + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let day_of_era = z - era * 146_097;
    let year_of_era =
        (day_of_era - day_of_era / 1460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let year = year_of_era + era * 400;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let month_prime = (5 * day_of_year + 2) / 153;
    let day = day_of_year - (153 * month_prime + 2) / 5 + 1;
    let month = month_prime + if month_prime < 10 { 3 } else { -9 };
    (
        year + if month <= 2 { 1 } else { 0 },
        month as u32,
        day as u32,
    )
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn native_expiry_uses_utc_calendar_dates() {
        assert_eq!(rfc3339(UNIX_EPOCH), "1970-01-01T00:00:00Z");
        assert_eq!(
            rfc3339(UNIX_EPOCH + Duration::from_secs(951_782_400)),
            "2000-02-29T00:00:00Z"
        );
        assert_eq!(
            rfc3339(UNIX_EPOCH + Duration::from_secs(1_767_139_200)),
            "2025-12-31T00:00:00Z"
        );
    }
}
