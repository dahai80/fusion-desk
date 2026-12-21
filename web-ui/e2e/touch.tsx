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

// Exercise the real session, layout, gesture and IME pipeline. Only the
// network transport and decoded video are replaced.
const events: InputEvent[] = [];
const link = {
    view: () => ({ setLayout() {} }),
    command: async (c: Command) => {
        if (c.cmd !== "input") return;
        events.push(...c.events);
        if (window.fixture.immediateMatch) {
            for (const event of c.events) {
                if (event.type === "probeTextTarget") {
                    window.fixture.s.onEvent({ type: "textTarget", id: event.id, editable: true });
                }
            }
        }
    },
} as unknown as SessionLink;
const s = new RemoteSession({ server: "fixture", link }, "", presetSettings("balanced", "h264"));
Object.assign(s, {
    state: "live", sid: 7, hostPlatform: "mac",
    displays: [{ width: 1920, height: 1080, x: 0, y: 0, index: 0, name: "Fixture", primary: true }],
    shown: [0], frames: [{ w: 1920, h: 1080 }],
});
Object.assign(window, { fixture: { s, events } });
createRoot(document.getElementById("root")!).render(
    <div className="app"><main className="main">
        <TouchGestures s={s}><SessionView s={s} /></TouchGestures>
        <KeyBar s={s} />
    </main></div>,
);
