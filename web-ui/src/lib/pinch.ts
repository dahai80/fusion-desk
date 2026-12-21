// Pure math for touch pinch-zoom and double-tap detection (fusion-owned).
// Zoom bounds mirror the vendored session's ZOOM_LEVELS range (0.5 .. 4).

export const MIN_ZOOM = 0.5;

export const MAX_ZOOM = 4;

/** Start zoom scaled by the pointer distance ratio, clamped and rounded to 2 decimals. */
export function pinchZoom(startDist: number, startZoom: number, dist: number): number {
    if (!(startDist > 0) || !(dist > 0)) return startZoom;
    const next = Math.max(MIN_ZOOM, Math.min(MAX_ZOOM, startZoom * (dist / startDist)));
    return Math.round(next * 100) / 100;
}

export interface TapPoint {
    x: number;
    y: number;
    t: number;
}

/** Two taps count as a double-tap when both quick (<=300ms) and close (<=40px). */
export function isDoubleTap(prev: TapPoint, cur: TapPoint): boolean {
    if (cur.t - prev.t > 300) return false;
    const dx = cur.x - prev.x;
    const dy = cur.y - prev.y;
    return dx * dx + dy * dy <= 40 * 40;
}
