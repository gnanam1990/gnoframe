import { defineConfig } from "@playwright/test";

// The page under test is the generated file, opened straight from disk:
// run `go run ./cmd/playground` first (CI does).
export default defineConfig({
  testDir: ".",
  fullyParallel: true,
  reporter: process.env.CI ? "list" : "line",
  projects: [
    { name: "desktop", use: { browserName: "chromium", viewport: { width: 1280, height: 800 } } },
    { name: "phone", use: { browserName: "chromium", viewport: { width: 375, height: 812 }, hasTouch: true } },
  ],
});
