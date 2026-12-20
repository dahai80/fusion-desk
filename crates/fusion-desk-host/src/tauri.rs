//! Minimal stand-in for the `tauri` async runtime used by the vendored host
//! subtree. The host only spawns background tasks; tokio provides them.
//! Mounted at the crate root as `async_runtime` (see `lib.rs`: the crate is
//! exposed to itself as `tauri` via `extern crate self`).

pub type JoinHandle<T> = tokio::task::JoinHandle<T>;

pub fn spawn<F>(future: F) -> JoinHandle<F::Output>
where
    F: std::future::Future + Send + 'static,
    F::Output: Send + 'static,
{
    tokio::task::spawn(future)
}
