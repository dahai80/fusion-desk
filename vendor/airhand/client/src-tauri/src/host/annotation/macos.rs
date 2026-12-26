//! 窗口归 AppKit 主线程所有。绘图线程等主队列画完再释放这一版的折线。
use super::{DisplayInfo, Stroke};
use anyhow::Result;
use std::ffi::c_void;

#[repr(C)]
struct Path {
    points: *const [i32; 2],
    count: usize,
    color: u32,
    width: u32,
}

unsafe extern "C" {
    fn ah_annotation_open(display: u32) -> *mut c_void;
    fn ah_annotation_paint(window: *mut c_void, paths: *const Path, count: usize, scale: f64);
    fn ah_annotation_close(window: *mut c_void);
}

pub(super) struct Window {
    window: *mut c_void,
    scale: f64,
}

impl Window {
    pub fn new(d: &DisplayInfo) -> Result<Self> {
        // Annotation windows are AppKit windows: creating them needs the main
        // thread and drawing them needs a pumped main run loop. The fusion
        // host's main thread is a tokio reactor that never pumps any run loop
        // or the dispatch main queue, so the old dispatch_sync path hung the
        // annotation thread forever (same hang class as the display-name black
        // screen) and a window could never be shown anyway. Fail fast instead;
        // upstream Airhand is unaffected because its Tauri main thread runs
        // NSApplication.
        crate::host::macos::display(d.index)?;
        anyhow::bail!("annotation windows need a pumped main run loop; not supported in this host");
    }

    pub fn paint(&self, strokes: &[&Stroke]) -> Result<()> {
        let paths: Vec<_> = strokes
            .iter()
            .flat_map(|s| {
                s.pens().map(|(width, color)| Path {
                    points: s.points.as_ptr(),
                    count: s.points.len(),
                    width: width as u32,
                    color,
                })
            })
            .collect();
        unsafe { ah_annotation_paint(self.window, paths.as_ptr(), paths.len(), self.scale) };
        Ok(())
    }
}

impl Drop for Window {
    fn drop(&mut self) {
        unsafe { ah_annotation_close(self.window) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn window_creation_fails_fast_instead_of_blocking() {
        let display = DisplayInfo {
            index: 0,
            name: "Test".into(),
            x: 0,
            y: 0,
            width: 1920,
            height: 1080,
            primary: true,
        };
        // The fusion host main thread is a tokio reactor that never pumps the
        // dispatch main queue, so the old dispatch_sync path hung forever. The
        // constructor must give up instead of blocking the annotation thread.
        assert!(Window::new(&display).is_err());
    }
}
