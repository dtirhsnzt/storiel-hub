--[[
    StOriel Loader v2 · 圣奥里 (StOriel) 三件套加载器 · 原生 UI
    三件套: StOriel_Stealth.lua (反作弊绕过) / StOriel_Hub.lua (功能面板) / StOriel_Probe.lua (抓包器)
    用法: 把三个 .lua 放进执行器工作目录 (脚本根目录/工作区目录/StOriel 子目录都认),
          注入本文件后点「启动」;
          或把 CFG.github 填成 "用户名/仓库名" (公开库), 自动从 raw 拉 scripts/ 下三件套,
          raw 失败自动换 jsDelivr 镜像; 也可用 CFG.base 直接指定以 / 结尾的远程目录
    提示: 每次加载结束都会明确打印 "[OK] 脚本加载成功" 或 "[FAIL] 脚本加载失败",
          面板结果变色 (绿/红) 并弹系统通知条; 失败会带上哪个模块、什么原因
    界面: 胶囊拖动移位, 单击展开/收起 (带缩放动画); 标题栏拖动面板; 右下 ◢ 拖拽改大小
    接口: getgenv().StOrielLoader.{run, loadCore, loadAll, loadProbe, unloadAll, detect, destroy}
    说明: destroy() 只卸加载器界面, 已加载的脚本继续运行; 要停脚本用「全卸」或各自 destroy()
]]

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local StarterGui = game:GetService("StarterGui")

-- 重复执行先卸旧加载器
if type(getgenv) == "function" then
    pcall(function()
        local old = getgenv().StOrielLoader
        if type(old) == "table" and type(old.destroy) == "function" then old.destroy() end
    end)
end
if type(_G.StOrielLoader) == "table" and type(_G.StOrielLoader.destroy) == "function" then
    pcall(_G.StOrielLoader.destroy)
end

local CFG = {
    github    = "dtirhsnzt/storiel-hub",   -- 填 "用户名/仓库名" 即走 GitHub raw: .../<branch>/scripts/ 下拉三件套
    branch    = "main",
    cdn       = true, -- GitHub raw 失败时自动换 jsDelivr 镜像再试
    base      = "",   -- 自定义远程目录(以 / 结尾), 优先级高于 github; 全空则只读本地文件
    localDirs = {
        "", "workspace/", "Workspace/",
        "scripts/", "Scripts/", "StOriel/scripts/",
        "StOriel/", "Delta/Workspace/", "Delta/Workspace/scripts/",
    },
    order     = { "stealth", "hub", "probe" },
    minLength = 20,   -- 源码最短长度, 防抓到错误页/空文件
}

-- 允许外部预设: getgenv().StOrielLoaderCfg = { github = "user/repo" } (一行启动用, 不改本文件)
do
    local ext
    if type(getgenv) == "function" then
        local ok, g = pcall(getgenv)
        if ok and type(g) == "table" then ext = g.StOrielLoaderCfg end
    end
    if ext == nil then ext = rawget(_G, "StOrielLoaderCfg") end
    if type(ext) == "table" then
        for k, v in pairs(ext) do CFG[k] = v end
    end
end

local FILES = {
    stealth = { name = "StOriel_Stealth.lua", tag = "StOrielStealth", title = "Stealth" },
    hub     = { name = "StOriel_Hub.lua",     tag = "StOrielHub",     title = "Hub" },
    probe   = { name = "StOriel_Probe.lua",   tag = "StOrielProbe",   title = "Probe" },
}

local FS = {
    read = type(readfile) == "function" and readfile or nil,
}

local function getG()
    if type(getgenv) == "function" then
        local ok, g = pcall(getgenv)
        if ok and type(g) == "table" then return g end
    end
    return _G
end

local function getApi(key)
    local tag = FILES[key].tag
    local a
    pcall(function() a = getG()[tag] end)
    if a == nil then a = rawget(_G, tag) end
    if type(a) == "table" then return a end
    return nil
end

local ran = {}
for k in pairs(FILES) do ran[k] = getApi(k) ~= nil end

local function isRunning(key)
    return ran[key] == true and getApi(key) ~= nil
end

-- ================= 源获取 =================

-- 远程目录候选: CFG.base 优先, 其次 GitHub raw, 再其次 jsDelivr 镜像
local function remoteBases()
    local list = {}
    if CFG.base ~= "" then
        list[#list + 1] = CFG.base
    end
    if CFG.github ~= "" then
        local gh = CFG.github
        local br = CFG.branch or "main"
        list[#list + 1] = string.format("https://raw.githubusercontent.com/%s/%s/scripts/", gh, br)
        if CFG.cdn then
            list[#list + 1] = string.format("https://cdn.jsdelivr.net/gh/%s@%s/scripts/", gh, br)
        end
    end
    return list
end

local function fromRemote(key)
    local bases = remoteBases()
    if #bases == 0 then return nil, nil end
    local name = FILES[key].name
    for _, b in ipairs(bases) do
        local ok, src = pcall(function() return game:HttpGet(b .. name) end)
        if ok and type(src) == "string" and #src >= CFG.minLength then
            return src, "远程 " .. b
        end
    end
    return nil, nil
end

-- 不依赖 isfile: 直接试读, 读得到且够长就算 (执行器没有 isfile 也能用)
local function fromLocal(key)
    if not FS.read then return nil, nil end
    local name = FILES[key].name
    for _, d in ipairs(CFG.localDirs) do
        local p = d .. name
        local ok, src = pcall(FS.read, p)
        if ok and type(src) == "string" and #src >= CFG.minLength then
            return src, "本地 " .. p
        end
    end
    return nil, nil
end

local function getSource(key)
    local src, where = fromRemote(key)
    if src then return src, where end
    src, where = fromLocal(key)
    if src then return src, where end
    return nil, "没找到 " .. FILES[key].name .. " (远程空/失败且本地无文件)"
end

-- ================= 加载 / 卸载 =================

local function runSource(key)
    local f = FILES[key]
    local src, where = getSource(key)
    if not src then return false, where end
    if type(loadstring) ~= "function" then return false, "执行器没有 loadstring" end
    local fn, err = loadstring(src, "=" .. f.name)
    if type(fn) ~= "function" then return false, "编译失败: " .. tostring(err) end
    local ok, err2 = pcall(fn)
    if not ok then return false, "运行报错: " .. tostring(err2) end
    if getApi(key) == nil then return false, "已执行但没出现 " .. f.tag end
    ran[key] = true
    return true, where or ""
end

local function destroyOne(key)
    local a = getApi(key)
    local ok = false
    if a and type(a.destroy) == "function" then
        ok = pcall(a.destroy)
    end
    ran[key] = false
    return ok
end

local function unloadAll()
    local n = 0
    for i = #CFG.order, 1, -1 do
        local key = CFG.order[i]
        if getApi(key) ~= nil or ran[key] then
            if destroyOne(key) then n = n + 1 end
        end
    end
    return n
end

-- 先全卸 (保证 namecall hook 栈从上往下还原) 再按顺序装
local function loadSet(keys)
    unloadAll()
    task.wait(0.25)
    local parts, allOK = {}, true
    for _, key in ipairs(keys) do
        local ok, msg = runSource(key)
        parts[#parts + 1] = (ok and "[OK] " or "[FAIL] ") .. FILES[key].title ..
            (ok and "" or (" : " .. tostring(msg)))
        if not ok then allOK = false break end
        task.wait(0.2)
    end
    if #parts == 0 then parts[1] = "无动作" end
    local head = allOK and "[OK] 脚本加载成功" or "[FAIL] 脚本加载失败"
    return head .. " | " .. table.concat(parts, "  ")
end

-- 只加 Probe, 不动已在跑的 Stealth/Hub
local function loadProbeOnly()
    destroyOne("probe")
    task.wait(0.15)
    local ok, msg = runSource("probe")
    local head = ok and "[OK] 脚本加载成功" or "[FAIL] 脚本加载失败"
    return head .. " | Probe" .. (ok and "" or (" : " .. tostring(msg)))
end

local function detectFiles()
    local out = {}
    for _, key in ipairs(CFG.order) do
        local f = FILES[key]
        local hit = "无"
        if FS.read then
            for _, d in ipairs(CFG.localDirs) do
                local p = d .. f.name
                local ok, src = pcall(FS.read, p)
                if ok and type(src) == "string" and #src >= CFG.minLength then
                    hit = p
                    break
                end
            end
        end
        out[#out + 1] = f.title .. "=" .. hit
    end
    local bases = remoteBases()
    local remote = #bases > 0 and ("远程=" .. bases[1]) or "远程=未配置"
    return remote .. " | " .. table.concat(out, " | ")
end

-- 系统级提示条 (桌面/手机都能看到): 成功绿色标题、失败红色标题
local toastAt = 0
local function toast(title, text)
    local now = os.clock()
    if now - toastAt < 0.5 then return end
    toastAt = now
    pcall(function()
        StarterGui:SetCore("SendNotification", {
            Title = tostring(title),
            Text = tostring(text),
            Duration = 3,
        })
    end)
end

-- ================= 原生 UI =================

local C_BG    = Color3.fromRGB(18, 18, 24)
local C_PANEL = Color3.fromRGB(24, 24, 32)
local C_HEAD  = Color3.fromRGB(32, 32, 42)
local C_BTN   = Color3.fromRGB(44, 44, 56)
local C_ON    = Color3.fromRGB(30, 110, 70)
local C_ACC   = Color3.fromRGB(120, 220, 160)
local C_TXT   = Color3.fromRGB(232, 232, 240)

local gui = Instance.new("ScreenGui")
gui.Name = "StOriel_Loader"
gui.ResetOnSpawn = false
gui.DisplayOrder = 998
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
    b.TextSize = 13
    b.Font = Enum.Font.GothamMedium
    b.Text = text
    b.AutoButtonColor = true
    b.TextTruncate = Enum.TextTruncate.AtEnd
    b.Parent = parent
    corner(b, 6)
    b.MouseButton1Click:Connect(function()
        local ok, err = pcall(onClick)
        if not ok then warn("[Loader] " .. tostring(err)) end
    end)
    return b
end

local togglePanel, refresh

-- 胶囊
local cap = Instance.new("TextButton")
cap.Name = "Capsule"
cap.Size = UDim2.fromOffset(150, 36)
cap.Position = UDim2.fromOffset(40, 96)
cap.BackgroundColor3 = C_PANEL
cap.BorderSizePixel = 0
cap.AutoButtonColor = false
cap.Text = "● ST LOADER"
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
panel.Size = UDim2.fromOffset(380, 284)
panel.Position = UDim2.fromOffset(40, 140)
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
title.Text = "StOriel Loader"
title.TextColor3 = C_ACC
title.TextSize = 14
title.Font = Enum.Font.GothamBold
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = head

local foldBtn = mkButton(head, "–", function() panel.Visible = false end)
foldBtn.Size = UDim2.fromOffset(26, 20)
foldBtn.Position = UDim2.new(1, -32, 0, 4)

local stateLabel = Instance.new("TextLabel")
stateLabel.Name = "State"
stateLabel.Position = UDim2.fromOffset(12, 32)
stateLabel.Size = UDim2.new(1, -24, 0, 16)
stateLabel.BackgroundTransparency = 1
stateLabel.TextColor3 = Color3.fromRGB(180, 200, 190)
stateLabel.TextSize = 12
stateLabel.Font = Enum.Font.Code
stateLabel.TextXAlignment = Enum.TextXAlignment.Left
stateLabel.Text = "Stealth:OFF  Hub:OFF  Probe:OFF"
stateLabel.Parent = panel

local resultLabel = Instance.new("TextLabel")
resultLabel.Name = "Result"
resultLabel.Position = UDim2.fromOffset(12, 154)
resultLabel.Size = UDim2.new(1, -24, 1, -166)
resultLabel.BackgroundColor3 = C_BG
resultLabel.BorderSizePixel = 0
resultLabel.TextColor3 = Color3.fromRGB(210, 214, 225)
resultLabel.TextSize = 12
resultLabel.Font = Enum.Font.Code
resultLabel.TextXAlignment = Enum.TextXAlignment.Left
resultLabel.TextYAlignment = Enum.TextYAlignment.Top
resultLabel.TextWrapped = true
resultLabel.Text = "结果: 就绪"
resultLabel.Parent = panel
corner(resultLabel, 6)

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

local drag = nil
local uiConns = {}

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
        local w = math.max(300, drag.size.X.Offset + d.X)
        local h = math.max(240, drag.size.Y.Offset + d.Y)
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
    end
    TweenService:Create(
        cap,
        TweenInfo.new(0.10, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
        { Size = UDim2.fromOffset(164, 40) }
    ):Play()
    task.delay(0.11, function()
        pcall(function()
            TweenService:Create(
                cap,
                TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
                { Size = UDim2.fromOffset(150, 36) }
            ):Play()
        end)
    end)
end

-- ================= 状态 / 动作 =================

local busy = false
local destroyed = false
local lastResult = "就绪"
local lastOK = nil   -- nil=中性, true=成功, false=失败

local function stateText()
    local s = {}
    for _, k in ipairs(CFG.order) do
        s[#s + 1] = FILES[k].title .. ":" .. (isRunning(k) and "ON" or "OFF")
    end
    return table.concat(s, "  ")
end

function refresh()
    if destroyed then return end
    if stateLabel then stateLabel.Text = stateText() end
    if resultLabel then
        local txt = "结果: " .. lastResult
        if #txt > 420 then txt = txt:sub(1, 417) .. "..." end
        resultLabel.Text = txt
        if lastOK == true then
            resultLabel.TextColor3 = Color3.fromRGB(120, 255, 170)
        elseif lastOK == false then
            resultLabel.TextColor3 = Color3.fromRGB(255, 140, 140)
        else
            resultLabel.TextColor3 = Color3.fromRGB(210, 214, 225)
        end
    end
end

local function act(name, work)
    if busy or destroyed then return end
    busy = true
    lastResult = name .. " 执行中..."
    lastOK = nil
    refresh()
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
        if destroyed then return end   -- 加载途中界面已被重载/销毁, 不再动 UI/弹条
        refresh()
        print("[Loader] " .. lastResult)
        if lastOK == true then
            toast("StOriel 脚本加载成功", name .. " 已完成")
        elseif lastOK == false then
            toast("StOriel 脚本加载失败", "看面板结果 / Console 的 [Loader] 行")
        end
    end)
end

-- 六个按钮: 2 列 x 3 行
local btnCore = mkButton(panel, "启动 Stealth+Hub", function()
    act("启动", function() return loadSet({ "stealth", "hub" }) end)
end)
btnCore.Size = UDim2.fromOffset(176, 28)
btnCore.Position = UDim2.fromOffset(12, 54)

local btnAll = mkButton(panel, "全部 (含 Probe)", function()
    act("全部", function() return loadSet(CFG.order) end)
end)
btnAll.Size = UDim2.fromOffset(176, 28)
btnAll.Position = UDim2.fromOffset(194, 54)

local btnProbe = mkButton(panel, "只加 Probe", function()
    act("Probe", function() return loadProbeOnly() end)
end)
btnProbe.Size = UDim2.fromOffset(176, 28)
btnProbe.Position = UDim2.fromOffset(12, 88)

local btnDetect = mkButton(panel, "检测源文件", function()
    act("检测", function() return detectFiles() end)
end)
btnDetect.Size = UDim2.fromOffset(176, 28)
btnDetect.Position = UDim2.fromOffset(194, 88)

local btnUnload = mkButton(panel, "全部卸载", function()
    act("全卸", function()
        local n = unloadAll()
        task.wait(0.2)
        return "已卸载 " .. n .. " 个"
    end)
end)
btnUnload.Size = UDim2.fromOffset(176, 28)
btnUnload.Position = UDim2.fromOffset(12, 122)

local btnRefresh = mkButton(panel, "刷新状态", function()
    refresh()
end)
btnRefresh.Size = UDim2.fromOffset(176, 28)
btnRefresh.Position = UDim2.fromOffset(194, 122)

refresh()

-- ================= 对外接口 =================

local API = {
    cfg = CFG,
    files = FILES,
    ran = ran,
    run = function(key)
        if not FILES[key] then return false, "未知 key: " .. tostring(key) end
        destroyOne(key)
        task.wait(0.15)
        return runSource(key)
    end,
    loadCore = function() return loadSet({ "stealth", "hub" }) end,
    loadAll = function() return loadSet(CFG.order) end,
    loadProbe = loadProbeOnly,
    unloadAll = unloadAll,
    detect = detectFiles,
    destroy = function()
        destroyed = true
        for _, c in ipairs(uiConns) do pcall(function() c:Disconnect() end) end
        uiConns = {}
        drag = nil
        pcall(function() gui:Destroy() end)
        _G.StOrielLoader = nil
        if type(getgenv) == "function" then
            pcall(function()
                local g = getgenv()
                if g.StOrielLoader == API then g.StOrielLoader = nil end
            end)
        end
    end,
}

_G.StOrielLoader = API
if type(getgenv) == "function" then
    pcall(function() getgenv().StOrielLoader = API end)
end

local bases = remoteBases()
print(string.format("[Loader] 就绪 v2, readfile=%s, loadstring=%s, github=%s, 远程=%s",
    tostring(FS.read ~= nil), tostring(type(loadstring) == "function"),
    CFG.github ~= "" and CFG.github or "未配置",
    #bases > 0 and bases[1] or "未配置"))
