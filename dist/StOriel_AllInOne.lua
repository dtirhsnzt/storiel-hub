--[[
    xloy AllInOne v2 · 圣奥里 (StOriel) 三件套合并脚本 (单次粘贴 / 单次 loadstring)
    内置顺序: Stealth v5 (反作弊绕过) → Hub v7 (功能面板) → Probe v8 (抓包器)
    用法: 整段粘贴执行; 或 loadstring(game:HttpGet(".../dist/StOriel_AllInOne.lua"))()
    三段各自 pcall 包裹: 一段报错不拖死其余两段, 重跑先按栈顶到底卸旧三件套, 不叠 hook
    结束提示: "[AllInOne] 脚本加载成功" 或 "[AllInOne] 脚本加载失败 | Stealth=.. Hub=.. Probe=.."
    卸载: getgenv().StOrielProbe.destroy() / getgenv().StOrielHub.destroy() / getgenv().StOrielStealth.destroy()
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
    for _, tag in ipairs({ "StOrielProbe", "StOrielHub", "StOrielStealth" }) do
        local api = g[tag] or rawget(_G, tag)
        if type(api) == "table" and type(api.destroy) == "function" then
            pcall(api.destroy)
        end
    end
end
task.wait(0.3)

-- ======================= part 1/3: StOriel_Stealth.lua (StOrielStealth) =======================
local __ok1, __err1 = pcall(function()
--[[
    StOriel Stealth v5 · 圣奥里 (StOriel) 反检测 / 反作弊绕过层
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
    autoStopOnAlert = true,   -- 可疑检测消息 → 关 Hub 开关
    quietAfterAlert = 15,     -- 告警后多少秒内拦掉执行器发起的全部 PE/PF/UE 调用
    maxTeleport     = 500,    -- charPivotTo 单段上限 (studs)
    tpChain         = true,   -- 超距传送拆成多段短跳而不是直接拒绝
    hopDelay        = 0.35,   -- 短跳间隔(秒), 实际乘 0.9~1.1 抖动
    alertWindow     = 8,      -- 弱告警词二次确认窗口(秒)
    allowName       = {},     -- 放行名单: remote 名/父级名含这些子串时永不按可疑名拦截
    freezeLocalAC   = false,  -- true=禁用本地名字可疑的 LocalScript (可能被服务端心跳发现, 默认关)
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
    -- 每 verb 最小间隔(秒), 实际乘 0.8~1.2 抖动。只作用于 FireServer
    gaps = {
        charPivotTo      = 0.80,
        interacted       = 0.15,
        bullet           = 0.12,
        damage           = 0.10,
        charRot          = 0.05,
        setStaminaOrFood = 0.80,
        questCompleted   = 0.50,
        questFastTravel  = 0.80,
        equipItem        = 0.25,
        modifyInventory  = 0.40,
        ragdoll          = 0.30,
        starving         = 0.40,
        tired            = 0.40,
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
}

local alive = true
local oldNamecall = nil
local hookedNamecall = nil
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
local function shouldBlock(self)
    if self == GA then
        if CFG.blockReportGA then return true, "ReportGoogleAnalyticsEvent" end
        return false   -- GA 开关关掉后不再吃名字规则, 否则 ReportGA 会被 report/analytic 再次命中
    end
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

-- 启动时只统计一下, 实际拦截走 shouldBlock 的运行时判定
local scanCount = 0
for _, d in ipairs(RS:GetDescendants()) do
    local cn = d.ClassName
    if (cn == "RemoteEvent" or cn == "RemoteFunction" or cn == "UnreliableRemoteEvent")
        and not PROTECT[d] and d ~= GA then
        local nm, pm = d.Name, ""
        pcall(function() pm = d.Parent and d.Parent.Name or "" end)
        if (nameSuspicious(nm) or nameSuspicious(pm))
            and not (nameAllowed(nm) or nameAllowed(pm)) then
            scanCount = scanCount + 1
        end
    end
end

local checkCallerFn = type(checkcaller) == "function" and checkcaller or nil
local function fromExecutor()
    if not CFG.onlyExecutor then return true end
    if not checkCallerFn then return true end   -- 没有 checkcaller 的执行器只能全限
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

    quietUntil = math.max(quietUntil, now + (CFG.quietAfterAlert or 0))
    warn("[Stealth] 触发告警: " .. reason .. " -> 静默 " .. tostring(CFG.quietAfterAlert) .. "s")
    if CFG.autoStopOnAlert and stopHub() then
        warn("[Stealth] 已把 Hub 全部开关置 false (界面按钮外观不会同步, 手动重开即可)")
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

    local block, why = shouldBlock(self)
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
    if (tpInternal or not alive) and oldNamecall then
        return oldNamecall(self, ...)
    end
    local method = getnamecallmethod()
    if method == "FireServer" or method == "InvokeServer" then
        local ok, allow = pcall(guard, self, method, ...)
        if ok and allow == false then
            return nil
        end
    end
    if oldNamecall then
        return oldNamecall(self, ...)
    end
end

-- ================= 装 hook: raw 元表优先, 失败退 hookmetamethod =================

do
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
        hookedNamecall = fn   -- 赋值成功才记, destructive 分支才不会错走
    end)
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

if CFG.downgradeRules then downgradeRules() end
freezeAntiCheatScripts()

-- ================= 状态打印 / 接口 =================

task.spawn(function()
    local lastLine = ""
    while alive do
        task.wait(30)
        if not alive then break end
        local line = string.format("blocked=%d throttled=%d tp=%d chain=%d quiet=%d alerts=%d/%d",
            STAT.blocked, STAT.throttled, STAT.tpBlocked, STAT.tpChained, STAT.quietDropped,
            STAT.alerts, STAT.alertHits)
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
                hook = STAT.hookMode, blocked = STAT.blocked, throttled = STAT.throttled,
                tpBlocked = STAT.tpBlocked, tpChained = STAT.tpChained,
                quietDropped = STAT.quietDropped,
                alerts = STAT.alerts, alertHits = STAT.alertHits, lastAlert = STAT.lastAlert,
                rules = STAT.rulesTouched, scriptsOff = STAT.scriptsOff,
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

print(string.format("[Stealth] 就绪 v5 hook=%s mode=%s 扫描可疑=%d 个 remote GA=%s 链式传送=%s 规则=%s 冻结脚本=%d",
    tostring(hookOK), STAT.hookMode, scanCount, tostring(GA ~= nil),
    CFG.tpChain and "开" or "关", tostring(STAT.rulesTouched), STAT.scriptsOff))
end)

-- ======================= part 2/3: StOriel_Hub.lua (StOrielHub) =======================
task.wait(0.25)
local __ok2, __err2 = pcall(function()
--[[
    StOriel Hub v7 · 圣奥里 (StOriel) Roblox 全功能合集 · WindUI (扩展版)
    协议来源: 12-22 ~ 12-26 抓包 + 推理补齐 (未验证项在界面和注释里标了 实验)
    运行环境: 任意 Roblox Lua 执行器 (Delta / Script-Ware / Krnl / Synapse 系), 需 http / loadstring / writefile(可选)
    用法: 进游戏后整段粘贴执行; RightShift 开关窗口
    v7 修复: hook 安装前校验 __namecall(防 nil 毁掉全游戏调用)+hookmetamethod 兜底; crackOne 冷却
             不再被 crackOnce 清零(支持强制参数); 一键买齐三件工具真正能连买(force 放行冷却/开商店
             节流 + 购买轮询确认); gate 冷却表弱键防实例泄漏; World.Buildings 扫描 3s 缓存;
             防 AFK 间隔改固定时间戳; 通缉清零点数 0 保护; 销毁后长任务立即停手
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
    eatBelow     = 30,     -- 食物低于此值自动吃
    foodId       = 2,      -- 2=汉堡 3=甜甜圈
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
    savePath     = "StOrielHub_cfg.json",
    logCap       = 300,
}

-- 开关状态 (可持久化)
local S = {
    -- 生存
    stamina      = false,
    antiRagdoll  = false,
    blockDamage  = false,
    autoEat      = false,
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
    -- 监控
    consoleLog   = false,
    -- 扩展
    interactAll  = false,
    autoWanted   = false,
    infAmmo      = false,
    autoFlee     = false,
    autoPause    = false,
    afkMove      = false,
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
        local method = getnamecallmethod()
        if (method == "FireServer" or method == "InvokeServer")
            and (self == PE or self == PF or self == UE or self == CM) then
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

task.spawn(function()
    while running do
        task.wait(CFG.tick)
        local ok, err = pcall(function()
            local c, root = getChar(), getRoot()
            if not c or not root then return end
            local rp = root.Position

            -- 体力 / 饥饿锁
            if S.stamina then
                PE:FireServer("setStaminaOrFood", "stamina", 100)
                PE:FireServer("setStaminaOrFood", "food", 100)
            end

            -- 防布娃娃 / 防饿 / 防累
            if S.antiRagdoll then
                PE:FireServer("ragdoll", c, false, nil)
                PE:FireServer("starving", c, false)
                PE:FireServer("tired", c, false)
            end

            -- 自动吃
            if S.autoEat and LIVE.food and LIVE.food < CFG.eatBelow then
                if gate("eat", 2.0) then
                    PE:FireServer("modifyInventory", { change = 1, removeById = CFG.foodId })
                end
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

            -- 自动开火 (实验, 参数按抓包 bullet 结构拼)
            if S.autoFire and aimTarget and gate("fire", CFG.fireGap) then
                local pos = aimTarget.head.Position
                local weapon = currentWeaponName() or "Fist"
                PE:FireServer("bullet", {
                    weaponName = weapon,
                    plr = LP,
                    posDestroyX = pos.X,
                    pos = pos,
                })
            end

            -- 自动解铐
            if S.autoUncuff and gate("uncuff", 1.0) then
                task.spawn(function()
                    pcall(function() PF:InvokeServer("handcuff", LP, false) end)
                end)
            end

            -- 载具: 档位锁 + 补油 (补油为实验项)
            if S.vehSpeed or S.vehFuel then
                local hum = c:FindFirstChildOfClass("Humanoid")
                if hum and hum.Sit then
                    if S.vehSpeed and gate("vehSpeed", 0.3) then
                        PE:FireServer("vehicle", "gearSpeed", tonumber(CFG.vehGear) or 121)
                    end
                    if S.vehFuel and gate("vehFuel", 2.0) then
                        local fv = findFuelValue()
                        if fv then
                            PE:FireServer("propertyListener", fv, 100)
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
        task.wait(0.6 + math.random() * 0.3)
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
hubConns[#hubConns + 1] = RunService.RenderStepped:Connect(function()
    fpsFrames = fpsFrames + 1
    if not running or not S.autoAim or not aimTarget then return end
    local cam = WS.CurrentCamera
    local head = aimTarget.head
    if cam and head then
        pcall(function()
            cam.CFrame = CFrame.lookAt(cam.CFrame.Position, head.Position)
        end)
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
            "Cash %s  Wanted %s  Food %s  Stamina %s  |  破%d 捡%d 买%d  |  玩%d FPS%d (%s)",
            LIVE.cash, LIVE.wanted,
            LIVE.food and tostring(math.floor(LIVE.food)) or "?",
            LIVE.stamina and tostring(math.floor(LIVE.stamina)) or "?",
            CRACK.cracked, CRACK.cash, CRACK.bought,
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
    local urls = {
        "https://raw.githubusercontent.com/Footagesus/WindUI/main/dist/main.lua",
        "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua",
    }
    for _, url in ipairs(urls) do
        local ok, res = pcall(function()
            return loadstring(game:HttpGet(url))()
        end)
        if ok and type(res) == "table" then
            WindUI = res
            break
        end
        warn("[StOriel] WindUI 源失败: " .. url .. " -> " .. tostring(res))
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
    Title = "xloy",
    Author = "StOriel",
    Icon = "solar:shield-bold",
    Folder = "StOrielHub",
    Size = UDim2.fromOffset(580, 460),
    Theme = "Dark",
    ToggleKey = Enum.KeyCode.RightShift,
    Topbar = { Height = 44, ButtonsType = "Mac" },
    -- 手机端: 悬浮按钮开窗 (手机没有 RightShift)
    OpenButton = {
        Title = "StOriel",
        Enabled = true,
        Draggable = true,
        OnlyMobile = false,
        CornerRadius = UDim.new(1, 0),
        StrokeThickness = 2,
        Scale = 0.55,
        Color = ColorSequence.new(Color3.fromRGB(90, 200, 255)),
    },
})

-- 手机屏小, 整体缩放; 不支持的版本自动跳过
if UIS.TouchEnabled then
    pcall(function() Window:SetUIScale(0.82) end)
end

Window:Tag({ Title = "v7", Color = "ElementBackground" })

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
addToggle(secStatus, "stamina", "体力 / 饥饿 锁 100", "setStaminaOrFood 每 0.1s 回写 100")
addToggle(secStatus, "antiRagdoll", "防布娃娃 / 防饿 / 防累", "ragdoll false + starving false + tired false")
addToggle(secStatus, "blockDamage", "拦截本机 takeDamage / ragdoll", "hook __namecall, 只拦 PlayerEvent")
addToggle(secStatus, "autoEat", "自动吃 (Food < " .. CFG.eatBelow .. ")", "modifyInventory removeById=" .. CFG.foodId)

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
    Title = "上传最近载具 (enterVehicle)", Icon = "car",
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
addToggle(secShoot, "autoFire", "自动开火 (bullet)", "对最近目标发 bullet, 参数按抓包结构拼")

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
    Title = "通缉清零 (实验)", Icon = "shield-off",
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

local secCuff = tabFight:Section({ Title = "被捕", Box = true, BoxBorder = true, Opened = true })
addToggle(secCuff, "autoUncuff", "自动解铐", "每 1s InvokeServer(handcuff, LP, false)")

local secVeh = tabFight:Section({ Title = "载具", Box = true, BoxBorder = true, Opened = true })
addToggle(secVeh, "vehSpeed", "档位锁 121", "坐着时每 0.3s 发 vehicle gearSpeed 121")
addToggle(secVeh, "vehFuel", "自动补油 (实验)", "发 propertyListener(Fuel, 100), 待抓包核对路径")
secVeh:Input({
    Title = "档位锁数值 gearSpeed", Value = tostring(CFG.vehGear),
    Callback = function(v) CFG.vehGear = tonumber(v) or CFG.vehGear end,
})
secVeh:Button({
    Title = "上最近载具", Icon = "car",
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
local RAW_BASE = "https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/scripts/"
secMon:Button({
    Title = "远程加载 Probe 抓包器 (全量)", Icon = "download",
    Callback = function()
        local ok, err = pcall(function()
            local g = type(getgenv) == "function" and getgenv() or _G
            if type(g.StOrielProbe) == "table" and type(g.StOrielProbe.destroy) == "function" then
                pcall(g.StOrielProbe.destroy)
            end
            loadstring(game:HttpGet(RAW_BASE .. "StOriel_Probe.lua"))()
            local gg = type(getgenv) == "function" and getgenv() or _G
            if not (gg.StOrielProbe or rawget(_G, "StOrielProbe")) then
                error("脚本已执行但没产出 StOrielProbe(可能没进游戏/源码不对)")
            end
        end)
        notify("Probe", ok and "已加载, 屏幕出现 ● PROBE 胶囊" or ("失败: " .. tostring(err)))
    end,
})
secMon:Button({
    Title = "远程加载 Focus 定向抓包器 (新功能)", Icon = "crosshair",
    Callback = function()
        local ok, err = pcall(function()
            local g = type(getgenv) == "function" and getgenv() or _G
            if type(g.StOrielFocus) == "table" and type(g.StOrielFocus.destroy) == "function" then
                pcall(g.StOrielFocus.destroy)
            end
            loadstring(game:HttpGet(RAW_BASE .. "StOriel_Focus.lua"))()
            local gg = type(getgenv) == "function" and getgenv() or _G
            if not (gg.StOrielFocus or rawget(_G, "StOrielFocus")) then
                error("脚本已执行但没产出 StOrielFocus(可能没进游戏/源码不对)")
            end
        end)
        notify("Focus", ok and "已加载, 屏幕出现 ◎ FOCUS 胶囊" or ("失败: " .. tostring(err)))
    end,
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
local secPre = tabCfg:Section({ Title = "一键预设", Box = true, BoxBorder = true, Opened = true })
secPre:Button({
    Title = "刷钱预设", Icon = "coins",
    Callback = function()
        setAll({
            stamina = true, antiRagdoll = true, autoEat = true,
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
            stamina = true, antiRagdoll = true, autoEat = true,
            crackAll = true, autoATM = true, autoCash = true, autoBuy = true,
            showHud = true,
        })
        notify("预设", "破解")
    end,
})
secPre:Button({
    Title = "任务预设", Icon = "list-checks",
    Callback = function()
        setAll({ stamina = true, antiRagdoll = true, autoEat = true, autoInteract = true, showHud = true })
        notify("预设", "任务")
    end,
})
secPre:Button({
    Title = "安全预设", Icon = "shield",
    Callback = function()
        setAll({ stamina = true, autoEat = true, autoUncuff = true, showHud = true })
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
    Title = "xloy v7",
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

print("[StOriel] 装载完成 v7, hook=" .. tostring(hookOK) .. ", WindUI=" .. tostring(WindUI.Version))
end)

-- ======================= part 3/3: StOriel_Probe.lua (StOrielProbe) =======================
task.wait(0.25)
local __ok3, __err3 = pcall(function()
--[[
    StOriel Probe v8 · 圣奥里 (StOriel) 抓包器 · 原生 UI (不依赖任何 UI 库) · 精简优化版
    胶囊: 拖动移位; 单击 展开/收起 面板(带缩放动画); 面板右下角 ◢ 拖拽改大小
    抓取: ReplicatedStorage 下所有 RemoteEvent / RemoteFunction / UnreliableRemoteEvent
          出站(FireServer/InvokeServer) + 返回(InvokeServer -> RET) + 入站(OnClientEvent)
    排除: 已抓过的原始协议(KNOWN_VERBS/KNOWN_LABELS/噪声) 常开排除, 没有按钮, 面板和文件一起排除
    形状: 已知 verb 不会整条漏掉 —— 首次出现或参数形状变了(类型序列/表字段集合) 写一行 [SHAPE];
          出站/入站/InvokeServer 返回值都盯, 同形状不重复写
    写文件: 只写"有用的、不重复的" —— 已抓过的 verb 不进文件, 同一 key 0.2s 内只写一次;
            不受 OUT/IN 按钮、关键字过滤框、面板缓存上限影响; "记录"和"写文件"两个总开关关掉才停写
    文件: 多路径探测(抓包数据/ → 根目录 → Delta 沙箱 → /sdcard) + 60KB 分块 +
          appendfile → io.open("a") → writefile 三级兜底; 选中的路径会 print 出来
    v8 修复: hook 安装前校验 __namecall 真为函数(防 nil 让全游戏调用返回 nil)+hookmetamethod 兜底;
             分块写到一半失败时保留未写部分, 重试不再重复追加; 已知判定改用完整 label,
             防嵌套 remote 被按尾名误判成已抓; 销毁时只清仍指向自己的全局引用
    卸载: _G.StOrielProbe.destroy()
]]

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local LP = Players.LocalPlayer

-- 上一份探针还在跑就先让它自毁, 防止双 hook / 双 UI
pcall(function()
    if type(getgenv) == "function" then
        local old = getgenv().StOrielProbe
        if type(old) == "table" and type(old.destroy) == "function" then
            old.destroy()
        end
    end
end)
local oldGProbe = rawget(_G, "StOrielProbe")
if type(oldGProbe) == "table" and type(oldGProbe.destroy) == "function" then pcall(oldGProbe.destroy) end

-- 启动时先抓住执行器的文件 API, 之后游戏侧再改全局也不影响写文件
local FS = {
    write  = writefile,
    append = appendfile,
    read   = readfile,
    io     = (type(io) == "table" and io) or nil,
}

local CFG = {
    maxBuf     = 400,     -- 缓存条数
    maxShow    = 150,     -- 面板最多显示行
    renderGap  = 0.15,    -- 面板刷新间隔
    dedupGap   = 0.20,    -- 同 key 去重窗口
    chunk      = 60000,   -- 单次写入上限, 防大字符串被执行器拒写
    -- 候选路径, 按顺序探测, 选中第一个写得进去的
    logPaths   = {
        "抓包数据/StOriel_probe.log",
        "StOriel_probe.log",
        "Delta/Workspace/抓包数据/StOriel_probe.log",
        "/sdcard/Delta/Workspace/抓包数据/StOriel_probe.log",
        "/storage/emulated/0/Delta/Workspace/抓包数据/StOriel_probe.log",
    },
}

local ST = {
    rec       = true,
    outOn     = true,
    inOn      = true,
    consoleOn = false,
    fileOn    = true,
    filter    = "",
}

-- ================= 已抓过的 verb (默认自动排除) =================
-- 来源: SA_新协议 / SA_商店 / SA_ATM小游戏 / SA_破解抓包 / SA_新抓包 /
--       SA_crack_1222 / SA_crack_1223 / SA_出租车抓包 / XLOY_全协议汇总 / sniff
local KNOWN_VERBS = {
    PlayerEvent = {
        "addScriptObject", "bullet", "callsignChanged", "charCheckpoint", "charPivotTo",
        "charRotType", "clearVehicleCustomizationCreatedLocally", "combatMode", "controlsGuide",
        "createWaypoint", "customTweenService", "damage", "displayTip", "emit", "emitBlood",
        "enterLocation", "equipItem", "guideCompleted", "humFloor", "humanoidState", "indicator",
        "insideLocation", "interacted", "loaded", "modifyInventory", "notify", "playDispatch",
        "propertyListener", "questCompleted", "questFastTravel", "ragdoll", "removeScriptObject",
        "runOverVictim", "selectiveObjReplicaSystem", "sendMessageLocally", "sendPhoneNotification",
        "setStaminaOrFood", "setVehicleDynamicLights", "specialItemEquipped", "starving",
        "switchTrafficLights", "takeDamage", "tipLearned", "tired", "toolGrip", "train",
        "tweenServiceSet", "vehicle", "vehicleCollisionEmitters", "violation", "walkBlend",
        "wantedPointsReason", "ELS",
    },
    PlayerFunc = {
        "enterVehicle", "entranceOpenAndClose", "equipSpecialItem", "hackingMinigame",
        "handcuff", "hideCharacterLocation", "isPlayersVehicleBeingTowed",
        "isPlayersVehicleStolen", "miniGolf", "moveVehicleInsideOutside", "readData",
        "readTextFilterResult", "selectiveObjReplicaSystem", "talkToMission",
    },
    UnreliableEvent = { "charRot" },
}

-- 整条 remote 都算已抓
local KNOWN_LABELS = {
    AccessData = true,
}

-- 名字含这些子串的 remote 也跳过 (纯报错噪声)
local KNOWN_NOISE = { "ReportGoogleAnalyticsEvent" }

local KNOWN = {}
for label, list in pairs(KNOWN_VERBS) do
    local set = {}
    for _, v in ipairs(list) do set[v] = true end
    KNOWN[label] = set
end

if game.PlaceId ~= 104841616983113 then
    warn("[Probe] 当前 PlaceId=" .. tostring(game.PlaceId) .. " 不是圣奥里(104841616983113), 仍继续抓")
end

-- ================= 目标 Remote 收集 =================

local targets = {}   -- [Instance] = "PlayerEvent" 这种短名
local evList = {}    -- { {remote=, label=} } 只有 RemoteEvent 可 OnClientEvent

local function shortLabel(d)
    local p = d.Parent
    if p and p.Name == "Remote" then return d.Name end
    if p then return p.Name .. "." .. d.Name end
    return d.Name
end

do
    local function collect(node)
        for _, d in ipairs(node:GetDescendants()) do
            local cn = d.ClassName
            if cn == "RemoteEvent" or cn == "RemoteFunction" or cn == "UnreliableRemoteEvent" then
                local label = shortLabel(d)
                targets[d] = label
                if cn == "RemoteEvent" or cn == "UnreliableRemoteEvent" then
                    evList[#evList + 1] = { remote = d, label = label }
                end
            end
        end
    end
    -- 整个 ReplicatedStorage 全收: Remote 文件夹 + HandshakeSystem + InGameExplorer + ReportGoogleAnalyticsEvent 等
    collect(RS)
end

-- ================= 序列化 =================

local function ser(v, depth)
    depth = depth or 0
    local t = typeof(v)
    if t == "string" then
        local s = v:gsub("\n", " ")
        if #s > 160 then s = s:sub(1, 157) .. "..." end
        return string.format("%q", s)
    elseif t == "number" then
        if v == math.floor(v) and math.abs(v) < 1e12 then return tostring(v) end
        return string.format("%.4f", v)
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
            if n > 16 then out[#out + 1] = "..." break end
            out[#out + 1] = tostring(k) .. "=" .. ser(val, depth + 1)
        end
        return "{" .. table.concat(out, ",") .. "}"
    end
    return "<" .. t .. ">"
end

local function joinArgs(args)
    local parts = {}
    for i = 1, args.n do parts[i] = ser(args[i]) end
    return table.concat(parts, ", ")
end

-- ================= 缓冲与输出 =================

local BUF = {}
local dropped = 0
local dirty = true

local FILE = {
    path     = nil,
    maxBytes = 2 * 1024 * 1024,   -- 覆盖写时超过 2MB 重开, 避免大字符串被拒
    pending  = {},
    wrote    = 0,       -- 已成功落盘行数
    errCount = 0,
    lastErr  = nil,
    ready    = false,
}

-- 单次写: appendfile → io.open("a") → writefile 全量重写
local function fileAppend(p, data)
    if FS.append then
        local ok, err = pcall(FS.append, p, data)
        if ok then return true end
        FILE.lastErr = tostring(err)
    end
    if FS.io and FS.io.open then
        local ok, err = pcall(function()
            local f = FS.io.open(p, "a")
            if not f then error("io.open fail") end
            f:write(data)
            f:flush()
            f:close()
        end)
        if ok then return true end
        FILE.lastErr = tostring(err)
    end
    if FS.write then
        local old = ""
        if FS.read then
            local okR, dataOld = pcall(FS.read, p)
            if okR and type(dataOld) == "string" then old = dataOld end
        end
        if #old > FILE.maxBytes then old = "" end
        local ok, err = pcall(FS.write, p, old .. data)
        if ok then return true end
        FILE.lastErr = tostring(err)
    end
    return false
end

-- 分块写, 每块 ≤ CFG.chunk 字节; 返回 ok, 已成功写入的字节数
local function writeChunked(p, data)
    local pos, len = 1, #data
    while pos <= len do
        local piece = data:sub(pos, math.min(pos + CFG.chunk - 1, len))
        if not fileAppend(p, piece) then return false, pos - 1 end
        pos = pos + #piece
    end
    return true, len
end

local function ensureDir(p)
    local dir = tostring(p):match("^(.*)/[^/]+$")
    if not dir or dir == "" then return end
    if type(isfolder) == "function" and not isfolder(dir) then
        if type(makefolder) == "function" then pcall(makefolder, dir) end
    end
end

-- 挑一个真能写的路径
local function pickPath()
    for _, p in ipairs(CFG.logPaths) do
        ensureDir(p)
        if fileAppend(p, "") then return p end
    end
    return nil
end

local function fileFlush()
    if #FILE.pending == 0 then return true end
    if not FILE.path then return false end
    local text = table.concat(FILE.pending)
    local okW, written = writeChunked(FILE.path, text)
    if okW then
        FILE.wrote = FILE.wrote + #FILE.pending
        FILE.pending = {}
        return true
    end
    FILE.errCount = FILE.errCount + 1
    -- 写到一半失败: 只留下没写进去的尾段, 重试时不会重复追加已写部分
    if written and written > 0 then
        local rest = text:sub(written + 1)
        FILE.pending = rest ~= "" and { rest } or {}
    end
    -- 写不进去就掐掉最老的, 防止内存一直涨
    if #FILE.pending > 2000 then
        local drop = #FILE.pending - 1000
        for _ = 1, drop do table.remove(FILE.pending, 1) end
    end
    return false
end

local function fileQueue(line)
    if not (FS.append or FS.write or (FS.io and FS.io.open)) then return end
    FILE.pending[#FILE.pending + 1] = line .. "\n"
    if #FILE.pending >= 30 then fileFlush() end
end

-- 统一行格式 (写文件和面板同一套字段, 文件不带 [NEW] 前缀)
local function formatLine(dir, label, method, args)
    local head = label
    if method then head = label .. ":" .. method end
    return "[" .. os.date("%H:%M:%S") .. "] " .. dir .. " " .. head .. "(" .. joinArgs(args) .. ")"
end

-- 启动自检: 选路径 + 写头, 直接判定文件通道能不能用
do
    FILE.path = pickPath()
    if FILE.path then
        local header = "-- StOriel Probe log " .. os.date("%Y-%m-%d %H:%M:%S") ..
            " | PlaceId=" .. tostring(game.PlaceId) .. "\n"
        FILE.ready = writeChunked(FILE.path, header)
    end
    if not FILE.ready then
        warn("[Probe] 写文件失败: " .. tostring(FILE.lastErr))
    end
end

local skippedKnown = 0
local skippedDup = 0
local dedup = {}

-- 判定结果按 "label|verb" 缓存, 入站高频调用不用每次重算
local knownCache = {}
local function isKnownVerb(label, verb)
    local vt = type(verb)
    local ck = label .. "|" .. (vt == "string" and verb or vt)
    local hit = knownCache[ck]
    if hit ~= nil then return hit end

    -- 用完整 label 精确匹配: 嵌套 remote "Folder.PlayerEvent" 不能当成 PlayerEvent 排除
    local known = false
    if KNOWN_LABELS[label] then
        known = true
    else
        for _, s in ipairs(KNOWN_NOISE) do
            if label:find(s, 1, true) then known = true break end
        end
        if not known then
            local set = KNOWN[label]
            if set and vt == "string" and set[verb] then known = true end
        end
    end
    knownCache[ck] = known
    return known
end

-- 同一 remote/方法/verb 在 dedupGap 内只记一次, 防新 verb 刷屏
local function dupDrop(key)
    local now = os.clock()
    local last = dedup[key]
    if last and now - last < CFG.dedupGap then
        skippedDup = skippedDup + 1
        dirty = true
        return true
    end
    dedup[key] = now
    return false
end

local function addRaw(line)
    if #line > 600 then line = line:sub(1, 597) .. "..." end
    BUF[#BUF + 1] = { line = line, lower = line:lower() }
    if #BUF > CFG.maxBuf then
        table.remove(BUF, 1)
        dropped = dropped + 1
    end
    dirty = true
    if ST.consoleOn then print("[Probe] " .. line) end
end

local hookErrs = 0

-- ================= 形状通道 =================
-- 已知 verb 被排除, 但参数形状变了要留痕: 类型序列 + 表字段集合, 同形状只写一次

local shapeSig = {}   -- [key] = 上次签名
local shapeAt  = {}   -- [key] = 上次检测时间
local shapeNew = 0

local function argSig(v, depth, keepStr)
    local t = typeof(v)
    if t == "table" then
        if depth >= 2 then return "{}" end
        local parts, n = {}, 0
        for k in pairs(v) do
            n = n + 1
            if n > 24 then parts[#parts + 1] = "..." break end
            local kk = type(k) == "string" and k or typeof(k)
            parts[#parts + 1] = kk .. "=" .. argSig(v[k], depth + 1, false)
        end
        table.sort(parts)
        return "{" .. table.concat(parts, ",") .. "}"
    elseif t == "Instance" then
        return "Instance:" .. v.ClassName
    elseif t == "string" then
        if keepStr then
            local x = v:gsub("\n", " ")
            if #x > 20 then x = x:sub(1, 20) .. "~" end
            return "s:" .. x
        end
        return "str"
    elseif t == "number" then
        return "num"
    end
    return t
end

local function sigOf(args, from, keepFirst)
    local parts = {}
    for i = from, args.n do
        parts[#parts + 1] = argSig(args[i], 0, keepFirst and i == from)
    end
    return table.concat(parts, "|")
end

local function emitShape(dir, label, method, verb, args)
    local key, from, keepFirst
    if dir == "RET" then
        key, from, keepFirst = "RET|" .. label .. "|" .. tostring(verb), 1, false
    elseif dir == "IN" then
        key, from, keepFirst = "IN|" .. label, 1, false
    else
        key, from, keepFirst = "OUT|" .. label .. "|" .. tostring(method) .. "|" .. tostring(verb), 2, true
    end
    local now = os.clock()
    local lastAt = shapeAt[key]
    if lastAt and now - lastAt < 0.3 then return false end
    shapeAt[key] = now

    local sig = sigOf(args, from, keepFirst)
    if #sig > 300 then sig = sig:sub(1, 297) .. "..." end
    if shapeSig[key] == sig then return false end
    shapeSig[key] = sig
    shapeNew = shapeNew + 1

    local sample = joinArgs(args)
    if #sample > 240 then sample = sample:sub(1, 237) .. "..." end
    local vs = dir == "IN" and "-" or tostring(verb)
    local line = string.format("[%s] [SHAPE] %s %s%s verb=%s sig=%s | %s",
        os.date("%H:%M:%S"), dir, label, method and (":" .. method) or "", vs, sig, sample)
    if ST.fileOn then fileQueue(line) end
    if (dir == "OUT" and ST.outOn) or (dir == "IN" and ST.inOn) or dir == "RET" then
        addRaw(line)
    end
    return true
end

local function addEntry(dir, label, method, args)
    if not ST.rec then return false end

    -- 1) 没用的: 已抓过的原始协议 / AccessData / 分析上报噪声 → 常开排除, 连文件一起丢
    --    但形状变化留痕: 首次出现或类型/字段集合变了, 走 emitShape 记一行 [SHAPE]
    local verb = args[1]
    if isKnownVerb(label, verb) then
        local okS = pcall(emitShape, dir, label, method, verb, args)
        if not okS and hookErrs < 100 then hookErrs = hookErrs + 1 end
        skippedKnown = skippedKnown + 1
        dirty = true
        return false
    end

    -- 2) 重复的: 同一 remote:方法:verb 在 dedupGap(0.2s) 内只保留第一条 → 面板和文件都只要第一条
    local vk = type(verb) == "string" and verb or type(verb)
    local key = label .. ":" .. tostring(method) .. ":" .. vk
    if dupDrop(key) then return false end

    -- 3) 到这里就是"有用的、不重复的": 先落文件 (不受方向开关/关键字/缓存上限影响)
    local kept = false
    if ST.fileOn then
        fileQueue(formatLine(dir, label, method, args))
        kept = true
    end

    -- 4) 面板显示再套方向开关和关键字过滤
    if dir == "OUT" and not ST.outOn then return kept end
    if dir == "IN" and not ST.inOn then return kept end

    local ts = os.date("%H:%M:%S")
    local head = label
    if method then head = label .. ":" .. method end
    addRaw("[" .. ts .. "] [NEW] " .. dir .. " " .. head .. "(" .. joinArgs(args) .. ")")
    return true
end

-- ================= hook =================

local oldNamecall = nil
local hookedNamecall = nil
local hookOK = false
local alive = true
local running = true       -- 提前声明, 应急/正常 destroy 都能停掉渲染循环
local gui, uiConns         -- UI 构建中途报错时也可能已创建, 提前声明方便收尾

do
    local function wrapper(self, ...)
        if not alive or not oldNamecall then
            if oldNamecall then return oldNamecall(self, ...) end
            return nil
        end
        local method = getnamecallmethod()
        if (method == "FireServer" or method == "InvokeServer") and targets[self] then
            local label = targets[self]
            local args = table.pack(...)
            local took = false
            if hookErrs < 100 then
                -- addEntry 内部决定: 已知/重复丢掉, 其余先写文件再上屏
                local okc, res = pcall(addEntry, "OUT", label, method, args)
                if okc then
                    took = res
                else
                    hookErrs = hookErrs + 1
                end
            end
            if method == "InvokeServer" then
                -- 顺手把服务端返回值记下来
                local rets = table.pack(oldNamecall(self, ...))
                if hookErrs < 100 then
                    local okr = pcall(function()
                        local retLine = string.format("[%s] RET %s:%s -> (%s)",
                            os.date("%H:%M:%S"), label, method, joinArgs(rets))
                        if took and ST.rec and ST.fileOn then
                            fileQueue(retLine)
                        end
                        if took and ST.rec and ST.outOn then
                            addRaw(retLine)
                        end
                    end)
                    if not okr then hookErrs = hookErrs + 1 end
                end
                -- 已知 verb 被排除时, 返回值形状变了也要留痕
                if not took and ST.rec and ST.fileOn and hookErrs < 100 then
                    local okS = pcall(emitShape, "RET", label, method, args[1], rets)
                    if not okS then hookErrs = hookErrs + 1 end
                end
                return table.unpack(rets, 1, rets.n)
            end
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
            local okn, wrapped = pcall(newcclosure, wrapper)
            if okn and type(wrapped) == "function" then fn = wrapped end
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
            warn("[Probe] hookmetamethod 失败: " .. tostring(old))
        end
    end
    if not hookOK then warn("[Probe] __namecall hook 没装上: 只挂入站监听, 出站抓不到") end
end

local inConns = {}
for _, e in ipairs(evList) do
    pcall(function()
        local c = e.remote.OnClientEvent:Connect(function(...)
            local okc = pcall(addEntry, "IN", e.label, nil, table.pack(...))
            if not okc and hookErrs < 100 then hookErrs = hookErrs + 1 end
        end)
        inConns[#inConns + 1] = c
    end)
end

-- 启动中途出错(UI 构建异常等)时的应急出口: hook / 连接 / 文件缓冲都能被清理
do
    local EM
    EM = {
        booting = true,
        destroy = function()
            if not alive then return end
            alive = false
            running = false
            fileFlush()
            for _, c in ipairs(inConns) do pcall(function() c:Disconnect() end) end
            inConns = {}
            if uiConns then
                for _, c in ipairs(uiConns) do pcall(function() c:Disconnect() end) end
                uiConns = {}
            end
            if hookedNamecall then
                pcall(function()
                    local mt = getrawmetatable(game)
                    if type(setreadonly) == "function" then setreadonly(mt, false) end
                    if mt.__namecall == hookedNamecall then mt.__namecall = oldNamecall end
                    if type(setreadonly) == "function" then setreadonly(mt, true) end
                end)
                hookedNamecall = nil
            elseif type(hookmetamethod) == "function" and oldNamecall then
                pcall(function() hookmetamethod(game, "__namecall", oldNamecall) end)
            end
            if gui then pcall(function() gui:Destroy() end) end
            if _G.StOrielProbe == EM then _G.StOrielProbe = nil end
            if type(getgenv) == "function" then
                pcall(function()
                    local g = getgenv()
                    if g.StOrielProbe == EM then
                        g.StOrielProbe = nil
                        g.StOrielProbeStatus = nil
                        g.StOrielProbeSave = nil
                        g.StOrielProbeStop = nil
                    end
                end)
            end
        end,
    }
    _G.StOrielProbe = EM
    if type(getgenv) == "function" then
        pcall(function() getgenv().StOrielProbe = EM end)
    end
end

-- ================= 原生 UI =================

local C_BG    = Color3.fromRGB(18, 18, 24)
local C_PANEL = Color3.fromRGB(24, 24, 32)
local C_HEAD  = Color3.fromRGB(32, 32, 42)
local C_BTN   = Color3.fromRGB(44, 44, 56)
local C_ON    = Color3.fromRGB(30, 110, 70)
local C_ACC   = Color3.fromRGB(90, 200, 255)
local C_TXT   = Color3.fromRGB(232, 232, 240)

gui = Instance.new("ScreenGui")
gui.Name = "StOriel_Probe"
gui.ResetOnSpawn = false
gui.DisplayOrder = 999
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
local guiOK = pcall(function()
    gui.Parent = (gethui and gethui()) or game:GetService("CoreGui")
end)
if not guiOK or not gui.Parent then
    gui.Parent = LP:WaitForChild("PlayerGui")
end

local function corner(parent, r)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, r)
    c.Parent = parent
    return c
end

local function stroke(parent, color, trans)
    local s = Instance.new("UIStroke")
    s.Color = color
    s.Transparency = trans or 0.4
    s.Thickness = 1
    s.Parent = parent
    return s
end

local function mkButton(parent, text, onClick)
    local b = Instance.new("TextButton")
    b.BackgroundColor3 = C_BTN
    b.BorderSizePixel = 0
    b.TextColor3 = C_TXT
    b.TextSize = 13
    b.Font = Enum.Font.GothamMedium
    b.Text = text
    b.AutoButtonColor = true
    b.TextTruncate = Enum.TextTruncate.AtEnd
    b.Parent = parent
    corner(b, 6)
    b.MouseButton1Click:Connect(function()
        local ok, err = pcall(onClick)
        if not ok then warn("[Probe] " .. tostring(err)) end
    end)
    return b
end

-- 胶囊
local cap = Instance.new("TextButton")
cap.Name = "Capsule"
cap.Size = UDim2.fromOffset(158, 38)
cap.Position = UDim2.fromOffset(40, 40)
cap.BackgroundColor3 = Color3.fromRGB(24, 24, 32)
cap.BorderSizePixel = 0
cap.AutoButtonColor = false
cap.Text = "● PROBE 0"
cap.TextColor3 = C_ACC
cap.TextSize = 14
cap.Font = Enum.Font.GothamBold
cap.ClipsDescendants = true
cap.Parent = gui
corner(cap, 19)
local capStroke = stroke(cap, C_ACC, 0.35)

-- 面板
local panel = Instance.new("Frame")
panel.Name = "Panel"
panel.Size = UDim2.fromOffset(480, 420)
panel.Position = UDim2.fromOffset(40, 90)
panel.BackgroundColor3 = C_PANEL
panel.BorderSizePixel = 0
panel.Visible = false
panel.Parent = gui
corner(panel, 10)
stroke(panel, C_ACC, 0.55)

local head = Instance.new("Frame")
head.Name = "Head"
head.Size = UDim2.new(1, 0, 0, 30)
head.BackgroundColor3 = C_HEAD
head.BorderSizePixel = 0
head.Parent = panel
corner(head, 10)

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -50, 1, 0)
title.Position = UDim2.fromOffset(12, 0)
title.BackgroundTransparency = 1
title.Text = "StOriel Probe"
title.TextColor3 = C_ACC
title.TextSize = 14
title.Font = Enum.Font.GothamBold
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = head

local foldBtn = mkButton(head, "—", function()
    panel.Visible = false
end)
foldBtn.Size = UDim2.fromOffset(26, 20)
foldBtn.Position = UDim2.new(1, -32, 0, 5)
foldBtn.Text = "–"

-- 工具条 1: 开关按钮
local bar1 = Instance.new("Frame")
bar1.Size = UDim2.new(1, -16, 0, 24)
bar1.Position = UDim2.fromOffset(8, 36)
bar1.BackgroundTransparency = 1
bar1.Parent = panel

local function row(parent, x, w, name, text, onClick)
    local b = mkButton(parent, text, onClick)
    b.Name = name
    b.Size = UDim2.new(0, w, 1, 0)
    b.Position = UDim2.new(0, x, 0, 0)
    return b
end

local btnRec, btnOut, btnIn, btnLog, btnFile, btnFlush, btnClear
local refreshBtns, togglePanel

btnRec = row(bar1, 0, 70, "Rec", "● 记录", function()
    ST.rec = not ST.rec
    refreshBtns()
end)
btnOut = row(bar1, 74, 52, "Out", "OUT", function()
    ST.outOn = not ST.outOn
    refreshBtns()
end)
btnIn = row(bar1, 130, 52, "In", "IN", function()
    ST.inOn = not ST.inOn
    refreshBtns()
end)
btnLog = row(bar1, 186, 62, "Console", "控制台", function()
    ST.consoleOn = not ST.consoleOn
    refreshBtns()
end)
btnFile = row(bar1, 252, 62, "File", "写文件", function()
    ST.fileOn = not ST.fileOn
    if not ST.fileOn then fileFlush() end
    refreshBtns()
end)
btnFlush = row(bar1, 318, 50, "Flush", "落盘", function() end)
btnClear = row(bar1, 372, 50, "Clear", "清空", function() end)

-- 工具条 2: 过滤 + 状态
local filterBox = Instance.new("TextBox")
filterBox.Name = "Filter"
filterBox.Size = UDim2.new(0, 168, 0, 24)
filterBox.Position = UDim2.fromOffset(8, 64)
filterBox.BackgroundColor3 = C_BG
filterBox.BorderSizePixel = 0
filterBox.TextColor3 = C_TXT
filterBox.PlaceholderText = "过滤关键字..."
filterBox.PlaceholderColor3 = Color3.fromRGB(120, 120, 140)
filterBox.Text = ""
filterBox.TextSize = 13
filterBox.Font = Enum.Font.GothamMedium
filterBox.ClearTextOnFocus = false
filterBox.Parent = panel
corner(filterBox, 6)
stroke(filterBox, C_ACC, 0.7)
local fpad = Instance.new("UIPadding")
fpad.PaddingLeft = UDim.new(0, 8)
fpad.Parent = filterBox

local status = Instance.new("TextLabel")
status.Name = "Status"
status.Size = UDim2.new(1, -190, 0, 24)
status.Position = UDim2.fromOffset(184, 64)
status.BackgroundTransparency = 1
status.TextColor3 = Color3.fromRGB(150, 155, 170)
status.TextSize = 11
status.Font = Enum.Font.Gotham
status.TextXAlignment = Enum.TextXAlignment.Left
status.TextTruncate = Enum.TextTruncate.AtEnd
status.Text = "buf 0"
status.Parent = panel

-- 日志区
local scroll = Instance.new("ScrollingFrame")
scroll.Name = "Log"
scroll.Position = UDim2.fromOffset(8, 94)
scroll.Size = UDim2.new(1, -16, 1, -102)
scroll.BackgroundColor3 = Color3.fromRGB(12, 12, 16)
scroll.BorderSizePixel = 0
scroll.ScrollBarThickness = 4
scroll.ScrollBarImageColor3 = Color3.fromRGB(80, 100, 120)
scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
scroll.Parent = panel
corner(scroll, 6)

local logLabel = Instance.new("TextLabel")
logLabel.Name = "Lines"
logLabel.Position = UDim2.fromOffset(6, 4)
logLabel.Size = UDim2.new(1, -16, 0, 0)
logLabel.BackgroundTransparency = 1
logLabel.Text = ""
logLabel.TextColor3 = Color3.fromRGB(210, 214, 225)
logLabel.TextSize = 12
logLabel.Font = Enum.Font.Code
logLabel.TextXAlignment = Enum.TextXAlignment.Left
logLabel.TextYAlignment = Enum.TextYAlignment.Top
logLabel.TextWrapped = false
logLabel.AutomaticSize = Enum.AutomaticSize.Y
logLabel.RichText = false
logLabel.Parent = scroll

-- 缩放握把
local grip = Instance.new("TextButton")
grip.Name = "ScaleGrip"
grip.Size = UDim2.fromOffset(18, 18)
grip.AnchorPoint = Vector2.new(1, 1)
grip.Position = UDim2.new(1, -4, 1, -4)
grip.BackgroundTransparency = 1
grip.Text = "◢"
grip.TextColor3 = C_ACC
grip.TextSize = 14
grip.Font = Enum.Font.GothamBold
grip.AutoButtonColor = false
grip.Parent = panel

-- ================= 拖拽 / 缩放 =================

local drag = nil   -- {kind, start=Vector3, pos/ size, moved}

local function beginDrag(kind, inp)
    if kind == "cap" then
        drag = { kind = kind, start = inp.Position, pos = cap.Position, moved = false }
    elseif kind == "panel" then
        drag = { kind = kind, start = inp.Position, pos = panel.Position, moved = false }
    elseif kind == "grip" then
        drag = { kind = kind, start = inp.Position, size = panel.Size, moved = false }
    end
end

local function bindDrag(obj, kind)
    obj.InputBegan:Connect(function(inp)
        if inp.UserInputType == Enum.UserInputType.MouseButton1
            or inp.UserInputType == Enum.UserInputType.Touch then
            beginDrag(kind, inp)
        end
    end)
end

bindDrag(cap, "cap")
bindDrag(head, "panel")
bindDrag(grip, "grip")

uiConns = {}
uiConns[#uiConns + 1] = UIS.InputChanged:Connect(function(inp)
    if not drag then return end
    if inp.UserInputType ~= Enum.UserInputType.MouseMovement
        and inp.UserInputType ~= Enum.UserInputType.Touch then
        return
    end
    local d = inp.Position - drag.start
    if math.abs(d.X) + math.abs(d.Y) > 4 then drag.moved = true end
    if not drag.moved then return end
    if drag.kind == "cap" then
        cap.Position = UDim2.new(0, drag.pos.X.Offset + d.X, 0, drag.pos.Y.Offset + d.Y)
    elseif drag.kind == "panel" then
        panel.Position = UDim2.new(0, drag.pos.X.Offset + d.X, 0, drag.pos.Y.Offset + d.Y)
    elseif drag.kind == "grip" then
        local w = math.max(320, drag.size.X.Offset + d.X)
        local h = math.max(220, drag.size.Y.Offset + d.Y)
        panel.Size = UDim2.fromOffset(w, h)
    end
end)

uiConns[#uiConns + 1] = UIS.InputEnded:Connect(function(inp)
    if not drag then return end
    if inp.UserInputType ~= Enum.UserInputType.MouseButton1
        and inp.UserInputType ~= Enum.UserInputType.Touch then
        return
    end
    local d = drag
    drag = nil
    if d.kind == "cap" and not d.moved then
        togglePanel()
    end
end)

-- 面板开关 + 缩放动画
function togglePanel()
    panel.Visible = not panel.Visible
    if panel.Visible then
        local w, h = panel.Size.X.Offset, panel.Size.Y.Offset
        panel.Size = UDim2.fromOffset(math.floor(w * 0.92), math.floor(h * 0.92))
        TweenService:Create(
            panel,
            TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
            { Size = UDim2.fromOffset(w, h) }
        ):Play()
        dirty = true
    end
    local tw = TweenService:Create(
        cap,
        TweenInfo.new(0.10, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
        { Size = UDim2.fromOffset(168, 42) }
    )
    tw:Play()
    task.delay(0.11, function()
        pcall(function()
            TweenService:Create(
                cap,
                TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
                { Size = UDim2.fromOffset(158, 38) }
            ):Play()
        end)
    end)
end

-- ================= 按钮绑定 =================

local function paintBtn(b, on)
    b.BackgroundColor3 = on and C_ON or C_BTN
end

function refreshBtns()
    btnRec.Text = ST.rec and "● 记录" or "○ 记录"
    paintBtn(btnRec, ST.rec)
    paintBtn(btnOut, ST.outOn)
    paintBtn(btnIn, ST.inOn)
    paintBtn(btnLog, ST.consoleOn)
    paintBtn(btnFile, ST.fileOn)
end

btnClear.MouseButton1Click:Connect(function()
    for i = #BUF, 1, -1 do BUF[i] = nil end
    dropped = 0
    skippedKnown = 0
    skippedDup = 0
    shapeNew = 0
    dirty = true
end)
btnFlush.MouseButton1Click:Connect(function()
    -- 把队列里剩下的立刻写进文件, 不经过剪贴板
    fileFlush()
end)

filterBox:GetPropertyChangedSignal("Text"):Connect(function()
    ST.filter = filterBox.Text
    dirty = true
end)

refreshBtns()

-- ================= 渲染循环 =================

local lastCap = ""
local lastGc = 0
local lastRenderWarn = 0

task.spawn(function()
    while running do
        task.wait(CFG.renderGap)
        local ok, err = pcall(function()
            local capText = (ST.rec and "● PROBE " or "○ PROBE ") .. tostring(#BUF)
            if capText ~= lastCap then
                lastCap = capText
                cap.Text = capText
                cap.TextColor3 = ST.rec and C_ACC or Color3.fromRGB(150, 150, 165)
                capStroke.Color = cap.TextColor3
            end

            if #FILE.pending > 0 then fileFlush() end
            if os.clock() - lastGc > 10 then
                lastGc = os.clock()
                local now = os.clock()
                for k, t in pairs(dedup) do
                    if now - t > 15 then dedup[k] = nil end
                end
            end
            local fst
            if not (FS.append or FS.write or (FS.io and FS.io.open)) then
                fst = "文件:无API"
            elseif not FILE.ready then
                fst = "文件:失败"
            elseif ST.fileOn then
                fst = "写 " .. FILE.wrote .. " 行"
            else
                fst = "文件关"
            end
            if FILE.errCount > 0 then
                fst = fst .. " 错" .. FILE.errCount
            end
            local st = string.format("buf %d | 跳%d | 重%d | 形%d | 丢%d | %s",
                #BUF, skippedKnown, skippedDup, shapeNew, dropped, fst)
            if status.Text ~= st then status.Text = st end

            if not dirty then return end
            dirty = false
            if not panel.Visible then return end

            local f = ST.filter ~= "" and ST.filter:lower() or nil
            local picked = {}
            for i = #BUF, 1, -1 do
                local e = BUF[i]
                if not f or e.lower:find(f, 1, true) then
                    picked[#picked + 1] = e.line
                    if #picked >= CFG.maxShow then break end
                end
            end
            -- picked 是倒序, 翻回转正序
            local out = {}
            for i = #picked, 1, -1 do
                out[#out + 1] = picked[i]
            end
            logLabel.Text = table.concat(out, "\n")
            scroll.CanvasSize = UDim2.new(0, 0, 0, logLabel.AbsoluteSize.Y + 8)
            scroll.CanvasPosition = Vector2.new(0, math.max(0, scroll.AbsoluteCanvasSize.Y - scroll.AbsoluteWindowSize.Y))
        end)
        if not ok and err then
            local wnow = os.clock()
            if wnow - lastRenderWarn > 5 then
                lastRenderWarn = wnow
                warn("[Probe] render: " .. tostring(err))
            end
        end
    end
end)

-- ================= 对外接口 =================

local API
API = {
    state = ST,
    cfg = CFG,
    buf = BUF,
    file = FILE,
    shape = shapeSig,
    flush = fileFlush,
    targets = targets,
    togglePanel = togglePanel,
    destroy = function()
        if not alive then return end
        alive = false
        running = false
        drag = nil
        fileFlush()
        for _, c in ipairs(inConns) do pcall(function() c:Disconnect() end) end
        for _, c in ipairs(uiConns) do pcall(function() c:Disconnect() end) end
        inConns = {}
        uiConns = {}
        if hookedNamecall then
            pcall(function()
                local mt = getrawmetatable(game)
                if type(setreadonly) == "function" then setreadonly(mt, false) end
                if mt.__namecall == hookedNamecall then
                    mt.__namecall = oldNamecall
                end
                if type(setreadonly) == "function" then setreadonly(mt, true) end
            end)
            -- oldNamecall 不清: 万一上层还压着别的 hook, wrapper 的 alive=false 分支还能直通
            hookedNamecall = nil
        elseif type(hookmetamethod) == "function" and oldNamecall then
            pcall(function() hookmetamethod(game, "__namecall", oldNamecall) end)
        end
        pcall(function() gui:Destroy() end)
        if _G.StOrielProbe == API then _G.StOrielProbe = nil end
        if type(getgenv) == "function" then
            pcall(function()
                local g = getgenv()
                if g.StOrielProbe == API then
                    g.StOrielProbe = nil
                    g.StOrielProbeStatus = nil
                    g.StOrielProbeSave = nil
                    g.StOrielProbeStop = nil
                end
            end)
        end
    end,
}

-- 放进 getgenv, 其他脚本能直接拿状态 / 手动落盘 / 停止
if type(getgenv) == "function" then
    pcall(function()
        local g = getgenv()
        g.StOrielProbe = _G.StOrielProbe
        g.StOrielProbeStatus = function()
            return {
                buf = #BUF, skippedKnown = skippedKnown, skippedDup = skippedDup,
                shapeNew = shapeNew, dropped = dropped, path = FILE.path, wrote = FILE.wrote,
                errCount = FILE.errCount, ready = FILE.ready, rec = ST.rec,
                filter = ST.filter,
            }
        end
        g.StOrielProbeSave = function()
            local ok = fileFlush()
            return ok, FILE.wrote
        end
        g.StOrielProbeStop = function()
            pcall(function() _G.StOrielProbe.destroy() end)
            return true
        end
    end)
end

print("[Probe] 就绪 v8(含形状通道), hook=" .. tostring(hookOK) .. ", remote=" .. tostring(#evList) ..
    ", 文件=" .. tostring(FILE.path or ("失败: " .. tostring(FILE.lastErr))))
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
local __s3 = __desc(__ok3, __err3, "StOrielProbe")
local __all = (__s1 == "OK") and (__s2 == "OK") and (__s3 == "OK")

_G.StOrielAllInOne = {
    ok = __all,
    stealth = __s1, hub = __s2, probe = __s3,
}

if __all then
    print("[AllInOne] 脚本加载成功 | Stealth=" .. __s1 .. " | Hub=" .. __s2 .. " | Probe=" .. __s3)
else
    warn("[AllInOne] 脚本加载失败 | Stealth=" .. __s1 .. " | Hub=" .. __s2 .. " | Probe=" .. __s3)
end
