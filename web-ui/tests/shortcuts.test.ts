import assert from "node:assert/strict";
import { test } from "node:test";

import { charToCode, composeCombo, latch } from "../src/lib/shortcuts.ts";

test("charToCode maps ascii letters and digits to physical codes", () => {
    assert.equal(charToCode("a"), "KeyA");
    assert.equal(charToCode("Z"), "KeyZ");
    assert.equal(charToCode("5"), "Digit5");
    assert.equal(charToCode("0"), "Digit0");
});

test("charToCode maps common punctuation", () => {
    assert.equal(charToCode(" "), "Space");
    assert.equal(charToCode("."), "Period");
    assert.equal(charToCode(","), "Comma");
    assert.equal(charToCode("/"), "Slash");
    assert.equal(charToCode("-"), "Minus");
    assert.equal(charToCode("="), "Equal");
    assert.equal(charToCode("["), "BracketLeft");
    assert.equal(charToCode("]"), "BracketRight");
    assert.equal(charToCode(";"), "Semicolon");
    assert.equal(charToCode("'"), "Quote");
    assert.equal(charToCode("\\"), "Backslash");
    assert.equal(charToCode("`"), "Backquote");
    assert.equal(charToCode("\t"), "Tab");
    assert.equal(charToCode("\n"), "Enter");
});

test("charToCode rejects non-single-character text", () => {
    assert.equal(charToCode("ab"), null);
    assert.equal(charToCode("中"), null);
    assert.equal(charToCode(""), null);
});

test("latch toggles modifiers and composes then clears after use", () => {
    let latched = latch(null, "ControlLeft");
    assert.deepEqual(latched, ["ControlLeft"]);
    latched = latch(latched, "ControlLeft");
    assert.deepEqual(latched, []);
    latched = latch(latched, "MetaLeft");
    latched = latch(latched, "ShiftLeft");
    assert.deepEqual(composeCombo(latched, "KeyA"), ["MetaLeft", "ShiftLeft", "KeyA"]);
});
