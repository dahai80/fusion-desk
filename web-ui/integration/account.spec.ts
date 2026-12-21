// Exercise the actual Rust HTTPS/WSS server, with no deployment files or relay.
import { expect, test, type Page } from "@playwright/test";
import { execFileSync, spawn } from "node:child_process";
import { createSocket } from "node:dgram";
import { once } from "node:events";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const initial = "fixture-password-for-login";
const next = "replacement-for-ui-test-only";

async function fixture() {
    const dir = mkdtempSync(join(tmpdir(), "fusion-account-"));
    const bin = resolve(process.env.WEB_BIN ?? "../target/debug/fusion-desk-web");
    const cfg = join(dir, "web.toml");
    const tcp = createServer().listen(0, "127.0.0.1");
    const udp = createSocket("udp4");
    udp.bind(0, "127.0.0.1");
    await Promise.all([once(tcp, "listening"), once(udp, "listening")]);
    const address = tcp.address();
    if (!address || typeof address === "string") throw new Error("expected TCP listener");
    tcp.close();
    const base = "https://127.0.0.1:" + address.port;
    const cert = join(dir, "cert.pem");
    const key = join(dir, "key.pem");
    execFileSync("openssl", ["req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1",
        "-keyout", key, "-out", cert, "-days", "1", "-nodes", "-subj", "/CN=localhost",
        "-addext", "subjectAltName=IP:127.0.0.1"], { stdio: "ignore" });
    writeFileSync(cfg, Object.entries({
        relay_addr: "127.0.0.1:" + udp.address().port,
        relay_fingerprint: "3c403318b23a533860f3fae73c4d14c61551cb91217cf9b1bc0afcc6b76d32ef",
        web_listen: address.address + ":" + address.port,
        username: "operator",
        password: initial,
        cert, key,
        identity: join(dir, "identity.json"),
        web_root: resolve("dist"),
    }).map(([name, value]) => name + " = " + JSON.stringify(value)).join("\n"), { mode: 0o600 });
    let service: ReturnType<typeof spawn> | undefined;
    const start = async () => {
        service = spawn(bin, ["--config", cfg], { stdio: ["ignore", "ignore", "pipe"] });
        let listening = false;
        service.stderr!.on("data", (line) => { if (line.toString().includes("listening on")) listening = true; });
        await expect.poll(() => listening, { timeout: 7_000 }).toBe(true);
    };
    const stop = async () => {
        if (service && service.exitCode === null && service.signalCode === null) {
            const closed = once(service, "exit");
            service.kill();
            await closed;
        }
    };
    return { cfg, base, start, stop, async close() {
        await stop();
        udp.close();
        rmSync(dir, { recursive: true, force: true });
    } };
}

async function signIn(page: Page, password: string, remember = true) {
    await page.locator("#username").fill("operator");
    await page.locator("#current-password").fill(password);
    await page.locator("[name=remember]").setChecked(remember);
    await page.locator("button[type=submit]").click();
}

async function settings(page: Page) {
    await page.locator(".title-actions .title-btn[aria-pressed]").click();
    await expect(page.locator(".web-account .row-title")).toHaveText("operator");
}

test("remember, change password, revoke open sockets and sign out over HTTPS", async ({ browser, page, context }, info) => {
    const server = await fixture();
    const errors: string[] = [];
    page.on("pageerror", (err) => errors.push(err.message));
    page.on("console", (message) => {
        if (message.type() === "error" && !/Failed to load resource.*(401|403)/.test(message.text())) {
            errors.push(message.location().url + " " + message.text());
        }
    });
    const screenshot = async (name: string) => {
        expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBeTruthy();
        await page.screenshot({ path: info.outputPath(name + ".png"), scale: "css" });
    };
    try {
        await server.start();
        await page.goto(server.base);
        await expect(page).toHaveURL(server.base + "/login");
        await expect(page.locator("html")).toHaveAttribute("lang", info.project.name === "desktop" ? "en" : "zh-CN");
        await expect(page.locator("[name=remember]")).toBeChecked();
        await expect(page.locator("#current-password")).toHaveAttribute("autocomplete", "current-password");
        await expect(page.locator("#username")).toHaveValue("");
        await page.locator("#username").fill("operator");
        await page.locator("#username").blur();
        await screenshot("login");
        await signIn(page, initial);
        await expect(page).toHaveURL(server.base + "/");
        const state = await context.storageState();
        const token = state.cookies.find((c) => c.name === "fusion_desk_auth");
        expect(token?.expires).toBeGreaterThan(Date.now() / 1000 + 6 * 86400);
        expect(token).toMatchObject({ httpOnly: true, secure: true, sameSite: "Strict" });
        expect(JSON.stringify(state)).not.toContain(initial);
        expect(await page.evaluate(() => document.cookie)).not.toContain("fusion_desk_auth");

        // Reopening with the saved cookie must not require another password.
        const peer = await browser.newContext({ storageState: state, ignoreHTTPSErrors: true });
        const other = await peer.newPage();
        await other.goto(server.base);
        await expect(other.locator(".title-actions")).toBeVisible();
        // A separate sign-in has its own server-side session, too.
        const independent = await browser.newContext({ ignoreHTTPSErrors: true });
        const separate = await independent.newPage();
        await separate.goto(server.base);
        await signIn(separate, initial);
        await expect(separate.locator(".title-actions")).toBeVisible();
        const socket = await other.evaluateHandle(() => new WebSocket("wss://" + location.host + "/ws"));
        await expect.poll(() => socket.evaluate((s) => s.readyState)).toBe(1);
        await settings(page);
        await page.locator(".web-account .ghost-btn").first().click();
        await screenshot("change");
        const form = page.locator(".web-account form");
        await form.locator("[name=current]").fill(initial);
        await form.locator("[name=next]").fill(next);
        await form.locator("[name=confirm]").fill(next + "x");
        await form.locator("[type=submit]").click();
        await expect(page.locator(".web-account [role=alert]")).toBeVisible();
        await form.locator("[name=confirm]").fill(next);
        await form.locator("[type=submit]").click();
        await expect(page).toHaveURL(server.base + "/login?changed");
        await expect(page.locator("[role=status]")).toBeVisible();
        await expect(page.locator("#username")).toHaveValue("operator");
        await expect(other).toHaveURL(server.base + "/login");
        expect((await peer.request.get(server.base + "/account")).status()).toBe(401);
        await expect(separate).toHaveURL(server.base + "/login");
        expect((await independent.request.get(server.base + "/account")).status()).toBe(401);
        await independent.close();
        await peer.close();
        const saved = readFileSync(server.cfg, "utf8");
        expect(saved).toContain("password_hash");
        expect(saved).not.toContain(initial);
        expect(saved).not.toContain(next);

        await server.stop();
        await server.start();
        await signIn(page, initial);
        await expect(page.locator("[role=alert]")).toBeVisible();
        await expect(page.locator("#current-password")).toHaveValue("");
        await signIn(page, next, false);
        await expect(page).toHaveURL(server.base + "/");
        const cookies = await context.cookies();
        expect(cookies.find((c) => c.name === "fusion_desk_auth")?.expires).toBe(-1);
        expect(cookies.some((c) => c.name === "fusion_desk_user")).toBe(false);
        await settings(page);
        await page.locator(".web-account .ghost-btn").last().click();
        await expect(page).toHaveURL(server.base + "/login");
        expect((await context.cookies()).some((c) => c.name.startsWith("fusion_desk_"))).toBe(false);
        expect(errors).toEqual([]);
    } finally {
        await server.close();
    }
});
