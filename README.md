# xloy付费版 · 圣奥里 (StOriel) 工具集

仓库：<https://github.com/dtirhsnzt/storiel-hub>

Roblox 游戏「圣奥里 / StOriel」（PlaceId `104841616983113`）的脚本工具集 + 加载器。
协议来自 12-22 ~ 12-26 的抓包整理；未在抓包里验证过的参数在脚本注释和界面里标了「实验」。

**界面（v19）**：WindUI 本地缓存（`xloy_WindUI_cache.lua`，第二次起秒开）+ 主循环按需降频（无功能 0.35s/有功能 0.10s）+ 破解循环空闲 1.5s。WindUI 原生标题栏三键保留不隐藏 —— `−` 缩放胶囊（原生收起，手机/PC 都显示 xloy 悬浮胶囊，点胶囊恢复）、`□` 横向/还原（接管原生 Fullscreen：宽扁横屏 ↔ 默认 560×430）、`×` 关闭脚本（接管原生 Close：卸载 Stealth+Hub，加载器加载时连加载器一起退出）。界面缩放默认**自动适配设备屏幕**（按 ViewportSize 算 0.45~0.95，旋转屏幕自动重算），「配置 → 界面」可关自动改手动滑块（50~100）。

**正式分发（卡密 + 设备绑定 + Worker 下发混淆脚本）**：用 `secure_loader/StOriel_SecureLoader.lua`，部署与用法见 [README_SECURE.md](README_SECURE.md)。

**本地自测 / 开发**（免卡密，直连公开仓库的明文脚本；仓库改私有后会失效）：
- 旧加载器（一行启动，窗口里选模块，内置 `github = "dtirhsnzt/storiel-hub"`）：

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/loader/StOriel_Loader.lua"))()
```

- 或一次加载合并版（Stealth + Hub）：

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/dist/StOriel_AllInOne.lua"))()
```

新功能缺协议时，单独加载定向抓包器（只抓没抓过的部分）：

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/scripts/StOriel_Focus.lua"))()
```

只抓 8 组还没确认的协议（通缉清零/戴铐/ATM 小游戏/隐藏位置/弹药/ChangeMoney/takeDamage/任务）时用专项抓包器：

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/scripts/StOriel_Target.lua"))()
```

输出 `抓包数据/StOriel_target.log`，同时抓出站、入站和 InvokeServer 返回值。

**怕漏协议**时用全量抓包器 CatchAll v2（没抓过的碰到什么抓什么：所有 remote 出站 + 返回值 + 所有入站；**默认自动跳过已抓过的**——复用 Probe 的 KNOWN_VERBS 名单 + AccessData + 噪声 remote，面板「跳已抓」可关掉变成全抓；不去重，单卷超 4MB 自动分卷；另写 `抓包数据/StOriel_all_verbs.txt` 汇总）：

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/scripts/StOriel_CatchAll.lua"))()
```

**要「调用者脚本 + 行号」「反编译脚本」「Dex」「重放」这些高级能力**时，用 xloy 全能抓包（基于第三方「全能抓取工具 3.2.82」运行时打补丁：加反作弊绕过 + 默认跳过已抓过的协议 + 改品牌，原版 9.8MB 首次下载后缓存）：

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/scripts/xloy_Grab.lua"))()
```

- 第一条日志起就自动加载 Stealth（已加载则复用），钩子叠在 Stealth 上面
- 默认跳过 PlayerEvent / PlayerFunc / UnreliableEvent 已知 verb、AccessData、ReportGoogleAnalyticsEvent、HandshakeSystem（在 namecall 最前面直接放行，不 pack 参数不写日志）
- 想全抓（含旧协议）：执行前 `getgenv().GrabKit.Kit.S.intercept.skipKnown = false`
- 日志写到 `GrabKit/流量日志.txt`，导出在 `GrabKit/导出/`
- 改好的完整文件（9.6MB，原版打完全部补丁的单文件）可自行上传到网盘/仓库直连，不再依赖加载器

**只抓还缺的协议**（带调用者脚本+行号、自动生成调用代码、新 verb/新 remote 也抓）用缺口专项抓包器 Missing：

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/scripts/StOriel_Missing.lua"))()
```
- `MISS`：handcuff / hackingMinigame / hideCharacterLocation / talkToMission / takeDamage / questCompleted / questFastTravel / toolGrip / modifyInventory / propertyListener / equipItem / bullet / damage / ragdoll / 整条 ChangeMoney
- `NEW`：已知名单外的 verb（如出租车相关）；`NEWR`：没见过名字的 remote；面板「模式:缺口/全抓」可切全抓（全抓自动跳过 charRot/setStaminaOrFood/propertyListener 等高频噪声）；「清空」会往日志写 `-- [MARK]` 标记，方便切时间窗
- 每行形如 `[MISS] OUT PlayerEvent:FireServer[handcuff](...) <- 脚本全名:行号`；输出 `抓包数据/StOriel_missing.log`、`_missing_code.txt`（可直接粘贴的调用代码）、`_missing_verbs.txt`

**被 267 体验封禁 / 想弄清它怎么检测**时，用只读的反作弊侦查扫描（扫反作弊脚本关键词 + 可疑 remote）：

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/scripts/StOriel_ACScan.lua"))()
```

体力诊断（只读，不改游戏；输出体力相关的属性/Value、相关本地脚本、Stealth 状态，并存 `抓包数据/StOriel_stamina_diag.txt` + 复制剪贴板）：

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/scripts/StOriel_StaminaDiag.lua"))()
```

## 文件结构

```
.
├── loader/
│   └── StOriel_Loader.lua      xloy Loader v4（WindUI 窗口，标题 xloy）
├── secure_loader/
│   └── StOriel_SecureLoader.lua  xloy 授权加载器 v4（卡密 + 设备绑定 + Worker 下发混淆脚本）
├── worker/
│   ├── worker.js               Cloudflare Worker（/login /script /admin/*）
│   ├── bundle.js               自动生成的混淆脚本包（build_secure.py）
│   ├── wrangler.toml / package.json / test_local.mjs
├── secure_dist/                build_secure.py 生成的混淆产物 + manifest.json
├── scripts/
│   ├── StOriel_Stealth.lua     反作弊绕过层 v9.1
│   ├── StOriel_Hub.lua         功能面板 v19（WindUI，xloy付费版）
│   ├── StOriel_Probe.lua       抓包器 v12（原生 UI + 形状通道）
│   ├── StOriel_Focus.lua       定向抓包器 v6（只抓还没确认的协议）
│   ├── StOriel_Target.lua      8 项专项抓包器 v3（出站+入站+返回, 抓 8 组未确认协议）
│   ├── StOriel_CatchAll.lua    全量抓包器 v2（只抓没抓过的, 自动跳过已抓名单, 自动分卷 + verb 汇总）
│   ├── xloy_Grab.lua           xloy 全能抓包加载器 v1.0.0（第三方全能抓取工具 3.2.82 + Stealth + 跳过已抓 + 改品牌）
│   ├── StOriel_ACScan.lua      反作弊侦查 v1.2（只读: 扫反作弊/查执行器/查界面关键词的本地脚本 + 可疑 remote）
│   ├── StOriel_Missing.lua     缺口协议专项抓包 v1.2（MISS/NEW/NEWR + 调用者脚本行号 + 生成调用代码；全抓过滤噪声；调用者延迟计算）
│   └── StOriel_StaminaDiag.lua 体力诊断 v3（只读: 属性/Value/脚本 + Framework 模块探查 + setStaminaOrFood 调用栈/upvalue TRACE）
├── dist/
│   └── StOriel_AllInOne.lua    Stealth + Hub 合并版（由 tools/build_allinone.py 生成）
├── tools/
│   ├── build_allinone.py       重新生成 dist（Python 3，无第三方依赖）
│   ├── build_secure.py         混淆打包 scripts → secure_dist + worker/bundle.js
│   ├── obfuscate.py            内置 XOR+base64 自解码打包器
│   └── license_admin.py        卡密管理 CLI（生成/封禁/重置设备/列表）
├── tools/github-workflow-build.yml   GitHub Actions 模板（复制到 .github/workflows/build.yml 启用）
├── bootstrap.lua               一行启动模板
└── LICENSE                     MIT
```

## 源码保护（卡密 + 设备绑定 + 远程下发混淆脚本）

公开仓库只放 `secure_loader/StOriel_SecureLoader.lua`，源码留在私有仓库/本机；客户端用卡密向 Cloudflare Worker 登录，Worker 验证后只下发 `secure_dist/` 的混淆脚本。
完整部署与使用步骤见 **[README_SECURE.md](README_SECURE.md)**（部署 Worker → 生成卡密 → 改 `CFG.api` → 发布）。

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/<你的公开仓库>/main/secure_loader/StOriel_SecureLoader.lua"))()
```

## 用法一：Loader（本地/开发用）

先把这个仓库上传到 GitHub（见下方「上传步骤」），然后在手机 / PC 执行器里粘 `bootstrap.lua` 那两行（把 `<USER>/<REPO>` 换成你的用户名和仓库名）：

```lua
getgenv().StOrielLoaderCfg = { github = "<USER>/<REPO>" }
loadstring(game:HttpGet("https://raw.githubusercontent.com/<USER>/<REPO>/main/loader/StOriel_Loader.lua"))()
```

或者直接把 `loader/StOriel_Loader.lua` 的 `github`（默认已是 `dtirhsnzt/storiel-hub`）改成你的 `用户名/仓库名` 再上传，之后启动只需要一行：

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/<USER>/<REPO>/main/loader/StOriel_Loader.lua"))()
```

启动后屏幕出现 WindUI 窗口「xloy」（手机端另有 `xloy` 悬浮按钮；PC 用 RightShift 开关），
点「启动 Stealth + Hub」。控制台打印 `[xloy Loader] 启动: [OK] 脚本加载成功 | [OK] Stealth  [OK] Hub`，
同时 WindUI Notify 与系统通知条弹出「脚本加载成功」。失败时提示「脚本加载失败」，写明哪个模块、什么原因，
并自动回滚本次已装的模块（不会留半截状态）。

**不走 GitHub 的用法**：把 `loader/StOriel_Loader.lua` 和 `scripts/` 里的三个 `.lua` 一起放进执行器工作区
（根目录 / `scripts/` / `StOriel/` 都认），执行 loader → 点「启动」。没网也能用。

## 用法二：AllInOne（单文件）

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/<USER>/<REPO>/main/dist/StOriel_AllInOne.lua"))()
```

或者把 `dist/StOriel_AllInOne.lua` 整段粘贴进执行器。跑完控制台会出现：

```
[AllInOne] 脚本加载成功 | Stealth=OK | Hub=OK | Probe=OK
```

任一段失败会变成：

```
[AllInOne] 脚本加载失败 | Stealth=OK | Hub=错误: xxx | Probe=未产出 StOrielProbe
```

三段各自 `pcall`，一段挂了不影响其余两段；重跑时会先按 Probe → Hub → Stealth 卸掉旧实例，不会叠 hook。
唯一全局记录：`getgenv().StOrielAllInOne = { ok, stealth, hub }`。

## Loader 面板

WindUI 窗口标题 `xloy`，只有一个「加载」页签（配置页、关于页在 Hub 里）。

| 控件 | 作用 |
|---|---|
| 启动 Stealth + Hub | 全卸旧实例 → 按序装 Stealth、Hub |
| 全部 (含 Probe) | Stealth、Hub、Probe 顺序全装 |
| 只加 Probe | 只重启 Probe，不动正在跑的 Stealth/Hub |
| 全部卸载 | 按 Probe → Hub → Stealth 卸载（保留加载器界面） |
| 检测源文件 | 报告远程源与三个文件各在哪个路径读到（`无` = 没找到） |
| 刷新状态 | 把 `Stealth:ON/OFF  Hub:ON/OFF  Probe:ON/OFF` 打到控制台 |
| 悬浮按钮 `xloy` | 手机端点开窗口（PC 可用 RightShift 开/关窗口） |

## Loader 配置（CFG）

| 字段 | 默认 | 说明 |
|---|---|---|
| `github` | `"dtirhsnzt/storiel-hub"` | `"用户名/仓库名"`，启用 GitHub raw 源：`.../<branch>/scripts/<文件>`（填 `""` 关远程） |
| `branch` | `"main"` | 分支名 |
| `cdn` | `true` | raw 拉不到时自动改走 jsDelivr 镜像 `cdn.jsdelivr.net/gh/...` |
| `base` | `""` | 自定义远程目录（以 `/` 结尾），优先级高于 `github` |
| `localDirs` | 10 个候选目录 | 本地 `readfile` 依次尝试的目录 |
| `order` | `stealth, hub, probe` | 加载顺序；卸载时反向走 |

外部覆盖（不改文件）：

```lua
getgenv().StOrielLoaderCfg = { github = "user/repo", branch = "main", cdn = false }
```

## 脚本接口

```lua
-- 加载器
getgenv().StOrielLoader.loadCore()        -- 返回结果字符串
getgenv().StOrielLoader.loadAll()
getgenv().StOrielLoader.loadProbe()
getgenv().StOrielLoader.unloadAll()       -- 返回卸载个数
getgenv().StOrielLoader.detect()          -- 返回源文件探测结果
getgenv().StOrielLoader.run("stealth")    -- 单模块: return ok, msg
getgenv().StOrielLoader.destroy()         -- 只卸加载器界面，已加载脚本继续跑

-- 三件套
getgenv().StOrielStealth.destroy()        -- 卸载反作弊层
getgenv().StOrielStealthStatus()          -- 统计表
getgenv().StOrielStealthPanic(3600)       -- 紧急静默 N 秒 + 关 Hub 开关
getgenv().StOrielHub.destroy()            -- 卸载 Hub
getgenv().StOrielProbe.destroy()          -- 卸载 Probe
getgenv().StOrielProbeStatus()            -- 抓包统计 / 文件路径 / 写入行数
```

## 上传步骤

### 网页上传（手机也能做）

1. GitHub 新建仓库，例如 `storiel-hub`，选 Public。
2. 按上面的「文件结构」把文件拖进去：可以先传 `loader/`、`scripts/`、`dist/`、`tools/`、`bootstrap.lua`、`README.md`、`LICENSE`、`.gitignore`、`.github/workflows/build.yml`。
3. 提交即可；raw 地址规则：
   `https://raw.githubusercontent.com/<USER>/<REPO>/main/<路径>`

### 命令行上传

```bash
cd storiel
git init
git add .
git commit -m "StOriel Hub: loader + stealth/hub/probe + allinone"
git branch -M main
git remote add origin https://github.com/<USER>/<REPO>.git
git push -u origin main
```

有 GitHub CLI 的话一行：

```bash
gh repo create <REPO> --public --source=. --remote=origin --push
```

## 更新流程

改 `scripts/` 里的脚本 → 重新生成合并版 → push：

```bash
python3 tools/build_allinone.py
git add . && git commit -m "update scripts" && git push
```

仓库带了 GitHub Actions 模板 `tools/github-workflow-build.yml`：想自动重建就在网页 Add file 里把同样内容建到 `.github/workflows/build.yml`（或在令牌勾上 Workflows 权限后直接推送）——之后 push 改了 `scripts/**` 或 `tools/build_allinone.py` 会自动重建 `dist/StOriel_AllInOne.lua` 并提交回来，不用本地跑脚本。

## 版本

| 文件 | 版本 | 备注 |
|---|---|---|
| `StOriel_Loader.lua` | v4 | WindUI 窗口 `xloy`；远程 raw/jsDelivr 回退 + 本地 10 目录；加载失败自动回滚；API 提前注册 |
| `StOriel_Stealth.lua` | v9.1 | v9 + watchRemote 直接读属性(不再每次 3 个 pcall 闭包)，DescendantAdded 高频触发也不拖累 |
| `StOriel_Stealth.lua` (v9) | v9 | v8 + namecall 快路径（非 PE/PF/UE/GA/可疑 remote 直接放行，不再每次调用 pcall(getnamecallmethod)）+ 可疑 remote 动态 WATCH 名单（DescendantAdded 自动纳入）+ 界面名伪装 hideUiNames（每 2 秒把 PlayerGui/gethui/CoreGui 里名字含 storiel/xloy/grabkit/windui/exploit/cheat 等的 ScreenGui 改成 UI_xxxxxx）+ 状态新增 uiRenamed |
| `StOriel_Stealth.lua` (v8) | v8 | 稳化：名字可疑拦截只对执行器线程生效（游戏自身 remote 不再被误吞）；告警不再静默丢包/不再全关开关，只关危险项；无 checkcaller 执行器改为只观察；起手类限频放宽；hook watchdog 被还原时自动重装 |
| `StOriel_Hub.lua` | v18 | v17 + 不隐藏 WindUI 原生三键（透明层接管 □=横向/还原、×=关闭脚本，− 保留原生胶囊），界面缩放默认自动适配设备屏幕（autoUi，ViewportSize 计算 0.45~0.95，旋转重算），配置页「自动适配屏幕」开关 + 手动滑块；窗口 560×430 |
| `StOriel_Hub.lua` | v19 | v18 + 性能：主循环按需降频（没开功能 0.35s 醒一次、开了 0.10s）、一次取角色不重复 FindFirstChildOfClass、破解循环空闲 1.5s、WindUI 本地缓存 `xloy_WindUI_cache.lua`（首次下载后复用，省 1.3MB/次） |
| `StOriel_Focus.lua` | v6 | v5 + wrapper 里 `getnamecallmethod()` 加 pcall 保护、去掉「错误 100 次后停止抓包」的门控；其余同 v5 |
| `StOriel_Probe.lua` | v12 | v11 + wrapper 里 `getnamecallmethod()` 加 pcall 保护、去掉「错误 100 次后停止抓包」的门控 |
| `StOriel_Target.lua` | v3 | v2 + 防漏抓：按 remote 实例名匹配（修 ChangeMoney label bug）、入站挂全部 RemoteEvent/UnreliableEvent、verb 藏 table/移位也认（ALL_VERBS）、运行期新增 remote 自动纳入、错误不再停止抓包、去重上限放宽到 24/500、长 payload 不截断、RET 带 verb、启动清空旧日志 |
| `StOriel_StaminaDiag.lua` | v3 | v2 + Framework.Core / Framework.Character 模块探查（require 返回表键、getsenv 数字键与相关键、函数 upvalue 里带 stamina 的）+ TRACE：临时 hook `__namecall` 抓一次游戏自己发的 `setStaminaOrFood`，打印完整调用栈的帧与每帧函数 upvalue 名/类型/值（定位真正存体力的变量）；trace 写 `抓包数据/StOriel_stamina_trace.txt` |
| `StOriel_CatchAll.lua` | v2 | 全量抓包 + **自动跳过已抓过的**：默认用 KNOWN_VERBS（Probe 实测名单 100+ verb）/ AccessData / 噪声 remote 过滤，名单外的新 verb、新 remote 全抓且不去重；面板「跳已抓:开/关」可切换成全抓；4MB 分卷 + `_verbs.txt` 汇总；队列上限 4000 行超了丢最旧并计数；自带 Stealth |
| `xloy_Grab.lua` | v1.0.1 | 运行时加载 mrkfqqwee/QuanNengZhuaQu 3.2.81/11.lua（全能抓取工具 3.2.82）并打补丁：品牌改 xloy 全能抓包 / 自动加载 Stealth / 默认跳过 StOriel 已知协议（出站+入站+namecall 快路径）/ 启动提示带反作弊状态；首次下载 9.8MB 后缓存 `xloyGrab_base_3.2.82.lua`；v1.0.1 加缓存锚点校验，缓存损坏/原版更新时自动重下 |
| `StOriel_ACScan.lua` | v1.2 | v1.1 + 扫描时每 120 个实例让出一帧（大游戏不卡死） |
| `StOriel_ACScan.lua` (v1.1 留档) | v1.1 | v1 + 关键词补充: getgenv/hookfunction/hookmetamethod/getrawmetatable/getconnections/getscriptbytecode/getsenv/executor/synapse/delta/windui/screengui/storiel/grabkit (查客户端反作弊是不是在扫执行器痕迹或界面) |
| `StOriel_Missing.lua` | v1.2 | v1.1 + 调用者(脚本:行)只在真正记录时才计算（被去重跳过的不再白算，全抓更顺）；verbs 汇总文件只在有变化时写；动态修改 `cfg.allowName` 立即生效 |
| `StOriel_Missing.lua` (v1.1) | v1.1 | v1 + 全抓模式过滤高频噪声 verb（charRot/charPivotTo/setStaminaOrFood/propertyListener/walkBlend/humFloor/tween/emit/ragdoll 等 20 个）+ 「清空」往日志写 `-- [MARK]` 时间标记 |
| `StOriel_Missing.lua` (v1) | v1 | 缺口协议专项抓包：MISS 清单（PlayerFunc handcuff/hackingMinigame/hideCharacterLocation/talkToMission、PlayerEvent takeDamage/questCompleted/questFastTravel/弹药相关/bullet/damage/ragdoll、整条 ChangeMoney）+ NEW（名单外 verb）+ NEWR（陌生 remote）；出站+入站+InvokeServer返回值；每条带调用者 `getcallingscript`/debug 栈；生成可直接粘贴的调用代码（`StOriel_missing_code.txt` + 面板复制代码）；「缺口/全抓」切换；自带 Stealth |
| `StOriel_AllInOne.lua` | v10 | Stealth v9 + Hub v19 两段合并（不含抓包器，Hub 内容以 scripts 最新为准） |

## 许可

MIT，见 [LICENSE](LICENSE)。
