//! TLS-only authentication with revocable, in-memory sessions. Browser
//! cookie sessions and native-controller bearer sessions share the credential
//! store, so a password change revokes both. Sessions live only in memory:
//! restarting the service invalidates every session.
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use axum::body::to_bytes;
use axum::extract::{Request, State};
use axum::http::header::{AUTHORIZATION, CONTENT_TYPE, COOKIE, SET_COOKIE, WWW_AUTHENTICATE};
use axum::http::{HeaderMap, HeaderValue, Method, StatusCode};
use axum::middleware::Next;
use axum::response::{IntoResponse, Redirect, Response};
use base64::Engine;
use rand::Rng;
use serde::Deserialize;
use sha2::{Digest, Sha256};
use tokio::sync::{Semaphore, watch};

use crate::config::Config;
use crate::credentials::Credential;
use crate::http::{App, Conn};
use crate::login;

const COOKIE_NAME: &str = "fusion_desk_auth";
const COOKIE_FLAGS: &str = "Path=/; HttpOnly; SameSite=Strict; Secure";
const WRONG_PASSWORD_DELAY: Duration = Duration::from_millis(500);
const REMEMBER: Duration = Duration::from_secs(7 * 24 * 60 * 60);
const BODY_LIMIT: usize = 8192;
// Bound the memory occupied by concurrent Argon2 operations.
static HASH_SLOTS: Semaphore = Semaphore::const_new(2);

const NATIVE_LOGIN_PATH: &str = "/api/native/v1/login";
const NATIVE_LOGOUT_PATH: &str = "/api/native/v1/logout";
const NATIVE_BODY_LIMIT: usize = 4096;
const NATIVE_PROTOCOL_VERSION: u32 = 1;

struct Session {
    last_used: Instant,
    remember: bool,
    // Dropping the sender also ends WebSockets authenticated by this token.
    live: watch::Sender<Instant>,
}

impl Session {
    fn valid(&self, now: Instant, idle: Duration) -> bool {
        now < *self.live.borrow()
            && (self.remember
                || self.live.receiver_count() > 0
                || now.duration_since(self.last_used) < idle)
    }
}

// A native-controller session, keyed by the SHA-256 of a 64-lowercase-hex
// bearer token. Unlike the browser cookie, the bearer token is sent on every
// request, so the idle window slides with use; the absolute deadline and
// revocation travel on the same `live` watch channel the console WS bridge
// already listens to.
struct NativeSession {
    streams: Arc<crate::mobile::Rendezvous>,
    created: Instant,
    last_used: Instant,
    live: watch::Sender<Instant>,
}

impl NativeSession {
    fn valid(&self, now: Instant, idle: Duration, absolute: Duration) -> bool {
        now < *self.live.borrow()
            && now.duration_since(self.created) < absolute
            && now.duration_since(self.last_used) < idle
    }
}

struct Store {
    credential: Credential,
    sessions: HashMap<String, Session>,
    native_sessions: HashMap<[u8; 32], NativeSession>,
}

pub struct Auth {
    username: Option<String>,
    path: Option<PathBuf>,
    voice_sock: Option<PathBuf>,
    speech_ws: Option<String>,
    idle: Duration,
    absolute: Duration,
    store: Arc<Mutex<Store>>,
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
            username: None,
            path: None,
            voice_sock: None,
            speech_ws: None,
            idle,
            absolute,
            store: Arc::new(Mutex::new(Store {
                credential: Credential::from_config(&password, None),
                sessions: HashMap::new(),
                native_sessions: HashMap::new(),
            })),
        }
    }

    pub fn configured(config: &Config, path: PathBuf) -> Self {
        let mut auth = Self::new(config.password.clone());
        auth.username = config.username.clone();
        auth.path = Some(path);
        auth.voice_sock = config.osagent_voice_sock.clone();
        auth.speech_ws = config.speech_audio_ws.clone();
        auth.store.lock().unwrap().credential =
            Credential::from_config(&config.password, config.password_hash.as_deref());
        auth
    }

    fn username(&self) -> &str {
        self.username.as_deref().unwrap_or("admin")
    }

    fn session(&self, headers: &HeaderMap) -> Option<watch::Receiver<Instant>> {
        let token = cookie(headers, COOKIE_NAME)?;
        let mut store = self.store.lock().unwrap();
        let session = store.sessions.get_mut(token)?;
        let now = Instant::now();
        if !session.valid(now, self.idle) {
            store.sessions.remove(token);
            return None;
        }
        session.last_used = now;
        Some(session.live.subscribe())
    }

    pub fn accepts(&self, headers: &HeaderMap) -> bool {
        self.session(headers).is_some()
    }

    // Verification can run concurrently with a change. Recheck the exact
    // credential inside the same lock used to invalidate old sessions.
    async fn sign_in(
        &self,
        name: &str,
        password: String,
        remember: bool,
        basic: bool,
    ) -> Option<(HeaderValue, watch::Receiver<Instant>)> {
        let credential = self.store.lock().unwrap().credential.clone();
        let slot = HASH_SLOTS.acquire().await.ok()?;
        let verified = tokio::task::spawn_blocking(move || {
            let _slot = slot;
            credential.verify(&password).then_some(credential)
        })
        .await
        .ok()??;
        if !(basic && self.username.is_none()) && name != self.username() {
            return None;
        }

        let mut store = self.store.lock().unwrap();
        if store.credential != verified {
            return None;
        }
        let now = Instant::now();
        store.sessions.retain(|_, s| s.valid(now, self.idle));
        let mut bytes = [0u8; 32];
        rand::rng().fill_bytes(&mut bytes);
        let token = base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(bytes);
        let lifetime = if remember { REMEMBER } else { self.absolute };
        let (live, receiver) = watch::channel(now + lifetime);
        let ttl = if remember {
            format!("; Max-Age={}", lifetime.as_secs())
        } else {
            String::new()
        };
        let header = format!("{COOKIE_NAME}={token}; {COOKIE_FLAGS}{ttl}")
            .parse()
            .ok()?;
        store.sessions.insert(
            token,
            Session {
                last_used: now,
                remember,
                live,
            },
        );
        Some((header, receiver))
    }

    fn logout(&self, headers: &HeaderMap) -> bool {
        cookie(headers, COOKIE_NAME)
            .is_some_and(|token| self.store.lock().unwrap().sessions.remove(token).is_some())
    }

    async fn change(&self, token: String, form: Change) -> StatusCode {
        if !(15..=128).contains(&form.next.chars().count())
            || form.next.trim().is_empty()
            || form.next == form.current
            || form.next.contains(['\r', '\n', '\0'])
        {
            return StatusCode::UNPROCESSABLE_ENTITY;
        }
        let Some(path) = self.path.clone() else {
            return StatusCode::SERVICE_UNAVAILABLE;
        };
        let username = self.username.clone();
        let store = Arc::clone(&self.store);
        let current = store.lock().unwrap().credential.clone();
        let idle = self.idle;
        let Ok(slot) = HASH_SLOTS.acquire().await else {
            return StatusCode::SERVICE_UNAVAILABLE;
        };
        let result = tokio::task::spawn_blocking(move || -> anyhow::Result<StatusCode> {
            let _slot = slot;
            if !current.verify(&form.current) {
                return Ok(StatusCode::FORBIDDEN);
            }
            let hash = Credential::hash(&form.next)?;
            let mut store = store.lock().unwrap();
            if store.credential != current
                || !store
                    .sessions
                    .get(&token)
                    .is_some_and(|s| s.valid(Instant::now(), idle))
            {
                return Ok(StatusCode::UNAUTHORIZED);
            }
            // Publish to memory only after an atomic replacement succeeds.
            current.replace(&path, username.as_deref(), &hash)?;
            store.credential = Credential::Hash(hash);
            store.sessions.clear();
            store.native_sessions.clear();
            tracing::info!("console password changed, all sessions revoked");
            Ok(StatusCode::NO_CONTENT)
        })
        .await;
        match result {
            Ok(Ok(code)) => code,
            _ => {
                tracing::error!("could not persist the console password, check the web config");
                StatusCode::SERVICE_UNAVAILABLE
            }
        }
    }

    // The native bearer token is 64 lowercase hex characters (32 bytes).
    fn bearer(headers: &HeaderMap) -> Option<&str> {
        let (scheme, token) = headers
            .get(AUTHORIZATION)?
            .to_str()
            .ok()?
            .trim()
            .split_once(' ')?;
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

    fn native_hash(token: &str) -> [u8; 32] {
        Sha256::digest(token.as_bytes()).into()
    }

    // Validate a native bearer token and hand the console WS bridge a watch
    // receiver so a logout or password change drops an open socket.
    fn native_session(&self, headers: &HeaderMap) -> Option<crate::mobile::NativeAccess> {
        let token = Self::bearer(headers)?;
        let hash = Self::native_hash(token);
        let mut store = self.store.lock().unwrap();
        let now = Instant::now();
        let (idle, absolute) = (self.idle, self.absolute);
        let session = store.native_sessions.get_mut(&hash)?;
        if !session.valid(now, idle, absolute) {
            store.native_sessions.remove(&hash);
            return None;
        }
        session.last_used = now;
        Some(crate::mobile::NativeAccess {
            live: session.live.subscribe(),
            streams: session.streams.clone(),
            voice_sock: self.voice_sock.clone(),
            speech_ws: self.speech_ws.clone(),
        })
    }

    // Native login verifies the password through the same credential store and
    // Argon2 path as the browser, then mints a bearer token (no Set-Cookie).
    async fn native_login(&self, password: String) -> Option<Response> {
        let credential = self.store.lock().unwrap().credential.clone();
        let slot = HASH_SLOTS.acquire().await.ok()?;
        let verified = tokio::task::spawn_blocking(move || {
            let _slot = slot;
            credential.verify(&password).then_some(credential)
        })
        .await
        .ok()??;

        let mut store = self.store.lock().unwrap();
        if store.credential != verified {
            return None;
        }
        let now = Instant::now();
        let (idle, absolute) = (self.idle, self.absolute);
        store
            .native_sessions
            .retain(|_, s| s.valid(now, idle, absolute));
        let mut bytes = [0u8; 32];
        rand::rng().fill_bytes(&mut bytes);
        let token = hex(&bytes);
        let hash = Self::native_hash(&token);
        let (live, _receiver) = watch::channel(now + absolute);
        store.native_sessions.insert(
            hash,
            NativeSession {
                streams: Arc::default(),
                created: now,
                last_used: now,
                live,
            },
        );
        tracing::info!("native controller session issued");
        let wall = SystemTime::now();
        Some(
            (
                [
                    (CONTENT_TYPE, "application/json"),
                    (
                        axum::http::HeaderName::from_static("x-fusion-video"),
                        "split-v1",
                    ),
                ],
                serde_json::to_string(&serde_json::json!({
                    "token": token,
                    "idleExpiresAt": rfc3339(wall + idle),
                    "absoluteExpiresAt": rfc3339(wall + absolute),
                    "protocolVersion": NATIVE_PROTOCOL_VERSION,
                }))
                .expect("native session response is serializable"),
            )
                .into_response(),
        )
    }

    fn native_logout(&self, headers: &HeaderMap) -> bool {
        let Some(token) = Self::bearer(headers) else {
            return false;
        };
        let hash = Self::native_hash(token);
        self.store
            .lock()
            .unwrap()
            .native_sessions
            .remove(&hash)
            .is_some()
    }
}

#[derive(Deserialize)]
struct Change {
    current: String,
    next: String,
}

pub(crate) fn cookie<'a>(headers: &'a HeaderMap, key: &str) -> Option<&'a str> {
    headers
        .get_all(COOKIE)
        .iter()
        .filter_map(|v| v.to_str().ok())
        .flat_map(|v| v.split(';'))
        .filter_map(|v| v.trim().split_once('='))
        .find_map(|(name, value)| (name == key).then_some(value))
}

fn basic(headers: &HeaderMap) -> Option<(String, String)> {
    let (scheme, encoded) = headers
        .get(AUTHORIZATION)?
        .to_str()
        .ok()?
        .trim()
        .split_once(' ')?;
    if !scheme.eq_ignore_ascii_case("basic") {
        return None;
    }
    let bytes = base64::engine::general_purpose::STANDARD
        .decode(encoded.trim())
        .ok()?;
    let (name, password) = std::str::from_utf8(&bytes).ok()?.split_once(':')?;
    Some((name.into(), password.into()))
}

fn clear(code: StatusCode) -> Response {
    let mut res = code.into_response();
    res.headers_mut().append(
        SET_COOKIE,
        format!("{COOKIE_NAME}=; {COOKIE_FLAGS}; Max-Age=0")
            .parse()
            .unwrap(),
    );
    res
}

fn content_type(headers: &HeaderMap, expected: &str) -> bool {
    headers
        .get(CONTENT_TYPE)
        .and_then(|h| h.to_str().ok())
        .is_some_and(|v| {
            v.split(';')
                .next()
                .unwrap_or("")
                .trim()
                .eq_ignore_ascii_case(expected)
        })
}

// Native logout is authorized by the bearer token, not a cookie, so it is not
// CSRF-ridable. A cross-site form cannot set an Authorization header, but it
// can navigate with an Origin, so an explicitly foreign Origin is still
// rejected; an absent Origin is accepted because the native client sends none.
fn native_origin_ok(headers: &HeaderMap) -> bool {
    match headers.get(axum::http::header::ORIGIN) {
        None => true,
        Some(_) => crate::security::same_origin(headers),
    }
}

async fn submit(auth: &Auth, req: Request) -> Response {
    if !content_type(req.headers(), "application/x-www-form-urlencoded") {
        return StatusCode::UNSUPPORTED_MEDIA_TYPE.into_response();
    }
    let (parts, body) = req.into_parts();
    let Ok(body) = to_bytes(body, BODY_LIMIT).await else {
        return StatusCode::PAYLOAD_TOO_LARGE.into_response();
    };
    let Ok(form) = serde_urlencoded::from_bytes::<login::Form>(&body) else {
        return StatusCode::BAD_REQUEST.into_response();
    };
    let remember = form.remember.is_some();
    if let Some((session, _)) = auth
        .sign_in(&form.username, form.password, remember, false)
        .await
    {
        auth.logout(&parts.headers);
        let mut response = Redirect::to("/").into_response();
        response.headers_mut().append(SET_COOKIE, session);
        response
            .headers_mut()
            .append(SET_COOKIE, login::remember_name(&form.username, remember));
        tracing::info!(remember, "console signed in");
        return response;
    }
    tokio::time::sleep(WRONG_PASSWORD_DELAY).await;
    login::page(&parts.headers, "", Some((&form.username, remember)), false)
}

pub async fn check(State(app): State<Arc<App>>, mut req: Request, next: Next) -> Response {
    let Some(auth) = &app.auth else {
        return unauthorized();
    };
    let tls = req.extensions().get::<Conn>().is_some_and(|c| c.tls);

    // Native controller login: TLS-only, JSON body, no browser cookie.
    if req.method() == Method::POST && req.uri().path() == NATIVE_LOGIN_PATH {
        if req.headers().contains_key(AUTHORIZATION) {
            return unauthorized();
        }
        if !tls {
            tokio::time::sleep(WRONG_PASSWORD_DELAY).await;
            return unauthorized();
        }
        let (_, body) = req.into_parts();
        let Ok(bytes) = to_bytes(body, NATIVE_BODY_LIMIT).await else {
            return StatusCode::PAYLOAD_TOO_LARGE.into_response();
        };
        #[derive(Deserialize)]
        struct Login {
            password: String,
        }
        let Ok(login) = serde_json::from_slice::<Login>(&bytes) else {
            return StatusCode::BAD_REQUEST.into_response();
        };
        return match auth.native_login(login.password).await {
            Some(response) => response,
            None => {
                tokio::time::sleep(WRONG_PASSWORD_DELAY).await;
                unauthorized()
            }
        };
    }

    // Native controller logout: TLS-only, bearer-authorized, foreign Origin rejected.
    if req.method() == Method::POST && req.uri().path() == NATIVE_LOGOUT_PATH {
        if !tls {
            return unauthorized();
        }
        if !native_origin_ok(req.headers()) {
            return StatusCode::FORBIDDEN.into_response();
        }
        return if auth.native_logout(req.headers()) {
            tracing::info!("native controller session revoked");
            StatusCode::NO_CONTENT.into_response()
        } else {
            unauthorized()
        };
    }

    // Pairing two transports is available only to a single native login.
    // Never fall through to cookie or Basic authentication for this upgrade.
    if req.uri().path() == "/ws" && req.headers().contains_key("x-fusion-pair") {
        if !tls || !native_origin_ok(req.headers()) {
            return StatusCode::FORBIDDEN.into_response();
        }
        let Some(access) = auth.native_session(req.headers()) else {
            return unauthorized();
        };
        return crate::mobile::upgrade(app, req, access).await;
    }

    // A valid native bearer token authenticates any path (SPA, /ws, ...).
    if req.headers().contains_key(AUTHORIZATION)
        && let Some(access) = auth.native_session(req.headers())
    {
        if !tls {
            return unauthorized();
        }
        req.extensions_mut().insert(access.live);
        return next.run(req).await;
    }

    if !tls {
        if req.headers().contains_key(AUTHORIZATION) {
            tokio::time::sleep(WRONG_PASSWORD_DELAY).await;
        }
        return StatusCode::UNAUTHORIZED.into_response();
    }

    let path = req.uri().path();
    if req.method() == Method::POST && matches!(path, "/login" | "/logout" | "/account/password") {
        if !crate::security::same_origin(req.headers()) {
            return StatusCode::FORBIDDEN.into_response();
        }
        if path == "/login" {
            return submit(auth, req).await;
        }
        if path == "/logout" {
            let code = if auth.logout(req.headers()) {
                StatusCode::OK
            } else {
                StatusCode::UNAUTHORIZED
            };
            let mut response = clear(code);
            response
                .headers_mut()
                .append(SET_COOKIE, login::remember_name("", false));
            return response;
        }
        if !auth.accepts(req.headers()) {
            return StatusCode::UNAUTHORIZED.into_response();
        }
        if !content_type(req.headers(), "application/json") {
            return StatusCode::UNSUPPORTED_MEDIA_TYPE.into_response();
        }
        let token = cookie(req.headers(), COOKIE_NAME).unwrap().to_owned();
        let Ok(body) = to_bytes(req.into_body(), BODY_LIMIT).await else {
            return StatusCode::PAYLOAD_TOO_LARGE.into_response();
        };
        let Ok(form) = serde_json::from_slice::<Change>(&body) else {
            return StatusCode::BAD_REQUEST.into_response();
        };
        let result = auth.change(token, form).await;
        if result == StatusCode::FORBIDDEN {
            tokio::time::sleep(WRONG_PASSWORD_DELAY).await;
        }
        return if result.is_success() {
            clear(result)
        } else {
            result.into_response()
        };
    }

    if matches!(path, "/logout" | "/account/password")
        || (matches!(path, "/account" | "/login") && req.method() != Method::GET)
    {
        return StatusCode::METHOD_NOT_ALLOWED.into_response();
    }
    let session = auth.session(req.headers());
    if req.method() == Method::GET && path == "/login" {
        return if session.is_some() {
            Redirect::to("/").into_response()
        } else {
            // Only prefill the legacy default or a name this device saved.
            let default_name = if auth.username() == "admin" {
                "admin"
            } else {
                ""
            };
            login::page(
                req.headers(),
                default_name,
                None,
                req.uri().query() == Some("changed"),
            )
        };
    }
    if path == "/account" && req.method() == Method::GET {
        return if session.is_some() {
            axum::Json(serde_json::json!({ "username": auth.username() })).into_response()
        } else {
            StatusCode::UNAUTHORIZED.into_response()
        };
    }
    if let Some(ticket) = session {
        req.extensions_mut().insert(ticket);
        return next.run(req).await;
    }
    if let Some((name, password)) = basic(req.headers()) {
        if let Some((cookie, ticket)) = auth.sign_in(&name, password, false, true).await {
            req.extensions_mut().insert(ticket);
            let mut res = next.run(req).await;
            res.headers_mut().append(SET_COOKIE, cookie);
            return res;
        }
        tokio::time::sleep(WRONG_PASSWORD_DELAY).await;
        return unauthorized();
    }
    if req.method() == Method::GET
        && matches!(path, "/" | "/index.html")
        && req
            .headers()
            .get("accept")
            .and_then(|h| h.to_str().ok())
            .is_some_and(|v| v.contains("text/html"))
    {
        return Redirect::to("/login").into_response();
    }
    if path == "/ws" {
        // Reconnecting after revocation must not open a Basic auth prompt.
        return StatusCode::UNAUTHORIZED.into_response();
    }
    unauthorized()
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

    #[test]
    fn bearer_token_shape_is_enforced() {
        let mut headers = HeaderMap::new();
        let good = "a".repeat(64);
        headers.insert(AUTHORIZATION, format!("Bearer {good}").parse().unwrap());
        assert_eq!(Auth::bearer(&headers), Some(good.as_str()));

        for bad in ["Bearer short", "Bearer malformed", "Basic abc", "bearer "] {
            let mut headers = HeaderMap::new();
            headers.insert(AUTHORIZATION, bad.parse().unwrap());
            assert!(Auth::bearer(&headers).is_none(), "rejected: {bad}");
        }
    }
}
