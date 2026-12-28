//! Release checks for the web controller service. The server never downloads
//! or replaces itself: it only detects a newer GitHub release, logs it, and
//! exposes the result to signed-in controllers. Detection is opt-out because
//! the deployment is private and the check is a single HTTPS GET to GitHub.

use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime};

use axum::extract::State;
use axum::http::{HeaderMap, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::get;
use axum::{Json, Router};
use serde::{Deserialize, Serialize};

use crate::http::App;

/// Signed-in controllers can read what the server already knows about its own
/// version; anyone else learns nothing. Read-only: the server never downloads
/// or replaces itself.
pub fn status_router(app: Arc<App>, monitor: Arc<UpdateMonitor>) -> Router {
    Router::new()
        .route("/api/server/update-status", get(update_status))
        .with_state((app, monitor))
}

type StatusState = (Arc<App>, Arc<UpdateMonitor>);

async fn update_status(State((app, monitor)): State<StatusState>, headers: HeaderMap) -> Response {
    let signed_in = app.auth.as_ref().is_some_and(|auth| auth.accepts(&headers));
    if !signed_in {
        return (StatusCode::UNAUTHORIZED, "unauthorized\n").into_response();
    }
    Json(serde_json::json!({
        "current": monitor.current(),
        "latest": monitor.snapshot(),
    }))
    .into_response()
}

/// The release feed for this deployment's own repository.
const RELEASE_URL: &str = "https://api.github.com/repos/dahai80/fusion-desk/releases/latest";

/// The `[update]` section of the web config. Checks are on by default and can
/// be turned off where the deployment forbids any outbound traffic.
#[derive(Debug, Deserialize)]
#[serde(default)]
pub struct UpdateConfig {
    pub enabled: bool,
    pub interval_hours: u64,
}

impl Default for UpdateConfig {
    fn default() -> Self {
        Self {
            enabled: true,
            interval_hours: 12,
        }
    }
}

#[derive(Debug, Clone, Serialize)]
pub struct LatestRelease {
    pub tag: String,
    pub url: String,
    /// Unix seconds of the moment the feed was last read.
    pub checked_at: u64,
}

pub struct UpdateMonitor {
    current: &'static str,
    latest: Mutex<Option<LatestRelease>>,
}

impl UpdateMonitor {
    pub fn new(current: &'static str) -> Self {
        Self {
            current,
            latest: Mutex::new(None),
        }
    }

    pub fn current(&self) -> &'static str {
        self.current
    }

    pub fn snapshot(&self) -> Option<LatestRelease> {
        self.latest.lock().unwrap().clone()
    }

    /// Record one feed response. Returns whether the release is newer than
    /// the running version; a bad response keeps the previous snapshot.
    pub fn record(&self, body: &str, now: SystemTime) -> anyhow::Result<bool> {
        let json: serde_json::Value =
            serde_json::from_str(body).map_err(|_| anyhow::anyhow!("the release feed is not JSON"))?;
        let tag = json["tag_name"]
            .as_str()
            .filter(|tag| !tag.trim().is_empty())
            .ok_or_else(|| anyhow::anyhow!("the release feed has no tag_name"))?
            .trim().to_string();
        let url = json["html_url"].as_str().unwrap_or(RELEASE_URL).to_string();
        let checked_at = now
            .duration_since(SystemTime::UNIX_EPOCH)
            .map(|d| d.as_secs())
            .unwrap_or(0);
        let newer = is_newer(&tag, self.current)
            .ok_or_else(|| anyhow::anyhow!("the release tag '{tag}' is not a version"))?;
        tracing::info!(
            "release check: running {} , latest {} ({}), update {}",
            self.current,
            tag,
            RELEASE_URL,
            if newer { "available" } else { "not needed" }
        );
        *self.latest.lock().unwrap() = Some(LatestRelease {
            tag,
            url,
            checked_at,
        });
        Ok(newer)
    }

    /// Periodic checks in the background. Never fatal: failures are logged
    /// and the next tick retries.
    pub fn spawn(self: &Arc<Self>, enabled: bool, interval: Duration) {
        if !enabled {
            tracing::info!("release checks are disabled by configuration");
            return;
        }
        let monitor = Arc::clone(self);
        tokio::spawn(async move {
            // Let startup finish before the first outbound request.
            tokio::time::sleep(Duration::from_secs(30)).await;
            loop {
                let result =
                    tokio::task::spawn_blocking(|| fetch_latest().map(|body| (body, SystemTime::now())))
                        .await;
                match result {
                    Ok(Ok((body, now))) => {
                        if let Err(error) = monitor.record(&body, now) {
                            tracing::warn!("release check failed: {error:#}");
                        }
                    }
                    Ok(Err(error)) => tracing::warn!("release check failed: {error:#}"),
                    Err(error) => tracing::warn!("release check task failed: {error}"),
                }
                tokio::time::sleep(interval).await;
            }
        });
    }
}

fn fetch_latest() -> anyhow::Result<String> {
    let mut response = ureq::get(RELEASE_URL)
        .header("User-Agent", "fusion-desk-web")
        .header("Accept", "application/vnd.github+json")
        .call()?;
    let status = response.status();
    if status != 200 {
        anyhow::bail!("the release feed answered {status}");
    }
    Ok(response.body_mut().read_to_string()?)
}

/// Numeric triple comparison. `None` on a tag this build cannot parse.
fn is_newer(latest: &str, current: &str) -> Option<bool> {    fn triple(value: &str) -> Option<[u32; 3]> {
        let value = value.trim().trim_start_matches('v');
        let mut parts = [0u32; 3];
        for (slot, part) in parts.iter_mut().zip(value.split('.')) {
            if part.is_empty() || !part.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            *slot = part.parse().ok()?;
        }
        Some(parts)
    }
    let latest = triple(latest)?;
    let current = triple(current)?;
    Some(latest > current)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn feed(tag: &str) -> String {
        format!(
            r#"{{"tag_name":"{tag}","html_url":"https://github.com/dahai80/fusion-desk/releases/tag/{tag}"}}"#
        )
    }

    #[test]
    fn a_newer_release_tag_is_reported_and_stored() {
        let monitor = UpdateMonitor::new("0.5.1");
        let newer = monitor
            .record(&feed("v0.5.2"), SystemTime::UNIX_EPOCH)
            .unwrap();
        assert!(newer);
        let latest = monitor.snapshot().unwrap();
        assert_eq!(latest.tag, "v0.5.2");
        assert_eq!(
            latest.url,
            "https://github.com/dahai80/fusion-desk/releases/tag/v0.5.2"
        );
        assert_eq!(latest.checked_at, 0);
    }

    #[test]
    fn the_running_version_stays_visible_when_up_to_date() {
        let monitor = UpdateMonitor::new("0.5.1");
        let newer = monitor
            .record(&feed("v0.5.1"), SystemTime::UNIX_EPOCH)
            .unwrap();
        assert!(!newer);
        assert_eq!(monitor.snapshot().unwrap().tag, "v0.5.1");
    }

    #[test]
    fn a_bad_feed_keeps_the_previous_snapshot() {
        let monitor = UpdateMonitor::new("0.5.1");
        monitor
            .record(&feed("v0.5.2"), SystemTime::UNIX_EPOCH)
            .unwrap();
        assert!(monitor.record("not json", SystemTime::UNIX_EPOCH).is_err());
        assert_eq!(monitor.snapshot().unwrap().tag, "v0.5.2");
    }

    #[test]
    fn a_feed_without_a_tag_is_rejected() {
        let monitor = UpdateMonitor::new("0.5.1");
        assert!(monitor.record("{}", SystemTime::UNIX_EPOCH).is_err());
        assert!(monitor.snapshot().is_none());
    }

    #[test]
    fn versions_compare_numerically_not_lexically() {
        assert_eq!(is_newer("v0.10.0", "0.9.9"), Some(true));
        assert_eq!(is_newer("0.5.1", "0.5.1"), Some(false));
        assert_eq!(is_newer("0.4.9", "0.5.1"), Some(false));
        assert_eq!(is_newer("garbage", "0.5.1"), None);
    }

    #[test]
    fn update_check_defaults_to_enabled_every_twelve_hours() {
        let defaults: UpdateConfig = toml::from_str("").unwrap();
        assert!(defaults.enabled);
        assert_eq!(defaults.interval_hours, 12);
        let tuned: UpdateConfig = toml::from_str("enabled = false\ninterval_hours = 6").unwrap();
        assert!(!tuned.enabled);
        assert_eq!(tuned.interval_hours, 6);
    }
}
