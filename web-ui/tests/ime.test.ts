import assert from "node:assert/strict";
import { test } from "node:test";

import { shouldCommitComposition } from "../src/lib/ime.ts";

test("a live composition commits its confirmed text", () => {
    assert.equal(shouldCommitComposition(true, true, "fusion"), true);
});

test("a stale compositionend after blur or cancel is dropped", () => {
    // Mirrors the vendored rule: composing flag was already reset.
    assert.equal(shouldCommitComposition(false, true, "fusion"), false);
    assert.equal(shouldCommitComposition(true, false, "fusion"), false);
});

test("empty confirmed text is not committed", () => {
    assert.equal(shouldCommitComposition(true, true, ""), false);
});
