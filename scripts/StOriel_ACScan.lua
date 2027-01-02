--[[
    StOriel ACScan v1.2 · 圣奥里 (StOriel) 反作弊侦查 (只读, 不改游戏)
    ------------------------------------------------------------
    用途: 被 267 体验封禁 / 想弄清它到底怎么判定时, 把游戏里和"封禁/检测/上报"相关的
          本地脚本(含字节码字符串)扫出来, 看它检查什么、往哪个 remote 上报。
    用法:
      loadstring(game:HttpGet("https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/scripts/StOriel_ACScan.lua"))()
    输出: 控制台 + 抓包数据/StOriel_acscan.txt (多路径回退) + 剪贴板
    查什么:
      1. 所有 LuaSourceContainer 字节码里命中反作弊关键词的脚本 + 命中处上下文字符串
      2. 名字含 flag/ban/kick/report/anti/detect/guard/audit/analytics 等的 remote
      3. 现有 remote 数量 / 脚本数量 / 执行器反编译能力 (decompile / getscriptbytecode)
]]

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RF = game:GetService("ReplicatedFirst")
local LP = Players.LocalPlayer

local out = {}
local function add(...)
    local t = {}
    for i = 1, select("#", ...) do t[i] = tostring(select(i, ...)) end
    out[#out + 1] = table.concat(t, " ")
end

add("=== StOriel ACScan v1.2 ===", os.date("%Y-%m-%d %H:%M:%S"), "PlaceId=" .. tostring(game.PlaceId))

-- 关键词 (小写匹配)
local KEYWORDS = {
    "anticheat", "anti_cheat", "anti-cheat", "exploit", "exploiter", "hacker", "hacked",
    "cheat", "detect", "kick", "kicked", "ban", "banned", "punish", "punishment",
    "suspicious", "violation", "moderat", "watchdog", "flag", "reportgoogle",
    "analytics", "audit", "guard", "blockeduser", "blacklist", "whitelist",
    -- v1.1: 客户端反作弊常见的"查执行器/查钩子/查界面"关键字
    "getgenv", "hookfunction", "hookmetamethod", "getrawmetatable", "getconnections",
    "getscriptbytecode", "getsenv", "executor", "synapse", "delta", "is_sirhurt",
    "kavo", "windui", "screengui", "storiel", "grabkit",
}

local function clean(s)
    s = s:gsub("[%c]", " ")
    s = s:gsub("%s+", " ")
    return s
end

local function scanContainer(tag, root, seen)
    if not root then return end
    local okAll, list = pcall(function() return root:GetDescendants() end)
    if not okAll or type(list) ~= "table" then return end
    local scanned = 0
    for _, d in ipairs(list) do
        scanned = scanned + 1
        -- v1.2: 每扫 120 个实例让出一帧, 大游戏(几千脚本)扫描时不会卡死
        if scanned % 120 == 0 and type(task) == "table" and type(task.wait) == "function" then
            task.wait()
        end
        if d:IsA("LuaSourceContainer") then
            local full = nil
            pcall(function() full = d:GetFullName() end)
            if full and not seen[full] then
                seen[full] = true
                local okB, bc = pcall(function() return getscriptbytecode(d) end)
                if okB and type(bc) == "string" and #bc > 0 then
                    local low = string.lower(bc)
                    local hits, firstPos = {}, nil
                    for _, kw in ipairs(KEYWORDS) do
                        local a, b = string.find(low, kw, 1, true)
                        if a then
                            hits[#hits + 1] = kw
                            if firstPos == nil then firstPos = a end
                        end
                    end
                    if #hits > 0 then
                        add("ac", d.ClassName, full, "len=" .. tostring(#bc), "kws=" .. table.concat(hits, ","))
                        -- 取命中位置前后字节码窗口 (可读字符串)
                        local n = 0
                        local searched = {}
                        for _, kw in ipairs(hits) do
                            local pos = 1
                            while n < 3 do
                                local a = string.find(low, kw, pos, true)
                                if not a then break end
                                if searched[a] == nil then
                                    searched[a] = true
                                    local s = string.sub(bc, math.max(1, a - 90), math.min(#bc, a + 150))
                                    add("   ctx[" .. kw .. "]", clean(s))
                                    n = n + 1
                                end
                                pos = a + #kw
                                if pos > #bc then break end
                            end
                            if n >= 3 then break end
                        end
                    end
                end
            end
        end
    end
end

local seen = {}
scanContainer("PlayerScripts", LP:FindFirstChild("PlayerScripts"), seen)
scanContainer("PlayerGui", LP:FindFirstChild("PlayerGui"), seen)
scanContainer("ReplicatedStorage", RS, seen)
scanContainer("ReplicatedFirst", RF, seen)
scanContainer("StarterPlayer", game:GetService("StarterPlayer"), seen)
scanContainer("Workspace", workspace, seen)
local seenCount = 0
for _ in pairs(seen) do seenCount = seenCount + 1 end
add("ac", "扫描到的脚本数=" .. tostring(seenCount))

-- 可疑名字的 remote
add("--- 名字可疑的 remote ---")
local RN = { "flag", "ban", "kick", "report", "anti", "detect", "guard", "audit", "analytic", "exploit", "moderat", "adm" }
local foundR = 0
pcall(function()
    for _, d in ipairs(RS:GetDescendants()) do
        if d:IsA("RemoteEvent") or d:IsA("RemoteFunction") or d:IsA("UnreliableRemoteEvent") then
            local nm = string.lower(tostring(d.Name))
            for _, kw in ipairs(RN) do
                if string.find(nm, kw, 1, true) then
                    foundR = foundR + 1
                    add("remote", d.ClassName, d:GetFullName())
                    break
                end
            end
        end
    end
end)
if foundR == 0 then add("remote", "(没找到名字可疑的 remote)") end

-- 执行器能力
add("caps",
    "getscriptbytecode=" .. type(getscriptbytecode),
    "decompile=" .. type(decompile),
    "getscriptclosure=" .. type(getscriptclosure),
    "getsenv=" .. type(getsenv),
    "hookfunction=" .. type(hookfunction),
    "getconnections=" .. type(getconnections))

local text = table.concat(out, "\n")
pcall(function() print(text) end)

local paths = {
    "抓包数据/StOriel_acscan.txt",
    "StOriel_acscan.txt",
    "Delta/Workspace/StOriel_acscan.txt",
    "Delta/Workspace/抓包数据/StOriel_acscan.txt",
    "/sdcard/Delta/Workspace/抓包数据/StOriel_acscan.txt",
    "/sdcard/Delta/Workspace/StOriel_acscan.txt",
    "/storage/emulated/0/Delta/Workspace/抓包数据/StOriel_acscan.txt",
    "/storage/emulated/0/Delta/Workspace/StOriel_acscan.txt",
}
for _, p in ipairs(paths) do
    local dir = p:match("^(.*)/[^/]+$")
    if dir and dir ~= "" and type(isfolder) == "function" and type(makefolder) == "function" then
        pcall(function() if not isfolder(dir) then makefolder(dir) end end)
    end
    local okw = false
    if type(writefile) == "function" then
        local ok1 = pcall(writefile, p, text .. "\n")
        okw = ok1
    end
    if not okw and type(appendfile) == "function" then
        okw = pcall(appendfile, p, text .. "\n")
    end
    if okw then
        pcall(function() print("[ACScan] 已写入: " .. p) end)
        break
    end
end
if type(setclipboard) == "function" then
    pcall(setclipboard, text)
end
pcall(function() print("[ACScan] 完成") end)
