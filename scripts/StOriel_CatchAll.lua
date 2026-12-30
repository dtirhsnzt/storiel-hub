--[[
    StOriel CatchAll v2 · 圣奥里 (StOriel) 全量抓包器 —— 没抓过的碰到什么抓什么
    ------------------------------------------------------------
    抓的东西 (所有 remote, 不挑 remote):
      - FireServer / InvokeServer 出站 + InvokeServer 返回值
      - 所有 RemoteEvent / UnreliableRemoteEvent 的 OnClientEvent 入站
      - 运行中新出现的 remote (game.DescendantAdded) 自动纳入
    v2: 自动跳过已经抓过的协议 (复用 Probe v11 的 KNOWN_VERBS / KNOWN_LABELS / KNOWN_NOISE):
      - 名单里已确认的 verb (charRot/charPivotTo/bullet/interacted/... 100+ 个) 不抓
      - AccessData 整条 remote 不抓; ReportGoogleAnalyticsEvent / HandshakeSystem 噪声不抓
      - 名单外的 (新 verb / 没见过的 remote) 全部照抓, 不去重, 不怕漏
      - 面板「跳已抓:开/关」关掉后 = 真·全抓(什么都写)
    输出:
      抓包数据/StOriel_all.log        每次启动清空; 单卷超 4MB 自动分卷 _2.log / _3.log ...
      抓包数据/StOriel_all_verbs.txt  汇总: 抓到的 remote:method:verb 次数 (1s 刷新)
    自带反作弊绕过 (自动加载 Stealth)
    卸载: _G.StOrielCatchAll.destroy()
]]

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")

-- 重复执行先卸旧实例
pcall(function()
    if type(getgenv) == "function" then
        local old = getgenv().StOrielCatchAll
        if type(old) == "table" and type(old.destroy) == "function" then old.destroy() end
    end
end)
do
    local old = rawget(_G, "StOrielCatchAll")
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
    maxSample   = 800,                  -- 单行参数串最多 800 字符
    maxLine     = 1000,
    maxFileBytes = 4 * 1024 * 1024,     -- 单卷 4MB, 超了自动分卷
    chunk       = 60000,
    queueCap    = 4000,                 -- 待写队列上限 (超了丢最旧, 计数)
    showLines   = 12,
    bufCap      = 200,
    skipKnown   = true,                 -- v2: 跳过已抓过的协议 (KNOWN 名单); false = 全都抓
    logPaths    = {
        "抓包数据/StOriel_all.log",
        "StOriel_all.log",
        "Delta/Workspace/抓包数据/StOriel_all.log",
        "/sdcard/Delta/Workspace/抓包数据/StOriel_all.log",
        "/storage/emulated/0/Delta/Workspace/抓包数据/StOriel_all.log",
    },
}

local ST = { rec = true, fileOn = true }

-- ================= 已抓过的协议 (自动跳过; 名单同 Probe v11 的实测汇总) =================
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
        "wantedPointsReason", "ELS", "platform", "focusCamera", "stopRefuel",
    },
    PlayerFunc = {
        "enterVehicle", "entranceOpenAndClose", "equipSpecialItem", "hackingMinigame",
        "handcuff", "hideCharacterLocation", "isPlayersVehicleBeingTowed",
        "isPlayersVehicleStolen", "miniGolf", "moveVehicleInsideOutside", "readData",
        "readTextFilterResult", "selectiveObjReplicaSystem", "talkToMission",
        "getTrackedPrompts", "firstTimeSpawn", "stopRespawnCharacter", "sit", "refuel",
    },
    UnreliableEvent = { "charRot" },
}
local KNOWN_LABELS = { AccessData = true }
local KNOWN_NOISE = { "ReportGoogleAnalyticsEvent", "HandshakeSystem" }

local KNOWN = {}
for label, list in pairs(KNOWN_VERBS) do
    local set = {}
    for _, v in ipairs(list) do set[v] = true end
    KNOWN[label] = set
end

local function remoteSkipped(label, name)
    if KNOWN_LABELS[label] or KNOWN_LABELS[name] then return true end
    for _, kw in ipairs(KNOWN_NOISE) do
        if (type(label) == "string" and label:find(kw, 1, true)) then return true end
        if (type(name) == "string" and name:find(kw, 1, true)) then return true end
    end
    return false
end

local function verbKnown(label, name, verb)
    if type(verb) ~= "string" then return false end
    local set = KNOWN[name]
    if set and set[verb] then return true end
    set = KNOWN[label]
    if set and set[verb] then return true end
    return false
end

local BUF = {}
local STAT = { hits = 0, outN = 0, inN = 0, retN = 0, droppedFile = 0 }
local dirty = true

-- ================= 文件 / 分卷 =================
local FILE = { base = nil, path = nil, seq = 1, wrote = 0, pending = {}, errCount = 0, lastErr = nil, ready = false, dropped = 0 }
local SUMMARY = {}
local summaryDirty = false
local summaryAt = -1e9

local function ensureDir(p)
    local dir = tostring(p):match("^(.*)/[^/]+$")
    if not dir or dir == "" then return end
    if type(isfolder) == "function" and not isfolder(dir) then
        if type(makefolder) == "function" then pcall(makefolder, dir) end
    end
end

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
        if #old > CFG.maxFileBytes * 2 then old = "" end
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

local function pickBase()
    for _, p in ipairs(CFG.logPaths) do
        ensureDir(p)
        if fileAppend(p, "") then return p end
    end
    return nil
end

local function seqPath(seq)
    if not FILE.base then return nil end
    if seq <= 1 then return FILE.base end
    return (FILE.base:gsub("%.log$", "_" .. tostring(seq) .. ".log"))
end

local function summaryPath()
    if not FILE.base then return "StOriel_all_verbs.txt" end
    local dir = FILE.base:match("^(.*)/[^/]+$")
    if dir and dir ~= "" then return dir .. "/StOriel_all_verbs.txt" end
    return "StOriel_all_verbs.txt"
end

local function headerText(seq)
    return "-- StOriel CatchAll log " .. os.date("%Y-%m-%d %H:%M:%S") ..
        " | PlaceId=" .. tostring(game.PlaceId) .. " | 全量抓包(不过滤) 第" .. tostring(seq) .. "卷\n"
end

local function openVolume(seq)
    local p = seqPath(seq)
    if not p then return false end
    FILE.seq = seq
    FILE.path = p
    FILE.wrote = 0
    if FS.write then pcall(FS.write, p, "") end
    local okW = writeChunked(p, headerText(seq))
    FILE.ready = okW
    return okW
end

local function writeSummaryNow()
    if not summaryDirty then return end
    if not (FS.write or FS.append) then return end
    summaryDirty = false
    summaryAt = os.clock()
    local list = {}
    for k, n in pairs(SUMMARY) do list[#list + 1] = { k = k, n = n } end
    table.sort(list, function(a, b) return a.n > b.n end)
    local out = { "-- StOriel CatchAll 汇总 " .. os.date("%Y-%m-%d %H:%M:%S") .. " (按次数排序)" }
    for i, e in ipairs(list) do
        if i > 800 then out[#out + 1] = "... 还有 " .. tostring(#list - 800) .. " 项" break end
        out[#out + 1] = string.format("%6d  %s", e.n, e.k)
    end
    local txt = table.concat(out, "\n") .. "\n"
    local sp = summaryPath()
    ensureDir(sp)
    if FS.write then
        local ok = pcall(FS.write, sp, txt)
        if ok then return end
    end
    pcall(FS.append, sp, "\n" .. txt)
end

local function flush(force)
    -- 分卷 / 写入
    if #FILE.pending == 0 then
        writeSummaryNow()
        return true
    end
    if not FILE.path then return false end
    local text = table.concat(FILE.pending)
    if CFG.maxFileBytes > 0 and FILE.ready and FILE.wrote > 0
        and (FILE.wrote + #text) > CFG.maxFileBytes then
        -- 开新卷
        if openVolume(FILE.seq + 1) then
            -- 新的空文件, 继续写
        end
    end
    local okW, written = writeChunked(FILE.path, text)
    if okW then
        FILE.wrote = FILE.wrote + #text
        FILE.pending = {}
        if force then writeSummaryNow() end
        return true
    end
    FILE.errCount = FILE.errCount + 1
    if written and written > 0 then
        FILE.pending = { text:sub(written + 1) }
    end
    return false
end

local function fileQueue(line)
    if not (FS.append or FS.write or (FS.io and FS.io.open)) then return end
    FILE.pending[#FILE.pending + 1] = line .. "\n"
    if #FILE.pending > CFG.queueCap then
        -- 批量丢最旧 200 条 (单条 table.remove(1) 在 4000 队列下是 O(n^2) 会卡手机)
        local drop = math.min(200, #FILE.pending)
        for _ = 1, drop do table.remove(FILE.pending, 1) end
        STAT.droppedFile = (STAT.droppedFile or 0) + drop
    end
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

-- ================= remote 登记 =================
local targets = {}      -- [Instance] = label
local targetNames = {}  -- [Instance] = remote 名
local evList = {}       -- { remote, label, name, conn }

local function shortLabel(d)
    local p = d.Parent
    if p and p.Name == "Remote" then return d.Name end
    if p then return p.Name .. "." .. d.Name end
    return d.Name
end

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

-- ================= 统计 / 缓冲 =================
local function bumpSummary(key)
    SUMMARY[key] = (SUMMARY[key] or 0) + 1
    summaryDirty = true
end

local function pushLine(line)
    if #line > CFG.maxLine then line = line:sub(1, CFG.maxLine - 3) .. "..." end
    BUF[#BUF + 1] = line
    if #BUF > CFG.bufCap then table.remove(BUF, 1) end
    STAT.hits = STAT.hits + 1
    dirty = true
    if ST.rec and ST.fileOn then fileQueue(line) end
end

local function skippedOld(label, name, verb)
    if not CFG.skipKnown then return false end
    if remoteSkipped(label, name) then return true end
    return verbKnown(label, name, verb)
end

local function recordOut(label, name, method, args)
    if not ST.rec then return false end
    local verb = args[1]
    if skippedOld(label, name, verb) then
        STAT.skippedKnown = (STAT.skippedKnown or 0) + 1
        return false
    end
    local line = string.format("[%s] [OUT] %s:%s(%s)", os.date("%H:%M:%S"), label, method, joinArgs(args))
    STAT.outN = STAT.outN + 1
    pushLine(line)
    bumpSummary("OUT " .. label .. ":" .. method .. ":" .. (type(verb) == "string" and verb or tostring(typeof(verb))))
    return true
end

local function recordRet(label, method, args, rets)
    if not ST.rec then return end
    local verb = args[1]
    local line = string.format("[%s] [RET] %s:%s => (%s)", os.date("%H:%M:%S"), label, method, joinArgs(rets))
    STAT.retN = STAT.retN + 1
    pushLine(line)
    bumpSummary("RET " .. label .. ":" .. method .. ":" .. (type(verb) == "string" and verb or tostring(typeof(verb))))
end

local function recordIn(label, name, args)
    if not ST.rec then return end
    local verb = args[1]
    if skippedOld(label, name, verb) then
        STAT.skippedKnown = (STAT.skippedKnown or 0) + 1
        return
    end
    local line = string.format("[%s] [IN] %s(%s)", os.date("%H:%M:%S"), label, joinArgs(args))
    STAT.inN = STAT.inN + 1
    pushLine(line)
    bumpSummary("IN " .. label .. ":" .. (type(verb) == "string" and verb or tostring(typeof(verb))))
end

-- 启动: 选目录 / 清空上次 / 写头
FILE.base = pickBase()
if FILE.base then
    openVolume(1)
    ensureDir(summaryPath())
else
    warn("[CatchAll] 写文件失败: " .. tostring(FILE.lastErr))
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
                local nm = targetNames[self]
                if method == "InvokeServer" then
                    local args = table.pack(...)
                    local okH, acted = pcall(recordOut, label, nm, method, args)
                    if okH and acted then
                        local rets = table.pack(oldNamecall(self, ...))
                        pcall(recordRet, label, method, args, rets)
                        return table.unpack(rets, 1, rets.n)
                    end
                else
                    pcall(recordOut, label, nm, method, table.pack(...))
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
    if not hookOK then warn("[CatchAll] __namecall hook 没装上, 进游戏再重跑") end
end

-- ================= 入站: 所有 RemoteEvent / UnreliableRemoteEvent 都挂 =================
local inConns = {}
local connectIn
do
    local function onIn(label, name, ...)
        if not ST.rec then return end
        recordIn(label, name, table.pack(...))
    end

    connectIn = function(e)
        if not e or e.conn then return end
        local remote = e.remote
        pcall(function()
            local c = remote.OnClientEvent:Connect(function(...)
                local okL = pcall(onIn, e.label, e.name, ...)
                if not okL then hookErrs = hookErrs + 1 end
            end)
            e.conn = c
            inConns[#inConns + 1] = c
        end)
    end

    for _, e in ipairs(evList) do connectIn(e) end
end

-- 运行期新增 remote 自动登记
pcall(function()
    local c = game.DescendantAdded:Connect(function(d)
        if not running then return end
        local ent = registerRemote(d)
        if ent then connectIn(ent) end
    end)
    inConns[#inConns + 1] = c
end)

-- ================= 原生 UI =================
local C_PANEL, C_HEAD = Color3.fromRGB(24, 24, 32), Color3.fromRGB(32, 32, 42)
local C_BTN, C_ON, C_ACC, C_TXT = Color3.fromRGB(44, 44, 56), Color3.fromRGB(30, 110, 70), Color3.fromRGB(120, 220, 180), Color3.fromRGB(232, 232, 240)

local gui = Instance.new("ScreenGui")
gui.Name = "StOriel_CatchAll"
gui.ResetOnSpawn = false
gui.DisplayOrder = 997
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
        if not ok then warn("[CatchAll] " .. tostring(err)) end
    end)
    return b
end

local togglePanel
local cap = Instance.new("TextButton")
cap.Name = "Capsule"
cap.Size = UDim2.fromOffset(138, 36)
cap.Position = UDim2.fromOffset(230, 104)
cap.BackgroundColor3, cap.BorderSizePixel, cap.AutoButtonColor = C_PANEL, 0, false
cap.Text, cap.TextColor3, cap.TextSize = "◎ ALL 0", C_ACC, 13
cap.Font, cap.ClipsDescendants, cap.Parent = Enum.Font.GothamBold, true, gui
corner(cap, 18)
local capStroke = stroke(cap, C_ACC, 0.35)

local panel = Instance.new("Frame")
panel.Name = "Panel"
panel.Size = UDim2.fromOffset(470, 390)
panel.Position = UDim2.fromOffset(40, 150)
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
title.BackgroundTransparency, title.Text, title.TextColor3, title.TextSize = 1, "StOriel CatchAll · 全量抓包(不过滤/不去重)", C_ACC, 13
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
guide.Size = UDim2.new(1, -24, 0, 78)
guide.BackgroundColor3, guide.BorderSizePixel = Color3.fromRGB(18, 18, 24), 0
guide.TextColor3, guide.TextSize, guide.Font = Color3.fromRGB(255, 220, 180), 11, Enum.Font.Code
guide.TextXAlignment, guide.TextYAlignment, guide.TextWrapped = Enum.TextXAlignment.Left, Enum.TextYAlignment.Top, true
guide.Text = table.concat({
    "已抓过的自动跳过(Probe 的已知 verb 名单 + AccessData + 噪声 remote), 只抓没抓过的",
    "所有 remote 出站(FireServer/InvokeServer+返回值) + 所有入站事件; 新 remote 自动纳入",
    "不去重; 单卷超 4MB 自动分卷 _2.log/_3.log…; 另有 StOriel_all_verbs.txt 汇总",
    "「跳已抓:关」= 什么都抓; 抓完点「落盘」把 StOriel_all*.log + _verbs.txt 发我",
}, "\n")
guide.Parent = panel
corner(guide, 6)

local preview = Instance.new("TextLabel")
preview.Position = UDim2.fromOffset(12, 132)
preview.Size = UDim2.new(1, -24, 1, -184)
preview.BackgroundColor3, preview.BorderSizePixel = Color3.fromRGB(12, 12, 16), 0
preview.TextColor3, preview.TextSize, preview.Font = Color3.fromRGB(210, 214, 225), 11, Enum.Font.Code
preview.TextXAlignment, preview.TextYAlignment, preview.TextWrapped = Enum.TextXAlignment.Left, Enum.TextYAlignment.Top, true
preview.Text, preview.Parent = "(还没有捕获)", panel
corner(preview, 6)

local btnRec, btnFlush, btnClear, btnKnown, btnStop
btnRec = mkButton(panel, "● 记录", function() end)
btnRec.Position, btnRec.Size = UDim2.fromOffset(12, 356), UDim2.fromOffset(78, 26)
btnFlush = mkButton(panel, "落盘", function() end)
btnFlush.Position, btnFlush.Size = UDim2.fromOffset(96, 356), UDim2.fromOffset(58, 26)
btnClear = mkButton(panel, "清空", function() end)
btnClear.Position, btnClear.Size = UDim2.fromOffset(160, 356), UDim2.fromOffset(58, 26)
btnKnown = mkButton(panel, "跳已抓:开", function() end)
btnKnown.Position, btnKnown.Size = UDim2.fromOffset(224, 356), UDim2.fromOffset(108, 26)
btnStop = mkButton(panel, "卸载", function() end)
btnStop.Position, btnStop.Size = UDim2.fromOffset(338, 356), UDim2.fromOffset(70, 26)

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
    paintBtn(btnKnown, CFG.skipKnown)
    btnKnown.Text = CFG.skipKnown and "跳已抓:开" or "跳已抓:关"
end

btnRec.MouseButton1Click:Connect(function() ST.rec = not ST.rec refreshBtns() end)
btnFlush.MouseButton1Click:Connect(function() flush(true) dirty = true end)
btnClear.MouseButton1Click:Connect(function()
    for i = #BUF, 1, -1 do BUF[i] = nil end
    STAT.hits, STAT.outN, STAT.inN, STAT.retN, STAT.droppedFile = 0, 0, 0, 0, 0
    STAT.skippedKnown = 0
    for k in pairs(SUMMARY) do SUMMARY[k] = nil end
    summaryDirty = true
    dirty = true
end)
btnKnown.MouseButton1Click:Connect(function() CFG.skipKnown = not CFG.skipKnown refreshBtns() end)
btnStop.MouseButton1Click:Connect(function()
    pcall(function() _G.StOrielCatchAll.destroy() end)
end)
refreshBtns()

-- ================= 主循环: 定时落盘 + 刷新 UI =================
local lastCap, lastWarn, lastFlush = "", 0, 0
task.spawn(function()
    while running do
        task.wait(0.2)
        local ok, err = pcall(function()
            -- 定时写盘(异步于 hook, 不卡调用)
            if #FILE.pending > 0 and (os.clock() - lastFlush) > 0.18 then
                lastFlush = os.clock()
                flush(false)
            end
            if summaryDirty and (os.clock() - summaryAt) > 1.0 then writeSummaryNow() end

            local stx = string.format("◎ ALL %d", STAT.hits)
            if stx ~= lastCap then
                lastCap = stx
                cap.Text = stx
            end
            local fst
            if not (FS.append or FS.write or (FS.io and FS.io.open)) then fst = "无文件API"
            elseif not FILE.ready then fst = "文件失败"
            elseif ST.fileOn then fst = "卷" .. tostring(FILE.seq) .. " 写" .. tostring(FILE.wrote) .. "B"
            else fst = "文件关" end
            if (STAT.droppedFile or 0) > 0 then fst = fst .. " 队丢" .. tostring(STAT.droppedFile) end
            if FILE.errCount > 0 then fst = fst .. " 错" .. FILE.errCount end
            local st = string.format("出%d 入%d 返%d 跳旧%d 待%d | %s", STAT.outN, STAT.inN, STAT.retN,
                STAT.skippedKnown or 0, #FILE.pending, fst)
            if status.Text ~= st then status.Text = st end

            if not dirty or not panel.Visible then return end
            dirty = false
            local shown, n = {}, 0
            for i = #BUF, 1, -1 do
                n = n + 1
                if n > CFG.showLines then break end
                shown[#shown + 1] = BUF[i]
            end
            local out = {}
            for i = #shown, 1, -1 do out[#out + 1] = shown[i] end
            if #out == 0 then preview.Text = "(还没有捕获; 在游戏里随便做点什么都会被抓)"
            else preview.Text = table.concat(out, "\n") end
        end)
        if not ok and err then
            local w = os.clock()
            if w - lastWarn > 5 then
                lastWarn = w
                warn("[CatchAll] loop: " .. tostring(err))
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
    summary = SUMMARY,
    togglePanel = togglePanel,
    flush = function() flush(true) end,
    destroy = function()
        if not running then return end
        running = false
        alive = false
        pcall(function() flush(true) end)
        pcall(function() writeSummaryNow() end)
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
        if _G.StOrielCatchAll == API then _G.StOrielCatchAll = nil end
        if type(getgenv) == "function" then
            pcall(function()
                local g = getgenv()
                if g.StOrielCatchAll == API then
                    g.StOrielCatchAll = nil
                    g.StOrielCatchAllStatus = nil
                    g.StOrielCatchAllStop = nil
                end
            end)
        end
    end,
}

_G.StOrielCatchAll = API
if type(getgenv) == "function" then
    pcall(function()
        local g = getgenv()
        g.StOrielCatchAll = API
        g.StOrielCatchAllStatus = function()
            return {
                hits = STAT.hits, out = STAT.outN, inn = STAT.inN, ret = STAT.retN,
                pending = #FILE.pending, seq = FILE.seq, wrote = FILE.wrote,
                path = FILE.path, errs = FILE.errCount, dropped = STAT.droppedFile,
                skipped = STAT.skippedKnown or 0, verbs = SUMMARY, rec = ST.rec,
            }
        end
        g.StOrielCatchAllStop = function()
            pcall(function() API.destroy() end)
            return true
        end
    end)
end

print(string.format("[CatchAll] 就绪 v2 全量抓包(跳过已抓的, 只抓没见过) hook=%s remote=%d 文件=%s 反作弊绕过=%s",
    tostring(hookOK), #evList, tostring(FILE.path or ("失败: " .. tostring(FILE.lastErr))), tostring(__stealthState)))
