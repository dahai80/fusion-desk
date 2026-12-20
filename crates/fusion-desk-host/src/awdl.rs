//! AWDL pause is out of scope for the fusion-desk MVP: the helper needs a
//! privileged launchd daemon. Report "not active" so the host tells the
//! controller nothing about Wi-Fi direct paths, and hand back a no-op session.

pub fn hint() -> bool {
    false
}

pub struct Session(());

pub fn session() -> Session {
    Session(())
}
