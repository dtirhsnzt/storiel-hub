--[[
    StOriel Stealth v7 · 圣奥里 (StOriel) 反检测 / 反作弊绕过层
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
        -- 体力/饥饿锁与防布娃娃由 Hub 每 0.1s 回写, 这里必须放行 10Hz 否则锁 100 会往下掉
        setStaminaOrFood = 0.05,
        questCompleted   = 0.50,
        questFastTravel  = 0.80,
        equipItem        = 0.25,
        modifyInventory  = 0.40,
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
    -- getnamecallmethod 在多层 newcclosure 叠加时可能抛错/返回 nil, 出错就直接放行, 绝不炸调用
    local okM, method = pcall(getnamecallmethod)
    if okM and (method == "FireServer" or method == "InvokeServer") then
        local ok, allow = pcall(guard, self, method, ...)
        if ok and allow == false then
            return nil
        end
    end
    if oldNamecall then
        return oldNamecall(self, ...)
    end
    return nil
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

print(string.format("[Stealth] 就绪 v7 hook=%s mode=%s 扫描可疑=%d 个 remote GA=%s 链式传送=%s 规则=%s 冻结脚本=%d",
    tostring(hookOK), STAT.hookMode, scanCount, tostring(GA ~= nil),
    CFG.tpChain and "开" or "关", tostring(STAT.rulesTouched), STAT.scriptsOff))
