"use strict";
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const net = require("node:net");
const http = require("node:http");
const https = require("node:https");
const { spawn } = require("node:child_process");

const dll = path.resolve(process.argv[2] || "PlaylistManager/bin/Release/net10.0/StreamOneTV-PlaylistManager.dll");
const temp = fs.mkdtempSync(path.join(os.tmpdir(), "streamone-playlist-test-"));
let server, browser, cdp, browserKey, cookie;
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function until(fn, timeout = 20000) {
  const end = Date.now() + timeout;
  while (Date.now() < end) { try { const value = await fn(); if (value) return value; } catch {} await sleep(100); }
  throw Error("Timed out waiting for test condition");
}
async function freePort() {
  const s = net.createServer();
  await new Promise((resolve, reject) => s.once("error", reject).listen(0, "127.0.0.1", resolve));
  const port = s.address().port;
  await new Promise(resolve => s.close(resolve));
  return port;
}
async function start(adminPort, lanPort) {
  let output = "";
  server = spawn("dotnet", [dll], { windowsHide: true, env: { ...process.env,
    STREAMONETV_DATA: path.join(temp, "data"), STREAMONETV_NO_BROWSER: "1",
    STREAMONETV_ADMIN_PORT: String(adminPort), STREAMONETV_LAN_PORT: String(lanPort) } });
  server.stdout.on("data", b => output += b);
  server.stderr.on("data", b => output += b);
  await until(() => { if (server.exitCode !== null) throw Error(output); return output.includes("LAN TLS fingerprint:"); });
  if (!output.includes("LAN TLS fingerprint:")) throw Error(output);
  browserKey = output.match(/Open http:\/\/127\.0\.0\.1:\d+\/#([A-F0-9]+)/)?.[1];
  assert.ok(browserKey, "Missing local browser sign-in key");
  const login = await fetch("http://127.0.0.1:" + adminPort + "/api/login", {
    method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ key: browserKey })
  });
  assert.equal(login.status, 200);
  cookie = login.headers.get("set-cookie").split(";")[0];
}
async function stop() {
  if (!server || server.exitCode !== null) return;
  const done = new Promise(r => server.once("exit", r));
  server.kill(); await done;
}
function tlsRequest(port, pin, route, body, token) {
  return new Promise((resolve, reject) => {
    // The generated test certificate is pinned explicitly before reading the response.
    const req = https.request({ hostname: "127.0.0.1", port, path: route,
      method: body === undefined ? "GET" : "POST", rejectUnauthorized: false,
      headers: { ...(body === undefined ? {} : { "Content-Type": "application/json" }),
        ...(token ? { Authorization: "Bearer " + token } : {}) } }, res => {
      const cert = res.socket.getPeerCertificate();
      const fingerprint = crypto.createHash("sha256").update(cert.raw).digest("hex").toUpperCase();
      if (pin && pin !== fingerprint) { res.destroy(); reject(Error("Certificate pin changed")); return; }
      let text = ""; res.on("data", b => text += b);
      res.on("end", () => resolve({ status: res.statusCode, data: text ? JSON.parse(text) : null, fingerprint, bytes: Buffer.byteLength(text) }));
    });
    req.on("error", reject); req.end(body === undefined ? undefined : JSON.stringify(body));
  });
}
async function browserTest(adminPort) {
  const candidates = [
    process.env.EDGE_PATH,
    "C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe",
    "C:/Program Files/Microsoft/Edge/Application/msedge.exe"
  ].filter(Boolean);
  const exe = candidates.find(p => fs.existsSync(p));
  if (!exe) { if (process.env.REQUIRE_BROWSER === "1") throw Error("Edge unavailable"); console.log("Browser test skipped: Edge unavailable"); return; }
  const dir = path.join(temp, "edge");
  browser = spawn(exe, ["--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check",
    "--disable-background-networking", "--remote-debugging-port=0", "--user-data-dir=" + dir, "about:blank"], { windowsHide: true, stdio: "ignore" });
  const port = await until(() => {
    const f = path.join(dir, "DevToolsActivePort");
    return fs.existsSync(f) && Number(fs.readFileSync(f, "utf8").split("\n")[0]);
  });
  const url = "http://127.0.0.1:" + adminPort + "/#" + browserKey;
  const target = await fetch("http://127.0.0.1:" + port + "/json/new?" + encodeURIComponent(url), { method: "PUT" }).then(r => r.json());
  const ws = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
  let seq = 0; const pending = new Map();
  ws.onmessage = e => { const m = JSON.parse(e.data); if (m.id && pending.has(m.id)) { pending.get(m.id)(m); pending.delete(m.id); } };
  cdp = (method, params = {}) => new Promise(r => { const id = ++seq; pending.set(id, r); ws.send(JSON.stringify({ id, method, params })); });
  async function evaluate(expression) {
    const r = await cdp("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true });
    if (r.result?.exceptionDetails) throw Error(r.result.exceptionDetails.text);
    return r.result?.result?.value;
  }
  await until(() => evaluate("document.querySelector('#content h1')?.textContent === 'Live TV'"));
  await evaluate("document.querySelector('#nav [data-section=groups]').click()");
  await until(() => evaluate("document.querySelector('#content h1')?.textContent === 'Custom groups'"));
  await evaluate("(() => {const i=document.querySelector('#content input');i.value='Fixture group'; [...document.querySelectorAll('#content button')].find(b=>b.textContent==='Create group').click();})()");
  await until(() => evaluate("[...document.querySelectorAll('#content input')].some(i=>i.value==='Fixture group')"));
  await evaluate("document.querySelector('#save').click()");
  await until(() => evaluate("document.querySelector('#notice').textContent.includes('Saved version 2')"));
  await evaluate("document.querySelector('#nav [data-section=live]').click()");
  await until(() => evaluate("document.body.textContent.includes('Provider categories')"));
  await evaluate("([...document.querySelectorAll('#content button')].find(b=>b.textContent==='Deselect all matches')).click()");
  await evaluate("document.querySelector('#save').click()");
  await until(() => evaluate("document.querySelector('#notice').textContent.includes('Saved version 3')"));
  await evaluate("([...document.querySelectorAll('#content button')].find(b=>b.textContent==='Open')).click()");
  await until(() => evaluate("document.body.textContent.includes('Load / refresh from TV')"));
  ws.send(JSON.stringify({ id: ++seq, method: "Browser.close" }));
  await sleep(500);
  ws.close(); browser = null;
  console.log("Edge browser interface passed");
}
(async () => {
  const adminPort = await freePort(), lanPort = await freePort();
  await start(adminPort, lanPort);
  const base = "http://127.0.0.1:" + adminPort;
  const session = await fetch(base + "/api/session", { headers: { Cookie: cookie } }).then(r => r.json());
  const admin = async (route, body, headers = {}) => {
    const res = await fetch(base + route, body === undefined ? { headers: { Cookie: cookie, ...headers } } : {
      method: "POST", headers: { Cookie: cookie, "Content-Type": "application/json", "X-StreamOne-CSRF": session.csrf, ...headers }, body: JSON.stringify(body) });
    const text = await res.text(); return { status: res.status, data: text ? JSON.parse(text) : null };
  };
  assert.equal((await fetch(base + "/api/save/x", { method: "POST", body: "{}" })).status, 403);
  assert.equal((await admin("/api/overview", undefined, { Origin: "http://evil.example" })).status, 403);
  const rebound = await new Promise((resolve, reject) => {
    http.get({ hostname: "127.0.0.1", port: adminPort, path: "/api/overview", headers: { Host: "evil.example:" + adminPort } },
      res => { res.resume(); resolve(res.statusCode); }).on("error", reject);
  });
  assert.equal(rebound, 403);
  const hello = await tlsRequest(lanPort, null, "/v1/hello");
  assert.equal(hello.data.fingerprint, hello.fingerprint);
  const pin = hello.fingerprint, accountID = crypto.randomUUID();
  assert.equal((await tlsRequest(lanPort, pin, "/v1/sync", { accountID, appliedVersion: -1 })).status, 401);
  const pair = await tlsRequest(lanPort, pin, "/v1/pair/start", { accountID, deviceName: "Fixture Apple TV" });
  assert.equal(pair.status, 200);
  assert.equal((await tlsRequest(lanPort, pin, "/v1/pair/status", { pairingID: pair.data.pairingID })).data.status, "pending");
  assert.equal((await admin("/api/approve", { pairingID: pair.data.pairingID })).status, 200);
  const paired = await tlsRequest(lanPort, pin, "/v1/pair/status", { pairingID: pair.data.pairingID });
  const token = paired.data.token; assert.equal(token.length, 64);
  assert.equal((await tlsRequest(lanPort, pin, "/v1/pair/status", { pairingID: pair.data.pairingID })).status, 404);
  const categories = Array.from({ length: 600 }, (_, i) => ({ kind: "live", id: String(i), name: "Category " + i }));
  const sync = body => tlsRequest(lanPort, pin, "/v1/sync", { accountID, appliedVersion: -1, ...body }, token);
  assert.equal((await sync({ categories })).status, 200);
  const mismatch = await tlsRequest(lanPort, pin, "/v1/sync", { accountID: crypto.randomUUID(), appliedVersion: -1 }, token);
  assert.equal(mismatch.status, 400); assert.equal(mismatch.data.code, "account_mismatch");
  assert.equal(mismatch.data.accountID, accountID, "A paired TV can recover its library identity");
  const items = Array.from({ length: 100000 }, (_, i) => ({ id: String(i), name: "Channel " + (i % 99999), categoryID: "0" }));
  const startTime = performance.now();
  const uploaded = await sync({ catalog: { kind: "live", categoryID: "0", items } });
  assert.equal(uploaded.status, 200);
  const elapsed = Math.round(performance.now() - startTime);
  const page = await admin("/api/items/" + accountID + "/live/0?q=Channel%20999&limit=80");
  assert.equal(page.status, 200); assert.ok(page.data.total > 0); assert.ok(page.data.items.length <= 80);
  const duplicates = await admin("/api/duplicates/" + accountID + "/live/0");
  assert.ok(duplicates.data.length > 0);
  const profile = (await admin("/api/profile/" + accountID)).data;
  const rules = profile.rules; rules.fullLibrary = false; rules.categories["live:0"] = { visible: false };
  assert.equal((await admin("/api/save/" + accountID, { expectedVersion: 0, rules })).data.version, 1);
  assert.equal((await admin("/api/save/" + accountID, { expectedVersion: 0, rules })).status, 409);
  assert.equal((await admin("/api/save/" + accountID, { expectedVersion: 1, rules: { ...rules, format: 9 } })).status, 400);
  const rejectedMetadata = await sync({ categories: [{ kind: "live", id: "bad id", name: "Unusual category" }] });
  assert.equal(rejectedMetadata.status, 400);
  assert.equal(rejectedMetadata.data.code, "invalid_categories");
  assert.match(rejectedMetadata.data.requestID, /^[a-f0-9]{32}$/);
  const applied = await sync({}); assert.equal(applied.data.rules.version, 1);
  assert.equal((await tlsRequest(lanPort, pin, "/v1/sync", { accountID, appliedVersion: 1 }, token)).data.rules, undefined);
  await browserTest(adminPort);
  await stop(); await start(adminPort, lanPort);
  session.csrf = (await fetch(base + "/api/session", { headers: { Cookie: cookie } }).then(r => r.json())).csrf;
  const restored = await tlsRequest(lanPort, pin, "/v1/sync", { accountID, appliedVersion: -1 }, token);
  assert.equal(restored.data.rules.version, 3);
  const physicalCategories = Array.from({ length: 927 }, (_, i) =>
    ({ kind: "live", id: String(i), name: "Category " + i }));
  assert.equal((await tlsRequest(lanPort, pin, "/v1/sync",
    { accountID, appliedVersion: 0, categories: physicalCategories }, token)).status, 200);
  const physicalRules = (await admin("/api/profile/" + accountID)).data.rules;
  physicalRules.fullLibrary = false;
  for (let i = 0; i < 927; i++)
    physicalRules.categories["live:" + i] = { visible: i < 14 };
  assert.equal((await admin("/api/save/" + accountID,
    { expectedVersion: 3, rules: physicalRules })).data.version, 4);
  const versionFour = await tlsRequest(lanPort, pin, "/v1/sync",
    { accountID, appliedVersion: 0 }, token);
  assert.equal(versionFour.data.rules.version, 4);
  // A TV that lost its identity asks again with the returned one and receives the saved playlist.
  const lost = await tlsRequest(lanPort, pin, "/v1/sync", { accountID: crypto.randomUUID(), appliedVersion: -1 }, token);
  const recovered = await tlsRequest(lanPort, pin, "/v1/sync", { accountID: lost.data.accountID, appliedVersion: -1 }, token);
  assert.equal(recovered.data.rules.version, 4);
  assert.deepEqual((await admin("/api/overview")).data.state.libraries, [{ id: accountID, version: 4 }]);
  assert.equal(Object.values(versionFour.data.rules.categories).filter(c => c.visible).length, 14);
  assert.equal(Object.values(versionFour.data.rules.categories).filter(c => !c.visible).length, 913);
  assert.equal((await tlsRequest(lanPort, pin, "/v1/sync",
    { accountID, appliedVersion: 4 }, token)).data.rules, undefined);
  assert.equal((await admin("/api/profile/" + accountID)).data.catalogCounts[0].count, 100000);
  const uncachedAccount = crypto.randomUUID();
  const uncachedPair = await tlsRequest(lanPort, pin, "/v1/pair/start",
    { accountID: uncachedAccount, deviceName: "Uncached Apple TV" });
  assert.equal(uncachedPair.status, 200);
  assert.equal((await admin("/api/approve", { pairingID: uncachedPair.data.pairingID })).status, 200);
  const uncachedToken = (await tlsRequest(lanPort, pin, "/v1/pair/status",
    { pairingID: uncachedPair.data.pairingID })).data.token;
  assert.equal((await tlsRequest(lanPort, pin, "/v1/sync",
    { accountID: uncachedAccount, appliedVersion: 0, categories: physicalCategories }, uncachedToken)).status, 200);
  const uncachedRules = (await admin("/api/profile/" + uncachedAccount)).data.rules;
  uncachedRules.fullLibrary = false;
  for (let i = 0; i < 927; i++)
    uncachedRules.categories["live:" + i] = { visible: i < 14 };
  for (let version = 0; version < 4; version++) {
    const saved = await admin("/api/save/" + uncachedAccount,
      { expectedVersion: version, rules: uncachedRules });
    assert.equal(saved.data.version, version + 1);
  }
  assert.equal((await admin("/api/profile/" + uncachedAccount)).data.catalogCounts.length, 0);
  const uncachedSync = await tlsRequest(lanPort, pin, "/v1/sync",
    { accountID: uncachedAccount, appliedVersion: 0 }, uncachedToken);
  assert.equal(uncachedSync.data.rules.version, 4);
  const devices = (await admin("/api/overview")).data.state.devices;
  assert.equal((await admin("/api/revoke", { deviceID: devices[0].id })).status, 200);
  assert.equal((await tlsRequest(lanPort, pin, "/v1/sync", { accountID, appliedVersion: -1 }, token)).status, 401);
  console.log("Companion integration passed. 100,000-item upload and persistence " + elapsed + "ms.");
})().catch(e => { console.error(e); process.exitCode = 1; }).finally(async () => {
  if (browser) browser.kill();
  await stop();
  const resolved = path.resolve(temp), root = path.resolve(os.tmpdir());
  if (path.dirname(resolved) === root && path.basename(resolved).startsWith("streamone-playlist-test-")) {
    try { fs.rmSync(resolved, { recursive: true, force: true, maxRetries: 4, retryDelay: 300 }); } catch {}
  }
});
