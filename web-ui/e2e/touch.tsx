import { createRoot } from "react-dom/client";
import { RemoteSession } from "@vendor/lib/session.ts";
import { SessionView } from "@vendor/components/SessionView.tsx";
import { presetSettings } from "@vendor/lib/presets.ts";
import type { Command, InputEvent, SessionLink } from "@vendor/lib/api.ts";
import "@vendor/styles.css";
import "@vendor/glass.css";
import "../src/global.css";
import { TouchGestures } from "../src/components/TouchGestures.tsx";
import { KeyBar } from "../src/components/KeyBar.tsx";
import { MacAppFullscreen } from "../src/components/MacAppFullscreen.tsx";

// Exercise the real session, layout, gesture and IME pipeline. Only the
// network transport and decoded video are replaced.
const events: InputEvent[] = [];
const batches: InputEvent[][] = [];
const writes: { id: number; length: number }[] = [];
const areaRequests: number[] = [];
const focusRequests: number[] = [];
const link = {
    view: () => ({ setLayout() {} }),
    command: async (c: Command) => {
        if (c.cmd === "preparePaste") {
            writes.push({ id: c.pasteId, length: c.text.length });
            return;
        }
        if (c.cmd !== "input") return;
        batches.push(c.events);
        for (const event of c.events) {
            if (event.type === "probeTextFocus") {
                focusRequests.push(event.id);
                continue;
            }
            if (event.type === "probeTextAreas") {
                areaRequests.push(event.id);
                continue;
            }
            events.push(event);
            if (window.fixture.immediateMatch !== undefined && event.type === "probeTextTarget") {
                window.fixture.s.onEvent({ type: "textTarget", id: event.id,
                    editable: window.fixture.immediateMatch, preview: window.fixture.preview });
            }
        }
    },
} as unknown as SessionLink;
const s = new RemoteSession({ server: "fixture", link }, "", presetSettings("balanced", "h264"));
Object.assign(s, {
    state: "live", sid: 7, hostPlatform: "mac", pasteAck: true,
    displays: [{ width: 1920, height: 1080, x: 0, y: 0, index: 0, name: "Fixture", primary: true }],
    shown: [0], frames: [{ w: 1920, h: 1080 }],
});
Object.assign(window, { fixture: { s, events, batches, writes, areaRequests, focusRequests } });
createRoot(document.getElementById("root")!).render(
    <div className="app"><main className="main">
        <TouchGestures s={s}><SessionView s={s} afterClipboard={<MacAppFullscreen s={s} />} /></TouchGestures>
        <KeyBar s={s} />
    </main></div>,
);
