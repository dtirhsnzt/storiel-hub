# xloy付费版 · 圣奥里 (StOriel) 工具集

仓库：<https://github.com/dtirhsnzt/storiel-hub>

Roblox 游戏「圣奥里 / StOriel」（PlaceId `104841616983113`）的三件套 + 加载器。
协议来自 12-22 ~ 12-26 的抓包整理；未在抓包里验证过的参数在脚本注释和界面里标了「实验」。

**最快上手**（执行器里直接粘这一行，加载器已内置本仓库 `github = "dtirhsnzt/storiel-hub"`）：

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/loader/StOriel_Loader.lua"))()
```

或一次加载三件套（合并版）：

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

## 文件结构

```
.
├── loader/
│   └── StOriel_Loader.lua      xloy Loader v4（WindUI 窗口，标题 xloy）
├── secure_loader/
│   └── StOriel_SecureLoader.lua  xloy 授权加载器 v1（卡密 + 设备绑定 + Worker 下发混淆脚本）
├── worker/
│   ├── worker.js               Cloudflare Worker（/login /script /admin/*）
│   ├── bundle.js               自动生成的混淆脚本包（build_secure.py）
│   ├── wrangler.toml / package.json / test_local.mjs
├── secure_dist/                build_secure.py 生成的混淆产物 + manifest.json
├── scripts/
│   ├── StOriel_Stealth.lua     反作弊绕过层 v5
│   ├── StOriel_Hub.lua         功能面板 v14（WindUI，xloy付费版）
│   ├── StOriel_Probe.lua       抓包器 v11（原生 UI + 形状通道）
│   ├── StOriel_Focus.lua       定向抓包器 v5（只抓还没确认的协议）
│   └── StOriel_Target.lua      8 项专项抓包器 v1（出站+入站+返回, 抓 8 组未确认协议）
├── dist/
│   └── StOriel_AllInOne.lua    三件套合并版（由 tools/build_allinone.py 生成）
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
| `StOriel_Stealth.lua` | v6 | v5 + 修复 setStaminaOrFood/ragdoll/starving/tired 限频（0.05s），体力锁 100 不再被限频吞掉往下掉 |
| `StOriel_Hub.lua` | v14 | 「上车」改「召唤车辆到身边/召唤并上车」(最近载具 PivotTo 到角色旁) + 辅助页（自动治疗 MedicKit / 自动翻车 Unflip / 被铐被关自动挣脱 / 自动打爆追兵轮胎 damage.targetTire）+ 自动补油升级 refuel+stopRefuel + 伤害倍率输入 + focusCamera 按钮；其余同 v13 |
| `StOriel_Focus.lua` | v5 | FOCUS 只留未确认项（wantedPointsReason / takeDamage / hideCharacterLocation / handcuff / hackingMinigame）+ ChangeMoney + 新 verb/remote；新增已抓 verb 进排除表；其余同 v4 |
| `StOriel_Probe.lua` | v11 | 与 v10 相同 + 把 21:39~21:54 新抓到的 platform/focusCamera/stopRefuel/getTrackedPrompts/firstTimeSpawn/stopRespawnCharacter/sit/refuel 加入排除表 |
| `StOriel_Target.lua` | v1 | 8 项专项抓包器：只盯 wantedPointsReason / handcuff / hackingMinigame / hideCharacterLocation / 弹药相关 / ChangeMoney / takeDamage / questCompleted+questFastTravel，出站+入站+RET，自动加载 Stealth，写 `抓包数据/StOriel_target.log` |
| `StOriel_AllInOne.lua` | v3 | Stealth v6 + Hub 主脚本两段合并（不含抓包器，Hub 内容以 scripts 最新为准） |

## 许可

MIT，见 [LICENSE](LICENSE)。
