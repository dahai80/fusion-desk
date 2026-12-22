//! Browser login, remembered sessions and password changes against a disposable config.
use std::fs;
use std::sync::Arc;

use axum::body::{Body, to_bytes};
use axum::http::header::{AUTHORIZATION, CONTENT_TYPE, COOKIE, ORIGIN, SET_COOKIE};
use axum::http::{Request, StatusCode, request::Builder};
use axum::response::Response;
use base64::{Engine, engine::general_purpose::STANDARD};
use fusion_desk_web::{
    auth::Auth,
    config::Config,
    http::{self, App, Conn},
    identity,
};
use tower::ServiceExt;

const FP: &str = "3c403318b23a533860f3fae73c4d14c61551cb91217cf9b1bc0afcc6b76d32ef";
const INITIAL: &str = "test-initial";
const NEW: &str = "longer test password 123";
const FORM: &str = "application/x-www-form-urlencoded";
const JSON: &str = "application/json";

struct Site {
    temp: tempfile::TempDir,
    router: axum::Router,
}

fn load(dir: &std::path::Path) -> axum::Router {
    let path = dir.join("web.toml");
    let cfg = Config::load(&path).unwrap();
    let app = App {
        link: Arc::new(
            airhand_link::LinkConfig::new("127.0.0.1:14433", FP, "test", "test").unwrap(),
        ),
        auth: Some(Auth::configured(&cfg, path)),
        identity: identity::load(None),
    };
    http::router(Arc::new(app), &cfg.web_root)
}

impl Site {
    fn new() -> Self {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().join("dist");
        fs::create_dir(&root).unwrap();
        fs::write(root.join("index.html"), "private console").unwrap();
        let placeholder = temp.path().join("placeholder");
        fs::write(&placeholder, "").unwrap();
        fs::write(
            temp.path().join("web.toml"),
            format!(
                r#"# keep this deployment comment
relay_addr = "127.0.0.1:14433"
relay_fingerprint = "{FP}"
web_listen = "127.0.0.1:8443"
username = "operator"
password = "{INITIAL}"
cert = {placeholder:?}
key = {placeholder:?}
identity = {placeholder:?}
web_root = {root:?}
"#
            ),
        )
        .unwrap();
        let router = load(temp.path());
        Self { temp, router }
    }

    async fn request(&self, builder: Builder, body: impl Into<Body>) -> Response {
        self.router
            .clone()
            .oneshot(builder.body(body.into()).unwrap())
            .await
            .unwrap()
    }

    async fn login(&self, password: &str, remember: bool) -> Response {
        let extra = if remember { "&remember=on" } else { "" };
        let body = format!("username=operator&password={password}{extra}");
        self.request(post("/login", FORM), body).await
    }

    async fn session(&self) -> String {
        let res = self.login(INITIAL, true).await;
        assert_eq!(res.status(), StatusCode::SEE_OTHER);
        pair(&res, "fusion_desk_auth=")
    }

    async fn account(&self, token: &str) -> StatusCode {
        self.request(tls("/account").header(COOKIE, token), "")
            .await
            .status()
    }

    async fn change(&self, token: &str, current: &str, next: &str) -> StatusCode {
        let body = serde_json::json!({"current": current, "next": next});
        self.request(
            post("/account/password", JSON).header(COOKIE, token),
            body.to_string(),
        )
        .await
        .status()
    }
}

fn tls(path: &str) -> Builder {
    Request::builder()
        .uri(path)
        .extension(Conn { tls: true })
        .header("host", "test.local")
}

fn post(path: &str, mime: &str) -> Builder {
    tls(path)
        .method("POST")
        .header(ORIGIN, "https://test.local")
        .header(CONTENT_TYPE, mime)
}

fn cookie<'a>(res: &'a Response, name: &str) -> &'a str {
    res.headers()
        .get_all(SET_COOKIE)
        .iter()
        .find_map(|v| {
            let val = v.to_str().ok()?;
            val.starts_with(name).then_some(val)
        })
        .unwrap()
}

fn pair(res: &Response, name: &str) -> String {
    cookie(res, name).split(';').next().unwrap().to_owned()
}

async fn text(res: Response) -> String {
    String::from_utf8(to_bytes(res.into_body(), 64 * 1024).await.unwrap().to_vec()).unwrap()
}

#[tokio::test]
async fn login_is_public_but_assets_and_account_are_private() {
    let site = Site::new();
    let res = site
        .request(tls("/").header("accept", "text/html"), "")
        .await;
    assert_eq!(res.headers()["location"], "/login");
    for path in ["/account", "/ws", "/assets/private.js"] {
        let res = site.request(tls(path), "").await;
        assert_eq!(res.status(), StatusCode::UNAUTHORIZED);
        assert_eq!(res.headers()["cache-control"], "no-store");
    }
    let res = site
        .request(tls("/login").header("accept-language", "zh-CN"), "")
        .await;
    assert!(
        res.headers()["content-security-policy"]
            .to_str()
            .unwrap()
            .contains("form-action 'self'")
    );
    let page = text(res).await;
    assert!(page.contains("用户名"));
    assert!(page.contains("name=\"remember\" checked"));
    assert!(!page.contains("private console"));
    assert!(!page.contains(INITIAL));
    let reflected = site
        .request(
            post("/login", FORM),
            "username=%22%3E%3Cscript%3E&password=sample-failure",
        )
        .await;
    assert_eq!(reflected.status(), StatusCode::UNAUTHORIZED);
    let html = text(reflected).await;
    assert!(html.contains("&quot;&gt;&lt;script&gt;"));
    assert!(!html.contains("<script>"));
    assert!(!html.contains("sample-failure"));
}

#[tokio::test]
async fn remembered_login_is_optional_and_relogin_retires_the_prior_cookie() {
    let site = Site::new();
    let login = site.login(INITIAL, true).await;
    let auth = cookie(&login, "fusion_desk_auth=");
    for flag in ["HttpOnly", "Secure", "SameSite=Strict", "Max-Age=604800"] {
        assert!(auth.contains(flag));
    }
    let name = pair(&login, "fusion_desk_user=");
    let first = pair(&login, "fusion_desk_auth=");
    let html = text(site.request(tls("/login").header(COOKIE, name), "").await).await;
    assert!(html.contains("value=\"operator\""));
    let res = site
        .request(
            post("/login", FORM).header(COOKIE, &first),
            format!("username=operator&password={INITIAL}"),
        )
        .await;
    assert_eq!(res.status(), StatusCode::SEE_OTHER);
    assert!(!cookie(&res, "fusion_desk_auth=").contains("Max-Age"));
    assert!(cookie(&res, "fusion_desk_user=").contains("Max-Age=0"));
    assert_eq!(site.account(&first).await, StatusCode::UNAUTHORIZED);
    assert_eq!(
        site.account(&pair(&res, "fusion_desk_auth=")).await,
        StatusCode::OK
    );
}

#[tokio::test]
async fn legacy_config_prefills_admin_and_accepts_the_original_basic_client() {
    let mut site = Site::new();
    let path = site.temp.path().join("web.toml");
    let config = fs::read_to_string(&path)
        .unwrap()
        .replace("username = \"operator\"\n", "");
    fs::write(&path, config).unwrap();
    site.router = load(site.temp.path());
    let html = text(site.request(tls("/login"), "").await).await;
    assert!(html.contains("value=\"admin\""));
    let res = site
        .request(
            post("/login", FORM),
            format!("username=admin&password={INITIAL}"),
        )
        .await;
    assert_eq!(res.status(), StatusCode::SEE_OTHER);
    let basic = STANDARD.encode(format!("previous-client:{INITIAL}"));
    let res = site
        .request(tls("/").header(AUTHORIZATION, format!("Basic {basic}")), "")
        .await;
    assert_eq!(res.status(), StatusCode::OK);
}

#[tokio::test]
async fn configured_username_applies_to_form_and_basic_login() {
    let site = Site::new();
    for (name, expected) in [
        ("other", StatusCode::UNAUTHORIZED),
        ("operator", StatusCode::OK),
    ] {
        let token = STANDARD.encode(format!("{name}:{INITIAL}"));
        let res = site
            .request(tls("/").header(AUTHORIZATION, format!("Basic {token}")), "")
            .await;
        assert_eq!(res.status(), expected);
    }
    let res = site
        .request(
            post("/login", FORM),
            format!("username=other&password={INITIAL}"),
        )
        .await;
    assert_eq!(res.status(), StatusCode::UNAUTHORIZED);
    assert!(!res.headers().contains_key(SET_COOKIE));
}

#[tokio::test]
async fn changing_password_requires_tls_session_same_origin_and_current_password() {
    let site = Site::new();
    let token = site.session().await;
    for path in ["/logout", "/account/password"] {
        let res = site.request(tls(path).header(COOKIE, &token), "").await;
        assert_eq!(res.status(), StatusCode::METHOD_NOT_ALLOWED);
    }
    let plain = Request::builder().uri("/").header(COOKIE, &token);
    assert_eq!(
        site.request(plain, "").await.status(),
        StatusCode::UNAUTHORIZED
    );
    for path in ["/login", "/logout", "/account/password"] {
        for origin in [
            None,
            Some("http://test.local"),
            Some("https://other.local"),
            Some("null"),
        ] {
            let mut req = tls(path).method("POST").header(COOKIE, &token);
            if let Some(origin) = origin {
                req = req.header(ORIGIN, origin);
            }
            assert_eq!(site.request(req, "").await.status(), StatusCode::FORBIDDEN);
        }
    }
    assert_eq!(
        site.change("fusion_desk_auth=invalid", INITIAL, NEW).await,
        StatusCode::UNAUTHORIZED
    );
    let req = |mime| post("/account/password", mime).header(COOKIE, &token);
    assert_eq!(
        site.request(req(FORM), "").await.status(),
        StatusCode::UNSUPPORTED_MEDIA_TYPE
    );
    assert_eq!(
        site.request(req(JSON), "x".repeat(8193)).await.status(),
        StatusCode::PAYLOAD_TOO_LARGE
    );
    assert_eq!(
        site.request(req(JSON), "{}").await.status(),
        StatusCode::BAD_REQUEST
    );
    assert_eq!(
        site.change(&token, "wrong", NEW).await,
        StatusCode::FORBIDDEN
    );
    for invalid in [
        "short",
        "                   ",
        &"a".repeat(129),
        &"界".repeat(14),
    ] {
        assert_eq!(
            site.change(&token, INITIAL, invalid).await,
            StatusCode::UNPROCESSABLE_ENTITY
        );
    }
    assert_eq!(site.account(&token).await, StatusCode::OK);
}

#[tokio::test]
async fn rotation_persists_only_a_hash_and_revokes_all_sessions() {
    let mut site = Site::new();
    let first = site.session().await;
    let second = site.session().await;
    assert_eq!(
        site.change(&first, INITIAL, NEW).await,
        StatusCode::NO_CONTENT
    );
    for token in [first, second] {
        assert_eq!(site.account(&token).await, StatusCode::UNAUTHORIZED);
    }
    let file = fs::read_to_string(site.temp.path().join("web.toml")).unwrap();
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let meta = fs::metadata(site.temp.path().join("web.toml")).unwrap();
        assert_eq!(meta.permissions().mode() & 0o077, 0);
    }
    assert!(file.contains("# keep this deployment comment"));
    assert!(file.contains("password_hash = \"$argon2id$"));
    assert!(!file.contains(INITIAL));
    assert!(!file.contains(NEW));
    assert!(Config::from_str(&format!("{file}\npassword = \"{INITIAL}\"")).is_err());
    assert!(Config::from_str(&file.replace("$argon2id$", "$bad$")).is_err());
    assert_eq!(
        site.login(INITIAL, false).await.status(),
        StatusCode::UNAUTHORIZED
    );
    site.router = load(site.temp.path());
    let logged_in = site.login(NEW, false).await;
    assert_eq!(logged_in.status(), StatusCode::SEE_OTHER);
    let session = pair(&logged_in, "fusion_desk_auth=");
    assert_eq!(
        site.change(&session, NEW, NEW).await,
        StatusCode::UNPROCESSABLE_ENTITY
    );
    assert_eq!(
        site.change(&session, NEW, &"界".repeat(15)).await,
        StatusCode::NO_CONTENT
    );
}

#[tokio::test]
async fn config_conflicts_leave_existing_password_and_session_usable() {
    let site = Site::new();
    let session = site.session().await;
    let path = site.temp.path().join("web.toml");
    let external = fs::read_to_string(&path)
        .unwrap()
        .replace(INITIAL, "externally-edited");
    fs::write(&path, &external).unwrap();
    assert_eq!(
        site.change(&session, INITIAL, NEW).await,
        StatusCode::SERVICE_UNAVAILABLE
    );
    assert_eq!(fs::read_to_string(&path).unwrap(), external);
    fs::rename(&path, site.temp.path().join("moved.toml")).unwrap();
    assert_eq!(
        site.change(&session, INITIAL, NEW).await,
        StatusCode::SERVICE_UNAVAILABLE
    );
    assert_eq!(site.account(&session).await, StatusCode::OK);
    assert_eq!(
        site.login(INITIAL, false).await.status(),
        StatusCode::SEE_OTHER
    );
}

#[tokio::test]
async fn simultaneous_edits_can_only_commit_once() {
    let site = Site::new();
    let a = site.session().await;
    let b = site.session().await;
    let (one, two) = tokio::join!(
        site.change(&a, INITIAL, NEW),
        site.change(&b, INITIAL, "other proposed password")
    );
    let mut results = [one, two];
    results.sort();
    assert_eq!(results, [StatusCode::NO_CONTENT, StatusCode::UNAUTHORIZED]);
}

// Cross-feature invariant: a browser password change rotates the shared
// credential and must revoke native-controller bearer sessions too, not just
// the browser cookies.
async fn native_token(site: &Site, password: &str) -> String {
    let body = serde_json::json!({"password": password});
    let res = site
        .request(
            tls("/api/native/v1/login")
                .method("POST")
                .header(CONTENT_TYPE, JSON),
            body.to_string(),
        )
        .await;
    assert_eq!(res.status(), StatusCode::OK);
    let bytes = to_bytes(res.into_body(), 4096).await.unwrap();
    serde_json::from_slice::<serde_json::Value>(&bytes).unwrap()["token"]
        .as_str()
        .unwrap()
        .to_owned()
}

async fn native_status(site: &Site, token: &str) -> StatusCode {
    site.request(
        tls("/account").header(AUTHORIZATION, format!("Bearer {token}")),
        "",
    )
    .await
    .status()
}

#[tokio::test]
async fn password_change_revokes_native_sessions() {
    let site = Site::new();
    let token = native_token(&site, INITIAL).await;
    assert_ne!(
        native_status(&site, &token).await,
        StatusCode::UNAUTHORIZED,
        "fresh native bearer token must authenticate"
    );

    let session = site.session().await;
    assert_eq!(
        site.change(&session, INITIAL, NEW).await,
        StatusCode::NO_CONTENT
    );

    assert_eq!(
        native_status(&site, &token).await,
        StatusCode::UNAUTHORIZED,
        "a password change must revoke the native bearer session"
    );
}
