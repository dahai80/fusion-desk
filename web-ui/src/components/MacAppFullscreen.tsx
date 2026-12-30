import { Maximize2 } from "lucide-react";
import { useLang } from "@vendor/lib/i18n.ts";
import type { RemoteSession } from "@vendor/lib/session.ts";
import { useSession } from "@vendor/lib/store.ts";

export function MacAppFullscreen({ s }: { s: RemoteSession }) {
    useSession(s);
    const zh = useLang() === "zh";
    const available = () => s.mode === "desktop" && s.hostPlatform === "mac" && s.canCaptureKeyboard;
    if (!available()) return null;

    const toggle = () => {
        if (!available() || !s.input.interactive) return;
        s.cancelTouchPaste();
        s.input.releaseAll();
        if (s.input.touchKeyboard) s.screen.focus({ preventScroll: true });
        else s.focus();
        // Always send the physical Mac chord, independent of local key remapping.
        s.sendCombo(["ControlLeft", "MetaLeft", "KeyF"]);
    };

    return (
        <button type="button" className="tb-btn icon mac-app-fullscreen"
            aria-label={zh ? "切换 Mac 应用全屏" : "Toggle Mac app full screen"}
            onMouseDown={event => event.preventDefault()} onClick={toggle}>
            <Maximize2 size={18} aria-hidden="true" />
        </button>
    );
}
