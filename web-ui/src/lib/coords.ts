// Pointer mapping: browser client pixels to remote desktop pixels.
// The video is letterboxed inside its element by the vendored fit logic;
// mapping uses the fitted rect and clamps to the remote edges so clicks
// in the letterbox never extrapolate past the remote desktop.

export interface Rect {
    left: number;
    top: number;
    width: number;
    height: number;
}

export function remotePoint(
    clientX: number,
    clientY: number,
    rect: Rect,
    remoteW: number,
    remoteH: number,
): { x: number; y: number } {
    const sx = remoteW / rect.width;
    const sy = remoteH / rect.height;
    const x = Math.floor((clientX - rect.left) * sx);
    const y = Math.floor((clientY - rect.top) * sy);
    return { x: clamp(x, 0, remoteW - 1), y: clamp(y, 0, remoteH - 1) };
}

function clamp(v: number, min: number, max: number): number {
    return Math.min(max, Math.max(min, v));
}
