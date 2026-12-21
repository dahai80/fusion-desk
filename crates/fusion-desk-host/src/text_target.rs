use airhand_link::host::Outbox;
use airhand_proto::session::HostMsg;
use tokio::sync::Semaphore;

use crate::host::{macos, to_points};

unsafe extern "C" {
    fn fusion_editable_at(x: f32, y: f32) -> bool;
}

// Accessibility messaging can stall on another app. Never block input or
// accumulate work while that app is unresponsive. Silence means manual IME.
static SLOTS: Semaphore = Semaphore::const_new(2);

pub(crate) fn probe(out: Outbox, id: u32, index: u8, x: f32, y: f32) {
    let Ok(slot) = SLOTS.try_acquire() else {
        return;
    };
    tokio::task::spawn_blocking(move || {
        let _slot = slot;
        if macos::screen_locked() != Some(false) {
            return;
        }
        let Some(display) = macos::displays().get(index as usize).cloned() else {
            return;
        };
        // Use the injector's exact Retina, origin and edge mapping.
        let point = to_points(&display, x, y);
        // SAFETY: the synchronous helper takes two scalars and owns its AX references.
        let editable = unsafe { fusion_editable_at(point.x as f32, point.y as f32) };
        let _ = out.send(&HostMsg::TextTarget { id, editable });
    });
}
