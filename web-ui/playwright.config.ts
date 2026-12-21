import { defineConfig, devices } from "@playwright/test";

export default defineConfig({
    testDir: "e2e",
    projects: [
        { name: "desktop-chromium", use: { ...devices["Desktop Chrome"] } },
        { name: "android-chrome", use: { ...devices["Pixel 7"] } },
        { name: "mobile-webkit", use: { ...devices["iPhone 13"] } },
    ],
    use: {
        baseURL: "http://127.0.0.1:5199",
    },
    webServer: {
        command: "npm run dev -- --port 5199 --strictPort --host 127.0.0.1",
        port: 5199,
        reuseExistingServer: false,
        timeout: 60_000,
    },
});
