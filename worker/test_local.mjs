// 本地自测: node test_local.mjs  (无需联网 / 无需 wrangler)
import worker from "./worker.js";

class MockKV {
  constructor() { this.map = new Map(); }
  async get(k) { return this.map.has(k) ? this.map.get(k) : null; }
  async put(k, v) { this.map.set(k, String(v)); }
  async delete(k) { this.map.delete(k); }
  async list({ prefix = "", cursor } = {}) {
    const keys = [...this.map.keys()].filter((k) => k.startsWith(prefix)).sort();
    const start = cursor ? Number(cursor) : 0;
    const page = keys.slice(start, start + 1000);
    return { keys: page.map((name) => ({ name })), list_complete: start + 1000 >= keys.length, cursor: String(start + 1000) };
  }
}

const env = {
  LIC_KV: new MockKV(),
  TOKEN_SECRET: "test-token-secret-please-change",
  ADMIN_SECRET: "test-admin-secret",
};

let passed = 0;
function assert(cond, msg) {
  if (!cond) throw new Error("ASSERT FAIL: " + msg);
  passed++;
  console.log("  ok -", msg);
}

async function call(path, { method = "GET", headers = {}, body } = {}) {
  const init = { method, headers: { ...headers } };
  if (body !== undefined) {
    init.headers["content-type"] = "application/json";
    init.body = JSON.stringify(body);
  }
  const res = await worker.fetch(new Request("https://xloy.test" + path, init), env);
  const text = await res.text();
  let data = null;
  try { data = JSON.parse(text); } catch { data = text; }
  return { status: res.status, data };
}

async function main() {
  console.log("1) health");
  let r = await call("/health");
  assert(r.status === 200 && r.data.ok === true, "health ok");
  assert(r.data.files.includes("hub") && r.data.files.includes("stealth") && r.data.kv === true, "bundle loaded + kv bound");
  assert(!r.data.files.includes("probe") && !r.data.files.includes("focus"), "bundle has no capture scripts");

  console.log("2) admin auth");
  r = await call("/admin/genkey", { method: "POST", body: { days: 30 } });
  assert(r.status === 401 && r.data.ok === false, "no admin secret rejected");
  r = await call("/admin/genkey", { method: "POST", headers: { "x-admin-secret": "wrong" }, body: { days: 30 } });
  assert(r.status === 401, "wrong admin secret rejected");

  console.log("3) genkey");
  r = await call("/admin/genkey", { method: "POST", headers: { "x-admin-secret": env.ADMIN_SECRET }, body: { days: 30, count: 2 } });
  assert(r.status === 200 && r.data.ok === true && r.data.keys.length === 2, "generated 2 keys");
  const key1 = r.data.keys[0].key;
  const key2 = r.data.keys[1].key;
  assert(/^XLOY-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}$/.test(key1), "key format: " + key1);
  assert(r.data.keys[0].expiresAt > Math.floor(Date.now() / 1000), "expiry in future");

  console.log("4) login");
  r = await call("/login", { method: "POST", body: { key: "XLOY-0000-0000-0000-0000-0000", hwid: "device-hash-a" } });
  assert(r.status === 200 && r.data.ok === false, "unknown key rejected (HTTP 200 JSON)");
  r = await call("/login", { method: "POST", body: { key: key1, hwid: "device-hash-a" } });
  assert(r.data.ok === true && typeof r.data.token === "string" && r.data.token.includes("."), "login ok + token");
  const token = r.data.token;
  r = await call("/login", { method: "POST", body: { key: key1, hwid: "device-hash-b" } });
  assert(r.data.ok === false && /设备/.test(r.data.error), "other device rejected after bind");
  r = await call("/login", { method: "GET" }); // missing params sanity
  assert(r.data.ok === false, "missing params rejected");

  console.log("5) GET fallback (game:HttpGet)");
  r = await call("/login?key=" + encodeURIComponent(key2) + "&hwid=device-hash-c");
  assert(r.data.ok === true && r.data.token, "GET /login works");

  console.log("6) script fetch");
  r = await call("/script?name=hub");
  assert(r.data.ok === false, "no token rejected");
  r = await call("/script?name=../etc/passwd&token=" + encodeURIComponent(token) + "&hwid=device-hash-a");
  assert(r.data.ok === false, "bad name rejected");
  r = await call("/script?name=hub&token=" + encodeURIComponent(token));
  assert(r.data.ok === false && /设备/.test(r.data.error), "missing hwid rejected");
  r = await call("/script?name=hub&token=" + encodeURIComponent(token) + "&hwid=device-hash-b");
  assert(r.data.ok === false, "other hwid with stolen token rejected");
  r = await call("/script?name=hub&token=" + encodeURIComponent(token) + "&hwid=device-hash-a");
  assert(r.data.ok === true && typeof r.data.code === "string" && r.data.code.startsWith("-- xloy protected"), "hub script fetched");
  assert(r.data.code.length > 1000, "hub code length " + r.data.code.length);
  r = await call("/script", { method: "POST", headers: { authorization: "Bearer " + token }, body: { name: "stealth", hwid: "device-hash-a" } });
  assert(r.data.ok === true && r.data.code.startsWith("-- xloy protected") && r.data.code.length > 1000, "POST + Bearer header works (stealth)");
  r = await call("/script?name=probe&token=" + encodeURIComponent(token) + "&hwid=device-hash-a");
  assert(r.data.ok === false, "probe is not in bundle (capture is standalone)");
  r = await call("/script?name=focus&token=" + encodeURIComponent(token) + "&hwid=device-hash-a");
  assert(r.data.ok === false, "focus is not in bundle (capture is standalone)");
  r = await call("/script?name=hub&token=bad.token&hwid=device-hash-a");
  assert(r.data.ok === false, "forged token rejected");

  console.log("7) revoke kills token immediately");
  r = await call("/admin/info?key=" + encodeURIComponent(key1), { headers: { "x-admin-secret": env.ADMIN_SECRET } });
  assert(r.status === 200 && r.data.ok && r.data.record.hwidBound === true, "admin info shows bound");
  r = await call("/admin/revoke", { method: "POST", headers: { "x-admin-secret": env.ADMIN_SECRET }, body: { key: key1 } });
  assert(r.data.ok === true && r.data.banned === true, "revoked");
  r = await call("/script?name=hub&token=" + encodeURIComponent(token) + "&hwid=device-hash-a");
  assert(r.data.ok === false && /封禁/.test(r.data.error), "script fetch rejected after revoke");
  r = await call("/login", { method: "POST", body: { key: key1, hwid: "device-hash-a" } });
  assert(r.data.ok === false && /封禁/.test(r.data.error), "login rejected after revoke");
  r = await call("/admin/revoke", { method: "POST", headers: { "x-admin-secret": env.ADMIN_SECRET }, body: { key: key1, ban: false } });
  assert(r.data.ok === true && r.data.banned === false, "unban works");

  console.log("8) reset hwid + list + delete");
  r = await call("/admin/reset-hwid", { method: "POST", headers: { "x-admin-secret": env.ADMIN_SECRET }, body: { key: key1 } });
  assert(r.data.ok === true, "hwid reset");
  r = await call("/login", { method: "POST", body: { key: key1, hwid: "device-hash-new" } });
  assert(r.data.ok === true, "can bind new device after reset");
  r = await call("/admin/list", { headers: { "x-admin-secret": env.ADMIN_SECRET } });
  assert(r.data.ok && r.data.count === 2, "list shows 2 records");
  r = await call("/admin/delete", { method: "POST", headers: { "x-admin-secret": env.ADMIN_SECRET }, body: { key: key2 } });
  assert(r.data.ok === true && r.data.deleted === true, "delete works");
  r = await call("/admin/list", { headers: { "x-admin-secret": env.ADMIN_SECRET } });
  assert(r.data.count === 1, "list shows 1 record after delete");

  console.log("9) expired key rejected");
  // 直接写一条过期记录测试
  const crypto = await import("node:crypto");
  const expKey = "XLOY-AAAA-BBBB-CCCC-DDDD-EEEE";
  const expHash = crypto.createHash("sha256").update(expKey).digest("hex");
  await env.LIC_KV.put("lic:" + expHash, JSON.stringify({
    plan: "pro", expiresAt: Math.floor(Date.now() / 1000) - 10, hwid: "", banned: false, createdAt: 0, keyHint: "XLOY-AAAA...",
  }));
  r = await call("/login", { method: "POST", body: { key: expKey, hwid: "device-x" } });
  assert(r.data.ok === false && /过期/.test(r.data.error), "expired key rejected");

  console.log("\nALL PASSED: " + passed + " assertions");
}

main().catch((e) => { console.error(e); process.exit(1); });
