import { useEffect, useRef, useState } from "react";
import type { PointerEvent as ReactPointerEvent } from "react";

import type { RemoteSession } from "@vendor/lib/session.ts";
import { useLang } from "@vendor/lib/i18n.ts";

import { charToCode, composeCombo, latch, type ModCode } from "../lib/shortcuts.ts";

// Touch key bar following the Tailremote design: shown while the soft
// keyboard (local IME field) is focused. Sticky one-shot modifiers latch
// and combine with a single character typed on the soft keyboard (any
// combo without an editor), plus direct Esc/Tab/Delete/arrows and
// copy/paste combos for the host platform. Vendored code is untouched:
// the latched-modifier hook is set on the session and consumed by the
// vendored sendText path.

const MODS: { code: ModCode; label: string }[] = [
    { code: "ControlLeft", label: "Ctrl" },
    { code: "AltLeft", label: "Alt" },
    { code: "MetaLeft", label: "⌘" },
    { code: "ShiftLeft", label: "⇧" },
];

export function KeyBar({ s }: { s: RemoteSession }) {
    const lang = useLang();
    const bar = useRef<HTMLDivElement>(null);
    const [latched, setLatched] = useState<ModCode[]>([]);
    const [visible, setVisible] = useState(false);
    const latchedRef = useRef<ModCode[]>([]);
    latchedRef.current = latched;

    const mac = s.hostPlatform === "mac";

    useEffect(() => {
        // Vendored sendText consults these: with latched modifiers, a single
        // character commit becomes a physical combo instead of text input.
        const input = s.input;
        input.latchedMods = () => latchedRef.current;
        input.onComboChar = (text: string) => {
            const code = charToCode(text);
            if (!code) return false;
            s.sendCombo(composeCombo(latchedRef.current, code));
            setLatched([]);
            return true;
        };
        return () => {
            input.latchedMods = null;
            input.onComboChar = null;
        };
    }, [s]);

    useEffect(() => {
        // Show the bar only while the IME textarea has focus (soft keyboard open).
        const update = () => {
            const field = document.activeElement;
            const open = (matchMedia("(any-pointer: coarse)").matches || navigator.maxTouchPoints > 0)
                && field?.classList.contains("remote-ime") === true && s.screen.contains(field);
            setVisible(open);
            if (!open && latchedRef.current.length) setLatched([]);
        };
        update();
        document.addEventListener("focusin", update);
        document.addEventListener("focusout", update);
        return () => {
            document.removeEventListener("focusin", update);
            document.removeEventListener("focusout", update);
        };
    }, [s]);

    useEffect(() => {
        const viewport = window.visualViewport;
        if (!visible || !viewport) return;
        const position = () => {
            const inset = Math.max(0, window.innerHeight - viewport.height - viewport.offsetTop);
            bar.current?.style.setProperty("--keyboard-inset", `${inset}px`);
        };
        position();
        viewport.addEventListener("resize", position);
        viewport.addEventListener("scroll", position);
        return () => {
            viewport.removeEventListener("resize", position);
            viewport.removeEventListener("scroll", position);
        };
    }, [visible]);

    if (!visible) return null;

    const tap = (mods: ModCode[], code: string) => {
        s.sendCombo(composeCombo(mods, code));
        setLatched([]);
        s.focus();
    };
    const copyMod: ModCode = mac ? "MetaLeft" : "ControlLeft";

    // Keep the IME focused until the key has been delivered.
    const press = (e: ReactPointerEvent<HTMLButtonElement>, fn: () => void) => {
        e.preventDefault();
        fn();
    };

    const keyButton = (label: string, onPress: () => void, className = "keybar-btn", pressed?: boolean) => (
        <button
            key={label}
            className={className}
            aria-pressed={pressed}
            onPointerDown={(e) => press(e, onPress)}
            onClick={(e) => e.preventDefault()}
        >
            {label}
        </button>
    );

    return (
        <div ref={bar} className="keybar" role="toolbar" aria-label="Touch key bar">
            <div className="keybar-row">
                {MODS.map((m) =>
                    keyButton(
                        m.label,
                        () => setLatched((cur) => latch(cur, m.code)),
                        `keybar-btn mod ${latched.includes(m.code) ? "active" : ""}`,
                        latched.includes(m.code),
                    ),
                )}
                <span className="keybar-sep" />
                {keyButton("Esc", () => tap(latched, "Escape"))}
                {keyButton("Tab", () => tap(latched, "Tab"))}
                {keyButton("⇧Tab", () => tap(["ShiftLeft"], "Tab"))}
                <span className="keybar-sep" />
                {keyButton(mac ? "⌘C" : "Ctrl+C", () => tap([copyMod], "KeyC"))}
                {keyButton(mac ? "⌘V" : "Ctrl+V", () => tap([copyMod], "KeyV"))}
            </div>
            <div className="keybar-row">
                {keyButton("Del", () => tap(latched, "Backspace"))}
                {keyButton("←", () => tap(latched, "ArrowLeft"))}
                {keyButton("↑", () => tap(latched, "ArrowUp"))}
                {keyButton("↓", () => tap(latched, "ArrowDown"))}
                {keyButton("→", () => tap(latched, "ArrowRight"))}
                <span className="keybar-sep" />
                {keyButton("Home", () => tap(latched, "Home"))}
                {keyButton("End", () => tap(latched, "End"))}
                {keyButton("⏎", () => tap(latched, "Enter"))}
                <button className="keybar-btn" aria-label={lang === "zh" ? "收起键盘" : "Hide keyboard"}
                    onPointerDown={(e) => e.preventDefault()}
                    onClick={() => s.screen.focus({ preventScroll: true })}>⌨↓</button>
            </div>
        </div>
    );
}
