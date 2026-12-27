--[[
    StOriel Focus v4 · 圣奥里 (StOriel) 定向抓包器（只抓新功能还缺的协议，自带反作弊绕过，自动排除旧数据）
    已抓过的 verb 不再记录；只记三类:
      1) ChangeMoney 整条 remote 的所有调用            (商店 / 买卖: 至今 0 条调用)
      2) FOCUS 表内的 verb 全参数样本                  (v7 新功能用到的已知 verb:
            combatMode / wantedPointsReason / bullet / damage / takeDamage /
            modifyInventory / propertyListener / vehicle /
            hideCharacterLocation / handcuff / hackingMinigame / enterVehicle)
      3) 不在 KNOWN 表里的新 verb 或新 remote          (真正没见过的协议)
    写入: 抓包数据/StOriel_focus.log (追加, 多路径回退), 面板显示最近行
    胶囊: 拖动移位, 单击展开/收起; 标题栏拖动面板
    用法: 进游戏跑本脚本 → 按面板清单动作 → 「落盘」→ 把 log 发出来
    v2 修复: hook 安装前校验 __namecall + hookmetamethod 兜底; 不再用 checkcaller 跳过执行器
             线程(否则 Hub 新功能按钮发出的 combatMode/hideCharacterLocation 等全被抓包器漏掉);
             RET 行改走统一缓冲(受 maxBuf 限制且会触发重绘); 完整 label 精确判定; 分块写失败
             保留未写尾段; API 闭包自引用作用域修正; 销毁只清仍指向自己的全局
    v3 新增: 启动时自动加载 StOriel_Stealth(反作弊绕过层), 已加载则复用; 可用 StOrielCaptureCfg 关闭/改地址
    v4 新增: 自动排除已抓过/没用的数据 —— 同 key 同参数形状最多记 3 条样本, 超出的自动跳过;
             HandshakeSystem 等噪声 remote 一并排除; 只留 FOCUS/SPECIAL/新 verb/新 remote
    卸载: _G.StOrielFocus.destroy()
]]

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")

-- 重复执行先卸旧实例 (_G 与 getgenv 都查, 兼容应急实例)
pcall(function()
    if type(getgenv) == "function" then
        local old = getgenv().StOrielFocus
        if type(old) == "table" and type(old.destroy) == "function" then old.destroy() end
    end
end)
local oldG = rawget(_G, "StOrielFocus")
if type(oldG) == "table" and type(oldG.destroy) == "function" then pcall(oldG.destroy) end

-- ================= 反作弊绕过 (Stealth) 自动加载 =================
-- 抓包前先把圣奥里反作弊绕过层装上(吞上报/限频/传送拆段/告警静默), 已有则直接复用
-- 可通过 getgenv().StOrielCaptureCfg = { loadStealth = false, stealthUrl = "..." } 覆盖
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
    dedupGap   = 0.35,   -- 同 key 去重窗口
    maxPerKey  = 40,     -- 同 key 每次运行最多记多少条硬上限
    maxPerSig  = 3,      -- 同 key 同参数形状最多记几条(自动排除重复数据)
    chunk      = 60000,
    maxSample  = 420,
    logPaths   = {
        "抓包数据/StOriel_focus.log",
        "StOriel_focus.log",
        "Delta/Workspace/抓包数据/StOriel_focus.log",
        "/sdcard/Delta/Workspace/抓包数据/StOriel_focus.log",
        "/storage/emulated/0/Delta/Workspace/抓包数据/StOriel_focus.log",
    },
}

local ST = {
    rec    = true,
    fileOn = true,
}

-- ================= 已抓过的 verb（不重复抓） =================
-- 来源同 Probe：12-22 ~ 12-26 全部抓包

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

local KNOWN_LABELS = { AccessData = true }   -- 整条 remote 已抓过
local KNOWN_NOISE = { "ReportGoogleAnalyticsEvent", "HandshakeSystem" }   -- 噪声握手不上报

-- 本次要补的样本: 已知 verb 但参数需要实测确认（已抓过且确认过的不列）
local FOCUS = {
    PlayerEvent = {
        combatMode = true,          -- 战斗姿态 v6 新按钮
        wantedPointsReason = true,  -- 自动清零通缉
        bullet = true,              -- 自动开火
        damage = true,              -- 自动瞄准命中
        takeDamage = true,          -- 拦截伤害
        modifyInventory = true,     -- 自动吃 / 弹药
        propertyListener = true,    -- 补油 / 弹药同步
        vehicle = true,             -- 档位锁
    },
    PlayerFunc = {
        hideCharacterLocation = true, -- 隐藏位置 v6 新按钮
        handcuff = true,              -- 自动解铐
        hackingMinigame = true,       -- ATM / 开门小游戏
        enterVehicle = true,          -- 上载具
    },
}

-- 整条 remote 都记的目标（商店/交易: 目前 0 条调用）
local SPECIAL_REMOTES = { ChangeMoney = true }

local KNOWN = {}
for label, list in pairs(KNOWN_VERBS) do
    local set = {}
    for _, v in ipairs(list) do set[v] = true end
    KNOWN[label] = set
end

-- ================= 目标 remote 收集 =================

local targets = {}   -- [Instance] = label
local evList = {}    -- 需要挂 OnClientEvent 的: ChangeMoney + 非 PE/UE/AD 的 RemoteEvent

local function shortLabel(d)
    local p = d.Parent
    if p and p.Name == "Remote" then return d.Name end
    if p then return p.Name .. "." .. d.Name end
    return d.Name
end

local function collect()
    for _, d in ipairs(RS:GetDescendants()) do
        local cn = d.ClassName
        if cn == "RemoteEvent" or cn == "RemoteFunction" or cn == "UnreliableRemoteEvent" then
            local label = shortLabel(d)
            targets[d] = label
            if (cn == "RemoteEvent" or cn == "UnreliableRemoteEvent")
                and not KNOWN_LABELS[label] then
                evList[#evList + 1] = { remote = d, label = label }
            end
        end
    end
end
collect()

-- 只给"整条 remote 要抓"或"新 remote"挂 IN 监听, PE/UE 的 IN 全是已知噪声
local function wantIN(label)
    if SPECIAL_REMOTES[label] then return true end
    if KNOWN_LABELS[label] then return false end
    if label == "PlayerEvent" or label == "PlayerFunc" or label == "UnreliableEvent" then return false end
    for _, s in ipairs(KNOWN_NOISE) do
        if label:find(s, 1, true) then return false end
    end
    return true
end

-- ================= 判定 =================

-- 返回: SPECIAL(ChangeMoney) / FOCUS(目标verb) / NEWV(新verb) / NEWR(新remote) / nil(已抓过, 不记)
local function decide(label, verb)
    if SPECIAL_REMOTES[label] then return "SPECIAL" end
    if KNOWN_LABELS[label] then return nil end
    for _, s in ipairs(KNOWN_NOISE) do
        if label:find(s, 1, true) then return nil end
    end
    local fset = FOCUS[label]
    if fset and type(verb) == "string" and fset[verb] then return "FOCUS" end
    local kset = KNOWN[label]
    if not kset then
        if label == "PlayerEvent" or label == "PlayerFunc" or label == "UnreliableEvent" then
            return nil   -- 这三个 remote 的未知 label 形态不会出现, 保守跳过; 嵌套新 remote 走 NEWR
        end
        return "NEWR"
    end
    if type(verb) == "string" and kset[verb] then return nil end   -- 已知且非 FOCUS: 不重复抓
    return "NEWV"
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
    local s = table.concat(parts, ", ")
    if #s > CFG.maxSample then s = s:sub(1, CFG.maxSample - 3) .. "..." end
    return s
end

-- ================= 写文件 (多路径 + 分块 + 三级兜底) =================

local FILE = {
    path     = nil,
    maxBytes = 2 * 1024 * 1024,
    pending  = {},
    wrote    = 0,
    errCount = 0,
    lastErr  = nil,
    ready    = false,
}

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
    if #FILE.pending >= 15 then fileFlush() end
end

do
    FILE.path = pickPath()
    if FILE.path then
        local head = "-- StOriel Focus log " .. os.date("%Y-%m-%d %H:%M:%S") ..
            " | PlaceId=" .. tostring(game.PlaceId) .. "\n"
        FILE.ready = writeChunked(FILE.path, head)
    end
    if not FILE.ready then
        warn("[Focus] 写文件失败: " .. tostring(FILE.lastErr))
    end
end

-- ================= 缓冲 / 记录 =================

local BUF = {}
local STAT = { hits = 0, skipped = 0, dropped = 0, byKind = { SPECIAL = 0, FOCUS = 0, NEWV = 0, NEWR = 0 } }
local dirty = true

local seenAt, keyCount = {}, {}
local sigCount = {}   -- [key|sig] = 已记录次数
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
local function sigDup(key, args)
    local ck = tostring(key) .. "|" .. argsSig(args)
    local n = (sigCount[ck] or 0) + 1
    if n > CFG.maxPerSig then
        STAT.skipped = STAT.skipped + 1
        return true
    end
    sigCount[ck] = n
    return false
end
local function dup(key)
    local now = os.clock()
    local last = seenAt[key]
    if last and now - last < CFG.dedupGap then
        STAT.skipped = STAT.skipped + 1
        return true
    end
    seenAt[key] = now
    local n = (keyCount[key] or 0) + 1
    if n > CFG.maxPerKey then
        STAT.skipped = STAT.skipped + 1
        return true
    end
    keyCount[key] = n
    return false
end

local function pushBuf(line)
    BUF[#BUF + 1] = { line = line, lower = line:lower() }
    if #BUF > CFG.maxBuf then
        table.remove(BUF, 1)
        STAT.dropped = STAT.dropped + 1
    end
    dirty = true
end

local function addLine(kind, dir, label, method, args)
    local head = label
    if method then head = label .. ":" .. method end
    local line = string.format("[%s] [%s] %s %s(%s)",
        os.date("%H:%M:%S"), kind, dir, head, joinArgs(args))
    if #line > 700 then line = line:sub(1, 697) .. "..." end
    pushBuf(line)
    STAT.hits = STAT.hits + 1
    STAT.byKind[kind] = (STAT.byKind[kind] or 0) + 1
    dirty = true
    if ST.rec and ST.fileOn then
        fileQueue(line)
    end
end

-- ================= hook =================

local oldNamecall, hookedNamecall = nil, nil
local hookOK, alive = false, true
local hookErrs = 0
local running = true       -- 提前声明, 应急/正常 destroy 都能停掉渲染循环
local gui, uiConns         -- UI 构建中途报错也能收尾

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
            local kind = decide(label, args[1])
            if kind and ST.rec then
                local key = label .. ":" .. method .. ":" .. tostring(args[1])
                if not dup(key) and not sigDup(key, args) and hookErrs < 100 then
                    local okA = pcall(addLine, kind, "OUT", label, method, args)
                    if not okA then hookErrs = hookErrs + 1 end
                    if method == "InvokeServer" then
                        local rets = table.pack(oldNamecall(self, ...))
                        if ST.fileOn and hookErrs < 100 then
                            local okR = pcall(function()
                                local retLine = string.format("[%s] [%s] RET %s:%s(%s) -> (%s)",
                                    os.date("%H:%M:%S"), kind, label, method,
                                    tostring(args[1]), joinArgs(rets))
                                if ST.rec then
                                    pushBuf(retLine)
                                    fileQueue(retLine)
                                end
                            end)
                            if not okR then hookErrs = hookErrs + 1 end
                        end
                        return table.unpack(rets, 1, rets.n)
                    end
                end
            end
            if method == "InvokeServer" then
                local rets = table.pack(oldNamecall(self, ...))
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
            warn("[Focus] hookmetamethod 失败: " .. tostring(old))
        end
    end
    if not hookOK then warn("[Focus] __namecall hook 没装上: 出站抓不到, 只剩入站") end
end

-- IN 监听
local inConns = {}
for _, e in ipairs(evList) do
    if wantIN(e.label) then
        pcall(function()
            inConns[#inConns + 1] = e.remote.OnClientEvent:Connect(function(...)
                if not ST.rec then return end
                local label = e.label
                local kind = decide(label, nil)
                if not kind then return end
                local args = table.pack(...)
                local inKey = "IN:" .. label .. ":" .. tostring(args[1])
                if dup(inKey) or sigDup(inKey, args) then return end
                local okA = pcall(addLine, kind, "IN", label, nil, args)
                if not okA and hookErrs < 100 then hookErrs = hookErrs + 1 end
            end)
        end)
    end
end

-- 启动中途出错(UI 构建异常等)时的应急出口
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
            if _G.StOrielFocus == EM then _G.StOrielFocus = nil end
            if type(getgenv) == "function" then
                pcall(function()
                    local g = getgenv()
                    if g.StOrielFocus == EM then
                        g.StOrielFocus = nil
                        g.StOrielFocusStatus = nil
                        g.StOrielFocusStop = nil
                    end
                end)
            end
        end,
    }
    _G.StOrielFocus = EM
    if type(getgenv) == "function" then
        pcall(function() getgenv().StOrielFocus = EM end)
    end
end

-- ================= 原生 UI =================

local C_BG    = Color3.fromRGB(18, 18, 24)
local C_PANEL = Color3.fromRGB(24, 24, 32)
local C_HEAD  = Color3.fromRGB(32, 32, 42)
local C_BTN   = Color3.fromRGB(44, 44, 56)
local C_ON    = Color3.fromRGB(30, 110, 70)
local C_ACC   = Color3.fromRGB(255, 200, 80)
local C_TXT   = Color3.fromRGB(232, 232, 240)

gui = Instance.new("ScreenGui")
gui.Name = "StOriel_Focus"
gui.ResetOnSpawn = false
gui.DisplayOrder = 997
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
local okGui = pcall(function()
    gui.Parent = (gethui and gethui()) or game:GetService("CoreGui")
end)
if not okGui or not gui.Parent then
    gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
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
    b.TextSize = 12
    b.Font = Enum.Font.GothamMedium
    b.Text = text
    b.AutoButtonColor = true
    b.TextTruncate = Enum.TextTruncate.AtEnd
    b.Parent = parent
    corner(b, 6)
    b.MouseButton1Click:Connect(function()
        local ok, err = pcall(onClick)
        if not ok then warn("[Focus] " .. tostring(err)) end
    end)
    return b
end

local togglePanel

-- 胶囊
local cap = Instance.new("TextButton")
cap.Name = "Capsule"
cap.Size = UDim2.fromOffset(120, 36)
cap.Position = UDim2.fromOffset(210, 96)
cap.BackgroundColor3 = C_PANEL
cap.BorderSizePixel = 0
cap.AutoButtonColor = false
cap.Text = "◎ FOCUS 0"
cap.TextColor3 = C_ACC
cap.TextSize = 13
cap.Font = Enum.Font.GothamBold
cap.ClipsDescendants = true
cap.Parent = gui
corner(cap, 18)
local capStroke = stroke(cap, C_ACC, 0.35)

-- 面板
local panel = Instance.new("Frame")
panel.Name = "Panel"
panel.Size = UDim2.fromOffset(470, 380)
panel.Position = UDim2.fromOffset(40, 150)
panel.BackgroundColor3 = C_PANEL
panel.BorderSizePixel = 0
panel.Visible = false
panel.Parent = gui
corner(panel, 10)
stroke(panel, C_ACC, 0.55)

local head = Instance.new("Frame")
head.Name = "Head"
head.Size = UDim2.new(1, 0, 0, 28)
head.BackgroundColor3 = C_HEAD
head.BorderSizePixel = 0
head.Parent = panel
corner(head, 10)

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -46, 1, 0)
title.Position = UDim2.fromOffset(12, 0)
title.BackgroundTransparency = 1
title.Text = "StOriel Focus · 定向抓包"
title.TextColor3 = C_ACC
title.TextSize = 13
title.Font = Enum.Font.GothamBold
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = head

local foldBtn = mkButton(head, "–", function() panel.Visible = false end)
foldBtn.Size = UDim2.fromOffset(26, 20)
foldBtn.Position = UDim2.new(1, -32, 0, 4)

local status = Instance.new("TextLabel")
status.Position = UDim2.fromOffset(12, 32)
status.Size = UDim2.new(1, -24, 0, 16)
status.BackgroundTransparency = 1
status.TextColor3 = Color3.fromRGB(190, 200, 210)
status.TextSize = 11
status.Font = Enum.Font.Code
status.TextXAlignment = Enum.TextXAlignment.Left
status.Text = "记录中"
status.Parent = panel

local guide = Instance.new("TextLabel")
guide.Position = UDim2.fromOffset(12, 50)
guide.Size = UDim2.new(1, -24, 0, 116)
guide.BackgroundColor3 = C_BG
guide.BorderSizePixel = 0
guide.TextColor3 = Color3.fromRGB(190, 225, 190)
guide.TextSize = 11
guide.Font = Enum.Font.Code
guide.TextXAlignment = Enum.TextXAlignment.Left
guide.TextYAlignment = Enum.TextYAlignment.Top
guide.TextWrapped = true
guide.Text = table.concat({
    "只抓新功能缺的协议, 已抓过的 verb 自动跳过。每项做一次就够:",
    "① 商店: 买一件 + 卖一件   (抓 ChangeMoney 整条)",
    "② ATM: 进小游戏 → 故意错 → 通关 → 存一次 → 取一次",
    "③ 枪: 打中一次 + 换弹 + 看背包弹药",
    "④ 被戴铐一次, 让通缉涨一次",
    "⑤ 载具: 油门 → 刹车 → 下车 → 加油",
    "⑥ 扩展页: 战斗姿态 / 隐藏位置按钮各点一次",
    "抓完点「落盘」, 把 抓包数据/StOriel_focus.log 发出来",
}, "\n")
guide.Parent = panel
corner(guide, 6)

local preview = Instance.new("TextLabel")
preview.Position = UDim2.fromOffset(12, 172)
preview.Size = UDim2.new(1, -24, 1, -222)
preview.BackgroundColor3 = Color3.fromRGB(12, 12, 16)
preview.BorderSizePixel = 0
preview.TextColor3 = Color3.fromRGB(210, 214, 225)
preview.TextSize = 11
preview.Font = Enum.Font.Code
preview.TextXAlignment = Enum.TextXAlignment.Left
preview.TextYAlignment = Enum.TextYAlignment.Top
preview.TextWrapped = true
preview.Text = "(还没有捕获)"
preview.Parent = panel
corner(preview, 6)

local btnRec, btnFlush, btnClear
btnRec = mkButton(panel, "● 记录", function() end)
btnRec.Position = UDim2.fromOffset(12, 346)
btnRec.Size = UDim2.fromOffset(86, 26)
btnFlush = mkButton(panel, "落盘", function() end)
btnFlush.Position = UDim2.fromOffset(104, 346)
btnFlush.Size = UDim2.fromOffset(70, 26)
btnClear = mkButton(panel, "清空列表", function() end)
btnClear.Position = UDim2.fromOffset(180, 346)
btnClear.Size = UDim2.fromOffset(86, 26)
local btnStop = mkButton(panel, "卸载 Focus", function() end)
btnStop.Position = UDim2.fromOffset(272, 346)
btnStop.Size = UDim2.fromOffset(96, 26)

-- 拖拽
local drag = nil
local function bindDrag(obj, kind)
    obj.InputBegan:Connect(function(inp)
        if inp.UserInputType == Enum.UserInputType.MouseButton1
            or inp.UserInputType == Enum.UserInputType.Touch then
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
    local pos = drag.pos
    if drag.kind == "cap" then
        cap.Position = UDim2.new(0, pos.X.Offset + d.X, 0, pos.Y.Offset + d.Y)
    else
        panel.Position = UDim2.new(0, pos.X.Offset + d.X, 0, pos.Y.Offset + d.Y)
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

function togglePanel()
    panel.Visible = not panel.Visible
    panel.BackgroundColor3 = C_PANEL
    if panel.Visible then dirty = true end
end

local function paintBtn(b, on)
    b.BackgroundColor3 = on and C_ON or C_BTN
end

local function refreshBtns()
    btnRec.Text = ST.rec and "● 记录" or "○ 记录"
    paintBtn(btnRec, ST.rec)
    paintBtn(btnFlush, ST.fileOn)
end

btnRec.MouseButton1Click:Connect(function()
    ST.rec = not ST.rec
    refreshBtns()
end)
btnFlush.MouseButton1Click:Connect(function()
    fileFlush()
    dirty = true
end)
btnClear.MouseButton1Click:Connect(function()
    for i = #BUF, 1, -1 do BUF[i] = nil end
    STAT.hits, STAT.dropped, STAT.skipped = 0, 0, 0
    for k in pairs(STAT.byKind) do STAT.byKind[k] = 0 end
    for k in pairs(seenAt) do seenAt[k] = nil end
    for k in pairs(keyCount) do keyCount[k] = nil end
    for k in pairs(sigCount) do sigCount[k] = nil end
    dirty = true
end)
btnStop.MouseButton1Click:Connect(function()
    pcall(function() _G.StOrielFocus.destroy() end)
end)

refreshBtns()

-- ================= 渲染循环 =================

local lastCap = ""
local lastGc = 0
local lastRenderWarn = 0

task.spawn(function()
    while running do
        task.wait(0.15)
        local ok, err = pcall(function()
            local capText = (ST.rec and "◎ FOCUS " or "○ FOCUS ") .. tostring(STAT.hits)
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
                for k, t in pairs(seenAt) do
                    if now - t > 20 then seenAt[k] = nil end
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
            if FILE.errCount > 0 then fst = fst .. " 错" .. FILE.errCount end
            local st = string.format("新verb%d 样本%d 跳过%d %s | %s",
                STAT.byKind.NEWV or 0, STAT.byKind.FOCUS or 0, STAT.skipped,
                STAT.byKind.SPECIAL and ("ChangeMoney " .. STAT.byKind.SPECIAL) or "ChangeMoney 0",
                fst)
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
            if #out == 0 then
                preview.Text = "(还没有捕获; 按上面清单做动作)"
            else
                preview.Text = table.concat(out, "\n")
            end
        end)
        if not ok and err then
            local wnow = os.clock()
            if wnow - lastRenderWarn > 5 then
                lastRenderWarn = wnow
                warn("[Focus] render: " .. tostring(err))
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
    targets = targets,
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
                if mt.__namecall == hookedNamecall then
                    mt.__namecall = oldNamecall
                end
                if type(setreadonly) == "function" then setreadonly(mt, true) end
            end)
            hookedNamecall = nil
        elseif type(hookmetamethod) == "function" and oldNamecall then
            pcall(function() hookmetamethod(game, "__namecall", oldNamecall) end)
        end
        pcall(function() gui:Destroy() end)
        if _G.StOrielFocus == API then _G.StOrielFocus = nil end
        if type(getgenv) == "function" then
            pcall(function()
                local g = getgenv()
                if g.StOrielFocus == API then
                    g.StOrielFocus = nil
                    g.StOrielFocusStatus = nil
                    g.StOrielFocusStop = nil
                end
            end)
        end
    end,
}

_G.StOrielFocus = API
if type(getgenv) == "function" then
    pcall(function()
        local g = getgenv()
        g.StOrielFocus = API
        g.StOrielFocusStatus = function()
            return {
                hits = STAT.hits, byKind = STAT.byKind, skipped = STAT.skipped,
                path = FILE.path, wrote = FILE.wrote, ready = FILE.ready,
                errCount = FILE.errCount, rec = ST.rec,
            }
        end
        g.StOrielFocusStop = function()
            pcall(function() API.destroy() end)
            return true
        end
    end)
end

print(string.format("[Focus] 就绪 v4(自动排除旧数据/重复形状), hook=%s, remote=%d, 文件=%s, 反作弊绕过=%s",
    tostring(hookOK), #evList,
    tostring(FILE.path or ("失败: " .. tostring(FILE.lastErr))), tostring(__stealthState)))
