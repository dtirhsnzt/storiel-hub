--[[
    xloy Loader v4 · 圣奥里 (StOriel) 三件套加载器 · WindUI
    三件套: StOriel_Stealth.lua (反作弊绕过) / StOriel_Hub.lua (功能面板) / StOriel_Probe.lua (抓包器)
    用法: 把三个 .lua 放进执行器工作目录 (脚本根目录/工作区目录/StOriel 子目录都认),
          注入本文件后点「启动」;
          或把 CFG.github 填成 "用户名/仓库名" (公开库), 自动从 raw 拉 scripts/ 下三件套,
          raw 失败自动换 jsDelivr 镜像; 也可用 CFG.base 直接指定以 / 结尾的远程目录
    提示: 每次加载结束都会明确打印 "[OK] 脚本加载成功" 或 "[FAIL] 脚本加载失败",
          WindUI Notify + 系统通知条同步提示; 失败会带上哪个模块、什么原因
    界面: WindUI 窗口"xloy" + 悬浮按钮(手机端), PC 用 RightShift 开关
    接口: getgenv().StOrielLoader / getgenv().xloyLoader
          .{run, loadCore, loadAll, loadProbe, unloadAll, detect, destroy}
    说明: destroy() 只卸加载器界面, 已加载的脚本继续运行; 要停脚本用「全卸」或各自 destroy()
    v4 修复: 批量加载中途失败会回滚已装模块(不留半截状态); 远程目录自动补 / 尾; API 提前注册
             (建界面中途报错也能 destroy) 且作用域修正(销毁后全局引用真正清掉);
             销毁只清仍指向自己的全局名
]]

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local StarterGui = game:GetService("StarterGui")

-- 重复执行先卸旧加载器 (新旧两个全局名都查)
if type(getgenv) == "function" then
    pcall(function()
        local g = getgenv()
        for _, tag in ipairs({ "StOrielLoader", "xloyLoader" }) do
            local old = g[tag]
            if type(old) == "table" and type(old.destroy) == "function" then old.destroy() end
        end
    end)
end
for _, tag in ipairs({ "StOrielLoader", "xloyLoader" }) do
    local old = rawget(_G, tag)
    if type(old) == "table" and type(old.destroy) == "function" then pcall(old.destroy) end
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
        local b = tostring(CFG.base)
        if b:sub(-1) ~= "/" then b = b .. "/" end
        list[#list + 1] = b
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
    local parts, loaded, allOK = {}, {}, true
    for _, key in ipairs(keys) do
        local ok, msg = runSource(key)
        parts[#parts + 1] = (ok and "[OK] " or "[FAIL] ") .. FILES[key].title ..
            (ok and "" or (" : " .. tostring(msg)))
        if not ok then allOK = false break end
        loaded[#loaded + 1] = key
        task.wait(0.2)
    end
    if not allOK then
        -- 回滚: 这次装到一半的模块卸掉, 不留"半开"状态
        for i = #loaded, 1, -1 do destroyOne(loaded[i]) end
        if #loaded > 0 then
            parts[#parts + 1] = "已回滚 " .. #loaded .. " 个"
        end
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

-- ================= WindUI 窗口 =================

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
        warn("[xloy Loader] WindUI 源失败: " .. url .. " -> " .. tostring(res))
    end
end
if not WindUI then
    warn("[xloy Loader] WindUI 加载失败, 检查执行器的 loadstring / HttpGet")
    return
end

local Window = WindUI:CreateWindow({
    Title = "xloy",
    Author = "xloy",
    Icon = "solar:shield-bold",
    Folder = "xloy",
    Size = UDim2.fromOffset(500, 420),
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

-- ================= 对外接口 (先注册: 后面建界面中途报错也能调 destroy) =================
local busy, destroyed = false, false

-- ================= 对外接口 =================

local API
API = {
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
        pcall(function() Window:Destroy() end)
        if _G.StOrielLoader == API then _G.StOrielLoader = nil end
        if _G.xloyLoader == API then _G.xloyLoader = nil end
        if type(getgenv) == "function" then
            pcall(function()
                local g = getgenv()
                if g.StOrielLoader == API then g.StOrielLoader = nil end
                if g.xloyLoader == API then g.xloyLoader = nil end
            end)
        end
    end,
}

_G.StOrielLoader = API
_G.xloyLoader = API
if type(getgenv) == "function" then
    pcall(function()
        local g = getgenv()
        g.StOrielLoader = API
        g.xloyLoader = API
    end)
end

Window:Tag({ Title = "Loader v4", Color = "ElementBackground" })

local function notify(title, content)
    pcall(function()
        WindUI:Notify({ Title = title, Content = content, Icon = "solar:bell-bold", Duration = 4 })
    end)
end

local lastResult, lastOK = "就绪", nil

local function stateText()
    local s = {}
    for _, k in ipairs(CFG.order) do
        s[#s + 1] = FILES[k].title .. ":" .. (isRunning(k) and "ON" or "OFF")
    end
    return table.concat(s, "  ")
end

local function refresh()
    if destroyed then return end
    print("[xloy Loader] 状态: " .. stateText())
end

local function act(name, work)
    if busy or destroyed then return end
    busy = true
    lastResult = name .. " 执行中..."
    lastOK = nil
    print("[xloy Loader] " .. lastResult)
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
        print("[xloy Loader] " .. lastResult)
        if lastOK == true then
            notify("脚本加载成功", name .. " 已完成")
            toast("xloy 脚本加载成功", name .. " 已完成")
        elseif lastOK == false then
            notify("脚本加载失败", msg)
            toast("xloy 脚本加载失败", "看控制台 [xloy Loader] 行")
        else
            notify(name, msg)
        end
    end)
end

local tabMain = Window:Tab({ Title = "加载", Icon = "download" })
local secMain = tabMain:Section({ Title = "三件套", Box = true, BoxBorder = true, Opened = true })
secMain:Button({
    Title = "启动 Stealth + Hub",
    Desc = "全卸旧实例后按顺序装 Stealth → Hub",
    Icon = "play",
    Callback = function() act("启动", function() return loadSet({ "stealth", "hub" }) end) end,
})
secMain:Button({
    Title = "全部 (含 Probe)",
    Desc = "Stealth → Hub → Probe",
    Icon = "package",
    Callback = function() act("全部", function() return loadSet(CFG.order) end) end,
})
secMain:Button({
    Title = "只加 Probe",
    Desc = "不动已在跑的 Stealth / Hub",
    Icon = "radio",
    Callback = function() act("Probe", function() return loadProbeOnly() end) end,
})
secMain:Button({
    Title = "全部卸载",
    Desc = "按 Probe → Hub → Stealth 还原 namecall hook",
    Icon = "trash-2",
    Callback = function()
        act("全卸", function()
            local n = unloadAll()
            task.wait(0.2)
            return "已卸载 " .. n .. " 个"
        end)
    end,
})

local secInfo = tabMain:Section({ Title = "源与状态", Box = true, BoxBorder = true, Opened = true })
secInfo:Button({
    Title = "检测源文件",
    Desc = "远程源 + 本地候选目录能否读到三个 .lua",
    Icon = "search",
    Callback = function() act("检测", function() return detectFiles() end) end,
})
secInfo:Button({
    Title = "刷新状态",
    Desc = "把 Stealth / Hub / Probe 运行状态打到控制台",
    Icon = "refresh-cw",
    Callback = function() refresh() end,
})

tabMain:Paragraph({
    Title = "加载成功 / 失败提示",
    Desc = "每次加载结束: 控制台打印 [OK] 脚本加载成功 / [FAIL] 脚本加载失败; WindUI Notify 和系统通知条同步弹, 失败会写明哪个模块、什么原因。",
    Icon = "solar:info-circle-bold",
})

local bases = remoteBases()
print(string.format("[xloy Loader] 就绪 v4(WindUI), readfile=%s, loadstring=%s, github=%s, 远程=%s",
    tostring(FS.read ~= nil), tostring(type(loadstring) == "function"),
    CFG.github ~= "" and CFG.github or "未配置",
    #bases > 0 and bases[1] or "未配置"))
