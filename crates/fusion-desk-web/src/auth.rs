//! TLS-only authentication with revocable, in-memory sessions.
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use axum::body::to_bytes;
use axum::extract::{Request, State};
use axum::http::header::{AUTHORIZATION, CONTENT_TYPE, COOKIE, SET_COOKIE, WWW_AUTHENTICATE};
use axum::http::{HeaderMap, HeaderValue, Method, StatusCode};
use axum::middleware::Next;
use axum::response::{IntoResponse, Redirect, Response};
use base64::Engine;
use rand::Rng;
use serde::Deserialize;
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

struct Store {
    credential: Credential,
    sessions: HashMap<String, Session>,
}

pub struct Auth {
    username: Option<String>,
    path: Option<PathBuf>,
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
            idle,
            absolute,
            store: Arc::new(Mutex::new(Store {
                credential: Credential::from_config(&password, None),
                sessions: HashMap::new(),
            })),
        }
    }

    pub fn configured(config: &Config, path: PathBuf) -> Self {
        let mut auth = Self::new(config.password.clone());
        auth.username = config.username.clone();
        auth.path = Some(path);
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
    if !req.extensions().get::<Conn>().is_some_and(|c| c.tls) {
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
