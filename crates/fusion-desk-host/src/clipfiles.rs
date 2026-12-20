//! File clipboard is disabled in the fusion-desk MVP: remote file offers are
//! dropped instead of being materialized on this machine. Text and image
//! clipboard sync keep working. The stub satisfies the vendored clipboard
//! module's call surface without changing pinned vendor code.

use airhand_link::files::RemoteOffer;

/// Never claim clipboard file entries as ours: we never place any.
pub fn is_ours() -> bool {
    false
}

/// We never place files, so no path is ours.
pub fn is_our_path(_path: &std::path::Path) -> bool {
    false
}

/// Accepting a remote file offer is disabled: withdraw immediately so the
/// controller learns the offer did not materialize.
pub fn apply(offer: RemoteOffer) {
    withdraw(&offer);
}

/// Nothing was placed, nothing to withdraw.
pub fn withdraw(_offer: &RemoteOffer) {}
