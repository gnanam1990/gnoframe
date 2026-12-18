// Takes the README and PR screenshots of the playground into docs/ui/after/.
// Run `go run ./cmd/playground` first, then `pnpm shots`.
import { chromium } from "@playwright/test";
import { fileURLToPath, pathToFileURL } from "node:url";
import path from "node:path";

const here = path.dirname(fileURLToPath(import.meta.url));
const page = pathToFileURL(path.join(here, "..", "docs", "playground", "index.html")).href;
const out = path.join(here, "..", "docs", "ui", "after");

async function midStream(p, steps) {
  await p.getByRole("button", { name: "Reset" }).click();
  for (let i = 0; i < steps; i++) await p.getByRole("button", { name: "Step" }).click();
}

const browser = await chromium.launch();
for (const [name, viewport] of [["desktop", { width: 1280, height: 800 }], ["mobile", { width: 375, height: 812 }]]) {
  for (const scheme of ["light", "dark"]) {
    const p = await browser.newPage({ viewport, colorScheme: scheme });
    await p.goto(page);
    const suffix = scheme === "dark" ? "-dark" : "";
    const shot = (file, opts = {}) => p.screenshot({ path: path.join(out, file), type: "jpeg", quality: 82, animations: "disabled", ...opts });
    if (scheme === "dark") {
      await shot(`${name}${suffix}.jpg`);
      await p.close();
      continue;
    }
    await shot(`${name}.jpg`);
    await shot(`${name}-full.jpg`, { fullPage: true, quality: 70 });
    await midStream(p, 6);
    await p.getByRole("tab", { name: "Preview" }).click();
    await p.locator("#controls").scrollIntoViewIfNeeded();
    await p.evaluate(() => window.scrollTo(0, document.getElementById("controls").getBoundingClientRect().top + window.scrollY - 16));
    await shot(`${name}-streaming.jpg`);
    await p.getByRole("button", { name: /^#0014 Append, / }).click();
    await p.evaluate(() => window.scrollTo(0, document.getElementById("controls").getBoundingClientRect().top + window.scrollY - 16));
    await shot(`${name}-finished.jpg`);
    await p.close();
  }
}
// The README hero: the top of the desktop page, hero to panes.
const p = await browser.newPage({ viewport: { width: 1280, height: 1200 } });
await p.goto(page);
await midStream(p, 9);
await p.getByRole("tab", { name: "Preview" }).click();
await p.screenshot({ path: path.join(out, "hero.jpg"), type: "jpeg", quality: 82, animations: "disabled" });
await browser.close();
