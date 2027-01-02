--[[
    StOriel Missing v1.2 · 圣奥里 (StOriel) 缺口协议专项抓包 (自带反作弊绕过)
    ------------------------------------------------------------
    只抓还缺的 / 没见过的协议, 每条都附带 "调用者脚本+行号", 并生成可直接粘贴的调用代码:
      1) MISS   缺口清单:
                 PlayerFunc: handcuff / hackingMinigame / hideCharacterLocation / talkToMission
                 PlayerEvent: wantedPointsReason / takeDamage / questCompleted / questFastTravel
                              toolGrip / modifyInventory / propertyListener / equipItem
                              bullet / damage / ragdoll
                 整条 remote: ChangeMoney
      2) NEW    任意 remote 出现 已知名单之外的 verb (新协议, 比如出租车接单/送客/领钱)
      3) NEWR   名字没见过的 remote (非 PlayerEvent/PlayerFunc/UnreliableEvent/ChangeMoney/AccessData)
      4) 面板「模式: 缺口/全抓」: 全抓 = 什么都记 (含已知的), 对应你说的"怕漏"
    每个方向都抓: 出站 FireServer/InvokeServer + InvokeServer 返回值 + 入站 OnClientEvent
    调用者: getcallingscript() 优先, 不行退回 debug.info 栈扫描, 排除本脚本自己的帧
    输出:
      抓包数据/StOriel_missing.log        每次启动清空; 每行带 [MISS]/[NEW]/[NEWR]/[ALL] 和 <- 调用者
      抓包数据/StOriel_missing_code.txt   现成调用代码 (面板「复制代码」也复制到剪贴板)
      抓包数据/StOriel_missing_verbs.txt  各类命中次数汇总
    v1.1: 「模式:全抓」自动跳过高频噪声 verb(charRot/setStaminaOrFood/propertyListener 等),
          出租车这类流程用全抓模式也不会被刷屏; 「清空」会在日志里写一条 -- [MARK] 方便切时间窗
    v1.2: 调用者(脚本:行)只在真正记录时才计算(去重跳过的不再白算, 全抓模式更顺);
          verbs 汇总文件只在有变化时写
    卸载: _G.StOrielMissing.destroy() / _G.StOrielMissingStop()
]]

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")

-- 重复执行先卸旧实例
pcall(function()
    if type(getgenv) == "function" then
        local old = getgenv().StOrielMissing
        if type(old) == "table" and type(old.destroy) == "function" then old.destroy() end
    end
end)
do
    local old = rawget(_G, "StOrielMissing")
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
    dedupGap   = 0.15,
    maxPerSig  = 16,
    maxPerKey  = 400,
    maxCode    = 200,
    chunk      = 60000,
    maxSample  = 1600,
    maxLine    = 2200,
    logPaths   = {
        "抓包数据/StOriel_missing.log",
        "StOriel_missing.log",
        "Delta/Workspace/抓包数据/StOriel_missing.log",
        "Delta/Workspace/StOriel_missing.log",
        "/sdcard/Delta/Workspace/抓包数据/StOriel_missing.log",
        "/storage/emulated/0/Delta/Workspace/抓包数据/StOriel_missing.log",
    },
    codePaths  = {
        "抓包数据/StOriel_missing_code.txt",
        "StOriel_missing_code.txt",
        "Delta/Workspace/StOriel_missing_code.txt",
        "/sdcard/Delta/Workspace/StOriel_missing_code.txt",
    },
    verbPaths  = {
        "抓包数据/StOriel_missing_verbs.txt",
        "StOriel_missing_verbs.txt",
        "Delta/Workspace/StOriel_missing_verbs.txt",
    },
}

local ST = { rec = true, fileOn = true, allMode = false }

-- ================= 目标表 =================
local MISSING_VERBS = {
    PlayerFunc = {
        handcuff = true, hackingMinigame = true, hideCharacterLocation = true, talkToMission = true,
    },
    PlayerEvent = {
        wantedPointsReason = true, takeDamage = true, questCompleted = true, questFastTravel = true,
        toolGrip = true, modifyInventory = true, propertyListener = true, equipItem = true,
        bullet = true, damage = true, ragdoll = true,
    },
    UnreliableEvent = {},
}
local FULL_REMOTES = { ChangeMoney = true }

-- 已经见过的 verb (来自 Probe 实测名单); 不在这里的 verb → NEW
local ALL_KNOWN = {}
do
    local list = {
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
        "wantedPointsReason", "ELS", "platform", "focusCamera", "stopRefuel",
        "enterVehicle", "entranceOpenAndClose", "equipSpecialItem", "hackingMinigame",
        "handcuff", "hideCharacterLocation", "isPlayersVehicleBeingTowed",
        "isPlayersVehicleStolen", "miniGolf", "moveVehicleInsideOutside", "readData",
        "readTextFilterResult", "talkToMission", "getTrackedPrompts", "firstTimeSpawn",
        "stopRespawnCharacter", "sit", "refuel", "charRot",
    }
    for _, v in ipairs(list) do ALL_KNOWN[v] = true end
end

-- 全抓模式下仍然跳过的高频噪声 verb (只影响 allMode; 缺口模式本来就不收已知的)
local NOISE_VERBS = {
    charRot = true, charPivotTo = true, setStaminaOrFood = true, propertyListener = true,
    walkBlend = true, humFloor = true, customTweenService = true, tweenServiceSet = true,
    emit = true, emitBlood = true, setVehicleDynamicLights = true, vehicleCollisionEmitters = true,
    train = true, charCheckpoint = true, charRotType = true, humanoidState = true,
    controlsGuide = true, indicator = true, loaded = true, ragdoll = true,
}

local KNOWN_REMOTES = {
    PlayerEvent = true, PlayerFunc = true, UnreliableEvent = true, ChangeMoney = true, AccessData = true,
}
local SKIP_REMOTES = { AccessData = true }
local SKIP_NOISE = { "ReportGoogleAnalyticsEvent", "HandshakeSystem" }

local targets, targetNames, evList = {}, {}, {}
local function shortLabel(d)
    local p = d.Parent
    if p and p.Name == "Remote" then return d.Name end
    if p then return p.Name .. "." .. d.Name end
    return d.Name
end
local function registerRemote(d)
    if targets[d] then return nil end
    local okC, cn = pcall(function() return d.ClassName end)
    cn = okC and cn or ""
    if cn ~= "RemoteEvent" and cn ~= "RemoteFunction" and cn ~= "UnreliableRemoteEvent" then return nil end
    local okN, nm = pcall(function() return d.Name end)
    nm = (okN and type(nm) == "string") and nm or "?"
    targets[d] = shortLabel(d)
    targetNames[d] = nm
    if cn == "RemoteEvent" or cn == "UnreliableRemoteEvent" then
        local ent = { remote = d, label = targets[d], name = nm }
        evList[#evList + 1] = ent
        return ent
    end
    return nil
end
pcall(function()
    for _, d in ipairs(RS:GetDescendants()) do registerRemote(d) end
end)

-- 分类: 返回 kind, verb
local function classify(name, label, args)
    local verb = args ~= nil and args[1] or nil
    if name and SKIP_REMOTES[name] then return nil end
    if name then
        for _, kw in ipairs(SKIP_NOISE) do
            if string.find(name, kw, 1, true) then return nil end
        end
    end
    if ST.allMode then
        if type(verb) == "string" and NOISE_VERBS[verb] then return nil end
        return "ALL", verb
    end
    if name and FULL_REMOTES[name] then return "MISS", verb end
    if type(verb) == "string" then
        local set = name and MISSING_VERBS[name]
        if set and set[verb] then return "MISS", verb end
        set = label and MISSING_VERBS[label]
        if set and set[verb] then return "MISS", verb end
        if not ALL_KNOWN[verb] then return "NEW", verb end
    end
    if name and not KNOWN_REMOTES[name] then return "NEWR", verb end
    return nil
end

-- ================= 调用者 =================
local gi = nil
if type(debug) == "table" then gi = debug.info or debug.getinfo end

local function stackCaller()
    if type(gi) ~= "function" then return nil end
    for lv = 2, 16 do
        local ok, a, b = pcall(gi, lv, "sl")
        if not ok or a == nil then break end
        local src, ln
        if type(a) == "table" then src = a.short_src or a.source; ln = a.currentline
        else src = a; ln = b end
        if type(src) == "string" and src ~= "" and not src:find("StOriel_Missing", 1, true)
            and not src:find("=[C]", 1, true) then
            return src .. ":" .. tostring(ln or "?")
        end
    end
    return nil
end

local function callerInfo()
    if type(getcallingscript) == "function" then
        local ok, s = pcall(getcallingscript)
        if ok and s then
            local okN, nm = pcall(function() return s:GetFullName() end)
            local okL, ln = pcall(gi or function() end, 3, "l")
            if okN and type(nm) == "string" then
                local tail = ""
                if type(ln) == "number" then tail = ":" .. tostring(ln) end
                return nm .. tail
            end
        end
    end
    return stackCaller() or "?"
end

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
        local ok, full = pcall(function() return v:GetFullName() end)
        return "[" .. tostring((pcall(function() return v.ClassName end)) and v.ClassName or "?") .. "] " .. tostring(ok and full or "?")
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
        local okp = pcall(function()
            for k, val in pairs(v) do
                n = n + 1
                if n > 24 then out[#out + 1] = "..." break end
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

-- 生成可直接粘贴的代码用
local function serCode(v, depth)
    depth = depth or 0
    local t = typeof(v)
    if t == "string" then
        local s = v
        if #s > 200 then s = s:sub(1, 200) end
        return string.format("%q", s)
    elseif t == "number" then
        if v == math.floor(v) and math.abs(v) < 1e12 then return tostring(v) end
        return string.format("%.4f", v)
    elseif t == "boolean" or t == "nil" then
        return tostring(v)
    elseif t == "Instance" then
        local ok, full = pcall(function() return v:GetFullName() end)
        return "I(" .. string.format("%q", ok and full or tostring(v)) .. ")"
    elseif t == "Vector3" then
        return string.format("Vector3.new(%.2f, %.2f, %.2f)", v.X, v.Y, v.Z)
    elseif t == "Vector2" then
        return string.format("Vector2.new(%.2f, %.2f)", v.X, v.Y)
    elseif t == "CFrame" then
        local p = v.Position
        return string.format("CFrame.new(%.2f, %.2f, %.2f)", p.X, p.Y, p.Z)
    elseif t == "table" then
        if depth >= 2 then return "{...}" end
        local out, n = {}, 0
        pcall(function()
            for k, val in pairs(v) do
                n = n + 1
                if n > 16 then out[#out + 1] = "..." break end
                local key
                if type(k) == "string" and k:match("^[%a_][%w_]*$") then key = k
                elseif type(k) == "string" then key = "[" .. string.format("%q", k) .. "]"
                else key = "[" .. tostring(k) .. "]" end
                out[#out + 1] = key .. " = " .. serCode(val, depth + 1)
            end
        end)
        return "{" .. table.concat(out, ", ") .. "}"
    end
    return "nil --[[" .. t .. "]]"
end

local CODE_HEAD = [[
-- StOriel Missing 生成代码 (直接粘贴到执行器)
local RS = game:GetService("ReplicatedStorage")
local Remote = RS:FindFirstChild("Remote")
local function R(name)
    local r = Remote and Remote:FindFirstChild(name)
    if r then return r end
    return RS:FindFirstChild(name, true)
end
local function I(full)
    local cur = game
    for part in string.gmatch(tostring(full), "[^%.]+") do
        local nxt = cur:FindFirstChild(part)
        if not nxt then
            local ok, s = pcall(game.GetService, game, part)
            if ok then nxt = s end
        end
        if not nxt then return nil end
        cur = nxt
    end
    return cur
end
local PE = R("PlayerEvent")
local PF = R("PlayerFunc")
local UE = R("UnreliableEvent")
]]

-- ================= 写文件 =================
local FILE = { path = nil, pending = {}, wrote = 0, errCount = 0, lastErr = nil, ready = false }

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
        if #old > 2 * 1024 * 1024 then old = "" end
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

local function pickPath(list)
    for _, p in ipairs(list) do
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
    if #FILE.pending > 600 then
        local drop = #FILE.pending - 300
        for _ = 1, drop do table.remove(FILE.pending, 1) end
    end
    return false
end

local function fileQueue(line)
    if not (FS.append or FS.write or (FS.io and FS.io.open)) then return end
    FILE.pending[#FILE.pending + 1] = line .. "\n"
    if #FILE.pending >= 8 then fileFlush() end
end

FILE.path = pickPath(CFG.logPaths)
if FILE.path then
    if FS.write then pcall(FS.write, FILE.path, "") end
    local head = "-- StOriel Missing log " .. os.date("%Y-%m-%d %H:%M:%S") ..
        " | PlaceId=" .. tostring(game.PlaceId) .. " | 缺口协议 + 调用者 + 生成代码\n"
    FILE.ready = writeChunked(FILE.path, head)
end
if not FILE.ready then warn("[Missing] 写文件失败: " .. tostring(FILE.lastErr)) end

-- ================= 记录 =================
local BUF = {}
local STAT = { hits = 0, outN = 0, inN = 0, retN = 0, skipped = 0, dropped = 0, miss = 0, new = 0, newr = 0 }
local dirty = true
local seenAt, keyCount, sigCount = {}, {}, {}
local CODE = {}
local VERB_CNT = {}
local summaryDirty = false
local codePath = pickPath(CFG.codePaths)
local verbPath = pickPath(CFG.verbPaths)
if codePath and FS.write then pcall(FS.write, codePath, CODE_HEAD) end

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
        return "I:" .. tostring((pcall(function() return v.ClassName end)) and v.ClassName or "?")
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

local function wantLog(key, args)
    local now = os.clock()
    if seenAt[key] and now - seenAt[key] < CFG.dedupGap then
        STAT.skipped = STAT.skipped + 1
        return false
    end
    seenAt[key] = now
    local ok, res = pcall(function()
        local ck = key .. "|" .. argsSig(args)
        local sc = (sigCount[ck] or 0) + 1
        if sc > CFG.maxPerSig then return false end
        sigCount[ck] = sc
        return true
    end)
    if ok and res == false then
        STAT.skipped = STAT.skipped + 1
        return false
    end
    local kc = (keyCount[key] or 0) + 1
    if kc > CFG.maxPerKey then
        STAT.skipped = STAT.skipped + 1
        return false
    end
    keyCount[key] = kc
    return true
end

local function bumpVerb(label, method, verb, kind)
    local k = kind .. " " .. tostring(label) .. (method and (":" .. method) or "") .. "[" .. tostring(verb) .. "]"
    VERB_CNT[k] = (VERB_CNT[k] or 0) + 1
    summaryDirty = true
end

local function record(dir, kind, label, name, method, args, verb, caller)
    local key = kind .. ":" .. dir .. ":" .. tostring(label) .. ":" .. tostring(method) .. ":" .. tostring(verb)
    if not wantLog(key, args) then return false end
    if caller == nil then caller = callerInfo() end
    local head = tostring(label)
    if method then head = head .. ":" .. method end
    if verb ~= nil then head = head .. "[" .. tostring(verb) .. "]" end
    local line = string.format("[%s] [%s] %s %s(%s) <- %s",
        os.date("%H:%M:%S"), kind, dir, head, joinArgs(args), tostring(caller or "?"))
    if #line > CFG.maxLine then line = line:sub(1, CFG.maxLine - 3) .. "..." end
    BUF[#BUF + 1] = { line = line }
    if #BUF > CFG.maxBuf then
        table.remove(BUF, 1)
        STAT.dropped = STAT.dropped + 1
    end
    STAT.hits = STAT.hits + 1
    if dir == "OUT" then STAT.outN = STAT.outN + 1
    elseif dir == "IN" then STAT.inN = STAT.inN + 1
    else STAT.retN = STAT.retN + 1 end
    if kind == "MISS" then STAT.miss = STAT.miss + 1
    elseif kind == "NEW" then STAT.new = STAT.new + 1
    elseif kind == "NEWR" then STAT.newr = STAT.newr + 1 end
    bumpVerb(label, method, verb, kind)
    dirty = true
    if ST.rec and ST.fileOn then fileQueue(line) end

    -- 生成调用代码 (只给 OUT, 且 kind 不是 RET)
    if dir == "OUT" and #CODE < CFG.maxCode then
        local okC, code = pcall(function()
            local rname = tostring(name or label)
            local expr
            if rname == "PlayerEvent" then expr = "PE"
            elseif rname == "PlayerFunc" then expr = "PF"
            elseif rname == "UnreliableEvent" then expr = "UE"
            else expr = 'R(' .. string.format("%q", rname) .. ')' end
            local parts = {}
            for i = 1, args.n do parts[i] = serCode(args[i]) end
            local call = expr .. ":" .. tostring(method or "FireServer") .. "(" .. table.concat(parts, ", ") .. ")"
            local head2 = "-- [" .. kind .. "] " .. os.date("%H:%M:%S") .. "  <- " .. tostring(caller or "?")
            return head2 .. "\n" .. call
        end)
        if okC and type(code) == "string" then
            CODE[#CODE + 1] = code
            if codePath and FS.append then pcall(FS.append, codePath, code .. "\n\n") end
        end
    end
    return true
end

local function flushSummary(force)
    if not verbPath then return end
    if not force and not summaryDirty then return end
    summaryDirty = false
    local lines = { "-- StOriel Missing verbs " .. os.date("%Y-%m-%d %H:%M:%S") }
    for k, n in pairs(VERB_CNT) do
        lines[#lines + 1] = tostring(n) .. "\t" .. k
    end
    table.sort(lines)
    if FS.write then pcall(FS.write, verbPath, table.concat(lines, "\n") .. "\n") end
end

-- ================= hook =================
local oldNamecall, hookedNamecall = nil, nil
local hookOK, alive, running = false, true, true
local hookErrs = 0

do
    local function wrapper(self, ...)
        if not alive or not oldNamecall then
            if oldNamecall then return oldNamecall(self, ...) end
            return nil
        end
        local okM, method = pcall(getnamecallmethod)
        if okM and (method == "FireServer" or method == "InvokeServer") then
            local label = targets[self]
            if label then
                local name = targetNames[self]
                local args = table.pack(...)
                local okCls, kind, verb = pcall(classify, name, label, args)
                if okCls and kind then
                    pcall(record, "OUT", kind, label, name, method, args, verb, nil)
                    if method == "InvokeServer" then
                        local rets = table.pack(oldNamecall(self, ...))
                        pcall(record, "RET", kind, label, name, method, rets, verb, nil)
                        return table.unpack(rets, 1, rets.n)
                    end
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

-- 入站: 所有 RemoteEvent / UnreliableRemoteEvent
local inConns = {}
local connectIn
do
    local function onInbound(label, name, ...)
        if not ST.rec then return end
        local args = table.pack(...)
        local kind, verb = classify(name, label, args)
        if not kind then return end
        record("IN", kind, label, name, nil, args, verb, "服务端")
    end
    connectIn = function(e)
        if not e or e.conn then return end
        pcall(function()
            local c = e.remote.OnClientEvent:Connect(function(...)
                local okL = pcall(onInbound, e.label, e.name, ...)
                if not okL then hookErrs = hookErrs + 1 end
            end)
            e.conn = c
            inConns[#inConns + 1] = c
        end)
    end
    for _, e in ipairs(evList) do connectIn(e) end
end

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
local C_BTN, C_ON, C_ACC, C_TXT = Color3.fromRGB(44, 44, 56), Color3.fromRGB(30, 110, 70), Color3.fromRGB(120, 200, 255), Color3.fromRGB(232, 232, 240)

local gui = Instance.new("ScreenGui")
gui.Name = "StOriel_Missing"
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
        if not ok then warn("[Missing] " .. tostring(err)) end
    end)
    return b
end

local togglePanel
local cap = Instance.new("TextButton")
cap.Name = "Capsule"
cap.Size = UDim2.fromOffset(150, 36)
cap.Position = UDim2.fromOffset(230, 60)
cap.BackgroundColor3, cap.BorderSizePixel, cap.AutoButtonColor = C_PANEL, 0, false
cap.Text, cap.TextColor3, cap.TextSize = "◈ MISS 0", C_ACC, 13
cap.Font, cap.ClipsDescendants, cap.Parent = Enum.Font.GothamBold, true, gui
corner(cap, 18)
local capStroke = stroke(cap, C_ACC, 0.35)

local panel = Instance.new("Frame")
panel.Name = "Panel"
panel.Size = UDim2.fromOffset(500, 400)
panel.Position = UDim2.fromOffset(40, 100)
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
title.BackgroundTransparency, title.Text, title.TextColor3, title.TextSize = 1, "StOriel Missing · 缺口协议抓包", C_ACC, 13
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
guide.Size = UDim2.new(1, -24, 0, 92)
guide.BackgroundColor3, guide.BorderSizePixel = C_BG, 0
guide.TextColor3, guide.TextSize, guide.Font = Color3.fromRGB(255, 220, 180), 11, Enum.Font.Code
guide.TextXAlignment, guide.TextYAlignment, guide.TextWrapped = Enum.TextXAlignment.Left, Enum.TextYAlignment.Top, true
guide.Text = table.concat({
    "只抓缺口 + 新协议, 每条带调用者(脚本:行), 面板可复制生成代码:",
    "MISS: handcuff / hackingMinigame / hideCharacterLocation / talkToMission /",
    "      takeDamage / questCompleted / questFastTravel / toolGrip / modifyInventory /",
    "      propertyListener / equipItem / bullet / damage / ragdoll / ChangeMoney(整条)",
    "NEW: 已知名单外的 verb   NEWR: 没见过名字的 remote   (模式: 缺口 / 全抓)",
    "出站+入站+InvokeServer返回值 都抓; 抓完点「落盘」/「复制代码」发我",
}, "\n")
guide.Parent = panel
corner(guide, 6)

local preview = Instance.new("TextLabel")
preview.Position = UDim2.fromOffset(12, 148)
preview.Size = UDim2.new(1, -24, 1, -198)
preview.BackgroundColor3, preview.BorderSizePixel = Color3.fromRGB(12, 12, 16), 0
preview.TextColor3, preview.TextSize, preview.Font = Color3.fromRGB(210, 214, 225), 11, Enum.Font.Code
preview.TextXAlignment, preview.TextYAlignment, preview.TextWrapped = Enum.TextXAlignment.Left, Enum.TextYAlignment.Top, true
preview.Text, preview.Parent = "(还没有捕获; 按上面清单做动作)", panel
corner(preview, 6)

local btnRec, btnFlush, btnCopy, btnClear, btnMode, btnStop
btnRec = mkButton(panel, "● 记录", function() end)
btnRec.Position, btnRec.Size = UDim2.fromOffset(12, 366), UDim2.fromOffset(76, 26)
btnFlush = mkButton(panel, "落盘", function() end)
btnFlush.Position, btnFlush.Size = UDim2.fromOffset(94, 366), UDim2.fromOffset(60, 26)
btnCopy = mkButton(panel, "复制代码", function() end)
btnCopy.Position, btnCopy.Size = UDim2.fromOffset(160, 366), UDim2.fromOffset(86, 26)
btnClear = mkButton(panel, "清空", function() end)
btnClear.Position, btnClear.Size = UDim2.fromOffset(252, 366), UDim2.fromOffset(60, 26)
btnMode = mkButton(panel, "模式:缺口", function() end)
btnMode.Position, btnMode.Size = UDim2.fromOffset(318, 366), UDim2.fromOffset(90, 26)
btnStop = mkButton(panel, "卸载", function() end)
btnStop.Position, btnStop.Size = UDim2.fromOffset(414, 366), UDim2.fromOffset(64, 26)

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
    btnMode.Text = ST.allMode and "模式:全抓" or "模式:缺口"
    paintBtn(btnMode, ST.allMode)
end

local function buildCodeText()
    local parts = { CODE_HEAD }
    for i = 1, #CODE do parts[#parts + 1] = CODE[i] end
    if #CODE == 0 then parts[#parts + 1] = "-- (还没有抓到可生成的调用)" end
    return table.concat(parts, "\n\n")
end

btnRec.MouseButton1Click:Connect(function() ST.rec = not ST.rec refreshBtns() end)
btnFlush.MouseButton1Click:Connect(function()
    fileFlush()
    if codePath and FS.write then pcall(FS.write, codePath, buildCodeText()) end
    flushSummary(true)
    dirty = true
end)
btnCopy.MouseButton1Click:Connect(function()
    local text = buildCodeText()
    if type(setclipboard) == "function" then
        local okc = pcall(setclipboard, text)
        pcall(function()
            if okc then print("[Missing] 已复制生成代码 (" .. #CODE .. " 段) 到剪贴板")
            else warn("[Missing] 剪贴板不可用, 看 " .. tostring(codePath)) end
        end)
    else
        warn("[Missing] 执行器没有 setclipboard, 代码已写 " .. tostring(codePath))
    end
end)
btnClear.MouseButton1Click:Connect(function()
    for i = #BUF, 1, -1 do BUF[i] = nil end
    STAT.hits, STAT.dropped, STAT.skipped, STAT.outN, STAT.inN, STAT.retN, STAT.miss, STAT.new, STAT.newr = 0, 0, 0, 0, 0, 0, 0, 0, 0
    for k in pairs(seenAt) do seenAt[k] = nil end
    for k in pairs(keyCount) do keyCount[k] = nil end
    for k in pairs(sigCount) do sigCount[k] = nil end
    for k in pairs(VERB_CNT) do VERB_CNT[k] = nil end
    summaryDirty = true
    for i = #CODE, 1, -1 do CODE[i] = nil end
    if ST.rec and ST.fileOn then
        fileQueue("-- [MARK] " .. os.date("%H:%M:%S") .. " 清空(之后的动作都在下面) 模式=" .. (ST.allMode and "全抓" or "缺口"))
        fileFlush()
    end
    dirty = true
end)
btnMode.MouseButton1Click:Connect(function()
    ST.allMode = not ST.allMode
    refreshBtns()
    dirty = true
end)
btnStop.MouseButton1Click:Connect(function()
    pcall(function() _G.StOrielMissing.destroy() end)
end)
refreshBtns()

-- ================= 渲染循环 =================
local lastCap, lastWarn, lastSummary, lastFlush, lastGc = "", 0, 0, 0, 0
task.spawn(function()
    while running do
        task.wait(0.15)
        local ok, err = pcall(function()
            local capText = (ST.rec and "◈ MISS " or "◇ MISS ") .. tostring(STAT.hits)
            if capText ~= lastCap then
                lastCap = capText
                cap.Text = capText
                cap.TextColor3 = ST.rec and C_ACC or Color3.fromRGB(150, 150, 165)
            end
            if #FILE.pending > 0 then fileFlush() end
            if ST.rec and os.clock() - lastFlush > 4 and #CODE > 0 then
                lastFlush = os.clock()
                if codePath and FS.write then pcall(FS.write, codePath, buildCodeText()) end
            end
            if os.clock() - lastSummary > 2 then
                lastSummary = os.clock()
                if summaryDirty then flushSummary() end
            end
            local nowc = os.clock()
            if nowc - lastGc > 10 then
                lastGc = nowc
                for k, t in pairs(seenAt) do if nowc - t > 20 then seenAt[k] = nil end end
            end
            local st = string.format("出%d 入%d 返%d | 缺%d 新%d 新R%d 跳%d 错%d",
                STAT.outN, STAT.inN, STAT.retN, STAT.miss, STAT.new, STAT.newr, STAT.skipped, hookErrs)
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
                warn("[Missing] render: " .. tostring(err))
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
    stat = STAT,
    code = CODE,
    file = FILE,
    flush = fileFlush,
    copyCode = function() return buildCodeText() end,
    destroy = function()
        if not running then return end
        running = false
        alive = false
        fileFlush()
        if codePath and FS.write then pcall(FS.write, codePath, buildCodeText()) end
        flushSummary(true)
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
        if _G.StOrielMissing == API then _G.StOrielMissing = nil end
        if type(getgenv) == "function" then
            pcall(function()
                local g = getgenv()
                if g.StOrielMissing == API then
                    g.StOrielMissing = nil
                    g.StOrielMissingStatus = nil
                    g.StOrielMissingStop = nil
                end
            end)
        end
    end,
}

_G.StOrielMissing = API
if type(getgenv) == "function" then
    pcall(function()
        local g = getgenv()
        g.StOrielMissing = API
        g.StOrielMissingStatus = function()
            return {
                hits = STAT.hits, outN = STAT.outN, inN = STAT.inN, retN = STAT.retN,
                miss = STAT.miss, new = STAT.new, newr = STAT.newr,
                skipped = STAT.skipped, dropped = STAT.dropped,
                path = FILE.path, codePath = codePath, verbPath = verbPath,
                wrote = FILE.wrote, ready = FILE.ready, errCount = FILE.errCount,
                rec = ST.rec, allMode = ST.allMode, errs = hookErrs, remotes = #evList, code = #CODE,
            }
        end
        g.StOrielMissingStop = function()
            pcall(function() API.destroy() end)
            return true
        end
    end)
end

print(string.format("[Missing] 就绪 v1.2(缺口专项+调用者+生成代码), hook=%s, remote=%d, 文件=%s, 反作弊绕过=%s",
    tostring(hookOK), #evList,
    tostring(FILE.path or ("失败: " .. tostring(FILE.lastErr))), tostring(__stealthState)))
