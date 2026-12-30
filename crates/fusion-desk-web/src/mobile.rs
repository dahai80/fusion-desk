//! Optional native WebSocket pair. Only the control socket owns a console.
//! The separate video writer cannot block delivery of input receipts or pings.
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use airhand_link::console::{self, MAX_MESSAGE, Setup, WsMessage, outbox};
use axum::extract::ws::{Message, WebSocket, WebSocketUpgrade};
use axum::extract::{FromRequestParts, Request};
use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use futures_util::{SinkExt, StreamExt, stream};
use serde_json::json;
use tokio::sync::{oneshot, watch};

use crate::http::App;

const CONTROL: &str = "fusion.control.v1";
const VIDEO: &str = "fusion.video.v1";
use crate::voice::{VOICE_AUDIO_PROTOCOL, VOICE_PROTOCOL};

const JOIN_LIMIT: usize = 4;
const JOIN_TIMEOUT: Duration = Duration::from_secs(12);

pub(crate) struct NativeAccess {
    pub live: watch::Receiver<Instant>,
    pub streams: Arc<Rendezvous>,
    /// fusion-osagent voice UDS path; None disables the voice lane.
    pub voice_sock: Option<std::path::PathBuf>,
    /// fusion-speech audio WS URL; None disables the audio lane.
    pub speech_ws: Option<String>,
}

// One table per native bearer session. A client nonce selects an attempt,
// never an identity. No listener, device address or global lookup is needed.
#[derive(Default)]
pub(crate) struct Rendezvous {
    waiting: Mutex<HashMap<String, (&'static str, oneshot::Sender<WebSocket>)>>,
}

impl Rendezvous {
    async fn join(
        &self,
        key: String,
        lane: &'static str,
        socket: WebSocket,
    ) -> Option<(WebSocket, WebSocket)> {
        let rx = {
            let mut waiting = self.waiting.lock().unwrap();
            waiting.retain(|_, (_, tx)| !tx.is_closed());
            if let Some((other, _)) = waiting.get(&key) {
                if *other != lane {
                    let (_, tx) = waiting.remove(&key).unwrap();
                    let _ = tx.send(socket);
                }
                return None;
            }
            if waiting.len() >= JOIN_LIMIT {
                return None;
            }
            let (tx, rx) = oneshot::channel();
            waiting.insert(key.clone(), (lane, tx));
            rx
        };
        let Ok(Ok(other)) = tokio::time::timeout(JOIN_TIMEOUT, rx).await else {
            self.waiting
                .lock()
                .unwrap()
                .retain(|_, (_, tx)| !tx.is_closed());
            return None;
        };
        Some(if lane == CONTROL {
            (socket, other)
        } else {
            (other, socket)
        })
    }
}

pub(crate) async fn upgrade(app: Arc<App>, req: Request, access: NativeAccess) -> Response {
    let (mut parts, _) = req.into_parts();
    let Some(pair) = parts
        .headers
        .get("x-fusion-pair")
        .and_then(|s| s.to_str().ok())
        .filter(|v| v.len() == 32 && v.bytes().all(|c| c.is_ascii_hexdigit()))
        .map(str::to_owned)
    else {
        return StatusCode::BAD_REQUEST.into_response();
    };
    let lane = match parts
        .headers
        .get("sec-websocket-protocol")
        .and_then(|s| s.to_str().ok())
    {
        Some(CONTROL) => CONTROL,
        Some(VIDEO) => VIDEO,
        Some(VOICE_PROTOCOL) => VOICE_PROTOCOL,
        Some(VOICE_AUDIO_PROTOCOL) => VOICE_AUDIO_PROTOCOL,
        _ => return StatusCode::BAD_REQUEST.into_response(),
    };
    let ws = match WebSocketUpgrade::from_request_parts(&mut parts, &()).await {
        Ok(ws) => ws,
        Err(err) => return err.into_response(),
    };
    // Audio frames are small PCM chunks; keep a generous but bounded cap.
    let limit = if lane == CONTROL {
        MAX_MESSAGE
    } else if lane == VOICE_PROTOCOL {
        64 << 10
    } else if lane == VOICE_AUDIO_PROTOCOL {
        512 << 10
    } else {
        1024
    };
    ws.protocols([lane])
        .max_message_size(limit)
        .max_frame_size(limit)
        .on_upgrade(move |socket| async move {
            let NativeAccess {
                mut live,
                streams,
                voice_sock,
                speech_ws,
            } = access;
            if lane == VOICE_PROTOCOL {
                match voice_sock {
                    Some(path) => {
                        tracing::info!("mobile voice lane opened");
                        crate::voice::voice_session(
                            socket,
                            crate::voice::VoiceLaneConfig::production(path),
                        )
                        .await;
                        tracing::info!("mobile voice lane closed");
                    }
                    None => {
                        tracing::warn!(
                            "voice lane requested but osagent_voice_sock is not configured"
                        );
                    }
                }
                return;
            }
            if lane == VOICE_AUDIO_PROTOCOL {
                match speech_ws {
                    Some(url) => {
                        tracing::info!("mobile voice audio lane opened");
                        crate::voice::voice_audio_session(socket, url).await;
                        tracing::info!("mobile voice audio lane closed");
                    }
                    None => {
                        tracing::warn!(
                            "voice audio lane requested but speech_audio_ws is not configured"
                        );
                    }
                }
                return;
            }
            let expires = *live.borrow();
            // Keep both streams in one cancellation scope, including rendezvous.
            tokio::select! {
                biased;
                _ = live.changed() => {},
                _ = tokio::time::sleep_until(expires.into()) => {},
                _ = async {
                    if let Some((control, video)) = streams.join(pair, lane, socket).await {
                        tracing::info!("mobile console opened with separate video");
                        run(control, video, app).await;
                        tracing::info!("mobile console closed");
                    }
                } => {},
            }
        })
}

fn to_control(message: WsMessage, frames: &outbox::Sender) -> Result<Option<Message>, axum::Error> {
    match message {
        // 4-byte channel + media header. The file-transfer channel is reserved.
        WsMessage::Binary(data)
            if data.len() >= 28
                && data[4] == 1
                && data[..4] != console::FILE_CHANNEL.to_le_bytes() =>
        {
            frames
                .push(WsMessage::Binary(data))
                .map_err(|_| axum::Error::new(std::io::Error::other("video outbox unavailable")))?;
            Ok(None)
        }
        WsMessage::Text(t) => Ok(Some(Message::Text(t.into()))),
        WsMessage::Binary(b) => Ok(Some(Message::Binary(b))),
        WsMessage::Ping => Ok(Some(Message::Ping(Default::default()))),
        WsMessage::Close => Ok(Some(Message::Close(None))),
    }
}

async fn run(control: WebSocket, video: WebSocket, app: Arc<App>) {
    // Bound both message count and bytes, including the write in progress.
    // The host normally caps in-flight video at 32 frames / 4 MiB.
    let (tx, mut rx) = outbox::channel(32, 32 << 20);
    let socket = control
        .with_flat_map(move |m| stream::iter(to_control(m, &tx).transpose()))
        .map(|msg| {
            msg.map(|m| match m {
                Message::Text(t) => WsMessage::Text(t.as_str().to_owned()),
                Message::Binary(data) => WsMessage::Binary(data),
                Message::Pong(_) | Message::Ping(_) => WsMessage::Ping,
                Message::Close(_) => WsMessage::Close,
            })
        });
    let (mut writer, mut reader) = video.split();
    let setup = Setup {
        link: app.link.clone(),
        identity: app.identity.clone(),
        info: json!({
            "version": env!("CARGO_PKG_VERSION"), "server": app.link.server,
            "pinned": app.link.pinned(), "hostname": app.link.name,
        }),
        report: None,
        clipboard: None,
        session: None,
        // Keep the ordinary delivery/ACK path. A local NativeVideo sink
        // would acknowledge before the phone had received any pixels.
        video: None,
    };
    tokio::select! {
        result = console::serve(socket, setup) => {
            if result.is_err() { tracing::info!("mobile control stream ended"); }
        },
        _ = async {
            while let Some(frame) = rx.recv().await {
                let WsMessage::Binary(data) = frame.message else { break };
                if writer.send(Message::Binary(data)).await.is_err() { break; }
            }
        } => {},
        _ = async {
            // Axum answers pings. No client commands are accepted on this lane.
            while let Some(Ok(Message::Ping(_) | Message::Pong(_))) = reader.next().await {}
        } => {},
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn packet(channel: u32, kind: u8) -> WsMessage {
        let mut data = vec![0; 32];
        data[..4].copy_from_slice(&channel.to_le_bytes());
        data[4] = kind;
        WsMessage::Binary(data.into())
    }

    #[test]
    fn a_blocked_video_writer_cannot_delay_control_or_consume_unbounded_memory() {
        let (tx, mut rx) = outbox::channel(1, 32);
        assert!(to_control(packet(0, 1), &tx).unwrap().is_none());
        // A pending frame occupies all permits. Control still bypasses it.
        assert!(matches!(to_control(WsMessage::Text("reply".into()), &tx),
            Ok(Some(Message::Text(t))) if t == "reply"));
        assert!(matches!(
            to_control(WsMessage::Ping, &tx),
            Ok(Some(Message::Ping(_)))
        ));
        assert!(to_control(packet(0, 1), &tx).is_err());
        let frame = rx.try_recv().unwrap();
        assert!(to_control(packet(0, 1), &tx).is_err());
        drop(frame);
        assert!(to_control(packet(0, 1), &tx).unwrap().is_none());
    }

    fn video_frame(channel: u32, stream: u8, seq: u32, key: bool) -> WsMessage {
        let mut data = vec![0; 32];
        data[..4].copy_from_slice(&channel.to_le_bytes());
        data[4] = 1;
        data[5] = u8::from(key);
        data[7] = 24;
        data[8..12].copy_from_slice(&seq.to_le_bytes());
        data[12..16].copy_from_slice(&[64, 0, 64, 0]);
        data[16] = stream;
        WsMessage::Binary(data.into())
    }

    #[test]
    fn a_new_keyframe_replaces_a_full_unsent_chain_without_losing_control() {
        let (tx, mut rx) = outbox::channel(2, 64);
        for msg in [
            video_frame(7, 0, 1, true),
            video_frame(7, 0, 2, false),
            video_frame(7, 0, 3, true),
            video_frame(7, 0, 4, false),
        ] {
            assert!(to_control(msg, &tx).unwrap().is_none());
        }
        assert!(matches!(
            to_control(WsMessage::Ping, &tx),
            Ok(Some(Message::Ping(_)))
        ));
        for seq in [3, 4] {
            assert!(matches!(rx.try_recv().unwrap().message, WsMessage::Binary(b) if b[8] == seq));
        }
    }

    #[test]
    fn only_video_uses_the_second_socket() {
        let (tx, mut rx) = outbox::channel(8, 512);
        for msg in [
            packet(0, 2),
            packet(0, 3),
            packet(console::FILE_CHANNEL, 1),
            WsMessage::Binary(vec![0, 0, 0, 0, 1].into()),
        ] {
            assert!(matches!(to_control(msg, &tx), Ok(Some(Message::Binary(_)))));
        }
        assert!(rx.try_recv().is_none());
        assert!(to_control(packet(7, 1), &tx).unwrap().is_none());
        assert!(
            matches!(rx.try_recv().unwrap().message, WsMessage::Binary(b) if b[0] == 7 && b[4] == 1)
        );
    }
}
