--[[
    StOriel Probe v11 · 圣奥里 (StOriel) 抓包器 · 原生 UI (不依赖任何 UI 库) · 自带反作弊绕过 · 自动排除旧数据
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
    v9 新增: 启动时自动加载 StOriel_Stealth(反作弊绕过层), 已加载则复用; 可用 StOrielCaptureCfg 关闭/改地址
    v10 新增: 已抓过的 verb / 噪声 remote(HandshakeSystem) 自动排除更彻底 —— 已知 verb 首次出现只记基线
             不写文件, 只有参数形状真的变了才写一行 [SHAPE]; 面板/文件都不再出现已抓过的原始协议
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
        -- 12-27 21:39~21:54 实测补抓
        "platform", "focusCamera", "stopRefuel",
    },
    PlayerFunc = {
        "enterVehicle", "entranceOpenAndClose", "equipSpecialItem", "hackingMinigame",
        "handcuff", "hideCharacterLocation", "isPlayersVehicleBeingTowed",
        "isPlayersVehicleStolen", "miniGolf", "moveVehicleInsideOutside", "readData",
        "readTextFilterResult", "selectiveObjReplicaSystem", "talkToMission",
        -- 12-27 21:39~21:54 实测补抓
        "getTrackedPrompts", "firstTimeSpawn", "stopRespawnCharacter", "sit", "refuel",
    },
    UnreliableEvent = { "charRot" },
}

-- 整条 remote 都算已抓
local KNOWN_LABELS = {
    AccessData = true,
}

-- 名字含这些子串的 remote 也跳过 (纯报错/握手噪声, 无功能价值)
local KNOWN_NOISE = { "ReportGoogleAnalyticsEvent", "HandshakeSystem" }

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
local shapeBase = {}  -- [key] = 首次见到的基线签名(只存不写, 排除已抓过的数据)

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
    -- 首次见到: 只记基线, 不写文件/面板(已抓过的数据自动排除)
    if shapeBase[key] == nil then
        shapeBase[key] = sig
        shapeSig[key] = sig
        return false
    end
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

print("[Probe] 就绪 v11(含形状通道 + 自动 Stealth + 旧数据排除), hook=" .. tostring(hookOK) .. ", remote=" .. tostring(#evList) .. 
    ", 文件=" .. tostring(FILE.path or ("失败: " .. tostring(FILE.lastErr))) ..
    ", 反作弊绕过=" .. tostring(__stealthState))
