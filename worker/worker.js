// xloy-license Worker · 卡密验证 + 设备绑定 + 服务端下发保护脚本
// 部署: 见 README_SECURE.md (wrangler kv / secret / deploy)
// 绑定: LIC_KV (KV 命名空间), 密钥: TOKEN_SECRET / ADMIN_SECRET
//
// 客户端接口 (始终 HTTP 200 + JSON, 方便 game:HttpGet 兜底):
//   GET/POST /login   { key, hwid }          -> { ok, token, exp, plan } | { ok:false, error }
//   GET/POST /script  { name, token, hwid }  -> { ok, name, version, code } | { ok:false, error }  (name 仅 stealth/hub)
// 管理接口 (需请求头 x-admin-secret: <ADMIN_SECRET>):
//   POST /admin/genkey      { days=30, count=1, plan="pro" }
//   POST /admin/revoke      { key, ban=true }
//   POST /admin/reset-hwid  { key }
//   GET/POST /admin/info    { key }
//   GET /admin/list
//   POST /admin/delete      { key }

import { BUNDLE, META } from "./bundle.js";

const enc = new TextEncoder();
const dec = new TextDecoder();
const SCRIPT_NAMES = new Set(["stealth", "hub"]); // 抓包器(probe/focus)单独分发, 不走授权下发
const TOKEN_TTL = 12 * 3600; // 秒
const KEY_RE = /^[A-Z0-9-]{8,64}$/;

const CORS = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "content-type, x-admin-secret, authorization",
  "access-control-allow-methods": "GET, POST, OPTIONS",
};

function json(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      ...CORS,
    },
  });
}

// ---------- base64url / crypto ----------

function bytesToB64url(bytes) {
  let s = "";
  for (let i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function strToB64url(str) {
  return bytesToB64url(enc.encode(str));
}

function b64urlToBytes(s) {
  s = String(s).replace(/-/g, "+").replace(/_/g, "/");
  while (s.length % 4) s += "=";
  const bin = atob(s);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

function b64urlToStr(s) {
  return dec.decode(b64urlToBytes(s));
}

async function sha256hex(text) {
  const buf = await crypto.subtle.digest("SHA-256", enc.encode(String(text)));
  const arr = new Uint8Array(buf);
  let out = "";
  for (let i = 0; i < arr.length; i++) out += arr[i].toString(16).padStart(2, "0");
  return out;
}

async function hmacKey(secret) {
  return crypto.subtle.importKey("raw", enc.encode(String(secret)), { name: "HMAC", hash: "SHA-256" }, false, ["sign", "verify"]);
}

async function signStr(data, secret) {
  const key = await hmacKey(secret);
  const sig = await crypto.subtle.sign("HMAC", key, enc.encode(data));
  return bytesToB64url(new Uint8Array(sig));
}

async function verifySig(data, sig, secret) {
  try {
    const key = await hmacKey(secret);
    return await crypto.subtle.verify("HMAC", key, b64urlToBytes(sig), enc.encode(data));
  } catch {
    return false;
  }
}

// ---------- params ----------

async function getParams(request) {
  const url = new URL(request.url);
  const out = {};
  for (const [k, v] of url.searchParams.entries()) out[k] = v;
  if (request.method === "POST") {
    try {
      const body = await request.json();
      if (body && typeof body === "object") {
        for (const k of Object.keys(body)) out[k] = body[k];
      }
    } catch {
      // 空 body 或非 JSON: 只用 query
    }
  }
  return out;
}

function normKey(key) {
  return String(key || "").replace(/\s+/g, "").toUpperCase();
}

function nowSec() {
  return Math.floor(Date.now() / 1000);
}

// 简易失败限流 (单 isolate 内存): 同 IP 5 分钟内失败太多次就暂时拒绝, 防暴力试卡密/管理密码
const FAILS = new Map();
const FAIL_WINDOW = 300;
function clientIp(request) {
  return request.headers.get("cf-connecting-ip") || request.headers.get("x-forwarded-for") || "local";
}
function failBlocked(ip, limit) {
  const e = FAILS.get(ip);
  if (!e) return false;
  if (e.reset <= nowSec()) { FAILS.delete(ip); return false; }
  return e.n >= limit;
}
function noteFail(ip) {
  if (FAILS.size > 2000) FAILS.clear();
  const now = nowSec();
  let e = FAILS.get(ip);
  if (!e || e.reset <= now) e = { n: 0, reset: now + FAIL_WINDOW };
  e.n += 1;
  FAILS.set(ip, e);
}
function clearFail(ip) { FAILS.delete(ip); }

function isAdmin(request, env) {
  const got = request.headers.get("x-admin-secret") || "";
  const want = env.ADMIN_SECRET || "";
  if (!want || !got) return false;
  // 长度不同也走完比较, 避免明显时序差
  let diff = got.length ^ want.length;
  for (let i = 0; i < Math.max(got.length, want.length); i++) {
    diff |= (got.charCodeAt(i) || 0) ^ (want.charCodeAt(i) || 0);
  }
  return diff === 0;
}

// ---------- KV license record ----------

async function readLic(env, keyHash) {
  if (!env.LIC_KV) return null;
  const raw = await env.LIC_KV.get("lic:" + keyHash);
  if (!raw) return null;
  try {
    const rec = JSON.parse(raw);
    return rec && typeof rec === "object" ? rec : null;
  } catch {
    return null;
  }
}

async function putLic(env, keyHash, rec) {
  await env.LIC_KV.put("lic:" + keyHash, JSON.stringify(rec));
}

function licError(rec, now) {
  if (!rec) return "卡密不存在";
  if (rec.banned) return "卡密已被封禁";
  if (rec.expiresAt && rec.expiresAt > 0 && rec.expiresAt <= now) return "卡密已过期";
  return null;
}

async function issueToken(env, keyHash, hwidHash, rec) {
  const now = nowSec();
  const payload = strToB64url(JSON.stringify({
    k: keyHash, h: hwidHash, exp: now + TOKEN_TTL, p: rec.plan || "pro", v: 1,
  }));
  const sig = await signStr(payload, env.TOKEN_SECRET);
  return { token: payload + "." + sig, exp: now + TOKEN_TTL };
}

async function verifyToken(env, token) {
  if (!token || typeof token !== "string") return null;
  const dot = token.indexOf(".");
  if (dot <= 0) return null;
  const payload = token.slice(0, dot);
  const sig = token.slice(dot + 1);
  const ok = await verifySig(payload, sig, env.TOKEN_SECRET);
  if (!ok) return null;
  let data;
  try {
    data = JSON.parse(b64urlToStr(payload));
  } catch {
    return null;
  }
  if (!data || typeof data.k !== "string" || typeof data.h !== "string") return null;
  if (typeof data.exp !== "number" || data.exp <= nowSec()) return null;
  return data;
}

// ---------- client endpoints ----------

async function handleLogin(request, env) {
  const ip = clientIp(request);
  if (failBlocked(ip, 25)) return json({ ok: false, error: "尝试过于频繁, 请 5 分钟后再试" });
  const p = await getParams(request);
  const key = normKey(p.key);
  if (!KEY_RE.test(key)) { noteFail(ip); return json({ ok: false, error: "卡密格式不正确" }); }
  if (!p.hwid || String(p.hwid).length < 4) { noteFail(ip); return json({ ok: false, error: "缺少设备标识" }); }
  if (!env.TOKEN_SECRET || !env.LIC_KV) return json({ ok: false, error: "服务端未完成配置(KV/TOKEN_SECRET)" });

  const keyHash = await sha256hex(key);
  const rec = await readLic(env, keyHash);
  const now = nowSec();
  const err = licError(rec, now);
  if (err) { noteFail(ip); return json({ ok: false, error: err }); }

  const hwidHash = (await sha256hex(String(p.hwid).slice(0, 256))).slice(0, 32);
  if (!rec.hwid) {
    rec.hwid = hwidHash;
    rec.boundAt = now;
    await putLic(env, keyHash, rec);
  } else if (rec.hwid !== hwidHash) {
    noteFail(ip);
    return json({ ok: false, error: "设备不匹配(换设备请联系管理员重置)" });
  }

  const t = await issueToken(env, keyHash, hwidHash, rec);
  clearFail(ip);
  return json({ ok: true, token: t.token, exp: t.exp, plan: rec.plan || "pro" });
}

async function handleScript(request, env) {
  const p = await getParams(request);
  const name = String(p.name || "").toLowerCase();
  if (!SCRIPT_NAMES.has(name)) return json({ ok: false, error: "未知脚本名" });
  if (!env.TOKEN_SECRET || !env.LIC_KV) return json({ ok: false, error: "服务端未完成配置(KV/TOKEN_SECRET)" });

  let token = p.token || "";
  const auth = request.headers.get("authorization") || "";
  if (!token && auth.toLowerCase().startsWith("bearer ")) token = auth.slice(7).trim();
  const data = await verifyToken(env, token);
  if (!data) return json({ ok: false, error: "登录已失效, 请重新验证卡密" });

  // token 也绑设备: 光偷到 token 没同设备标识也换不到脚本
  if (!p.hwid || String(p.hwid).length < 4) return json({ ok: false, error: "缺少设备标识" });
  const hwidHash = (await sha256hex(String(p.hwid).slice(0, 256))).slice(0, 32);
  if (hwidHash !== data.h) return json({ ok: false, error: "设备校验失败, 请重新登录" });

  const rec = await readLic(env, data.k);
  const now = nowSec();
  const err = licError(rec, now);
  if (err) return json({ ok: false, error: err });
  if (!rec.hwid || rec.hwid !== data.h) return json({ ok: false, error: "设备绑定已变化, 请重新登录" });

  const code = BUNDLE[name];
  if (typeof code !== "string" || !code) return json({ ok: false, error: "脚本尚未发布" });
  return json({ ok: true, name, code, version: (META.files && META.files[name] && META.files[name].version) || "" });
}

// ---------- admin endpoints ----------

function randomKey() {
  const bytes = new Uint8Array(10); // 20 hex -> XLOY-XXXX-XXXX-XXXX-XXXX-XXXX? 分5组
  crypto.getRandomValues(bytes);
  let hex = "";
  for (let i = 0; i < bytes.length; i++) hex += bytes[i].toString(16).padStart(2, "0");
  hex = hex.toUpperCase();
  return "XLOY-" + hex.slice(0, 4) + "-" + hex.slice(4, 8) + "-" + hex.slice(8, 12) + "-" + hex.slice(12, 16) + "-" + hex.slice(16, 20);
}

async function handleAdmin(request, env, path) {
  const ip = clientIp(request);
  if (failBlocked(ip, 20)) return json({ ok: false, error: "尝试过于频繁, 请 5 分钟后再试" }, 429);
  if (!isAdmin(request, env)) {
    noteFail(ip);
    return json({ ok: false, error: "无管理权限" }, 401);
  }
  clearFail(ip);
  if (!env.LIC_KV) return json({ ok: false, error: "未绑定 LIC_KV" }, 500);

  if (path === "/admin/genkey") {
    const p = await getParams(request);
    let days = Number(p.days);
    if (!Number.isFinite(days)) days = 30;
    days = Math.max(0, Math.min(3650, Math.floor(days)));
    let count = Number(p.count);
    if (!Number.isFinite(count)) count = 1;
    count = Math.max(1, Math.min(50, Math.floor(count)));
    const plan = String(p.plan || "pro").slice(0, 24);
    const now = nowSec();
    const keys = [];
    for (let i = 0; i < count; i++) {
      let key = "";
      let hash = "";
      let fresh = false;
      for (let t = 0; t < 6; t++) {
        key = randomKey();
        hash = await sha256hex(key);
        if (!(await readLic(env, hash))) { fresh = true; break; }
      }
      if (!fresh) return json({ ok: false, error: "卡密生成冲突, 请重试" }, 500);
      const expiresAt = days === 0 ? 0 : now + days * 86400;
      const rec = { plan, expiresAt, hwid: "", banned: false, createdAt: now, keyHint: key.slice(0, 9) + "..." };
      await putLic(env, hash, rec);
      keys.push({ key, plan, expiresAt });
    }
    return json({ ok: true, keys, serverTime: now });
  }

  const p = await getParams(request);

  if (path === "/admin/revoke") {
    const key = normKey(p.key);
    if (!KEY_RE.test(key)) return json({ ok: false, error: "卡密格式不正确" }, 400);
    const hash = await sha256hex(key);
    const rec = await readLic(env, hash);
    if (!rec) return json({ ok: false, error: "卡密不存在" }, 404);
    rec.banned = p.ban === false || p.ban === "false" || p.ban === "0" ? false : true;
    rec.revokedAt = nowSec();
    await putLic(env, hash, rec);
    return json({ ok: true, key: rec.keyHint || "已隐藏", banned: rec.banned });
  }

  if (path === "/admin/reset-hwid") {
    const key = normKey(p.key);
    if (!KEY_RE.test(key)) return json({ ok: false, error: "卡密格式不正确" }, 400);
    const hash = await sha256hex(key);
    const rec = await readLic(env, hash);
    if (!rec) return json({ ok: false, error: "卡密不存在" }, 404);
    rec.hwid = "";
    rec.boundAt = 0;
    await putLic(env, hash, rec);
    return json({ ok: true, key: rec.keyHint || "已隐藏", hwid: "已重置" });
  }

  if (path === "/admin/info") {
    const key = normKey(p.key);
    if (!KEY_RE.test(key)) return json({ ok: false, error: "卡密格式不正确" }, 400);
    const hash = await sha256hex(key);
    const rec = await readLic(env, hash);
    if (!rec) return json({ ok: false, error: "卡密不存在" }, 404);
    return json({
      ok: true,
      record: {
        keyHint: rec.keyHint || "", plan: rec.plan || "pro",
        expiresAt: rec.expiresAt || 0, banned: !!rec.banned,
        hwidBound: !!rec.hwid, createdAt: rec.createdAt || 0, boundAt: rec.boundAt || 0,
      },
      serverTime: nowSec(),
    });
  }

  if (path === "/admin/list") {
    const out = [];
    let cursor;
    for (let page = 0; page < 50; page++) {
      const res = await env.LIC_KV.list({ prefix: "lic:", cursor });
      for (const k of res.keys || []) {
        const rec = await readLic(env, k.name.slice(4));
        if (!rec) continue;
        out.push({
          keyHint: rec.keyHint || "", plan: rec.plan || "pro",
          expiresAt: rec.expiresAt || 0, banned: !!rec.banned,
          hwidBound: !!rec.hwid, createdAt: rec.createdAt || 0,
        });
        if (out.length >= 500) break;
      }
      if (res.list_complete || !res.cursor || out.length >= 500) break;
      cursor = res.cursor;
    }
    return json({ ok: true, count: out.length, records: out, serverTime: nowSec() });
  }

  if (path === "/admin/delete") {
    const key = normKey(p.key);
    if (!KEY_RE.test(key)) return json({ ok: false, error: "卡密格式不正确" }, 400);
    const hash = await sha256hex(key);
    const rec = await readLic(env, hash);
    if (!rec) return json({ ok: false, error: "卡密不存在" }, 404);
    await env.LIC_KV.delete("lic:" + hash);
    return json({ ok: true, key: rec.keyHint || "已隐藏", deleted: true });
  }

  return json({ ok: false, error: "未知管理接口" }, 404);
}

// ---------- entry ----------

export default {
  async fetch(request, env) {
    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: CORS });
    }
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";

    try {
      if (path === "/" || path === "/health") {
        return json({
          ok: true, service: "xloy-license",
          files: Object.keys(BUNDLE), builtAt: META.builtAt || "",
          kv: !!env.LIC_KV, tokenSecret: !!env.TOKEN_SECRET,
          serverTime: nowSec(),
        });
      }
      if (path === "/login") return await handleLogin(request, env);
      if (path === "/script") return await handleScript(request, env);
      if (path.startsWith("/admin/")) return await handleAdmin(request, env, path);
      return json({ ok: false, error: "not found" }, 404);
    } catch (e) {
      // 不把内部异常细节回给客户端 (只写日志)
      try { console.error("[xloy-license] error:", e && (e.stack || e.message || e)); } catch {}
      return json({ ok: false, error: "服务端异常, 请稍后重试" }, 500);
    }
  },
};
