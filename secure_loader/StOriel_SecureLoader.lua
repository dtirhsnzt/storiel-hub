--[[
    xloy付费版 SecureLoader v4 · 圣奥里 (StOriel) 授权加载器 (卡密 + 设备绑定 + 服务端下发保护脚本)
    配套: worker/worker.js (Cloudflare Worker) + tools/build_secure.py (混淆打包)

    流程: 输入卡密 → POST/GET /login 校验(绑定首次设备) → 拿短期 token →
          逐个 /script 拉取服务端下发的保护脚本 → loadstring 执行 (Stealth → Hub)
    源码保护: 服务端只下发 secure_dist/ 里的混淆产物; 源码留在 worker/bundle.js 的私有仓库/部署里
    抓包: Probe/Focus 不写进主脚本, 单独执行抓包脚本; 本加载器只下发 Stealth + Hub
    界面: 全 WindUI —— 窗口 xloy + WindUI OpenButton 悬浮胶囊(窗口收起后显示, 点它展开) + 「关闭脚本(卸载并退出)」按钮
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
        local ftitle = FILES[key] and FILES[key].title or tostring(key)
        parts[#parts + 1] = (ok and "[OK] " or "[FAIL] ") .. ftitle ..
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
    -- v4.1: WindUI 本地缓存(与 Hub 共用 xloy_WindUI_cache.lua) —— 首次下载后秒载, 不再每次拉 1.3MB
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
            warn("[xloy付费版] WindUI 源失败: " .. url .. " -> " .. tostring(okh and "loadstring 失败" or body))
        end
    end
end
if not WindUI then
    warn("[xloy付费版] WindUI 加载失败, 检查执行器的 loadstring / HttpGet")
    return
end

local windConns = {}
local Window = WindUI:CreateWindow({
    Title = "xloy付费版",
    Author = "xloy",
    Icon = "solar:shield-bold",
    Folder = "xloySecure",
    Size = UDim2.fromOffset(460, 390),
    Theme = "Dark",
    ToggleKey = Enum.KeyCode.RightShift,
    Topbar = { Height = 40, ButtonsType = "Default" },   -- v2: 图标键; 保留原生三键(透明层只接管 □ 横向 / × 关脚本)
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
-- v4: 界面缩放按设备屏幕自动适配 (手机/平板/PC 自适应; 旋转屏幕重算)
do
    local function autoScale()
        local vp = (workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize) or Vector2.new(1280, 720)
        local sc = math.min(vp.X * 0.62 / 460, vp.Y * 0.78 / 390)
        return math.clamp(sc, 0.45, 0.95)
    end
    pcall(function() Window:SetUIScale(autoScale()) end)
    pcall(function()
        local cam = workspace.CurrentCamera
        if cam then
            local c = cam:GetPropertyChangedSignal("ViewportSize"):Connect(function()
                pcall(function() Window:SetUIScale(autoScale()) end)
            end)
            windConns[#windConns + 1] = c
        end
    end)
end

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
        for _, c in ipairs(windConns) do pcall(function() c:Disconnect() end) end
        windConns = {}
        pcall(function() Window:Destroy() end)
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

Window:Tag({ Title = "付费版", Color = "ElementBackground" })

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

-- ================= 右上角三键 (v3): 保留 WindUI 自带的 − / □ / ×, 只接管 □ 和 × 的点击 =================
do
    pcall(function() Window.IsPC = false end)
    local nativeBtn = {}
    pcall(function()
        for _, x in pairs(Window.TopBarButtons or {}) do
            if x and x.Object and (x.Name == "Close" or x.Name == "Minimize" or x.Name == "Fullscreen") then
                nativeBtn[x.Name] = x.Object
            end
        end
    end)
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
    local NORMAL_SIZE = UDim2.fromOffset(460, 390)
    cover(nativeBtn["Fullscreen"], function()
        wide = not wide
        if wide then
            local vp = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
            local w = math.clamp(math.floor(vp.X - 60), 700, 920)
            Window:SetSize(UDim2.fromOffset(w, 300))
        else
            Window:SetSize(NORMAL_SIZE)
        end
        if type(Window.SetToTheCenter) == "function" then Window:SetToTheCenter() end
    end)

    -- × : 关闭脚本 (卸载 Stealth + Hub 并退出加载器)
    cover(nativeBtn["Close"], function()
        if busy or destroyed then return end
        busy = true
        task.spawn(function()
            local ok, n = pcall(unloadAll)
            if not ok then n = 0 end
            AUTH.token, AUTH.exp, AUTH.plan = nil, 0, ""
            print("[xloy付费版] 已关闭脚本, 卸载 " .. tostring(n) .. " 个, 退出加载器")
            pcall(function() notify("脚本已关闭", "已卸载 " .. tostring(n) .. " 个脚本并退出 xloy") end)
            pcall(function() toast("xloy 已关闭", "已卸载 " .. tostring(n) .. " 个脚本") end)
            task.wait(0.45)
            busy = false
            pcall(function() API.destroy() end)
        end)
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
    print("[xloy付费版] " .. lastResult)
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
        print("[xloy付费版] " .. lastResult .. " | " .. stateText())
        if lastOK == true then
            notify("脚本加载成功", name .. " 已完成 · " .. authSummary())
            toast("xloy 脚本加载成功", name .. " 已完成")
        elseif lastOK == false then
            notify("脚本加载失败", msg)
            toast("xloy 脚本加载失败", "看控制台 [xloy付费版] 行")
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
            print("[xloy付费版] 已关闭脚本, 卸载 " .. tostring(n) .. " 个, 退出加载器")
            pcall(function() notify("脚本已关闭", "已卸载 " .. tostring(n) .. " 个脚本并退出 xloy") end)
            pcall(function() toast("xloy 已关闭", "已卸载 " .. tostring(n) .. " 个脚本") end)
            task.wait(0.45)
            busy = false
            pcall(function() API.destroy() end)
        end)
    end,
})
secAct:Button({
    Title = "收起为胶囊",
    Desc = "WindUI 最小化: 收起窗口后屏幕出现 xloy 悬浮胶囊, 点胶囊再展开",
    Icon = "minus",
    Callback = function()
        pcall(function() Window:Close() end)
    end,
})
secAct:Button({
    Title = "退出登录",
    Desc = "清掉内存里的 token (下次操作会重新验证卡密)",
    Icon = "log-out",
    Callback = function()
        AUTH.token, AUTH.exp, AUTH.plan = nil, 0, ""
        notify("授权", "已退出登录")
        print("[xloy付费版] 已退出登录 | " .. stateText())
    end,
})

tabMain:Paragraph({
    Title = "保护说明",
    Desc = "卡密校验和设备绑定在 Worker 服务端完成, 下发的是 secure_dist/ 里的混淆脚本(Stealth + Hub); Probe/Focus 抓包器已拆出, 单独执行抓包脚本。界面全部使用 WindUI: 点「收起为胶囊」或标题栏最小化后, 屏幕出现 xloy 胶囊, 单击恢复窗口。",
    Icon = "solar:shield-bold",
})

if CFG.auto and #keyInput >= 8 then
    task.spawn(function()
        task.wait(0.5)
        act("自动启动", function() return runSet(CFG.order) end)
    end)
end

print(string.format("[xloy付费版] SecureLoader 就绪 v4, api=%s, hwid=%s", tostring(CFG.api), tostring(HWID)))
