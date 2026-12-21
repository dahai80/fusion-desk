import { defineConfig, devices } from "@playwright/test";

export default defineConfig({
    testDir: "integration",
    timeout: 60_000,
    projects: [
        { name: "desktop", use: { ...devices["Desktop Chrome"], locale: "en-US" } },
        { name: "android", use: { ...devices["Pixel 7"], locale: "zh-CN", viewport: { width: 320, height: 660 } } },
        { name: "webkit", use: { ...devices["iPhone 13"], locale: "zh-CN", colorScheme: "dark" } },
    ],
    use: { ignoreHTTPSErrors: true },
});
