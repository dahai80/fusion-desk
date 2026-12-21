import { useLayoutEffect, useRef, useState, type ReactNode } from "react";

import type { RemoteSession } from "@vendor/lib/session.ts";
import { IconKeyboard } from "@vendor/components/Icons.tsx";
import { t } from "@vendor/lib/i18n.ts";
import { isDoubleTap, pinchZoom, type TapPoint } from "../lib/pinch.ts";

const HOLD_MS = 400;
const SLOP = 8;
const TARGET_TIMEOUT_MS = 550;
type Point = { clientX: number; clientY: number };
type Marker = Point & { kind: "tap" | "hold" | "keyboard"; id: number };
let sequence = 0;

const distance = (a: Point, b: Point) => Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY);
const midpoint = (a: Point, b: Point) => ({
    clientX: (a.clientX + b.clientX) / 2,
    clientY: (a.clientY + b.clientY) / 2,
});

// Own touch *before* ViewScroll and RemoteInput see a mouse press. Keep
// toolbar, annotation, mouse and pen events on their original paths.
export function TouchGestures({ s, children }: { s: RemoteSession; children: ReactNode }) {
    const ref = useRef<HTMLDivElement>(null);
    const [marker, setMarker] = useState<Marker | null>(null);

    useLayoutEffect(() => {
        const root = ref.current!;
        const points = new Map<number, Point>();
        let mode: "pending" | "held" | "drag" | "pan" | "multi" = "pending";
        let start: Point;
        let startSession: number | null = null;
        let host: HTMLElement;
        let pinch: { dist: number; zoom: number; middle: Point } | null = null;
        let lastTap: TapPoint | null = null;
        let holdTimer: number | undefined;
        let markerTimer: number | undefined;
        let target: { id: number; editable?: boolean; tapped: boolean; sid: RemoteSession["sid"]; expires: number } | null = null;

        function mark(kind?: Marker["kind"], duration = 0) {
            clearTimeout(markerTimer);
            setMarker(kind ? { ...start, kind, id: sequence } : null);
            if (duration) markerTimer = window.setTimeout(() => setMarker(null), duration);
        }

        // Ask on contact so a quick answer can be used in the trusted
        // pointerup gesture. No probe response ever clicks, moves or types.
        s.input.onTextTarget = (id, editable) => {
            if (target?.id !== id) return;
            target.editable = editable;
            if (!target.tapped) return;
            // Some mobile browsers don't open a keyboard after an async
            // reply. Offer a direct gesture at the hit instead of stealing focus.
            if (editable && target.sid === s.sid && s.canCaptureKeyboard && performance.now() < target.expires) {
                mark("keyboard", 1800);
            }
            target = null;
        };

        function stopSingle() {
            clearTimeout(holdTimer);
            target = null;
            lastTap = null;
            if (mode === "drag") s.input.releaseAll();
            mark();
        }

        function cancel() {
            stopSingle();
            points.clear();
            pinch = null;
            mode = "pending";
        }

        function down(e: PointerEvent) {
            const parent = s.screen.parentElement;
            if (e.pointerType !== "touch" || !parent || !parent.contains(e.target as Node) || s.annotating) return;
            e.preventDefault();
            e.stopPropagation();
            host = parent;
            try { host.setPointerCapture(e.pointerId); } catch { /* implicit touch capture */ }
            const at = { clientX: e.clientX, clientY: e.clientY };
            points.set(e.pointerId, at);
            if (points.size > 1) {
                stopSingle();
                mode = "multi";
                const [a, b] = points.values();
                pinch = points.size === 2 ? { dist: distance(a, b), zoom: s.renderedZoom, middle: midpoint(a, b) } : null;
                return;
            }

            start = at;
            startSession = s.sid;
            target = null;
            mark();
            if (s.screen.contains(document.activeElement)) s.screen.focus({ preventScroll: true });
            // Letterbox and view-only gestures can pan/zoom, never click.
            mode = s.canCaptureKeyboard && s.screen.contains(e.target as Node) ? "pending" : "pan";
            if (mode !== "pending") return;
            sequence = (sequence + 1) >>> 0;
            if (s.hostPlatform === "mac" && s.mode === "desktop") {
                target = { id: sequence, tapped: false, sid: s.sid, expires: performance.now() + TARGET_TIMEOUT_MS };
                s.input.probeTextTarget(start, sequence);
            }
            holdTimer = window.setTimeout(() => {
                if (mode !== "pending" || !s.canCaptureKeyboard || startSession !== s.sid) return;
                target = null;
                lastTap = null;
                mode = "held";
                mark("hold");
            }, HOLD_MS);
        }

        function claim(e: PointerEvent) {
            if (e.pointerType !== "touch" || s.annotating) return false;
            const tracked = points.has(e.pointerId);
            // Ignore trailing touch events after cancellation. Letting them
            // reach the mouse handler would recreate a released button.
            if (tracked || s.screen.contains(e.target as Node)) {
                e.preventDefault();
                e.stopPropagation();
            }
            return tracked;
        }

        function move(e: PointerEvent) {
            if (!claim(e)) return;
            const previous = points.get(e.pointerId);
            if (!previous) return;
            const at = { clientX: e.clientX, clientY: e.clientY };
            points.set(e.pointerId, at);
            if (mode === "multi") {
                if (!pinch || points.size !== 2) return;
                const [a, b] = points.values();
                const middle = midpoint(a, b);
                const before = s.screen.getBoundingClientRect();
                const zoom = pinchZoom(pinch.dist, pinch.zoom, distance(a, b));
                if (Math.abs(distance(a, b) - pinch.dist) >= 3 || s.scaleMode === "native") {
                    s.setScaleMode("native", zoom);
                }
                const after = s.screen.getBoundingClientRect();
                // Preserve the point under the fingers even for a pure
                // two-finger pan, when the scale hasn't changed at all.
                if (before.width && before.height) {
                    host.scrollLeft += after.left + (pinch.middle.clientX - before.left) * after.width / before.width - middle.clientX;
                    host.scrollTop += after.top + (pinch.middle.clientY - before.top) * after.height / before.height - middle.clientY;
                }
                pinch.middle = middle;
                return;
            }
            let from = previous;
            if (mode === "pending" || mode === "held") {
                if (distance(start, at) < SLOP) return;
                stopSingle();
                from = start;
                // Arm on hold, press only on motion. Resting a finger before
                // adding another finger must not click the remote desktop.
                mode = mode === "held" && s.input.touchMouse(start, "down") ? "drag" : "pan";
            }
            if (mode === "drag") {
                if (!s.input.touchMouse(at, "move")) cancel();
            } else {
                host.scrollLeft -= at.clientX - from.clientX;
                host.scrollTop -= at.clientY - from.clientY;
            }
        }

        function up(e: PointerEvent) {
            if (!claim(e)) return;
            points.delete(e.pointerId);
            clearTimeout(holdTimer);
            if (mode === "multi") {
                pinch = null;
                return;
            }
            if (mode === "drag") {
                if (!s.input.touchMouse(e, "up")) s.input.releaseAll();
                mode = "pending";
                return;
            }
            if (mode !== "pending" || distance(e, start) >= SLOP || !s.canCaptureKeyboard || startSession !== s.sid) {
                stopSingle();
                return;
            }
            const tap = { x: start.clientX, y: start.clientY, t: performance.now() };
            if (lastTap && isDoubleTap(lastTap, tap) && s.scaleMode !== "fit") {
                stopSingle();
                s.setScaleMode("fit");
                return;
            }
            lastTap = tap;
            if (!s.input.touchMouse(start, "tap")) return;
            mark("tap", 320);
            if (target) {
                target.tapped = true;
                const { editable, sid, expires } = target;
                if (editable !== undefined) target = null;
                if (editable && sid === s.sid && performance.now() < expires) s.openKeyboard();
            }
        }

        const controller = new AbortController();
        let sid = s.sid;
        let wasInteractive = s.canCaptureKeyboard;
        const unsubscribe = s.subscribe(() => {
            if (s.sid !== sid || s.annotating || s.state !== "live" || (wasInteractive && !s.canCaptureKeyboard)) cancel();
            sid = s.sid;
            wasInteractive = s.canCaptureKeyboard;
        });
        const capture = { signal: controller.signal, capture: true };
        const lost = (e: PointerEvent) => {
            if (claim(e)) cancel();
        };
        root.addEventListener("pointerdown", down, capture);
        root.addEventListener("pointermove", move, capture);
        root.addEventListener("pointerup", up, capture);
        root.addEventListener("pointercancel", lost, capture);
        root.addEventListener("lostpointercapture", lost, capture);
        window.addEventListener("blur", cancel, { signal: controller.signal });
        document.addEventListener("visibilitychange", cancel, capture);
        document.addEventListener("pointerdown", (e) => {
            if (!points.size && !(e.target as Element).closest(".touch-keyboard")) {
                target = null;
                mark();
                if (e.pointerType !== "touch" || !s.screen.contains(e.target as Node)) lastTap = null;
            }
        }, capture);
        return () => {
            unsubscribe();
            controller.abort();
            s.input.onTextTarget = null;
            cancel();
        };
    }, [s]);

    const position = marker && { left: marker.clientX, top: marker.clientY };
    return (
        <div ref={ref} style={{ display: "contents" }}>
            {children}
            {marker && position && (marker.kind === "keyboard" ? (
                <button className="touch-keyboard" style={{
                    left: `clamp(24px, ${marker.clientX}px, 100% - 24px)`,
                    top: `clamp(24px, ${marker.clientY - 48}px, 100% - 24px)`,
                }} aria-label={t("session.showKeyboard")}
                    onClick={() => { setMarker(null); if (s.canCaptureKeyboard) s.openKeyboard(); }}>
                    <IconKeyboard size={25} />
                </button>
            ) : (
                <span key={marker.id} aria-hidden="true" className={`touch-marker ${marker.kind}`} style={position} />
            ))}
        </div>
    );
}
