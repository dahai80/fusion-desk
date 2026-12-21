import assert from "node:assert/strict";
import { test } from "node:test";

import { isDoubleTap, pinchZoom } from "../src/lib/pinch.ts";

test("pinchZoom scales start zoom by distance ratio", () => {
    assert.equal(pinchZoom(100, 1, 200), 2);
    assert.equal(pinchZoom(200, 2, 100), 1);
});

test("pinchZoom clamps to zoom bounds", () => {
    assert.equal(pinchZoom(100, 1, 1000), 4);
    assert.equal(pinchZoom(100, 1, 10), 0.5);
    assert.equal(pinchZoom(0, 1, 100), 1);
    assert.equal(pinchZoom(100, 1, 0), 1);
});

test("pinchZoom rounds to two decimals to avoid layout thrash", () => {
    assert.ok(Math.abs(pinchZoom(300, 1, 400) - 1.33) < 1e-9);
});

test("isDoubleTap accepts two quick close taps", () => {
    assert.equal(isDoubleTap({ x: 100, y: 100, t: 1000 }, { x: 110, y: 105, t: 1150 }), true);
});

test("isDoubleTap rejects slow or far taps", () => {
    assert.equal(isDoubleTap({ x: 100, y: 100, t: 1000 }, { x: 110, y: 105, t: 1400 }), false);
    assert.equal(isDoubleTap({ x: 100, y: 100, t: 1000 }, { x: 200, y: 200, t: 1100 }), false);
});
