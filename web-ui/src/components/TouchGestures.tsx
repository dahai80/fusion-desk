import { useLayoutEffect, useRef, useState, type ReactNode } from "react";

import type { RemoteSession } from "@vendor/lib/session.ts";
import { IconKeyboard } from "@vendor/components/Icons.tsx";
import { t } from "@vendor/lib/i18n.ts";
import { isDoubleTap, pinchZoom, type TapPoint } from "../lib/pinch.ts";
import { nextTextId, watchTextAreas } from "../lib/text-areas.ts";

const HOLD_MS = 400;
const SLOP = 8;
// A remote click is queued only on release. Some editors expose their
// editable child to Accessibility only after processing that click.
const RECHECK_MS = 120;
const AUTO_WINDOW_MS = 650;
const HINT_WINDOW_MS = 1800;
const HINT_VISIBLE_MS = 4000;
type Point = { clientX: number; clientY: number };
type Marker = Point & { kind: "tap" | "hold" | "keyboard"; id: number };
type Probe = {
    id: number;
    retry?: number;
    sid: RemoteSession["sid"];
    ready?: boolean;
    preview?: boolean;
    predicted?: boolean;
    trusted?: boolean;
    typing?: boolean;
    focus?: Element | null;
    shown: RemoteSession["shown"];
    displays: RemoteSession["displays"];
    released?: number;
    rect: DOMRect;
};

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
        let recheckTimer: number | undefined;
        let target: Probe | null = null;
        const areas = watchTextAreas(s, () => points.size > 0);

        function forgetTarget() {
            clearTimeout(recheckTimer);
            target = null;
        }

        function current(t: Probe) {
            if (target !== t || t.sid !== s.sid || !s.canCaptureKeyboard || s.mode !== "desktop"
                || t.displays !== s.displays || t.shown !== s.shown || !document.hasFocus()
                || document.hidden || !s.screen.isConnected) return false;
            // Raising the keyboard itself may resize the viewport.
            if (t.predicted) return s.input.imeFocused;
            const rect = s.screen.getBoundingClientRect();
            return rect.left === t.rect.left && rect.top === t.rect.top
                && rect.width === t.rect.width && rect.height === t.rect.height;
        }

        function mark(kind?: Marker["kind"], duration = 0) {
            clearTimeout(markerTimer);
            setMarker(kind ? { ...start, kind, id: nextTextId() } : null);
            if (duration) markerTimer = window.setTimeout(() => setMarker(null), duration);
        }

        // Ask on contact so a quick answer can be used in the trusted
        // pointerup gesture. No probe response ever clicks, moves or types.
        s.input.onTextTarget = (id, editable, preview) => {
            const t = target;
            if (!t || (id !== t.id && id !== t.retry)) return;
            if (!current(t)) return forgetTarget();
            if (t.released === undefined) {
                t.ready = editable;
                t.preview = preview;
                return;
            }
            // A miss before the click must not suppress the post-click check.
            if (!editable && id === t.id) return;
            forgetTarget();
            const elapsed = performance.now() - t.released;
            if (elapsed >= HINT_WINDOW_MS) return;
            if (t.predicted) {
                // Only a point hit may enable plaintext. A stale rectangle
                // must not close a keyboard the user has started using.
                if (editable) s.input.onIme?.({ type: "privacy", plain: preview });
                else if (!t.typing) s.screen.focus({ preventScroll: true });
                return;
            }
            if (!editable || t.focus !== document.activeElement || s.input.imeFocused) return;
            if (t.trusted && elapsed < AUTO_WINDOW_MS && navigator.userActivation?.isActive !== false) {
                s.openKeyboard(preview);
                if (s.input.imeFocused) return;
            }
            mark("keyboard", HINT_VISIBLE_MS);
        };

        function stopSingle() {
            clearTimeout(holdTimer);
            areas.clear();
            forgetTarget();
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
            forgetTarget();
            mark();
            if (s.screen.contains(document.activeElement)) s.screen.focus({ preventScroll: true });
            // Letterbox and view-only gestures can pan/zoom, never click.
            mode = s.canCaptureKeyboard && s.screen.contains(e.target as Node) ? "pending" : "pan";
            if (mode !== "pending") return;
            const id = nextTextId();
            if (s.hostPlatform === "mac" && s.mode === "desktop") {
                target = { id, sid: s.sid, shown: s.shown, displays: s.displays, rect: s.screen.getBoundingClientRect() };
                s.input.probeTextTarget(start, id);
            }
            holdTimer = window.setTimeout(() => {
                if (mode !== "pending" || !s.canCaptureKeyboard || startSession !== s.sid) return;
                forgetTarget();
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
            if (!s.input.touchMouse(start, "tap")) return stopSingle();
            mark("tap", 320);
            const t = target;
            if (!t || !current(t)) return forgetTarget();
            const predicted = areas.take(start);
            if (t.ready) {
                forgetTarget();
                s.openKeyboard(t.preview);
                return;
            }
            const released = performance.now();
            t.released = released;
            t.trusted = e.isTrusted;
            t.focus = document.activeElement;
            if (t.ready === undefined && predicted) {
                s.openKeyboard(false);
                t.predicted = s.input.imeFocused;
            }
            const point = start;
            recheckTimer = window.setTimeout(() => {
                if (!current(t) || performance.now() - released >= HINT_WINDOW_MS) return;
                t.retry = nextTextId();
                s.input.probeTextTarget(point, t.retry);
            }, RECHECK_MS);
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
        document.addEventListener("wheel", () => { areas.clear(); forgetTarget(); }, capture);
        const inputStarted = (e: Event) => {
            areas.clear();
            if (target?.predicted && !(e instanceof KeyboardEvent && ["Enter", "Tab", "Escape"].includes(e.key))) {
                target.typing = true;
            } else if (target?.released !== undefined) forgetTarget();
        };
        for (const event of ["beforeinput", "keydown", "compositionstart"]) {
            document.addEventListener(event, inputStarted, capture);
        }
        document.addEventListener("pointerdown", (e) => {
            if (!points.size && !(e.target as Element).closest(".touch-keyboard")) {
                forgetTarget();
                mark();
                if (e.pointerType !== "touch" || !s.screen.contains(e.target as Node)) {
                    areas.clear();
                    lastTap = null;
                }
            }
        }, capture);
        return () => {
            unsubscribe();
            controller.abort();
            areas.dispose();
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
                    onMouseDown={(e) => e.preventDefault()}
                    onClick={() => { setMarker(null); if (s.canCaptureKeyboard) s.openKeyboard(); }}>
                    <IconKeyboard size={25} />
                </button>
            ) : (
                <span key={marker.id} aria-hidden="true" className={`touch-marker ${marker.kind}`} style={position} />
            ))}
        </div>
    );
}
