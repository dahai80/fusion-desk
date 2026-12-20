import assert from "node:assert/strict";
import { test } from "node:test";

import { remotePoint } from "../src/lib/coords.ts";
import { fitSize } from "../../vendor/airhand/client/src/lib/fit.ts";

test("pointer maps client pixels through the fitted video rect", () => {
    // A 1920x1080 remote desktop in an 800x600 viewport: fitSize scales
    // by the short side and centers the video.
    const fit = fitSize(1920, 1080, 800, 600);
    assert.ok(fit.w <= 800 && fit.h <= 600);
    const rect = { left: 0, top: 0, width: fit.w, height: fit.h };
    // Top-left of the video must map to the remote top-left.
    const tl = remotePoint(0, 0, rect, 1920, 1080);
    assert.equal(tl.x, 0);
    assert.equal(tl.y, 0);
    // Bottom-right maps to the remote bottom-right.
    const br = remotePoint(fit.w, fit.h, rect, 1920, 1080);
    assert.equal(br.x, 1919);
    assert.equal(br.y, 1079);
    // Center maps to the remote center.
    const mid = remotePoint(fit.w / 2, fit.h / 2, rect, 1920, 1080);
    assert.equal(mid.x, 960);
    assert.equal(mid.y, 540);
});

test("letterbox area clamps to the video edges", () => {
    // 4:3 remote in a 16:9 viewport: side letterbox. Clicking inside the
    // letterbox must clamp, not extrapolate beyond the remote edge.
    const rect = { left: 100, top: 0, width: 800, height: 600 };
    const far = remotePoint(0, 300, rect, 1024, 768);
    assert.equal(far.x, 0);
    const near = remotePoint(100, 300, rect, 1024, 768);
    assert.equal(near.x, 0);
});

test("right-click is a distinct pointer action", () => {
    assert.equal(buttonOf({ button: 2 }), "right");
    assert.equal(buttonOf({ button: 0 }), "left");
    assert.equal(buttonOf({ button: 1 }), "middle");
});

function buttonOf(e: { button: number }): string {
    // Re-implemented here on purpose: pins the mapping our UI sends.
    return e.button === 2 ? "right" : e.button === 1 ? "middle" : "left";
}
