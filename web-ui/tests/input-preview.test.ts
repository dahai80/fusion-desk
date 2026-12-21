import assert from "node:assert/strict";
import { test } from "node:test";
import { emptyPreview, updatePreview, type Preview } from "../src/lib/input-preview.ts";

const plain = updatePreview(emptyPreview, { type: "privacy", plain: true });
const add = (state: Preview, text: string) => updatePreview(state, { type: "text", text });
const key = (state: Preview, code: string) => updatePreview(state, { type: "key", code });

test("private text and intermediate input are masked before the preview stores them", () => {
    const masked = updatePreview(add(emptyPreview, "秘密"), { type: "compose", text: "ping" });
    assert.deepEqual(masked, { plain: false, before: "••", marked: "••••", after: "" });
    const allowed = updatePreview(masked, { type: "privacy", plain: true });
    assert.deepEqual(add(allowed, "屏"), { plain: true, before: "••屏", marked: "", after: "" });
    assert.deepEqual(updatePreview(allowed, { type: "privacy", plain: false }), emptyPreview);
});

test("preview handles grapheme deletion, cursor movement and replacement", () => {
    const initial = add(plain, "a🦸🏽‍♀️b");
    const middle = key(initial, "ArrowLeft");
    assert.equal(key(middle, "Backspace").before, "a");
    assert.equal(key(middle, "Delete").after, "");
    assert.equal(key(add(middle, "👋"), "End").before, "a🦸🏽‍♀️👋b");
    assert.deepEqual(key(add(plain, "e\u0301"), "Backspace"), plain);
    for (const move of ["Enter", "Tab", "Shortcut", "Escape"]) assert.deepEqual(key(initial, move), emptyPreview);
});

test("a long message is bounded and even insertion at the left edge stays visible", () => {
    const filled = add(plain, "界".repeat(200));
    assert.equal(filled.before.length, 96);
    const changed = add(key(filled, "Home"), "开头");
    assert.equal(changed.before, "开头");
    assert.equal(changed.after.length, 94);
    assert.equal(updatePreview(changed, { type: "compose", text: "e".repeat(200) }).marked.length, 96);
});
