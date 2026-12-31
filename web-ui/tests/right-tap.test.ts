import assert from "node:assert/strict";
import { test } from "node:test";

import {
    RIGHT_TAP_MAX_MS,
    RIGHT_TAP_MAX_MOVE,
    isRightTap,
    normalizedPoint,
    rightClickEvents,
} from "../src/lib/right-tap.ts";

test("a quick two-finger tap with almost no motion is a right-click", () => {
    assert.equal(isRightTap(3, 180), true);
    assert.equal(isRightTap(0, 0), true);
    assert.equal(isRightTap(RIGHT_TAP_MAX_MOVE, RIGHT_TAP_MAX_MS), true);
});

test("a pinch or drag is not a right-click", () => {
    assert.equal(isRightTap(RIGHT_TAP_MAX_MOVE + 1, 180), false);
});

test("resting two fingers is not a right-click", () => {
    assert.equal(isRightTap(0, RIGHT_TAP_MAX_MS + 1), false);
});

test("normalizedPoint maps screen coords into the 0..1 canvas space and clamps", () => {
    const rect = { left: 100, top: 200, width: 800, height: 400 };
    assert.deepEqual(normalizedPoint(500, 400, rect), { x: 0.5, y: 0.5 });
    assert.deepEqual(normalizedPoint(100, 200, rect), { x: 0, y: 0 });
    assert.deepEqual(normalizedPoint(2000, 900, rect), { x: 1, y: 1 });
});

test("rightClickEvents is a move plus right press and release", () => {
    assert.deepEqual(rightClickEvents({ x: 0.25, y: 0.75 }), [
        { type: "mouseMove", x: 0.25, y: 0.75 },
        { type: "mouseButton", button: "right", down: true },
        { type: "mouseButton", button: "right", down: false },
    ]);
});
