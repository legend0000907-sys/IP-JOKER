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

  const mockPage = await browser.newPage({
    viewport: { width: 393, height: 852 },
    deviceScaleFactor: 2,
    isMobile: true,
  });
  const mockErrors = [];
  mockPage.on("pageerror", error => mockErrors.push(error.stack || error.message));
  await mockPage.addInitScript(() => {

    window.GOTHAMDebug = { postMessage: () => {} };
    const proxyRows = [
      { protocol: "http", ip: "1.1.1.1", port: 8080, country_code: "US", uptime_percent: 97, ssl: true, anonymity: "elite", latency_ms: 180, last_checked: Date.now() / 1000 },
      { protocol: "socks5", ip: "5.255.99.75", port: 1080, country_code: "NL", uptime_percent: 94, ssl: true, anonymity: "elite", latency_ms: 240, last_checked: Date.now() / 1000 },
      { protocol: "http", ip: "80.74.54.148", port: 3128, country_code: "DE", uptime_percent: 91, ssl: false, anonymity: "anonymous", latency_ms: 300, last_checked: Date.now() / 1000 },
    ];
    const monosansRows = [
      { protocol: "socks5", host: "91.107.179.68", port: 10809, timeout: 0.18, geolocation: { continent: { code: "EU" }, country: { iso_code: "DE" } } },
    ];
    const mockFetchText = async url => {
      if (url.includes("mock.sources/json")) return { ok: true, status: 200, text: JSON.stringify(proxyRows) };
      if (url.includes("mock.sources/monosans")) return { ok: true, status: 200, text: JSON.stringify(monosansRows) };
      if (url.includes("mock.sources/http")) return { ok: true, status: 200, text: "9.9.9.9:8080\\n" };
      if (url.includes("mock.sources/socks5")) return { ok: true, status: 200, text: "5.255.99.75:1080\\n" };
      if (url.includes("api.ipify.org")) return { ok: true, status: 200, text: JSON.stringify({ ip: "8.8.8.8" }) };
      if (url.includes("ipwho.is")) return { ok: true, status: 200, text: JSON.stringify({ success: true, ip: "8.8.8.8", country: "United States", flag: { emoji: "🇺🇸" }, city: "Mountain View", connection: { isp: "Mock ISP" } }) };
      if (url.includes("api.ipapi.is")) return { ok: true, status: 200, text: JSON.stringify({ ip: "8.8.8.8", is_abuser: false, is_tor: false, is_vpn: false, is_crawler: false, is_bogon: false, company: { abuser_score: "0", name: "Mock ISP" }, asn: { abuser_score: "0", org: "Mock ASN" }, location: { country_code: "US" } }) };
      if (url.includes("monosans/proxy-list")) return { ok: true, status: 200, text: JSON.stringify(monosansRows) };
      if (url.includes("TheSpeedX") && url.includes("socks5")) return { ok: true, status: 200, text: "9.9.9.9:1080\\n" };
      if (url.includes("TheSpeedX") && url.includes("http")) return { ok: true, status: 200, text: "8.8.4.4:8080\\n" };
      if (url.includes("openproxylist") && url.includes("SOCKS5")) return { ok: true, status: 200, text: "4.2.2.2:1080\\n" };
      if (url.includes("openproxylist") && url.includes("HTTPS_RAW")) return { ok: true, status: 200, text: "4.2.2.1:8080\\n" };
      if (url.includes("hookzof")) return { ok: true, status: 200, text: "208.102.51.6:58208\\n" };
      if (url.includes("/proxies/")) return { ok: true, status: 200, text: JSON.stringify(proxyRows) };
      return { ok: true, status: 200, text: "ok" };
    };
    window.IPJokerNative = {
      postMessage: raw => {
        const request = JSON.parse(raw);
        let result;
        if (request.action === "fetchText") result = mockFetchText(request.args.url);
        else if (request.action === "probeProxy") result = Promise.resolve({ ok: true, ms: 120, target: "mock-judge", message: "mock handshake success" });
        else if (request.action === "diagnostics") result = Promise.resolve({ ok: true, nativeReady: true, connected: false, vpnStatus: "stopped" });
        else if (request.action === "connect") result = Promise.resolve({ ok: true, connected: true, internetOk: true, exitIp: "5.255.99.75", message: "mock connected" });
        else if (request.action === "disconnect") result = Promise.resolve({ ok: true, connected: false });
        else if (request.action === "status") result = Promise.resolve({ ok: true, connected: false, message: "stopped" });
        else result = Promise.resolve({ ok: true });
        Promise.resolve(result).then(value => window.__ipjokerResolve(request.id, JSON.stringify(value)));
      },
    };
  });
  console.log("Proxy integration: loading mock APK bridge...");
  await mockPage.goto(origin, { waitUntil: "domcontentloaded" });
  await mockPage.waitForSelector("#nav button.on");
  await mockPage.evaluate(() => {
    S.testSources = [
      ["Mock JSON", ["https://mock.sources/json"], "JSON", ""],
      ["Mock Monosans", ["https://mock.sources/monosans"], "JSON", ""],
      ["Mock HTTP text", ["https://mock.sources/http"], "HTTP", ""],
      ["Mock SOCKS5 text", ["https://mock.sources/socks5"], "SOCKS5", ""],
    ];
    render("find");
  });
  console.log("Proxy integration: starting four-source mocked global scan...");
  await Promise.race([
    mockPage.evaluate(() => runFind()),
    new Promise((_, reject) => setTimeout(() => reject(new Error("Mock global proxy scan exceeded 30 seconds")), 30000)),
  ]);
  console.log("Proxy integration: global scan completed.");
  const scanDebug = await mockPage.evaluate(() => ({ region: S.region, candidates: S.testSources, found: S.found, progress: S.fm, logs: S.log.slice(-80) }));
  const globalResultCount = scanDebug.found.length;
  console.log("Proxy integration diagnostic:", JSON.stringify(scanDebug));
  assert.ok(globalResultCount >= 4, "mocked multi-source scan returned "+globalResultCount+" results; debug="+JSON.stringify(scanDebug));
  const metadataCount = await mockPage.evaluate(() => S.found.filter(f => f.quality != null).length);
  assert.ok(metadataCount >= 2, "provider uptime/anonymity/latency metadata is preserved");
  await mockPage.evaluate(() => {
    S.region = "eu"; st.set("region", "eu");
    S.testSources = [
      ["Mock EU JSON", ["https://mock.sources/json"], "JSON", ""],
      ["Mock EU Monosans", ["https://mock.sources/monosans"], "JSON", ""],
    ];
    render("find");
  });
  await Promise.race([
    mockPage.evaluate(() => runFind()),
    new Promise((_, reject) => setTimeout(() => reject(new Error("Mock Europe proxy scan exceeded 30 seconds")), 30000)),
  ]);
  const euOnly = await mockPage.evaluate(() => S.found.every(f => EU_CODES.has(f.cc)));
  assert.ok(euOnly, "Europe scope must exclude non-European source records");
  assert.deepEqual(mockErrors, [], "mocked native proxy scan must not throw runtime errors");
  await mockPage.close();

  const theme = await page.evaluate(() => getComputedStyle(document.body).backgroundImage);
  assert.ok(theme && theme !== "none", "premium background theme is applied");
  assert.deepEqual(pageErrors, [], "no uncaught JavaScript runtime exceptions");

  console.log("GOTHAM UI + proxy engine smoke test passed: all tabs, global/EU scopes, real finder pipeline with mocked native handshakes, source metadata ranking, IP lookup, geolocation, self-tests, and no uncaught JS exceptions.");
} finally {
  await browser.close();
  await new Promise(resolve => server.close(resolve));
}
