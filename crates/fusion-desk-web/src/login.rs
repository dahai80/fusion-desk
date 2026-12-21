use axum::http::{HeaderMap, HeaderValue, StatusCode};
use axum::response::{Html, IntoResponse, Response};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use serde::Deserialize;

const USER_COOKIE: &str = "fusion_desk_user";

#[derive(Deserialize)]
pub(crate) struct Form {
    pub username: String,
    pub password: String,
    pub remember: Option<String>,
}

pub(crate) fn remember_name(username: &str, remember: bool) -> HeaderValue {
    let (name, age) = if remember {
        (URL_SAFE_NO_PAD.encode(username), 30 * 86400)
    } else {
        (String::new(), 0)
    };
    format!("{USER_COOKIE}={name}; Path=/login; HttpOnly; SameSite=Strict; Secure; Max-Age={age}")
        .parse()
        .expect("URL-safe name cookie")
}

// A native form keeps password-manager semantics and never needs access
// to the authenticated SPA or any executable script.
pub(crate) fn page(
    headers: &HeaderMap,
    default_name: &str,
    failed: Option<(&str, bool)>,
    changed: bool,
) -> Response {
    let zh = headers
        .get("accept-language")
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.to_ascii_lowercase().starts_with("zh"));
    let remembered = crate::auth::cookie(headers, USER_COOKIE)
        .and_then(|name| URL_SAFE_NO_PAD.decode(name).ok())
        .and_then(|v| String::from_utf8(v).ok())
        .filter(|v| v.len() <= 128);
    let (name, remember) = failed.unwrap_or((remembered.as_deref().unwrap_or(default_name), true));
    let name = name
        .replace('&', "&amp;")
        .replace('"', "&quot;")
        .replace('<', "&lt;")
        .replace('>', "&gt;");
    let text = |en: &'static str, cn: &'static str| if zh { cn } else { en };
    let message = if failed.is_some() {
        text(
            "Check your username and password.",
            "用户名或密码不正确，请重试。",
        )
    } else if changed {
        text(
            "Password changed. Sign in again.",
            "密码已更新，请重新登录。",
        )
    } else {
        ""
    };
    let html = include_str!("login.html")
        .replace("{{lang}}", text("en", "zh-CN"))
        .replace(
            "{{title}}",
            text("Sign in to fusion-desk", "登录 fusion-desk"),
        )
        .replace("{{username}}", text("Username", "用户名"))
        .replace("{{password}}", text("Password", "密码"))
        .replace(
            "{{remember}}",
            text("Remember this device for 7 days", "在此设备上保持登录 7 天"),
        )
        .replace("{{submit}}", text("Sign in", "登录"))
        .replace("{{message}}", message)
        .replace(
            "{{status}}",
            if failed.is_some() { "alert" } else { "status" },
        )
        .replace("{{checked}}", if remember { "checked" } else { "" })
        .replace("{{name}}", &name);
    let status = if failed.is_some() {
        StatusCode::UNAUTHORIZED
    } else {
        StatusCode::OK
    };
    (status, Html(html)).into_response()
}
