import { useEffect, useRef, useState } from "react";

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

const KEYS: { code: string; label: string }[] = [
    { code: "Escape", label: "Esc" },
    { code: "Tab", label: "Tab" },
    // Backspace, not Delete: HID "Delete" is forward-delete on macOS and
    // does nothing when the cursor sits at the end of the line.
    { code: "Backspace", label: "Del" },
    { code: "ArrowLeft", label: "←" },
    { code: "ArrowUp", label: "↑" },
    { code: "ArrowDown", label: "↓" },
    { code: "ArrowRight", label: "→" },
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

    return (
        <div className="keybar" role="toolbar" aria-label="Touch key bar">
            {log.length > 0 && <div className="keybar-debug">{log.join(" | ")}</div>}
            {MODS.map((m) => (
                <button
                    key={m.code}
                    className={`keybar-btn mod ${latched.includes(m.code) ? "active" : ""}`}
                    aria-pressed={latched.includes(m.code)}
                    onClick={() => setLatched((cur) => latch(cur, m.code))}
                >
                    {m.label}
                </button>
            ))}
            <span className="keybar-sep" />
            {KEYS.map((k) => (
                <button key={k.code} className="keybar-btn" onClick={() => tap(latched, k.code)}>
                    {k.label}
                </button>
            ))}
            <span className="keybar-sep" />
            <button className="keybar-btn" onClick={() => tap(["ShiftLeft"], "Tab")}>
                ⇧Tab
            </button>
            <button className="keybar-btn" onClick={() => tap([copyMod], "KeyC")}>
                {mac ? "⌘C" : "Ctrl+C"}
            </button>
            <button className="keybar-btn" onClick={() => tap([copyMod], "KeyV")}>
                {mac ? "⌘V" : "Ctrl+V"}
            </button>
        </div>
    );
}
