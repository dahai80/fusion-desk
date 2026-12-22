import type { TextArea } from "@vendor/lib/api.ts";
import type { RemoteSession } from "@vendor/lib/session.ts";

const REFRESH_MS = 700;
const MAX_AGE_MS = 1200;
let sequence = 0;
export const nextTextId = () => sequence = (sequence + 1) >>> 0;
type Request = Pick<RemoteSession, "sid" | "shown" | "displays"> & { id: number; at: number };

// A round trip can outlast a tap. Keep one short-lived snapshot so the
// pointerup handler can request the native keyboard inside the gesture.
// Geometry is never sufficient to authorize a plaintext preview.
export function watchTextAreas(s: RemoteSession, busy: () => boolean) {
    let pending: Request | null = null;
    let snapshot: (Request & { areas: TextArea[] }) | null = null;
    const enabled = () => s.hostPlatform === "mac" && s.mode === "desktop" && s.canCaptureKeyboard
        && s.input.interactive && s.input.touchKeyboard && !document.hidden && document.hasFocus()
        && s.screen.isConnected && !s.input.imeFocused;
    const valid = (r: Request) => {
        const age = performance.now() - r.at;
        return r.sid === s.sid && r.displays === s.displays && r.shown === s.shown
            && age >= 0 && age <= MAX_AGE_MS;
    };
    const clear = () => { pending = null; snapshot = null; };
    const refresh = () => {
        if (!enabled()) return clear();
        if (busy() || (pending && valid(pending))) return;
        pending = { id: nextTextId(), at: performance.now(), sid: s.sid, shown: s.shown, displays: s.displays };
        s.input.probeTextAreas(pending.id);
    };
    s.input.onTextAreas = (id, areas) => {
        if (!pending || pending.id !== id) return;
        if (!enabled() || !valid(pending) || areas.length > 24) return clear();
        snapshot = { ...pending, areas };
        pending = null;
    };
    const initial = window.setTimeout(refresh, 0);
    const timer = window.setInterval(refresh, REFRESH_MS);
    return {
        clear,
        take(point: { clientX: number; clientY: number }) {
            const cached = snapshot;
            clear(); // The remote click may rearrange the entire window.
            if (!cached || !enabled() || !valid(cached)) return false;
            const { stream = 0, x, y } = s.input.pos(point);
            const display = s.displays[s.shown[stream]]?.index;
            return cached.areas.some(a => a.display === display && a.left <= x && x < a.right
                && a.top <= y && y < a.bottom && a.left >= 0 && a.top >= 0 && a.right <= 1 && a.bottom <= 1);
        },
        dispose() {
            clearTimeout(initial);
            clearInterval(timer);
            s.input.onTextAreas = null;
            clear();
        },
    };
}
