import assert from "node:assert/strict";
import { test, type TestContext } from "node:test";
import { VideoPlayer } from "../../vendor/airhand/client/src/lib/video.ts";
import type { AvSync } from "../../vendor/airhand/client/src/lib/avsync.ts";

function playback(t: TestContext) {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    let now = 0;
    let delay = 0;
    let requests = 0;
    const submitted: number[] = [];
    const decoders: Decoder[] = [];
    const painted: number[] = [];
    t.mock.method(performance, "now", () => now);
    class Decoder {
        state = "configured";
        decodeQueueSize = 0;
        ondequeue?: () => void;
        output: VideoFrameOutputCallback;
        constructor(init: VideoDecoderInit) {
            this.output = init.output;
            decoders.push(this);
        }
        configure() {}
        close() { this.state = "closed"; }
        decode(chunk: EncodedVideoChunk) { submitted.push(chunk.timestamp / 1000); }
    }
    const original = { VideoDecoder: globalThis.VideoDecoder, EncodedVideoChunk: globalThis.EncodedVideoChunk };
    Object.assign(globalThis, {
        VideoDecoder: Decoder,
        EncodedVideoChunk: class { constructor(init: EncodedVideoChunkInit) { Object.assign(this, init); } },
    });
    const player = new VideoPlayer({
        canvas: { width: 32, height: 32 } as OffscreenCanvas,
        ctx: { drawImage: (f: VideoFrame) => painted.push(f.timestamp) } as unknown as OffscreenCanvasRenderingContext2D,
        sync: { onVideo: () => now + delay } as unknown as AvSync,
        requestKeyframe: () => requests++,
        unsupported: () => assert.fail("network pressure must not downgrade a working codec"),
        recovered() {}, resized() {},
    });
    t.after(() => {
        player.dispose();
        Object.assign(globalThis, original);
    });
    return {
        player, submitted, decoders, painted,
        requests: () => requests,
        delay(ms: number) { delay = ms; },
        advance(ms: number) { now += ms; t.mock.timers.tick(ms); },
        output(seq: number) {
            decoders.at(-1)!.output({
                timestamp: seq * 1000, displayWidth: 32, displayHeight: 32, close() {},
            } as VideoFrame);
        },
        send(seq: number, key = false, captureUs = 0) {
            player.push({ seq, key, codec: "av1", width: 32, height: 32, captureUs, stream: 0 }, new Uint8Array(1));
        },
    };
}

test("a fresh keyframe supersedes queued frames before the old timer can pump them", (t) => {
    const p = playback(t);
    p.delay(60);
    p.send(1, true);
    p.send(2);
    p.delay(0);
    p.send(3, true);
    p.send(4);
    p.advance(100);
    assert.deepEqual(p.submitted, [3, 4]);
    assert.equal(p.requests(), 0);
});

test("a stalled worker skips overdue references but respects intentional A/V delay", (t) => {
    const p = playback(t);
    p.delay(400);
    p.send(1, true);
    p.advance(400);
    assert.deepEqual(p.submitted, [1]);
    p.send(2);
    p.send(3);
    p.advance(650);
    assert.deepEqual(p.submitted, [1]);
    assert.equal(p.requests(), 1);
    p.delay(0);
    p.send(4);
    p.send(5, true);
    p.send(6);
    assert.deepEqual(p.submitted, [1, 5, 6]);
});

test("a short decoder stall preserves the chain; prolonged pressure recovers at a keyframe", (t) => {
    const p = playback(t);
    p.send(1, true);
    const first = p.decoders[0];
    first.decodeQueueSize = 9;
    p.send(2);
    p.send(3);
    first.decodeQueueSize = 0;
    first.ondequeue?.();
    p.advance(20);
    assert.deepEqual(p.submitted, [1, 2, 3]);
    assert.equal(p.requests(), 0);
    first.decodeQueueSize = 9;
    p.send(4);
    p.send(5);
    p.advance(250);
    assert.equal(p.requests(), 1);
    assert.equal(first.state, "closed");
    p.send(6, true);
    assert.deepEqual(p.submitted, [1, 2, 3, 6]);
});

test("a congested decoder cannot swallow the recovery keyframe or paint late output", (t) => {
    const p = playback(t);
    p.send(1, true);
    const old = p.decoders[0];
    old.decodeQueueSize = 9;
    p.send(2, true);
    assert.deepEqual(p.submitted, [1, 2]);
    let closed = false;
    old.output({ close() { closed = true; } } as VideoFrame);
    assert.ok(closed);
    assert.deepEqual(p.painted, []);
    assert.equal(p.requests(), 0);
});

test("dripping stale deltas are skipped without penalizing idle capture or clock offsets", (t) => {
    const p = playback(t);
    p.send(1, true, 900000000);
    p.output(1);
    p.advance(1500);
    p.send(2, false, 901500000);
    p.output(2);
    p.advance(650);
    p.send(3, false, 901530000);
    assert.equal(p.requests(), 1);
    assert.deepEqual(p.submitted, [1, 2]);
    p.send(4, false, 901560000);
    p.send(5, true, 901590000);
    p.advance(35);
    p.send(6, false, 901620000);
    p.output(6);
    p.advance(1000);
    p.send(7, false, 0);
    p.output(7);
    p.advance(1200);
    p.send(8, false, 5000);
    assert.deepEqual(p.submitted, [1, 2, 5, 6, 7, 8]);
});

test("ending A/V sync does not force a blocked queue through the decoder", (t) => {
    const p = playback(t);
    p.send(1, true);
    p.decoders[0].decodeQueueSize = 8;
    p.delay(400);
    p.send(2);
    p.send(3);
    p.player.flush();
    assert.deepEqual(p.submitted, [1]);
    p.decoders[0].decodeQueueSize = 0;
    p.decoders[0].ondequeue?.();
    assert.deepEqual(p.submitted, [1, 2, 3]);
    assert.equal(p.requests(), 0);
});

test("one recovery request per burst and one idle retry, cancelled by a keyframe or reset", (t) => {
    const p = playback(t);
    p.send(1, true, 10000000);
    p.output(1);
    p.advance(750);
    for (let i = 2; i <= 32; i++) p.send(i, false, 10000000 + i * 16666);
    assert.equal(p.requests(), 1);
    p.advance(1300);
    assert.equal(p.requests(), 2);
    p.advance(2500);
    assert.equal(p.requests(), 2);
    p.send(33, true, 11000000);
    p.advance(750);
    p.send(34, false, 11020000);
    p.send(35, true);
    p.advance(1300);
    assert.equal(p.requests(), 3);
    p.player.reset();
    p.advance(5000);
    assert.equal(p.requests(), 3);
});

test("decoder acceptance without output is bounded, even at decodeQueueSize zero", (t) => {
    const p = playback(t);
    for (let i = 1; i <= 40; i++) p.send(i, i === 1);
    assert.equal(p.submitted.length, 32);
    p.output(32);
    assert.equal(p.submitted.length, 40);
    assert.equal(p.requests(), 0);
});

test("frequent refresh frames cannot postpone the first A/V deadline indefinitely", (t) => {
    const p = playback(t);
    p.delay(400);
    for (let i = 0; i < 4; i++) {
        p.send(i, true);
        p.advance(100);
    }
    assert.deepEqual(p.submitted, [3]);
    assert.equal(p.requests(), 0);
});
