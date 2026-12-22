import { useEffect, useLayoutEffect, useRef, useState } from "react";
import type { PointerEvent as ReactPointerEvent } from "react";

import type { RemoteSession } from "@vendor/lib/session.ts";
import { useLang } from "@vendor/lib/i18n.ts";
import { IconLock } from "@vendor/components/Icons.tsx";

import { charToCode, composeCombo, latch, type ModCode } from "../lib/shortcuts.ts";
import { emptyPreview, updatePreview } from "../lib/input-preview.ts";
import { nextTextId } from "../lib/text-areas.ts";

// Touch key bar following the Tailremote design: shown while the soft
// keyboard (local IME field) is focused. Sticky one-shot modifiers latch
// and combine with a single character typed on the soft keyboard (any
// combo without an editor), plus direct Esc/Tab/Delete/arrows and
// copy/paste combos for the host platform.

const MODS: { code: ModCode; label: string }[] = [
    { code: "ControlLeft", label: "Ctrl" },
    { code: "AltLeft", label: "Alt" },
    { code: "MetaLeft", label: "⌘" },
    { code: "ShiftLeft", label: "⇧" },
];

export function KeyBar({ s }: { s: RemoteSession }) {
    const lang = useLang();
    const bar = useRef<HTMLDivElement>(null);
    const line = useRef<HTMLDivElement>(null);
    const caret = useRef<HTMLSpanElement>(null);
    const [preview, setPreview] = useState(emptyPreview);
    const [latched, setLatched] = useState<ModCode[]>([]);
    const [visible, setVisible] = useState(false);
    const latchedRef = useRef<ModCode[]>([]);
    latchedRef.current = latched;

    const mac = s.hostPlatform === "mac";

    useLayoutEffect(() => {
        // Vendored sendText consults these: with latched modifiers, a single
        // character commit becomes a physical combo instead of text input.
        const input = s.input;
        let current = emptyPreview;
        let sid = s.sid;
        let timer: number | undefined;
        let pending: { id: number; at: number; shown: number[] } | null = null;
        const cancelCheck = () => {
            clearTimeout(timer);
            pending = null;
        };
        const clear = () => {
            cancelCheck();
            current = emptyPreview;
            setPreview(current);
            setVisible(false);
            if (latchedRef.current.length) setLatched([]);
        };
        const open = () => input.touchKeyboard && input.imeFocused && s.canCaptureKeyboard
            && !document.hidden && document.hasFocus();
        const update = () => {
            if (open()) setVisible(true);
            else clear();
        };
        // Return can send a message while keeping the composer active. Tab
        // may instead move to a password. Only a fresh focused-field check
        // can re-enable plaintext; it must never move focus or send a key.
        const checkFocus = () => {
            cancelCheck();
            timer = window.setTimeout(() => {
                if (!open() || s.hostPlatform !== "mac" || s.mode !== "desktop") return;
                pending = { id: nextTextId(), at: performance.now(), shown: s.shown };
                input.probeTextFocus(pending.id);
            }, 160);
        };
        input.onTextFocus = (id, plain) => {
            if (!pending || pending.id !== id) return;
            const fresh = performance.now() - pending.at <= 1200 && pending.shown === s.shown;
            pending = null;
            if (fresh && open() && s.sid === sid && plain) {
                current = updatePreview(current, { type: "privacy", plain: true });
                setPreview(current);
            }
        };
        input.onIme = event => {
            if (!open()) return;
            if (event.type === "privacy") {
                cancelCheck();
                if (event.manual) checkFocus();
            }
            if (event.type === "key" && ["Enter", "Tab", "Escape", "Shortcut"].includes(event.code)) checkFocus();
            // Mask before putting anything into React state, including preedit.
            current = updatePreview(current, event);
            setPreview(current);
        };
        input.latchedMods = () => latchedRef.current;
        input.onComboChar = (text: string) => {
            const code = charToCode(text);
            if (!code) return false;
            input.onIme?.({ type: "key", code: "Shortcut" });
            s.sendCombo(composeCombo(latchedRef.current, code));
            setLatched([]);
            return true;
        };
        const unsubscribe = s.subscribe(() => {
            if (sid !== s.sid || !s.canCaptureKeyboard) clear();
            sid = s.sid;
        });
        update();
        document.addEventListener("focusin", update);
        document.addEventListener("focusout", clear);
        document.addEventListener("visibilitychange", update);
        window.addEventListener("blur", clear);
        window.addEventListener("focus", update);
        return () => {
            cancelCheck();
            unsubscribe();
            input.latchedMods = null;
            input.onComboChar = null;
            input.onIme = null;
            input.onTextFocus = null;
            document.removeEventListener("focusin", update);
            document.removeEventListener("focusout", clear);
            document.removeEventListener("visibilitychange", update);
            window.removeEventListener("blur", clear);
            window.removeEventListener("focus", update);
        };
    }, [s]);

    useLayoutEffect(() => {
        if (!line.current || !caret.current) return;
        const box = line.current.getBoundingClientRect();
        const cursor = caret.current.getBoundingClientRect();
        if (cursor.right > box.right) line.current.scrollLeft += cursor.right - box.right + 8;
        if (cursor.left < box.left) line.current.scrollLeft -= box.left - cursor.left + 8;
    }, [preview, visible]);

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
        s.input.onIme?.({ type: "key", code: mods.length ? "Shortcut" : code });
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
            <div className="keybar-preview" role="group"
                aria-label={lang === "zh" ? "本次输入预览" : "Local input preview"}
                onPointerDown={e => e.preventDefault()}>
                {!preview.plain && <IconLock size={15} />}
                <div className="keybar-line" ref={line}>
                    <span>{preview.before}</span>
                    <span className="keybar-marked">{preview.marked}</span>
                    <span className="keybar-caret" ref={caret} aria-hidden="true" />
                    <span>{preview.after}</span>
                    {!preview.before && !preview.marked && !preview.after &&
                        <span className="keybar-placeholder">{preview.plain
                            ? (lang === "zh" ? "本次输入" : "Your input")
                            : (lang === "zh" ? "输入内容已隐藏" : "Input hidden")}</span>}
                </div>
            </div>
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
