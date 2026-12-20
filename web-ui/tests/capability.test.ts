import assert from "node:assert/strict";
import { test } from "node:test";

import { bestCodec, codecUsable } from "../../vendor/airhand/client/src/lib/codec.ts";

import { capabilityState } from "../src/lib/capability.ts";

test("no WebCodecs support is reported as unsupported, not a crash", () => {
    const state = capabilityState([], ["h264", "h265"]);
    assert.equal(state.ok, false);
    assert.ok(state.reason, "the unsupported state explains itself");
    assert.match(state.reason, /WebCodecs/);
});

test("host codecs but no browser decoders is unsupported", () => {
    const state = capabilityState([], ["h264"]);
    assert.equal(state.ok, false);
});

test("browser decoders but no host codecs is unsupported", () => {
    const state = capabilityState(["h264"], []);
    assert.equal(state.ok, false);
    assert.ok(state.reason, "the unsupported state explains itself");
});

test("a shared codec produces a working state with the chosen codec", () => {
    const state = capabilityState(["h265", "h264"], ["h264", "h265"]);
    assert.equal(state.ok, true);
    assert.ok(state.codec, "a working state names its codec");
    assert.equal(state.codec, "h265");
    assert.ok(codecUsable("h265", ["h265", "h264"]));
    assert.equal(bestCodec(["h265", "h264"], ["h265", "h264"]), "h265");
});

test("an empty intersection falls back to h264 (vendored floor)", () => {
    // The vendored codec contract: H.264 is supported on both sides by
    // definition, so bestCodec always resolves to something usable.
    const state = capabilityState(["h264"], ["h265"]);
    assert.equal(state.ok, true);
    assert.equal(state.codec, "h264");
});
