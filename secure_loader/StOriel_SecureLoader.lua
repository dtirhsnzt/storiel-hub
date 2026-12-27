--[[
    xloy SecureLoader v1 · 圣奥里 (StOriel) 授权加载器 (卡密 + 设备绑定 + 服务端下发保护脚本)
    配套: worker/worker.js (Cloudflare Worker) + tools/build_secure.py (混淆打包)

    流程: 输入卡密 → POST/GET /login 校验(绑定首次设备) → 拿短期 token →
          逐个 /script 拉取服务端下发的保护脚本 → loadstring 执行 (Stealth → Hub)
    源码保护: 服务端只下发 secure_dist/ 里的混淆产物; 源码留在 worker/bundle.js 的私有仓库/部署里
    抓包: Probe/Focus 不写进主脚本, 单独执行抓包脚本; 本加载器只下发 Stealth + Hub
    界面: WindUI 窗口 xloy + 屏幕常驻可拖动胶囊(点击展开/收起) + 「关闭脚本(卸载并退出)」按钮
    卡密: CFG.api 填部署好的 Worker 地址; 也可用 getgenv().StOrielKeyCfg 覆盖
    提示: 成功 "[OK] 脚本加载成功", 失败 "[FAIL] 脚本加载失败" + 原因(WindUI Notify + 系统通知条)
    接口: getgenv().xloySecureLoader / StOrielSecureLoader
          .{ login, loadCore, loadAll, loadProbe, loadFocus, unloadAll, destroy, cfg, auth }
    卸载: getgenv().StOrielSecureLoader.destroy() 只卸本加载器界面, 已加载脚本继续跑
]]

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local StarterGui = game:GetService("StarterGui")
local HttpService = game:GetService("HttpService")

-- 重复执行先卸旧实例; 顺手关掉旧版明文 Loader 的界面, 避免两个窗口
if type(getgenv) == "function" then
    pcall(function()
        local g = getgenv()
        for _, tag in ipairs({ "StOrielSecureLoader", "xloySecureLoader", "StOrielLoader", "xloyLoader" }) do
            local old = g[tag]
            if type(old) == "table" and type(old.destroy) == "function" then pcall(old.destroy) end
        end
    end)
end
for _, tag in ipairs({ "StOrielSecureLoader", "xloySecureLoader", "StOrielLoader", "xloyLoader" }) do
    local old = rawget(_G, tag)
    if type(old) == "table" and type(old.destroy) == "function" then pcall(old.destroy) end
end

local CFG = {
    api      = "https://xloy-license.3693332036.workers.dev", -- 已部署 Worker 地址(末尾不要 /)
    key      = "",      -- 可留空(界面输入); 也可预填, 建议配合 getgenv().StOrielKeyCfg
    auto     = false,   -- true 且有 key 时, 加载完自动验证并启动 Stealth+Hub
    order    = { "stealth", "hub" },
    minLen   = 40,      -- 下发内容最短长度, 防空响应
}

do
    local ext
    if type(getgenv) == "function" then
        local ok, g = pcall(getgenv)
        if ok and type(g) == "table" then ext = g.StOrielKeyCfg end
    end
    if ext == nil then ext = rawget(_G, "StOrielKeyCfg") end
    if type(ext) == "table" then
        for k, v in pairs(ext) do CFG[k] = v end
    end
end
CFG.api = tostring(CFG.api or ""):gsub("/+$", "")
local keyInput = tostring(CFG.key or ""):gsub("%s+", ""):upper()

local FILES = {
    stealth = { name = "stealth", tag = "StOrielStealth", title = "Stealth" },
    hub     = { name = "hub",     tag = "StOrielHub",     title = "Hub" },
}
local UNLOAD_ORDER = { "hub", "stealth" }

local AUTH = { token = nil, exp = 0, plan = "", key = "" }
local ran = {}
for k in pairs(FILES) do ran[k] = false end

local function getG()
    if type(getgenv) == "function" then
        local ok, g = pcall(getgenv)
        if ok and type(g) == "table" then return g end
    end
    return _G
end

local function getApi(key)
    local f = FILES[key]
    if not f then return nil end
    local a
    pcall(function() a = getG()[f.tag] end)
    if a == nil then a = rawget(_G, f.tag) end
    if type(a) == "table" then return a end
    return nil
end

local function isRunning(key)
    return ran[key] == true and getApi(key) ~= nil
end

-- ================= 网络 / 设备标识 =================

local function urlencode(s)
    return (tostring(s):gsub("[^%w%-%._~]", function(c)
        return string.format("%%%02X", c:byte())
    end))
end

local function decodeJson(raw)
    if type(raw) ~= "string" or raw == "" then return nil, "空响应" end
    local ok, res = pcall(function() return HttpService:JSONDecode(raw) end)
    if not ok or type(res) ~= "table" then return nil, "返回不是 JSON" end
    return res
end

local function getRequestFn()
    local g = getG()
    local fn = rawget(g, "request") or rawget(_G, "request")
    if type(fn) ~= "function" and type(syn) == "table" and type(syn.request) == "function" then
        fn = syn.request
    end
    if type(fn) ~= "function" and type(http_request) == "function" then
        fn = http_request
    end
    return type(fn) == "function" and fn or nil
end

-- 优先 POST JSON (request/http_request), 没有就退回 game:HttpGet + query (所有执行器都有)
local function apiCall(path, params)
    params = params or {}
    local base = tostring(CFG.api or "")
    if base == "" or base:find("YOURNAME", 1, true) then
        return nil, "还没配置 Worker 地址(改 CFG.api 或 getgenv().StOrielKeyCfg.api)"
    end
    local req = getRequestFn()
    if req then
        local ok, res = pcall(req, {
            Url = base .. path,
            Method = "POST",
            Headers = { ["Content-Type"] = "application/json" },
            Body = HttpService:JSONEncode(params),
        })
        if ok and type(res) == "table" then
            local body = res.Body or res.body
            if type(body) == "table" then return body end
            local data, derr = decodeJson(body)
            if data then return data end
            return nil, derr or "解析失败"
        end
    end
    local q = {}
    for k, v in pairs(params) do
        q[#q + 1] = urlencode(k) .. "=" .. urlencode(v)
    end
    local url = base .. path .. (#q > 0 and ("?" .. table.concat(q, "&")) or "")
    local ok2, raw = pcall(function() return game:HttpGet(url) end)
    if not ok2 then return nil, "网络失败: " .. tostring(raw) end
    return decodeJson(raw)
end

local function rawHwid()
    local ok, v = pcall(function()
        if type(gethwid) == "function" then return gethwid() end
    end)
    if ok and type(v) == "string" and v ~= "" then return v end
    ok, v = pcall(function()
        return game:GetService("RbxAnalyticsService"):GetClientId()
    end)
    if ok and type(v) == "string" and v ~= "" then return v end
    ok, v = pcall(function()
        local g = getG()
        return g.HWID or g.hwid
    end)
    if ok and type(v) == "string" and v ~= "" then return v end
    return "unknown-device"
end

local function hash32(s)
    local h = 5381
    for i = 1, #s do
        h = (h * 33 + s:byte(i)) % 4294967296
    end
    return string.format("%08x", h)
end

local HWID = hash32(rawHwid() .. "|xloy-secure-v1")

-- ================= 授权 / 拉取 / 加载 =================

local function authSummary()
    if not AUTH.token then return "未登录" end
    local left = math.max(0, math.floor((AUTH.exp or 0) - os.time()))
    return string.format("已登录 plan=%s 令牌剩 %d 分钟", tostring(AUTH.plan ~= "" and AUTH.plan or "pro"), math.floor(left / 60))
end

local function doLogin()
    local key = tostring(keyInput or ""):gsub("%s+", ""):upper()
    keyInput = key
    if #key < 8 then
        AUTH.token, AUTH.exp = nil, 0
        return false, "先输入卡密"
    end
    local res, err = apiCall("/login", { key = key, hwid = HWID })
    if not res then
        AUTH.token, AUTH.exp = nil, 0
        return false, err or "网络失败"
    end
    if res.ok ~= true then
        AUTH.token, AUTH.exp, AUTH.plan = nil, 0, ""
        return false, tostring(res.error or "验证失败")
    end
    local token = tostring(res.token or "")
    if token == "" then return false, "服务端没返回令牌" end
    AUTH.token = token
    AUTH.exp = tonumber(res.exp) or 0
    AUTH.plan = tostring(res.plan or "pro")
    AUTH.key = key
    return true, authSummary()
end

local function destroyOne(key)
    local f = FILES[key]
    if not f then return false end
    local a = getApi(key)
    local ok = false
    if a and type(a.destroy) == "function" then ok = pcall(a.destroy) end
    ran[key] = false
    return ok
end

local function unloadAll()
    local n = 0
    for _, key in ipairs(UNLOAD_ORDER) do
        if getApi(key) ~= nil or ran[key] then
            if destroyOne(key) then n = n + 1 end
        end
    end
    return n
end

local function loadOne(key)
    local f = FILES[key]
    if not f then return false, "未知模块" end
    local res, err = apiCall("/script", { name = f.name, token = AUTH.token, hwid = HWID })
    if not res then return false, err or "拉取失败" end
    if res.ok ~= true then return false, tostring(res.error or "服务端拒绝") end
    local code = res.code
    if type(code) ~= "string" or #code < CFG.minLen then return false, "脚本内容为空" end
    if type(loadstring) ~= "function" then return false, "执行器没有 loadstring" end
    local fn, perr = loadstring(code, "=xloy_" .. f.name)
    if type(fn) ~= "function" then return false, "编译失败: " .. tostring(perr) end
    local ok, rerr = pcall(fn)
    if not ok then return false, "运行报错: " .. tostring(rerr) end
    if getApi(key) == nil then return false, "执行后没出现 " .. f.tag end
    ran[key] = true
    return true, "OK"
end

local function runSet(keys)
    local okL, msgL = doLogin()
    if not okL then
        return "[FAIL] 脚本加载失败 | 授权 : " .. tostring(msgL)
    end
    unloadAll()
    task.wait(0.25)
    local parts, loaded, allOK = {}, {}, true
    for _, key in ipairs(keys) do
        local ok, msg = loadOne(key)
        parts[#parts + 1] = (ok and "[OK] " or "[FAIL] ") .. FILES[key].title ..
            (ok and "" or (" : " .. tostring(msg)))
        if not ok then allOK = false break end
        loaded[#loaded + 1] = key
        task.wait(0.2)
    end
    if not allOK then
        for i = #loaded, 1, -1 do destroyOne(loaded[i]) end
        if #loaded > 0 then parts[#parts + 1] = "已回滚 " .. #loaded .. " 个" end
    end
    if #parts == 0 then parts[1] = "无动作" end
    local head = allOK and "[OK] 脚本加载成功" or "[FAIL] 脚本加载失败"
    return head .. " | " .. table.concat(parts, "  ") .. "  | " .. authSummary()
end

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
        if ok and type(res) == "table" then WindUI = res break end
        warn("[xloy Secure] WindUI 源失败: " .. url .. " -> " .. tostring(res))
    end
end
if not WindUI then
    warn("[xloy Secure] WindUI 加载失败, 检查执行器的 loadstring / HttpGet")
    return
end

local Window = WindUI:CreateWindow({
    Title = "xloy",
    Author = "xloy",
    Icon = "solar:shield-bold",
    Folder = "xloySecure",
    Size = UDim2.fromOffset(500, 430),
    Theme = "Dark",
    ToggleKey = Enum.KeyCode.RightShift,
    Topbar = { Height = 40, ButtonsType = "Mac" },
    OpenButton = {
        Title = "xloy",
        Enabled = true,
        Draggable = true,
        OnlyMobile = false,
        CornerRadius = UDim.new(1, 0),
        StrokeThickness = 2,
        Scale = 0.55,
        Color = ColorSequence.new(Color3.fromRGB(90, 200, 255)),
    },
})
if UIS.TouchEnabled then
    pcall(function() Window:SetUIScale(0.82) end)
end

-- ================= 原生缩放胶囊 (不依赖 WindUI OpenButton, PC/手机都显示) =================
local capConns = {}
local capGui = Instance.new("ScreenGui")
capGui.Name = "xloy_Capsule"
capGui.ResetOnSpawn = false
capGui.DisplayOrder = 999
local capOK = pcall(function()
    capGui.Parent = (gethui and gethui()) or game:GetService("CoreGui")
end)
if not capOK or not capGui.Parent then
    capGui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
end
local capBtn = Instance.new("TextButton")
capBtn.Name = "Capsule"
capBtn.Size = UDim2.fromOffset(122, 36)
capBtn.Position = UDim2.fromOffset(18, 110)
capBtn.BackgroundColor3 = Color3.fromRGB(24, 24, 32)
capBtn.BackgroundTransparency = 0.12
capBtn.BorderSizePixel = 0
capBtn.AutoButtonColor = false
capBtn.Text = "▣ xloy"
capBtn.TextColor3 = Color3.fromRGB(90, 200, 255)
capBtn.TextSize = 14
capBtn.Font = Enum.Font.GothamBold
capBtn.ClipsDescendants = true
capBtn.Parent = capGui
local capCorner = Instance.new("UICorner")
capCorner.CornerRadius = UDim.new(0, 18)
capCorner.Parent = capBtn
local capStroke = Instance.new("UIStroke")
capStroke.Color = Color3.fromRGB(90, 200, 255)
capStroke.Thickness = 1
capStroke.Transparency = 0.35
capStroke.Parent = capBtn

local winOpen = true
local function syncCapText()
    capBtn.Text = winOpen and "▣ xloy" or "● xloy"
    capBtn.TextColor3 = winOpen and Color3.fromRGB(90, 200, 255) or Color3.fromRGB(170, 220, 255)
end
local function toggleWin()
    local closed = nil
    pcall(function() closed = Window.Closed end)
    if type(closed) ~= "boolean" then closed = not winOpen end
    if closed then
        pcall(function() Window:Open() end)
        winOpen = true
    else
        pcall(function() Window:Close() end)
        winOpen = false
    end
    syncCapText()
end

local capDrag, capStart, capOrigin, capMoved = nil, nil, nil, false
capConns[#capConns + 1] = capBtn.InputBegan:Connect(function(inp)
    if inp.UserInputType == Enum.UserInputType.MouseButton1
        or inp.UserInputType == Enum.UserInputType.Touch then
        capDrag = inp
        capStart = inp.Position
        capOrigin = capBtn.Position
        capMoved = false
    end
end)
capConns[#capConns + 1] = UIS.InputChanged:Connect(function(inp)
    if not capDrag then return end
    if inp.UserInputType ~= Enum.UserInputType.MouseMovement
        and inp.UserInputType ~= Enum.UserInputType.Touch then
        return
    end
    local d = inp.Position - capStart
    if math.abs(d.X) + math.abs(d.Y) > 4 then capMoved = true end
    if not capMoved then return end
    capBtn.Position = UDim2.new(0, capOrigin.X.Offset + d.X, 0, capOrigin.Y.Offset + d.Y)
end)
capConns[#capConns + 1] = UIS.InputEnded:Connect(function(inp)
    if not capDrag then return end
    if inp.UserInputType ~= Enum.UserInputType.MouseButton1
        and inp.UserInputType ~= Enum.UserInputType.Touch then
        return
    end
    capDrag = nil
    if not capMoved then toggleWin() end
end)
task.spawn(function()
    while capGui and capGui.Parent do
        task.wait(0.35)
        local ok, closed = pcall(function() return Window.Closed end)
        if ok and type(closed) == "boolean" and winOpen == closed then
            winOpen = not closed
            syncCapText()
        end
    end
end)
syncCapText()

local busy, destroyed = false, false
local lastResult, lastOK = "就绪", nil

local API
API = {
    cfg = CFG,
    auth = AUTH,
    login = doLogin,
    loadCore = function() return runSet({ "stealth", "hub" }) end,
    loadAll = function() return runSet(CFG.order) end,
    unloadAll = unloadAll,
    destroy = function()
        destroyed = true
        for _, c in ipairs(capConns) do pcall(function() c:Disconnect() end) end
        capConns = {}
        pcall(function() Window:Destroy() end)
        pcall(function() capGui:Destroy() end)
        if _G.StOrielSecureLoader == API then _G.StOrielSecureLoader = nil end
        if _G.xloySecureLoader == API then _G.xloySecureLoader = nil end
        if type(getgenv) == "function" then
            pcall(function()
                local g = getgenv()
                if g.StOrielSecureLoader == API then g.StOrielSecureLoader = nil end
                if g.xloySecureLoader == API then g.xloySecureLoader = nil end
            end)
        end
    end,
}
_G.StOrielSecureLoader = API
_G.xloySecureLoader = API
if type(getgenv) == "function" then
    pcall(function()
        local g = getgenv()
        g.StOrielSecureLoader = API
        g.xloySecureLoader = API
    end)
end

Window:Tag({ Title = "Secure v1", Color = "ElementBackground" })

local function notify(title, content)
    pcall(function()
        WindUI:Notify({ Title = title, Content = content, Icon = "solar:bell-bold", Duration = 4 })
    end)
end

local toastAt = 0
local function toast(title, text)
    local now = os.clock()
    if now - toastAt < 0.5 then return end
    toastAt = now
    pcall(function()
        StarterGui:SetCore("SendNotification", { Title = tostring(title), Text = tostring(text), Duration = 3 })
    end)
end

local function stateText()
    return string.format("Stealth:%s  Hub:%s  |  %s",
        isRunning("stealth") and "ON" or "OFF",
        isRunning("hub") and "ON" or "OFF",
        authSummary())
end

local function act(name, work)
    if busy or destroyed then return end
    busy = true
    lastResult = name .. " 执行中..."
    lastOK = nil
    print("[xloy Secure] " .. lastResult)
    task.spawn(function()
        local ok, msg = pcall(work)
        if not ok then msg = "报错: " .. tostring(msg) end
        msg = tostring(msg):gsub("\n", " ")
        if #msg > 300 then msg = msg:sub(1, 297) .. "..." end
        lastResult = name .. ": " .. msg
        if msg:find("脚本加载失败", 1, true) then
            lastOK = false
        elseif msg:find("脚本加载成功", 1, true) then
            lastOK = true
        else
            lastOK = nil
        end
        busy = false
        print("[xloy Secure] " .. lastResult .. " | " .. stateText())
        if lastOK == true then
            notify("脚本加载成功", name .. " 已完成 · " .. authSummary())
            toast("xloy 脚本加载成功", name .. " 已完成")
        elseif lastOK == false then
            notify("脚本加载失败", msg)
            toast("xloy 脚本加载失败", "看控制台 [xloy Secure] 行")
        else
            notify(name, msg)
        end
    end)
end

local tabMain = Window:Tab({ Title = "授权加载", Icon = "key-round" })

local secKey = tabMain:Section({ Title = "卡密", Box = true, BoxBorder = true, Opened = true })
secKey:Input({
    Title = "卡密",
    Desc = "XLOY-XXXX-... 只保存在本次内存; 换设备需管理员重置绑定",
    Value = keyInput,
    Callback = function(v)
        keyInput = tostring(v or ""):gsub("%s+", ""):upper()
    end,
})

local secAct = tabMain:Section({ Title = "加载", Box = true, BoxBorder = true, Opened = true })
secAct:Button({
    Title = "验证并启动 (Stealth + Hub)",
    Desc = "校验卡密 → 拉取保护脚本 → Stealth → Hub",
    Icon = "play",
    Callback = function() act("启动", function() return runSet(CFG.order) end) end,
})
secAct:Button({
    Title = "全部卸载",
    Desc = "Hub → Stealth 还原 hook (保留本界面)",
    Icon = "trash-2",
    Callback = function()
        act("全卸", function()
            local n = unloadAll()
            task.wait(0.2)
            return "已卸载 " .. n .. " 个"
        end)
    end,
})
secAct:Button({
    Title = "关闭脚本 (卸载并退出)",
    Desc = "卸载 Stealth / Hub 并关闭本加载器界面和胶囊",
    Icon = "power",
    Callback = function()
        if busy or destroyed then return end
        busy = true
        task.spawn(function()
            local ok, n = pcall(unloadAll)
            if not ok then n = 0 end
            AUTH.token, AUTH.exp, AUTH.plan = nil, 0, ""
            print("[xloy Secure] 已关闭脚本, 卸载 " .. tostring(n) .. " 个, 退出加载器")
            pcall(function() notify("脚本已关闭", "已卸载 " .. tostring(n) .. " 个脚本并退出 xloy") end)
            pcall(function() toast("xloy 已关闭", "已卸载 " .. tostring(n) .. " 个脚本") end)
            task.wait(0.45)
            busy = false
            pcall(function() API.destroy() end)
        end)
    end,
})
secAct:Button({
    Title = "最小化到胶囊",
    Desc = "收起窗口, 点屏幕上的 xloy 胶囊可再展开",
    Icon = "minus",
    Callback = function()
        pcall(function() Window:Close() end)
        winOpen = false
        syncCapText()
    end,
})
secAct:Button({
    Title = "退出登录",
    Desc = "清掉内存里的 token (下次操作会重新验证卡密)",
    Icon = "log-out",
    Callback = function()
        AUTH.token, AUTH.exp, AUTH.plan = nil, 0, ""
        notify("授权", "已退出登录")
        print("[xloy Secure] 已退出登录 | " .. stateText())
    end,
})

tabMain:Paragraph({
    Title = "保护说明",
    Desc = "卡密校验和设备绑定在 Worker 服务端完成, 下发的是 secure_dist/ 里的混淆脚本(Stealth + Hub); Probe/Focus 抓包器已拆出, 单独执行抓包脚本。屏幕胶囊可拖动, 单击展开/收起窗口。",
    Icon = "solar:shield-bold",
})

if CFG.auto and #keyInput >= 8 then
    task.spawn(function()
        task.wait(0.5)
        act("自动启动", function() return runSet(CFG.order) end)
    end)
end

print(string.format("[xloy Secure] 就绪 v1, api=%s, hwid=%s", tostring(CFG.api), tostring(HWID)))
