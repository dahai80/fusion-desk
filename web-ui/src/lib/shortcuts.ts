// Pure helpers for the touch key bar (fusion-owned): sticky modifiers and
// single-character-to-physical-code synthesis, following the Tailremote
// key-bar design (latched modifier + character from the soft keyboard =
// any combo, no editor needed).

const PUNCT: Record<string, string> = {
    " ": "Space",
    ".": "Period",
    ",": "Comma",
    "/": "Slash",
    "-": "Minus",
    "=": "Equal",
    "[": "BracketLeft",
    "]": "BracketRight",
    ";": "Semicolon",
    "'": "Quote",
    "\\": "Backslash",
    "`": "Backquote",
    "\t": "Tab",
    "\n": "Enter",
};

/** One ASCII character -> physical key code, or null when not a single code point key. */
export function charToCode(ch: string): string | null {
    if (Array.from(ch).length !== 1) return null;
    if (ch >= "a" && ch <= "z") return `Key${ch.toUpperCase()}`;
    if (ch >= "A" && ch <= "Z") return `Key${ch}`;
    if (ch >= "0" && ch <= "9") return `Digit${ch}`;
    return PUNCT[ch] ?? null;
}

export type ModCode =
    | "ControlLeft"
    | "MetaLeft"
    | "AltLeft"
    | "ShiftLeft";

/** Toggle one latched modifier; tapping a latched modifier again unlatches it. */
export function latch(current: ModCode[] | null, mod: ModCode): ModCode[] {
    const set = current ?? [];
    return set.includes(mod) ? set.filter((m) => m !== mod) : [...set, mod];
}

/** Latched modifiers plus the final key, in press order (modifiers first). */
export function composeCombo(latched: ModCode[] | null, key: string): string[] {
    return [...(latched ?? []), key];
}
