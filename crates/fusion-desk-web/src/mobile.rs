//! Optional native WebSocket pair. Only the control socket owns a console.
//! The separate video writer cannot block delivery of input receipts or pings.
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use airhand_link::console::{self, MAX_MESSAGE, Setup, WsMessage};
use axum::extract::ws::{Message, WebSocket, WebSocketUpgrade};
use axum::extract::{FromRequestParts, Request};
use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use futures_util::{SinkExt, StreamExt, stream};
use serde_json::json;
use tokio::sync::{OwnedSemaphorePermit, Semaphore, mpsc, oneshot, watch};

use crate::http::App;

const CONTROL: &str = "fusion.control.v1";
const VIDEO: &str = "fusion.video.v1";
const JOIN_LIMIT: usize = 4;
const JOIN_TIMEOUT: Duration = Duration::from_secs(12);

pub(crate) struct NativeAccess {
    pub live: watch::Receiver<Instant>,
    pub streams: Arc<Rendezvous>,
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
        _ => return StatusCode::BAD_REQUEST.into_response(),
    };
    let ws = match WebSocketUpgrade::from_request_parts(&mut parts, &()).await {
        Ok(ws) => ws,
        Err(err) => return err.into_response(),
    };
    let limit = if lane == CONTROL { MAX_MESSAGE } else { 1024 };
    ws.protocols([lane])
        .max_message_size(limit)
        .max_frame_size(limit)
        .on_upgrade(move |socket| async move {
            let NativeAccess { mut live, streams } = access;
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

struct Frame {
    message: Message,
    _bytes: OwnedSemaphorePermit,
}

fn to_control(
    message: WsMessage,
    frames: &mpsc::Sender<Frame>,
    budget: &Arc<Semaphore>,
) -> Result<Option<Message>, axum::Error> {
    match message {
        // 4-byte channel + media header. The file-transfer channel is reserved.
        WsMessage::Binary(data)
            if data.len() >= 28
                && data[4] == 1
                && data[..4] != console::FILE_CHANNEL.to_le_bytes() =>
        {
            let permit = budget
                .clone()
                .try_acquire_many_owned(data.len() as u32)
                .map_err(axum::Error::new)?;
            frames
                .try_send(Frame {
                    message: Message::Binary(data),
                    _bytes: permit,
                })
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
    let (tx, mut rx) = mpsc::channel::<Frame>(32);
    let budget = Arc::new(Semaphore::new(32 << 20));
    let socket = control
        .with_flat_map(move |m| stream::iter(to_control(m, &tx, &budget).transpose()))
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
                if writer.send(frame.message).await.is_err() { break; }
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
        let (tx, mut rx) = mpsc::channel(1);
        let budget = Arc::new(Semaphore::new(32));
        assert!(to_control(packet(0, 1), &tx, &budget).unwrap().is_none());
        assert_eq!(budget.available_permits(), 0);
        // A pending frame occupies all permits. Control still bypasses it.
        assert!(
            matches!(to_control(WsMessage::Text("reply".into()), &tx, &budget),
            Ok(Some(Message::Text(t))) if t == "reply")
        );
        assert!(matches!(
            to_control(WsMessage::Ping, &tx, &budget),
            Ok(Some(Message::Ping(_)))
        ));
        assert!(to_control(packet(0, 1), &tx, &budget).is_err());
        let frame = rx.try_recv().unwrap();
        assert_eq!(budget.available_permits(), 0);
        drop(frame);
        assert_eq!(budget.available_permits(), 32);
    }

    #[test]
    fn only_video_uses_the_second_socket() {
        let (tx, mut rx) = mpsc::channel(8);
        let budget = Arc::new(Semaphore::new(512));
        for msg in [
            packet(0, 2),
            packet(0, 3),
            packet(console::FILE_CHANNEL, 1),
            WsMessage::Binary(vec![0, 0, 0, 0, 1].into()),
        ] {
            assert!(matches!(
                to_control(msg, &tx, &budget),
                Ok(Some(Message::Binary(_)))
            ));
        }
        assert!(rx.try_recv().is_err());
        assert!(to_control(packet(7, 1), &tx, &budget).unwrap().is_none());
        assert!(
            matches!(rx.try_recv().unwrap().message, Message::Binary(b) if b[0] == 7 && b[4] == 1)
        );
    }
}
