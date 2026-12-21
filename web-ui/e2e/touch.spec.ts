import { expect, test, type Page } from "@playwright/test";
import type { InputEvent } from "@vendor/lib/api.ts";

declare global {
    interface Window {
        fixture: {
            events: InputEvent[];
            immediateMatch?: boolean;
            s: {
                sid: number;
                mode: string;
                setScaleMode(mode: string, zoom?: number): void;
                onEvent(event: { type: "textTarget"; id: number; editable: boolean }): void;
            };
        };
    }
}

const screen = ".remote-screen";
const field = ".remote-ime";
const keybar = ".keybar";
const launcher = ".touch-ime-launch";
const hint = ".touch-keyboard";

async function summonKeyboard(page: Page) {
    await page.getByRole("button", { name: "Send shortcut", exact: true }).tap();
    await page.locator(".dd-item").filter({ hasText: "Show keyboard" }).tap();
}

async function pointer(page: Page, type: string, x = 160, y = 365, id = 1) {
    await page.locator(screen).dispatchEvent(type, {
        pointerId: id, pointerType: "touch", clientX: x, clientY: y,
        buttons: type === "pointerup" ? 0 : 1, bubbles: true, cancelable: true,
    });
}

async function reply(page: Page, editable: boolean, index = -1) {
    await page.evaluate(({ editable, index }) => {
        const { s, events } = window.fixture;
        const probe = events.filter((e) => e.type === "probeTextTarget").at(index)!;
        s.onEvent({ type: "textTarget", id: probe.id, editable });
    }, { editable, index });
}

const sent = (page: Page) => page.evaluate(() => window.fixture.events.filter(e => e.type !== "probeTextTarget"));
const probes = (page: Page) => page.evaluate(() => window.fixture.events.filter(e => e.type === "probeTextTarget"));
const zoomIn = (page: Page) => page.evaluate(() => window.fixture.s.setScaleMode("native", 2));

test.beforeEach(async ({ page }) => {
    page.on("pageerror", error => { throw error; });
    await page.goto("/e2e/touch.html");
    await expect(page.locator(screen)).toBeVisible();
});

test("hardware keys still work without a touch keyboard", async ({ page }) => {
    await expect(page.locator(keybar)).toHaveCount(0);
    await page.keyboard.press("ArrowRight");
    expect((await sent(page)).filter(e => e.type === "key")).toEqual([
        { type: "key", code: "ArrowRight", down: true },
        { type: "key", code: "ArrowRight", down: false },
    ]);
});

test("a desktop mouse keeps the existing shortcut menu", async ({ page, hasTouch }) => {
    test.skip(!!hasTouch);
    await expect(page.locator(launcher)).toHaveCount(0);
    await expect(page.getByRole("button", { name: "Send shortcut", exact: true })).toBeVisible();
});

test.describe("touch gestures", () => {
    test.skip(({ hasTouch }) => !hasTouch, "Touchscreen only");
    test.beforeEach(async ({ page }) => {
        await expect(page.locator(field)).not.toBeFocused();
    });

    test("the real shortcut menu opens the IME and a later canvas tap dismisses it", async ({ page }) => {
        await summonKeyboard(page);
        await expect(page.locator(field)).toBeFocused();
        await expect(page.locator(keybar)).toBeVisible();
        await page.locator(".remote-canvas").tap();
        await expect(page.locator(field)).not.toBeFocused();
        await expect(page.locator(keybar)).toHaveCount(0);
    });

    test("a real browser tap clicks once without focusing the IME", async ({ page }) => {
        await page.locator(".remote-canvas").tap();
        await expect(page.locator(field)).not.toBeFocused();
        await expect(page.locator(keybar)).toHaveCount(0);
        expect((await sent(page)).map(e => e.type)).toEqual(["mouseMove", "mouseButton", "mouseButton"]);
    });

    test("an immediate match keeps focus through the complete native tap", async ({ page }) => {
        await page.evaluate(() => { window.fixture.immediateMatch = true; });
        await page.locator(".remote-canvas").tap();
        await expect(page.locator(field)).toBeFocused();
        await expect(page.locator(keybar)).toBeVisible();
        await expect(page.locator(hint)).toHaveCount(0);
        expect(await probes(page)).toHaveLength(1);
        expect((await sent(page)).map(e => e.type)).toEqual(["mouseMove", "mouseButton", "mouseButton"]);
    });

    test("only a matching editable hit opens the keyboard, on release", async ({ page }) => {
        await pointer(page, "pointerdown");
        await reply(page, false);
        await pointer(page, "pointerup");
        await expect(page.locator(field)).not.toBeFocused();
        await pointer(page, "pointerdown");
        await reply(page, true);
        await expect(page.locator(field)).not.toBeFocused();
        await pointer(page, "pointerup");
        await expect(page.locator(field)).toBeFocused();
        await expect(page.locator(keybar)).toBeVisible();
        await page.getByRole("button", { name: "⇧Tab" }).tap();
        await expect(page.locator(field)).toBeFocused();
        expect((await sent(page)).filter(e => e.type === "key").map(e => e.code))
            .toEqual(["ShiftLeft", "Tab", "Tab", "ShiftLeft"]);
        await page.getByRole("button", { name: "Hide keyboard" }).tap();
        await expect(page.locator(field)).not.toBeFocused();
        await summonKeyboard(page);
        await expect(page.locator(field)).toBeFocused();
    });

    test("ignore stale replies, require a fresh gesture for a late answer", async ({ page }) => {
        await pointer(page, "pointerdown");
        await pointer(page, "pointerup");
        await pointer(page, "pointerdown");
        await reply(page, true, 0);
        await pointer(page, "pointerup");
        await expect(page.locator(field)).not.toBeFocused();
        await reply(page, true);
        const button = page.locator(hint);
        await expect(button.locator("svg")).toBeVisible();
        expect((await button.boundingBox())!.width).toBeGreaterThanOrEqual(44);
        await button.tap();
        await expect(page.locator(field)).toBeFocused();
        expect((await sent(page)).filter(e => e.type === "mouseButton")).toHaveLength(4);
    });

    test("an editor that becomes writable on click is checked once more without another click", async ({ page }) => {
        await pointer(page, "pointerdown");
        await reply(page, false);
        await pointer(page, "pointerup");
        await expect.poll(() => probes(page)).toHaveLength(2);
        const [before, after] = await probes(page);
        expect(after).toEqual({ ...before, id: expect.any(Number) });
        expect(after.id).not.toBe(before.id);
        await reply(page, true);
        await expect(page.locator(hint)).toBeVisible();
        await expect(page.locator(field)).not.toBeFocused();
        await page.locator(hint).tap();
        await expect(page.locator(field)).toBeFocused();
        expect((await sent(page)).map(e => e.type)).toEqual(["mouseMove", "mouseButton", "mouseButton"]);
    });

    test("a missing response still leaves a one-tap keyboard on the toolbar", async ({ page }) => {
        await page.setViewportSize({ width: 320, height: 640 });
        await page.locator(".remote-canvas").tap();
        await expect.poll(() => probes(page)).toHaveLength(2);
        await expect(page.locator(field)).not.toBeFocused();
        await expect(page.locator(hint)).toHaveCount(0);
        const button = page.locator(launcher);
        await expect(button).toBeInViewport({ ratio: 1 });
        await expect(button).toHaveAccessibleName("Show keyboard");
        const box = (await button.boundingBox())!;
        expect(Math.min(box.width, box.height)).toBeGreaterThanOrEqual(44);
        const disconnect = (await page.locator(".toolbar .danger").boundingBox())!;
        expect(Math.abs(disconnect.y + disconnect.height / 2 - box.y - box.height / 2)).toBeLessThan(2);
        await button.tap();
        await expect(page.locator(field)).toBeFocused();
        await reply(page, true);
        await expect(page.locator(hint)).toHaveCount(0);
        await page.keyboard.insertText("hello");
        expect((await sent(page)).filter(e => e.type === "text")).toEqual([{ type: "text", text: "hello" }]);
        expect((await sent(page)).filter(e => e.type === "mouseButton")).toHaveLength(2);
    });

    test("an explicit request can refocus an IME left focused with the keyboard dismissed", async ({ page }) => {
        await page.locator(launcher).tap();
        await expect(page.locator(field)).toBeFocused();
        const refocused = await page.evaluate(() => {
            const input = document.querySelector(".remote-ime")!;
            let focused = false;
            input.addEventListener("focus", () => { focused = true; }, { once: true });
            document.querySelector<HTMLButtonElement>(".touch-ime-launch")!.click();
            return focused && document.activeElement === input;
        });
        expect(refocused).toBe(true);
    });

    test("a slow match gives a hint without stealing focus, and expired results are dropped", async ({ page }) => {
        await page.clock.install();
        await pointer(page, "pointerdown");
        await pointer(page, "pointerup");
        await page.clock.fastForward(800);
        await reply(page, true, 0);
        await expect(page.locator(hint)).toBeVisible();
        await expect(page.locator(field)).not.toBeFocused();
        await pointer(page, "pointerdown");
        await pointer(page, "pointerup");
        await page.clock.fastForward(2300);
        await reply(page, true);
        await expect(page.locator(hint)).toHaveCount(0);
        await expect(page.locator(field)).not.toBeFocused();
    });

    test("a post-click miss supersedes an old match and never replays a tap", async ({ page }) => {
        await page.locator(".remote-canvas").tap();
        await expect.poll(() => probes(page)).toHaveLength(2);
        await reply(page, false);
        await reply(page, true, 0);
        await expect(page.locator(hint)).toHaveCount(0);
        await expect(page.locator(field)).not.toBeFocused();
        expect((await sent(page)).filter(e => e.type === "mouseButton")).toHaveLength(2);
    });

    test("a mode change or a shifted canvas invalidates the delayed check", async ({ page }) => {
        await page.clock.install();
        await pointer(page, "pointerdown");
        await pointer(page, "pointerup");
        await zoomIn(page);
        await page.clock.fastForward(300);
        await reply(page, true);
        await expect(page.locator(hint)).toHaveCount(0);
        expect(await probes(page)).toHaveLength(1);
        await pointer(page, "pointerdown", 200);
        await pointer(page, "pointerup", 200);
        await page.evaluate(() => { window.fixture.s.mode = "viewOnly"; });
        await page.clock.fastForward(300);
        expect(await probes(page)).toHaveLength(2);
        await expect(page.locator(field)).not.toBeFocused();
    });

    test("one-finger pan stays local even when the hit was editable", async ({ page }) => {
        await zoomIn(page);
        const host = page.locator(".canvas-host");
        const before = await host.evaluate(el => el.scrollLeft);
        await pointer(page, "pointerdown");
        await reply(page, true);
        await pointer(page, "pointermove", 100);
        await pointer(page, "pointerup", 100);
        expect(await host.evaluate(el => el.scrollLeft)).toBeGreaterThan(before + 50);
        expect(await sent(page)).toEqual([]);
        await expect(page.locator(field)).not.toBeFocused();
    });

    test("a long press without motion cannot click or summon the keyboard", async ({ page }) => {
        await pointer(page, "pointerdown");
        await reply(page, true);
        await expect(page.locator(".touch-marker.hold")).toBeVisible();
        await pointer(page, "pointerup");
        await expect(page.locator(".touch-marker")).toHaveCount(0);
        await expect(page.locator(field)).not.toBeFocused();
        expect(await sent(page)).toEqual([]);
    });

    test("a delayed answer after panning or cancellation is ignored", async ({ page }) => {
        await zoomIn(page);
        await pointer(page, "pointerdown");
        await pointer(page, "pointermove", 120);
        await pointer(page, "pointerup", 120);
        await reply(page, true);
        await expect(page.locator(".touch-keyboard")).toHaveCount(0);
        await pointer(page, "pointerdown");
        await pointer(page, "pointercancel");
        await reply(page, true);
        await expect(page.locator(".touch-keyboard")).toHaveCount(0);
        await expect(page.locator(field)).not.toBeFocused();
        expect(await sent(page)).toEqual([]);
    });

    test("holding then moving drags from the original point and releases once", async ({ page }) => {
        await zoomIn(page);
        await pointer(page, "pointerdown");
        await expect(page.locator(".touch-marker.hold")).toBeVisible();
        await pointer(page, "pointermove", 210);
        await pointer(page, "pointerup", 245);
        const events = await sent(page);
        expect(events.filter(e => e.type === "mouseButton")).toEqual([
            { type: "mouseButton", button: "left", down: true },
            { type: "mouseButton", button: "left", down: false },
        ]);
        const moves = events.filter(e => e.type === "mouseMove");
        expect(moves[0].x).toBeLessThan(moves.at(-1)!.x);
        await expect(page.locator(field)).not.toBeFocused();
    });

    for (const reason of ["pointercancel", "lostpointercapture", "blur", "second finger"]) {
        test(`drag interruption releases the button on ${reason}`, async ({ page }) => {
            await pointer(page, "pointerdown");
            await expect(page.locator(".touch-marker.hold")).toBeVisible();
            await pointer(page, "pointermove", 220);
            if (reason === "blur") await page.evaluate(() => window.dispatchEvent(new Event("blur")));
            else if (reason === "second finger") await pointer(page, "pointerdown", 240, 350, 2);
            else await pointer(page, reason);
            await pointer(page, "pointerup");
            expect((await sent(page)).at(-1)?.type).toBe("releaseAll");
            await expect(page.locator(field)).not.toBeFocused();
        });
    }

    test("pinch, remaining finger and toolbar never generate remote clicks", async ({ page }) => {
        const canvas = page.locator(".remote-canvas");
        const before = await canvas.boundingBox();
        await pointer(page, "pointerdown");
        await pointer(page, "pointerdown", 220, 365, 2);
        await pointer(page, "pointermove", 295, 365, 2);
        await pointer(page, "pointerup", 295, 365, 2);
        await pointer(page, "pointermove", 95);
        await pointer(page, "pointerup", 95);
        expect((await canvas.boundingBox())!.width).toBeGreaterThan(before!.width);
        expect(await sent(page)).toEqual([]);
        await summonKeyboard(page);
        await expect(page.locator(field)).toBeFocused();
        // Moving focus to the toolbar may release held physical keys.
        expect((await sent(page)).filter(e => e.type !== "releaseAll")).toEqual([]);
    });
});

test("view-only and a changed session cannot inherit a pending tap", async ({ page, hasTouch }) => {
    test.skip(!hasTouch);
    await pointer(page, "pointerdown");
    await page.evaluate(() => {
        const { s } = window.fixture;
        s.sid++;
        s.mode = "viewOnly";
    });
    await reply(page, true);
    await pointer(page, "pointerup");
    await pointer(page, "pointerdown");
    await pointer(page, "pointerup");
    expect(await sent(page)).toEqual([]);
    expect(await page.evaluate(() => window.fixture.events)).toHaveLength(1);
    await expect(page.locator(field)).not.toBeFocused();
});

test("native touch input keeps a drag captured outside the screen", async ({ page, browserName, hasTouch }) => {
    test.skip(browserName !== "chromium" || !hasTouch);
    const cdp = await page.context().newCDPSession(page);
    const bounds = (await page.locator(".remote-canvas").boundingBox())!;
    const x = Math.round(bounds.x + bounds.width / 2);
    const y = Math.round(bounds.y + bounds.height / 2);
    await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x, y }] });
    await expect(page.locator(".touch-marker.hold")).toBeVisible();
    await cdp.send("Input.dispatchTouchEvent", { type: "touchMove", touchPoints: [{ x: x + 40, y }] });
    await cdp.send("Input.dispatchTouchEvent", { type: "touchMove", touchPoints: [{ x, y: 12 }] });
    await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
    await expect.poll(async () => (await sent(page)).filter(e => e.type === "mouseButton").map(e => e.down))
        .toEqual([true, false]);
    await expect(page.locator(field)).not.toBeFocused();
});

test("mouse drags retain their normal path", async ({ page, hasTouch }) => {
    test.skip(!!hasTouch);
    await page.mouse.move(260, 260);
    await page.mouse.down();
    await page.mouse.move(300, 310);
    await page.mouse.up();
    expect((await sent(page)).filter(e => e.type === "mouseButton").map(e => e.down)).toEqual([true, false]);
    await expect(page.locator(keybar)).toHaveCount(0);
});
