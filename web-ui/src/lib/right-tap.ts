// Pure math for the two-finger-tap right-click gesture (fusion-owned).
// Mobile browsers have no right mouse button; the standard touch
// convention (iPadOS and Android alike) maps a quick two-finger tap to a
// right-click. A pinch or drag of the same two fingers must never click.

import type { InputEvent } from "@vendor/lib/api.ts";

export const RIGHT_TAP_MAX_MOVE = 12;
export const RIGHT_TAP_MAX_MS = 300;

export type NormPoint = { x: number; y: number };

export function isRightTap(maxMovePx: number, durationMs: number): boolean {
    return maxMovePx <= RIGHT_TAP_MAX_MOVE && durationMs <= RIGHT_TAP_MAX_MS;
}

export function normalizedPoint(
    px: number,
    py: number,
    rect: { left: number; top: number; width: number; height: number },
): NormPoint {
    return {
        x: Math.min(1, Math.max(0, (px - rect.left) / Math.max(1, rect.width))),
        y: Math.min(1, Math.max(0, (py - rect.top) / Math.max(1, rect.height))),
    };
}

// A right-click is an absolute move followed by a right press and
// release. Sent through the session's input queue directly: the vendored
// touchMouse only ever emits left-button events.
export function rightClickEvents(p: NormPoint): InputEvent[] {
    return [
        { type: "mouseMove", x: p.x, y: p.y },
        { type: "mouseButton", button: "right", down: true },
        { type: "mouseButton", button: "right", down: false },
    ];
}
