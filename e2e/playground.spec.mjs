import { test, expect } from "@playwright/test";
import AxeBuilder from "@axe-core/playwright";
import { fileURLToPath, pathToFileURL } from "node:url";
import path from "node:path";

const here = path.dirname(fileURLToPath(import.meta.url));
const PAGE = pathToFileURL(path.join(here, "..", "docs", "playground", "index.html")).href;

async function expectNoSidewaysScroll(page) {
  const width = page.viewportSize().width;
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);
}

test.beforeEach(async ({ page }) => {
  const errors = [];
  page.on("pageerror", (e) => errors.push(String(e)));
  page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
  await page.goto(PAGE);
  page.errors = errors;
});

test.afterEach(async ({ page }) => {
  expect(page.errors, "console or page errors").toEqual([]);
});

test("the page states the problem, the score and the mode in text", async ({ page }) => {
  await expect(page.getByRole("heading", { level: 1 })).toContainText("draws OpenUI Lang after every Append");
  await expect(page.locator(".mode .badge")).toHaveText("Replay");
  await expect(page.getByRole("list", { name: "Conformance and coverage" })).toContainText("59/59");
  await expect(page.getByRole("list", { name: "Conformance and coverage" })).toContainText("12/12");
});

test("no sideways scroll, finished and mid-stream", async ({ page }) => {
  await expectNoSidewaysScroll(page);
  await page.getByRole("tab", { name: "Preview" }).click();
  await expectNoSidewaysScroll(page);
  await page.getByRole("button", { name: "Reset" }).click();
  for (let i = 0; i < 5; i++) await page.getByRole("button", { name: "Step" }).click();
  await expectNoSidewaysScroll(page);
});

test("stat cards have equal heights", async ({ page }) => {
  const heights = await page.locator(".stat").evaluateAll((els) => els.map((e) => e.getBoundingClientRect().height));
  expect(heights.length).toBe(3);
  const rows = new Map();
  const tops = await page.locator(".stat").evaluateAll((els) => els.map((e) => Math.round(e.getBoundingClientRect().top)));
  tops.forEach((t, i) => rows.set(t, [...(rows.get(t) || []), heights[i]]));
  for (const hs of rows.values()) expect(Math.max(...hs) - Math.min(...hs)).toBeLessThanOrEqual(1);
});

test("the coverage table has a caption, header scopes and a row per component", async ({ page }) => {
  const table = page.getByRole("table");
  await expect(table.locator("caption")).toContainText("Every component in Gnoframe's library");
  await expect(table.locator('thead th[scope="col"]')).toHaveCount(4);
  await expect(table.locator('tbody th[scope="row"]')).toHaveCount(16);
  await expect(table.getByText("Limited").first()).toBeVisible();
});

test("step, play, pause and reset drive the stream", async ({ page }) => {
  const progress = page.locator("#progress");
  await expect(progress).toContainText("Chunk 14 of 14");
  await expect(page.getByRole("button", { name: "Step" })).toBeDisabled();

  await page.getByRole("button", { name: "Reset" }).click();
  await expect(progress).toContainText("Chunk 1 of 14");
  await expect(progress).toContainText("streaming");
  await expect(page.locator("#markdown")).toContainText("Streaming: 1 chunk(s)");
  await expect(page.locator("#source mark")).toHaveText(/^root = Stack/);
  await expect(page.locator("#ticker-height")).toHaveText("#0001");

  await page.getByRole("button", { name: "Step" }).click();
  await expect(progress).toContainText("Chunk 2 of 14");
  await expect(page.locator("#source mark")).toHaveText(/^intro = Card/);

  await page.getByRole("button", { name: "Play" }).click();
  await expect(page.getByRole("button", { name: "Pause" })).toBeVisible();
  await expect(progress).toContainText("Chunk 3 of 14", { timeout: 3000 });
  await page.getByRole("button", { name: "Pause" }).click();
  const paused = await progress.textContent();
  await page.waitForTimeout(1000);
  await expect(progress).toHaveText(paused);

  await page.getByRole("button", { name: /^#0014 Append, / }).click();
  await expect(progress).toContainText("Chunk 14 of 14");
  await expect(page.locator("#markdown")).not.toContainText("Streaming:");
});

test("focus stays put when the stream redraws", async ({ page }) => {
  await page.getByRole("button", { name: "Reset" }).click();
  const second = page.getByRole("button", { name: /^#0002 Append, / });
  await second.click();
  await expect(second).toBeFocused();
  await expect(second).toHaveAttribute("aria-current", "step");
  await page.getByRole("button", { name: /^#0013 Append, / }).click();
  const step = page.getByRole("button", { name: "Step" });
  await step.focus();
  await page.keyboard.press("Enter");
  await expect(step).toBeDisabled();
  await expect(page.getByRole("button", { name: "Replay" })).toBeFocused();
  await expect(page.locator("#announce")).toContainText("Demo realm: Chunk 14 of 14");
});

test("the preview draws frames, forms and the chart tab", async ({ page }) => {
  await page.getByRole("tab", { name: "Preview" }).click();
  const preview = page.locator("#preview");
  await expect(page.getByText("approximate preview", { exact: false })).toBeVisible();
  await expect(preview.locator(".md-frame").first()).toContainText("OpenUI Lang, drawn by a Gno realm");
  await expect(preview.locator(".md-form").first()).toContainText("calls Type");
  await preview.getByRole("button", { name: "Chart" }).click();
  await expect(page.locator("#render-path")).toHaveText('Render("?tab=1")');
  await expect(preview.getByRole("img", { name: "Components by kind" })).toBeVisible();
});

test("tabs follow the keyboard pattern", async ({ page }) => {
  await page.getByRole("tab", { name: "gno.land Markdown" }).focus();
  await page.keyboard.press("ArrowRight");
  await expect(page.getByRole("tab", { name: "Preview" })).toBeFocused();
  await expect(page.getByRole("tab", { name: "Preview" })).toHaveAttribute("aria-selected", "true");
  await expect(page.locator("#panel-md")).toBeHidden();
});

test("the other programs stream too", async ({ page }) => {
  await page.getByLabel("Program").selectOption({ label: "Spec streaming example" });
  await expect(page.locator("#progress")).toContainText("Chunk 4 of 4");
  await page.getByLabel("Program").selectOption({ label: "Component tour" });
  await expect(page.locator("#markdown")).toContainText('<gno-select name="text" value="pro"');
});

for (const scheme of ["light", "dark"]) {
  test(`axe finds no serious or critical issue (${scheme})`, async ({ page }) => {
    test.setTimeout(90_000);
    await page.emulateMedia({ colorScheme: scheme });
    await page.getByRole("tab", { name: "Preview" }).click();
    const results = await new AxeBuilder({ page }).analyze();
    const bad = results.violations.filter((v) => v.impact === "serious" || v.impact === "critical");
    expect(bad.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`)).toEqual([]);
  });
}
