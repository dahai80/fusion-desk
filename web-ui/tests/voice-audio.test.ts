import assert from "node:assert/strict";
import { test } from "node:test";

import { chunkFrames, downsampleTo16k, floatTo16 } from "../src/lib/voice-audio.ts";

test("float samples clamp into int16 without wrapping", () => {
    const pcm = floatTo16(new Float32Array([-1.5, 0, 1]));
    assert.deepEqual([...pcm], [-32768, 0, 32767]);
});

test("downsample averages blocks instead of dropping samples", () => {
    // 48000 -> 16000: every 3 input samples become one averaged output.
    const input = new Float32Array(6000).fill(0.5);
    const out = downsampleTo16k(input, 48000);
    assert.equal(out.length, 2000);
    assert.ok(Math.abs(out[0] - 0.5) < 1e-6);
    // Identity rate passes through unchanged.
    assert.equal(downsampleTo16k(input, 16000).length, 6000);
});

test("frames chunk in order with no lost bytes", () => {
    const bytes = new Uint8Array(10_000).map((_, i) => i % 251);
    const chunks = chunkFrames(bytes, 4096);
    assert.ok(chunks.every((c) => c.length <= 4096));
    const joined = new Uint8Array(chunks.reduce((n, c) => n + c.length, 0));
    let off = 0;
    for (const c of chunks) {
        joined.set(c, off);
        off += c.length;
    }
    assert.deepEqual([...joined], [...bytes]);
});
