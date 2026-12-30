//! Voice control-plane lane (review-1230 Phase 3): a thin, pure relay
//! between the browser session and the local fusion-osagent voice socket.
//!
//! Trust-point rules: the lane never interprets business payloads — text
//! frames are forwarded to the osagent UDS as NDJSON lines verbatim (the
//! ONLY inspection is the minimal heartbeat marker read for the watchdog),
//! and outbound NDJSON lines from osagent are forwarded to the client as
//! text frames. A 10 s heartbeat silence trips the watchdog exactly once:
//! a `control.preempt(source=watchdog)` is injected into the socket and
//! the lane ends, stopping automation even if the browser vanished.

use std::path::PathBuf;
use std::time::Duration;

use axum::extract::FromRequestParts;
use axum::extract::ws::{Message, WebSocketUpgrade};
use axum::response::{IntoResponse, Response};
use futures_util::{Sink, SinkExt, StreamExt};

pub const VOICE_PROTOCOL: &str = "fusion.voice.v1";
pub const VOICE_AUDIO_PROTOCOL: &str = "fusion.voice-audio.v1";

use serde_json::json;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::UnixStream;
use tokio::sync::mpsc;
use tokio::time::{self, Instant};

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LaneMessage {
    Text(String),
    Binary(Vec<u8>),
}

#[derive(Debug, Clone)]
pub struct VoiceLaneConfig {
    pub osagent_sock: PathBuf,
    pub heartbeat_timeout: Duration,
}

impl VoiceLaneConfig {
    pub fn production(osagent_sock: PathBuf) -> Self {
        Self {
            osagent_sock,
            heartbeat_timeout: Duration::from_secs(10),
        }
    }
}

pub struct VoiceLane {
    cfg: VoiceLaneConfig,
    /// Client-facing inbound (frames the browser sent).
    client_rx: mpsc::Receiver<LaneMessage>,
    /// Client-facing outbound (frames delivered back to the browser).
    client_tx: mpsc::Sender<LaneMessage>,
}

impl VoiceLane {
    pub fn new(
        cfg: VoiceLaneConfig,
        client_rx: mpsc::Receiver<LaneMessage>,
        client_tx: mpsc::Sender<LaneMessage>,
    ) -> Self {
        Self {
            cfg,
            client_rx,
            client_tx,
        }
    }

    /// Runs the lane to completion. Returns when the client disconnects,
    /// the osagent socket dies, or the watchdog fires.
    pub async fn run(mut self) -> Result<(), String> {
        let stream = UnixStream::connect(&self.cfg.osagent_sock)
            .await
            .map_err(|e| format!("osagent voice socket unavailable: {e}"))?;
        let (rd, mut wr) = stream.into_split();
        let mut lines = BufReader::new(rd).lines();
        let (uds_tx, mut uds_rx) = mpsc::channel::<String>(64);
        let mut watchdog_last = Instant::now();
        let mut watchdog_fired = false;
        let mut tick = time::interval(Duration::from_secs(1));

        loop {
            tokio::select! {
                biased;
                line = lines.next_line() => {
                    match line {
                        Ok(Some(line)) => {
                            watchdog_last = Instant::now();
                            if self.client_tx.send(LaneMessage::Text(line)).await.is_err() {
                                return Ok(());
                            }
                        }
                        Ok(None) | Err(_) => return Err("osagent voice socket closed".into()),
                    }
                }
                Some(line) = uds_rx.recv() => {
                    if wr.write_all(line.as_bytes()).await.is_err()
                        || wr.write_all(b"\n").await.is_err()
                    {
                        return Err("osagent voice socket write failed".into());
                    }
                }
                frame = self.client_rx.recv() => {
                    match frame {
                        Some(LaneMessage::Text(text)) => {
                            watchdog_last = Instant::now();
                            if is_heartbeat(&text) {
                                // Heartbeats are watchdog traffic only; they
                                // are never forwarded to osagent.
                            } else {
                                let _ = uds_tx.send(text).await;
                            }
                        }
                        Some(LaneMessage::Binary(_)) => {
                            // The events lane carries JSON only; binary
                            // (audio PCM) rides the separate voice lane.
                        }
                        None => {
                            // Client went away: the watchdog still owes one
                            // preempt before the lane ends.
                            if !watchdog_fired {
                                watchdog_fired = true;
                                write_line(&mut wr, watchdog_preempt()).await?;
                            }
                            return Ok(());
                        }
                    }
                }
                _ = tick.tick() => {
                    if !watchdog_fired && watchdog_last.elapsed() >= self.cfg.heartbeat_timeout {
                        watchdog_fired = true;
                        tracing::warn!("voice lane watchdog: no heartbeat for {:?}, injecting preempt", self.cfg.heartbeat_timeout);
                        write_line(&mut wr, watchdog_preempt()).await?;
                        return Ok(());
                    }
                }
            }
        }
    }
}

async fn write_line(wr: &mut tokio::net::unix::OwnedWriteHalf, line: String) -> Result<(), String> {
    wr.write_all(line.as_bytes())
        .await
        .map_err(|e| format!("osagent voice socket write failed: {e}"))?;
    wr.write_all(b"\n")
        .await
        .map_err(|e| format!("osagent voice socket write failed: {e}"))?;
    wr.flush()
        .await
        .map_err(|e| format!("osagent voice socket flush failed: {e}"))
}

static VOICE_SOCK: std::sync::RwLock<Option<PathBuf>> = std::sync::RwLock::new(None);
static SPEECH_WS: std::sync::RwLock<Option<String>> = std::sync::RwLock::new(None);

/// Publishes the browser voice endpoints' configuration (set once at
/// startup from the web config). Unset lanes stay refused (fail-closed).
pub fn configure(voice_sock: Option<PathBuf>, speech_ws: Option<String>) {
    *VOICE_SOCK.write().unwrap() = voice_sock;
    *SPEECH_WS.write().unwrap() = speech_ws;
}

/// Browser voice endpoints, mounted behind the standard cookie-session
/// auth middleware. The WS handshake additionally requires a same-origin
/// Origin header (cookie CSRF defense) and an explicit lane configuration.
pub fn router() -> axum::Router {
    use axum::routing::get;
    axum::Router::new()
        .route("/ws/voice", get(voice_ws_events))
        .route("/ws/voice-audio", get(voice_ws_audio))
}

async fn voice_ws_events(req: axum::extract::Request) -> Response {
    let (mut parts, _) = req.into_parts();
    if !crate::security::same_origin(&parts.headers) {
        return forbidden();
    }
    let Some(path) = VOICE_SOCK.read().unwrap().clone() else {
        tracing::warn!("browser voice lane requested but osagent_voice_sock is not configured");
        return forbidden();
    };
    match WebSocketUpgrade::from_request_parts(&mut parts, &()).await {
        Ok(ws) => ws
            .protocols([VOICE_PROTOCOL])
            .on_upgrade(move |socket| async move {
                voice_session(socket, VoiceLaneConfig::production(path)).await;
            }),
        Err(err) => err.into_response(),
    }
}

async fn voice_ws_audio(req: axum::extract::Request) -> Response {
    let (mut parts, _) = req.into_parts();
    if !crate::security::same_origin(&parts.headers) {
        return forbidden();
    }
    let Some(url) = SPEECH_WS.read().unwrap().clone() else {
        tracing::warn!("browser voice audio lane requested but speech_audio_ws is not configured");
        return forbidden();
    };
    match WebSocketUpgrade::from_request_parts(&mut parts, &()).await {
        Ok(ws) => ws
            .protocols([VOICE_AUDIO_PROTOCOL])
            .on_upgrade(move |socket| voice_audio_session(socket, url)),
        Err(err) => err.into_response(),
    }
}

fn forbidden() -> Response {
    (axum::http::StatusCode::FORBIDDEN, "voice lane unavailable").into_response()
}

/// WebSocket glue for the audio lane: a byte-pure passthrough between the
/// client WS and the local fusion-speech `/stream/audio` WS (loopback).
/// No parsing, no inspection: text control frames and binary PCM frames
/// are forwarded verbatim in both directions. All watchdog and relay
/// semantics live on the events lane.
pub async fn voice_audio_session<S>(socket: S, speech_url: String)
where
    S: futures_util::Stream<Item = Result<Message, axum::Error>>
        + Sink<Message, Error = axum::Error>
        + Unpin,
{
    use tokio_tungstenite::tungstenite::Message as TsMessage;

    let (mut ws, _resp) = match tokio_tungstenite::connect_async(&speech_url).await {
        Ok(v) => v,
        Err(e) => {
            tracing::warn!("speech audio upstream unavailable at {speech_url}: {e}");
            return;
        }
    };
    let (mut sink, mut upstream) = ws.split();
    let (mut writer, mut reader) = socket.split();

    let to_speech = async move {
        while let Some(msg) = reader.next().await {
            match msg {
                Ok(Message::Text(t)) => {
                    if sink
                        .send(TsMessage::text(t.as_str().to_owned()))
                        .await
                        .is_err()
                    {
                        break;
                    }
                }
                Ok(Message::Binary(b)) => {
                    if sink.send(TsMessage::binary(b)).await.is_err() {
                        break;
                    }
                }
                Ok(Message::Close(_)) | Err(_) => break,
                // Ping/Pong are handled by the client protocol stacks.
                Ok(_) => {}
            }
        }
    };

    let to_client = async move {
        while let Some(msg) = upstream.next().await {
            let out = match msg {
                Ok(TsMessage::Text(t)) => Message::text(t.as_str().to_owned()),
                Ok(TsMessage::Binary(b)) => Message::Binary(b),
                Ok(TsMessage::Close(_)) | Err(_) => break,
                Ok(_) => continue,
            };
            if writer.send(out).await.is_err() {
                break;
            }
        }
    };

    tokio::select! {
        _ = to_speech => {},
        _ = to_client => {},
    }
}

/// WebSocket glue for the events lane: pumps WS text frames into a
/// [`VoiceLane`] and NDJSON lines back as text frames. Used by the
/// `fusion.voice.v1` mobile subprotocol; the lane itself carries all
/// watchdog and relay semantics.
pub async fn voice_session<S>(socket: S, cfg: VoiceLaneConfig)
where
    S: futures_util::Stream<Item = Result<Message, axum::Error>>
        + Sink<Message, Error = axum::Error>
        + Unpin,
{
    let (client_tx, client_rx) = mpsc::channel::<LaneMessage>(64);
    let (out_tx, mut out_rx) = mpsc::channel::<LaneMessage>(64);
    let (mut writer, mut reader) = socket.split();

    let inbound = async move {
        while let Some(msg) = reader.next().await {
            match msg {
                Ok(Message::Text(t)) => {
                    if client_tx
                        .send(LaneMessage::Text(t.as_str().to_owned()))
                        .await
                        .is_err()
                    {
                        break;
                    }
                }
                // The events lane carries JSON only; audio PCM rides the
                // separate voice lane.
                Ok(Message::Binary(_)) => {}
                Ok(Message::Close(_)) | Err(_) => break,
                Ok(_) => {}
            }
        }
        // Dropping the sender is what makes the lane owe its watchdog
        // preempt before it ends.
    };

    let outbound = async move {
        while let Some(LaneMessage::Text(line)) = out_rx.recv().await {
            if writer.send(Message::text(line)).await.is_err() {
                break;
            }
        }
    };

    let lane = tokio::spawn(async move { VoiceLane::new(cfg, client_rx, out_tx).run().await });
    tokio::select! {
        _ = inbound => {},
        _ = outbound => {},
    }
    if let Ok(Err(e)) = lane.await {
        tracing::warn!("voice lane ended: {e}");
    }
}

fn watchdog_preempt() -> String {
    json!({
        "type": "control.preempt",
        "schema_version": "1.0",
        "event_id": uuid::Uuid::new_v4().to_string(),
        "session_id": "desk-watchdog",
        "seq": 0,
        "ts_ms": std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_millis() as u64)
            .unwrap_or(0),
        "source": "watchdog",
        "new_plan_epoch": 1,
        "cancel_before_seq": 0,
        "flush_tts": true,
        "clear_overlay": true,
        "reason": "heartbeat lost 10s, automation stopped by desk-web watchdog",
    })
    .to_string()
}

fn is_heartbeat(text: &str) -> bool {
    // Minimal, allocation-light marker read. Anything that does not carry
    // the heartbeat marker is forwarded untouched (pure relay).
    serde_json::from_str::<serde_json::Value>(text)
        .ok()
        .map(|v| {
            v.get("type").and_then(|t| t.as_str()) == Some("heartbeat")
                || v.get("kind").and_then(|t| t.as_str()) == Some("heartbeat")
        })
        .unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::extract::ws::Message;
    use futures_util::Sink;
    use std::pin::Pin;
    use std::sync::{Arc, Mutex};
    use std::task::{Context, Poll};
    use tokio::net::UnixListener;

    async fn temp_sock(dir: &str) -> PathBuf {
        let path = std::env::temp_dir().join(format!("fdw-voice-{dir}.sock"));
        let _ = std::fs::remove_file(&path);
        path
    }

    async fn spawn_server(
        listener: UnixListener,
    ) -> (mpsc::Sender<String>, mpsc::Receiver<String>) {
        let (in_tx, mut in_rx) = mpsc::channel::<String>(16);
        let (out_tx, out_rx) = mpsc::channel::<String>(16);
        tokio::spawn(async move {
            let mut out_rx = out_rx;
            let (stream, _) = listener.accept().await.unwrap();
            let (rd, mut wr) = stream.into_split();
            let mut lines = BufReader::new(rd).lines();
            loop {
                tokio::select! {
                    line = lines.next_line() => {
                        match line {
                            Ok(Some(l)) => { in_tx.send(l).await.unwrap(); }
                            _ => break,
                        }
                    }
                    Some(l) = out_rx.recv() => {
                        wr.write_all(l.as_bytes()).await.unwrap();
                        wr.write_all(b"\n").await.unwrap();
                    }
                }
            }
        });
        (out_tx, in_rx)
    }

    fn lane(
        cfg: VoiceLaneConfig,
    ) -> (
        VoiceLane,
        mpsc::Sender<LaneMessage>,
        mpsc::Receiver<LaneMessage>,
    ) {
        let (in_tx, in_rx) = mpsc::channel(16);
        let (out_tx, out_rx) = mpsc::channel(16);
        (VoiceLane::new(cfg, in_rx, out_tx), in_tx, out_rx)
    }

    #[tokio::test]
    async fn text_frames_are_relayed_to_osagent_as_ndjson_lines() {
        let sock = temp_sock("fwd").await;
        let listener = UnixListener::bind(&sock).unwrap();
        let (srv_out, mut srv_in) = spawn_server(listener).await;
        let cfg = VoiceLaneConfig {
            osagent_sock: sock,
            heartbeat_timeout: Duration::from_secs(60),
        };
        let (lane, client_tx, mut client_rx) = lane(cfg);
        tokio::spawn(lane.run());
        client_tx
            .send(LaneMessage::Text(
                r#"{"type":"os.action","step_id":"s1"}"#.into(),
            ))
            .await
            .unwrap();
        let line = tokio::time::timeout(Duration::from_secs(2), srv_in.recv())
            .await
            .unwrap()
            .unwrap();
        assert!(line.contains("\"step_id\":\"s1\""));
        // Outbound from osagent reaches the client as text.
        srv_out
            .send(r#"{"type":"control.preempt"}"#.into())
            .await
            .unwrap();
        let msg = tokio::time::timeout(Duration::from_secs(2), client_rx.recv())
            .await
            .unwrap()
            .unwrap();
        assert!(matches!(msg, LaneMessage::Text(t) if t.contains("control.preempt")));
    }

    #[tokio::test]
    async fn binary_frames_never_reach_the_events_socket() {
        let sock = temp_sock("bind").await;
        let listener = UnixListener::bind(&sock).unwrap();
        let (_srv_out, mut srv_in) = spawn_server(listener).await;
        let cfg = VoiceLaneConfig {
            osagent_sock: sock,
            heartbeat_timeout: Duration::from_secs(60),
        };
        let (lane, client_tx, _client_rx) = lane(cfg);
        tokio::spawn(lane.run());
        client_tx
            .send(LaneMessage::Binary(vec![0u8; 32]))
            .await
            .unwrap();
        tokio::time::sleep(Duration::from_millis(100)).await;
        assert!(srv_in.try_recv().is_err());
    }

    #[tokio::test]
    async fn heartbeat_silence_trips_watchdog_preempt_exactly_once() {
        let sock = temp_sock("wd").await;
        let listener = UnixListener::bind(&sock).unwrap();
        let (_srv_out, mut srv_in) = spawn_server(listener).await;
        let cfg = VoiceLaneConfig {
            osagent_sock: sock,
            heartbeat_timeout: Duration::from_millis(300),
        };
        let (lane, client_tx, _client_rx) = lane(cfg);
        tokio::spawn(lane.run());
        client_tx
            .send(LaneMessage::Text(r#"{"kind":"heartbeat"}"#.into()))
            .await
            .unwrap();
        tokio::time::sleep(Duration::from_millis(100)).await;
        assert!(
            srv_in.try_recv().is_err(),
            "heartbeat must not be forwarded"
        );
        // Silence past the timeout: exactly one preempt.
        let first = tokio::time::timeout(Duration::from_secs(3), srv_in.recv())
            .await
            .unwrap()
            .unwrap();
        assert!(first.contains("\"source\":\"watchdog\""));
        // Contract floor: osagent rejects new_plan_epoch < 1, so a 0 here
        // would silently void the watchdog preempt.
        assert!(first.contains("\"new_plan_epoch\":1"));
        tokio::time::sleep(Duration::from_millis(1200)).await;
        assert!(
            srv_in.try_recv().is_err(),
            "watchdog must fire exactly once"
        );
    }

    #[tokio::test]
    async fn heartbeats_keep_the_lane_alive() {
        let sock = temp_sock("hb").await;
        let listener = UnixListener::bind(&sock).unwrap();
        let (srv_out, mut srv_in) = spawn_server(listener).await;
        let cfg = VoiceLaneConfig {
            osagent_sock: sock,
            heartbeat_timeout: Duration::from_millis(400),
        };
        let (lane, client_tx, mut client_rx) = lane(cfg);
        tokio::spawn(lane.run());
        for _ in 0..4 {
            client_tx
                .send(LaneMessage::Text(r#"{"type":"heartbeat"}"#.into()))
                .await
                .unwrap();
            tokio::time::sleep(Duration::from_millis(200)).await;
        }
        assert!(
            srv_in.try_recv().is_err(),
            "no watchdog preempt while beating"
        );
        // And a real event forwarded right after still flows.
        client_tx
            .send(LaneMessage::Text(
                r#"{"type":"os.overlay","op":"clear"}"#.into(),
            ))
            .await
            .unwrap();
        let line = tokio::time::timeout(Duration::from_secs(2), srv_in.recv())
            .await
            .unwrap()
            .unwrap();
        assert!(line.contains("os.overlay"));
        srv_out
            .send(r#"{"type":"speech.asr","state":"final"}"#.into())
            .await
            .unwrap();
        let msg = tokio::time::timeout(Duration::from_secs(2), client_rx.recv())
            .await
            .unwrap()
            .unwrap();
        assert!(matches!(msg, LaneMessage::Text(t) if t.contains("speech.asr")));
    }

    #[tokio::test]
    async fn client_vanishing_still_owes_one_preempt() {
        let sock = temp_sock("van").await;
        let listener = UnixListener::bind(&sock).unwrap();
        let (_srv_out, mut srv_in) = spawn_server(listener).await;
        let cfg = VoiceLaneConfig {
            osagent_sock: sock,
            heartbeat_timeout: Duration::from_secs(60),
        };
        let (lane, client_tx, _client_rx) = lane(cfg);
        tokio::spawn(lane.run());
        drop(client_tx); // browser vanished
        let line = tokio::time::timeout(Duration::from_secs(2), srv_in.recv())
            .await
            .unwrap()
            .unwrap();
        assert!(line.contains("\"source\":\"watchdog\""));
    }

    #[tokio::test]
    async fn missing_socket_fails_fast_with_clear_error() {
        let cfg = VoiceLaneConfig {
            osagent_sock: std::env::temp_dir().join("fdw-voice-nope.sock"),
            heartbeat_timeout: Duration::from_secs(1),
        };
        let (lane, _tx, _rx) = lane(cfg);
        let err = lane.run().await.unwrap_err();
        assert!(err.contains("osagent voice socket unavailable"));
    }

    #[tokio::test]
    async fn voice_session_relays_ws_text_and_binary_is_ignored() {
        let sock = temp_sock("ws").await;
        let listener = UnixListener::bind(&sock).unwrap();
        let (srv_out, mut srv_in) = spawn_server(listener).await;
        let cfg = VoiceLaneConfig {
            osagent_sock: sock,
            heartbeat_timeout: Duration::from_secs(60),
        };
        let sent = Arc::new(Mutex::new(Vec::<Message>::new()));
        let ws = MockWs::new(
            vec![
                Ok(Message::text(r#"{"type":"os.action","step_id":"s9"}"#)),
                Ok(Message::Binary(vec![1u8; 8].into())),
            ],
            sent.clone(),
        );
        tokio::spawn(voice_session(ws, cfg));
        let line = tokio::time::timeout(Duration::from_secs(2), srv_in.recv())
            .await
            .unwrap()
            .unwrap();
        assert!(line.contains("\"step_id\":\"s9\""));
        tokio::time::sleep(Duration::from_millis(100)).await;
        assert!(
            srv_in.try_recv().is_err(),
            "binary frames must never reach the events socket"
        );
        srv_out
            .send(r#"{"type":"safety.approval_required"}"#.into())
            .await
            .unwrap();
        let deadline = Instant::now() + Duration::from_secs(2);
        loop {
            let found = {
                let guard = sent.lock().unwrap();
                guard.iter().any(|m| {
                    matches!(m, Message::Text(t) if t.as_str().contains("safety.approval_required"))
                })
            };
            if found || Instant::now() > deadline {
                assert!(found, "outbound NDJSON line must reach the WS client");
                break;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }

    #[tokio::test]
    async fn browser_voice_router_requires_same_origin_and_config() {
        use axum::body::Body;
        use axum::http::header::{AUTHORIZATION, HOST, ORIGIN};
        use axum::http::{Request, StatusCode};
        use axum::middleware;
        use tower::ServiceExt;

        let basic = format!("Basic {}", use_base64("admin:pw"));
        let app = std::sync::Arc::new(crate::http::App {
            link: test_link().into(),
            auth: Some(crate::auth::Auth::new("pw".into())),
            identity: crate::identity::load(None),
        });
        let svc = router().layer(middleware::from_fn_with_state(
            app.clone(),
            crate::auth::check,
        ));

        // Voice disabled by default in this process (fresh test binary),
        // but the origin guard must fire first: no Origin header -> 403.
        let req = Request::builder()
            .uri("/ws/voice")
            .header(AUTHORIZATION, &basic)
            .extension(crate::http::Conn { tls: true })
            .body(Body::empty())
            .unwrap();
        let res = svc.clone().oneshot(req).await.unwrap();
        assert_eq!(res.status(), StatusCode::FORBIDDEN, "missing Origin");

        // Same origin but the lane is not configured -> 403 (fail-closed).
        configure(None, None);
        let req = Request::builder()
            .uri("/ws/voice")
            .header(AUTHORIZATION, &basic)
            .header(HOST, "web.local")
            .header(ORIGIN, "https://web.local")
            .extension(crate::http::Conn { tls: true })
            .body(Body::empty())
            .unwrap();
        let res = svc.clone().oneshot(req).await.unwrap();
        assert_eq!(res.status(), StatusCode::FORBIDDEN, "voice not configured");

        // Configured: the guards pass and the WS upgrade is attempted
        // (plain request -> upgrade error 400, not 401/403).
        configure(
            Some(std::env::temp_dir().join("fdw-voice-router.sock")),
            Some("ws://127.0.0.1:11465/stream/audio".into()),
        );
        let req = Request::builder()
            .uri("/ws/voice")
            .header(AUTHORIZATION, &basic)
            .header(HOST, "web.local")
            .header(ORIGIN, "https://web.local")
            .extension(crate::http::Conn { tls: true })
            .body(Body::empty())
            .unwrap();
        let res = svc.clone().oneshot(req).await.unwrap();
        assert_eq!(res.status(), StatusCode::BAD_REQUEST);
        let req = Request::builder()
            .uri("/ws/voice-audio")
            .header(AUTHORIZATION, &basic)
            .header(HOST, "web.local")
            .header(ORIGIN, "https://web.local")
            .extension(crate::http::Conn { tls: true })
            .body(Body::empty())
            .unwrap();
        let res = svc.oneshot(req).await.unwrap();
        assert_eq!(res.status(), StatusCode::BAD_REQUEST);
    }

    fn test_link() -> airhand_link::LinkConfig {
        airhand_link::LinkConfig::new(
            "127.0.0.1:14433",
            &"0".repeat(64),
            "test".to_string(),
            "test".to_string(),
        )
        .unwrap()
    }

    fn use_base64(raw: &str) -> String {
        use base64::Engine;
        base64::engine::general_purpose::STANDARD.encode(raw)
    }

    #[tokio::test]
    async fn voice_audio_session_relays_pcm_and_events_both_ways() {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let (speech_out, mut speech_in) = mpsc::channel::<(bool, Vec<u8>)>(16);
        let (speech_tx, mut speech_rx) =
            mpsc::channel::<tokio_tungstenite::tungstenite::Message>(16);
        tokio::spawn(async move {
            use tokio_tungstenite::accept_async;
            let (stream, _) = listener.accept().await.unwrap();
            let mut ws = accept_async(stream).await.unwrap();
            loop {
                tokio::select! {
                    msg = ws.next() => {
                        match msg {
                            Some(Ok(m)) => {
                                let entry = match &m {
                                    tokio_tungstenite::tungstenite::Message::Text(t) => (true, t.as_bytes().to_vec()),
                                    tokio_tungstenite::tungstenite::Message::Binary(b) => (false, b.to_vec()),
                                    _ => continue,
                                };
                                if speech_out.send(entry).await.is_err() { break; }
                            }
                            _ => break,
                        }
                    }
                    Some(m) = speech_rx.recv() => {
                        if ws.send(m).await.is_err() { break; }
                    }
                }
            }
        });
        let sent = Arc::new(Mutex::new(Vec::<Message>::new()));
        let ws = MockWs::new(
            vec![
                Ok(Message::text(r#"{"mode":"talk"}"#)),
                Ok(Message::Binary(vec![1u8, 2, 3, 4].into())),
            ],
            sent.clone(),
        );
        let url = format!("ws://{addr}");
        tokio::spawn(voice_audio_session(ws, url));
        // Binary PCM reaches fusion-speech; text start frames too.
        let first = tokio::time::timeout(Duration::from_secs(2), speech_in.recv())
            .await
            .unwrap()
            .unwrap();
        assert!(first.0 && first.1 == b"{\"mode\":\"talk\"}".to_vec());
        let second = tokio::time::timeout(Duration::from_secs(2), speech_in.recv())
            .await
            .unwrap()
            .unwrap();
        assert!(!second.0 && second.1 == vec![1u8, 2, 3, 4]);
        // Downstream speech events reach the client as text frames.
        speech_tx
            .send(tokio_tungstenite::tungstenite::Message::text(
                r#"{"type":"speech.asr"}"#,
            ))
            .await
            .unwrap();
        let deadline = Instant::now() + Duration::from_secs(2);
        loop {
            let found = {
                let guard = sent.lock().unwrap();
                guard
                    .iter()
                    .any(|m| matches!(m, Message::Text(t) if t.as_str().contains("speech.asr")))
            };
            if found || Instant::now() > deadline {
                assert!(found, "downstream speech event must reach the WS client");
                break;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }

    struct MockWs {
        inbound: std::sync::mpsc::Receiver<Result<Message, axum::Error>>,
        back: std::sync::mpsc::Sender<Result<Message, axum::Error>>,
        sent: Arc<Mutex<Vec<Message>>>,
    }

    impl MockWs {
        fn new(inbound: Vec<Result<Message, axum::Error>>, sent: Arc<Mutex<Vec<Message>>>) -> Self {
            let (back, rx) = std::sync::mpsc::channel();
            for frame in inbound {
                back.send(frame).unwrap();
            }
            Self {
                inbound: rx,
                back,
                sent,
            }
        }
    }

    impl futures_util::Stream for MockWs {
        type Item = Result<Message, axum::Error>;

        fn poll_next(mut self: Pin<&mut Self>, _cx: &mut Context<'_>) -> Poll<Option<Self::Item>> {
            match self.inbound.try_recv() {
                Ok(frame) => Poll::Ready(Some(frame)),
                Err(std::sync::mpsc::TryRecvError::Empty) => Poll::Pending,
                Err(std::sync::mpsc::TryRecvError::Disconnected) => Poll::Ready(None),
            }
        }
    }

    impl Sink<Message> for MockWs {
        type Error = axum::Error;

        fn poll_ready(
            self: Pin<&mut Self>,
            _cx: &mut Context<'_>,
        ) -> Poll<Result<(), Self::Error>> {
            Poll::Ready(Ok(()))
        }

        fn start_send(self: Pin<&mut Self>, item: Message) -> Result<(), Self::Error> {
            self.sent.lock().unwrap().push(item);
            Ok(())
        }

        fn poll_flush(
            self: Pin<&mut Self>,
            _cx: &mut Context<'_>,
        ) -> Poll<Result<(), Self::Error>> {
            Poll::Ready(Ok(()))
        }

        fn poll_close(
            self: Pin<&mut Self>,
            _cx: &mut Context<'_>,
        ) -> Poll<Result<(), Self::Error>> {
            Poll::Ready(Ok(()))
        }
    }
}
