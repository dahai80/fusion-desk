import { expect, test, type Page } from "@playwright/test";
import type { InputEvent, TextArea } from "@vendor/lib/api.ts";

declare global {
    interface Window {
        fixture: {
            events: InputEvent[];
            batches: InputEvent[][];
            writes: { id: number; length: number }[];
            areaRequests: number[];
            focusRequests: number[];
            immediateMatch?: boolean;
            preview?: boolean;
            s: {
                sid: number;
                mode: string;
                scaleMode: string;
                emit(): void;
                setScaleMode(mode: string, zoom?: number): void;
                shown: number[];
                onEvent(event: { type: "pasteReady"; id: number; ok: boolean }
                    | { type: "textTarget"; id: number; editable: boolean; preview?: boolean }
                    | { type: "textAreas"; id: number; areas: TextArea[] }): void;
            };
        };
    }
}

const screen = ".remote-screen";
const field = ".remote-ime";
const keybar = ".keybar";
const launcher = ".touch-ime-launch";
const hint = ".touch-keyboard";
const line = ".keybar-line";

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

async function reply(page: Page, editable: boolean, index = -1, preview?: boolean) {
    await page.evaluate(({ editable, index, preview }) => {
        const { s, events } = window.fixture;
        const probe = events.filter((e) => e.type === "probeTextTarget").at(index)!;
        s.onEvent({ type: "textTarget", id: probe.id, editable, preview });
    }, { editable, index, preview });
}

async function sendAreas(page: Page, area: Partial<TextArea> = {}, index = -1) {
    await expect.poll(() => page.evaluate(() => window.fixture.areaRequests.length)).toBeGreaterThan(0);
    await page.evaluate(({ area, index }) => {
        const { s, areaRequests } = window.fixture;
        s.onEvent({ type: "textAreas", id: areaRequests.at(index)!,
            areas: [{ display: 0, left: .3, top: .35, right: .7, bottom: .65, ...area }] });
    }, { area, index });
}

async function confirmedTap(page: Page, preview: boolean) {
    await page.evaluate(plain => { Object.assign(window.fixture, { immediateMatch: true, preview: plain }); }, preview);
    await page.locator(".remote-canvas").tap();
    await expect(page.locator(field)).toBeFocused();
}

async function confirmFocus(page: Page, count: number, preview: boolean) {
    await expect.poll(() => page.evaluate(() => window.fixture.focusRequests.length)).toBeGreaterThanOrEqual(count);
    await page.evaluate(({ count, preview }) => {
        const { s, focusRequests } = window.fixture;
        s.onEvent({ type: "textTarget", id: focusRequests[count - 1], editable: true, preview });
    }, { count, preview });
}

async function compose(page: Page, text: string) {
    await page.locator(field).evaluate((el, text) => {
        el.dispatchEvent(new CompositionEvent("compositionstart"));
        el.dispatchEvent(new CompositionEvent("compositionupdate", { data: text }));
    }, text);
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
    expect(await page.evaluate(() => window.fixture.areaRequests)).toEqual([]);
});

const macFullscreen = ".mac-app-fullscreen";
const macFullscreenKeys = [
    { type: "key", code: "ControlLeft", down: true },
    { type: "key", code: "MetaLeft", down: true },
    { type: "key", code: "KeyF", down: true },
    { type: "key", code: "KeyF", down: false },
    { type: "key", code: "MetaLeft", down: false },
    { type: "key", code: "ControlLeft", down: false },
];

test("Mac app full screen sends a single balanced chord without changing the viewer", async ({ page, hasTouch }) => {
    if (hasTouch) {
        await page.setViewportSize({ width: 320, height: 640 });
        await page.evaluate(() => {
            Object.assign(window.fixture.s, { viewOnlyLocked: false });
            window.fixture.s.emit();
        });
    }
    const button = page.getByRole("button", { name: "Toggle Mac app full screen" });
    await expect(button).toBeInViewport({ ratio: 1 });
    await expect(button).toHaveText("");
    await expect(button).not.toHaveAttribute("title");
    await expect(button.locator("svg")).toBeVisible();
    const clipboard = page.getByRole("button", { name: "Clipboard", exact: true });
    const anchor = (await clipboard.boundingBox())!;
    const action = (await button.boundingBox())!;
    expect(action.y).toBeCloseTo(anchor.y, 0);
    expect(action.x).toBeGreaterThanOrEqual(anchor.x + anchor.width);
    expect(action.x - anchor.x - anchor.width).toBeLessThan(10);
    if (hasTouch) await expect(page.locator(".tb-right")).toHaveCSS("height", "44px");
    await zoomIn(page);
    for (let tap = 0; tap < 2; tap++) {
        await page.evaluate(() => { window.fixture.batches.length = 0; });
        if (hasTouch) await button.tap();
        else await button.click();
        const commands = await page.evaluate(() => window.fixture.batches.filter(
            batch => batch.some(e => e.type === "key")));
        expect(commands).toHaveLength(1);
        expect(commands[0].filter(e => e.type !== "releaseAll")).toEqual(macFullscreenKeys);
        expect(await page.evaluate(() => window.fixture.s.scaleMode)).toBe("native");
        expect(await page.evaluate(() => !!document.fullscreenElement)).toBe(false);
    }
    expect((await sent(page)).filter(e => e.type === "mouseButton" || e.type === "text")).toEqual([]);
    await expect(page.locator(keybar)).toHaveCount(0);
});

test("Mac app full screen is restricted to the live interactive Mac desktop", async ({ page }) => {
    const controls = page.locator(macFullscreen);
    await expect(controls).toBeVisible();
    for (const patch of [{ hostPlatform: "linux" }, { mode: "viewOnly" }, { mode: "application" },
        { state: "reconnecting" }, { annotating: true, annotationGeneration: 1 }, { sid: null }]) {
        await page.evaluate(patch => {
            const s = window.fixture.s;
            Object.assign(s, patch);
            s.emit();
        }, patch);
        await expect(controls, JSON.stringify(patch)).toHaveCount(0);
        await page.evaluate(() => {
            const s = window.fixture.s;
            Object.assign(s, {
                hostPlatform: "mac", mode: "desktop", state: "live", annotating: false, annotationGeneration: 0, sid: 7,
            });
            s.emit();
        });
        await expect(controls).toBeVisible();
    }
    expect((await sent(page)).filter(e => e.type === "key")).toEqual([]);
});

test.describe("touch gestures", () => {
    test.skip(({ hasTouch }) => !hasTouch, "Touchscreen only");
    test.beforeEach(async ({ page }) => {
        await expect(page.locator(field)).not.toBeFocused();
    });

    test("Mac app full screen dismisses the keyboard and cancels a pending paste", async ({ page }) => {
        await page.evaluate(() => Object.defineProperty(navigator, "clipboard", {
            configurable: true, value: { readText: async () => "pending" },
        }));
        await confirmedTap(page, true);
        await page.locator(".touch-edit-menu").getByText("Paste").tap();
        await expect.poll(() => page.evaluate(() => window.fixture.writes.length)).toBe(1);
        await page.keyboard.press("Backspace");
        await page.locator(macFullscreen).tap();
        await page.evaluate(() => {
            const { s, writes } = window.fixture;
            s.onEvent({ type: "pasteReady", id: writes[0].id, ok: true });
        });
        await expect(page.locator(field)).not.toBeFocused();
        await expect(page.locator(keybar)).toHaveCount(0);
        expect((await sent(page)).filter(e => e.type === "key")).toEqual(macFullscreenKeys);
    });

    test("the real shortcut menu opens the IME and a later canvas tap dismisses it", async ({ page }) => {
        await summonKeyboard(page);
        await expect(page.locator(field)).toBeFocused();
        await expect(page.locator(keybar)).toBeVisible();
        expect(await page.locator(keybar).getByRole("button", { name: "Del", exact: true }).count()).toBe(0);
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

    test("a cached field focuses on native release even before any point response", async ({ page }) => {
        await sendAreas(page);
        await page.locator(".remote-canvas").tap();
        await expect(page.locator(field)).toBeFocused();
        await expect(page.locator(line)).toHaveText("Input hidden");
        await reply(page, true, 0, true);
        await expect(page.locator(line)).toHaveText("Your input");
        await page.keyboard.insertText("Hello");
        await expect(page.locator(line)).toHaveText("Hello");
        expect((await sent(page)).map(e => e.type)).toEqual(["mouseMove", "mouseButton", "mouseButton", "text"]);
        await expect(page.locator(hint)).toHaveCount(0);
    });

    test("a short native tap can still use a prompt response without a second tap", async ({ page }) => {
        await page.locator(".remote-canvas").tap();
        await reply(page, true, 0, true);
        await expect(page.locator(field)).toBeFocused();
        await expect(page.locator(line)).toHaveText("Your input");
        expect((await sent(page)).filter(e => e.type === "mouseButton")).toHaveLength(2);
    });

    test("a confirmed miss overrides an earlier field rectangle", async ({ page }) => {
        await sendAreas(page);
        await page.evaluate(() => { window.fixture.immediateMatch = false; });
        await page.locator(".remote-canvas").tap();
        await expect(page.locator(field)).not.toBeFocused();
        await expect(page.locator(keybar)).toHaveCount(0);
    });

    test("clear a wrong prediction on a post-click miss without interrupting typing", async ({ page }) => {
        for (const typing of [false, true]) {
            if (typing) await expect.poll(() => page.evaluate(() => window.fixture.areaRequests.length)).toBeGreaterThan(1);
            await sendAreas(page);
            await page.locator(".remote-canvas").tap();
            await expect(page.locator(field)).toBeFocused();
            if (typing) await page.keyboard.insertText("X");
            await expect.poll(() => probes(page)).toHaveLength(typing ? 4 : 2);
            await reply(page, false);
            if (typing) {
                await expect(page.locator(field)).toBeFocused();
                await expect(page.locator(line)).toHaveText("•");
            } else await expect(page.locator(field)).not.toBeFocused();
        }
    });

    for (const reason of ["different display", "outside", "expired", "changed display", "changed session", "blur"]) {
        test(`reject a field snapshot on ${reason}`, async ({ page }) => {
            if (reason === "expired") {
                // Install the clock before issuing the first snapshot request.
                // Mixing old performance.now() values with a reset clock can
                // turn a 1300 ms advance into a much shorter interval.
                await page.clock.install();
                await page.reload();
                await expect(page.locator(screen)).toBeVisible();
            }
            await sendAreas(page, reason === "different display" ? { display: 2 } : reason === "outside" ? { right: .43 } : {});
            if (reason === "expired") await page.clock.fastForward(1300);
            if (reason === "changed display") await page.evaluate(() => { window.fixture.s.shown = [1]; });
            if (reason === "changed session") await page.evaluate(() => { window.fixture.s.sid++; });
            if (reason === "blur") await page.evaluate(() => window.dispatchEvent(new Event("blur")));
            await page.locator(".remote-canvas").tap();
            await expect(page.locator(field)).not.toBeFocused();
        });
    }

    test("Chinese preedit stays local, commits once and deletes whole emoji", async ({ page }) => {
        await confirmedTap(page, true);
        await page.keyboard.insertText("Hi");
        await compose(page, "nihao");
        await expect(page.locator(".keybar-marked")).toHaveText("nihao");
        await page.locator(field).evaluate(el => {
            el.dispatchEvent(new KeyboardEvent("keydown", { key: "Backspace", isComposing: true, bubbles: true }));
            el.dispatchEvent(new InputEvent("beforeinput", { inputType: "deleteContentBackward", isComposing: true, cancelable: true }));
        });
        expect((await sent(page)).filter(e => e.type === "text" || e.type === "key")).toEqual([{ type: "text", text: "Hi" }]);
        await page.locator(field).evaluate(el => {
            el.dispatchEvent(new CompositionEvent("compositionend", { data: "你好" }));
            el.dispatchEvent(new InputEvent("input", { data: "你好" }));
        });
        await expect(page.locator(line)).toHaveText("Hi你好");
        await page.keyboard.insertText("👩‍💻");
        await page.keyboard.press("Backspace");
        await expect(page.locator(line)).toHaveText("Hi你好");
        await page.keyboard.press("Backspace");
        await expect(page.locator(line)).toHaveText("Hi你");
        expect((await sent(page)).filter(e => e.type === "text").map(e => e.text)).toEqual(["Hi", "你好", "👩‍💻"]);
        await page.getByRole("button", { name: "Tab", exact: true }).tap();
        await page.keyboard.insertText("abc");
        await expect(page.locator(line)).toHaveText("•••");
    });

    test("protected input masks composition and direct input, even on the old inline surface", async ({ page }) => {
        await confirmedTap(page, false);
        await compose(page, "abc");
        await expect(page.locator(".keybar-marked")).toHaveText("•••");
        await expect(page.locator(field)).toHaveCSS("opacity", "0");
        await page.locator(field).evaluate(el => el.dispatchEvent(new CompositionEvent("compositionend", { data: "示例" })));
        await page.keyboard.insertText("12");
        await expect(page.locator(line)).toHaveText("••••");
        await expect(page.locator(keybar)).not.toContainText("示例");
        await page.getByRole("button", { name: "Hide keyboard" }).tap();
        await expect(page.locator(line)).toHaveCount(0);
        await page.locator(launcher).tap();
        await expect(page.locator(line)).toHaveText("Input hidden");
    });

    test("Return allows another message, Tab and stale replies cannot expose a password", async ({ page }) => {
        await confirmedTap(page, true);
        await page.keyboard.insertText("First");
        await page.keyboard.press("Enter");
        await expect(page.locator(line)).toHaveText("Input hidden");
        await confirmFocus(page, 1, true);
        await page.keyboard.insertText("Second");
        await expect(page.locator(line)).toHaveText("Second");
        await page.getByRole("button", { name: "Tab", exact: true }).tap();
        await confirmFocus(page, 2, false);
        await confirmFocus(page, 1, true);
        await page.keyboard.insertText("new");
        await expect(page.locator(line)).toHaveText("•••");
        expect((await sent(page)).filter(e => e.type === "mouseButton")).toHaveLength(2);
    });

    test("a manual keyboard starts protected and a late focus check cannot reopen it", async ({ page }) => {
        await page.locator(launcher).tap();
        await page.keyboard.insertText("abc");
        await expect(page.locator(line)).toHaveText("•••");
        await confirmFocus(page, 1, true);
        await page.keyboard.insertText("d");
        await expect(page.locator(line)).toHaveText("•••d");
        await page.keyboard.press("Enter");
        await expect.poll(() => page.evaluate(() => window.fixture.focusRequests.length)).toBe(2);
        await page.getByRole("button", { name: "Hide keyboard" }).tap();
        await confirmFocus(page, 2, true);
        await expect(page.locator(field)).not.toBeFocused();
        await expect(page.locator(line)).toHaveCount(0);
    });

    test("a drag across a prefetched field still belongs to the single-finger gesture", async ({ page }) => {
        await sendAreas(page, { left: 0, top: 0, right: 1, bottom: 1 });
        await pointer(page, "pointerdown");
        await expect(page.locator(".touch-marker.hold")).toBeVisible();
        await pointer(page, "pointermove", 230);
        await pointer(page, "pointerup", 250);
        await reply(page, true, 0, true);
        await expect(page.locator(field)).not.toBeFocused();
        expect((await sent(page)).filter(e => e.type === "mouseButton").map(e => e.down)).toEqual([true, false]);
    });

    test("preview follows the caret on a narrow phone and clears on blur", async ({ page }) => {
        await page.setViewportSize({ width: 320, height: 640 });
        await confirmedTap(page, true);
        await page.keyboard.insertText("输入".repeat(80));
        await expect(page.locator(".keybar-caret")).toBeInViewport();
        await expect(page.locator(".keybar-preview")).toBeInViewport({ ratio: 1 });
        await expect(page.locator(".keybar-line")).toHaveText("输入".repeat(48));
        expect(await page.locator(line).evaluate(el => el.scrollLeft)).toBeGreaterThan(0);
        await page.evaluate(() => window.dispatchEvent(new Event("blur")));
        await expect(page.locator(line)).toHaveCount(0);
        await page.evaluate(() => window.dispatchEvent(new Event("focus")));
        await expect(page.locator(line)).toHaveText("Input hidden");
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

    test("ignore stale replies and never auto-focus after synthetic input", async ({ page }) => {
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
        await page.locator(".remote-canvas").tap();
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

    test("a stationary hold can select a word and copy without a third click", async ({ page }) => {
        await pointer(page, "pointerdown");
        await expect(page.locator(".touch-marker.hold")).toBeVisible();
        await pointer(page, "pointerup");
        await page.locator(".touch-edit-menu").getByText("Select word").tap();
        await page.locator(".touch-edit-menu").getByText("Copy").tap();
        await expect(page.locator(".touch-edit-menu")).toHaveCount(0);
        const events = await sent(page);
        expect(events.filter(e => e.type === "mouseButton").map(e => e.down)).toEqual([true, false, true, false]);
        expect(events.filter(e => e.type === "key").map(e => e.code)).toEqual(["MetaLeft", "KeyC", "KeyC", "MetaLeft"]);
    });

    test("a confirmed field allows explicit word selection at the caret", async ({ page }) => {
        await confirmedTap(page, true);
        await page.locator(".touch-edit-menu").getByText("Select word").tap();
        const events = await sent(page);
        const positions = events.filter(e => e.type === "mouseMove");
        expect(positions).toHaveLength(3);
        expect(positions[2].x).toBeCloseTo(positions[0].x, 3);
        expect(positions[2].y).toBeCloseTo(positions[0].y, 3);
        await expect(page.locator(".touch-edit-menu").getByText("Copy")).toBeVisible();
        await page.keyboard.press("Backspace");
        await expect(page.locator(".touch-edit-menu")).toHaveCount(0);
    });

    test("text over the UTF-8 clipboard limit is rejected without sending a paste", async ({ page }) => {
        await page.evaluate(() => Object.defineProperty(navigator, "clipboard", {
            configurable: true, value: { readText: async () => "字".repeat(350000) },
        }));
        await confirmedTap(page, true);
        await page.locator(".touch-edit-menu").getByText("Paste").tap();
        await expect(page.locator(".touch-edit-error")).toContainText("1 MiB");
        expect(await page.evaluate(() => window.fixture.writes)).toHaveLength(0);
        expect((await sent(page)).filter(e => e.type === "key")).toHaveLength(0);
    });

    for (const outcome of ["ready", "failed", "other target"] as const) {
        test("a large touch paste orders soft-keyboard deletes on " + outcome, async ({ page }) => {
            await page.evaluate(() => Object.defineProperty(navigator, "clipboard", {
                configurable: true, value: { readText: async () => "远程输入👋".repeat(30000) },
            }));
            await confirmedTap(page, true);
            await page.locator(".touch-edit-menu").getByText("Paste").tap();
            await expect.poll(() => page.evaluate(() => window.fixture.writes.length)).toBe(1);
            const write = await page.evaluate(() => window.fixture.writes[0]);
            expect(write.length).toBe(180000);
            await expect(page.locator(field)).toBeFocused();
            await page.locator(field).evaluate(el => {
                const field = el as HTMLTextAreaElement;
                for (let i = 0; i < 3; i++) {
                    field.dispatchEvent(new InputEvent("beforeinput", {
                        inputType: "deleteContentBackward", cancelable: false, bubbles: true,
                    }));
                    field.value = "";
                    field.dispatchEvent(new InputEvent("input", { inputType: "deleteContentBackward", bubbles: true }));
                    if (field.value.length !== 1 || field.selectionStart !== 1) throw Error("Missing guard");
                }
            });
            if (outcome === "other target") await page.locator(".remote-canvas").tap();
            await page.evaluate(id => window.fixture.s.onEvent({ type: "pasteReady", id: id + 1, ok: true }), write.id);
            expect((await sent(page)).filter(e => e.type === "key")).toHaveLength(0);
            await page.evaluate(({ id, ok }) => window.fixture.s.onEvent({ type: "pasteReady", id, ok }),
                { id: write.id, ok: outcome !== "failed" });
            const keys = (await sent(page)).filter(e => e.type === "key");
            if (outcome === "ready") {
                expect(keys.map(e => e.code)).toEqual(["MetaLeft", "KeyV", "KeyV", "MetaLeft", ...Array(6).fill("Backspace")]);
                expect(keys.map(e => e.down)).toEqual([true, true, false, false, true, false, true, false, true, false]);
            } else {
                expect(keys).toEqual([]);
                if (outcome === "failed") await expect(page.locator(".touch-edit-error")).toBeVisible();
            }
        });
    }

    test("an Android keyboard sending keydown and a non-cancelable input deletes once", async ({ page }) => {
        await confirmedTap(page, false);
        await page.locator(field).evaluate(el => {
            el.dispatchEvent(new KeyboardEvent("keydown", { key: "Backspace", bubbles: true, cancelable: true }));
            el.dispatchEvent(new InputEvent("beforeinput", { inputType: "deleteContentBackward", bubbles: true }));
            el.dispatchEvent(new InputEvent("input", { inputType: "deleteContentBackward", bubbles: true }));
            el.dispatchEvent(new InputEvent("input", { inputType: "deleteContentForward", bubbles: true }));
        });
        const keys = (await sent(page)).filter(e => e.type === "key");
        expect(keys.map(e => e.code)).toEqual(["Backspace", "Backspace", "Delete", "Delete"]);
        expect(keys.map(e => e.down)).toEqual([true, false, true, false]);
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
        await expect(page.locator(".touch-edit-menu").getByText("Paste")).toBeVisible();
        await page.locator(".touch-edit-menu").getByText("Copy").tap();
        const afterCopy = await sent(page);
        expect(afterCopy.filter(e => e.type === "mouseButton")).toHaveLength(2);
        expect(afterCopy.filter(e => e.type === "key").map(e => e.code)).toEqual(["MetaLeft", "KeyC", "KeyC", "MetaLeft"]);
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
