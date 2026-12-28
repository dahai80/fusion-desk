// Bounded WebSocket writes for both the shared console and the split video lane.
// Only an independent picture can replace unsent pictures on the same track.
// ACKs stay at the receiver: its cumulative ACK for the replacement covers them.
use std::collections::VecDeque;
use std::sync::{Arc, Mutex};

use airhand_proto::media::{self, VideoHeader};
use tokio::sync::{Notify, OwnedSemaphorePermit, Semaphore, mpsc};

use super::{FILE_CHANNEL, UiClosed, WsMessage};

type Track = (u32, u8);
type Pending = Arc<Mutex<VecDeque<Queued>>>;

pub struct Queued {
    pub message: WsMessage,
    // Held through the socket write, even after this item leaves the queue.
    pub(super) permit: OwnedSemaphorePermit,
    track: Option<Track>,
}

#[derive(Clone)]
pub struct Sender {
    pending: Pending,
    limit: usize,
    budget: Arc<Semaphore>,
    wake: mpsc::Sender<()>,
    pub(super) overflow: Arc<Notify>,
}

pub struct Receiver {
    pending: Pending,
    ready: mpsc::Receiver<()>,
}

pub fn channel(messages: usize, bytes: usize) -> (Sender, Receiver) {
    let pending = Pending::default();
    // A single wakeup is sufficient. The queue, not the signal, owns the
    // frames, so a keyframe can immediately release obsolete byte permits.
    let (wake, ready) = mpsc::channel(1);
    let tx = Sender {
        pending: pending.clone(),
        limit: messages,
        budget: Arc::new(Semaphore::new(bytes)),
        wake,
        overflow: Arc::new(Notify::new()),
    };
    (tx, Receiver { pending, ready })
}

fn video(message: &WsMessage) -> Option<(Track, bool)> {
    let WsMessage::Binary(data) = message else {
        return None;
    };
    let ch = u32::from_le_bytes(data.get(..4)?.try_into().ok()?);
    if ch == FILE_CHANNEL {
        return None;
    }
    let packet = &data[4..];
    let header = VideoHeader::decode(packet)?;
    if header.width == 0 || header.height == 0 || media::payload(packet)?.is_empty() {
        return None;
    }
    Some(((ch, header.stream), header.key))
}

impl Sender {
    pub fn push(&self, message: WsMessage) -> Result<(), UiClosed> {
        let len = match &message {
            WsMessage::Text(t) => t.len(),
            WsMessage::Binary(b) => b.len(),
            WsMessage::Ping | WsMessage::Close => 0,
        }
        .max(1);
        let frame = video(&message);
        let mut pending = self.pending.lock().unwrap();
        if self.wake.is_closed() {
            return Err(UiClosed);
        }
        if let Some((track, true)) = frame {
            let old = |m: &Queued| m.track == Some(track);
            let reclaimed: usize = pending
                .iter()
                .filter(|m| old(m))
                .map(|m| m.permit.num_permits())
                .sum();
            // Never discard a chain for a replacement we cannot enqueue.
            if reclaimed != 0 && len <= self.budget.available_permits() + reclaimed {
                pending.retain(|m| !old(m));
            }
        }
        if pending.len() >= self.limit || len > self.budget.available_permits() {
            self.overflow.notify_one();
            return Err(UiClosed);
        }
        // All producers hold this lock. The writer can only return permits.
        let permit = self
            .budget
            .clone()
            .try_acquire_many_owned(len.try_into().map_err(|_| UiClosed)?)
            .map_err(|_| UiClosed)?;
        let empty = pending.is_empty();
        pending.push_back(Queued {
            message,
            permit,
            track: frame.map(|(track, _)| track),
        });
        if empty {
            // A full signal channel means a wakeup is already pending.
            let _ = self.wake.try_send(());
        }
        Ok(())
    }
}

impl Receiver {
    pub fn try_recv(&mut self) -> Option<Queued> {
        self.pending.lock().unwrap().pop_front()
    }

    pub async fn recv(&mut self) -> Option<Queued> {
        loop {
            if let Some(item) = self.try_recv() {
                return Some(item);
            }
            self.ready.recv().await?;
        }
    }

    #[cfg(test)]
    pub(super) fn blocking_recv(&mut self) -> Option<Queued> {
        loop {
            if let Some(item) = self.try_recv() {
                return Some(item);
            }
            self.ready.blocking_recv()?;
        }
    }
}

impl Drop for Receiver {
    fn drop(&mut self) {
        self.ready.close();
        self.pending.lock().unwrap().clear();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use airhand_proto::session::Codec;

    fn video(ch: u32, stream: u8, seq: u32, key: bool) -> WsMessage {
        let header = VideoHeader {
            codec: Codec::H264,
            width: 64,
            height: 64,
            seq,
            stream,
            key,
            ..Default::default()
        };
        let mut b = ch.to_le_bytes().to_vec();
        b.extend_from_slice(&header.encode());
        b.extend_from_slice(&[0, 0, 1, if key { 0x65 } else { 0x41 }]);
        WsMessage::Binary(b.into())
    }

    #[tokio::test]
    async fn replacement_is_scoped_preserves_fifo_and_never_retracts_a_write() {
        let (tx, mut rx) = channel(8, 512);
        tx.push(video(7, 0, u32::MAX - 1, true)).unwrap();
        let writing = rx.recv().await.unwrap();
        let others = [
            WsMessage::Text("receipt".into()),
            video(7, 1, 2, true),
            video(8, 0, 3, true),
            video(FILE_CHANNEL, 0, 4, true),
            WsMessage::Ping,
        ];
        tx.push(video(7, 0, u32::MAX, false)).unwrap();
        for message in &others {
            tx.push(message.clone()).unwrap();
        }
        tx.push(video(7, 0, 0, true)).unwrap();
        tx.push(video(7, 0, 1, false)).unwrap();
        for message in others {
            assert_eq!(rx.recv().await.unwrap().message, message);
        }
        assert_eq!(rx.recv().await.unwrap().message, video(7, 0, 0, true));
        assert_eq!(rx.recv().await.unwrap().message, video(7, 0, 1, false));
        assert_eq!(writing.message, video(7, 0, u32::MAX - 1, true));
        assert_eq!(tx.budget.available_permits(), 480);
        drop(writing);
        assert_eq!(tx.budget.available_permits(), 512);
        drop(tx);
        assert!(rx.recv().await.is_none());
    }

    #[test]
    fn invalid_or_oversized_replacements_do_not_erase_a_chain() {
        let (tx, mut rx) = channel(2, 64);
        tx.push(video(1, 0, 1, true)).unwrap();
        tx.push(video(1, 0, 2, false)).unwrap();
        let WsMessage::Binary(b) = video(1, 0, 3, true) else {
            unreachable!()
        };
        let mut bad = b.to_vec();
        bad[7] = 255;
        assert!(tx.push(WsMessage::Binary(bad.into())).is_err());
        let mut huge = b.to_vec();
        huge.resize(65, 0);
        assert!(tx.push(WsMessage::Binary(huge.into())).is_err());
        assert!(tx.push(video(1, 0, 4, false)).is_err());
        assert_eq!(rx.try_recv().unwrap().message, video(1, 0, 1, true));
        assert_eq!(rx.try_recv().unwrap().message, video(1, 0, 2, false));
        drop(rx);
        assert!(tx.push(WsMessage::Ping).is_err());
    }

    #[tokio::test]
    async fn a_slow_writer_resumes_at_the_latest_complete_group() {
        let (tx, mut rx) = channel(32, 1024);
        for seq in 0..32_000 {
            tx.push(video(1, 0, seq, seq % 32 == 0)).unwrap();
        }
        drop(tx);
        for seq in 31_968..32_000 {
            assert_eq!(
                rx.recv().await.unwrap().message,
                video(1, 0, seq, seq == 31_968)
            );
        }
        assert!(rx.recv().await.is_none());
    }
}
