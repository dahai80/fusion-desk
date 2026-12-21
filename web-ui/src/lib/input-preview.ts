import type { ImeUpdate } from "@vendor/lib/input.ts";

// Only a bounded suffix of locally typed characters. Nothing is read back
// from the host, persisted, or committed by the preview itself.
const LIMIT = 96;
const segmenter = typeof Intl.Segmenter === "function" ? new Intl.Segmenter() : null;
const split = (value: string) => segmenter
    ? Array.from(segmenter.segment(value), part => part.segment)
    : Array.from(value);

export const emptyPreview = { plain: false, before: "", marked: "", after: "" };
export type Preview = typeof emptyPreview;

export function updatePreview(state: Preview, event: ImeUpdate): Preview {
    if (event.type === "privacy") {
        // Never recover characters typed before the host confirmed the field.
        return event.plain ? { ...state, plain: true } : emptyPreview;
    }
    if (event.type !== "key") {
        const parts = split(event.text).slice(-LIMIT);
        const value = state.plain ? parts.join("") : "•".repeat(parts.length);
        if (event.type === "compose") return { ...state, marked: value };
        const before = split(state.before + value).slice(-LIMIT);
        const after = split(state.after).slice(0, LIMIT - before.length);
        return { ...state, before: before.join(""), after: after.join(""), marked: "" };
    }
    const left = split(state.before);
    const right = split(state.after);
    switch (event.code) {
        case "Backspace": left.pop(); break;
        case "Delete": right.shift(); break;
        case "ArrowLeft": if (left.length) right.unshift(left.pop()!); break;
        case "ArrowRight": if (right.length) left.push(right.shift()!); break;
        case "Home": right.unshift(...left.splice(0)); break;
        case "End": left.push(...right.splice(0)); break;
        case "ArrowUp":
        case "ArrowDown": return { ...emptyPreview, plain: state.plain };
        // Tab, Return, shortcuts and Escape can change the focused control.
        default: return emptyPreview;
    }
    return { ...state, before: left.join(""), after: right.join(""), marked: "" };
}
