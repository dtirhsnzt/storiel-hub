# xloy 源码保护套件（卡密 + 设备绑定 + 远程下发 + 混淆）

这套东西解决三件事：

1. **源码不公开**：明文 `.lua` 留在私有仓库/你本机，公开出去的只有小型授权加载器和混淆成品。
2. **混淆打包**：`tools/build_secure.py` 把主脚本 Stealth + Hub 逐个混淆成 `secure_dist/`，并生成 Worker 用的 `worker/bundle.js`（抓包器 Probe/Focus 单独使用，不进主脚本/Worker 下发包）。
3. **卡密 + 设备绑定 + 可封禁**：客户端不直接拿脚本，而是用卡密向 Cloudflare Worker 换短期 token，再由 Worker 下发对应的混淆脚本；封禁/过期/换设备立即生效。

```
客户端(手机, 仅 Stealth+Hub)   Cloudflare Worker (worker/worker.js)         KV
SecureLoader  --卡密+设备-->  /login  校验卡密/绑定设备/发 token  ----->  lic:<sha256(key)>
              <--token---
SecureLoader  --token+名字--> /script 验签/复查卡密状态/取 bundle  ---->  lic:<sha256(key)>
              <--混淆脚本---                                            (banned/expiresAt/hwid)
```

---

## 目录

```
secure_loader/
└── StOriel_SecureLoader.lua    客户端授权加载器 (WindUI，卡密输入 + 拉取加载)
worker/
├── worker.js                   Cloudflare Worker 源码 (ES Module)
├── bundle.js                   由 tools/build_secure.py 生成，内含 2 个混淆脚本 (stealth / hub)
├── wrangler.toml               部署模板 (改 KV id)
├── package.json                type: module
└── test_local.mjs              离线自测 (node test_local.mjs)
tools/
├── obfuscate.py                内置基础混淆 (XOR + base64 + 自解码壳)
├── build_secure.py             生成 secure_dist/ + worker/bundle.js
└── license_admin.py            卡密管理 CLI (生成/封禁/重置设备/查询)
secure_dist/                    生成的两个主脚本混淆产物(Stealth/Hub) + manifest.json
```

---

## 第一步：部署 Worker

需要 Node.js 18+ 和 Cloudflare 账号（免费套餐够用）。

```bash
cd storiel/worker
npx wrangler login

# 1) 建 KV 命名空间，把返回的 id 填进 wrangler.toml 的 id =
npx wrangler kv namespace create LIC_KV

# 2) 设两个密钥（自己生成足够长的随机串，不要写进代码/仓库）
#    TOKEN_SECRET 用来签 token；ADMIN_SECRET 用来调管理接口
npx wrangler secret put TOKEN_SECRET
npx wrangler secret put ADMIN_SECRET

# 3) 部署
npx wrangler deploy
```

部署成功会输出类似 `https://xloy-license.<你的子域>.workers.dev` 的地址。
浏览器打开 `.../health` 应返回：

```json
{"ok":true,"service":"xloy-license","files":["stealth","hub"],"kv":true,"tokenSecret":true}
```

> 不想用 wrangler？也可以在 Cloudflare 控制台 Workers & Pages → Create → 把 `worker.js` 和 `bundle.js` 内容贴进去（Worker 支持多文件上传时），绑定 KV 为 `LIC_KV`，再在 Settings → Variables and Secrets 里加 `TOKEN_SECRET` / `ADMIN_SECRET`。

---

## 第二步：生成卡密

```bash
export XLOY_API="https://xloy-license.<你的子域>.workers.dev"
export XLOY_ADMIN_SECRET="你设的 ADMIN_SECRET"

python3 tools/license_admin.py genkey --days 30 --count 1
# → {"ok":true,"keys":[{"key":"XLOY-XXXX-XXXX-XXXX-XXXX-XXXX","plan":"pro","expiresAt":...}]}

python3 tools/license_admin.py genkey --days 0 --count 5 --plan vip   # 0 = 永久
python3 tools/license_admin.py info  XLOY-XXXX-...
python3 tools/license_admin.py revoke XLOY-XXXX-...                    # 立刻封禁(已登录的 token 也失效)
python3 tools/license_admin.py revoke XLOY-XXXX-... --unban
python3 tools/license_admin.py reset-hwid XLOY-XXXX-...                # 换设备时重置绑定
python3 tools/license_admin.py list
python3 tools/license_admin.py delete XLOY-XXXX-...
```

卡密格式 `XLOY-` + 20 位十六进制（5 组 4 位），由 Worker 端用 `crypto.getRandomValues` 生成。

---

## 第三步：改 SecureLoader 并发布

打开 `secure_loader/StOriel_SecureLoader.lua`，把顶部：

```lua
api = "https://xloy-license.YOURNAME.workers.dev",
```

改成你的 Worker 地址（末尾不要 `/`）。也可以不改文件，启动前用：

```lua
getgenv().StOrielKeyCfg = {
    api = "https://xloy-license.你的子域.workers.dev",
    key = "XLOY-XXXX-XXXX-XXXX-XXXX-XXXX", -- 可选：预填卡密
    auto = false,                          -- true = 打开后自动验证并启动 Stealth+Hub
}
loadstring(game:HttpGet("https://raw.githubusercontent.com/<你的公开仓库>/main/secure_loader/StOriel_SecureLoader.lua"))()
```

`SecureLoader` 不包含脚本正文，只包含 Worker 地址和验证逻辑，可以放在公开仓库/公开链接。
执行后 WindUI 窗口 `xloy` 出现，输入卡密点「验证并启动 (Stealth + Hub)」：

- 成功：控制台 `[OK] 脚本加载成功 | [OK] Stealth  [OK] Hub | 已登录 plan=pro ...`，同时 WindUI Notify + 系统通知条。
- 失败：`[FAIL] 脚本加载失败 | 授权 : 卡密已过期/设备不匹配/...`（会自动回滚本次装了一半的模块）。

按钮：验证并启动 / 全部（含 Probe）/ 只加 Probe / 加载 Focus / 全部卸载 / 退出登录。

---

## 第四步：改脚本后重新发布

每次改了 `scripts/` 里的源码：

```bash
python3 tools/build_secure.py      # 重新生成 secure_dist/ 和 worker/bundle.js
cd worker && npx wrangler deploy   # 把新 bundle 和 worker 一起发上去
```

客户端不需要更新（`SecureLoader` 每次点加载都会重新登录并拉最新脚本）。

### 接入强混淆（可选）

内置 `obfuscate.py` 是 XOR + base64 + 自解码壳，只能防“直接打开看到源码/顺手复制”，**不是强混淆**。要上 Luraph / PSU / MoonSec 这类，只要设置环境变量：

```bash
XLOY_OBFUSCATOR_CMD='/path/to/your-obfuscator {in} {out}' python3 tools/build_secure.py
```

`{in}` / `{out}` 会替换成临时输入/输出文件路径；外部命令成功退出且产出非空文件即可。构建完照常 `wrangler deploy`。

---

## 真正的“不公开源码”怎么落地

现在这个仓库 `storiel-hub` 里仍有 `scripts/` 明文，**只在你自己开发时用**。上线保护流程：

1. 把 `storiel-hub` 改成 **Private**（Settings → General → Danger Zone → Change visibility），或把明文源码迁到新建的私有仓库。
2. 新建一个公开仓库（例如 `xloy-public`），只放：
   - `secure_loader/StOriel_SecureLoader.lua`（已填好 Worker 地址）
   - 或者只放一行 bootstrap 去加载它
   - **不要**放 `scripts/`、`secure_dist/`、`worker/bundle.js`
3. 用户的启动链接改为公开仓库里的 `SecureLoader`。
4. 检查历史提交里有没有泄露 `ADMIN_SECRET`/`TOKEN_SECRET`/PAT（本套件没写任何密钥，Worker 密钥只走 `wrangler secret`）。
5. 开源许可/分发：别人即使拿到混淆后的 chunk 也只是能跑，拿不到你的明文源码；但 Roblox 客户端脚本不可能做到“绝对不可读”，Worker 下发的 token 也只能在有效期内换取脚本。

> 如果你要继续用旧的 `loader/StOriel_Loader.lua`（直接拉 raw 明文）做本地测试可以，但**正式分发只用 SecureLoader**。

---

## 接口速查

客户端（始终 HTTP 200 JSON，方便 `game:HttpGet` 兜底）：

| 路径 | 参数 | 返回 |
|---|---|---|
| `/login` GET/POST | `key`, `hwid` | `{ok, token, exp, plan}` 或 `{ok:false, error}` |
| `/script` GET/POST | `name`=stealth/hub, `token`（或 `Authorization: Bearer`）, `hwid`（同一设备标识） | `{ok, name, code, version}` 或 `{ok:false, error}` |

管理接口（请求头 `x-admin-secret: <ADMIN_SECRET>`）：

| 路径 | 参数 | 说明 |
|---|---|---|
| `/admin/genkey` | `days`(0=永久), `count`(1~50), `plan` | 生成卡密 |
| `/admin/revoke` | `key`, `ban`(默认 true) | 封禁/解封（`ban:false` 解封） |
| `/admin/reset-hwid` | `key` | 清空设备绑定 |
| `/admin/info` | `key` | 查单条记录 |
| `/admin/list` | — | 列出全部（最多 500 条） |
| `/admin/delete` | `key` | 删除卡密 |

安全机制：
- token = `base64url(payload).HMAC-SHA256(payload, TOKEN_SECRET)`，12 小时有效；`/script` 要求 `hwid` 与 token 内设备 hash 及 KV 绑定一致，每次都重新读 KV 复查封禁/过期/设备，**封禁立即生效**（KV 失效一般 < 60 秒，同机房立即）。
- 首次登录自动绑定设备（客户端 `gethwid()` → 退回 `RbxAnalyticsService:GetClientId()` → hash）；换设备需 `reset-hwid`。
- Worker 端不返回明文源码，只返回 `bundle.js` 里的混淆产物；`bundle.js` 应留在私有仓库/Worker 部署里。

---

## 本地自测

```bash
node worker/test_local.mjs
```

会模拟 KV 跑通：health、管理鉴权、生成卡密、登录/设备绑定、GET 兜底、脚本拉取、伪造 token 拒绝、封禁立即生效、重置设备、列表/删除、过期拒绝。

---

## 常见问题

- **`未配置 API 地址`**：`secure_loader` 顶部 `api` 还是占位 `YOURNAME`，或 `StOrielKeyCfg.api` 没传。
- **`设备不匹配`**：之前用别的设备/别的 HWID 跑过同一卡密；管理员执行 `reset-hwid` 后重新登录。
- **`登录已失效`**：token 过期（12h）或已被封禁；重新点一次加载会自动重新登录。
- **`服务端未完成配置`**：`wrangler.toml` 的 KV id 没改，或 `TOKEN_SECRET` 没 `secret put`。
- **Workers 免费额度**：每天 10 万次请求；每次加载 1 次 login + N 次 script，正常使用远低于限额。
- **KV 最终一致性**：封禁/发卡在 KV 生效通常 < 60 秒；要即时可换 D1/KV cacheTtl 调小，不过日常够用。
