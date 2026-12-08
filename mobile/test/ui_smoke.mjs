import assert from "node:assert/strict";
import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { chromium } from "playwright";

const html = await readFile(new URL("../assets/index.html", import.meta.url), "utf8");
const server = createServer((_req, res) => {
  res.writeHead(200, { "content-type": "text/html; charset=utf-8" });
  res.end(html);
});

await new Promise((resolve, reject) => {
  server.once("error", reject);
  server.listen(0, "127.0.0.1", resolve);
});

const address = server.address();
const origin = `http://127.0.0.1:${address.port}`;
const browser = await chromium.launch({ headless: true, args: ["--no-sandbox"] });
const page = await browser.newPage({
  viewport: { width: 393, height: 852 },
  deviceScaleFactor: 2,
  isMobile: true,
});
const pageErrors = [];
page.on("pageerror", error => pageErrors.push(error.stack || error.message));

await page.route("https://**/*", async route => {
  const url = new URL(route.request().url());
  if (url.hostname === "api.ipify.org") {
    return route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify({ ip: "8.8.8.8" }) });
  }
  if (url.hostname === "ipwho.is") {
    return route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({
        success: true, ip: "8.8.8.8", country: "United States",
        flag: { emoji: "🇺🇸" }, city: "Mountain View",
        connection: { isp: "Example ISP" },
      }),
    });
  }
  if (url.hostname === "www.cloudflare.com") {
    return route.fulfill({ status: 200, contentType: "text/plain", body: "ip=8.8.8.8\n" });
  }
  if (url.hostname === "www.gstatic.com") {
    return route.fulfill({ status: 204, body: "" });
  }
  return route.fulfill({ status: 200, contentType: "text/plain", body: "ok" });
});

try {
  await page.goto(origin, { waitUntil: "domcontentloaded" });
  await page.waitForSelector("#nav button.on");
  await page.waitForSelector("#view .card");

  assert.equal(await page.locator("#nav button").count(), 5, "all five navigation tabs render");
  assert.match(await page.locator("header h1").innerText(), /GOTHAM/, "brand header renders");
  assert.equal(await page.locator("html").getAttribute("dir"), "rtl", "Persian RTL layout is enabled");

  const publicIp = await page.evaluate(() => publicIp());
  assert.equal(publicIp, "8.8.8.8", "public IP fallback chain returns a valid IP");
  const geo = await page.evaluate(() => geo());
  assert.equal(geo.ip, "8.8.8.8", "IP geolocation fallback returns the requested IP");

  for (const tab of ["dash", "find", "tools", "dns", "set"]) {
    await page.evaluate(name => render(name), tab);
    await page.waitForSelector("#view .card");
    assert.ok(await page.locator("#view .card").count() > 0, `${tab} tab must not be blank`);
    assert.ok(await page.locator("#nav button.on").count() === 1, `${tab} tab must have one active navigation item`);
  }

  await page.evaluate(() => render("find"));
  assert.equal(await page.locator("#fr").inputValue(), "world", "global proxy search is the default");
  assert.equal(await page.locator("#fm").inputValue(), "15000", "handshake response ceiling is not too strict");
  assert.ok(await page.locator("#fr option").count() === 2, "global and Europe-only scopes are offered");
  assert.ok(await page.locator(".card").count() >= 3, "finder has source, controls and results cards");

  await page.evaluate(() => render("set"));
  await page.evaluate(() => selfTest());
  const failedLabels = await page.locator("#nd .r").evaluateAll(nodes => nodes.map(node => node.closest(".kv")?.innerText || node.innerText));
  assert.deepEqual(failedLabels, [], "built-in JavaScript self-tests must all pass: " + failedLabels.join(" | "));

  const theme = await page.evaluate(() => getComputedStyle(document.body).backgroundImage);
  assert.ok(theme && theme !== "none", "premium background theme is applied");
  assert.deepEqual(pageErrors, [], "no uncaught JavaScript runtime exceptions");

  console.log("GOTHAM UI smoke test passed: dashboard, all tabs, premium styling, global/Europe finder controls, IP lookup, geolocation, expanded source parsers, self-tests, and no uncaught JS exceptions.");
} finally {
  await browser.close();
  await new Promise(resolve => server.close(resolve));
}
