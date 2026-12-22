//! Authentication hardening contract for fusion-desk-web.

use std::sync::Arc;
use std::time::{Duration, Instant};

use axum::body::Body;
use axum::http::header::{AUTHORIZATION, COOKIE, ORIGIN, SET_COOKIE};
use axum::http::{Request, StatusCode};
use base64::Engine;
use sha2::{Digest, Sha256};
use tower::ServiceExt;

#[derive(Clone, Debug, serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct NativeLogin {
    token: String,
    idle_expires_at: String,
    absolute_expires_at: String,
    protocol_version: u32,
}

async fn native_request(
    router: &axum::Router,
    method: &str,
    path: &str,
    body: Body,
    bearer: Option<&str>,
    tls: bool,
) -> (StatusCode, axum::http::HeaderMap, Vec<u8>) {
    let mut builder = Request::builder().method(method).uri(path);
    if let Some(token) = bearer {
        builder = builder.header(AUTHORIZATION, format!("Bearer {token}"));
    }
    let mut request = builder.body(body).unwrap();
    if tls {
        request.extensions_mut().insert(Conn { tls: true });
    }
    let response = router.clone().oneshot(request).await.unwrap();
    let status = response.status();
    let headers = response.headers().clone();
    let body = axum::body::to_bytes(response.into_body(), 8192)
        .await
        .unwrap()
        .to_vec();
    (status, headers, body)
}

async fn native_login(router: &axum::Router, password: &str) -> NativeLogin {
    let (status, headers, bytes) = native_request(
        router,
        "POST",
        "/api/native/v1/login",
        Body::from(serde_json::to_vec(&serde_json::json!({"password": password})).unwrap()),
        None,
        true,
    )
    .await;
    assert_eq!(
        status,
        StatusCode::OK,
        "{}",
        String::from_utf8_lossy(&bytes)
    );
    assert!(
        headers.get(SET_COOKIE).is_none(),
        "native tokens must not set cookies"
    );
    let value: serde_json::Value = serde_json::from_slice(&bytes).unwrap();
    assert!(
        value.get("ticket").is_none(),
        "password login is not a WSS ticket"
    );
    serde_json::from_value(value).unwrap()
}

use fusion_desk_web::http::{self, App, Conn};

const FP: &str = "3c403318b23a533860f3fae73c4d14c61551cb91217cf9b1bc0afcc6b76d32ef";

fn app() -> (Arc<App>, tempfile::TempDir) {
    let dir = tempfile::tempdir().unwrap();
    std::fs::write(dir.path().join("index.html"), "<html></html>").unwrap();
    let link = airhand_link::LinkConfig::new(
        "127.0.0.1:14433",
        FP,
        "test".to_string(),
        "test".to_string(),
    )
    .unwrap();
    let app = App {
        link: Arc::new(link),
        auth: Some(fusion_desk_web::auth::Auth::new("s3cret".into())),
        identity: fusion_desk_web::identity::load(None),
    };
    (Arc::new(app), dir)
}

fn router_with(app: Arc<App>, dir: &tempfile::TempDir) -> axum::Router {
    http::router(app, dir.path())
}

fn basic(password: &str) -> String {
    format!(
        "Basic {}",
        base64::engine::general_purpose::STANDARD.encode(format!("any:{password}"))
    )
}

// Login over TLS (Conn{tls:true} marks the request as HTTPS, exactly as
// the vendored connection handler does after a TLS handshake).
async fn login(router: axum::Router) -> (StatusCode, Option<String>) {
    let mut req = Request::builder()
        .uri("/")
        .header(AUTHORIZATION, basic("s3cret"))
        .body(Body::empty())
        .unwrap();
    req.extensions_mut().insert(Conn { tls: true });
    let res = router.oneshot(req).await.unwrap();
    let status = res.status();
    let cookie = res
        .headers()
        .get(SET_COOKIE)
        .and_then(|v| v.to_str().ok())
        .map(str::to_string);
    (status, cookie)
}

#[tokio::test]
async fn login_sets_a_session_cookie() {
    let (app, dir) = app();
    let (status, cookie) = login(router_with(app, &dir)).await;
    assert_eq!(status, StatusCode::OK);
    assert!(cookie.is_some(), "no session cookie was set");
}

#[tokio::test]
async fn cookie_is_secure_httponly_samesite_strict() {
    let (app, dir) = app();
    let (_, cookie) = login(router_with(app, &dir)).await;
    let cookie = cookie.expect("cookie");
    assert!(cookie.contains("HttpOnly"), "{cookie}");
    assert!(cookie.contains("SameSite=Strict"), "{cookie}");
    assert!(cookie.ends_with("; Secure"), "{cookie}");
}

#[tokio::test]
async fn two_logins_get_different_session_tokens() {
    let (app, dir) = app();
    let (_, a) = login(router_with(Arc::clone(&app), &dir)).await;
    let (_, b) = login(router_with(Arc::clone(&app), &dir)).await;
    let (a, b) = (a.expect("cookie a"), b.expect("cookie b"));
    let ta = a.split(';').next().unwrap();
    let tb = b.split(';').next().unwrap();
    assert_ne!(
        ta, tb,
        "session tokens must be random, not password-derived"
    );
}

#[tokio::test]
async fn session_expires_after_absolute_timeout() {
    let (app, dir) = app();
    let auth = fusion_desk_web::auth::Auth::with_timeouts(
        "s3cret".into(),
        Duration::from_millis(150),
        Duration::from_millis(150),
    );
    let app2 = Arc::new(App {
        link: Arc::clone(&app.link),
        auth: Some(auth),
        identity: fusion_desk_web::identity::load(None),
    });
    let router = router_with(app2, &dir);
    let (_, cookie) = login(router.clone()).await;
    let cookie = cookie.expect("cookie");
    tokio::time::sleep(Duration::from_millis(250)).await;
    let pair = cookie.split(';').next().unwrap();
    let req = Request::builder()
        .uri("/")
        .extension(Conn { tls: true })
        .header(COOKIE, pair)
        .body(Body::empty())
        .unwrap();
    let res = router.oneshot(req).await.unwrap();
    assert_eq!(
        res.status(),
        StatusCode::UNAUTHORIZED,
        "an expired session must be rejected"
    );
}

#[tokio::test]
async fn logout_invalidates_the_session() {
    let (app, dir) = app();
    let router = router_with(app, &dir);
    let (_, cookie) = login(router.clone()).await;
    let pair = cookie
        .expect("cookie")
        .split(';')
        .next()
        .unwrap()
        .to_string();
    let req = Request::builder()
        .method("POST")
        .uri("/logout")
        .extension(Conn { tls: true })
        .header(COOKIE, &pair)
        .header(ORIGIN, "https://mesh-node")
        .header("host", "mesh-node")
        .body(Body::empty())
        .unwrap();
    let res = router.clone().oneshot(req).await.unwrap();
    assert_eq!(res.status(), StatusCode::OK, "logout must succeed");
    let req = Request::builder()
        .uri("/")
        .extension(Conn { tls: true })
        .header(COOKIE, &pair)
        .body(Body::empty())
        .unwrap();
    let res = router.oneshot(req).await.unwrap();
    assert_eq!(
        res.status(),
        StatusCode::UNAUTHORIZED,
        "a logged-out session must be rejected"
    );
}

#[tokio::test]
async fn wrong_password_is_delayed() {
    let (app, dir) = app();
    let router = router_with(app, &dir);
    let req = Request::builder()
        .uri("/")
        .extension(Conn { tls: true })
        .header(AUTHORIZATION, basic("wrong"))
        .body(Body::empty())
        .unwrap();
    let start = Instant::now();
    let res = router.oneshot(req).await.unwrap();
    assert_eq!(res.status(), StatusCode::UNAUTHORIZED);
    assert!(
        start.elapsed() >= Duration::from_millis(450),
        "wrong-password attempts must be delayed"
    );
}

#[tokio::test]
async fn password_rotation_invalidates_old_sessions() {
    let (app, dir) = app();
    let router = router_with(app, &dir);
    let (_, cookie) = login(router).await;
    let pair = cookie
        .expect("cookie")
        .split(';')
        .next()
        .unwrap()
        .to_string();
    // A fresh Auth instance (as after a password change / restart) must
    // not recognize the old session token: tokens are random and held
    // server-side, not derived from the password.
    let fresh = fusion_desk_web::auth::Auth::new("s3cret".into());
    let mut headers = axum::http::HeaderMap::new();
    headers.insert(COOKIE, pair.parse().unwrap());
    assert!(
        !fresh.accepts(&headers),
        "sessions must not survive an auth-instance rotation"
    );
}

#[tokio::test]
async fn basic_login_is_rejected_on_plain_http() {
    let (app, dir) = app();
    // No Conn{tls:true} extension in this request: plain HTTP.
    let router = router_with(app, &dir);
    let req = Request::builder()
        .uri("/")
        .header(AUTHORIZATION, basic("s3cret"))
        .body(Body::empty())
        .unwrap();
    let res = router.oneshot(req).await.unwrap();
    assert_eq!(
        res.status(),
        StatusCode::UNAUTHORIZED,
        "Basic credentials are only accepted over TLS"
    );
}

#[tokio::test]
async fn correct_password_over_plain_http_is_delayed_too() {
    let (app, dir) = app();
    let router = router_with(app, &dir);
    let req = Request::builder()
        .uri("/")
        .header(AUTHORIZATION, basic("s3cret"))
        .body(Body::empty())
        .unwrap();
    let start = Instant::now();
    let res = router.oneshot(req).await.unwrap();
    assert_eq!(res.status(), StatusCode::UNAUTHORIZED);
    assert!(
        start.elapsed() >= Duration::from_millis(450),
        "correct password over plain HTTP must take the same constant time as a wrong one"
    );
}

#[tokio::test]
async fn native_login_issues_distinct_hashed_bearer_sessions() {
    let (app, dir) = app();
    let router = router_with(Arc::clone(&app), &dir);
    let first = native_login(&router, "s3cret").await;
    let second = native_login(&router, "s3cret").await;
    for session in [&first, &second] {
        assert_eq!(session.token.len(), 64);
        assert!(
            session
                .token
                .bytes()
                .all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase())
        );
        assert_eq!(session.protocol_version, 1);
        assert!(session.idle_expires_at.ends_with('Z'));
        assert!(session.absolute_expires_at.ends_with('Z'));
        let (status, headers, _) = native_request(
            &router,
            "GET",
            "/",
            Body::empty(),
            Some(&session.token),
            true,
        )
        .await;
        assert_eq!(status, StatusCode::OK);
        assert!(headers.get(SET_COOKIE).is_none());
    }
    assert_ne!(first.token, second.token);
    let digest = Sha256::digest(first.token.as_bytes());
    let hashed_token = digest
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect::<String>();
    let (status, _, _) = native_request(
        &router,
        "GET",
        "/",
        Body::empty(),
        Some(&hashed_token),
        true,
    )
    .await;
    assert_eq!(
        status,
        StatusCode::UNAUTHORIZED,
        "a stored digest must never act as a bearer credential"
    );
}

#[tokio::test]
async fn native_login_is_tls_only_and_bounded() {
    let (app, dir) = app();
    let router = router_with(app, &dir);
    let body = serde_json::to_vec(&serde_json::json!({"password": "s3cret"})).unwrap();
    let (status, _, _) = native_request(
        &router,
        "POST",
        "/api/native/v1/login",
        Body::from(body.clone()),
        None,
        false,
    )
    .await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
    let (status, _, _) = native_request(
        &router,
        "POST",
        "/api/native/v1/login",
        Body::from(vec![b' '; 4097]),
        None,
        true,
    )
    .await;
    assert_eq!(status, StatusCode::PAYLOAD_TOO_LARGE);
    let (status, _, _) = native_request(
        &router,
        "POST",
        "/api/native/v1/login",
        Body::from("{not-json"),
        None,
        true,
    )
    .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    let (status, _, _) = native_request(
        &router,
        "POST",
        "/api/native/v1/login",
        Body::from(body),
        Some("0000000000000000000000000000000000000000000000000000000000000000"),
        true,
    )
    .await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
    let session = native_login(&router, "s3cret").await;
    let (status, _, _) = native_request(
        &router,
        "POST",
        "/api/native/v1/login",
        Body::from(serde_json::to_vec(&serde_json::json!({"password": "s3cret"})).unwrap()),
        Some(&session.token),
        true,
    )
    .await;
    assert_eq!(
        status,
        StatusCode::UNAUTHORIZED,
        "password login must not accept bearer authorization"
    );
}

#[tokio::test]
async fn native_password_is_utf8_and_wrong_password_is_delayed() {
    let (app, dir) = app();
    let auth = fusion_desk_web::auth::Auth::new("päss密碼".into());
    let app2 = Arc::new(App {
        link: Arc::clone(&app.link),
        auth: Some(auth),
        identity: fusion_desk_web::identity::load(None),
    });
    let router = router_with(app2, &dir);
    let session = native_login(&router, "päss密碼").await;
    assert_eq!(session.token.len(), 64);
    let start = Instant::now();
    let (status, _, _) = native_request(
        &router,
        "POST",
        "/api/native/v1/login",
        Body::from(serde_json::to_vec(&serde_json::json!({"password": "wrong"})).unwrap()),
        None,
        true,
    )
    .await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
    assert!(start.elapsed() >= Duration::from_millis(450));
}

#[tokio::test]
async fn native_bearer_expires_and_logout_revokes_it() {
    let (base_app, dir) = app();
    let auth = fusion_desk_web::auth::Auth::with_timeouts(
        "s3cret".into(),
        Duration::from_millis(100),
        Duration::from_secs(60),
    );
    let app2 = Arc::new(App {
        link: Arc::clone(&base_app.link),
        auth: Some(auth),
        identity: fusion_desk_web::identity::load(None),
    });
    let router = router_with(app2, &dir);
    let session = native_login(&router, "s3cret").await;
    tokio::time::sleep(Duration::from_millis(150)).await;
    for path in ["/", "/ws"] {
        let (status, _, _) = native_request(
            &router,
            "GET",
            path,
            Body::empty(),
            Some(&session.token),
            true,
        )
        .await;
        assert_eq!(
            status,
            StatusCode::UNAUTHORIZED,
            "expired native bearer must reject {path}"
        );
    }

    let absolute_auth = fusion_desk_web::auth::Auth::with_timeouts(
        "s3cret".into(),
        Duration::from_secs(60),
        Duration::from_millis(100),
    );
    let (base, dir2) = app();
    let absolute_router = router_with(
        Arc::new(App {
            link: Arc::clone(&base.link),
            auth: Some(absolute_auth),
            identity: fusion_desk_web::identity::load(None),
        }),
        &dir2,
    );
    let absolute = native_login(&absolute_router, "s3cret").await;
    tokio::time::sleep(Duration::from_millis(150)).await;
    let (status, _, _) = native_request(
        &absolute_router,
        "GET",
        "/",
        Body::empty(),
        Some(&absolute.token),
        true,
    )
    .await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);

    let logout = native_login(&router, "s3cret").await;
    let (status, _, _) = native_request(
        &router,
        "POST",
        "/api/native/v1/logout",
        Body::empty(),
        Some(&logout.token),
        true,
    )
    .await;
    assert_eq!(status, StatusCode::NO_CONTENT);
    let (status, _, _) = native_request(
        &router,
        "GET",
        "/",
        Body::empty(),
        Some(&logout.token),
        true,
    )
    .await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
    let (status, _, _) = native_request(
        &router,
        "POST",
        "/api/native/v1/logout",
        Body::empty(),
        Some(&logout.token),
        true,
    )
    .await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
}

#[tokio::test]
async fn native_tokens_do_not_survive_restart_or_authenticate_browser_cookies() {
    let (base_app, dir) = app();
    let router = router_with(base_app, &dir);
    let session = native_login(&router, "s3cret").await;
    let (fresh, dir2) = app();
    let fresh_router = router_with(fresh, &dir2);
    let (status, _, _) = native_request(
        &fresh_router,
        "GET",
        "/",
        Body::empty(),
        Some(&session.token),
        true,
    )
    .await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);

    let mut request = Request::builder()
        .uri("/")
        .header(COOKIE, format!("fusion_desk_auth={}", session.token))
        .body(Body::empty())
        .unwrap();
    request.extensions_mut().insert(Conn { tls: true });
    let response = router.oneshot(request).await.unwrap();
    assert_eq!(response.status(), StatusCode::UNAUTHORIZED);
}

#[tokio::test]
async fn native_bearer_rejects_malformed_and_query_credentials() {
    let (app, dir) = app();
    let router = router_with(app, &dir);
    let session = native_login(&router, "s3cret").await;
    for (method, path) in [
        ("GET", "/"),
        ("GET", "/ws"),
        ("POST", "/api/native/v1/logout"),
    ] {
        let (status, _, _) = native_request(
            &router,
            method,
            path,
            Body::empty(),
            Some(&session.token),
            false,
        )
        .await;
        assert_eq!(
            status,
            StatusCode::UNAUTHORIZED,
            "native bearer must not authenticate plaintext {method} {path}"
        );
    }
    let (status, _, _) = native_request(
        &router,
        "GET",
        "/",
        Body::empty(),
        Some(&session.token),
        true,
    )
    .await;
    assert_eq!(
        status,
        StatusCode::OK,
        "plaintext rejection must not consume the native session"
    );
    for authorization in ["Bearer", "Bearer short", "bearerx nope"] {
        let mut request = Request::builder()
            .uri("/")
            .header(AUTHORIZATION, authorization)
            .body(Body::empty())
            .unwrap();
        request.extensions_mut().insert(Conn { tls: true });
        let response = router.clone().oneshot(request).await.unwrap();
        assert_eq!(response.status(), StatusCode::UNAUTHORIZED);
    }
    let mut request = Request::builder()
        .uri(format!("/?access_token={}", session.token))
        .body(Body::empty())
        .unwrap();
    request.extensions_mut().insert(Conn { tls: true });
    let response = router.oneshot(request).await.unwrap();
    assert_eq!(response.status(), StatusCode::UNAUTHORIZED);
    assert!(!session.absolute_expires_at.is_empty());
    assert!(!session.idle_expires_at.is_empty());
}
