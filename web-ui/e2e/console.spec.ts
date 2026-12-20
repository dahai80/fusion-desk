import { expect, test } from "@playwright/test";

// Focused-shell smoke checks against the dev server. Real-device
// acceptance (Android/Windows Chrome against a live host) is separate
// and cannot be replaced by this emulation.

test("page is branded fusion-desk", async ({ page }) => {
    await page.goto("/");
    await expect(page).toHaveTitle(/fusion-desk/i);
    // User-visible surface, not dev-server asset URLs.
    const visible = await page.evaluate(() => document.body.innerText);
    expect(visible.toLowerCase()).not.toContain("airhand");
});

test("the console shell renders the home surface", async ({ page }) => {
    await page.goto("/");
    await expect(page.locator("#root > *")).toHaveCount(1);
    // Either the full console (browser supports WebCodecs) or the
    // unsupported notice must be visible, never a blank page.
    await expect(page.locator("body")).not.toHaveText("");
});
