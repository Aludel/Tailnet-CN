// Run only on a disposable GitHub-hosted runner. Never open an installer.
"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const http = require("node:http");
const { once } = require("node:events");
const { createHash } = require("node:crypto");
const { chromium, webkit } = require(path.join(process.env.RUNNER_TEMP, "package"));
const engine = process.argv[2];
const live = process.argv[3] === "--live";
const root = path.resolve("build/pages");
const prefix = "/Tailnet-CN/";
const [tag] = fs.readdirSync(path.join(root, "releases"));
const release = "releases/" + tag + "/";
const names = {
  macos: "Tailnet-CN-" + tag.slice(1) + "-macOS-arm64.dmg",
  windows: "Tailnet-CN-" + tag.slice(1) + "-Windows-x64-Setup.exe",
};
const assets = new Map();
for (const file of ["index.html", "download.js", "style.css", "mark.svg", "icons-license.txt",
                    "macos-devices.png", "windows-devices.png", release + "manifest.json",
                    release + "SHA256SUMS.txt", ...Object.values(names).map(name => release + name)]) {
  assets.set(prefix + file, fs.readFileSync(path.join(root, file)));
}
const types = { ".html": "text/html; charset=utf-8", ".js": "text/javascript", ".css": "text/css",
  ".png": "image/png", ".svg": "image/svg+xml", ".json": "application/json", ".txt": "text/plain" };
const requests = [];
let mode = "normal";
let continueDownload;
const server = http.createServer(async (request, response) => {
  const url = new URL(request.url, "http://localhost");
  const file = url.pathname === prefix ? prefix + "index.html" : url.pathname;
  if (!assets.has(file)) return response.writeHead(404).end();
  requests.push(file);
  const binary = /\.(dmg|exe)$/.test(file);
  let data = assets.get(file);
  if (binary && mode === "pause") {
    mode = "normal";
    await new Promise(resolve => { continueDownload = resolve; });
  }
  if (binary && mode === "unavailable") return response.writeHead(503).end();
  if (file.endsWith("manifest.json") && mode === "missing") return response.writeHead(404).end();
  if (binary && mode === "truncated") data = data.subarray(0, -1);
  if ((binary && mode === "mismatch") || (file.endsWith("manifest.json") && mode === "stale")) {
    data = Buffer.from(data);
    data[0] ^= 1;
  }
  response.writeHead(200, {
    "Content-Type": types[path.extname(file)] || "application/octet-stream",
    "Content-Length": data.length,
    "Cache-Control": "no-store",
  });
  response.end(data);
});

// Compare deployed files with the independently staged release, including the
// exact cache keys used by the document. The browser saves the binaries below.
async function checkPublicFiles(page, origin) {
  const base = origin + prefix;
  assert.equal(page.url(), base);
  assert.ok(await page.evaluate(() => window.isSecureContext && !!window.crypto.subtle));
  const links = await page.locator("link[href], script[src], .screens img, footer a").evaluateAll(
    nodes => nodes.map(node => node.href || node.src));
  for (const href of [base, base + "?v=" + tag, ...links, base + release + "manifest.json",
                      base + release + "SHA256SUMS.txt"]) {
    const url = new URL(href);
    const file = url.pathname === prefix ? prefix + "index.html" : url.pathname;
    assert.ok(url.origin === origin && assets.has(file), "Unexpected public asset");
    const response = await page.request.get(href, { maxRedirects: 0, headers: { "Cache-Control": "no-cache" } });
    assert.equal(response.status(), 200, file);
    assert.ok((await response.body()).equals(assets.get(file)), "Stale or different public asset: " + file);
    await response.dispose();
  }
  console.log("Verified", base, tag, "with normal navigation, cache revalidation and versioned assets.");
}

async function checkPage(browser, origin) {
  const page = await browser.newPage({ acceptDownloads: true, locale: "zh-CN", reducedMotion: "reduce" });
  page.setDefaultTimeout(live ? 65000 : 12000);
  const downloads = [];
  const errors = [];
  page.on("download", download => downloads.push(download.suggestedFilename()));
  page.on("pageerror", error => errors.push(error.message));
  page.on("request", request => {
    if (!request.url().startsWith(origin + prefix) && !request.url().startsWith("blob:")) {
      errors.push("Unexpected network request outside the site");
    }
  });
  if (!live) await page.addInitScript(() => {
    window.saveAttempts = 0;
    document.addEventListener("click", event => {
      if (event.target instanceof HTMLAnchorElement && event.target.download) window.saveAttempts++;
    }, true);
    if (location.search === "?unsupported") Object.defineProperty(window.crypto, "subtle", { value: undefined });
    if (location.search === "?checking") {
      const digest = crypto.subtle.digest.bind(crypto.subtle);
      crypto.subtle.digest = async (algorithm, data) => {
        if (data.byteLength > 8192) await new Promise(resolve => { window.resumeDigest = resolve; });
        return digest(algorithm, data);
      };
    }
    if (location.search === "?save-blocked") {
      const original = URL.createObjectURL;
      URL.createObjectURL = () => {
        URL.createObjectURL = original;
        throw new Error("Simulated unavailable save API");
      };
    }
  });
  const feedback = page.locator("#feedback");
  const button = key => page.locator('[data-platform="' + key + '"]');
  const mac = button("macos");
  const win = button("windows");
  const load = async (scenario = "normal") => {
    mode = scenario;
    requests.length = 0;
    const response = await page.goto(origin + prefix + (live ? "" : "?" + scenario));
    assert.equal(response.status(), 200);
    await page.evaluate(() => document.fonts.ready);
    assert.equal(await page.locator(".version").textContent(), tag);
    assert.equal(await page.locator("details").getAttribute("open"), null);
  };
  const capture = async name => {
    if (engine === "chromium") {
      const folder = live ? "build/live" : "build/preview";
      await page.screenshot({ path: path.join(folder, name + ".png"), fullPage: true, animations: "disabled" });
    }
  };
  const layout = async () => {
    const metrics = await page.evaluate(() => {
      const doc = document.documentElement;
      const controls = Array.from(document.querySelectorAll(".platform button"));
      return {
        width: doc.scrollWidth,
        viewport: innerWidth,
        overflow: controls.some(b => b.scrollWidth > b.clientWidth),
        buttonsVisible: controls.every(b => {
          const box = b.getBoundingClientRect();
          return box.height >= 44 && box.width >= 44 && box.bottom <= innerHeight;
        }),
        screenshot: document.querySelector(".screens img:not([hidden])").naturalWidth,
      };
    });
    assert.ok(metrics.width <= metrics.viewport, "Page overflows at " + metrics.viewport);
    assert.ok(!metrics.overflow && metrics.buttonsVisible, "Download buttons do not fit at " + metrics.viewport);
    assert.ok(metrics.screenshot > 1000, "Simulated preview missing");
  };
  const position = async () => Promise.all([mac.boundingBox(), win.boundingBox(), page.locator("#install").boundingBox()]);
  const expectDownload = async (key, click) => {
    const [download] = await Promise.all([page.waitForEvent("download"), click()]);
    assert.equal(download.suggestedFilename(), names[key]);
    const saved = fs.readFileSync(await download.path());
    const original = assets.get(prefix + release + names[key]);
    assert.ok(saved.equals(original), "Saved bytes differ from the verified release");
    const hex = createHash("sha256").update(saved).digest("hex");
    const sums = assets.get(prefix + release + "SHA256SUMS.txt").toString("ascii").split(/\r?\n/);
    assert.ok(sums.includes(hex + "  " + names[key]));
    assert.match(await feedback.textContent(), /校验通过/);
    assert.equal(await button(key).innerText(), "再次保存");
    if (live) console.log("Verified public download", names[key], saved.length, "bytes, SHA-256", hex);
    await download.delete();
  };

  if (live) {
    await load();
    await checkPublicFiles(page, origin);
  }

  for (const [width, height, theme, preview] of [
    [1440, 960, "light", "macos"], [1280, 800, "dark", "windows"],
    [1024, 768, "light", "macos"], [768, 1024, "dark", "macos"],
    [390, 844, "light", "macos"], [390, 844, "dark", "windows"], [320, 740, "light", "windows"],
  ]) {
    await page.setViewportSize({ width, height });
    await page.emulateMedia({ colorScheme: theme, reducedMotion: "reduce" });
    await load();
    if (preview === "macos") await capture(width + "-" + theme);
    assert.equal(await page.evaluate(() => matchMedia("(prefers-color-scheme: dark)").matches), theme === "dark");
    await page.locator('[aria-controls="' + preview + '-preview"]').click();
    await page.evaluate(() => scrollTo(0, 0));
    assert.ok(await page.locator("#" + preview + "-preview").isVisible());
    assert.equal(await page.locator("#full-preview").getAttribute("href"), "./" + preview + "-devices.png");
    await layout();
    if (preview === "windows") await capture(width + "-" + theme);
  }
  console.log("Verified the project subpath and 7 desktop, tablet and phone layouts in both color schemes.");

  if (live) {
    await page.setViewportSize({ width: 1280, height: 800 });
    await load();
    for (const key of Object.keys(names)) {
      const [listing, binary] = await Promise.all([
        page.waitForResponse(origin + prefix + release + "manifest.json"),
        page.waitForResponse(origin + prefix + release + names[key]),
        expectDownload(key, () => button(key).click()),
      ]);
      assert.equal(listing.status(), 200);
      assert.equal(binary.status(), 200);
      assert.ok((await listing.body()).equals(assets.get(prefix + release + "manifest.json")));
      assert.ok((await binary.body()).equals(assets.get(prefix + release + names[key])));
      await capture("verified-" + key);
    }
    assert.equal(downloads.length, 2);
    assert.deepEqual(errors, []);
    await page.close();
    return;
  }

  await page.setViewportSize({ width: 1280, height: 800 });
  await load("pause");
  await page.keyboard.press("Tab");
  await page.keyboard.press("Tab");
  await page.keyboard.press("Tab");
  assert.ok(await mac.evaluate(node => node.matches(":focus-visible")), "Expected a keyboard focus indicator");
  const before = await position();
  const request = page.waitForRequest(req => req.url().endsWith(names.macos));
  await page.keyboard.press("Enter");
  await request;
  assert.equal(await win.getAttribute("aria-disabled"), "true");
  assert.equal(await mac.locator("svg").evaluate(node => getComputedStyle(node).animationName), "none");
  await page.evaluate(() => document.querySelectorAll("[data-platform]").forEach(node => node.click()));
  await capture("busy-keyboard");
  assert.deepEqual(await position(), before);
  await expectDownload("macos", () => continueDownload());
  assert.equal(downloads.length, 1);
  assert.deepEqual(requests.filter(url => /\.(exe|dmg)$/.test(url)), [prefix + release + names.macos]);
  assert.deepEqual(await position(), before);
  await capture("verified");
  await expectDownload("macos", () => mac.click());
  await expectDownload("windows", () => win.click());
  await expectDownload("macos", () => mac.click());
  assert.equal(downloads.length, 4);
  assert.equal(requests.filter(url => /\.(exe|dmg)$/.test(url)).length, 2);
  console.log("Verified keyboard activation, one request while busy, original DMG/EXE bytes and repeat saves.");

  await load("checking");
  await win.click();
  await page.waitForFunction(() => typeof window.resumeDigest === "function");
  assert.equal(await feedback.getAttribute("data-state"), "checking");
  assert.equal(await page.evaluate(() => window.saveAttempts), 0);
  assert.equal(downloads.length, 4);
  await capture("checking");
  await expectDownload("windows", () => page.evaluate(() => window.resumeDigest()));
  assert.equal(downloads.length, 5);
  console.log("Verified no save request before Web Crypto finishes the installer digest.");

  await page.setViewportSize({ width: 390, height: 844 });
  await page.emulateMedia({ colorScheme: "light", reducedMotion: "reduce" });
  for (const scenario of ["mismatch", "truncated", "stale", "missing", "unavailable", "unsupported"]) {
    await load(scenario);
    const baseline = await position();
    const count = downloads.length;
    await win.click();
    await page.locator('#feedback[data-state="error"]').waitFor();
    assert.match(await feedback.textContent(), /未保存/);
    assert.equal(await win.innerText(), "重试 EXE");
    assert.equal(await page.evaluate(() => window.saveAttempts), 0);
    assert.equal(downloads.length, count);
    assert.deepEqual(await position(), baseline);
    if (scenario === "mismatch") await capture("checksum-mismatch");
    if (scenario === "missing") assert.match(await feedback.textContent(), /刷新页面/);
    if (["stale", "missing", "unsupported"].includes(scenario)) {
      assert.equal(requests.filter(url => /\.(exe|dmg)$/.test(url)).length, 0);
    }
    if (scenario !== "unsupported") {
      mode = "normal";
      await expectDownload("windows", () => win.click());
      assert.equal(downloads.length, count + 1);
      assert.deepEqual(await position(), baseline);
    }
    console.log("Blocked saving on " + scenario + (scenario === "unsupported" ? "." : " and verified retry."));
  }

  await load("save-blocked");
  const count = downloads.length;
  await mac.click();
  await page.locator('#feedback[data-state="error"]').waitFor();
  assert.match(await feedback.textContent(), /无法请求保存/);
  assert.equal(await page.evaluate(() => window.saveAttempts), 0);
  assert.equal(downloads.length, count);
  await capture("manual-save");
  await expectDownload("macos", () => mac.click());
  assert.equal(requests.filter(url => url.endsWith(".dmg")).length, 1);
  console.log("Verified retry after a failed save request without downloading the installer again.");

  await page.setViewportSize({ width: 320, height: 740 });
  await load("unsupported");
  const narrow = await position();
  await win.click();
  await page.locator('#feedback[data-state="error"]').waitFor();
  assert.deepEqual(await position(), narrow);
  assert.equal(await page.evaluate(() => window.saveAttempts), 0);
  await load();
  await page.locator("summary").click();
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  assert.equal(await page.locator(".sources a").first().getAttribute("href"),
               "https://github.com/Aludel/Tailnet-CN/releases/tag/" + tag);
  assert.equal(await page.locator(".sources a").last().getAttribute("href"), "./" + release + "SHA256SUMS.txt");
  await capture("advanced-320");
  assert.deepEqual(errors, []);
  await page.close();
}

async function run() {
  if (!live) {
    server.listen(0, "127.0.0.1");
    await once(server, "listening");
  }
  let browser;
  try {
    browser = engine === "webkit" ? await webkit.launch() : await chromium.launch({ channel: "chrome" });
    await checkPage(browser, live ? "https://aludel.github.io" : "http://127.0.0.1:" + server.address().port);
  } finally {
    if (browser) await browser.close();
    if (!live) {
      server.close();
      server.closeAllConnections();
    }
  }
}

run().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
