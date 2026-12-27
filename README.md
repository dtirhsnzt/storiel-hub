# xloy · 圣奥里 (StOriel) 工具集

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

v6 新功能缺协议时，单独加载定向抓包器（只抓没抓过的部分）：

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/scripts/StOriel_Focus.lua"))()
```

## 文件结构

```
.
├── loader/
│   └── StOriel_Loader.lua      xloy Loader v3（WindUI 窗口，标题 xloy）
├── scripts/
│   ├── StOriel_Stealth.lua     反作弊绕过层 v4
│   ├── StOriel_Hub.lua         功能面板 v6（WindUI，扩展版）
│   ├── StOriel_Probe.lua       抓包器 v7（原生 UI + 形状通道）
│   └── StOriel_Focus.lua       定向抓包器 v1（只抓 v6 新功能缺的协议）
├── dist/
│   └── StOriel_AllInOne.lua    三件套合并版（由 tools/build_allinone.py 生成）
├── tools/
│   └── build_allinone.py       重新生成 dist（Python 3，无第三方依赖）
├── tools/github-workflow-build.yml   GitHub Actions 模板（复制到 .github/workflows/build.yml 启用）
├── bootstrap.lua               一行启动模板
└── LICENSE                     MIT
```

## 用法一：Loader（推荐）

先把这个仓库上传到 GitHub（见下方「上传步骤」），然后在手机 / PC 执行器里粘 `bootstrap.lua` 那两行（把 `<USER>/<REPO>` 换成你的用户名和仓库名）：

```lua
getgenv().StOrielLoaderCfg = { github = "<USER>/<REPO>" }
loadstring(game:HttpGet("https://raw.githubusercontent.com/<USER>/<REPO>/main/loader/StOriel_Loader.lua"))()
```

或者直接把 `loader/StOriel_Loader.lua` 第 32 行的 `github = ""` 改成 `github = "用户名/仓库名"` 再上传，之后启动只需要一行：

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/<USER>/<REPO>/main/loader/StOriel_Loader.lua"))()
```

启动后点屏幕上的 `● ST LOADER` 胶囊展开面板，点「启动 Stealth+Hub」。
面板结果栏变绿 / 控制台打印 `[Loader] 启动: [OK] 脚本加载成功 | [OK] Stealth  [OK] Hub`，
同时系统通知条弹出「StOriel 脚本加载成功」。失败时结果栏变红、通知条弹「脚本加载失败」，并写出哪个模块、什么原因。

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
唯一全局记录：`getgenv().StOrielAllInOne = { ok, stealth, hub, probe }`。

## Loader 面板

| 控件 | 作用 |
|---|---|
| `● ST LOADER` 胶囊 | 拖动移位；单击展开/收起（带缩放动画） |
| 标题栏 | 拖动面板 |
| 右下 `◢` | 拖拽改面板大小 |
| 启动 Stealth+Hub | 全卸旧实例 → 按序装 Stealth、Hub |
| 全部 (含 Probe) | Stealth、Hub、Probe 顺序全装 |
| 只加 Probe | 只重启 Probe，不动正在跑的 Stealth/Hub |
| 检测源文件 | 报告远程源与三个文件各在哪个路径读到（`无` = 没找到） |
| 全部卸载 | 按 Probe → Hub → Stealth 卸载（保留加载器界面） |
| 刷新状态 | 刷新 `Stealth:ON/OFF  Hub:ON/OFF  Probe:ON/OFF` |

## Loader 配置（CFG）

| 字段 | 默认 | 说明 |
|---|---|---|
| `github` | `""` | `"用户名/仓库名"`，启用 GitHub raw 源：`.../<branch>/scripts/<文件>` |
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
| `StOriel_Loader.lua` | v3 | UI 换成 WindUI（窗口标题 xloy + 悬浮按钮），保留 raw/jsDelivr 回退、外部 CFG 覆盖、成功/失败 Notify + 系统通知 |
| `StOriel_Stealth.lua` | v4 | 两级告警确认、名字规则收紧+放行名单、链式传送修复、GameRules 全字段降级 |
| `StOriel_Hub.lua` | v6（标题改 `xloy`） | v5 基础 + 扩展页签（全提示触发/自动清零通缉/无限弹药/自动逃跑/自动停手/防AFK）、玩家传送、收藏点跨会话、FPS/坐标 HUD、玩家血量 ESP、一键买齐工具、F6–F9 热键、远程加载 Probe/Focus |
| `StOriel_Focus.lua` | v1 | 定向抓包：只记 ChangeMoney / FOCUS 表 verb / 新 verb / 新 remote，其余已抓过的自动跳过；写 `抓包数据/StOriel_focus.log` |
| `StOriel_Probe.lua` | v7 | 形状通道 `[SHAPE]` + `[NEW]`、去重、分块落盘多路径回退 |
| `StOriel_AllInOne.lua` | v1 | 三段 pcall 合并、明确成功/失败提示 |

## 许可

MIT，见 [LICENSE](LICENSE)。
