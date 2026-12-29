--[[
    StOriel Target v3 · 圣奥里 (StOriel) 8 项专项抓包器 (自带反作弊绕过)
    只盯还没确认的 8 组协议, 出站 + 入站 + InvokeServer 返回值全抓:
      1) wantedPointsReason           通缉涨/消时, 双向
      2) PlayerFunc:handcuff          被铐/解铐, 双向 + 返回值
      3) PlayerFunc:hackingMinigame   ATM/小游戏进出, 参数 + 返回值
      4) PlayerFunc:hideCharacterLocation 隐藏/取消隐藏
      5) 弹药相关: toolGrip / propertyListener / modifyInventory / equipItem / bullet / damage
      6) ChangeMoney                   整条 remote 双向全抓
      7) takeDamage                    双向 (确认是客户端发还是服务端发)
      8) questCompleted / questFastTravel 任务名/快速传送全参数
    输出: 抓包数据/StOriel_target.log (多路径回退, 主路径写不进按顺序换)
    胶囊: 拖动移位, 单击展开/收起; 标题栏拖动面板
    v2 修复: namecall wrapper 全程 pcall 保护 + getnamecallmethod 失败直接放行;
             之前 hook 内部(去重/序列化)一旦抛错会让游戏对 PlayerFunc 的调用报错,
             表现为破解电路/交互按钮点了没反应并弹红条
    v3 修复(防漏抓/防抓错):
       1) 协议表按 remote 实例名匹配: 修复 ChangeMoney 不在 Remote 文件夹时 label 变成
          "ReplicatedStorage.ChangeMoney" 导致整条 remote 不抓的 bug
       2) 入站监听挂到所有 RemoteEvent/UnreliableRemoteEvent, 不再只认 PlayerEvent/UnreliableEvent
       3) verb 检测支持藏在 table 里 / 不在第一个参数(扫前 3 个参数浅层) + 任意 remote 出现
          已知 verb 都抓(ALL_VERBS); PlayerEvent 系列的 verb 换 remote 也能命中
       4) 运行中新出现的 remote (game.DescendantAdded) 自动纳入
       5) hook 内部异常不再在 100 次后停止抓包; 签名计算失败也照样记录(不丢)
       6) 去重上限放宽 (maxPerSig 24 / maxPerKey 500), 长 payload 不截断 (1400/1800 字符)
       7) RET 行带上 verb: PlayerFunc:InvokeServer[talkToMission](...) 能直接和出站对上
       8) 每次启动优先覆盖写新日志(清空上次内容), 不再和旧 run 的行混在一起
    卸载: _G.StOrielTarget.destroy()
]]

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")

-- 重复执行先卸旧实例
pcall(function()
    if type(getgenv) == "function" then
        local old = getgenv().StOrielTarget
        if type(old) == "table" and type(old.destroy) == "function" then old.destroy() end
    end
end)
do
    local old = rawget(_G, "StOrielTarget")
    if type(old) == "table" and type(old.destroy) == "function" then pcall(old.destroy) end
end

-- ================= 反作弊绕过 (Stealth) 自动加载 =================
local function __ensureStealth()
    local g = _G
    if type(getgenv) == "function" then
        local ok, env = pcall(getgenv)
        if ok and type(env) == "table" then g = env end
    end
    local cfg = rawget(g, "StOrielCaptureCfg") or rawget(_G, "StOrielCaptureCfg") or {}
    if cfg.loadStealth == false then return "已关闭(StOrielCaptureCfg.loadStealth=false)" end
    if type(rawget(g, "StOrielStealth") or rawget(_G, "StOrielStealth")) == "table" then
        return "已有 Stealth, 直接复用"
    end
    local url = cfg.stealthUrl or "https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/scripts/StOriel_Stealth.lua"
    local src = nil
    local okh, body = pcall(function() return game:HttpGet(url) end)
    if okh and type(body) == "string" and #body > 500 then src = body end
    if not src then
        for _, p in ipairs({ "scripts/StOriel_Stealth.lua", "StOriel_Stealth.lua", "Delta/Workspace/scripts/StOriel_Stealth.lua" }) do
            local okr, r = pcall(readfile, p)
            if okr and type(r) == "string" and #r > 500 then src = r break end
        end
    end
    if not src then return "跳过(没拿到 Stealth 源码, 检查网络/本地文件)" end
    if type(loadstring) ~= "function" then return "跳过(执行器没有 loadstring)" end
    local fn, err = loadstring(src, "=StOriel_Stealth")
    if type(fn) ~= "function" then return "失败(编译): " .. tostring(err) end
    local okr, rerr = pcall(fn)
    if not okr then return "失败(运行): " .. tostring(rerr) end
    if type(rawget(g, "StOrielStealth") or rawget(_G, "StOrielStealth")) == "table" then return "OK" end
    return "已执行但未产出 StOrielStealth"
end
local __stealthState = __ensureStealth()

local FS = {
    append = type(appendfile) == "function" and appendfile or nil,
    write  = type(writefile) == "function" and writefile or nil,
    read   = type(readfile) == "function" and readfile or nil,
    io     = (type(io) == "table" and io) or nil,
}

local CFG = {
    maxBuf     = 200,
    maxShow    = 12,
    dedupGap   = 0.25,
    maxPerSig  = 24,     -- 同 key 同参数形状最多记 24 条 (v3: 原 6 太少)
    maxPerKey  = 500,    -- 同 key 上限 (v3: 原 80, 防高频 verb 挤爆后漏抓)
    chunk      = 60000,
    maxSample  = 1400,   -- v3: 原 700, 大 payload 不截断
    maxLine    = 1800,   -- v3: 原 900
    logPaths   = {
        "抓包数据/StOriel_target.log",
        "StOriel_target.log",
        "Delta/Workspace/抓包数据/StOriel_target.log",
        "/sdcard/Delta/Workspace/抓包数据/StOriel_target.log",
        "/storage/emulated/0/Delta/Workspace/抓包数据/StOriel_target.log",
    },
}

local ST = { rec = true, fileOn = true }

-- ================= 目标协议表 =================
local TARGET_VERBS = {
    PlayerEvent = {
        wantedPointsReason = true, takeDamage = true,
        questCompleted = true, questFastTravel = true,
        toolGrip = true, propertyListener = true, modifyInventory = true,
        equipItem = true, bullet = true, damage = true,
        ragdoll = true, handcuff = true,
    },
    PlayerFunc = {
        handcuff = true, hackingMinigame = true, hideCharacterLocation = true,
        talkToMission = true,            -- 交任务/小游戏入口可能走这里
    },
    UnreliableEvent = {},
}
-- 整条 remote 双向全抓
local TARGET_REMOTES = { ChangeMoney = true }
-- 任意 remote 出现这些 verb 也抓(防新 remote)
local HARD_VERBS = {
    wantedPointsReason = true, handcuff = true, hackingMinigame = true,
    hideCharacterLocation = true, takeDamage = true,
    questCompleted = true, questFastTravel = true,
    talkToMission = true,   -- v3: 换 remote 出现也抓 (破解/交任务入口)
}

local targets = {}      -- [Instance] = label (日志显示用)
local targetNames = {}  -- [Instance] = remote 实例名 (匹配协议表用, 修 ChangeMoney label bug)
local evList = {}
local function shortLabel(d)
    local p = d.Parent
    if p and p.Name == "Remote" then return d.Name end
    if p then return p.Name .. "." .. d.Name end
    return d.Name
end
-- v3: 返回新登记的 evList 条目(若是事件类 remote), 否则 nil; 已登记返回 nil
local function registerRemote(d)
    if targets[d] then return nil end
    local cn = d.ClassName
    if cn ~= "RemoteEvent" and cn ~= "RemoteFunction" and cn ~= "UnreliableRemoteEvent" then return nil end
    local label = shortLabel(d)
    targets[d] = label
    local okN, nm = pcall(function() return d.Name end)
    targetNames[d] = (okN and type(nm) == "string") and nm or label
    if cn == "RemoteEvent" or cn == "UnreliableRemoteEvent" then
        local ent = { remote = d, label = label, name = targetNames[d] }
        evList[#evList + 1] = ent
        return ent
    end
    return nil
end
for _, d in ipairs(RS:GetDescendants()) do registerRemote(d) end

-- ================= 序列化 =================
local function ser(v, depth)
    depth = depth or 0
    local t = typeof(v)
    if t == "string" then
        local s = v:gsub("\n", " ")
        if #s > 300 then s = s:sub(1, 297) .. "..." end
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
        if depth >= 4 then return "{...}" end
        local out, n = {}, 0
        local okp = pcall(function()
            for k, val in pairs(v) do
                n = n + 1
                if n > 30 then out[#out + 1] = "..." break end
                out[#out + 1] = tostring(k) .. "=" .. ser(val, depth + 1)
            end
        end)
        if not okp then out[#out + 1] = "<unreadable>" end
        return "{" .. table.concat(out, ",") .. "}"
    end
    return "<" .. t .. ">"
end

local function joinArgs(args)
    local parts = {}
    for i = 1, args.n do parts[i] = ser(args[i]) end
    local s = table.concat(parts, ", ")
    if #s > CFG.maxSample then s = s:sub(1, CFG.maxSample - 3) .. "..." end
    return s
end

-- ================= 写文件 =================
local FILE = { path = nil, maxBytes = 2 * 1024 * 1024, pending = {}, wrote = 0, errCount = 0, lastErr = nil, ready = false }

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
    if written and written > 0 then
        local rest = text:sub(written + 1)
        FILE.pending = rest ~= "" and { rest } or {}
    end
    if #FILE.pending > 1000 then
        local drop = #FILE.pending - 500
        for _ = 1, drop do table.remove(FILE.pending, 1) end
    end
    return false
end

local function fileQueue(line)
    if not (FS.append or FS.write or (FS.io and FS.io.open)) then return end
    FILE.pending[#FILE.pending + 1] = line .. "\n"
    if #FILE.pending >= 10 then fileFlush() end
end

FILE.path = pickPath()
if FILE.path then
    -- v3: 先清空上次的日志(有 writefile 时), 避免新旧混在一起分不清
    if FS.write then pcall(FS.write, FILE.path, "") end
    local head = "-- StOriel Target log " .. os.date("%Y-%m-%d %H:%M:%S") ..
        " | PlaceId=" .. tostring(game.PlaceId) .. " | 8 项专项抓包\n"
    FILE.ready = writeChunked(FILE.path, head)
end
if not FILE.ready then
    warn("[Target] 写文件失败: " .. tostring(FILE.lastErr))
end

-- ================= 记录 / 去重 =================
local BUF = {}
local STAT = { hits = 0, skipped = 0, dropped = 0, outN = 0, inN = 0, retN = 0 }
local dirty = true
local seenAt, keyCount, sigCount = {}, {}, {}

local function valSig(v, depth)
    depth = depth or 0
    local t = typeof(v)
    if t == "table" then
        if depth >= 2 then return "{}" end
        local parts, n = {}, 0
        for k in pairs(v) do
            n = n + 1
            if n > 16 then parts[#parts + 1] = "..." break end
            parts[#parts + 1] = tostring(k) .. "=" .. valSig(v[k], depth + 1)
        end
        table.sort(parts)
        return "{" .. table.concat(parts, ",") .. "}"
    elseif t == "Instance" then
        return "I:" .. v.ClassName
    elseif t == "string" then
        return "s"
    end
    return t
end

local function argsSig(args)
    local parts = {}
    for i = 1, args.n do parts[i] = valSig(args[i]) end
    return table.concat(parts, "|")
end

local function wantLogUnsafe(key, args)
    local now = os.clock()
    if seenAt[key] and now - seenAt[key] < CFG.dedupGap then
        STAT.skipped = STAT.skipped + 1
        return false
    end
    seenAt[key] = now
    local ck = key .. "|" .. argsSig(args)
    local sc = (sigCount[ck] or 0) + 1
    if sc > CFG.maxPerSig then
        STAT.skipped = STAT.skipped + 1
        return false
    end
    sigCount[ck] = sc
    local kc = (keyCount[key] or 0) + 1
    if kc > CFG.maxPerKey then
        STAT.skipped = STAT.skipped + 1
        return false
    end
    keyCount[key] = kc
    return true
end

-- v3: 签名/去重计算内部出错时不再丢这一条, 退回只按时间窗+key上限判
local function wantLog(key, args)
    local ok, res = pcall(wantLogUnsafe, key, args)
    if ok then return res end
    local now = os.clock()
    if seenAt[key] and now - seenAt[key] < CFG.dedupGap then
        STAT.skipped = STAT.skipped + 1
        return false
    end
    seenAt[key] = now
    local kc = (keyCount[key] or 0) + 1
    if kc > CFG.maxPerKey then
        STAT.skipped = STAT.skipped + 1
        return false
    end
    keyCount[key] = kc
    return true
end

local function pushLine(tag, line)
    if #line > CFG.maxLine then line = line:sub(1, CFG.maxLine - 3) .. "..." end
    BUF[#BUF + 1] = { line = line, lower = line:lower() }
    if #BUF > CFG.maxBuf then
        table.remove(BUF, 1)
        STAT.dropped = STAT.dropped + 1
    end
    STAT.hits = STAT.hits + 1
    dirty = true
    if ST.rec and ST.fileOn then fileQueue(line) end
end

local function logLine(kind, dir, label, method, args, verb)
    local head = label
    if method then head = label .. ":" .. method end
    if verb ~= nil then head = head .. "[" .. tostring(verb) .. "]" end
    local line = string.format("[%s] [%s] %s %s(%s)",
        os.date("%H:%M:%S"), kind, dir, head, joinArgs(args))
    if dir == "OUT" then STAT.outN = STAT.outN + 1
    elseif dir == "IN" then STAT.inN = STAT.inN + 1
    else STAT.retN = STAT.retN + 1 end
    pushLine(kind, line)
end

-- v3: 所有已知 verb 的并集 (含 HARD_VERBS + 各 remote 表); 任何 remote 出现都算命中
local ALL_VERBS = {}
for _, set in pairs(TARGET_VERBS) do
    for k in pairs(set) do ALL_VERBS[k] = true end
end
for k in pairs(HARD_VERBS) do ALL_VERBS[k] = true end

local function isTargetVerb(name, label, verb)
    if type(verb) ~= "string" then return false end
    local set = name and TARGET_VERBS[name]
    if set and set[verb] then return true end
    set = label and TARGET_VERBS[label]
    if set and set[verb] then return true end
    return ALL_VERBS[verb] == true
end

local function isTargetRemote(name, label)
    return (name and TARGET_REMOTES[name] == true) or (label and TARGET_REMOTES[label] == true)
end

-- v3: 找 verb —— 先看第一个参数, 再看前 4 个参数; table 里递归两层扫 value/key, 防 verb 藏表里或挪位
local function findVerb(name, label, args)
    local v1 = args[1]
    if type(v1) == "string" and isTargetVerb(name, label, v1) then return v1 end
    local total = args.n or #args
    for i = 1, math.min(total, 4) do
        local a = args[i]
        if i > 1 and type(a) == "string" and isTargetVerb(name, label, a) then
            return a
        elseif type(a) == "table" then
            local found
            pcall(function()
                local function scan(t, depth)
                    local n = 0
                    for k, v in pairs(t) do
                        n = n + 1
                        if n > 24 then break end
                        if type(v) == "string" and ALL_VERBS[v] then found = v return end
                        if type(k) == "string" and ALL_VERBS[k] then found = k return end
                        if depth < 1 and type(v) == "table" then
                            scan(v, depth + 1)
                            if found then return end
                        end
                    end
                end
                scan(a, 0)
            end)
            if found then return found end
        end
    end
    return nil
end

-- ================= hook =================
local oldNamecall, hookedNamecall = nil, nil
local hookOK, alive, running = false, true, true
local hookErrs = 0

do
    -- 抓包自身逻辑: 只在 pcall 里跑, 任何异常只累加 hookErrs(不停止抓包), 绝不冒到游戏调用者
    -- 返回: 命中的 verb 字符串 (没命中/暂停记录返回 nil)
    local function safeOut(label, name, method, ...)
        local args = table.pack(...)
        local verb = findVerb(name, label, args)
        if not verb then return nil end
        if not ST.rec then return nil end
        local key = label .. ":" .. method .. ":" .. tostring(verb)
        if wantLog(key, args) then
            logLine("TGT", "OUT", label, method, args, verb)
        end
        return verb
    end

    local function safeRet(label, method, args, rets, verb)
        if not ST.rec then return end
        local key = "RET:" .. label .. ":" .. tostring(verb)
        if wantLog(key, rets) then
            logLine("TGT-RET", "RET", label, method, rets, verb)
        end
    end

    local function wrapper(self, ...)
        if not alive or not oldNamecall then
            if oldNamecall then return oldNamecall(self, ...) end
            return nil
        end
        -- getnamecallmethod 在多层 hook / 手机执行器上可能抛错或返回 nil: 失败就原样放行
        local okM, method = pcall(getnamecallmethod)
        if okM and (method == "FireServer" or method == "InvokeServer") then
            local label = targets[self]
            if label then
                local okH, verb = pcall(safeOut, label, targetNames[self], method, ...)
                if not okH then
                    hookErrs = hookErrs + 1
                elseif verb and method == "InvokeServer" then
                    local args = table.pack(...)
                    local rets = table.pack(oldNamecall(self, ...))
                    local okR = pcall(safeRet, label, method, args, rets, verb)
                    if not okR then hookErrs = hookErrs + 1 end
                    return table.unpack(rets, 1, rets.n)
                end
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
        end
    end
end

-- 入站监听 (v3): 所有 RemoteEvent/UnreliableRemoteEvent 都挂, 不再按 label 白名单挑
local inConns = {}
local connectIn
do
    local function onInbound(label, name, ...)
        if not ST.rec then return end
        local args = table.pack(...)
        local always = isTargetRemote(name, label)
        local verb
        if always then
            verb = (type(args[1]) == "string" and args[1]) or "<remote>"
        else
            verb = findVerb(name, label, args)
        end
        if not verb then return end
        local key = "IN:" .. label .. ":" .. tostring(verb)
        if wantLog(key, args) then
            logLine("TGT-IN", "IN", label, nil, args, verb)
        end
    end

    connectIn = function(e)
        if not e or e.conn then return end
        local remote = e.remote
        pcall(function()
            local c = remote.OnClientEvent:Connect(function(...)
                local okL = pcall(onInbound, e.label, e.name, ...)
                if not okL then hookErrs = hookErrs + 1 end
            end)
            e.conn = c
            inConns[#inConns + 1] = c
        end)
    end

    for _, e in ipairs(evList) do connectIn(e) end
end

-- v3: 运行期新增的 remote (Streaming/克隆) 也自动抓
pcall(function()
    local c = game.DescendantAdded:Connect(function(d)
        if not running then return end
        local ent = registerRemote(d)
        if ent then connectIn(ent) end
    end)
    inConns[#inConns + 1] = c
end)

-- ================= 原生 UI =================
local C_BG, C_PANEL, C_HEAD = Color3.fromRGB(18, 18, 24), Color3.fromRGB(24, 24, 32), Color3.fromRGB(32, 32, 42)
local C_BTN, C_ON, C_ACC, C_TXT = Color3.fromRGB(44, 44, 56), Color3.fromRGB(30, 110, 70), Color3.fromRGB(255, 170, 70), Color3.fromRGB(232, 232, 240)

local gui = Instance.new("ScreenGui")
gui.Name = "StOriel_Target"
gui.ResetOnSpawn = false
gui.DisplayOrder = 998
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
local okGui = pcall(function() gui.Parent = (gethui and gethui()) or game:GetService("CoreGui") end)
if not okGui or not gui.Parent then gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui") end

local function corner(parent, r)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, r)
    c.Parent = parent
    return c
end
local function stroke(parent, color, trans)
    local s = Instance.new("UIStroke")
    s.Color, s.Transparency, s.Thickness, s.Parent = color, trans or 0.4, 1, parent
    return s
end
local function mkButton(parent, text, onClick)
    local b = Instance.new("TextButton")
    b.BackgroundColor3, b.BorderSizePixel, b.TextColor3 = C_BTN, 0, C_TXT
    b.TextSize, b.Font, b.Text = 12, Enum.Font.GothamMedium, text
    b.AutoButtonColor, b.TextTruncate, b.Parent = true, Enum.TextTruncate.AtEnd, parent
    corner(b, 6)
    b.MouseButton1Click:Connect(function()
        local ok, err = pcall(onClick)
        if not ok then warn("[Target] " .. tostring(err)) end
    end)
    return b
end

local togglePanel
local cap = Instance.new("TextButton")
cap.Name = "Capsule"
cap.Size = UDim2.fromOffset(132, 36)
cap.Position = UDim2.fromOffset(230, 60)
cap.BackgroundColor3, cap.BorderSizePixel, cap.AutoButtonColor = C_PANEL, 0, false
cap.Text, cap.TextColor3, cap.TextSize = "◎ TARGET 0", C_ACC, 13
cap.Font, cap.ClipsDescendants, cap.Parent = Enum.Font.GothamBold, true, gui
corner(cap, 18)
local capStroke = stroke(cap, C_ACC, 0.35)

local panel = Instance.new("Frame")
panel.Name = "Panel"
panel.Size = UDim2.fromOffset(470, 390)
panel.Position = UDim2.fromOffset(40, 110)
panel.BackgroundColor3, panel.BorderSizePixel, panel.Visible, panel.Parent = C_PANEL, 0, false, gui
corner(panel, 10)
stroke(panel, C_ACC, 0.55)

local head = Instance.new("Frame")
head.Name = "Head"
head.Size = UDim2.new(1, 0, 0, 28)
head.BackgroundColor3, head.BorderSizePixel, head.Parent = C_HEAD, 0, panel
corner(head, 10)

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -46, 1, 0)
title.Position = UDim2.fromOffset(12, 0)
title.BackgroundTransparency, title.Text, title.TextColor3, title.TextSize = 1, "StOriel Target · 8 项专项抓包", C_ACC, 13
title.Font, title.TextXAlignment, title.Parent = Enum.Font.GothamBold, Enum.TextXAlignment.Left, head

local foldBtn = mkButton(head, "–", function() panel.Visible = false end)
foldBtn.Size = UDim2.fromOffset(26, 20)
foldBtn.Position = UDim2.new(1, -32, 0, 4)

local status = Instance.new("TextLabel")
status.Position = UDim2.fromOffset(12, 32)
status.Size = UDim2.new(1, -24, 0, 16)
status.BackgroundTransparency, status.TextColor3, status.TextSize = 1, Color3.fromRGB(190, 200, 210), 11
status.Font, status.TextXAlignment, status.Text = Enum.Font.Code, Enum.TextXAlignment.Left, "记录中"
status.Parent = panel

local guide = Instance.new("TextLabel")
guide.Position = UDim2.fromOffset(12, 50)
guide.Size = UDim2.new(1, -24, 0, 104)
guide.BackgroundColor3, guide.BorderSizePixel = C_BG, 0
guide.TextColor3, guide.TextSize, guide.Font = Color3.fromRGB(255, 220, 180), 11, Enum.Font.Code
guide.TextXAlignment, guide.TextYAlignment, guide.TextWrapped = Enum.TextXAlignment.Left, Enum.TextYAlignment.Top, true
guide.Text = table.concat({
    "只抓 8 组未确认协议, 出站+入站+返回全抓, 旧数据自动跳过:",
    "① 通缉涨/消(wantedPointsReason)  ② 被铐→解开(handcuff)",
    "③ ATM 小游戏错→通关(hackingMinigame)  ④ 隐藏/取消隐藏(hideCharacterLocation)",
    "⑤ 开枪→换弹→看弹药(toolGrip/propertyListener/modifyInventory...)",
    "⑥ 商店买一件+卖一件(ChangeMoney)  ⑦ 被打一下(takeDamage)",
    "⑧ 交出租车/Job 任务 + 快速传送(questCompleted/questFastTravel)",
    "抓完点「落盘」, 把 抓包数据/StOriel_target.log 发出来",
}, "\n")
guide.Parent = panel
corner(guide, 6)

local preview = Instance.new("TextLabel")
preview.Position = UDim2.fromOffset(12, 160)
preview.Size = UDim2.new(1, -24, 1, -210)
preview.BackgroundColor3, preview.BorderSizePixel = Color3.fromRGB(12, 12, 16), 0
preview.TextColor3, preview.TextSize, preview.Font = Color3.fromRGB(210, 214, 225), 11, Enum.Font.Code
preview.TextXAlignment, preview.TextYAlignment, preview.TextWrapped = Enum.TextXAlignment.Left, Enum.TextYAlignment.Top, true
preview.Text, preview.Parent = "(还没有捕获)", panel
corner(preview, 6)

local btnRec, btnFlush, btnClear, btnStop
btnRec = mkButton(panel, "● 记录", function() end)
btnRec.Position, btnRec.Size = UDim2.fromOffset(12, 356), UDim2.fromOffset(86, 26)
btnFlush = mkButton(panel, "落盘", function() end)
btnFlush.Position, btnFlush.Size = UDim2.fromOffset(104, 356), UDim2.fromOffset(70, 26)
btnClear = mkButton(panel, "清空列表", function() end)
btnClear.Position, btnClear.Size = UDim2.fromOffset(180, 356), UDim2.fromOffset(86, 26)
btnStop = mkButton(panel, "卸载 Target", function() end)
btnStop.Position, btnStop.Size = UDim2.fromOffset(272, 356), UDim2.fromOffset(96, 26)

-- 拖拽
local drag = nil
local function bindDrag(obj, kind)
    obj.InputBegan:Connect(function(inp)
        if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
            if kind == "cap" then
                drag = { kind = kind, start = inp.Position, pos = cap.Position, moved = false }
            else
                drag = { kind = kind, start = inp.Position, pos = panel.Position, moved = false }
            end
        end
    end)
end
bindDrag(cap, "cap")
bindDrag(head, "panel")

local uiConns = {}
uiConns[#uiConns + 1] = UIS.InputChanged:Connect(function(inp)
    if not drag then return end
    if inp.UserInputType ~= Enum.UserInputType.MouseMovement and inp.UserInputType ~= Enum.UserInputType.Touch then return end
    local d = inp.Position - drag.start
    if math.abs(d.X) + math.abs(d.Y) > 4 then drag.moved = true end
    if not drag.moved then return end
    local pos = drag.pos
    if drag.kind == "cap" then
        cap.Position = UDim2.new(0, pos.X.Offset + d.X, 0, pos.Y.Offset + d.Y)
    else
        panel.Position = UDim2.new(0, pos.X.Offset + d.X, 0, pos.Y.Offset + d.Y)
    end
end)
uiConns[#uiConns + 1] = UIS.InputEnded:Connect(function(inp)
    if not drag then return end
    if inp.UserInputType ~= Enum.UserInputType.MouseButton1 and inp.UserInputType ~= Enum.UserInputType.Touch then return end
    local d = drag
    drag = nil
    if d.kind == "cap" and not d.moved then togglePanel() end
end)

togglePanel = function()
    panel.Visible = not panel.Visible
    if panel.Visible then dirty = true end
end

local function paintBtn(b, on) b.BackgroundColor3 = on and C_ON or C_BTN end
local function refreshBtns()
    btnRec.Text = ST.rec and "● 记录" or "○ 记录"
    paintBtn(btnRec, ST.rec)
    paintBtn(btnFlush, ST.fileOn)
end

btnRec.MouseButton1Click:Connect(function() ST.rec = not ST.rec refreshBtns() end)
btnFlush.MouseButton1Click:Connect(function() fileFlush() dirty = true end)
btnClear.MouseButton1Click:Connect(function()
    for i = #BUF, 1, -1 do BUF[i] = nil end
    STAT.hits, STAT.dropped, STAT.skipped, STAT.outN, STAT.inN, STAT.retN = 0, 0, 0, 0, 0, 0
    for k in pairs(seenAt) do seenAt[k] = nil end
    for k in pairs(keyCount) do keyCount[k] = nil end
    for k in pairs(sigCount) do sigCount[k] = nil end
    dirty = true
end)
btnStop.MouseButton1Click:Connect(function()
    pcall(function() _G.StOrielTarget.destroy() end)
end)
refreshBtns()

-- ================= 渲染循环 =================
local lastCap, lastGc, lastWarn = "", 0, 0
task.spawn(function()
    while running do
        task.wait(0.15)
        local ok, err = pcall(function()
            local capText = (ST.rec and "◎ TARGET " or "○ TARGET ") .. tostring(STAT.hits)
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
                for k, t in pairs(seenAt) do if now - t > 20 then seenAt[k] = nil end end
            end
            local fst
            if not (FS.append or FS.write or (FS.io and FS.io.open)) then fst = "文件:无API"
            elseif not FILE.ready then fst = "文件:失败"
            elseif ST.fileOn then fst = "写 " .. FILE.wrote .. " 行"
            else fst = "文件关" end
            if FILE.errCount > 0 then fst = fst .. " 错" .. FILE.errCount end
            local st = string.format("出%d 入%d 返%d 跳%d | %s", STAT.outN, STAT.inN, STAT.retN, STAT.skipped, fst)
            if status.Text ~= st then status.Text = st end
            if not dirty or not panel.Visible then return end
            dirty = false
            local picked, n = {}, 0
            for i = #BUF, 1, -1 do
                n = n + 1
                if n > CFG.maxShow then break end
                picked[#picked + 1] = BUF[i].line
            end
            local out = {}
            for i = #picked, 1, -1 do out[#out + 1] = picked[i] end
            if #out == 0 then preview.Text = "(还没有捕获; 按上面清单做动作)"
            else preview.Text = table.concat(out, "\n") end
        end)
        if not ok and err then
            local wnow = os.clock()
            if wnow - lastWarn > 5 then
                lastWarn = wnow
                warn("[Target] render: " .. tostring(err))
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
    stat = STAT,
    togglePanel = togglePanel,
    flush = fileFlush,
    destroy = function()
        if not running then return end
        running = false
        alive = false
        fileFlush()
        for _, c in ipairs(inConns) do pcall(function() c:Disconnect() end) end
        inConns = {}
        for _, c in ipairs(uiConns) do pcall(function() c:Disconnect() end) end
        uiConns = {}
        drag = nil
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
        pcall(function() gui:Destroy() end)
        if _G.StOrielTarget == API then _G.StOrielTarget = nil end
        if type(getgenv) == "function" then
            pcall(function()
                local g = getgenv()
                if g.StOrielTarget == API then
                    g.StOrielTarget = nil
                    g.StOrielTargetStatus = nil
                    g.StOrielTargetStop = nil
                end
            end)
        end
    end,
}

_G.StOrielTarget = API
if type(getgenv) == "function" then
    pcall(function()
        local g = getgenv()
        g.StOrielTarget = API
        g.StOrielTargetStatus = function()
            return {
                hits = STAT.hits, outN = STAT.outN, inN = STAT.inN, retN = STAT.retN,
                skipped = STAT.skipped, dropped = STAT.dropped,
                path = FILE.path, wrote = FILE.wrote, ready = FILE.ready,
                errCount = FILE.errCount, rec = ST.rec, errs = hookErrs, remotes = #evList,
            }
        end
        g.StOrielTargetStop = function()
            pcall(function() API.destroy() end)
            return true
        end
    end)
end

print(string.format("[Target] 就绪 v3(8 项专项抓包), hook=%s, remote=%d, 文件=%s, 反作弊绕过=%s",
    tostring(hookOK), #evList,
    tostring(FILE.path or ("失败: " .. tostring(FILE.lastErr))), tostring(__stealthState)))
