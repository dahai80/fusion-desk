import { Minimize2 } from "lucide-react";
import { useLang } from "@vendor/lib/i18n.ts";
import type { RemoteSession } from "@vendor/lib/session.ts";
import { useSession } from "@vendor/lib/store.ts";

// Toolbar button restoring the default view: back to fit scaling and
// scroll the viewport back to its origin. Zooming into the remote Mac
// (pinch to native) can scroll the picture far away; a double-tap also
// refits, but an explicit button is discoverable.
export function ResetView({ s }: { s: RemoteSession }) {
    useSession(s);
    const zh = useLang() === "zh";
    if (s.mode !== "desktop") return null;

    const reset = () => {
        s.setScaleMode("fit");
        const host = s.screen.parentElement;
        if (host) {
            host.scrollLeft = 0;
            host.scrollTop = 0;
        }
    };

    return (
        <button type="button" className="tb-btn icon reset-view"
            aria-label={zh ? "恢复画面原始大小和位置" : "Reset view to fit"}
            title={zh ? "恢复画面原始大小和位置" : "Reset view to fit"}
            onMouseDown={event => event.preventDefault()} onClick={reset}>
            <Minimize2 size={18} aria-hidden="true" />
        </button>
    );
}
