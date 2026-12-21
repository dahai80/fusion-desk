//! Authentication hardening contract for fusion-desk-web.

use std::sync::Arc;
use std::time::{Duration, Instant};

use axum::body::Body;
use axum::http::header::{AUTHORIZATION, COOKIE, ORIGIN, SET_COOKIE};
use axum::http::{Request, StatusCode};
use base64::Engine;
use tower::ServiceExt;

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
