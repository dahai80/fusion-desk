// IME commit rule, kept as a pure function so the vendored LocalIme
// behavior (stale compositionend must not submit old pinyin) is pinned
// by tests and reused by our input surface.

export function shouldCommitComposition(
    composing: boolean,
    active: boolean,
    data: string,
): boolean {
    return composing && active && data.length > 0;
}
