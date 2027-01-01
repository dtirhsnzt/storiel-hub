--[[
    StOriel StaminaDiag v1 · 圣奥里 (StOriel) 体力定位诊断 (只读, 不改游戏)
    ------------------------------------------------------------
    用法: 进游戏让体力掉一点(90 多), 执行这一行:
      loadstring(game:HttpGet("https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/scripts/StOriel_StaminaDiag.lua"))()
    输出: 控制台 + 抓包数据/StOriel_stamina_diag.txt + 剪贴板(可用时)
    查什么:
      1. 本地玩家 / 角色 / Humanoid 的 Attributes (有没有 Stamina 之类的属性)
      2. PlayerGui / Backpack / ReplicatedStorage / Workspace.Characters 里
         名字含 stamina/energy/endur/exhaust/tired/food/hunger 的 ValueBase 和对象
      3. PlayerScripts / PlayerGui / ReplicatedFirst 里字节码含 setStaminaOrFood 或 stamina 的脚本
      4. StOrielStealth 状态 (setStaminaOrFood 是否被限频 / 拦截 / 告警)
      5. 执行器能力 (getscriptbytecode / getsenv / hookfunction / debug.getupvalue)
]]

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RF = game:GetService("ReplicatedFirst")
local LP = Players.LocalPlayer

local out = {}
local function add(...)
    local t = {}
    for i = 1, select("#", ...) do t[#t + 1] = tostring(select(i, ...)) end
    out[#out + 1] = table.concat(t, " ")
end

add("=== StOriel StaminaDiag v1 ===", os.date("%Y-%m-%d %H:%M:%S"), "PlaceId=" .. tostring(game.PlaceId))

local KWS = { "stam", "energy", "endur", "exhaust", "tired", "food", "hunger" }
local function hit(s)
    s = tostring(s):lower()
    for _, k in ipairs(KWS) do
        if s:find(k, 1, true) then return true end
    end
    return false
end

-- 1) Attributes
local ch = LP.Character
local hum = ch and ch:FindFirstChildOfClass("Humanoid")
local function dumpAttrs(tag, obj)
    if not obj then add("attr", tag, "(nil)"); return end
    local ok, attrs = pcall(function() return obj:GetAttributes() end)
    if not ok or type(attrs) ~= "table" then add("attr", tag, "(读取失败)"); return end
    local n = 0
    for k, v in pairs(attrs) do
        n = n + 1
        add("attr", tag, tostring(k), "=", tostring(v))
    end
    if n == 0 then add("attr", tag, "(无属性)") end
end
dumpAttrs("Player", LP)
dumpAttrs("Character", ch)
dumpAttrs("Humanoid", hum)

-- 2) 可能的本地体力存储 (ValueBase / 对象名)
local roots = { LP, RS }
local chars = workspace:FindFirstChild("Characters")
if chars then roots[#roots + 1] = chars end
for _, root in ipairs(roots) do
    local tag = tostring(root.Name)
    pcall(function()
        for _, d in ipairs(root:GetDescendants()) do
            if d:IsA("ValueBase") and hit(d.Name) then
                add("val", tag, d.ClassName, d:GetFullName(), "=", tostring(d.Value))
            end
        end
    end)
end
pcall(function()
    for _, d in ipairs(LP:GetDescendants()) do
        if hit(d.Name) then
            add("obj", d.ClassName, d:GetFullName())
        end
    end
end)

-- 3) 扫描本地脚本字节码, 找谁在处理 setStaminaOrFood / stamina
local scriptHits = 0
if type(getscriptbytecode) == "function" then
    local function scan(c)
        if not c then return end
        pcall(function()
            for _, d in ipairs(c:GetDescendants()) do
                if d:IsA("LuaSourceContainer") then
                    local ok, bc = pcall(function() return getscriptbytecode(d) end)
                    if ok and type(bc) == "string" and #bc > 0 then
                        local hasVerb = bc:find("setStaminaOrFood", 1, true) ~= nil
                        local hasStam = bc:find("stamina", 1, true) ~= nil
                        if hasVerb or hasStam then
                            scriptHits = scriptHits + 1
                            add("script", d.ClassName, d:GetFullName(), "setStaminaOrFood=" .. tostring(hasVerb), "stamina=" .. tostring(hasStam), "len=" .. tostring(#bc))
                        end
                    end
                end
            end
        end)
    end
    scan(LP:FindFirstChild("PlayerScripts"))
    scan(LP:FindFirstChild("PlayerGui"))
    scan(RF)
    scan(game:GetService("StarterPlayer"))
    add("script", "命中脚本数=" .. tostring(scriptHits))
else
    add("script", "getscriptbytecode 不可用, 跳过字节码扫描")
end

-- 4) Stealth 状态 (setStaminaOrFood 有没有被限频/拦截)
local g = _G
if type(getgenv) == "function" then
    local ok, env = pcall(getgenv)
    if ok and type(env) == "table" then g = env end
end
if type(g.StOrielStealthStatus) == "function" then
    local ok, st = pcall(g.StOrielStealthStatus)
    if ok and type(st) == "table" then
        local tb = st.throttledBy or {}
        local bb = st.blockedBy or {}
        add("stealth", "hook=" .. tostring(st.hook), "blocked=" .. tostring(st.blocked), "throttled=" .. tostring(st.throttled))
        add("stealth", "setStaminaOrFood throttled=" .. tostring(tb.setStaminaOrFood or 0), "blocked=" .. tostring(bb.setStaminaOrFood or 0))
        add("stealth", "alerts=" .. tostring(st.alerts), "hookReinstalls=" .. tostring(st.hookReinstalls), "quietDropped=" .. tostring(st.quietDropped))
    else
        add("stealth", "StOrielStealthStatus 调用失败")
    end
else
    add("stealth", "StOrielStealthStatus 不存在 (Stealth 未加载)")
end

-- 5) 执行器能力
add("caps",
    "getscriptbytecode=" .. type(getscriptbytecode),
    "getscriptclosure=" .. type(getscriptclosure),
    "getsenv=" .. type(getsenv),
    "hookfunction=" .. type(hookfunction),
    "getrawmetatable=" .. type(getrawmetatable),
    "debug=" .. type(debug),
    "debug.getupvalue=" .. tostring(type(debug) == "table" and type(debug.getupvalue) or "nil"))

-- 输出: 控制台 + 文件 + 剪贴板
local text = table.concat(out, "\n")
local okP, errP = pcall(function() print(text) end)
if not okP then warn("[StaminaDiag] print 失败: " .. tostring(errP)) end

local paths = {
    "抓包数据/StOriel_stamina_diag.txt",
    "StOriel_stamina_diag.txt",
    "Delta/Workspace/抓包数据/StOriel_stamina_diag.txt",
    "/sdcard/Delta/Workspace/抓包数据/StOriel_stamina_diag.txt",
    "/storage/emulated/0/Delta/Workspace/抓包数据/StOriel_stamina_diag.txt",
}
local wrote = nil
if type(writefile) == "function" or type(appendfile) == "function" then
    for _, p in ipairs(paths) do
        local dir = p:match("^(.*)/[^/]+$")
        if dir and dir ~= "" and type(isfolder) == "function" and type(makefolder) == "function" then
            pcall(function() if not isfolder(dir) then makefolder(dir) end end)
        end
        local okw
        if type(writefile) == "function" then
            okw = pcall(writefile, p, text .. "\n")
        else
            okw = pcall(appendfile, p, text .. "\n")
        end
        if okw then wrote = p break end
    end
end
if wrote then print("[StaminaDiag] 已写入: " .. wrote .. "  (把内容发我)") end
if type(setclipboard) == "function" then
    pcall(setclipboard, text)
    print("[StaminaDiag] 已复制到剪贴板")
end
print("[StaminaDiag] 完成")
