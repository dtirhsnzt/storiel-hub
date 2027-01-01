--[[
    StOriel StaminaDiag v3 · 圣奥里 (StOriel) 体力定位诊断 (只读, 不改游戏)
    ------------------------------------------------------------
    用法: 进游戏让体力掉一点(90 多), 执行这一行(最后一定要带 ()):
      loadstring(game:HttpGet("https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/scripts/StOriel_StaminaDiag.lua"))()
    输出: 控制台 + 抓包数据/StOriel_stamina_diag.txt (+ trace 文件) + 剪贴板(可用时)
    v3 在 v2 基础上新增 (v2 结果: 体力不在属性/Value, 在 Framework.Core / Framework.Character 里):
      6) Framework 模块探查: require 返回表的键 / getsenv 里数字和相关键 / 函数 upvalue 中带 stamina 的
      7) TRACE: 临时 hook __namecall 抓一次游戏自己发的 setStaminaOrFood,
         打印调用栈(帧) + 每帧函数的 upvalue 名/类型/值 —— 直接定位到存体力那个变量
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
local function log(s)
    pcall(function() print(s) end)
end

add("=== StOriel StaminaDiag v3 ===", os.date("%Y-%m-%d %H:%M:%S"), "PlaceId=" .. tostring(game.PlaceId))

local KWS = { "stam", "energy", "endur", "exhaust", "tired", "food", "hunger" }
local function hit(s)
    s = tostring(s):lower()
    for _, k in ipairs(KWS) do
        if s:find(k, 1, true) then return true end
    end
    return false
end

local function describe(v)
    local t = type(v)
    if t == "number" then
        if v == math.floor(v) then return tostring(v) end
        return string.format("%.4f", v)
    elseif t == "string" then
        local s = v:gsub("\n", " ")
        if #s > 40 then s = s:sub(1, 37) .. "..." end
        return string.format("%q", s)
    elseif t == "table" then
        local n = 0
        for _ in pairs(v) do n = n + 1 if n > 50 then break end end
        return "table(" .. n .. ")"
    elseif t == "function" then return "function"
    elseif t == "userdata" then return "userdata"
    end
    return tostring(v)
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

-- 2) 本地 ValueBase / 对象名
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
        if hit(d.Name) then add("obj", d.ClassName, d:GetFullName()) end
    end
end)

-- 3) 字节码扫描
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

-- 4) Stealth 状态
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

-- 6) Framework 模块探查
do
    local ps = LP:FindFirstChild("PlayerScripts")
    local fw = ps and (ps:FindFirstChild("Framework") or ps:FindFirstChild("framework"))
    if not fw then
        add("fw", "PlayerScripts/Framework 不存在; PlayerScripts 子项:", tostring(ps and #ps:GetChildren() or "nil"))
    else
        local names = {}
        local list = fw:GetChildren()
        for _, d in ipairs(list) do names[#names + 1] = d.Name .. "(" .. d.ClassName .. ")" end
        add("fw", "Framework 子项:", table.concat(names, ", "))
        local want = { Core = true, Character = true }
        for _, d in ipairs(list) do
            if want[d.Name] and (d:IsA("ModuleScript") or d:IsA("LocalScript")) then
                add("fw", "---", d.ClassName, d.Name)
                -- require 返回值
                if d:IsA("ModuleScript") then
                    local okR, mod = pcall(require, d)
                    if okR then
                        if type(mod) == "table" then
                            local fields, nf = {}, 0
                            for k, v in pairs(mod) do
                                nf = nf + 1
                                if nf > 40 then break end
                                fields[#fields + 1] = tostring(k) .. ":" .. type(v)
                            end
                            add("fw", "  require表键(" .. tostring(nf) .. "):", table.concat(fields, ", "))
                            for k, v in pairs(mod) do
                                local ks = tostring(k):lower()
                                if ks:find("stam") or ks:find("food") then
                                    add("fw", "  字段", tostring(k), "=", type(v), describe(v))
                                end
                                if type(v) == "table" then
                                    for k2, v2 in pairs(v) do
                                        local k2s = tostring(k2):lower()
                                        if k2s:find("stam") or k2s:find("food") then
                                            add("fw", "  嵌套", tostring(k) .. "." .. tostring(k2), "=", type(v2), describe(v2))
                                        end
                                    end
                                end
                            end
                        else
                            add("fw", "  require返回:", type(mod), describe(mod))
                        end
                    else
                        add("fw", "  require失败:", tostring(mod))
                    end
                end
                -- getsenv: 数字键 / 相关键 / 函数 upvalue 里叫 stamina 的
                if type(getsenv) == "function" then
                    local okE, env = pcall(getsenv, d)
                    if okE and type(env) == "table" then
                        local rel, nums = {}, {}
                        for k, v in pairs(env) do
                            local ks = tostring(k)
                            local kl = ks:lower()
                            if type(v) == "number" and (v >= 0 and v <= 100) then
                                nums[#nums + 1] = ks .. "=" .. describe(v)
                            elseif kl:find("stam") or kl:find("food") or kl:find("char") then
                                rel[#rel + 1] = ks .. ":" .. type(v)
                            end
                        end
                        add("fw", "  env数字0~100(" .. tostring(#nums) .. "):", table.concat(nums, ", "))
                        add("fw", "  env相关键(" .. tostring(#rel) .. "):", table.concat(rel, ", "))
                        local upHits = 0
                        for k, v in pairs(env) do
                            if type(v) == "function" and upHits < 25 then
                                pcall(function()
                                    for i = 1, 40 do
                                        local nm, val = debug.getupvalue(v, i)
                                        if nm == nil then break end
                                        if hit(nm) then
                                            upHits = upHits + 1
                                            add("fw", "  env函数", tostring(k), "up" .. tostring(i), tostring(nm), type(val), describe(val))
                                            if upHits >= 25 then break end
                                        end
                                    end
                                end)
                            end
                        end
                        if upHits == 0 then add("fw", "  env函数里没有名字含 stamina/food 的 upvalue") end
                    else
                        add("fw", "  getsenv失败:", tostring(env))
                    end
                end
            end
        end
    end
end

-- 输出 v3 第 1 段
local firstText = table.concat(out, "\n")
log(firstText)

local function tryWrite(paths, text, label)
    local wrote, tried = nil, {}
    for _, p in ipairs(paths) do
        local dir = p:match("^(.*)/[^/]+$")
        if dir and dir ~= "" and type(isfolder) == "function" and type(makefolder) == "function" then
            pcall(function() if not isfolder(dir) then makefolder(dir) end end)
        end
        local okw, errw = false, nil
        if type(writefile) == "function" then
            local ok1, err1 = pcall(writefile, p, text .. "\n")
            okw, errw = ok1, err1
        end
        if not okw and type(appendfile) == "function" then
            local ok2, err2 = pcall(appendfile, p, text .. "\n")
            if ok2 then okw = true else errw = errw or err2 end
        end
        tried[#tried + 1] = tostring(p) .. " -> " .. (okw and "OK" or ("FAIL: " .. tostring(errw)))
        if okw then wrote = p break end
    end
    if wrote then log("[StaminaDiag] " .. label .. " 已写入: " .. tostring(wrote))
    else log("[StaminaDiag] " .. label .. " 写入失败: " .. table.concat(tried, " | ")) end
    return wrote
end

local basePaths = {
    "抓包数据/StOriel_stamina_diag.txt",
    "StOriel_stamina_diag.txt",
    "Delta/Workspace/StOriel_stamina_diag.txt",
    "Delta/Workspace/抓包数据/StOriel_stamina_diag.txt",
    "/sdcard/Delta/Workspace/抓包数据/StOriel_stamina_diag.txt",
    "/sdcard/Delta/Workspace/StOriel_stamina_diag.txt",
    "/storage/emulated/0/Delta/Workspace/抓包数据/StOriel_stamina_diag.txt",
    "/storage/emulated/0/Delta/Workspace/StOriel_stamina_diag.txt",
}
tryWrite(basePaths, firstText, "diag v3")

-- 7) TRACE: 抓游戏自己发的 setStaminaOrFood, 打印调用栈和 upvalue
do
    local traceOut = {}
    local function tadd(...)
        local t = {}
        for i = 1, select("#", ...) do t[i] = tostring(select(i, ...)) end
        traceOut[#traceOut + 1] = table.concat(t, " ")
    end
    local gi = (type(debug) == "table") and (debug.getinfo or debug.info) or nil

    local function dumpTrace(val)
        tadd("=== STAMINA TRACE ===", os.date("%H:%M:%S"), "value=" .. tostring(val))
        if not gi then tadd("no debug.getinfo"); return end
        for lv = 1, 16 do
            local ok, i = pcall(gi, lv, "fns")
            if not ok or type(i) ~= "table" or not i.func then break end
            tadd("frame", lv, "what=" .. tostring(i.what), "name=" .. tostring(i.name),
                "src=" .. tostring(i.short_src or i.source), "line=" .. tostring(i.currentline))
            local total, shown = 0, 0
            for k = 1, 80 do
                local ok2, nm, v = pcall(debug.getupvalue, i.func, k)
                if not ok2 or nm == nil then break end
                total = total + 1
                local isCand = false
                if type(v) == "number" and v >= 0 and v <= 100 then isCand = true end
                if hit(nm) then isCand = true end
                if isCand and shown < 25 then
                    shown = shown + 1
                    tadd("    up", k, tostring(nm), type(v), describe(v))
                end
            end
            tadd("    (upvalue 共", total, "个, 显示候选", shown, "个)")
        end
    end

    local remote = RS:FindFirstChild("Remote")
    local PE = remote and remote:FindFirstChild("PlayerEvent")
    local TR = { hits = 0, done = false, hooked = false }
    local oldNamecall, hookedFn

    if not PE then
        tadd("=== STAMINA TRACE === 没找到 PlayerEvent")
    elseif type(getrawmetatable) ~= "function" then
        tadd("=== STAMINA TRACE === 没有 getrawmetatable")
    else
        local function tracer(self, ...)
            if not TR.done and self == PE then
                local okM, m = pcall(getnamecallmethod)
                if okM and m == "FireServer" then
                    local okA, a1, a2, a3 = pcall(function(...)
                        local a = table.pack(...)
                        return a[1], a[2], a[3]
                    end, ...)
                    if okA and a1 == "setStaminaOrFood" and a2 == "stamina" then
                        TR.hits = TR.hits + 1
                        pcall(dumpTrace, a3)
                        if TR.hits >= 2 then TR.done = true end
                    end
                end
            end
            return oldNamecall(self, ...)
        end
        local okI = pcall(function()
            local mt = getrawmetatable(game)
            local prev = mt.__namecall
            if type(prev) ~= "function" then error("__namecall 不是函数") end
            oldNamecall = prev
            local fn = tracer
            if type(newcclosure) == "function" then
                local okn, w = pcall(newcclosure, tracer)
                if okn and type(w) == "function" then fn = w end
            end
            if type(setreadonly) == "function" then setreadonly(mt, false) end
            mt.__namecall = fn
            if type(setreadonly) == "function" then setreadonly(mt, true) end
            hookedFn = fn
            TR.hooked = true
        end)
        if not okI and type(hookmetamethod) == "function" then
            local ok2, old = pcall(function()
                return hookmetamethod(game, "__namecall", function(self, ...)
                    return tracer(self, ...)
                end)
            end)
            if ok2 and type(old) == "function" then
                oldNamecall = old
                TR.hooked = true
            end
        end
        if TR.hooked then
            log("[StaminaDiag] TRACE 已装, 等游戏自己发 setStaminaOrFood (体力往下掉时触发)...")
            task.spawn(function()
                local waited = 0
                while waited < 25 and not TR.done do
                    task.wait(1)
                    waited = waited + 1
                end
                if not TR.done and TR.hits == 0 then
                    tadd("=== STAMINA TRACE === 25 秒内没抓到 setStaminaOrFood (体力没下降? 或 game 走别的函数)")
                end
                -- 卸 hook
                if hookedFn and type(getrawmetatable) == "function" then
                    pcall(function()
                        local mt = getrawmetatable(game)
                        if type(setreadonly) == "function" then setreadonly(mt, false) end
                        if mt.__namecall == hookedFn then mt.__namecall = oldNamecall end
                        if type(setreadonly) == "function" then setreadonly(mt, true) end
                    end)
                else
                    pcall(function()
                        if type(oldNamecall) == "function" then
                            for _, lv in ipairs({ 1, 2 }) do
                                -- best effort restore via hookmetamethod fallback
                                if type(hookmetamethod) == "function" then
                                    pcall(hookmetamethod, game, "__namecall", oldNamecall)
                                    break
                                end
                            end
                        end
                    end)
                end
                local t = table.concat(traceOut, "\n")
                log(t)
                local paths = {
                    "抓包数据/StOriel_stamina_trace.txt",
                    "StOriel_stamina_trace.txt",
                    "Delta/Workspace/StOriel_stamina_trace.txt",
                    "Delta/Workspace/抓包数据/StOriel_stamina_trace.txt",
                    "/sdcard/Delta/Workspace/抓包数据/StOriel_stamina_trace.txt",
                    "/storage/emulated/0/Delta/Workspace/抓包数据/StOriel_stamina_trace.txt",
                }
                tryWrite(paths, t, "trace")
                if type(setclipboard) == "function" then
                    pcall(setclipboard, t)
                    log("[StaminaDiag] trace 已复制剪贴板")
                end
            end)
        else
            log("[StaminaDiag] TRACE 装不上 __namecall")
        end
    end
end

if type(listfiles) == "function" then
    local okL, lf = pcall(listfiles, "")
    if okL and type(lf) == "table" then
        local hits = {}
        for _, f in ipairs(lf) do
            local sf = tostring(f):lower()
            if sf:find("stamina", 1, true) or sf:find("抓包数据", 1, true) then
                hits[#hits + 1] = tostring(f)
            end
        end
        if #hits > 0 then
            log("[StaminaDiag] listfiles 找到: " .. table.concat(hits, " | "))
        else
            log("[StaminaDiag] listfiles 没找到 stamina / 抓包数据 相关路径")
        end
    end
end

if type(setclipboard) == "function" then
    local okc = pcall(setclipboard, firstText)
    log(okc and "[StaminaDiag] 第一段已复制到剪贴板" or "[StaminaDiag] 剪贴板不可用")
end

log("[StaminaDiag] 完成第一段; TRACE 结果会在抓到/25 秒后打印并另存 trace 文件")
