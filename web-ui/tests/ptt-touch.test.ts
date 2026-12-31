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

// Huawei's browser fires pointercancel 0.6s into a long-press (unpreventable:
// contextmenu preventDefault, pointerdown preventDefault and setPointerCapture
// all verified ineffective) and then swallows the pointerup entirely — there is
// no event at finger-lift. So cancel must NOT stop the capture: the mic keeps
// running and the panel's silence watchdog ends the hold once the user has
// clearly stopped talking.
test("cancel from holding keeps the mic and waits for the silence watchdog", () => {
    const next = pttTransition("holding", "cancel");
    assert.equal(next.state, "holding");
    assert.equal(next.action, null);
});

test("re-press while already holding is ignored", () => {
    assert.deepEqual(pttTransition("holding", "press"), { state: "holding", action: null });
});

test("events out of order are ignored", () => {
    assert.deepEqual(pttTransition("idle", "release"), { state: "idle", action: null });
    assert.deepEqual(pttTransition("idle", "cancel"), { state: "idle", action: null });
});
