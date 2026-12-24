//! Transport/security hardening contract for fusion-desk-web: HSTS on TLS
//! responses, same-origin enforcement on logout (CSRF), and the vendored
//! WebSocket foreign-origin rejection.

use std::sync::Arc;

use axum::body::Body;
use axum::http::header::{COOKIE, ORIGIN, SET_COOKIE};
use axum::http::{Request, StatusCode};
use base64::Engine;
use tower::ServiceExt;

use fusion_desk_web::http::{self, App, Conn};

const FP: &str = "3c403318b23a533860f3fae73c4d14c61551cb91217cf9b1bc0afcc6b76d32ef";

fn router() -> axum::Router {
    let dir = tempfile::tempdir().unwrap();
    // Leak the tempdir: the router borrows the path for the process life.
    let dir = Box::leak(Box::new(dir));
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
    http::router(Arc::new(app), dir.path()).layer(axum::middleware::from_fn(
        fusion_desk_web::security::strict_headers,
    ))
}

async fn login(router: &axum::Router) -> String {
    let credentials = base64::engine::general_purpose::STANDARD.encode("any:s3cret");
    let mut req = Request::builder()
        .uri("/")
        .header(
            axum::http::header::AUTHORIZATION,
            format!("Basic {credentials}"),
        )
        .body(Body::empty())
        .unwrap();
    req.extensions_mut().insert(Conn { tls: true });
    let res = router.clone().oneshot(req).await.unwrap();
    assert_eq!(res.status(), StatusCode::OK);
    res.headers()
        .get(SET_COOKIE)
        .and_then(|v| v.to_str().ok())
        .map(str::to_string)
        .expect("session cookie")
}

#[tokio::test]
async fn tls_responses_carry_hsts() {
    let router = router();
    let mut req = Request::builder().uri("/").body(Body::empty()).unwrap();
    req.extensions_mut().insert(Conn { tls: true });
    let res = router.oneshot(req).await.unwrap();
    assert_eq!(
        res.headers()
            .get("strict-transport-security")
            .and_then(|v| v.to_str().ok()),
        Some("max-age=31536000; includeSubDomains"),
        "TLS responses must carry HSTS"
    );
}

#[tokio::test]
async fn logout_with_foreign_origin_is_rejected() {
    let router = router();
    let cookie = login(&router).await;
    let pair = cookie.split(';').next().unwrap();
    let req = Request::builder()
        .method("POST")
        .uri("/logout")
        .extension(Conn { tls: true })
        .header(COOKIE, pair)
        .header(ORIGIN, "https://evil.example")
        .header("host", "mesh-node")
        .body(Body::empty())
        .unwrap();
    let res = router.clone().oneshot(req).await.unwrap();
    assert_eq!(
        res.status(),
        StatusCode::FORBIDDEN,
        "a cross-site logout (CSRF) must be rejected"
    );
    // And the session must survive: only a same-origin logout kills it.
    let req = Request::builder()
        .uri("/")
        .extension(Conn { tls: true })
        .header(COOKIE, pair)
        .body(Body::empty())
        .unwrap();
    let res = router.oneshot(req).await.unwrap();
    assert_eq!(
        res.status(),
        StatusCode::OK,
        "session must survive a rejected logout"
    );
}

#[tokio::test]
async fn logout_from_same_origin_succeeds() {
    let router = router();
    let cookie = login(&router).await;
    let pair = cookie.split(';').next().unwrap();
    let req = Request::builder()
        .method("POST")
        .uri("/logout")
        .extension(Conn { tls: true })
        .header(COOKIE, pair)
        .header(ORIGIN, "https://mesh-node")
        .header("host", "mesh-node")
        .body(Body::empty())
        .unwrap();
    let res = router.clone().oneshot(req).await.unwrap();
    assert_eq!(res.status(), StatusCode::OK);
    assert!(
        res.headers()
            .get(SET_COOKIE)
            .and_then(|v| v.to_str().ok())
            .is_some_and(|c| c.contains("Max-Age=0")),
        "logout must clear the session cookie"
    );
    let req = Request::builder()
        .uri("/")
        .extension(Conn { tls: true })
        .header(COOKIE, pair)
        .body(Body::empty())
        .unwrap();
    let res = router.oneshot(req).await.unwrap();
    assert_eq!(res.status(), StatusCode::UNAUTHORIZED);
}

// Native bearer sessions use the SHA-256-keyed store and must authenticate
// both the SPA and the WebSocket upgrade, without minting a browser cookie.
// The vendored /ws handler rejects a foreign Origin with 403 before any
// upgrade; that path needs a real hyper upgrade (OnUpgrade extension),
// which tower::oneshot cannot supply, so the same-origin rule is pinned at
// the function level below.
#[tokio::test]
async fn native_bearer_and_browser_cookie_share_hsts_but_not_sessions() {
    let router = router();
    let mut request = Request::builder()
        .uri("/api/native/v1/login")
        .method("POST")
        .body(Body::from(r#"{"password":"s3cret"}"#))
        .unwrap();
    request.extensions_mut().insert(Conn { tls: true });
    let response = router.clone().oneshot(request).await.unwrap();
    assert_eq!(response.status(), StatusCode::OK);
    assert!(response.headers().get(SET_COOKIE).is_none());
    assert!(response.headers().contains_key("strict-transport-security"));
    let bytes = axum::body::to_bytes(response.into_body(), 4096)
        .await
        .unwrap();
    let login: serde_json::Value = serde_json::from_slice(&bytes).unwrap();
    let token = login["token"].as_str().unwrap();

    for path in ["/", "/ws"] {
        let mut request = Request::builder()
            .uri(path)
            .header(axum::http::header::AUTHORIZATION, format!("Bearer {token}"))
            .body(Body::empty())
            .unwrap();
        request.extensions_mut().insert(Conn { tls: true });
        let response = router.clone().oneshot(request).await.unwrap();
        assert_ne!(
            response.status(),
            StatusCode::UNAUTHORIZED,
            "native bearer must authenticate {path}"
        );
    }

    let mut request = Request::builder()
        .uri("/ws")
        .header(axum::http::header::AUTHORIZATION, "Bearer malformed")
        .body(Body::empty())
        .unwrap();
    request.extensions_mut().insert(Conn { tls: true });
    let response = router.oneshot(request).await.unwrap();
    assert_eq!(response.status(), StatusCode::UNAUTHORIZED);
}

#[tokio::test]
async fn native_logout_rejects_foreign_origin_and_leaves_session_valid() {
    let router = router();
    let mut request = Request::builder()
        .uri("/api/native/v1/login")
        .method("POST")
        .body(Body::from(r#"{"password":"s3cret"}"#))
        .unwrap();
    request.extensions_mut().insert(Conn { tls: true });
    let response = router.clone().oneshot(request).await.unwrap();
    let bytes = axum::body::to_bytes(response.into_body(), 4096)
        .await
        .unwrap();
    let login: serde_json::Value = serde_json::from_slice(&bytes).unwrap();
    let token = login["token"].as_str().unwrap();

    let mut request = Request::builder()
        .uri("/api/native/v1/logout")
        .method("POST")
        .header(axum::http::header::AUTHORIZATION, format!("Bearer {token}"))
        .header(ORIGIN, "https://evil.example")
        .header("host", "mesh-node")
        .body(Body::empty())
        .unwrap();
    request.extensions_mut().insert(Conn { tls: true });
    let response = router.clone().oneshot(request).await.unwrap();
    assert_eq!(response.status(), StatusCode::FORBIDDEN);

    let mut request = Request::builder()
        .uri("/")
        .header(axum::http::header::AUTHORIZATION, format!("Bearer {token}"))
        .body(Body::empty())
        .unwrap();
    request.extensions_mut().insert(Conn { tls: true });
    let response = router.oneshot(request).await.unwrap();
    assert_eq!(response.status(), StatusCode::OK);
}

// Account actions require the original HTTPS Origin even from non-browser clients.
#[test]
fn same_origin_rejects_foreign_and_accepts_same() {
    use axum::http::HeaderMap;
    let same_origin = fusion_desk_web::security::same_origin;

    let mut headers = HeaderMap::new();
    headers.insert(ORIGIN, "https://evil.example".parse().unwrap());
    headers.insert("host", "mesh-node".parse().unwrap());
    assert!(!same_origin(&headers), "foreign origin must be rejected");

    let mut headers = HeaderMap::new();
    headers.insert(ORIGIN, "https://MESH-NODE".parse().unwrap());
    headers.insert("host", "mesh-node".parse().unwrap());
    assert!(
        same_origin(&headers),
        "same origin (case-insensitive) must pass"
    );

    let mut headers = HeaderMap::new();
    headers.insert(ORIGIN, "https://mesh-node".parse().unwrap());
    headers.insert("x-forwarded-host", "mesh-node, proxy2".parse().unwrap());
    assert!(
        same_origin(&headers),
        "proxied host (first value) must pass"
    );

    let mut headers = HeaderMap::new();
    headers.insert("host", "mesh-node".parse().unwrap());
    assert!(!same_origin(&headers), "account actions require an Origin");

    let mut headers = HeaderMap::new();
    headers.insert(ORIGIN, "not-a-valid-origin".parse().unwrap());
    headers.insert("host", "mesh-node".parse().unwrap());
    assert!(!same_origin(&headers), "malformed origin must be rejected");
}

#[tokio::test]
async fn split_console_requires_tls_native_login_and_an_allowed_origin() {
    let app = router();
    let cookie = login(&app).await;
    let mut request = Request::builder()
        .method("POST")
        .uri("/api/native/v1/login")
        .body(Body::from(r#"{"password":"s3cret"}"#))
        .unwrap();
    request.extensions_mut().insert(Conn { tls: true });
    let reply = app.clone().oneshot(request).await.unwrap();
    assert_eq!(reply.headers()["x-fusion-video"], "split-v1");
    let bytes = axum::body::to_bytes(reply.into_body(), 4096).await.unwrap();
    let login: serde_json::Value = serde_json::from_slice(&bytes).unwrap();
    let token = login["token"].as_str().unwrap();
    for (native, tls, foreign, status) in [
        (false, true, false, StatusCode::UNAUTHORIZED),
        (true, false, false, StatusCode::FORBIDDEN),
        (true, true, true, StatusCode::FORBIDDEN),
        (true, true, false, StatusCode::BAD_REQUEST),
    ] {
        let mut request = Request::builder()
            .uri("/ws")
            .header("x-fusion-pair", "malformed")
            .header("sec-websocket-protocol", "fusion.video.v1")
            .header("host", "private.example");
        if foreign {
            request = request.header(ORIGIN, "https://other.example");
        }
        if native {
            request = request.header("authorization", format!("Bearer {token}"));
        } else {
            request = request.header(COOKIE, cookie.split(';').next().unwrap());
        }
        let mut request = request.body(Body::empty()).unwrap();
        request.extensions_mut().insert(Conn { tls });
        assert_eq!(app.clone().oneshot(request).await.unwrap().status(), status);
    }
}
