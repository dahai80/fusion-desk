import { useEffect, useRef, type ReactNode } from "react";

import type { RemoteSession } from "@vendor/lib/session.ts";

import { isDoubleTap, pinchZoom, type TapPoint } from "../lib/pinch.ts";

// Touch gestures over the vendored session view: two-finger pinch to zoom
// (native scale mode), two-finger drag to pan when zoomed, double-tap to
// reset to fit. Pointer events bubble up from the canvas, so no vendored
// component needs modification. Only "touch" pointers are handled, mouse
// and pen input stay untouched.

const ACTIVE_SLOTS = 2;

export function TouchGestures({ s, children }: { s: RemoteSession; children: ReactNode }) {
    const ref = useRef<HTMLDivElement>(null);
    const state = useRef({
        // Pointer id -> last position, for the two active touch pointers.
        points: new Map<number, { x: number; y: number }>(),
        pinch: null as null | { startDist: number; startZoom: number },
        lastTap: null as TapPoint | null,
    });

    useEffect(() => {
        const el = ref.current;
        if (!el) return;
        const st = state.current;

        const hostOf = (target: EventTarget | null): HTMLElement | null =>
            target instanceof HTMLElement ? target.closest(".canvas-host") : null;

        const dist = (a: { x: number; y: number }, b: { x: number; y: number }) =>
            Math.hypot(a.x - b.x, a.y - b.y);

        const onDown = (e: PointerEvent) => {
            if (e.pointerType !== "touch") return;
            const p = { x: e.clientX, y: e.clientY };
            if (st.points.size < ACTIVE_SLOTS) st.points.set(e.pointerId, p);
            if (st.points.size === ACTIVE_SLOTS) {
                const [a, b] = [...st.points.values()];
                // Pinch always starts from the current zoom, fit or native.
                st.pinch = { startDist: dist(a, b), startZoom: s.scaleMode === "native" ? s.zoom : 1 };
            }
        };

        const onMove = (e: PointerEvent) => {
            if (e.pointerType !== "touch" || !st.points.has(e.pointerId)) return;
            st.points.set(e.pointerId, { x: e.clientX, y: e.clientY });
            if (st.points.size !== ACTIVE_SLOTS || !st.pinch) return;
            const [a, b] = [...st.points.values()];
            const d = dist(a, b);
            const zoom = pinchZoom(st.pinch.startDist, st.pinch.startZoom, d);
            if (zoom === s.zoom && s.scaleMode === "native") return;
            s.setScaleMode("native", zoom);
            // Keep the midpoint under the fingers while zoomed in.
            if (zoom > 1) {
                const host = hostOf(e.target);
                if (host) {
                    host.scrollLeft -= e.movementX / 2;
                    host.scrollTop -= e.movementY / 2;
                }
            }
        };

        const onUp = (e: PointerEvent) => {
            if (e.pointerType !== "touch") return;
            st.points.delete(e.pointerId);
            if (st.points.size < ACTIVE_SLOTS) st.pinch = null;
            // Double-tap resets to fit (single finger only).
            if (st.points.size === 0) {
                const tap: TapPoint = { x: e.clientX, y: e.clientY, t: performance.now() };
                if (st.lastTap && isDoubleTap(st.lastTap, tap)) {
                    if (s.scaleMode !== "fit") s.setScaleMode("fit");
                    st.lastTap = null;
                } else {
                    st.lastTap = tap;
                }
            }
        };

        el.addEventListener("pointerdown", onDown, { passive: true });
        el.addEventListener("pointermove", onMove, { passive: true });
        el.addEventListener("pointerup", onUp, { passive: true });
        el.addEventListener("pointercancel", onUp, { passive: true });
        return () => {
            el.removeEventListener("pointerdown", onDown);
            el.removeEventListener("pointermove", onMove);
            el.removeEventListener("pointerup", onUp);
            el.removeEventListener("pointercancel", onUp);
            st.points.clear();
            st.pinch = null;
            st.lastTap = null;
        };
    }, [s]);

    return (
        <div ref={ref} style={{ display: "contents" }}>
            {children}
        </div>
    );
}
