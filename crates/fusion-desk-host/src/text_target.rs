use std::sync::Mutex;
use std::time::{Duration, Instant};

use airhand_link::host::Outbox;
use airhand_proto::session::{HostMsg, TextArea};
use tokio::sync::Semaphore;

use crate::host::{macos, to_points};

const LIMIT: usize = 24;

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct Rect {
    x: f32,
    y: f32,
    width: f32,
    height: f32,
}

unsafe extern "C" {
    fn fusion_text_kind_at(x: f32, y: f32) -> u8;
    fn fusion_focused_text_kind(out: *mut Rect) -> u8;
    fn fusion_text_areas(out: *mut Rect, capacity: usize) -> usize;
}

// Accessibility messaging can stall on another app. Never block input or
// accumulate work while that app is unresponsive. Silence means manual IME.
static SLOTS: Semaphore = Semaphore::const_new(2);
static SCAN: Semaphore = Semaphore::const_new(1);
static LAST_SCAN: Mutex<Option<Instant>> = Mutex::new(None);

fn on_display(rect: Rect, display: u8, d: &macos::Display) -> Option<TextArea> {
    // Return only the part of a field visible on this shared display, in
    // exactly the coordinate system that the pointer injector uses.
    let edge = to_points(d, 1.0, 1.0);
    let x = |v: f32| ((f64::from(v) - d.x) / (edge.x - d.x)).clamp(0.0, 1.0) as f32;
    let y = |v: f32| ((f64::from(v) - d.y) / (edge.y - d.y)).clamp(0.0, 1.0) as f32;
    let area = TextArea {
        display,
        left: x(rect.x),
        top: y(rect.y),
        right: x(rect.x + rect.width),
        bottom: y(rect.y + rect.height),
    };
    area.valid().then_some(area)
}

// Never let background discovery take a slot from a live tap or queue up
// scans while a target application is unresponsive.
pub(crate) fn areas(out: Outbox, id: u32, shown: Vec<u8>) {
    if shown.is_empty() {
        return;
    }
    let Ok(slot) = SCAN.try_acquire() else {
        return;
    };
    let Ok(mut last) = LAST_SCAN.try_lock() else {
        return;
    };
    if last.is_some_and(|at| at.elapsed() < Duration::from_millis(450)) {
        return;
    }
    *last = Some(Instant::now());
    drop(last);
    tokio::task::spawn_blocking(move || {
        let _slot = slot;
        if macos::screen_locked() != Some(false) {
            return;
        }
        let displays = macos::displays();
        let mut raw = [Rect::default(); LIMIT];
        // SAFETY: the C helper writes at most capacity repr(C) rectangles.
        let count = unsafe { fusion_text_areas(raw.as_mut_ptr(), raw.len()) };
        let mut areas = Vec::new();
        for &display in &shown {
            if let Some(d) = displays.get(display as usize) {
                areas.extend(
                    raw.iter()
                        .take(count)
                        .filter_map(|r| on_display(*r, display, d)),
                );
            }
        }
        areas.truncate(LIMIT);
        if macos::screen_locked() == Some(false) {
            let _ = out.send(&HostMsg::TextAreas { id, areas });
        }
    });
}

fn lookup(out: Outbox, id: u32, inspect: impl FnOnce() -> u8 + Send + 'static) {
    let Ok(slot) = SLOTS.try_acquire() else {
        return;
    };
    tokio::task::spawn_blocking(move || {
        let _slot = slot;
        if macos::screen_locked() != Some(false) {
            return;
        }
        let kind = inspect();
        if macos::screen_locked() == Some(false) {
            let _ = out.send(&HostMsg::TextTarget {
                id,
                editable: matches!(kind, 1 | 2),
                preview: Some(kind == 1),
            });
        }
    });
}

pub(crate) fn probe(out: Outbox, id: u32, index: u8, x: f32, y: f32) {
    lookup(out, id, move || {
        let displays = macos::displays();
        let Some(display) = displays.get(index as usize) else {
            return 0;
        };
        // Use the injector's exact Retina, origin and edge mapping.
        let point = to_points(display, x, y);
        // SAFETY: the synchronous helper takes two scalars and owns its AX references.
        unsafe { fusion_text_kind_at(point.x as f32, point.y as f32) }
    });
}

pub(crate) fn focus(out: Outbox, id: u32, shown: Vec<u8>) {
    if shown.is_empty() {
        return;
    }
    lookup(out, id, move || {
        let mut rect = Rect::default();
        // SAFETY: a writable repr(C) rectangle, valid for this call.
        let kind = unsafe { fusion_focused_text_kind(&mut rect) };
        let displays = macos::displays();
        if shown.iter().any(|&i| {
            displays
                .get(i as usize)
                .and_then(|d| on_display(rect, i, d))
                .is_some()
        }) {
            kind
        } else {
            0
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn clips_to_the_requested_retina_display_without_crossing_its_origin() {
        let display = macos::Display {
            id: 12,
            x: -1440.,
            y: 25.,
            points_w: 1440.,
            points_h: 900.,
            width: 2880,
            height: 1800,
            primary: false,
        };
        let field = Rect {
            x: -1600.,
            y: 475.,
            width: 880.,
            height: 60.,
        };
        let hit = on_display(field, 3, &display).unwrap();
        assert_eq!(hit.display, 3);
        assert_eq!(hit.left, 0.);
        let point = to_points(&display, hit.right, hit.top);
        assert!((point.x + 720.).abs() < 0.001 && (point.y - 475.).abs() < 0.001);
        assert!(on_display(Rect { x: 10., ..field }, 3, &display).is_none());
        assert!(on_display(Rect { width: 0., ..field }, 3, &display).is_none());
    }
}
