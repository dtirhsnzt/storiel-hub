--[[
    xloy AllInOne v11 · 圣奥里 (StOriel) 主脚本合并版 (单次粘贴 / 单次 loadstring)
    内置顺序: Stealth v9.1 (反作弊绕过) → Hub v19 (功能面板); 抓包器 Probe/Focus 单独使用
    用法: 整段粘贴执行; 或 loadstring(game:HttpGet(".../dist/StOriel_AllInOne.lua"))()
    两段各自 pcall 包裹: 一段报错不拖死另一段, 重跑先按栈顶到底卸旧实例, 不叠 hook
    结束提示: "[AllInOne] 脚本加载成功" 或 "[AllInOne] 脚本加载失败 | Stealth=.. Hub=.."
    卸载: getgenv().StOrielHub.destroy() / getgenv().StOrielStealth.destroy()
    抓包器/诊断 (Probe/Focus/Target/CatchAll/Missing/ACScan/StaminaDiag) 单独执行, 不包含在本文件内
    本文件由 tools/build_allinone.py 自动生成, 改代码请改 scripts/ 下对应文件后重新生成
]]

local function __upG()
    if type(getgenv) == "function" then
        local ok, g = pcall(getgenv)
        if ok and type(g) == "table" then return g end
    end
    return _G
end

-- 重跑先卸旧三件套: Probe → Hub → Stealth (按 hook 栈从上往下, 防止 __namecall 链越叠越长)
do
    local g = __upG()
    for _, tag in ipairs({ "StOrielHub", "StOrielStealth" }) do
        local api = g[tag] or rawget(_G, tag)
        if type(api) == "table" and type(api.destroy) == "function" then
            pcall(api.destroy)
        end
    end
end
task.wait(0.3)

-- ======================= part 1/2: StOriel_Stealth.lua (StOrielStealth) =======================
local __ok1, __err1 = pcall(function()
--[[
    StOriel Stealth v9.1 · 圣奥里 (StOriel) 反检测 / 反作弊绕过层
    运行环境: 任意 Roblox Lua 执行器; 与 StOriel_Hub 可同时运行 (namecall 链式叠加)
    建议加载顺序: 先 Stealth, 再 Hub, 最后 Probe(可选) —— 卸载 Hub 时 Hook 会回落到 Stealth

    五件事:
      1. 掐上报: ReportGoogleAnalyticsEvent 全部吞掉; 名字/父级带 anti cheat report flag detect
         watch audit analytic guard exploit 的 remote 出站一并吞掉 (运行时判定+缓存, 新建 remote 也拦得住)
      2. 本地降级: ReplicatedStorage.Modules.GameRules.antiCheat -> false
      3. 人类化: 只对执行器线程发起的 FireServer 限频+抖动; 游戏正常交互一个不拦
      4. 传送: charPivotTo 单次超过 maxTeleport 时拆成多段短跳 (每跳 ≤ 450 studs, 随机间隔),
         不再整段拒绝; 拆不了或链还没走完时才丢
      5. 告警: 入站文本(含一层嵌套表)出现检测字样; 强词(kicked/exploit detected)立刻确认,
         弱词(anticheat/auto-ban 等公告常见词) 8 秒内二次命中才确认, 防欢迎公告误触 → 自动关 Hub 开关
      6. 可选: freezeLocalAC=true 时把 PlayerScripts/ReplicatedFirst 里名字可疑的 LocalScript 置 Disabled
    v5 修复: 装 hook 前先确认 __namecall 真是函数(否则拒绝安装, 走 hookmetamethod 兜底, 避免旧值
             nil 导致全游戏方法调用返回 nil); 传送链步数封顶 60 段; 告警文本递归两层; Unreliable
             事件不再用 IsA 过滤; 告警关 Hub 只改布尔开关; 传送链中止可恢复
    v6 修复: setStaminaOrFood / ragdoll / starving / tired 限频从 0.3~0.8s 放宽到 0.05s,
             允许 Hub 的 10Hz 体力锁/防布娃娃回写通过(之前被限频吞掉导致体力锁 100 仍往下掉)
    v7 修复: wrapper 里 getnamecallmethod() 改为 pcall 保护; 多层 hook 叠加/手机执行器上
             该方法抛错或返回 nil 时直接放行原调用, 不再让 PlayerFunc 调用报错(玩法按钮失效)
    v8 稳化(按实测不稳原因逐条修):
       1) 名字可疑拦截只对执行器线程生效, 游戏自身的 remote 一律不动(以前 report/flag 类
          正常 remote 被误吞会弄坏游戏功能); GA 上报仍然无条件吞
       2) 告警后不再静默丢包(quietAfterAlert 默认 0), 也不再一刀切关全部开关, 只关
          自动开火/传送/刷钱等危险项, 移动/ESP 等保持原样
       3) 没有 checkcaller 的执行器不再"全限"(会把游戏自身调用也限频吞掉), 改为只观察
       4) 限频 gaps 放宽起手类调用 (equipItem/modifyInventory/quest*/bullet 等),
          避免装备/交互调用被静默吞掉导致"点了解码没反应"
       5) hook watchdog: 每 2 秒检查, __namecall 被还原成原函数且 15 秒无调用时自动重装
    v9 强化(全部问题一次修):
       1) namecall 快路径: 90%+ 的调用(非 PE/PF/UE、非 GA、非可疑名 remote)直接放行,
          不再对每次方法调用都 pcall(getnamecallmethod) —— 手机/多层 hook 下明显更轻, 减少异常与卡顿
       2) 可疑 remote 动态名单: 启动扫描 + DescendantAdded 新出现的可疑名 remote 自动纳入
       3) 界面名伪装 hideUiNames: 每 2 秒扫 PlayerGui / gethui() / CoreGui 的 ScreenGui,
          名字含 storiel/xloy/grabkit/windui/kavo/rayfield/exploit/cheat/hack 等的改成 UI_xxxxxx
          (只改名, 不影响脚本用引用操作自己的界面)
       4) 状态里可看 uiRenamed; 关闭伪装设 cfg.hideUiNames = false
    v9.1: watchRemote 改成直接读 ClassName/Name 属性(不再每次 3 个 pcall 闭包),
          DescendantAdded 高频触发时也不拖累; 启动扫描同样走 pcall 兜底
    卸载: _G.StOrielStealth.destroy()
]]

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local LP = Players.LocalPlayer

-- 重复执行先卸载上一份, 防止双 hook 双计数
if type(getgenv) == "function" then
    pcall(function()
        local old = getgenv().StOrielStealth
        if type(old) == "table" and type(old.destroy) == "function" then old.destroy() end
    end)
end
if type(_G.StOrielStealth) == "table" and type(_G.StOrielStealth.destroy) == "function" then
    pcall(_G.StOrielStealth.destroy)
end

local Remote = RS:WaitForChild("Remote", 15)
if not Remote then
    warn("[Stealth] 没等到 ReplicatedStorage.Remote, 先进游戏")
    return
end
local PE = Remote:WaitForChild("PlayerEvent")
local PF = Remote:WaitForChild("PlayerFunc")
local UE = Remote:WaitForChild("UnreliableEvent")

local CFG = {
    blockReportGA   = true,   -- 吞 ReportGoogleAnalyticsEvent
    blockSuspicious = true,   -- 吞名字可疑的 remote 出站
    downgradeRules  = true,   -- 本地 GameRules.antiCheat = false
    humanize        = true,   -- 限频 + 抖动
    onlyExecutor    = true,   -- true=只限执行器线程的调用(不动游戏本身), false=全限
    autoStopOnAlert = true,   -- 可疑检测消息 → 只关危险开关(见 DANGER_SWITCHES)
    quietAfterAlert = 0,      -- v8: 告警后不再静默丢包(置 0)。想用旧行为可设 15
    noCheckcallerAssumeExec = false, -- 没有 checkcaller 时是否仍当成执行器(默认否=只观察不拦不压, 不伤游戏)
    hookWatchdog    = true,   -- v8: __namecall 被还原时自动重装
    watchdogSilence = 15,     -- v8: 多久没有 wrapper 调用就认为 hook 掉了(秒)
    maxTeleport     = 500,    -- charPivotTo 单段上限 (studs)
    tpChain         = true,   -- 超距传送拆成多段短跳而不是直接拒绝
    hopDelay        = 0.35,   -- 短跳间隔(秒), 实际乘 0.9~1.1 抖动
    alertWindow     = 8,      -- 弱告警词二次确认窗口(秒)
    allowName       = {},     -- 放行名单: remote 名/父级名含这些子串时永不按可疑名拦截
    freezeLocalAC   = false,  -- true=禁用本地名字可疑的 LocalScript (可能被服务端心跳发现, 默认关)
    hideUiNames     = true,   -- v9: 把自己/执行器的 ScreenGui 名字伪装成 UI_xxxxxx (防游戏扫 PlayerGui/CoreGui 找外挂界面)
    -- 收紧后的可疑名: 去掉 anti/guard/watch/ban 这类过宽词, 避免误伤 Bank/bodyguard 等正常 remote
    suspiciousName  = {
        "anticheat", "anti_cheat", "anti-cheat", "cheat",
        "exploit", "report", "audit", "analytic",
        "detect", "watchdog", "autoban", "moderat",
        "flag", "kicked", "banplayer", "banuser", "bansystem",
    },
    warnOnBlock     = true,  -- 第一次拦某个 remote 时 warn 一次名字, 便于发现误伤
    alertWords      = {
        "anticheat", "anti-cheat", "anti cheat", "exploit detected",
        "suspicious behavior", "you have been kicked", "auto-ban", "autoban",
    },
    -- 强词: 命中即确认 (明确针对本机的踢出/检测提示); 其余词需窗口内二次命中
    strongAlert     = {
        ["exploit detected"] = true,
        ["you have been kicked"] = true,
    },
    -- 每 verb 最小间隔(秒), 实际乘 0.8~1.2 抖动。只作用于执行器线程的 FireServer
    -- v8 放宽起手/连发类: 装备、背包、任务、子弹、伤害 — 否则 Hub 的连续操作会被静默吞掉
    gaps = {
        charPivotTo      = 0.25,
        interacted       = 0.10,
        bullet           = 0.05,
        damage           = 0.05,
        charRot          = 0.05,
        -- 体力/饥饿锁与防布娃娃由 Hub 每 0.1s 回写, 这里必须放行 10Hz 否则锁 100 会往下掉
        setStaminaOrFood = 0.05,
        questCompleted   = 0.25,
        questFastTravel  = 0.35,
        equipItem        = 0.08,
        modifyInventory  = 0.15,
        ragdoll          = 0.05,
        starving         = 0.05,
        tired            = 0.05,
        -- handcuff 是 PlayerFunc.InvokeServer, 这里只限 FireServer, 不列
        vehicle          = 0.08,
    },
}

local STAT = {
    blocked      = 0,    -- 被吞的 remote 调用
    throttled    = 0,    -- 被限频丢掉的调用
    tpBlocked    = 0,    -- 超距被拦的 charPivotTo
    tpChained    = 0,    -- 被拆成短跳的传送次数
    quietDropped = 0,    -- 告警静默期间被拦下的调用
    alerts       = 0,    -- 已确认的告警次数
    alertHits    = 0,    -- 命中词的总次数(含未确认的)
    lastAlert    = "",
    blockedBy    = {},   -- [名字] = 次数
    throttledBy  = {},   -- [verb] = 次数
    rulesTouched = false,
    scriptsOff   = 0,    -- freezeLocalAC 关掉的脚本数
    hookMode     = "none",
    hookReinstalls = 0,  -- v8: watchdog 自动重装次数
    uiRenamed    = 0,    -- v9: 被改名的外挂 ScreenGui 次数
}

local alive = true
local oldNamecall = nil
local hookedNamecall = nil
local baseNamecall = nil      -- v8: 首次安装前 mt.__namecall 的原值, watchdog 用它判断是否被还原
local lastCallAt = os.clock() -- v8: wrapper 最近一次被调用的时间
local hookOK = false
local tpBusy = false
local tpInternal = false -- 链式短跳期间为 true, 让 wrapper 直接放行
local quietUntil = 0    -- 告警后静默截止时间
local verdict = setmetatable({}, { __mode = "k" })       -- [Instance] = 名字可疑缓存(弱键, 不拴住实例)
local warnedBlock = setmetatable({}, { __mode = "k" })   -- 首次拦截已提示
local lastAt = {}       -- [verb] = 下次允许时间
local lastAlertAt = -1e9
local pendingAlert = { at = -1e9, count = 0 }   -- 弱词二次确认状态
local alertPat = nil    -- 告警词合并正则, 首次用时构建

-- ================= 白名单 & 名字判定 =================

local PROTECT = {}
PROTECT[PE] = true
PROTECT[PF] = true
PROTECT[UE] = true
for _, n in ipairs({ "ChangeMoney", "AccessData" }) do
    local r = Remote:FindFirstChild(n)
    if r then PROTECT[r] = true end
end

local GA = RS:FindFirstChild("ReportGoogleAnalyticsEvent", true)

local function nameSuspicious(name)
    if type(name) ~= "string" or name == "" then return false end
    local l = name:lower()
    for _, kw in ipairs(CFG.suspiciousName) do
        if l:find(kw, 1, true) then return true end
    end
    return false
end

-- 放行名单: 名字含 allowName 任一子串就不拦 (误伤补救用)
local function nameAllowed(name)
    if type(name) ~= "string" then return false end
    if #CFG.allowName == 0 then return false end
    local l = name:lower()
    for _, kw in ipairs(CFG.allowName) do
        if kw ~= "" and l:find(tostring(kw):lower(), 1, true) then return true end
    end
    return false
end

-- 返回: 是否拦截, 记账用的名字
-- isExec: 是否执行器线程发起的调用。v8 起非执行器调用只可能被 GA 规则吞,
-- 名字规则不碰游戏自身 remote (以前 report/flag/moderat 类正常 remote 会被误吞弄坏玩法)
local function shouldBlock(self, isExec)
    if self == GA then
        if CFG.blockReportGA then return true, "ReportGoogleAnalyticsEvent" end
        return false   -- GA 开关关掉后不再吃名字规则, 否则 ReportGA 会被 report/analytic 再次命中
    end
    if not isExec then return false end
    if not CFG.blockSuspicious then return false end
    if PROTECT[self] then return false end
    local v = verdict[self]
    if v == nil then
        local nm, pm = "", ""
        pcall(function() nm = tostring(self.Name or "") end)
        pcall(function() pm = tostring(self.Parent and self.Parent.Name or "") end)
        v = not (nameAllowed(nm) or nameAllowed(pm)) and (nameSuspicious(nm) or nameSuspicious(pm))
        pcall(function() verdict[self] = v end)
    end
    if v then
        local nm = "?"
        pcall(function() nm = tostring(self.Name or "?") end)
        if CFG.warnOnBlock and not warnedBlock[self] then
            warnedBlock[self] = true
            warn("[Stealth] 拦截名字可疑的 remote 出站: " .. nm .. " (父级 " .. tostring(self.Parent and self.Parent.Name) .. ")")
        end
        return true, nm
    end
    return false
end

-- v9: 快路径判定表 —— 只有 我们的 remote / GA / 名字可疑的 remote 才需要进 getnamecallmethod;
--     其它 90%+ 的 namecall 直接放行, 不再每次调用都 pcall(getnamecallmethod)
local WATCH = {}
-- 直接读属性(不套 pcall 闭包); 调用方统一 pcall(watchRemote, d) 兜底
local function watchRemote(d)
    if d == nil then return false end
    if PROTECT[d] or d == GA then return false end
    local cn = d.ClassName
    if cn ~= "RemoteEvent" and cn ~= "RemoteFunction" and cn ~= "UnreliableRemoteEvent" then return false end
    local nm = d.Name
    if type(nm) ~= "string" then nm = "" end
    local par = d.Parent
    local pm = ""
    if par then
        local pn = par.Name
        if type(pn) == "string" then pm = pn end
    end
    if (nameSuspicious(nm) or nameSuspicious(pm)) and not (nameAllowed(nm) or nameAllowed(pm)) then
        WATCH[d] = true
        return true
    end
    return false
end

local scanCount = 0
for _, d in ipairs(RS:GetDescendants()) do
    local okw, hit = pcall(watchRemote, d)
    if okw and hit then scanCount = scanCount + 1 end
end

local checkCallerFn = type(checkcaller) == "function" and checkcaller or nil
local function fromExecutor()
    if not CFG.onlyExecutor then return true end
    if not checkCallerFn then
        -- v8: 没 checkcaller 无法分辨来源; 旧行为"全限"会把游戏自身调用也压掉(表现时好时坏),
        -- 现在默认只观察放行; 想恢复旧行为把 noCheckcallerAssumeExec 设为 true
        return CFG.noCheckcallerAssumeExec == true
    end
    local ok, v = pcall(checkCallerFn)
    if ok then return v == true end
    return false
end

-- ================= 本地改写 GameRules =================

local function downgradeRules()
    local ok, res, why = pcall(function()
        local mods = RS:FindFirstChild("Modules")
        local gr = mods and mods:FindFirstChild("GameRules")
        if not gr then return nil, "no GameRules" end
        local t = require(gr)
        if type(t) ~= "table" then return nil, "not a table" end
        local hit = 0
        -- 所有名字含 anticheat 的布尔字段一律置 false (antiCheat / antiCheatEnabled / anti_cheat ...)
        for k, v in pairs(t) do
            if type(k) == "string" and type(v) == "boolean" and k:lower():find("anticheat", 1, true) then
                t[k] = false
                hit = hit + 1
            end
        end
        if hit > 0 then return true end
        return nil, "no anticheat field"
    end)
    if ok and res == true then
        STAT.rulesTouched = true
        print("[Stealth] GameRules.antiCheat -> false (本地)")
    elseif ok and res == "already" then
        STAT.rulesTouched = true
    else
        print("[Stealth] GameRules 改写跳过:", tostring(res), tostring(why))
    end
end

-- 可选: 把本地名字可疑的 LocalScript 直接禁用 (默认关, 需要 CFG.freezeLocalAC = true)
local function freezeAntiCheatScripts()
    if not CFG.freezeLocalAC then return 0 end
    local n = 0
    local function scan(root)
        if not root then return end
        pcall(function()
            for _, d in ipairs(root:GetDescendants()) do
                if (d:IsA("LocalScript") or d:IsA("Script")) and nameSuspicious(d.Name) then
                    local ok = pcall(function() d.Disabled = true end)
                    if ok then n = n + 1 end
                end
            end
        end)
    end
    scan(LP:FindFirstChild("PlayerScripts"))
    pcall(function() scan(game:GetService("ReplicatedFirst")) end)
    STAT.scriptsOff = n
    return n
end

-- ================= 入站告警 =================

local function stopHub()
    local h = rawget(_G, "StOrielHub")
    if not h and type(getgenv) == "function" then
        pcall(function() h = getgenv().StOrielHub end)
    end
    if h and type(h.state) == "table" then
        for k, v in pairs(h.state) do
            if k ~= "showHud" and type(v) == "boolean" then h.state[k] = false end
        end
        return true
    end
    return false
end

-- v8: 告警只关「危险开关」(主动攻击/瞬移/刷钱), 移动/ESP/辅助类不动, 避免一报警全盘失效
local DANGER_SWITCHES = {
    "autoFire", "autoAim", "autoTire", "autoWanted", "autoEvade", "autoFlee",
    "farm", "autoHack", "crackAll", "steal", "autoATM", "autoCash",
    "interactAll", "autoInteract",
}
local function stopDanger()
    local h = rawget(_G, "StOrielHub")
    if not h and type(getgenv) == "function" then
        pcall(function() h = getgenv().StOrielHub end)
    end
    if h and type(h.state) == "table" then
        local n = 0
        for _, k in ipairs(DANGER_SWITCHES) do
            if h.state[k] == true then
                h.state[k] = false
                n = n + 1
            end
        end
        return n
    end
    return 0
end

local function alertPattern()
    if alertPat then return alertPat end
    local esc = {}
    for i, kw in ipairs(CFG.alertWords) do
        esc[i] = kw:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1")
    end
    alertPat = table.concat(esc, "|")
    return alertPat
end

-- 两级确认: 强词立刻算, 弱词 8 秒内第二次命中才算, 防服务器公告/聊天文本误触
local function alert(word, text)
    STAT.alertHits = STAT.alertHits + 1
    local reason = word .. " | " .. tostring(text):sub(1, 80)
    STAT.lastAlert = reason
    local now = os.clock()

    local confirmed = CFG.strongAlert[word] == true
    if not confirmed then
        if now - pendingAlert.at <= CFG.alertWindow then
            pendingAlert.count = pendingAlert.count + 1
        else
            pendingAlert.count = 1
        end
        pendingAlert.at = now
        if pendingAlert.count >= 2 then confirmed = true end
    end

    if not confirmed then
        warn("[Stealth] 疑似检测文本(待二次确认): " .. reason)
        return
    end
    pendingAlert.count = 0

    if now - lastAlertAt < 3 then return end   -- 3 秒内同批只处理一次
    lastAlertAt = now
    STAT.alerts = STAT.alerts + 1

    local qa = tonumber(CFG.quietAfterAlert) or 0
    if qa > 0 then
        quietUntil = math.max(quietUntil, now + qa)
    end
    warn("[Stealth] 触发告警: " .. reason ..
        (qa > 0 and (" -> 静默 " .. qa .. "s") or " -> 不静默(只关危险开关)"))
    if CFG.autoStopOnAlert then
        local n = stopDanger()
        if n > 0 then
            warn("[Stealth] 已关闭 " .. n .. " 个危险开关 (自动开火/瞬移/刷钱类; 界面按钮外观不同步, 手动重开即可)")
        end
    end
end

local function scanText(s)
    if type(s) ~= "string" or #s < 8 then return end
    local l = s:lower()
    if not l:find(alertPattern()) then return end   -- 一次正则预筛, 未命中就结束
    for _, kw in ipairs(CFG.alertWords) do
        if l:find(kw, 1, true) then
            alert(kw, s)
            return
        end
    end
end

local function scanValue(v, depth)
    if type(v) == "string" then
        scanText(v)
    elseif depth > 0 and type(v) == "table" then
        for _, x in pairs(v) do
            if type(x) == "string" then
                scanText(x)
            elseif type(x) == "table" and depth > 1 then
                scanValue(x, depth - 1)   -- 再往里一层, 防远端把文本包在子表里
            end
        end
    end
end

local stealthConns = {}
local function bindAlert(remote)
    pcall(function()
        stealthConns[#stealthConns + 1] = remote.OnClientEvent:Connect(function(...)
            local args = table.pack(...)
            for i = 1, args.n do
                scanValue(args[i], 2)
            end
        end)
    end)
end
bindAlert(PE)
if UE then bindAlert(UE) end   -- UnreliableRemoteEvent 不是 RemoteEvent 子类, 直接挂, pcall 兜底

-- v9: 运行期新出现的可疑名 remote 也立刻纳入快路径判定表(WATCH)
pcall(function()
    local c = game.DescendantAdded:Connect(function(d)
        if not alive then return end
        pcall(watchRemote, d)
    end)
    stealthConns[#stealthConns + 1] = c
end)

-- ================= 传送拆段 =================

local MAX_STEPS = 60   -- 单次传送最多拆 60 段 (~2700 studs), 再多直接拒绝防递归刷屏

local function handleTeleport(cf, charArg, idArg)
    if tpBusy then
        STAT.throttledBy["charPivotTo"] = (STAT.throttledBy["charPivotTo"] or 0) + 1
        return false
    end
    local c = nil
    if typeof(charArg) == "Instance" and charArg:IsA("Model") then c = charArg end
    if not c then c = LP.Character end
    local root = c and (c:FindFirstChild("HumanoidRootPart") or c:FindFirstChild("Head"))
    if not root then return true end

    local maxTP = tonumber(CFG.maxTeleport) or 500
    if maxTP < 150 then maxTP = 150 end
    local hopDelay = tonumber(CFG.hopDelay) or 0.35
    if hopDelay < 0.1 then hopDelay = 0.1 end

    local dist = (cf.Position - root.Position).Magnitude
    if dist <= maxTP then return true end

    STAT.tpBlocked = STAT.tpBlocked + 1
    if not CFG.tpChain or type(oldNamecall) ~= "function" then
        STAT.throttledBy["charPivotTo"] = (STAT.throttledBy["charPivotTo"] or 0) + 1
        return false
    end

    local steps = math.ceil(dist / (maxTP * 0.9))
    if steps > MAX_STEPS then
        STAT.throttledBy["charPivotTo"] = (STAT.throttledBy["charPivotTo"] or 0) + 1
        return false
    end

    tpBusy = true
    STAT.tpChained = STAT.tpChained + 1
    local startPos = root.Position
    local targetPos = cf.Position
    local rot = cf.Rotation
    local id = tonumber(idArg) or 0
    local charRef = c

    task.spawn(function()
        local ok, err = pcall(function()
            for i = 1, steps do
                task.wait(hopDelay * (0.8 + math.random() * 0.4))
                if not alive then break end
                if charRef.Parent == nil then break end
                local frac = i / steps
                local p = startPos:Lerp(targetPos, frac)
                local hop = CFrame.new(p) * rot
                id = (id + 1) % 100
                pcall(function() charRef:SetAttribute("CharPivotToId", id) end)
                -- 注意: oldNamecall 只在 hook 回调内有效, 异步里调会丢方法名;
                -- 这里置 tpInternal 走正常 :FireServer, wrapper 见到标志直接放行
                tpInternal = true
                local okHop, hopErr = pcall(function() PE:FireServer("charPivotTo", hop, charRef, id) end)
                tpInternal = false
                if not okHop then error(hopErr) end
            end
        end)
        tpInternal = false   -- 无论如何复位, 防止异常路径卡住整个 wrapper
        tpBusy = false
        if not ok then warn("[Stealth] tp chain: " .. tostring(err)) end
    end)
    return false
end

-- ================= 守卫逻辑 (全包 pcall, 出错绝不炸游戏) =================

local function guard(self, method, ...)
    local isExec = fromExecutor()
    if isExec and os.clock() < quietUntil
        and (self == PE or self == PF or self == UE) then
        STAT.quietDropped = STAT.quietDropped + 1
        return false
    end

    local block, why = shouldBlock(self, isExec)
    if block then
        STAT.blocked = STAT.blocked + 1
        STAT.blockedBy[why] = (STAT.blockedBy[why] or 0) + 1
        return false
    end

    if CFG.humanize and method == "FireServer"
        and (self == PE or self == PF or self == UE) then
        local args = table.pack(...)
        local verb = args[1]
        if type(verb) == "string" then
            if isExec and verb == "charPivotTo" and typeof(args[2]) == "CFrame" then
                if handleTeleport(args[2], args[3], args[4]) == false then
                    return false
                end
            end
            local gap = CFG.gaps[verb]
            if gap and isExec then
                local now = os.clock()
                if now < (lastAt[verb] or 0) then
                    STAT.throttled = STAT.throttled + 1
                    STAT.throttledBy[verb] = (STAT.throttledBy[verb] or 0) + 1
                    return false
                end
                lastAt[verb] = now + gap * (0.8 + math.random() * 0.4)
            end
        end
    end
    return true
end

local function wrapper(self, ...)
    lastCallAt = os.clock()
    if oldNamecall == nil then return nil end
    if tpInternal or not alive then
        return oldNamecall(self, ...)
    end
    -- v9 快路径: 绝大多数 namecall 不是我们的 remote, 也不是可疑名 remote / GA → 直接放行
    if self ~= PE and self ~= PF and self ~= UE and self ~= GA and not WATCH[self] then
        return oldNamecall(self, ...)
    end
    -- getnamecallmethod 在多层 newcclosure 叠加时可能抛错或返回 nil, 出错就直接放行, 绝不炸调用
    local okM, method = pcall(getnamecallmethod)
    if okM and (method == "FireServer" or method == "InvokeServer") then
        local ok, allow = pcall(guard, self, method, ...)
        if ok and allow == false then
            return nil
        end
    end
    return oldNamecall(self, ...)
end

-- ================= 装 hook: raw 元表优先, 失败退 hookmetamethod =================
-- v8: 安装抽成 installRaw, 供 watchdog 在 __namecall 被还原时自动重装
local installRaw
do
    local fn = wrapper
    if type(newcclosure) == "function" then
        local okn, w = pcall(newcclosure, wrapper)
        if okn and type(w) == "function" then fn = w end
    end

    installRaw = function()
        local ok = pcall(function()
            local mt = getrawmetatable(game)
            local prev = mt.__namecall
            if type(prev) ~= "function" then error("__namecall 不是函数, 拒绝安装") end
            oldNamecall = prev
            baseNamecall = prev
            if type(setreadonly) == "function" then setreadonly(mt, false) end
            mt.__namecall = fn
            if type(setreadonly) == "function" then setreadonly(mt, true) end
            hookedNamecall = fn   -- 赋值成功才记, destructive 分支才不会错走
        end)
        return ok
    end

    local ok = installRaw()
    hookOK = ok
    if ok then STAT.hookMode = "raw" end

    if not ok and type(hookmetamethod) == "function" then
        local ok2, old = pcall(function()
            return hookmetamethod(game, "__namecall", function(self, ...)
                return wrapper(self, ...)
            end)
        end)
        if ok2 and type(old) == "function" then
            oldNamecall = old
            hookedNamecall = nil
            hookOK = true
            STAT.hookMode = "hookmetamethod"
        elseif ok2 == false then
            warn("[Stealth] hookmetamethod 失败: " .. tostring(old))
        end
    end
    if not hookOK then warn("[Stealth] __namecall hook 没装上: 吞上报/限频/传送拆段都不会生效, 进游戏再重跑") end
end

-- v8: hook 自检 —— 仅当 mt.__namecall 被还原成安装前的原函数, 且 watchdogSilence 秒内
-- wrapper 一次都没被调用(说明链断了)时重装; 别的脚本正常叠加在我们上面时不会乱动
task.spawn(function()
    while alive do
        task.wait(2)
        if not alive then break end
        if CFG.hookWatchdog and STAT.hookMode == "raw" and hookedNamecall and baseNamecall then
            if os.clock() - lastCallAt >= (tonumber(CFG.watchdogSilence) or 15) then
                local okW, errW = pcall(function()
                    local mt = getrawmetatable(game)
                    if mt.__namecall == baseNamecall then
                        if installRaw() then
                            STAT.hookReinstalls = (STAT.hookReinstalls or 0) + 1
                            lastCallAt = os.clock()
                            print("[Stealth] watchdog: __namecall 被还原, 已自动重装 (#" .. tostring(STAT.hookReinstalls) .. ")")
                        end
                    end
                end)
                if not okW then warn("[Stealth] watchdog: " .. tostring(errW)) end
            end
        end
    end
end)

if CFG.downgradeRules then downgradeRules() end
freezeAntiCheatScripts()

-- ================= v9: 界面名伪装 =================
-- 游戏本地脚本若扫 PlayerGui/CoreGui 找外挂 UI(名字含 storiel/xloy/windui/exploit...), 改掉就找不到
local UI_BAD = {
    "storiel", "xloy", "grabkit", "windui", "kavo", "rayfield", "suzume", "orion",
    "linoria", "exploit", "cheat", "hack", "autofarm", "script hub", "scripthub",
}
local function maskOneGui(g)
    local nm = ""
    pcall(function() nm = tostring(g.Name) end)
    local low = string.lower(nm)
    local hit = false
    for i = 1, #UI_BAD do
        if string.find(low, UI_BAD[i], 1, true) then hit = true break end
    end
    if not hit then return false end
    local newName = "UI_" .. tostring(math.random(100000, 999999))
    local ok = pcall(function() g.Name = newName end)
    if ok then
        STAT.uiRenamed = STAT.uiRenamed + 1
        if STAT.uiRenamed <= 5 then
            print("[Stealth] 界面名伪装: " .. nm .. " -> " .. newName)
        end
    end
    return ok
end

local function maskGuisOnce()
    if not CFG.hideUiNames then return end
    local roots = {}
    local pg = LP:FindFirstChild("PlayerGui")
    if pg then roots[#roots + 1] = pg end
    if type(gethui) == "function" then
        local okh, h = pcall(gethui)
        if okh and h then roots[#roots + 1] = h end
    end
    local okc, cg = pcall(function() return game:GetService("CoreGui") end)
    if okc and cg then roots[#roots + 1] = cg end
    local seen = {}
    for _, root in ipairs(roots) do
        if root and not seen[root] then
            seen[root] = true
            local okk, kids = pcall(function() return root:GetChildren() end)
            if okk and type(kids) == "table" then
                for _, ch in ipairs(kids) do
                    local okG, isGui = pcall(function() return ch:IsA("ScreenGui") end)
                    if okG and isGui then
                        -- 只改名字命中的(游戏自带 ScreenGui 名字不会含这些词)
                        pcall(maskOneGui, ch)
                    end
                end
            end
        end
    end
end

task.spawn(function()
    task.wait(1)
    while alive do
        if CFG.hideUiNames then pcall(maskGuisOnce) end
        task.wait(2)
    end
end)

-- ================= 状态打印 / 接口 =================

task.spawn(function()
    local lastLine = ""
    while alive do
        task.wait(30)
        if not alive then break end
        local line = string.format("blocked=%d throttled=%d tp=%d chain=%d quiet=%d alerts=%d/%d hook=%s reinst=%d",
            STAT.blocked, STAT.throttled, STAT.tpBlocked, STAT.tpChained, STAT.quietDropped,
            STAT.alerts, STAT.alertHits, STAT.hookMode, STAT.hookReinstalls)
        if line ~= lastLine then
            lastLine = line
            print("[Stealth] " .. line)
        end
    end
end)

local API
API = {
    cfg = CFG,
    stat = STAT,
    resetCache = function()
        for k in pairs(verdict) do verdict[k] = nil end
        for k in pairs(warnedBlock) do warnedBlock[k] = nil end
    end,
    destroy = function()
        if not alive then return end
        alive = false
        tpBusy = false
        tpInternal = false
        for _, c in ipairs(stealthConns) do pcall(function() c:Disconnect() end) end
        stealthConns = {}
        if hookedNamecall then
            pcall(function()
                local mt = getrawmetatable(game)
                if type(setreadonly) == "function" then setreadonly(mt, false) end
                if mt.__namecall == hookedNamecall then
                    mt.__namecall = oldNamecall
                end
                if type(setreadonly) == "function" then setreadonly(mt, true) end
            end)
            hookedNamecall = nil
        elseif STAT.hookMode == "hookmetamethod" and type(hookmetamethod) == "function" and oldNamecall then
            pcall(function() hookmetamethod(game, "__namecall", oldNamecall) end)
        end
        task.spawn(function()
            task.wait(0.1)
            if _G.StOrielStealth == API then _G.StOrielStealth = nil end
        end)
        if type(getgenv) == "function" then
            pcall(function()
                local g = getgenv()
                if g.StOrielStealth == API then
                    g.StOrielStealth = nil
                    g.StOrielStealthStatus = nil
                    g.StOrielStealthStop = nil
                    g.StOrielStealthPanic = nil
                end
            end)
        end
        print(string.format("[Stealth] 已卸载 hook=%s blocked=%d throttled=%d tp=%d/%d quiet=%d alerts=%d",
            STAT.hookMode, STAT.blocked, STAT.throttled, STAT.tpBlocked, STAT.tpChained,
            STAT.quietDropped, STAT.alerts))
    end,
}

_G.StOrielStealth = API
if type(getgenv) == "function" then
    pcall(function()
        local g = getgenv()
        g.StOrielStealth = API
        g.StOrielStealthStatus = function()
            return {
                hook = STAT.hookMode, hookReinstalls = STAT.hookReinstalls,
                blocked = STAT.blocked, throttled = STAT.throttled,
                tpBlocked = STAT.tpBlocked, tpChained = STAT.tpChained,
                quietDropped = STAT.quietDropped,
                alerts = STAT.alerts, alertHits = STAT.alertHits, lastAlert = STAT.lastAlert,
                rules = STAT.rulesTouched, scriptsOff = STAT.scriptsOff, uiRenamed = STAT.uiRenamed,
                blockedBy = STAT.blockedBy, throttledBy = STAT.throttledBy,
            }
        end
        g.StOrielStealthStop = function()
            pcall(function() API.destroy() end)
            return true
        end
        -- 紧急刹车: 立刻静默 1 小时 + 关 Hub 开关, 不卸载 (hook 留着挡上报)
        g.StOrielStealthPanic = function(seconds)
            quietUntil = os.clock() + (tonumber(seconds) or 3600)
            local ok = stopHub()
            warn("[Stealth] PANIC: 已静默执行器调用并关闭 Hub 开关 (stopHub=" .. tostring(ok) .. ")")
            return ok
        end
    end)
end

print(string.format("[Stealth] 就绪 v9.1 hook=%s mode=%s 扫描可疑=%d 个 remote GA=%s 链式传送=%s 规则=%s 冻结脚本=%d 界面伪装=%s",
    tostring(hookOK), STAT.hookMode, scanCount, tostring(GA ~= nil),
    CFG.tpChain and "开" or "关", tostring(STAT.rulesTouched), STAT.scriptsOff,
    CFG.hideUiNames and "开" or "关"))
end)

-- ======================= part 2/2: StOriel_Hub.lua (StOrielHub) =======================
task.wait(0.25)
local __ok2, __err2 = pcall(function()
--[[
    StOriel Hub v19 (xloy付费版) · 圣奥里 (StOriel) Roblox 全功能合集 · WindUI (扩展版)
    协议来源: 12-22 ~ 12-26 抓包 + 推理补齐 (未验证项在界面和注释里标了 实验)
    运行环境: 任意 Roblox Lua 执行器 (Delta / Script-Ware / Krnl / Synapse 系), 需 http / loadstring / writefile(可选)
    用法: 进游戏后整段粘贴执行; RightShift 开关窗口
    v7 修复: hook 安装前校验 __namecall(防 nil 毁掉全游戏调用)+hookmetamethod 兜底; crackOne 冷却
             不再被 crackOnce 清零(支持强制参数); 一键买齐三件工具真正能连买(force 放行冷却/开商店
             节流 + 购买轮询确认); gate 冷却表弱键防实例泄漏; World.Buildings 扫描 3s 缓存;
             防 AFK 间隔改固定时间戳; 通缉清零点数 0 保护; 销毁后长任务立即停手
    v8 变更: 抓包器(Probe/Focus)拆出主脚本, 监控页不再内置远程加载入口; 主脚本只保留功能面板
    v9 新增: 移动/基础页签 —— 移速修改 / 跳跃力强化 / 无限跳 / 飞行(多端控向) / 穿墙 Noclip / 全亮 Fullbright,
             关闭或卸载时自动还原, 不残留 BodyVelocity / CanCollide / Lighting 改动
    v10 修复(按 21:39~21:54 Focus 实测抓包):
             bullet 去掉不存在的 plr 字段, 字段精确为 {weaponName, posDestroyX, pos};
             自动开火补发真实 damage 结构 {target, bodyParts={{"Head",1}}, shotCode={原点,方向}, damageFactor=1.5, pos};
             combatMode(bool) / modifyInventory / propertyListener(Fuel,数值) / enterVehicle(char,nil,seat) 确认与实测一致;
             vehicle gearSpeed 实测为数值(如 30.25); Focus 把已确认的 verb 移出重点列表, 下次只抓剩余缺的
    v11 新增: 扩展页「自动躲警察 (autoEvade)」—— 通缉>0 且其他玩家进入危险半径时,
             自动传送到收藏槽里离对方最远的点(没存收藏点则朝反方向随机跳 220 格), 冷却 2s, 不会被重复触发
    v12 新增: 载具「无限油」—— 每 0.25s 把当前载具 Config.Fuel 写满并 propertyListener(Fuel, 数值) 同步服务端
             (按 21:39 实测: propertyListener(NumberValue Fuel, 当前油量)); 另加满油数值滑块, 自动补油改用当前载具的 Fuel
    v13 调整: 去掉「自动吃/吃任意食物」, 改成「食物锁 100」与「体力锁 100」分开两个开关,
             分别发 setStaminaOrFood("stamina",100) / ("food",100), 由 Stealth 0.05s 限频放行 10Hz 回写
    v14 新增: 召唤车辆(把最近载具 PivotTo 到身边并可自动上车, 替换原「上车」按钮); 辅助页:
             自动治疗(MedicKit)/自动翻车(Unflip)/被铐被关自动挣脱(Handcuffs/ArrestedJail/HelpEscape)/
             自动打爆追兵轮胎(damage.targetTire); 自动补油升级为 refuel+stopRefuel 协议; 伤害倍率滑块;
             focusCamera 按钮
    v15 修复: namecall wrapper 的 getnamecallmethod() 加 pcall 保护 —— 多脚本 hook 叠加时
             它抛错/返回 nil 不再让 PlayerFunc 的 InvokeServer 报错(破解电路等交互按钮失效的问题)
    v16 UI: 标题栏右上角三键(仿 WindUI 原生图标键, ButtonsType=Default):
             −  缩放胶囊  -> Window:Close() 收起窗口, 手机/PC 都显示 OpenButton 胶囊, 点胶囊恢复
             □  横向切换  -> 默认 580x460 ↔ 宽扁横屏(屏宽-60, 700~980) x 300, 再点还原并居中
             ×  关闭脚本  -> 卸载 Hub/Stealth; 若由 SecureLoader 加载则连加载器一起卸载并退出
             原来 WindUI 自带 Close/Minimize/Fullscreen 三键已隐藏(其 x 只关窗口不卸载脚本)
    v17 UI: 整体缩小 —— 窗口 580x460 -> 560x430, 触屏缩放 0.82 -> 0.70 (PC 0.85);
             新增 配置 → 界面缩放 滑块 (50%~100%, 5% 步进, 存进 S.uiScale 随配置持久化)
    v18 UI: 不再隐藏 WindUI 自带三键 (− / □ / ×), 改为在原生按钮上盖透明层接管点击:
             − 保持原生 (Window:Close 收起为胶囊, IsPC=false 让 PC 也显示胶囊)
             □ 改横向/还原 (接管 Fullscreen, 不再全屏)
             × 改关闭脚本 (接管 Close, 不再弹确认框只关窗口 -> 卸载 Hub+Stealth+加载器)
             界面缩放默认改为 自动适配设备屏幕 (autoUi=true, 按 ViewportSize 算 0.45~0.95, 旋转屏幕自动重算);
             配置页「自动适配屏幕」开关 + 手动滑块(50~100, 拖动自动关自动)
    v19 性能: 主循环按需降频 —— 没开任何功能时 0.35s 醒一次(有功能才 0.10s 快跑), 主循环一次取角色不重复查;
             破解循环没开破解相关时 1.5s 醒一次; WindUI 本地缓存(xloy_WindUI_cache.lua), 第二次起秒开不再每次拉 1.3MB
    卸载: _G.StOrielHub.destroy()
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local RS = game:GetService("ReplicatedStorage")
local WS = game:GetService("Workspace")
local LP = Players.LocalPlayer

-- 重复执行先卸上一份, 防止双循环 / 双 hook / 双面板
if type(_G.StOrielHub) == "table" and type(_G.StOrielHub.destroy) == "function" then
    pcall(_G.StOrielHub.destroy)
end
if type(getgenv) == "function" then
    pcall(function()
        local old = getgenv().StOrielHub
        if type(old) == "table" and type(old.destroy) == "function" then old.destroy() end
    end)
end

local Remote = RS:WaitForChild("Remote", 15)
if not Remote then
    warn("[StOriel] 没等到 ReplicatedStorage.Remote, 先进游戏再跑")
    return
end
local PE = Remote:WaitForChild("PlayerEvent")
local PF = Remote:WaitForChild("PlayerFunc")
local UE = Remote:WaitForChild("UnreliableEvent")
local AD = Remote:FindFirstChild("AccessData") or Remote:WaitForChild("AccessData", 8)
local CM = Remote:FindFirstChild("ChangeMoney") or Remote:WaitForChild("ChangeMoney", 8)

-- ================= 配置 =================

local CFG = {
    tick         = 0.10,
    radius       = 14,     -- 自动交互距离
    scanGap      = 0.30,   -- 提示扫描间隔
    espColor     = Color3.fromRGB(0, 210, 255),
    espRange     = 300,    -- 实体 ESP 距离上限
    burst        = 3,      -- 每 tick 最多偷几个现金点
    hitGap       = 0.20,   -- 同一目标交互冷却
    fireRange    = 120,
    fireGap      = 0.20,
    aimGap       = 0.10,
    aimPitchFlip = false,
    aimYawFlip   = false,
    crackRange   = 15,     -- 破解类目标判定距离
    vehGear      = 121,    -- 档位锁 gearSpeed 数值
    fleeMinGap   = 3.0,    -- 通缉自动逃跑传送冷却(秒)
    afkGapMin    = 6,      -- 防 AFK 位移间隔下限(秒)
    afkGapMax    = 12,     -- 上限(秒)
    afkRadius    = 6,      -- 防 AFK 位移半径(studs)
    promptTTL    = 1.00,   -- ProximityPrompt 缓存重建间隔(秒), 全量扫 World 太费, 1s 兼顾动态出现
    walkSpeed    = 55,     -- 移速修改默认值
    jumpPower    = 110,    -- 跳跃力强化默认值
    flySpeed     = 60,     -- 飞行速度默认值
    evadeRadius  = 100,    -- 自动躲警察: 其他玩家靠近多少格内触发
    evadeJump    = 220,    -- 自动躲警察: 没有收藏点时的反向跳跃距离
    evadeGap     = 2.0,    -- 自动躲警察: 传送冷却(秒)
    fuelValue    = 100,    -- 无限油/自动补油写入的油量值(实测 propertyListener(Fuel, 数值))
    damageFactor = 1.5,    -- 实测 damage.damageFactor 默认 1.5 (爆头)
    healBelow    = 60,     -- 自动治疗: 血量低于此值去找 MedicKit
    tireRange    = 150,    -- 自动打轮胎: 追兵载具距离上限
    tireGap      = 1.2,    -- 自动打轮胎冷却(秒)
    savePath     = "StOrielHub_cfg.json",
    logCap       = 300,
}

-- 开关状态 (可持久化)
local S = {
    -- 生存
    stamina      = false,
    foodLock     = false,
    antiRagdoll  = false,
    blockDamage  = false,
    -- 刷钱
    autoInteract = false,
    steal        = false,
    autoHack     = false,
    farm         = false,
    esp          = false,
    -- 破解 / 工具
    crackAll     = false,
    autoATM      = false,
    autoCash     = false,
    autoBuy      = false,
    -- 战斗
    autoAim      = false,
    autoFire     = false,
    autoUncuff   = false,
    -- 载具
    vehSpeed     = false,
    vehFuel      = false,
    -- 显示
    playerESP    = false,
    showHud      = true,
    uiScale      = 0.70,  -- v17: 手动档界面缩放 (0.50~1.00), 配置页可调
    autoUi       = true,  -- v18: 按设备屏幕自动适配缩放 (默认开, 关掉才用 uiScale)
    -- 监控
    consoleLog   = false,
    -- 扩展
    interactAll  = false,
    autoWanted   = false,
    infAmmo      = false,
    autoFlee     = false,
    autoPause    = false,
    afkMove      = false,
    -- 移动 / 基础 (v9)
    speed        = false,
    jumpHack     = false,
    infJump      = false,
    fly          = false,
    noclip       = false,
    fullbright   = false,
    -- 自动躲警察 (v11)
    autoEvade    = false,
    -- 无限油 (v12)
    infFuel      = false,
    -- 辅助 (v14)
    autoHeal     = false,
    autoUnflip   = false,
    autoEscape   = false,
    autoTire     = false,
}

-- 数据缓存 (AccessData)
local LIVE = { cash = "?", wanted = "?", food = nil, stamina = nil, wantedPts = nil }
local running = true   -- 提前声明, 让工具函数(买/破解)在销毁后也能立刻停手
local Window, hudGui  -- 提前声明, 启动半路出错时应急 destroy 也能收尾
local hubConns = {}   -- 所有连接统一收集, destroy 全断

-- ================= 基础工具 =================

local function getChar()
    local c = LP.Character
    if c and c:FindFirstChildOfClass("Humanoid") then
        return c
    end
    return nil
end

local function getRoot()
    local c = getChar()
    if not c then return nil end
    return c:FindFirstChild("HumanoidRootPart") or c:FindFirstChild("Head")
end

local function wpath(...)
    local node = WS
    for _, name in ipairs({...}) do
        node = node and node:FindFirstChild(name)
        if not node then return nil end
    end
    return node
end

local function getEntities()
    return wpath("Gameplay", "Entities")
end

local cd = setmetatable({}, { __mode = "k" })   -- 弱键: 实例目标被回收后不拴住内存
local function gate(key, gap)
    local now = os.clock()
    if now - (cd[key] or 0) < gap then return false end
    cd[key] = now
    return true
end

local function teleportTo(pos)
    local c, root = getChar(), getRoot()
    if not c or not root then return false end
    local id = ((tonumber(c:GetAttribute("CharPivotToId")) or 0) + 1) % 100
    pcall(function() c:SetAttribute("CharPivotToId", id) end)
    PE:FireServer("charPivotTo", CFrame.new(pos + Vector3.new(0, 4, 0)), c, id)
    return true
end

local function fireInteract(part)
    PE:FireServer("interacted")
    if part then
        task.spawn(function()
            pcall(function() PF:InvokeServer("talkToMission", part) end)
        end)
    end
end

-- 带冷却的交互
local function tryInteract(part)
    if not part then return false end
    if not gate(part, CFG.hitGap) then return false end
    fireInteract(part)
    return true
end

-- ================= 场景扫描 =================

local function startHackEntity()
    local e = getEntities()
    return e and e:FindFirstChild("StartHack")
end

local function rewardParts()
    local out = {}
    local e = getEntities()
    local r = e and e:FindFirstChild("Reward")
    if not r then return out end
    for _, d in ipairs(r:GetDescendants()) do
        if d:IsA("BasePart") and d.Name == "_Interaction" then
            out[#out + 1] = d
        end
    end
    return out
end

local function atmModel()
    return wpath("World", "Interactive", "ATM")
end

local function firstPartOf(node)
    if not node then return nil end
    if node:IsA("BasePart") then return node end
    return node:FindFirstChildWhichIsA("BasePart", true)
end

local function firstPartNamed(node, name)
    if not node then return nil end
    for _, d in ipairs(node:GetDescendants()) do
        if d:IsA("BasePart") and d.Name == name then return d end
    end
    return nil
end

local promptCache, promptBuilt = {}, 0

-- 重建提示缓存 (Gameplay + World 全量扫一次, 之后复用)
local function rebuildPrompts()
    local list = {}
    local roots = { wpath("Gameplay"), wpath("World") }
    for _, rt in ipairs(roots) do
        if rt then
            for _, d in ipairs(rt:GetDescendants()) do
                if d:IsA("ProximityPrompt") then
                    local p = d.Parent
                    if p and p:IsA("BasePart") then
                        list[#list + 1] = { part = p, prompt = d, action = d.ActionText }
                    end
                end
            end
        end
    end
    promptCache = list
    promptBuilt = os.clock()
end

local function ensurePrompts(ttl)
    if #promptCache == 0 or os.clock() - promptBuilt > (ttl or CFG.promptTTL) then
        rebuildPrompts()
    end
end

local function nearestPrompt(pos, radius)
    ensurePrompts(CFG.promptTTL)
    local best, bd = nil, radius
    for _, e in ipairs(promptCache) do
        local p, pr = e.part, e.prompt
        if p.Parent and pr and pr.Parent and pr.Enabled then
            local d = (p.Position - pos).Magnitude
            if d < bd then
                best, bd = e, d
            end
        end
    end
    return best
end

local function nearestSeat()
    local vehicles = wpath("Gameplay", "Vehicles")
    local root = getRoot()
    if not vehicles or not root then return nil end
    local best, bd = nil, math.huge
    for _, d in ipairs(vehicles:GetDescendants()) do
        if d:IsA("VehicleSeat") or d:IsA("Seat") then
            local dist = (d.Position - root.Position).Magnitude
            if dist < bd then
                best, bd = d, dist
            end
        end
    end
    return best
end

local function findFuelValue()
    local v = wpath("Gameplay", "Vehicles")
    if not v then return nil end
    for _, d in ipairs(v:GetDescendants()) do
        if d:IsA("ValueBase") and d.Name == "Fuel" then return d end
    end
    return nil
end

-- 优先返回当前角色所在载具的 Config.Fuel (实测路径 Workspace.Gameplay.Vehicles.<车名>.Config.Fuel)
local function findMyFuel()
    local c = getChar()
    local hum = c and c:FindFirstChildOfClass("Humanoid")
    local seat = hum and (hum.SeatPart or hum.Seat)
    if seat then
        local node = seat.Parent
        while node and node ~= WS do
            local cfg = node:FindFirstChild("Config")
            local fuel = cfg and cfg:FindFirstChild("Fuel")
            if fuel and fuel:IsA("ValueBase") then return fuel end
            node = node.Parent
        end
    end
    return findFuelValue()
end

-- 最近的人形目标 (Workspace.Characters 里的其他角色)
local function findVictim(range)
    local root = getRoot()
    if not root then return nil end
    local container = wpath("Characters")
    local list = container and container:GetChildren() or {}
    if #list == 0 then list = WS:GetChildren() end
    local best, bd = nil, range
    for _, m in ipairs(list) do
        if m:IsA("Model") and m ~= LP.Character then
            local hum = m:FindFirstChildOfClass("Humanoid")
            local head = m:FindFirstChild("Head")
            local plr = Players:GetPlayerFromCharacter(m)
            if hum and head and hum.Health > 0 and (plr == nil or plr ~= LP) then
                local d = (head.Position - root.Position).Magnitude
                if d < bd then
                    best = { model = m, head = head, hum = hum, plr = plr }
                    bd = d
                end
            end
        end
    end
    return best, bd
end

-- 其他活着的玩家 (原则: 排除自己, 忽略尸体)
local function otherPlayers()
    local out = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP then
            local c = p.Character
            local root = c and (c:FindFirstChild("HumanoidRootPart") or c:FindFirstChild("Head"))
            local hum = c and c:FindFirstChildOfClass("Humanoid")
            if root and (not hum or hum.Health > 0) then
                out[#out + 1] = { plr = p, root = root, hum = hum }
            end
        end
    end
    return out
end

local function nearestPlayer()
    local root = getRoot()
    if not root then return nil end
    local best, bd = nil, math.huge
    for _, o in ipairs(otherPlayers()) do
        local d = (o.root.Position - root.Position).Magnitude
        if d < bd then best, bd = o, d end
    end
    return best
end

local function currentWeaponName()
    local c = getChar()
    if not c then return nil end
    for _, d in ipairs(c:GetChildren()) do
        if d:IsA("Tool") then return d.Name end
    end
    return nil
end

-- ================= 召唤载具 / 辅助 (v14) =================

local function findNearestVehicleModel()
    local veh = wpath("Gameplay", "Vehicles")
    local root = getRoot()
    if not veh or not root then return nil end
    local rp = root.Position
    local best, bd = nil, math.huge
    for _, m in ipairs(veh:GetChildren()) do
        if m:IsA("Model") then
            local hasSeat = false
            for _, d in ipairs(m:GetDescendants()) do
                if d:IsA("VehicleSeat") or d:IsA("Seat") then hasSeat = true break end
            end
            if hasSeat then
                local ok, piv = pcall(function() return m:GetPivot() end)
                local pos = ok and piv and piv.Position or nil
                if pos then
                    local dist = (pos - rp).Magnitude
                    if dist < bd then best, bd = m, dist end
                end
            end
        end
    end
    return best, bd
end

local function firstSeatOf(model)
    if not model then return nil end
    local drive = model:FindFirstChild("DriveSeat", true)
    if drive and drive:IsA("VehicleSeat") then return drive end
    for _, d in ipairs(model:GetDescendants()) do
        if d:IsA("VehicleSeat") then return d end
    end
    for _, d in ipairs(model:GetDescendants()) do
        if d:IsA("Seat") then return d end
    end
    return nil
end

-- 把最近的可驾驶载具直接挪到角色旁边; autoEnter=true 时随后发 enterVehicle 自动上车
local function summonVehicle(autoEnter)
    local c, root = getChar(), getRoot()
    if not c or not root then return false, "没有角色" end
    local model = findNearestVehicleModel()
    if not model then return false, "场景里没有可召唤的载具" end
    local cam = WS.CurrentCamera
    local look = cam and cam.CFrame.LookVector or root.CFrame.LookVector
    look = Vector3.new(look.X, 0, look.Z)
    if look.Magnitude < 0.05 then look = Vector3.new(0, 0, -1) end
    look = look.Unit
    local right = CFrame.lookAt(Vector3.zero, look).RightVector
    local dest = root.Position + look * 5 + right * 6 + Vector3.new(0, 3, 0)
    local okMove = pcall(function()
        if model.PivotTo then
            model:PivotTo(CFrame.lookAt(dest, dest + look))
        else
            model:SetPrimaryPartCFrame(CFrame.lookAt(dest, dest + look))
        end
    end)
    if not okMove then return false, "载具移动失败(可能没有权限)" end
    pcall(function()
        for _, p in ipairs(model:GetDescendants()) do
            if p:IsA("BasePart") and not p.Anchored then
                pcall(function() p:SetNetworkOwner(LP) end)
            end
        end
    end)
    if autoEnter then
        local seat = firstSeatOf(model)
        if seat then
            task.spawn(function()
                task.wait(0.2)
                pcall(function() PF:InvokeServer("enterVehicle", c, nil, seat) end)
            end)
        end
    end
    return true, model.Name
end

-- 按 getTrackedPrompts 里的提示名(MedicKit/Unflip/Handcuffs/ArrestedJail/ArrestedHelpEscape/Refuel)找最近提示
local function findPromptByKeys(keys, maxDist)
    ensurePrompts(CFG.promptTTL)
    local root = getRoot()
    if not root then return nil end
    local rp = root.Position
    for _, e in ipairs(promptCache) do
        local p, pr = e.part, e.prompt
        if p.Parent and pr and pr.Parent and pr.Enabled then
            local d = (p.Position - rp).Magnitude
            if d <= maxDist then
                local nm = (tostring(pr.Name) .. " " .. tostring(pr.ObjectText) .. " " .. tostring(pr.ActionText) .. " " .. tostring(p.Name) .. " " .. tostring(p.Parent and p.Parent.Name or "")):lower()
                for _, k in ipairs(keys) do
                    if nm:find(k, 1, true) then return e, d end
                end
            end
        end
    end
    return nil
end

local function findGasPrompt()
    local direct = wpath("World", "Important", "Gas Station Pumps", "ScriptedPersistent", "_Interaction", "Refuel")
    if direct and direct:IsA("ProximityPrompt") then return direct end
    local hit = findPromptByKeys({ "refuel", "gas", "加油" }, 2000)
    if hit then return hit.prompt end
    return nil
end

-- 对通缉期间最近的“其他玩家所在载具”四个轮子发实测 damage.targetTire 包
local function attackTiresOfNearestPolice()
    local root = getRoot()
    if not root then return 0 end
    local rp = root.Position
    local targetModel, bd = nil, tonumber(CFG.tireRange) or 150
    for _, o in ipairs(otherPlayers()) do
        local ch = o.plr.Character
        local hum = ch and ch:FindFirstChildOfClass("Humanoid")
        local seat = hum and (hum.SeatPart or hum.Seat)
        if seat then
            local model = seat
            while model and not model:IsA("Model") do model = model.Parent end
            if model and model ~= LP.Character then
                local d = (o.root.Position - rp).Magnitude
                if d < bd then targetModel, bd = model, d end
            end
        end
    end
    if not targetModel then return 0 end
    local n = 0
    for _, d in ipairs(targetModel:GetDescendants()) do
        if d:IsA("BasePart") and d.Name == "WheelCollision" then
            local pos = d.Position
            local dir = pos - rp
            if dir.Magnitude > 0.01 then dir = dir.Unit else dir = Vector3.new(0, 0, -1) end
            PE:FireServer("damage", { targetTire = d, shotCode = { rp, dir }, pos = pos })
            n = n + 1
            if n >= 4 then break end
        end
    end
    return n
end

-- ================= 破解 / 工具 / 商店 =================

local CRACK = {
    lastCrack    = {},   -- [fullName] = os.clock()
    noMoneyUntil = {},   -- [toolName] = os.clock()
    cracked      = 0,
    cash         = 0,
    bought       = 0,
    buyFail      = 0,
    buying       = false,
    lastBuyAt    = 0,
    lastShopAt   = 0,
    lastNotice   = "",
}

local function setNotice(t) CRACK.lastNotice = t end

local function getPG()
    return LP:FindFirstChild("PlayerGui")
end

-- 找工具: LP.Backpack → PlayerGui.Backpack → Character, 按名字大小写不敏感
local function findTool(name)
    if not name or name == "" then return nil end
    local target = tostring(name):lower()
    local pg = getPG()
    local containers = {
        LP:FindFirstChild("Backpack"),
        pg and pg:FindFirstChild("Backpack"),
        getChar(),
    }
    for _, cont in ipairs(containers) do
        if cont then
            for _, c in ipairs(cont:GetChildren()) do
                if tostring(c.Name):lower() == target then return c end
            end
        end
    end
    return nil
end

local function equipTool(toolName)
    local tool = findTool(toolName)
    local c = getChar()
    if not tool or not c then return false end
    if tool.Parent == c then return true end
    pcall(function() PE:FireServer("equipItem", c, tool) end)
    return true
end

-- 触发 UI 按钮: firesignal → getconnections → firetouchtransmitter
local function fireBtn(btn)
    if not btn then return false end
    if type(firesignal) == "function" then
        if pcall(firesignal, btn.MouseButton1Click) then return true end
    end
    if type(getconnections) == "function" then
        local ok, conns = pcall(getconnections, btn.MouseButton1Click)
        if ok and type(conns) == "table" and #conns > 0 then
            local fired = false
            for _, c in ipairs(conns) do
                pcall(function()
                    if type(c.Fire) == "function" then
                        c:Fire()
                        fired = true
                    elseif type(c.func) == "function" then
                        c.func()
                        fired = true
                    end
                end)
            end
            if fired then return true end
        end
    end
    if type(firetouchtransmitter) == "function" and btn:IsA("GuiButton") then
        pcall(firetouchtransmitter, btn)
        return true
    end
    return false
end

-- 商店面板: PlayerGui.ScreenGui.Center.Middle.Panel (带 _ScrollingList / Scroll)
local function getStorePanel()
    local pg = getPG()
    if not pg then return nil end
    local function pick(root)
        if not root then return nil end
        local center = root:FindFirstChild("Center")
        local middle = center and center:FindFirstChild("Middle")
        local p = middle and middle:FindFirstChild("Panel")
        if p and (p:FindFirstChild("_ScrollingList") or p:FindFirstChild("Scroll")) then
            return p
        end
        return nil
    end
    local p = pick(pg:FindFirstChild("ScreenGui"))
    if p then return p end
    for _, d in ipairs(pg:GetChildren()) do
        if d:IsA("ScreenGui") then
            p = pick(d)
            if p then return p end
        end
    end
    return nil
end

local function getShopPart()
    local inter = wpath("World", "Interactive")
    if not inter then return nil end
    local i = inter:FindFirstChild("_Interaction")
    if i then return i end
    for _, d in ipairs(inter:GetDescendants()) do
        if d:IsA("ProximityPrompt") then
            local act = ""
            pcall(function() act = tostring(d.ActionText):lower() end)
            if act:find("shop", 1, true) and d.Parent and d.Parent:IsA("BasePart") then
                return d.Parent
            end
        end
    end
    return nil
end

local function openShop(force)
    if getStorePanel() then return true end
    local now = os.clock()
    if not force and now - CRACK.lastShopAt < 2 then return false end
    local part = getShopPart()
    if not part then
        setNotice("找不到商店")
        return false
    end
    CRACK.lastShopAt = now
    pcall(function() PE:FireServer("interacted") end)
    pcall(function() PF:InvokeServer("talkToMission", part) end)
    return true
end

local function closeShop()
    -- 只扫商店面板所在的那一个 ScreenGui, 面板没开就什么都不点
    -- (原版扫整个 PlayerGui, 可能误触 WindUI 等其他界面的 Close 按钮)
    local panel = getStorePanel()
    if not panel then return end
    local root = panel
    while root and not root:IsA("ScreenGui") do root = root.Parent end
    if not root then return end
    pcall(function()
        for _, d in ipairs(root:GetDescendants()) do
            if d:IsA("ImageButton") or d:IsA("TextButton") then
                if d.Name == "Close" then
                    fireBtn(d)
                    return
                end
                local tl = d:FindFirstChildOfClass("TextLabel")
                if tl and tostring(tl.Text) == "CLOSE" then
                    fireBtn(d)
                    return
                end
            end
        end
    end)
end

local function findStoreItemButton(panel, itemName)
    if not panel or not itemName then return nil end
    local list = panel:FindFirstChild("_ScrollingList")
    local scroll = list and list:FindFirstChild("Scroll")
    if not scroll then
        for _, c in ipairs(panel:GetChildren()) do
            if c.Name == "Scroll" or c.Name == "_ScrollingList" then
                scroll = c:FindFirstChild("Scroll") or c
                break
            end
        end
    end
    if not scroll then return nil end
    local direct = scroll:FindFirstChild(itemName)
    if direct and (direct:IsA("ImageButton") or direct:IsA("TextButton")) then return direct end
    for _, c in ipairs(scroll:GetChildren()) do
        if c:IsA("ImageButton") or c:IsA("TextButton") then
            if c.Name == itemName then return c end
            for _, d in ipairs(c:GetDescendants()) do
                if d:IsA("TextLabel") and d.Text == itemName then return c end
            end
        end
    end
    return nil
end

local function findPurchaseButton(panel)
    if not panel then return nil end
    local buttons = panel:FindFirstChild("Buttons")
    local p = buttons and buttons:FindFirstChild("Purchase")
    if p then return p end
    for _, d in ipairs(panel:GetDescendants()) do
        if d:IsA("ImageButton") or d:IsA("TextButton") then
            if d.Name == "Purchase" then return d end
            for _, c in ipairs(d:GetChildren()) do
                if c:IsA("TextLabel") and tostring(c.Text):upper():find("PURCHASE", 1, true) then
                    return d
                end
            end
        end
    end
    return nil
end

-- 自动购买指定工具 (会 yield); force=true 时无视自动购买开关与开商店/购买冷却
local function buyTool(toolName, force)
    if not running then return false end
    if not S.autoBuy and not force then return false end
    if findTool(toolName) then return true end
    local now = os.clock()
    if CRACK.noMoneyUntil[toolName] and now < CRACK.noMoneyUntil[toolName] then return false end
    if CRACK.buying then return false end
    if not force and now - CRACK.lastBuyAt < 1.5 then return false end
    CRACK.buying = true
    CRACK.lastBuyAt = now
    setNotice("尝试购买 " .. tostring(toolName))

    local ok = pcall(function()
        local panel = getStorePanel()
        if not panel then
            openShop(force)
            local t0 = os.clock()
            while running and os.clock() - t0 < 2.5 do
                task.wait(0.12)
                panel = getStorePanel()
                if panel then break end
            end
        end
        if not panel then
            setNotice("商店未打开")
            CRACK.buyFail = CRACK.buyFail + 1
            return
        end

        local itemBtn = findStoreItemButton(panel, toolName)
        if not itemBtn then
            setNotice("商店没找到 " .. toolName)
            CRACK.buyFail = CRACK.buyFail + 1
            closeShop()
            return
        end
        fireBtn(itemBtn)
        task.wait(0.35)
        if not running then return end

        panel = getStorePanel() or panel
        local buyBtn = findPurchaseButton(panel)
        if not buyBtn then
            setNotice("没找到 Purchase 按钮")
            CRACK.buyFail = CRACK.buyFail + 1
            closeShop()
            return
        end
        fireBtn(buyBtn)

        -- 等工具进背包 (最多约 1.6s, 服务端回包有延迟别急着判失败)
        local got = false
        for _ = 1, 7 do
            task.wait(0.22)
            if findTool(toolName) then got = true break end
            if not running then break end
        end

        if got then
            CRACK.bought = CRACK.bought + 1
            setNotice("已买 " .. toolName)
            closeShop()
            task.wait(0.25)
        else
            local noMoney = false
            pcall(function()
                local pg = getPG()
                if not pg then return end
                for _, d in ipairs(pg:GetDescendants()) do
                    if d:IsA("TextLabel") and tostring(d.Text):lower():find("not enough", 1, true) then
                        noMoney = true
                        break
                    end
                end
            end)
            if noMoney then
                CRACK.noMoneyUntil[toolName] = os.clock() + 30
                setNotice("钱不够买 " .. toolName)
            else
                setNotice("购买 " .. toolName .. " 未确认")
            end
            CRACK.buyFail = CRACK.buyFail + 1
            closeShop()
        end
    end)

    CRACK.buying = false
    if not ok then
        CRACK.buyFail = CRACK.buyFail + 1
        setNotice("买工具异常")
    end
    return findTool(toolName) ~= nil
end

-- 提示分类: Cash / StartHack / ATM / Safe / Lock / Hack
local function classifyPrompt(part, prompt)
    if not part or not prompt then return nil, nil end
    local act, obj, path = "", "", ""
    pcall(function() act = tostring(prompt.ActionText):lower() end)
    pcall(function() obj = tostring(prompt.ObjectText):lower() end)
    pcall(function() path = tostring(part:GetFullName()):lower() end)

    if act == "steal" then return "Cash", nil end

    if act == "hack" then
        if obj:find("decryption", 1, true) or obj:find("circuit", 1, true) then
            return "StartHack", "Decryption Circuit"
        end
        if path:find("atm", 1, true) then return "ATM", "Decryption Circuit" end
        if path:find("safe", 1, true) or path:find("vault", 1, true) then return "Safe", "Hacking Tool" end
        return "Hack", "Decryption Circuit"
    end

    if act == "use" and path:find("atm", 1, true) then return "ATM", "Decryption Circuit" end

    if act == "unlock" or act == "lockpick" or act == "crack" then
        if path:find("safe", 1, true) or path:find("vault", 1, true) then return "Safe", "Hacking Tool" end
        return "Lock", "Lockpick Device"
    end
    return nil, nil
end

local function inRange(part, maxDist)
    local root = getRoot()
    if not root or not part or not part.Position then return false end
    return (part.Position - root.Position).Magnitude <= (maxDist or CFG.crackRange)
end

-- World.Buildings 很大, 提示列表 3 秒重建一次, 其余时间复用
local bldPrompts, bldAt = {}, 0
local function buildingPrompts()
    local now = os.clock()
    if now - bldAt < 3 and bldAt > 0 then return bldPrompts end
    bldAt = now
    local list = {}
    pcall(function()
        local bld = wpath("World", "Buildings")
        if not bld then return end
        for _, d in ipairs(bld:GetDescendants()) do
            if #list >= 40 then break end
            if d:IsA("ProximityPrompt") then
                local act = ""
                pcall(function() act = tostring(d.ActionText):lower() end)
                if act:find("hack", 1, true) or act:find("unlock", 1, true)
                    or act:find("crack", 1, true) or act:find("lockpick", 1, true) then
                    local part = d.Parent
                    if part and part:IsA("BasePart") then
                        list[#list + 1] = { part = part, prompt = d }
                    end
                end
            end
        end
    end)
    bldPrompts = list
    return list
end

-- 扫全场破解目标: StartHack / Reward.Cash / ATM / World.Buildings 里的 hack·unlock·crack·lockpick
local function scanTargets()
    local targets, seen = {}, {}
    local function add(part, prompt, tag, tool)
        if not part or not prompt or not prompt.Enabled then return end
        local key = tostring(part:GetFullName())
        if seen[key] then return end
        seen[key] = true
        targets[#targets + 1] = { part = part, prompt = prompt, tag = tag, tool = tool }
    end

    pcall(function()
        local ents = getEntities()
        if not ents then return end
        local sh = ents:FindFirstChild("StartHack")
        if sh then
            local pr = sh:FindFirstChildOfClass("ProximityPrompt")
            if pr then
                local tag, tool = classifyPrompt(sh, pr)
                if tag then add(sh, pr, tag, tool) end
            end
        end
        local reward = ents:FindFirstChild("Reward")
        local content = reward and reward:FindFirstChild("Content")
        local cash = content and content:FindFirstChild("Cash")
        if cash then
            local inter = cash:FindFirstChild("_Interaction", true)
            if inter then
                local pr = inter:FindFirstChildOfClass("ProximityPrompt")
                if pr then
                    local tag, tool = classifyPrompt(inter, pr)
                    if tag then add(inter, pr, tag, tool) end
                end
            end
        end
    end)

    pcall(function()
        local atm = atmModel()
        local inter = atm and atm:FindFirstChild("_Interaction", true)
        if inter then
            local pr = inter:FindFirstChildOfClass("ProximityPrompt")
            if pr then
                local tag, tool = classifyPrompt(inter, pr)
                if tag then add(inter, pr, tag, tool) end
            end
        end
    end)

    for _, e in ipairs(buildingPrompts()) do
        if e.part.Parent and e.prompt and e.prompt.Parent and e.prompt.Enabled then
            local tag, tool = classifyPrompt(e.part, e.prompt)
            if tag then add(e.part, e.prompt, tag, tool) end
        end
    end

    return targets
end

local function crackOne(target, force)
    if not running then return false end
    if not target or not target.part or not target.prompt then return false end
    if not target.prompt.Enabled then return false end

    local key = tostring(target.part:GetFullName())
    local now = os.clock()
    local last = CRACK.lastCrack[key]
    local cooldown = (target.tag == "Cash") and 1.5 or 15
    if not force and last and now - last < cooldown then return false end

    if not inRange(target.part, CFG.crackRange) then
        -- 不在范围就传过去, 0.8s 一次
        if gate("crackTP", 0.8) then
            teleportTo(target.part.Position)
        end
        return false
    end

    if target.tool then
        if not findTool(target.tool) then
            if S.autoBuy then
                if not buyTool(target.tool) then return false end
            else
                setNotice("缺工具: " .. tostring(target.tool))
                return false
            end
        end
        if not equipTool(target.tool) then
            setNotice("装备失败: " .. tostring(target.tool))
            return false
        end
        task.wait(0.12)   -- 给服务端一点时间把工具挂到角色手上
    end

    CRACK.lastCrack[key] = now
    PE:FireServer("interacted")
    task.spawn(function()
        pcall(function() PF:InvokeServer("talkToMission", target.part) end)
    end)

    if target.tag == "Cash" then
        CRACK.cash = CRACK.cash + 1
        setNotice("捡钱 #" .. CRACK.cash)
    else
        CRACK.cracked = CRACK.cracked + 1
        setNotice("破解 " .. target.tag .. " #" .. CRACK.cracked)
    end
    return true
end

-- 手动「立即执行一次」: force=true 跳过冷却, 但不把冷却表清零污染自动循环
local function crackOnce(force)
    local targets = scanTargets()
    local done = 0
    for _, t in ipairs(targets) do
        if crackOne(t, force) then done = done + 1 end
    end
    return done
end

-- ================= 传送预设 =================

local PRESET_LIST = {
    "StartHack", "ATM", "商店 Interactive", "Dealership", "Gun Store",
    "Transit Center", "抓包点 A", "抓包点 B", "出租车点", "检查点",
}

local PRESETS = {
    ["StartHack"]        = function() return startHackEntity() end,
    ["ATM"]              = function() return firstPartOf(atmModel()) end,
    ["商店 Interactive"] = function() return firstPartNamed(wpath("World", "Interactive"), "_Interaction") end,
    ["Dealership"]       = function() return firstPartOf(wpath("World", "Important", "Dealership")) end,
    ["Gun Store"]        = function() return firstPartOf(wpath("Gameplay", "Gun Store")) end,
    ["Transit Center"]   = function() return firstPartOf(wpath("World", "Important", "Transit Center")) end,
    ["抓包点 A"]          = function() return Vector3.new(-1637.1, 4.1, 1343.2) end,
    ["抓包点 B"]          = function() return Vector3.new(3747.2, 3.9, -432.8) end,
    ["出租车点"]          = function() return Vector3.new(4194.95, -337.4, 910.3) end,
    ["检查点"]            = function() return Vector3.new(-323.21, 2.85, 23.53) end,
}

local function presetPos(name)
    local f = PRESETS[name]
    if not f then return nil end
    local ok, res = pcall(f)
    if not ok or not res then return nil end
    if typeof(res) == "Vector3" then return res end
    local part = res:IsA("BasePart") and res or res:FindFirstChildWhichIsA("BasePart", true)
    return part and part.Position
end

-- ================= 日志 =================

local LOG = {}

local function ser(v, depth)
    depth = depth or 0
    local t = typeof(v)
    if t == "string" then
        local s = v:gsub("\n", " ")
        if #s > 100 then s = s:sub(1, 97) .. "..." end
        return string.format("%q", s)
    elseif t == "number" then
        return string.format("%.4g", v)
    elseif t == "boolean" or t == "nil" then
        return tostring(v)
    elseif t == "Instance" then
        return "[" .. v.ClassName .. "] " .. v:GetFullName()
    elseif t == "Vector3" then
        return string.format("V3(%.1f,%.1f,%.1f)", v.X, v.Y, v.Z)
    elseif t == "Vector2" then
        return string.format("V2(%.1f,%.1f)", v.X, v.Y)
    elseif t == "CFrame" then
        local p = v.Position
        return string.format("CF(%.1f,%.1f,%.1f)", p.X, p.Y, p.Z)
    elseif t == "table" then
        if depth >= 3 then return "{...}" end
        local out, n = {}, 0
        for k, val in pairs(v) do
            n = n + 1
            if n > 14 then out[#out + 1] = "..." break end
            out[#out + 1] = tostring(k) .. "=" .. ser(val, depth + 1)
        end
        return "{" .. table.concat(out, ",") .. "}"
    end
    return "<" .. t .. ">"
end

local function logArgs(args)
    local parts = {}
    for i = 1, args.n do parts[i] = ser(args[i]) end
    return table.concat(parts, ", ")
end

local function pushLog(line)
    LOG[#LOG + 1] = line
    while #LOG > CFG.logCap do table.remove(LOG, 1) end
    if S.consoleLog then
        print("[StOriel] " .. line)
    end
end

local function remoteLabel(r)
    if r == PE then return "PlayerEvent" end
    if r == PF then return "PlayerFunc" end
    if r == UE then return "UnreliableEvent" end
    if r == CM then return "ChangeMoney" end
    return r.Name
end

-- ================= hook: 拦截 + 记录 =================

local hookOK, oldNamecall, hookedNamecall = false, nil, nil
local hubAlive = true

do
    local function wrapper(self, ...)
        if not hubAlive or not oldNamecall then
            if oldNamecall then return oldNamecall(self, ...) end
            return nil
        end
        -- v19: 快路径: 不是 4 个远程对象就直接放行(省掉每次 namecall 的 pcall(getnamecallmethod))
        if self ~= PE and self ~= PF and self ~= UE and self ~= CM then
            return oldNamecall(self, ...)
        end
        local okM, method = pcall(getnamecallmethod)
        if okM and (method == "FireServer" or method == "InvokeServer") then
            local args = table.pack(...)   -- vararg 必须先收到外层, 内层函数不能直接 ... 
            local ok, block = pcall(function()
                if S.consoleLog then
                    pushLog(string.format("OUT %s:%s(%s)", remoteLabel(self), method, logArgs(args)))
                end
                if self == PE then
                    local verb = args[1]
                    if S.blockDamage and verb == "takeDamage" then
                        return true
                    end
                    -- 只拦"进入状态"(args[3]=true)的 ragdoll/tired; false(恢复)放行,
                    -- 否则防布娃娃自己每 tick 发的 ragdoll(false) 也会被吞
                    if (S.blockDamage or S.antiRagdoll)
                        and (verb == "ragdoll" or verb == "tired")
                        and args[3] == true then
                        return true
                    end
                end
                return false
            end)
            if ok and block then return nil end
        end
        return oldNamecall(self, ...)
    end

    local ok = pcall(function()
        local mt = getrawmetatable(game)
        local prev = mt.__namecall
        if type(prev) ~= "function" then error("__namecall 不是函数, 拒绝安装") end
        oldNamecall = prev
        local fn = wrapper
        if type(newcclosure) == "function" then
            local okn, w = pcall(newcclosure, wrapper)
            if okn and type(w) == "function" then fn = w end
        end
        if type(setreadonly) == "function" then setreadonly(mt, false) end
        mt.__namecall = fn
        if type(setreadonly) == "function" then setreadonly(mt, true) end
        hookedNamecall = fn
    end)
    hookOK = ok
    if not ok and type(hookmetamethod) == "function" then
        local ok2, old = pcall(function()
            return hookmetamethod(game, "__namecall", function(self, ...)
                return wrapper(self, ...)
            end)
        end)
        if ok2 and type(old) == "function" then
            oldNamecall = old
            hookedNamecall = nil
            hookOK = true
        elseif ok2 == false then
            warn("[StOriel] hookmetamethod 失败: " .. tostring(old))
        end
    end
    if not hookOK then warn("[StOriel] __namecall hook 没装上: 拦截 takeDamage/ragdoll 与 Remote 日志不生效") end
end

local function unHook()
    hubAlive = false   -- wrapper 立刻变直通, 就算拆不掉也不会再拦
    if hookedNamecall then
        pcall(function()
            local mt = getrawmetatable(game)
            if type(setreadonly) == "function" then setreadonly(mt, false) end
            -- 只有栈顶还是自己才拆; 上层压着 Stealth 之类, 留给它自己的 wrapper
            if mt.__namecall == hookedNamecall then
                mt.__namecall = oldNamecall
            end
            if type(setreadonly) == "function" then setreadonly(mt, true) end
        end)
        hookedNamecall = nil
    elseif type(hookmetamethod) == "function" and oldNamecall then
        pcall(function() hookmetamethod(game, "__namecall", oldNamecall) end)
    end
end

-- 入站监听 + AccessData 缓存
do
    if AD then
        pcall(function()
            hubConns[#hubConns + 1] = AD.OnClientEvent:Connect(function(data)
                if type(data) == "table" then
                    if data.Cash ~= nil then LIVE.cash = tostring(data.Cash) end
                    if data.WantedLevel ~= nil then LIVE.wanted = tostring(data.WantedLevel) end
                    if data.WantedPoints ~= nil then LIVE.wantedPts = tonumber(data.WantedPoints) end
                    if data.Food ~= nil then LIVE.food = tonumber(data.Food) end
                    if data.Stamina ~= nil then LIVE.stamina = tonumber(data.Stamina) end
                end
            end)
        end)
    end

    local function hookIn(remote, label)
        if not remote then return end
        pcall(function()
            hubConns[#hubConns + 1] = remote.OnClientEvent:Connect(function(...)
                if not S.consoleLog then return end
                pushLog(string.format("IN %s(%s)", label, logArgs(table.pack(...))))
            end)
        end)
    end
    hookIn(PE, "PlayerEvent")
    hookIn(UE, "UnreliableEvent")
    hookIn(CM, "ChangeMoney")
    hookIn(AD, "AccessData")
end

-- ================= 高亮标记 =================

local ESP_TAG = "StO_ESP"
local PESP_TAG = "StO_PESP"

local function highlight(inst, color, tag)
    if inst:FindFirstChild(tag or ESP_TAG) then return end
    local h = Instance.new("Highlight")
    h.Name = tag or ESP_TAG
    h.FillColor = color
    h.FillTransparency = 0.45
    h.OutlineColor = color
    h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    h.Parent = inst
end

local function applyESP()
    local root = getRoot()
    if not root then return end
    local rp = root.Position
    local range = CFG.espRange

    for _, p in ipairs(rewardParts()) do
        if (p.Position - rp).Magnitude <= range then
            highlight(p, CFG.espColor)
        end
    end

    local hk = startHackEntity()
    if hk and hk:IsA("BasePart") and (hk.Position - rp).Magnitude <= range then
        highlight(hk, Color3.fromRGB(255, 200, 0))
    end

    local atm = atmModel()
    if atm then
        for _, d in ipairs(atm:GetDescendants()) do
            if d:IsA("BasePart") and (d.Position - rp).Magnitude <= range then
                highlight(d, Color3.fromRGB(255, 120, 255))
            end
        end
    end

    -- 实体交互点 (复用提示缓存, 不再每次全量扫 Entities)
    local ents = getEntities()
    if ents then
        ensurePrompts(CFG.promptTTL)
        for _, e in ipairs(promptCache) do
            local p, pr = e.part, e.prompt
            if p.Parent and pr and pr.Parent and pr.Enabled
                and p:IsDescendantOf(ents)
                and (p.Position - rp).Magnitude <= range then
                highlight(p, Color3.fromRGB(120, 255, 160), PESP_TAG)
            end
        end
    end

    -- 载具
    local veh = wpath("Gameplay", "Vehicles")
    if veh then
        for _, m in ipairs(veh:GetChildren()) do
            if m:IsA("Model") and (m:GetPivot().Position - rp).Magnitude <= range then
                highlight(m, Color3.fromRGB(255, 220, 90), PESP_TAG)
            end
        end
    end
end

local function applyPlayerESP()
    local root = getRoot()
    if not root then return end
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP and p.Character then
            local char = p.Character
            local head = char:FindFirstChild("Head")
            if head then
                highlight(char, Color3.fromRGB(255, 80, 80), PESP_TAG)
                local bg = head:FindFirstChild("StO_PESP")
                if not bg then
                    bg = Instance.new("BillboardGui")
                    bg.Name = "StO_PESP"
                    bg.Size = UDim2.new(0, 155, 0, 22)
                    bg.StudsOffset = Vector3.new(0, 3, 0)
                    bg.AlwaysOnTop = true
                    bg.Parent = head
                    local lb = Instance.new("TextLabel")
                    lb.Name = "Info"
                    lb.Size = UDim2.new(1, 0, 1, 0)
                    lb.BackgroundTransparency = 1
                    lb.TextColor3 = Color3.fromRGB(255, 230, 230)
                    lb.TextStrokeTransparency = 0.4
                    lb.TextSize = 13
                    lb.Font = Enum.Font.GothamBold
                    lb.Parent = bg
                end
                local lb = bg:FindFirstChild("Info")
                if lb then
                    local dist = (head.Position - root.Position).Magnitude
                    local hum = char:FindFirstChildOfClass("Humanoid")
                    local hp = hum and math.floor(hum.Health) or 0
                    lb.Text = string.format("%s [%d] HP%d", p.Name, math.floor(dist), hp)
                end
            end
        end
    end
    -- 清理: 本地角色或离场玩家的残留
    local chars = wpath("Characters")
    if chars then
        for _, m in ipairs(chars:GetChildren()) do
            local head = m:FindFirstChild("Head")
            local hasHL = m:FindFirstChild(PESP_TAG) ~= nil
            local hasBG = head ~= nil and head:FindFirstChild("StO_PESP") ~= nil
            if hasHL or hasBG then
                local plr = Players:GetPlayerFromCharacter(m)
                if not plr or plr == LP then
                    if hasHL then
                        local h = m:FindFirstChild(PESP_TAG)
                        if h then h:Destroy() end
                    end
                    if hasBG then
                        local bg = head:FindFirstChild("StO_PESP")
                        if bg then bg:Destroy() end
                    end
                end
            end
        end
    end
end

local function clearESP()
    local list = {}
    for _, d in ipairs(WS:GetDescendants()) do
        if d.Name == ESP_TAG or d.Name == PESP_TAG or d.Name == "StO_PESP" then
            list[#list + 1] = d
        end
    end
    for _, d in ipairs(list) do d:Destroy() end
end

-- ================= 配置持久化 =================

local function saveCfg()
    pcall(function()
        local http = game:GetService("HttpService")
        writefile(CFG.savePath, http:JSONEncode(S))
    end)
end

local function loadCfg()
    pcall(function()
        local http = game:GetService("HttpService")
        local okFile = true
        if isfile then okFile = isfile(CFG.savePath) end
        if not okFile then return end
        local data = http:JSONDecode(readfile(CFG.savePath))
        if type(data) == "table" then
            for k, v in pairs(data) do
                if S[k] ~= nil and type(v) == type(S[k]) then S[k] = v end
            end
        end
    end)
end

loadCfg()

-- ================= 收藏点 (跨会话持久化) =================

local favs = {}
local FAV_PATH = "StOrielHub_fav.json"

local function saveFavs()
    pcall(function()
        local http = game:GetService("HttpService")
        local out = {}
        for i = 1, 3 do
            local v = favs[i]
            if typeof(v) == "Vector3" then
                out[tostring(i)] = { x = v.X, y = v.Y, z = v.Z }
            end
        end
        writefile(FAV_PATH, http:JSONEncode(out))
    end)
end

local function loadFavs()
    pcall(function()
        local http = game:GetService("HttpService")
        if type(isfile) == "function" and not isfile(FAV_PATH) then return end
        local raw = readfile(FAV_PATH)
        if type(raw) ~= "string" then return end
        local data = http:JSONDecode(raw)
        if type(data) ~= "table" then return end
        for i = 1, 3 do
            local t = data[tostring(i)]
            if type(t) == "table" and type(t.x) == "number"
                and type(t.y) == "number" and type(t.z) == "number" then
                favs[i] = Vector3.new(t.x, t.y, t.z)
            end
        end
    end)
end

loadFavs()

-- 启动中途出错(例如 WindUI 版本不兼容)时的应急出口:
-- 保证 hook 不会留成没人能关的孤儿, 重跑或 getgenv().StOrielHub.destroy() 都能清掉
local EMAPI
EMAPI = {
    booting = true,
    destroy = function()
        running = false
        CRACK.buying = false
        pcall(cleanupMovement)
        unHook()
        for _, c in ipairs(hubConns) do pcall(function() c:Disconnect() end) end
        hubConns = {}
        pcall(clearESP)
        if Window then pcall(function() Window:Destroy() end) end
        if hudGui then pcall(function() hudGui:Destroy() end) end
        if _G.StOrielHub == EMAPI then _G.StOrielHub = nil end
        if type(getgenv) == "function" then
            pcall(function()
                local g = getgenv()
                if g.StOrielHub == EMAPI then g.StOrielHub = nil end
            end)
        end
    end,
}
_G.StOrielHub = EMAPI
if type(getgenv) == "function" then
    pcall(function() getgenv().StOrielHub = EMAPI end)
end

-- ================= 主循环 =================

local lastTP = 0
local nextAfkAt = 0
local nextCrackGc = 0
local lastLoopWarn, lastCrackWarn = 0, 0
local aimTarget = nil
local fpsFrames, fpsValue, fpsAt = 0, 0, os.clock()

-- ================= 移动 / 基础功能状态 =================
local flyBV, flyHum = nil, nil
local noclipSaved = {}      -- [BasePart] = 原 CanCollide
local lightSaved = nil      -- 全亮前的 Lighting 原值
local walkDirty, jumpDirty = false, false
local EVADE = { count = 0 }   -- 自动躲警察触发次数

local function stopFly()
    if flyBV then pcall(function() flyBV:Destroy() end) end
    flyBV = nil
    if flyHum then
        pcall(function()
            if flyHum.Parent then flyHum.PlatformStand = false end
        end)
    end
    flyHum = nil
end

local function updateFly(dt)
    if not S.fly then
        if flyBV or flyHum then stopFly() end
        return
    end
    local c = getChar()
    local root = c and (c:FindFirstChild("HumanoidRootPart") or c:FindFirstChild("Head"))
    local hum = c and c:FindFirstChildOfClass("Humanoid")
    if not root or not hum or hum.Health <= 0 then
        stopFly()
        return
    end
    if not flyBV or flyBV.Parent ~= root then
        if flyBV then pcall(function() flyBV:Destroy() end) end
        flyBV = Instance.new("BodyVelocity")
        flyBV.Name = "xloyFly"
        flyBV.MaxForce = Vector3.new(1e6, 1e6, 1e6)
        flyBV.Velocity = Vector3.new(0, 0, 0)
        flyBV.Parent = root
        flyHum = hum
        pcall(function() hum.PlatformStand = true end)
    end
    flyHum = hum
    local speed = tonumber(CFG.flySpeed) or 60
    if speed < 5 then speed = 5 end
    local cam = WS.CurrentCamera
    local look = (cam and cam.CFrame.LookVector) or Vector3.new(0, 1, 0)
    local right = (cam and cam.CFrame.RightVector) or Vector3.new(1, 0, 0)
    local v = look * speed
    local keyed = false
    if UIS:IsKeyDown(Enum.KeyCode.W) then v = look * speed; keyed = true end
    if UIS:IsKeyDown(Enum.KeyCode.S) then v = -look * speed; keyed = true end
    if UIS:IsKeyDown(Enum.KeyCode.A) then v = v - right * speed; keyed = true end
    if UIS:IsKeyDown(Enum.KeyCode.D) then v = v + right * speed; keyed = true end
    if UIS:IsKeyDown(Enum.KeyCode.Space) then v = v + Vector3.new(0, speed, 0); keyed = true end
    if UIS:IsKeyDown(Enum.KeyCode.LeftShift) or UIS:IsKeyDown(Enum.KeyCode.LeftControl) then
        v = v - Vector3.new(0, speed, 0)
        keyed = true
    end
    if not keyed then v = look * speed end   -- 手机端: 朝镜头方向飞, 转镜头即可转向
    flyBV.Velocity = v
end

local function restoreNoclip()
    for part, can in pairs(noclipSaved) do
        pcall(function()
            if part.Parent then part.CanCollide = can end
        end)
    end
    noclipSaved = {}
end

local function updateNoclip(c)
    if S.noclip then
        for _, d in ipairs(c:GetDescendants()) do
            if d:IsA("BasePart") then
                if noclipSaved[d] == nil then noclipSaved[d] = d.CanCollide end
                if d.CanCollide then d.CanCollide = false end
            end
        end
    elseif next(noclipSaved) then
        restoreNoclip()
    end
end

local function updateLight()
    local L = game:GetService("Lighting")
    if S.fullbright then
        if not lightSaved then
            lightSaved = {
                brightness = L.Brightness,
                globalShadows = L.GlobalShadows,
                fogEnd = L.FogEnd,
                ambient = L.Ambient,
                outdoorAmbient = L.OutdoorAmbient,
            }
        end
        if L.Brightness < 3 then L.Brightness = 3 end
        if L.GlobalShadows then L.GlobalShadows = false end
        if L.FogEnd < 1e5 then L.FogEnd = 1e6 end
        L.Ambient = Color3.fromRGB(180, 180, 180)
        L.OutdoorAmbient = Color3.fromRGB(180, 180, 180)
    elseif lightSaved then
        local sv = lightSaved
        lightSaved = nil
        pcall(function()
            L.Brightness = sv.brightness
            L.GlobalShadows = sv.globalShadows
            L.FogEnd = sv.fogEnd
            L.Ambient = sv.ambient
            L.OutdoorAmbient = sv.outdoorAmbient
        end)
    end
end

local function cleanupMovement()
    stopFly()
    restoreNoclip()
    local c = getChar()
    local hum = c and c:FindFirstChildOfClass("Humanoid")
    if hum then
        pcall(function()
            if S.speed then hum.WalkSpeed = 16 end
            if S.jumpHack then hum.JumpPower = 50 end
        end)
    end
    if lightSaved then
        S.fullbright = false
        updateLight()
    end
end

-- v19: 主循环只有在开着功能时才 0.10s 跑; 全关时 0.35s 醒一次(不空转占 CPU)
local MAIN_FAST_FLAGS = {
    "afkMove", "antiRagdoll", "autoAim", "autoEscape", "autoEvade", "autoFire",
    "autoFlee", "autoHack", "autoHeal", "autoInteract", "autoTire", "autoUncuff", "autoUnflip",
    "autoWanted", "esp", "farm", "foodLock", "infAmmo", "infFuel", "interactAll", "jumpHack",
    "playerESP", "speed", "stamina", "steal", "vehFuel", "vehSpeed", "noclip", "fly", "fullbright",
    "blockDamage",
}
local function mainLoopBusy()
    for i = 1, #MAIN_FAST_FLAGS do
        if S[MAIN_FAST_FLAGS[i]] then return true end
    end
    return false
end

task.spawn(function()
    while running do
        task.wait(mainLoopBusy() and CFG.tick or 0.35)
        local ok, err = pcall(function()
            local c = getChar()
            local root = c and (c:FindFirstChild("HumanoidRootPart") or c:FindFirstChild("Head"))
            if not c or not root then return end
            local rp = root.Position

            -- 移速 / 跳跃力 / 穿墙 / 全亮
            local hum = c:FindFirstChildOfClass("Humanoid")
            if hum then
                if S.speed then
                    local want = tonumber(CFG.walkSpeed) or 55
                    if want < 8 then want = 8 end
                    if hum.WalkSpeed ~= want then hum.WalkSpeed = want end
                    walkDirty = true
                elseif walkDirty then
                    if hum.WalkSpeed ~= 16 then hum.WalkSpeed = 16 end
                    walkDirty = false
                end
                if S.jumpHack then
                    local jp = tonumber(CFG.jumpPower) or 110
                    if jp < 20 then jp = 20 end
                    if not hum.UseJumpPower then pcall(function() hum.UseJumpPower = true end) end
                    if hum.JumpPower ~= jp then hum.JumpPower = jp end
                    jumpDirty = true
                elseif jumpDirty then
                    if hum.JumpPower ~= 50 then hum.JumpPower = 50 end
                    jumpDirty = false
                end
            end
            updateNoclip(c)
            updateLight()

            -- 体力锁 / 食物锁 (分开控制, 各自每 0.1s 回写 100)
            if S.stamina then
                PE:FireServer("setStaminaOrFood", "stamina", 100)
            end
            if S.foodLock then
                PE:FireServer("setStaminaOrFood", "food", 100)
            end

            -- 防布娃娃 / 防饿 / 防累
            if S.antiRagdoll then
                PE:FireServer("ragdoll", c, false, nil)
                PE:FireServer("starving", c, false)
                PE:FireServer("tired", c, false)
            end

            -- 自动清零通缉 (实验: 通缉>0 才发 wantedPointsReason 负值)
            if S.autoWanted and gate("autoWanted", 2.5) then
                local wl = tonumber(LIVE.wanted) or 0
                if wl > 0 then
                    local pts = tonumber(LIVE.wantedPts) or 35
                    if pts <= 0 then pts = 35 end
                    PE:FireServer("wantedPointsReason", -math.abs(pts), "StOriel")
                end
            end

            -- 无限弹药: 本地 Ammo 值写 999 (实验, 只改本地 ValueBase)
            if S.infAmmo and gate("infAmmo", 0.5) then
                for _, d in ipairs(LP:GetDescendants()) do
                    if d:IsA("ValueBase") and d.Name == "Ammo" then
                        pcall(function() d.Value = 999 end)
                    end
                end
            end

            -- 自动交互(最近提示)
            if S.autoInteract then
                local e = nearestPrompt(rp, CFG.radius)
                if e then tryInteract(e.part) end
            end

            -- 半径内全部提示一起触发 (不止最近一个)
            if S.interactAll and gate("interactAll", 0.5) then
                ensurePrompts(CFG.promptTTL)
                for _, e2 in ipairs(promptCache) do
                    local p2, pr2 = e2.part, e2.prompt
                    if p2.Parent and pr2 and pr2.Parent and pr2.Enabled
                        and (p2.Position - rp).Magnitude <= CFG.radius then
                        tryInteract(p2)
                    end
                end
            end

            -- 自动偷现金 (并发 burst 个)
            if S.steal then
                local parts = rewardParts()
                local fired = 0
                for _, p in ipairs(parts) do
                    if fired >= CFG.burst then break end
                    if tryInteract(p) then fired = fired + 1 end
                end
            end

            -- 自动 StartHack
            if S.autoHack then
                local hk = startHackEntity()
                if hk and hk:IsA("BasePart") then
                    if (hk.Position - rp).Magnitude > 10 then
                        if os.clock() - lastTP > 0.6 then
                            lastTP = os.clock()
                            teleportTo(hk.Position)
                        end
                    else
                        tryInteract(hk)
                    end
                end
            end

            -- 全自动流水线: 有现金偷现金, 没现金去 StartHack
            if S.farm then
                local parts = rewardParts()
                if #parts > 0 then
                    local fired = 0
                    for _, p in ipairs(parts) do
                        if fired >= CFG.burst then break end
                        if tryInteract(p) then fired = fired + 1 end
                    end
                else
                    local hk = startHackEntity()
                    if hk and hk:IsA("BasePart") then
                        if (hk.Position - rp).Magnitude > 10 then
                            if os.clock() - lastTP > 0.6 then
                                lastTP = os.clock()
                                teleportTo(hk.Position)
                            end
                        else
                            tryInteract(hk)
                        end
                    end
                end
            end

            -- 自动瞄准
            aimTarget = nil
            if S.autoAim or S.autoFire then
                local vic = findVictim(CFG.fireRange)
                aimTarget = vic
                if S.autoAim and vic and gate("aim", CFG.aimGap) then
                    local d = vic.head.Position - rp
                    local flat = Vector3.new(d.X, 0, d.Z).Magnitude
                    local pitch = -math.deg(math.atan2(d.Y, flat))
                    local yaw = math.deg(math.atan2(-d.X, -d.Z))
                    if CFG.aimPitchFlip then pitch = -pitch end
                    if CFG.aimYawFlip then yaw = -yaw end
                    UE:FireServer("charRot", Vector2.new(pitch, yaw))
                end
            end

            -- 自动开火: bullet 结构已按 21:54 实测抓包修正(无 plr 字段) + 补发真实 damage 命中包
            if S.autoFire and aimTarget and gate("fire", CFG.fireGap) then
                local pos = aimTarget.head.Position
                local weapon = currentWeaponName() or "Fist"
                PE:FireServer("bullet", {
                    weaponName = weapon,
                    posDestroyX = pos.X,
                    pos = pos,
                })
                if aimTarget.plr then
                    local rd = pos - rp
                    if rd.Magnitude > 0.01 then rd = rd.Unit else rd = Vector3.new(0, 0, -1) end
                    PE:FireServer("damage", {
                        bodyParts = { { "Head", 1 } },
                        shotCode = { rp, rd },
                        damageFactor = tonumber(CFG.damageFactor) or 1.5,
                        target = aimTarget.plr,
                        pos = pos,
                    })
                end
            end

            -- 自动解铐
            if S.autoUncuff and gate("uncuff", 1.0) then
                task.spawn(function()
                    pcall(function() PF:InvokeServer("handcuff", LP, false) end)
                end)
            end

            -- 载具: 档位锁 + 补油 + 无限油
            if S.vehSpeed or S.vehFuel or S.infFuel then
                local hum = c:FindFirstChildOfClass("Humanoid")
                if hum and hum.Sit then
                    if S.vehSpeed and gate("vehSpeed", 0.3) then
                        PE:FireServer("vehicle", "gearSpeed", tonumber(CFG.vehGear) or 121)
                    end
                    if S.infFuel and gate("infFuel", 0.25) then
                        local fv = findMyFuel()
                        if fv then
                            local val = tonumber(CFG.fuelValue) or 100
                            if val < 1 then val = 100 end
                            pcall(function() fv.Value = val end)
                            PE:FireServer("propertyListener", fv, val)
                        end
                    end
                    if S.vehFuel and gate("vehFuel", 2.0) then
                        local fv = findMyFuel()
                        if fv then
                            local model = fv.Parent and fv.Parent.Parent
                            local prompt = findGasPrompt()
                            if model and prompt and not S.infFuel then
                                task.spawn(function()
                                    pcall(function() PF:InvokeServer("refuel", model, prompt, nil) end)
                                    task.wait(0.8)
                                    pcall(function() PE:FireServer("stopRefuel") end)
                                end)
                            end
                            if not S.infFuel then pcall(function() fv.Value = tonumber(CFG.fuelValue) or 100 end) end
                            PE:FireServer("propertyListener", fv, tonumber(CFG.fuelValue) or 100)
                        end
                    end
                end
            end

            -- 通缉≥1 自动传送到收藏槽 1 (先在传送页存槽 1)
            if S.autoFlee and gate("autoFlee", CFG.fleeMinGap) then
                local wl = tonumber(LIVE.wanted) or 0
                if wl > 0 and favs[1] and (favs[1] - rp).Magnitude > 25 then
                    teleportTo(favs[1])
                end
            end

            -- 自动躲警察: 通缉>0 且有其他玩家进入危险半径 → 传到最远收藏槽 / 反方向随机跳
            if S.autoEvade and (tonumber(LIVE.wanted) or 0) > 0 then
                local threat = nearestPlayer()
                if threat then
                    local tdist = (threat.root.Position - rp).Magnitude
                    local triggerR = tonumber(CFG.evadeRadius) or 100
                    if triggerR < 20 then triggerR = 20 end
                    if tdist <= triggerR and gate("autoEvade", tonumber(CFG.evadeGap) or 2.0) then
                        local tp = threat.root.Position
                        local bestPos, bestScore = nil, -1
                        for i = 1, 3 do
                            local f = favs[i]
                            if f then
                                local df = (f - tp).Magnitude
                                if df > bestScore then
                                    bestScore = df
                                    bestPos = f
                                end
                            end
                        end
                        if bestPos and bestScore > triggerR then
                            teleportTo(bestPos)
                        else
                            local away = rp - tp
                            if away.Magnitude < 1 then away = Vector3.new(1, 0, 0) end
                            away = away.Unit
                            local ang = (math.random() - 0.5) * math.rad(70)
                            local dir = CFrame.Angles(0, ang, 0):VectorToWorldSpace(away)
                            local jump = tonumber(CFG.evadeJump) or 220
                            if jump < 50 then jump = 50 end
                            teleportTo(rp + dir * jump + Vector3.new(0, 4, 0))
                        end
                        EVADE.count = EVADE.count + 1
                    end
                end
            end

            -- 自动治疗 / 自动翻车 / 被铐被关自动挣脱 (基于 getTrackedPrompts 的提示名)
            if S.autoHeal and gate("autoHeal", 0.5) then
                local humH = c:FindFirstChildOfClass("Humanoid")
                if humH and humH.Health > 0 and humH.Health < (tonumber(CFG.healBelow) or 60) then
                    local e = findPromptByKeys({ "medickit", "medic", "heal", "治疗" }, 80)
                    if e and gate(e.part, CFG.hitGap) then fireInteract(e.part) end
                end
            end
            if S.autoUnflip and gate("autoUnflip", 0.8) then
                local e = findPromptByKeys({ "unflip" }, 100)
                if e and gate(e.part, CFG.hitGap) then fireInteract(e.part) end
            end
            if S.autoEscape and gate("autoEscape", 0.8) then
                local e = findPromptByKeys({ "arrestedhelpescape", "arrestedjail", "handcuffs", "handcuff", "escape", "jail" }, 100)
                if e and gate(e.part, CFG.hitGap) then fireInteract(e.part) end
            end
            -- 自动打爆追兵轮胎 (通缉>0 且其他玩家坐在载具里)
            if S.autoTire and (tonumber(LIVE.wanted) or 0) > 0 and gate("autoTire", tonumber(CFG.tireGap) or 1.2) then
                attackTiresOfNearestPolice()
            end

            -- 防 AFK: 6~12s 内在 6 格范围随机挪一步 (固定时间戳, 不因每 tick 重掷而缩短)
            if S.afkMove and os.clock() >= nextAfkAt then
                nextAfkAt = os.clock() + math.random(CFG.afkGapMin, CFG.afkGapMax)
                local ang = math.random() * math.pi * 2
                local r = math.random() * CFG.afkRadius
                teleportTo(rp + Vector3.new(math.cos(ang) * r, 0, math.sin(ang) * r))
            end

            -- 标记
            if S.esp and gate("espScan", 0.40) then applyESP() end
            if S.playerESP and gate("pespScan", 0.15) then applyPlayerESP() end
        end)
        if not ok and err then
            local wnow = os.clock()
            if wnow - lastLoopWarn > 5 then   -- 同一错误不刷屏, 5s 一次
                lastLoopWarn = wnow
                warn("[StOriel] loop: " .. tostring(err))
            end
        end
    end
end)

-- 破解主循环 (独立 task, 买工具会 yield 不卡主循环)
task.spawn(function()
    while running do
        local crackOn = S.crackAll or S.autoATM or S.autoCash
        task.wait(crackOn and (0.6 + math.random() * 0.3) or 1.5)
        if os.clock() >= nextCrackGc then
            nextCrackGc = os.clock() + 60
            local gnow = os.clock()
            for k, t in pairs(CRACK.lastCrack) do
                if gnow - t > 120 then CRACK.lastCrack[k] = nil end
            end
            for k, t in pairs(CRACK.noMoneyUntil) do
                if gnow > t + 5 then CRACK.noMoneyUntil[k] = nil end
            end
        end
        if S.crackAll or S.autoATM or S.autoCash then
            local ok, err = pcall(function()
                if CRACK.buying then return end
                local targets = scanTargets()
                for _, t in ipairs(targets) do
                    local want = S.crackAll
                        or (S.autoATM and t.tag == "ATM")
                        or (S.autoCash and t.tag == "Cash" and not (S.steal or S.farm))
                    if want and crackOne(t) then
                        task.wait(1.2 + math.random() * 0.6)
                        break
                    end
                end
            end)
            if not ok then
                local wnow = os.clock()
                if wnow - lastCrackWarn > 5 then
                    lastCrackWarn = wnow
                    warn("[StOriel] crack: " .. tostring(err))
                end
            end
        end
    end
end)

-- 相机跟随 (自动瞄准)
hubConns[#hubConns + 1] = RunService.RenderStepped:Connect(function(dt)
    fpsFrames = fpsFrames + 1
    if running then pcall(updateFly, dt or (1 / 60)) end
    if not running or not S.autoAim or not aimTarget then return end
    local cam = WS.CurrentCamera
    local head = aimTarget.head
    if cam and head then
        pcall(function()
            cam.CFrame = CFrame.lookAt(cam.CFrame.Position, head.Position)
        end)
    end
end)

-- 无限跳
hubConns[#hubConns + 1] = UIS.JumpRequest:Connect(function()
    if not running or not S.infJump then return end
    local c = getChar()
    local hum = c and c:FindFirstChildOfClass("Humanoid")
    if hum and hum.Health > 0 then
        pcall(function() hum:ChangeState(Enum.HumanoidStateType.Jumping) end)
    end
end)

-- ================= 原生 HUD =================

hudGui = Instance.new("ScreenGui")
hudGui.Name = "StOriel_Hud"
hudGui.ResetOnSpawn = false
local hudOK = pcall(function()
    hudGui.Parent = (gethui and gethui()) or game:GetService("CoreGui")
end)
if not hudOK or not hudGui.Parent then
    hudGui.Parent = LP:WaitForChild("PlayerGui")
end

local hudLabel = Instance.new("TextLabel")
hudLabel.Size = UDim2.new(0, 560, 0, 24)
hudLabel.Position = UDim2.new(0, 12, 0, 12)
hudLabel.BackgroundColor3 = Color3.fromRGB(15, 15, 20)
hudLabel.BackgroundTransparency = 0.35
hudLabel.BorderSizePixel = 0
hudLabel.TextColor3 = Color3.fromRGB(235, 240, 235)
hudLabel.TextSize = 13
hudLabel.Font = Enum.Font.GothamMedium
hudLabel.TextXAlignment = Enum.TextXAlignment.Left
hudLabel.Text = "Cash ?  Wanted ?  Food ?  Stamina ?"
hudLabel.Parent = hudGui
local hudCorner = Instance.new("UICorner")
hudCorner.CornerRadius = UDim.new(0, 6)
hudCorner.Parent = hudLabel
local hudPad = Instance.new("UIPadding")
hudPad.PaddingLeft = UDim.new(0, 8)
hudPad.Parent = hudLabel

task.spawn(function()
    local lastText = ""
    while running do
        task.wait(0.2)
        local now = os.clock()
        if now - fpsAt >= 1 then
            fpsValue = math.floor(fpsFrames / (now - fpsAt) + 0.5)
            fpsFrames = 0
            fpsAt = now
        end
        local root = getRoot()
        local posTxt = "?"
        if root then
            local pp = root.Position
            posTxt = string.format("%.0f,%.0f,%.0f", pp.X, pp.Y, pp.Z)
        end
        local text = string.format(
            "Cash %s  Wanted %s  Food %s  Stamina %s  |  破%d 捡%d 买%d 躲%d  |  玩%d FPS%d (%s)",
            LIVE.cash, LIVE.wanted,
            LIVE.food and tostring(math.floor(LIVE.food)) or "?",
            LIVE.stamina and tostring(math.floor(LIVE.stamina)) or "?",
            CRACK.cracked, CRACK.cash, CRACK.bought, EVADE.count,
            #Players:GetPlayers(), fpsValue, posTxt)
        if text ~= lastText then
            lastText = text
            hudLabel.Text = text
        end
        hudGui.Enabled = S.showHud
    end
end)

-- ================= WindUI =================

local WindUI
do
    -- v19: WindUI 本地缓存 —— 第一次下载后存 xloy_WindUI_cache.lua, 之后秒载, 不再每次拉 1.3MB
    local cachePath = "xloy_WindUI_cache.lua"
    local function tryLoad(src)
        if type(src) ~= "string" or #src < 200000 then return nil end
        local fn = loadstring(src, "=WindUI")
        if type(fn) ~= "function" then return nil end
        local ok, res = pcall(fn)
        if ok and type(res) == "table" then return res end
        return nil
    end
    if type(readfile) == "function" then
        local okr, cached = pcall(readfile, cachePath)
        if okr then WindUI = tryLoad(cached) end
    end
    if not WindUI then
        local urls = {
            "https://raw.githubusercontent.com/Footagesus/WindUI/main/dist/main.lua",
            "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua",
        }
        for _, url in ipairs(urls) do
            local okh, body = pcall(function() return game:HttpGet(url) end)
            local res = nil
            if okh then res = tryLoad(body) end
            if res then
                WindUI = res
                if type(writefile) == "function" then pcall(writefile, cachePath, body) end
                break
            end
            warn("[StOriel] WindUI 源失败: " .. url .. " -> " .. tostring(okh and "loadstring 失败" or body))
        end
    end
end
if not WindUI then
    warn("[StOriel] WindUI 加载失败, 检查执行器的 loadstring / HttpGet")
    running = false
    unHook()
    for _, c in ipairs(hubConns) do pcall(function() c:Disconnect() end) end
    hubConns = {}
    clearESP()
    pcall(function() hudGui:Destroy() end)
    if _G.StOrielHub == EMAPI then _G.StOrielHub = nil end
    if type(getgenv) == "function" then
        pcall(function()
            local g = getgenv()
            if g.StOrielHub == EMAPI then g.StOrielHub = nil end
        end)
    end
    return
end

local function notify(title, content)
    pcall(function()
        WindUI:Notify({
            Title = title,
            Content = content,
            Icon = "solar:bell-bold",
            Duration = 4,
        })
    end)
end

Window = WindUI:CreateWindow({
    Title = "xloy付费版",
    Author = "StOriel",
    Icon = "solar:shield-bold",
    Folder = "StOrielHub",
    Size = UDim2.fromOffset(560, 430),
    Theme = "Dark",
    ToggleKey = Enum.KeyCode.RightShift,
    Topbar = { Height = 44, ButtonsType = "Default" },   -- v16: Default 图标键(方形, 手机也能看见符号)
    -- 手机端: 悬浮按钮开窗 (手机没有 RightShift)
    OpenButton = {
        Title = "xloy付费版",
        Enabled = true,
        Draggable = true,
        OnlyMobile = false,
        CornerRadius = UDim.new(1, 0),
        StrokeThickness = 2,
        Scale = 0.55,
        Color = ColorSequence.new(Color3.fromRGB(90, 200, 255)),
    },
})

-- v18: 界面缩放 —— 默认按设备屏幕自动适配 (autoUi=true); 关掉后用手动值 S.uiScale (0.50~1.00)
local function autoUiScaleValue()
    local vp = (workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize) or Vector2.new(1280, 720)
    local sc = math.min(vp.X * 0.62 / 560, vp.Y * 0.78 / 430)
    return math.clamp(sc, 0.45, 0.95)
end

local function applyUiScale()
    local sc = S.autoUi and autoUiScaleValue() or (tonumber(S.uiScale) or 0.70)
    pcall(function() Window:SetUIScale(sc) end)
    return sc
end

applyUiScale()

-- 自动适配开着时: 屏幕旋转 / 分辨率变化 / 换相机 → 重新算缩放
do
    local function bindViewport()
        local cam = workspace.CurrentCamera
        if not cam then return end
        local c = cam:GetPropertyChangedSignal("ViewportSize"):Connect(function()
            if S.autoUi then pcall(applyUiScale) end
        end)
        hubConns[#hubConns + 1] = c
    end
    pcall(bindViewport)
    pcall(function()
        hubConns[#hubConns + 1] = workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindViewport)
    end)
end


-- ================= 右上角三键 (v18): 保留 WindUI 自带的 − / □ / ×, 只接管 □ 和 × 的点击 =================
-- − (Minimize): 原生行为就是 Window:Close() 收起窗口; IsPC=false 后 PC/手机都显示胶囊, 点胶囊恢复
-- □ (Fullscreen): 原生是全屏 -> 改成"横向/还原" (560x430 ↔ 屏宽-60, 700~980 x 300)
-- × (Close): 原生弹出确认框只关窗口 -> 改成"关闭脚本" (卸载 Hub/Stealth, 有加载器连加载器一起退出)
do
    -- PC 上也显示 OpenButton 胶囊 (原本只在触屏端收起后显示)
    pcall(function() Window.IsPC = false end)

    local nativeBtn = {}
    pcall(function()
        for _, x in pairs(Window.TopBarButtons or {}) do
            if x and x.Object and (x.Name == "Close" or x.Name == "Minimize" or x.Name == "Fullscreen") then
                nativeBtn[x.Name] = x.Object
            end
        end
    end)

    -- 在原生键上盖一层透明按钮接管点击 (原生回调不再触发; 不删不藏原按钮)
    local function cover(obj, fn)
        if not obj then return end
        pcall(function()
            local old = obj:FindFirstChild("XloyHit")
            if old then old:Destroy() end
            local hit = Instance.new("TextButton")
            hit.Name = "XloyHit"
            hit.BackgroundTransparency = 1
            hit.Text = ""
            hit.AutoButtonColor = false
            hit.Size = UDim2.new(1, 0, 1, 0)
            hit.Position = UDim2.new(0, 0, 0, 0)
            hit.ZIndex = 100000
            hit.Active = true
            hit.Parent = obj
            hit.MouseButton1Click:Connect(function()
                local okC, errC = pcall(fn)
                if not okC then warn("[xloy] topbar: " .. tostring(errC)) end
            end)
        end)
    end

    -- □ : 横向 / 还原
    local wide = false
    local NORMAL_SIZE = UDim2.fromOffset(560, 430)
    cover(nativeBtn["Fullscreen"], function()
        wide = not wide
        if wide then
            local vp = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
            local w = math.clamp(math.floor(vp.X - 60), 700, 980)
            Window:SetSize(UDim2.fromOffset(w, 300))
        else
            Window:SetSize(NORMAL_SIZE)
        end
        if type(Window.SetToTheCenter) == "function" then Window:SetToTheCenter() end
    end)

    -- × : 关闭脚本
    cover(nativeBtn["Close"], function()
        task.spawn(function()
            local g = _G
            if type(getgenv) == "function" then
                local okE, env = pcall(getgenv)
                if okE and type(env) == "table" then g = env end
            end
            local loader = rawget(_G, "StOrielSecureLoader") or rawget(_G, "xloySecureLoader")
                or rawget(g, "StOrielSecureLoader") or rawget(g, "xloySecureLoader")
            if type(loader) == "table" and type(loader.unloadAll) == "function" then
                pcall(loader.unloadAll)
                pcall(function()
                    if type(loader.destroy) == "function" then loader.destroy() end
                end)
                return
            end
            for _, tag in ipairs({ "StOrielHub", "StOrielStealth" }) do
                local api = rawget(_G, tag) or rawget(g, tag)
                if type(api) == "table" and type(api.destroy) == "function" then pcall(api.destroy) end
            end
        end)
    end)
end

Window:Tag({ Title = "v19", Color = "ElementBackground" })

local toggles = {}

local function setState(key, value)
    S[key] = value
    if value == false and (key == "esp" or key == "playerESP") then
        clearESP()   -- 关掉显示就立刻清高亮, 不必再手动点「清掉全部标记」
    end
    saveCfg()
end

local function syncToggle(key)
    local el = toggles[key]
    if not el then return end
    if type(el.Set) == "function" then
        pcall(function() el:Set(S[key]) end)
    elseif type(el.SetValue) == "function" then
        pcall(function() el:SetValue(S[key]) end)
    end
end

local function addToggle(parent, key, title, desc)
    local el = parent:Toggle({
        Title = title,
        Desc = desc,
        Value = S[key],
        Callback = function(v) setState(key, v) end,
    })
    toggles[key] = el
    return el
end

local function setAll(only)
    for k in pairs(toggles) do
        local v = false
        if only and only[k] ~= nil then v = only[k] end
        S[k] = v
        syncToggle(k)
    end
    if not S.esp and not S.playerESP then clearESP() end
    saveCfg()
end

-- ---------- 生存 ----------
local tabSurvive = Window:Tab({ Title = "生存", Icon = "heart" })
local secStatus = tabSurvive:Section({ Title = "状态锁", Box = true, BoxBorder = true, Opened = true })
addToggle(secStatus, "stamina", "体力锁 100", "每 0.1s 发 setStaminaOrFood(\"stamina\", 100)")
addToggle(secStatus, "foodLock", "食物锁 100", "每 0.1s 发 setStaminaOrFood(\"food\", 100), 不开自动吃")
addToggle(secStatus, "antiRagdoll", "防布娃娃 / 防饿 / 防累", "ragdoll false + starving false + tired false")
addToggle(secStatus, "blockDamage", "拦截本机 takeDamage / ragdoll", "hook __namecall, 只拦 PlayerEvent")

-- ---------- 移动 / 基础 (v9) ----------
local tabMove = Window:Tab({ Title = "移动", Icon = "move" })
local secMove = tabMove:Section({ Title = "移动", Box = true, BoxBorder = true, Opened = true })
addToggle(secMove, "speed", "移速修改", "每 0.1s 写入 Humanoid.WalkSpeed, 关闭恢复 16")
secMove:Slider({
    Title = "移速数值",
    Desc = "当前 " .. CFG.walkSpeed,
    Value = { Min = 16, Max = 300, Default = CFG.walkSpeed },
    Step = 1,
    Callback = function(v) CFG.walkSpeed = v end,
})
addToggle(secMove, "jumpHack", "跳跃力强化", "写入 Humanoid.JumpPower, 关闭恢复 50")
secMove:Slider({
    Title = "跳跃力",
    Desc = "当前 " .. CFG.jumpPower,
    Value = { Min = 50, Max = 500, Default = CFG.jumpPower },
    Step = 5,
    Callback = function(v) CFG.jumpPower = v end,
})
addToggle(secMove, "infJump", "无限跳", "按跳跃键持续起跳")
addToggle(secMove, "fly", "飞行", "朝镜头方向飞; 手机转镜头转向, PC 用 WASD / Space / Shift 控向")
secMove:Slider({
    Title = "飞行速度",
    Desc = "当前 " .. CFG.flySpeed,
    Value = { Min = 10, Max = 300, Default = CFG.flySpeed },
    Step = 5,
    Callback = function(v) CFG.flySpeed = v end,
})
addToggle(secMove, "noclip", "穿墙 (Noclip)", "角色部件 CanCollide=false, 关闭自动恢复")
local secEnv = tabMove:Section({ Title = "环境", Box = true, BoxBorder = true, Opened = true })
addToggle(secEnv, "fullbright", "全亮 (Fullbright)", "本地改 Lighting 亮度/阴影/雾, 关闭恢复")

-- ---------- 刷钱 ----------
local tabMoney = Window:Tab({ Title = "刷钱", Icon = "coins" })
local secMoney = tabMoney:Section({ Title = "交互 · 偷钱", Box = true, BoxBorder = true, Opened = true })
addToggle(secMoney, "autoInteract", "自动交互 (最近提示)", "interacted + talkToMission")
addToggle(secMoney, "steal", "自动偷奖励现金 (Reward)", "每轮最多 " .. CFG.burst .. " 个, 同目标冷却 " .. CFG.hitGap .. "s")
addToggle(secMoney, "autoHack", "自动 StartHack 循环", "靠近 StartHack 并持续 talkToMission")
addToggle(secMoney, "farm", "全自动流水线 (Hack→偷)", "有现金偷现金, 没现金自动去 StartHack")
addToggle(secMoney, "esp", "标记 现金点 / ATM / 实体 / 载具", "Highlight 穿透, 受距离滑块限制")

local secMoneyCfg = tabMoney:Section({ Title = "参数", Box = true, BoxBorder = true, Opened = false })
secMoneyCfg:Slider({
    Title = "自动交互距离",
    Desc = "当前 " .. CFG.radius,
    Value = { Min = 4, Max = 40, Default = CFG.radius },
    Step = 1,
    Callback = function(v) CFG.radius = v end,
})
secMoneyCfg:Slider({
    Title = "每轮偷取个数",
    Desc = "当前 " .. CFG.burst,
    Value = { Min = 1, Max = 10, Default = CFG.burst },
    Step = 1,
    Callback = function(v) CFG.burst = v end,
})

-- ---------- 传送 ----------
local tabTP = Window:Tab({ Title = "传送", Icon = "map-pin" })

local secTP = tabTP:Section({ Title = "实体", Box = true, BoxBorder = true, Opened = true })
secTP:Button({
    Title = "传送到 StartHack", Icon = "zap",
    Callback = function()
        local hk = startHackEntity()
        if hk and hk:IsA("BasePart") then teleportTo(hk.Position)
        else notify("传送", "场景里没有 StartHack") end
    end,
})
secTP:Button({
    Title = "传送到最近 ATM", Icon = "landmark",
    Callback = function()
        local part = firstPartOf(atmModel())
        if part then teleportTo(part.Position)
        else notify("传送", "场景里没有 ATM") end
    end,
})
secTP:Button({
    Title = "传送到最近现金点", Icon = "banknote",
    Callback = function()
        local parts = rewardParts()
        if parts[1] then teleportTo(parts[1].Position)
        else notify("传送", "当前没有 Reward 现金点") end
    end,
})
secTP:Button({
    Title = "召唤最近车辆到身边", Icon = "car",
    Callback = function()
        local ok, msg = summonVehicle(false)
        if ok then notify("载具", "已把 " .. tostring(msg) .. " 召唤到身边")
        else notify("载具", msg) end
    end,
})

secTP:Button({
    Title = "传送到最近玩家", Icon = "users",
    Callback = function()
        local o = nearestPlayer()
        if o then
            local root = getRoot()
            local d = root and math.floor((o.root.Position - root.Position).Magnitude) or 0
            teleportTo(o.root.Position)
            notify("传送", "→ " .. o.plr.Name .. " (" .. d .. " 格)")
        else
            notify("传送", "当前没有其他活着的玩家")
        end
    end,
})
secTP:Button({
    Title = "传送到随机玩家", Icon = "shuffle",
    Callback = function()
        local list = otherPlayers()
        if #list > 0 then
            local o = list[math.random(1, #list)]
            teleportTo(o.root.Position)
            notify("传送", "→ " .. o.plr.Name)
        else
            notify("传送", "当前没有其他活着的玩家")
        end
    end,
})
secTP:Button({
    Title = "传送到最近载具", Icon = "car",
    Callback = function()
        local seat = nearestSeat()
        if seat then
            teleportTo(seat.Position)
            notify("传送", "已传到最近载具")
        else
            notify("载具", "附近没有载具座位")
        end
    end,
})

local secCoord = tabTP:Section({ Title = "自定义坐标", Box = true, BoxBorder = true, Opened = true })
local cx, cy, cz = -323.21, 2.85, 23.53
secCoord:Input({ Title = "X", Value = tostring(cx), Callback = function(v) cx = tonumber(v) or cx end })
secCoord:Input({ Title = "Y", Value = tostring(cy), Callback = function(v) cy = tonumber(v) or cy end })
secCoord:Input({ Title = "Z", Value = tostring(cz), Callback = function(v) cz = tonumber(v) or cz end })
secCoord:Button({
    Title = "传送到坐标", Icon = "navigation",
    Callback = function()
        teleportTo(Vector3.new(cx, cy, cz))
        notify("传送", string.format("(%.1f, %.1f, %.1f)", cx, cy, cz))
    end,
})

local secPreset = tabTP:Section({ Title = "坐标预设", Box = true, BoxBorder = true, Opened = true })
local selPreset = PRESET_LIST[1]
secPreset:Dropdown({
    Title = "选择点位",
    Values = PRESET_LIST,
    Value = selPreset,
    Callback = function(v) selPreset = v end,
})
secPreset:Button({
    Title = "传送到选中点", Icon = "send",
    Callback = function()
        local pos = presetPos(selPreset)
        if pos then
            teleportTo(pos)
            notify("传送", selPreset)
        else
            notify("传送", "没找到: " .. tostring(selPreset))
        end
    end,
})

local secFav = tabTP:Section({ Title = "收藏点 (跨会话保存, 槽 1 兼作逃生点)", Box = true, BoxBorder = true, Opened = true })
for i = 1, 3 do
    local slot = i
    secFav:Button({
        Title = "保存当前位置 → 槽 " .. slot, Icon = "save",
        Callback = function()
            local root = getRoot()
            if root then
                favs[slot] = root.Position
                saveFavs()
                notify("收藏点", "槽 " .. slot .. " 已记录并保存")
            else
                notify("收藏点", "没有角色")
            end
        end,
    })
    secFav:Button({
        Title = "传送到槽 " .. slot, Icon = "corner-down-right",
        Callback = function()
            if favs[slot] then
                teleportTo(favs[slot])
            else
                notify("收藏点", "槽 " .. slot .. " 是空的")
            end
        end,
    })
end

-- ---------- 战斗 ----------
local tabFight = Window:Tab({ Title = "战斗", Icon = "crosshair" })
local secShoot = tabFight:Section({ Title = "射击 (实验项)", Box = true, BoxBorder = true, Opened = true })
addToggle(secShoot, "autoAim", "自动瞄准 (相机+charRot)", "锁定最近人形; 偏了调 CFG.aimPitchFlip / aimYawFlip")
addToggle(secShoot, "autoFire", "自动开火 (bullet + damage)", "已按实测参数发 bullet{weaponName,posDestroyX,pos} + damage{target,bodyParts,shotCode,damageFactor,pos}")

secShoot:Input({
    Title = "开火距离", Value = tostring(CFG.fireRange),
    Callback = function(v) CFG.fireRange = tonumber(v) or CFG.fireRange end,
})

secShoot:Button({
    Title = "弹药写满 (本地, 实验)", Icon = "package",
    Callback = function()
        local n = 0
        for _, d in ipairs(LP:GetDescendants()) do
            if d:IsA("ValueBase") and d.Name == "Ammo" then
                pcall(function() d.Value = 999 end)
                n = n + 1
            end
        end
        notify("弹药", "改了 " .. n .. " 个 Ammo 值")
    end,
})
secShoot:Button({
    Title = "通缉清零 (仍待抓包验证)", Icon = "shield-off",
    Callback = function()
        local pts = LIVE.wantedPts or 35
        PE:FireServer("wantedPointsReason", -math.abs(pts), "StOriel")
        notify("通缉", "已发 -" .. tostring(pts) .. ", 看 AccessData 回没回 0")
    end,
})

secShoot:Input({
    Title = "开火间隔(秒)", Value = tostring(CFG.fireGap),
    Callback = function(v) CFG.fireGap = math.max(0.05, tonumber(v) or CFG.fireGap) end,
})
secShoot:Input({
    Title = "伤害倍率 damageFactor",
    Desc = "实测抓包默认 1.5(爆头), 可填 0.5~10",
    Value = tostring(CFG.damageFactor),
    Callback = function(v)
        local n = tonumber(v)
        if n then CFG.damageFactor = math.max(0.1, math.min(20, n)) end
    end,
})

local secCuff = tabFight:Section({ Title = "被捕", Box = true, BoxBorder = true, Opened = true })
addToggle(secCuff, "autoUncuff", "自动解铐", "每 1s InvokeServer(handcuff, LP, false)")

local secVeh = tabFight:Section({ Title = "载具", Box = true, BoxBorder = true, Opened = true })
addToggle(secVeh, "vehSpeed", "档位锁 (gearSpeed 数值)", "实测协议: vehicle gearSpeed <数值>, 默认 121, 可在下方改数值")
addToggle(secVeh, "vehFuel", "自动补油", "实测协议: propertyListener(Fuel NumberValue, 100), 已核对路径 Workspace.Gameplay.Vehicles.*.Config.Fuel")
addToggle(secVeh, "infFuel", "无限油 (锁满)", "坐着时每 0.25s 把当前载具 Config.Fuel 写满并 propertyListener 同步服务端; 实测协议, 若服务端限制容量会封顶")
secVeh:Slider({
    Title = "满油数值",
    Desc = "无限油/自动补油写入值 (当前 " .. CFG.fuelValue .. ")",
    Value = { Min = 20, Max = 999, Default = CFG.fuelValue },
    Step = 10,
    Callback = function(v) CFG.fuelValue = v end,
})
secVeh:Input({
    Title = "档位锁数值 gearSpeed", Value = tostring(CFG.vehGear),
    Callback = function(v) CFG.vehGear = tonumber(v) or CFG.vehGear end,
})
secVeh:Button({
    Title = "召唤车辆并上车", Icon = "car",
    Callback = function()
        local ok, msg = summonVehicle(true)
        if ok then notify("载具", "已召唤 " .. tostring(msg) .. " 并自动上车")
        else notify("载具", msg) end
    end,
})
secVeh:Button({
    Title = "远程上最近载具 (不召唤)", Icon = "armchair",
    Callback = function()
        local seat = nearestSeat()
        local c = getChar()
        if seat and c then
            task.spawn(function()
                pcall(function() PF:InvokeServer("enterVehicle", c, nil, seat) end)
            end)
        else
            notify("载具", "附近没载具座位")
        end
    end,
})
secVeh:Button({
    Title = "强制下车 (本地)", Icon = "x",
    Callback = function()
        local c = getChar()
        local hum = c and c:FindFirstChildOfClass("Humanoid")
        if hum and hum.Sit then
            pcall(function() hum.Sit = false end)
            notify("载具", "已尝试下车")
        else
            notify("载具", "当前没坐着")
        end
    end,
})

-- ---------- 任务 ----------
local tabJob = Window:Tab({ Title = "任务", Icon = "list-checks" })
local secJob = tabJob:Section({ Title = "任务 · 杂项", Box = true, BoxBorder = true, Opened = true })
secJob:Button({
    Title = "秒入出租车队 (Transit)", Icon = "taxi",
    Callback = function()
        PE:FireServer("questFastTravel", "JobJoinTeam", "Transit")
    end,
})
secJob:Button({
    Title = "交出租车任务 (Transit Vehicle Spawner)", Icon = "flag",
    Callback = function()
        PE:FireServer("questCompleted", "Transit Vehicle Spawner")
    end,
})
secJob:Button({
    Title = "交 Job 任务", Icon = "flag",
    Callback = function()
        PE:FireServer("questCompleted", "Job")
    end,
})
local customQuest = ""
secJob:Input({
    Title = "自定义任务名", Desc = "填 questCompleted 的任务名",
    Callback = function(v) customQuest = v end,
})
secJob:Button({
    Title = "提交自定义任务", Icon = "check",
    Callback = function()
        if customQuest ~= "" then
            PE:FireServer("questCompleted", customQuest)
            notify("任务", "questCompleted: " .. customQuest)
        else
            notify("任务", "先填任务名")
        end
    end,
})
secJob:Button({
    Title = "解除手铐", Icon = "unlock",
    Callback = function()
        pcall(function() PF:InvokeServer("handcuff", LP, false) end)
    end,
})
secJob:Button({
    Title = "吃汉堡 (removeById=2)", Icon = "sandwich",
    Callback = function()
        PE:FireServer("modifyInventory", { change = 1, removeById = 2 })
    end,
})
secJob:Button({
    Title = "吃甜甜圈 (removeById=3)", Icon = "cookie",
    Callback = function()
        PE:FireServer("modifyInventory", { change = 1, removeById = 3 })
    end,
})

-- ---------- 破解 ----------
local tabCrack = Window:Tab({ Title = "破解", Icon = "wrench" })
local secCrack = tabCrack:Section({ Title = "破解 / 捡钱 / 工具", Box = true, BoxBorder = true, Opened = true })
addToggle(secCrack, "crackAll", "全破解 (Cash/ATM/Safe/锁)", "扫全部破解点并执行, 缺工具自动买")
addToggle(secCrack, "autoATM", "自动 ATM", "只处理 ATM 类提示")
addToggle(secCrack, "autoCash", "自动捡钱 (Cash)", "只处理 Steal 提示")
addToggle(secCrack, "autoBuy", "自动买工具", "缺工具时自动开商店购买 (Decryption Circuit / Lockpick Device / Hacking Tool)")
secCrack:Button({
    Title = "立即执行一次", Icon = "play",
    Callback = function()
        task.spawn(function()
            local n = crackOnce(true)
            notify("破解", "这次触发 " .. n .. " 个目标 · " .. (CRACK.lastNotice ~= "" and CRACK.lastNotice or "无提示"))
        end)
    end,
})
secCrack:Button({
    Title = "打开商店", Icon = "store",
    Callback = function()
        if openShop() then
            notify("商店", "已发送打开指令")
        else
            notify("商店", "打不开: " .. (CRACK.lastNotice ~= "" and CRACK.lastNotice or "找不到商店交互点"))
        end
    end,
})
secCrack:Button({
    Title = "关闭商店", Icon = "x",
    Callback = function()
        closeShop()
        notify("商店", "已尝试关闭")
    end,
})
secCrack:Button({
    Title = "查看破解状态", Icon = "bar-chart-3",
    Callback = function()
        notify("破解状态", string.format("破解 %d · 捡钱 %d · 买工具 %d · 失败 %d · %s",
            CRACK.cracked, CRACK.cash, CRACK.bought, CRACK.buyFail,
            CRACK.lastNotice ~= "" and CRACK.lastNotice or "无"))
    end,
})

secCrack:Button({
    Title = "一键买齐三件工具", Icon = "shopping-cart",
    Callback = function()
        task.spawn(function()
            local names = { "Decryption Circuit", "Hacking Tool", "Lockpick Device" }
            local got = {}
            for _, nm in ipairs(names) do
                if findTool(nm) then
                    got[#got + 1] = nm .. ":已有"
                else
                    local ok = buyTool(nm, true)
                    got[#got + 1] = nm .. (ok and ":已买" or ":失败")
                    task.wait(1.5)   -- 等商店面板真正关掉再开下一件
                end
            end
            notify("工具", table.concat(got, " | "))
        end)
    end,
})

-- ---------- 扩展 ----------
local tabExt = Window:Tab({ Title = "扩展", Icon = "sparkles" })
local secExt = tabExt:Section({ Title = "自动 / 生存 (v6 新增)", Box = true, BoxBorder = true, Opened = true })
addToggle(secExt, "interactAll", "半径内全部提示都触发", "不止最近一个: 每 0.5s 触发交互半径内所有 ProximityPrompt")
addToggle(secExt, "autoWanted", "自动清零通缉 (实验)", "通缉>0 时每 2.5s 发 wantedPointsReason 负值")
addToggle(secExt, "infAmmo", "无限弹药 (本地, 实验)", "每 0.5s 把本地 Ammo 值写 999")
addToggle(secExt, "autoFlee", "通缉≥1 自动逃到收藏槽 1", "先在传送页「保存当前位置 → 槽 1」才有效, 3s 冷却")
addToggle(secExt, "autoEvade", "自动躲警察 (通缉时)", "通缉>0 且其他玩家进入危险半径: 传到离对方最远的收藏槽, 没收藏点则反方向随机跳走")
secExt:Slider({
    Title = "躲警察危险半径",
    Desc = "其他玩家靠近多少格触发 (当前 " .. CFG.evadeRadius .. ")",
    Value = { Min = 40, Max = 300, Default = CFG.evadeRadius },
    Step = 10,
    Callback = function(v) CFG.evadeRadius = v end,
})
secExt:Slider({
    Title = "无收藏点跳跃距离",
    Desc = "没有收藏点时朝反方向跳多少格 (当前 " .. CFG.evadeJump .. ")",
    Value = { Min = 100, Max = 500, Default = CFG.evadeJump },
    Step = 20,
    Callback = function(v) CFG.evadeJump = v end,
})
addToggle(secExt, "autoPause", "通缉≥1 自动停手", "自动关掉 farm / steal / autoHack / crack 类开关, 防继续涨通缉")
addToggle(secExt, "afkMove", "防 AFK 随机位移", "每 6~12s 在原地 6 格内随机挪一步")

local secExtExp = tabExt:Section({ Title = "实验按钮 (参数按抓包猜, 需 Focus 抓包确认)", Box = true, BoxBorder = true, Opened = true })
local combatStance = false
secExtExp:Button({
    Title = "切换战斗姿态 (combatMode)", Icon = "swords",
    Callback = function()
        combatStance = not combatStance
        PE:FireServer("combatMode", combatStance)
        notify("战斗姿态", "combatMode -> " .. tostring(combatStance))
    end,
})
secExtExp:Button({
    Title = "隐藏位置 hideCharacterLocation(true)", Icon = "eye-off",
    Callback = function()
        pcall(function() PF:InvokeServer("hideCharacterLocation", getChar() or LP, true) end)
        notify("隐蔽", "已发送 hideCharacterLocation(true)")
    end,
})
secExtExp:Button({
    Title = "取消隐藏 hideCharacterLocation(false)", Icon = "eye",
    Callback = function()
        pcall(function() PF:InvokeServer("hideCharacterLocation", getChar() or LP, false) end)
        notify("隐蔽", "已发送 hideCharacterLocation(false)")
    end,
})
secExtExp:Button({
    Title = "聚焦镜头 focusCamera", Icon = "camera",
    Callback = function()
        pcall(function() PE:FireServer("focusCamera") end)
        notify("镜头", "已发送 focusCamera()")
    end,
})
secExtExp:Button({
    Title = "调试: 打印最近 3 个收藏槽", Icon = "list",
    Callback = function()
        local out = {}
        for i = 1, 3 do
            local v = favs[i]
            out[#out + 1] = v and string.format("槽%d (%.0f,%.0f,%.0f)", i, v.X, v.Y, v.Z) or ("槽" .. i .. " 空")
        end
        notify("收藏点", table.concat(out, " | "))
    end,
})

-- ---------- 辅助 (v14) ----------
local tabAux = Window:Tab({ Title = "辅助", Icon = "life-buoy" })
local secAux = tabAux:Section({ Title = "自动应急", Box = true, BoxBorder = true, Opened = true })
addToggle(secAux, "autoHeal", "自动治疗 (血量低找 MedicKit)", "血量低于阈值自动触发附近 MedicKit 提示(interacted + talkToMission)")
secAux:Slider({
    Title = "自动治疗血量阈值",
    Desc = "当前 " .. CFG.healBelow,
    Value = { Min = 10, Max = 90, Default = CFG.healBelow },
    Step = 5,
    Callback = function(v) CFG.healBelow = v end,
})
addToggle(secAux, "autoUnflip", "自动翻车恢复 (Unflip)", "车翻/角色翻倒时自动触发附近 Unflip 提示")
addToggle(secAux, "autoEscape", "被铐/被关自动挣脱", "自动触发 Handcuffs / ArrestedJail / ArrestedHelpEscape 提示")
addToggle(secAux, "autoTire", "自动打爆追兵轮胎", "通缉>0 时对最近其他玩家所在的载具轮胎发 damage{targetTire,shotCode,pos}")
secAux:Slider({
    Title = "打轮胎距离上限",
    Desc = "当前 " .. CFG.tireRange,
    Value = { Min = 40, Max = 400, Default = CFG.tireRange },
    Step = 10,
    Callback = function(v) CFG.tireRange = v end,
})

-- ---------- 显示 ----------
local tabView = Window:Tab({ Title = "显示", Icon = "eye" })
local secView = tabView:Section({ Title = "ESP", Box = true, BoxBorder = true, Opened = true })
addToggle(secView, "playerESP", "玩家 ESP (名字 + 距离)", "Highlight + BillboardGui")
addToggle(secView, "showHud", "顶部状态条", "Cash / Wanted / Food / Stamina")
secView:Slider({
    Title = "ESP 距离上限",
    Desc = "当前 " .. CFG.espRange,
    Value = { Min = 50, Max = 1000, Default = CFG.espRange },
    Step = 10,
    Callback = function(v) CFG.espRange = v end,
})
secView:Button({
    Title = "清掉全部标记", Icon = "eraser",
    Callback = function()
        clearESP()
        setState("esp", false)
        setState("playerESP", false)
        syncToggle("esp")
        syncToggle("playerESP")
    end,
})

-- ---------- 监控 ----------
local tabMon = Window:Tab({ Title = "监控", Icon = "terminal" })
local secMon = tabMon:Section({ Title = "Remote 监视 / 日志", Box = true, BoxBorder = true, Opened = true })
addToggle(secMon, "consoleLog", "记录并输出到 F9 控制台", "OUT=本机发出, IN=服务端推送")
secMon:Button({
    Title = "显示最近 15 条", Icon = "list",
    Callback = function()
        local n = #LOG
        if n == 0 then
            notify("日志", "还没有记录, 先把上面的开关打开")
            return
        end
        local startAt = math.max(1, n - 14)
        for i = startAt, n do
            print("[StOriel] " .. LOG[i])
        end
        notify("日志", "已打印 " .. (n - startAt + 1) .. " 条到 F9")
    end,
})
secMon:Button({
    Title = "复制全部日志", Icon = "clipboard",
    Callback = function()
        pcall(function() setclipboard(table.concat(LOG, "\n")) end)
        notify("日志", "已复制 " .. #LOG .. " 条")
    end,
})
secMon:Button({
    Title = "保存日志到文件", Icon = "download",
    Callback = function()
        local ok, err = pcall(function()
            writefile("StOriel_log.txt", table.concat(LOG, "\n"))
        end)
        notify("日志", ok and "StOriel_log.txt 已写" or ("写文件失败: " .. tostring(err)))
    end,
})
secMon:Button({
    Title = "清空日志", Icon = "trash-2",
    Callback = function()
        for i = #LOG, 1, -1 do LOG[i] = nil end
        notify("日志", "已清空")
    end,
})
secMon:Paragraph({
    Title = "抓包器单独使用",
    Desc = "Probe / Focus 抓包器已拆成独立脚本, 不在主脚本里, 也不会随主脚本加载; 需要抓新协议时单独执行抓包脚本即可。",
    Icon = "solar:info-circle-bold",
})

local secManual = tabMon:Section({ Title = "手动调用台", Box = true, BoxBorder = true, Opened = false })
local mRemote, mMethod, mVerb, mArgs = "PlayerEvent", "FireServer", "interacted", "[]"
local remoteMap = { PlayerEvent = PE, PlayerFunc = PF, UnreliableEvent = UE, ChangeMoney = CM }
secManual:Dropdown({
    Title = "Remote", Values = { "PlayerEvent", "PlayerFunc", "UnreliableEvent", "ChangeMoney" },
    Value = mRemote, Callback = function(v) mRemote = v end,
})
secManual:Dropdown({
    Title = "方法", Values = { "FireServer", "InvokeServer" },
    Value = mMethod, Callback = function(v) mMethod = v end,
})
secManual:Input({
    Title = "verb", Value = mVerb, Callback = function(v) mVerb = v end,
})
secManual:Input({
    Title = "参数 (JSON 数组)", Desc = "字符串 @Workspace.Gameplay.Entities.StartHack 会解析成实例",
    Value = mArgs, Callback = function(v) mArgs = v end,
})
secManual:Button({
    Title = "执行调用", Icon = "play",
    Callback = function()
        local r = remoteMap[mRemote]
        if not r then notify("手动调用", "没有这个 remote"); return end
        local okd, list = pcall(function()
            local http = game:GetService("HttpService")
            local t = http:JSONDecode(mArgs ~= "" and mArgs or "[]")
            if type(t) ~= "table" then t = { t } end
            return t
        end)
        if not okd or type(list) ~= "table" then
            notify("手动调用", "参数不是合法 JSON")
            return
        end
        local function resolve(v)
            if type(v) == "string" and v:sub(1, 1) == "@" then
                local node = game
                for seg in string.gmatch(v:sub(2), "[^%.]+") do
                    if node then node = node:FindFirstChild(seg) end
                end
                return node or v
            end
            return v
        end
        local args = { mVerb }
        for _, v in ipairs(list) do args[#args + 1] = resolve(v) end
        local fn = r[mMethod]
        if not fn then notify("手动调用", "方法不存在"); return end
        local ok, res = pcall(fn, r, table.unpack(args))
        notify("手动调用", ok and ("返回: " .. tostring(res)) or ("失败: " .. tostring(res)))
    end,
})

-- ---------- 配置 ----------
local tabCfg = Window:Tab({ Title = "配置", Icon = "sliders-horizontal" })
local secUi = tabCfg:Section({ Title = "界面", Box = true, BoxBorder = true, Opened = true })
local autoUiToggle
autoUiToggle = secUi:Toggle({
    Title = "自动适配屏幕",
    Desc = "按设备分辨率自动计算缩放 (手机/平板/PC 自动适配, 旋转屏幕会重算); 关掉后用下面滑块手动调",
    Value = S.autoUi,
    Callback = function(v)
        S.autoUi = v
        applyUiScale()
        saveCfg()
    end,
})
secUi:Slider({
    Title = "界面缩放 (%)",
    Desc = "手动档 (拖动会自动关掉「自动适配屏幕」), 默认 70, 范围 50~100",
    Value = { Min = 50, Max = 100, Default = math.floor((tonumber(S.uiScale) or 0.70) * 100 + 0.5) },
    Step = 5,
    Callback = function(v)
        S.uiScale = v / 100
        if S.autoUi then
            S.autoUi = false
            pcall(function()
                if type(autoUiToggle) == "table" then
                    if type(autoUiToggle.Set) == "function" then
                        autoUiToggle:Set(false)
                    elseif type(autoUiToggle.SetValue) == "function" then
                        autoUiToggle:SetValue(false)
                    end
                end
            end)
        end
        applyUiScale()
        saveCfg()
    end,
})
local secPre = tabCfg:Section({ Title = "一键预设", Box = true, BoxBorder = true, Opened = true })
secPre:Button({
    Title = "刷钱预设", Icon = "coins",
    Callback = function()
        setAll({
            stamina = true, foodLock = true, antiRagdoll = true,
            autoInteract = true, steal = true, autoHack = true, farm = true,
            autoCash = true, autoBuy = true, showHud = true,
        })
        notify("预设", "刷钱")
    end,
})
secPre:Button({
    Title = "破解预设", Icon = "wrench",
    Callback = function()
        setAll({
            stamina = true, foodLock = true, antiRagdoll = true,
            crackAll = true, autoATM = true, autoCash = true, autoBuy = true,
            showHud = true,
        })
        notify("预设", "破解")
    end,
})
secPre:Button({
    Title = "任务预设", Icon = "list-checks",
    Callback = function()
        setAll({ stamina = true, foodLock = true, antiRagdoll = true, autoInteract = true, showHud = true })
        notify("预设", "任务")
    end,
})
secPre:Button({
    Title = "安全预设", Icon = "shield",
    Callback = function()
        setAll({ stamina = true, foodLock = true, autoUncuff = true, showHud = true })
        notify("预设", "安全")
    end,
})
secPre:Button({
    Title = "全部关闭", Icon = "power",
    Callback = function()
        setAll(nil)
        notify("预设", "全关")
    end,
})

local secKey = tabCfg:Section({ Title = "热键", Box = true, BoxBorder = true, Opened = true })
tabCfg:Paragraph({
    Title = "F2 流水线 · F3 偷现金 · F4 自动瞄准 · F5 体力锁 · F6 自动开火 · F7 自动交互 · F8 ESP · F9 解铐",
    Desc = "RightShift 开关窗口; 热键由 UserInputService 监听, 在输入框打字时自动忽略",
})
hubConns[#hubConns + 1] = UIS.InputBegan:Connect(function(input, gp)
    if gp or not running then return end
    local k = input.KeyCode
    if k == Enum.KeyCode.F2 then
        setState("farm", not S.farm)
        syncToggle("farm")
    elseif k == Enum.KeyCode.F3 then
        setState("steal", not S.steal)
        syncToggle("steal")
    elseif k == Enum.KeyCode.F4 then
        setState("autoAim", not S.autoAim)
        syncToggle("autoAim")
    elseif k == Enum.KeyCode.F5 then
        setState("stamina", not S.stamina)
        syncToggle("stamina")
    elseif k == Enum.KeyCode.F6 then
        setState("autoFire", not S.autoFire)
        syncToggle("autoFire")
    elseif k == Enum.KeyCode.F7 then
        setState("autoInteract", not S.autoInteract)
        syncToggle("autoInteract")
    elseif k == Enum.KeyCode.F8 then
        setState("esp", not S.esp)
        syncToggle("esp")
    elseif k == Enum.KeyCode.F9 then
        setState("autoUncuff", not S.autoUncuff)
        syncToggle("autoUncuff")
    end
end)

-- ---------- 关于 ----------
local tabAbout = Window:Tab({ Title = "关于", Icon = "info" })
tabAbout:Paragraph({
    Title = "xloy付费版 v19",
    Desc = "协议来自 12-22 ~ 12-26 抓包, 未验证项标了 实验。v6: 扩展页签 (全提示触发/自动清零通缉/无限弹药/自动逃跑/自动停手/防AFK) + 玩家传送 + 收藏点跨会话 + FPS/坐标 HUD + 玩家血量 ESP。\nRightShift 开关窗口; 配置自动存到 " .. CFG.savePath .. "。\n_G.StOrielHub 暴露 state / cfg / pe / pf / ue / teleport / interact / rewards / startHack / log / destroy。",
    Icon = "solar:info-circle-bold",
})

-- ================= 扩展循环: 通缉自动停手 =================

task.spawn(function()
    while running do
        task.wait(1.0)
        if S.autoPause then
            local wl = tonumber(LIVE.wanted) or 0
            if wl > 0 then
                local changed = false
                for _, k in ipairs({ "farm", "steal", "autoHack", "crackAll",
                                     "autoATM", "autoCash", "interactAll" }) do
                    if S[k] then
                        S[k] = false
                        syncToggle(k)
                        changed = true
                    end
                end
                if changed then saveCfg() end
            end
        end
    end
end)

-- ================= 对外接口 =================

_G.StOrielHub = {
    state = S,
    cfg = CFG,
    live = LIVE,
    pe = PE, pf = PF, ue = UE, accessData = AD, changeMoney = CM,
    teleport = teleportTo,
    interact = fireInteract,
    rewards = rewardParts,
    startHack = startHackEntity,
    log = LOG,
    notify = notify,
    crack = CRACK,
    evade = EVADE,
    summonVehicle = summonVehicle,
    attackTires = attackTiresOfNearestPolice,
    crackOnce = crackOnce,
    crackOne = crackOne,
    scanTargets = scanTargets,
    classifyPrompt = classifyPrompt,
    findTool = findTool,
    equipTool = equipTool,
    buyTool = buyTool,
    openShop = openShop,
    closeShop = closeShop,
    fireBtn = fireBtn,
    destroy = function()
        running = false
        CRACK.buying = false
        unHook()
        for _, c in ipairs(hubConns) do pcall(function() c:Disconnect() end) end
        hubConns = {}
        clearESP()
        pcall(function() Window:Destroy() end)
        pcall(function() hudGui:Destroy() end)
        -- 只清还指向本实例的注册, 防止旧实例销毁时把新实例的全局表抹掉
        if type(_G.StOrielHub) == "table" and _G.StOrielHub.state == S then
            _G.StOrielHub = nil
        end
        if type(getgenv) == "function" then
            pcall(function()
                local g = getgenv()
                if type(g.StOrielHub) == "table" and g.StOrielHub.state == S then
                    g.StOrielHub = nil
                end
            end)
        end
    end,
}

if type(getgenv) == "function" then
    pcall(function() getgenv().StOrielHub = _G.StOrielHub end)
end

print("[StOriel] 装载完成 v19, hook=" .. tostring(hookOK) .. ", WindUI=" .. tostring(WindUI.Version))
end)

-- ================= 结果汇总: 明确提示成功 / 失败 =================

local function __has(tag)
    local g = __upG()
    local api = g[tag] or rawget(_G, tag)
    return type(api) == "table"
end

local function __desc(ok, err, tag)
    if not ok then return "错误: " .. tostring(err) end
    if not __has(tag) then return "未产出 " .. tag end
    return "OK"
end

local __s1 = __desc(__ok1, __err1, "StOrielStealth")
local __s2 = __desc(__ok2, __err2, "StOrielHub")
local __all = (__s1 == "OK") and (__s2 == "OK")

_G.StOrielAllInOne = {
    ok = __all,
    stealth = __s1, hub = __s2,
}

if __all then
    print("[AllInOne] 脚本加载成功 | Stealth=" .. __s1 .. " | Hub=" .. __s2)
else
    warn("[AllInOne] 脚本加载失败 | Stealth=" .. __s1 .. " | Hub=" .. __s2)
end
