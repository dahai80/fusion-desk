import { useEffect, useRef, useState } from "react";
import type { PointerEvent as ReactPointerEvent } from "react";

import type { RemoteSession } from "@vendor/lib/session.ts";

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
    const [latched, setLatched] = useState<ModCode[]>([]);
    const [visible, setVisible] = useState(false);
    const [log, setLog] = useState<string[]>([]);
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
        const update = () => setVisible(document.activeElement?.classList.contains("remote-ime") === true);
        document.addEventListener("focusin", update);
        document.addEventListener("focusout", update);
        return () => {
            document.removeEventListener("focusin", update);
            document.removeEventListener("focusout", update);
        };
    }, []);

    useEffect(() => {
        // Diagnostic strip: capture the raw IME field events (key name, keyCode,
        // cancelable) so on-device behavior can be verified from a screenshot.
        if (!visible) return;
        const field = (s.input as unknown as { ime?: { field: HTMLTextAreaElement } }).ime?.field;
        if (!field) return;
        const rec = (tag: string) => (e: Event) => {
            const ke = e as KeyboardEvent & InputEvent;
            const name = (e as KeyboardEvent).key ?? (e as InputEvent).inputType ?? "?";
            setLog((cur) => [...cur.slice(-5), `${tag}:${name}/${ke.keyCode ?? ""}/${e.cancelable ? "C" : "n"}`]);
        };
        const handlers = [
            ["keydown", rec("kd")],
            ["beforeinput", rec("bi")],
            ["input", rec("in")],
        ] as const;
        for (const [type, handler] of handlers) field.addEventListener(type, handler);
        return () => {
            for (const [type, handler] of handlers) field.removeEventListener(type, handler);
        };
    }, [s, visible]);

    if (!visible) return null;

    const tap = (mods: ModCode[], code: string) => {
        s.sendCombo(composeCombo(mods, code));
        setLatched([]);
        s.focus();
    };
    const copyMod: ModCode = mac ? "MetaLeft" : "ControlLeft";

    // Fire on mousedown (synthesized from touch) rather than click: focusing
    // the IME textarea on a key-bar press blurs the textarea, which hides the
    // bar and unmounts the button between mousedown and mouseup — a click
    // whose target disappears is silently dropped, so onClick never runs.
    // preventDefault on pointerdown keeps the IME textarea focused through
    // the press, so the bar stays mounted.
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
        <div className="keybar" role="toolbar" aria-label="Touch key bar">
            {log.length > 0 && <div className="keybar-debug">{log.join(" | ")}</div>}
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
            </div>
        </div>
    );
}
