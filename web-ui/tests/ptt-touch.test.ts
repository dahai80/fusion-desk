import assert from "node:assert/strict";
import { test } from "node:test";

import { pttTransition } from "../src/lib/ptt-touch.ts";

test("press from idle starts capture and enters holding", () => {
    const next = pttTransition("idle", "press");
    assert.equal(next.state, "holding");
    assert.equal(next.action, "start");
});

test("release from holding stops capture and returns to idle", () => {
    const next = pttTransition("holding", "release");
    assert.equal(next.state, "idle");
    assert.equal(next.action, "stop");
});

// Root cause of the "auto-release after ~2s" bug: Huawei's browser steals the
// long-press gesture and fires touchcancel. The hold must survive it — mic
// stays live, a tap ends it — instead of being treated as a release.
test("cancel from holding latches and keeps the mic", () => {
    const next = pttTransition("holding", "cancel");
    assert.equal(next.state, "latched");
    assert.equal(next.action, null);
});

test("press while latched is the tap-to-end release", () => {
    const next = pttTransition("latched", "press");
    assert.equal(next.state, "idle");
    assert.equal(next.action, "stop");
});

test("stray release or cancel while latched never stops the mic", () => {
    assert.deepEqual(pttTransition("latched", "release"), { state: "latched", action: null });
    assert.deepEqual(pttTransition("latched", "cancel"), { state: "latched", action: null });
});

test("events out of order are ignored", () => {
    assert.deepEqual(pttTransition("idle", "release"), { state: "idle", action: null });
    assert.deepEqual(pttTransition("idle", "cancel"), { state: "idle", action: null });
    assert.deepEqual(pttTransition("holding", "press"), { state: "holding", action: null });
});
