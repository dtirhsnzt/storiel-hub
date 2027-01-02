--[[
    xloy 全能抓包 v1.0.1 · 加载器 (对「全能抓取工具 3.2.82」运行时打补丁后执行)
    基于 mrkfqqwee/QuanNengZhuaQu 3.2.81/11.lua (含 WindUI 1.6.66 + Better Dex 2.5.4, 均 MIT)
    补丁内容:
      1) 品牌改为 「xloy 全能抓包」, 版本 1.0.0
      2) 自动加载反作弊绕过 (StOriel Stealth v8): 最先加载, 我们 hook 叠在它上面; 已有则复用
      3) 默认跳过已抓过的协议 (StOriel 实测名单): PlayerEvent / PlayerFunc / UnreliableEvent 已知 verb,
         AccessData 整条, ReportGoogleAnalyticsEvent / HandshakeSystem 噪声 remote;
         在 namecall 最前面直接放行, 不 pack 参数、不写日志(省手机开销) —— 出站和入站都生效
      4) 启动提示/日志带上反作弊状态
    想全抓(含旧协议): 执行前设 getgenv().GrabKit.Kit.S.intercept.skipKnown = false
    用法: loadstring(game:HttpGet("https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/scripts/xloy_Grab.lua"))()
    首次会下载 9.8MB 原版并缓存为 xloyGrab_base_3.2.82.lua(工作目录), 之后离线从缓存读
]]

local BASE_URL = "https://raw.githubusercontent.com/mrkfqqwee/QuanNengZhuaQu/3.2.81/11.lua"
local CACHE_FILE = "xloyGrab_base_3.2.82.lua"

local function log(s) pcall(function() print("[xloy全能抓包] " .. tostring(s)) end) end

-- 1) 取原版: 本地缓存优先, 没有就下载并缓存
local src = nil
local srcFrom = nil
if type(readfile) == "function" then
    local ok, r = pcall(readfile, CACHE_FILE)
    if ok and type(r) == "string" and #r > 1000000 then
        src = r
        srcFrom = "cache"
        log("使用本地缓存 " .. CACHE_FILE)
    end
end
if not src then
    local okh, body = pcall(function() return game:HttpGet(BASE_URL) end)
    if okh and type(body) == "string" and #body > 1000000 then
        src = body
        srcFrom = "http"
        if type(writefile) == "function" then pcall(writefile, CACHE_FILE, src) end
        log("原版下载完成 " .. tostring(#src) .. " 字节")
    else
        warn("[xloy全能抓包] 下载原版失败: " .. tostring(body))
        return
    end
end

-- 2) 补丁表 (按顺序替换, 每处必须恰好命中一次)
local PATCHES = {
    { -- #1
        old = [==[K.VERSION = "3.2.82"
K.TOOL = "全能抓取工具"]==],
        new = [==[K.VERSION = "1.0.0"
K.TOOL = "xloy 全能抓包"]==],
    },
    { -- #2
        old = [==[		fileLog = true, -- 3.2.9：默认打开文件日志，每条流量同步追加到日志文件
		inboundOn = true, -- 3.2.9：默认打开入站抓包，进游戏就同时记服务器回包
]==],
        new = [==[		fileLog = true, -- 3.2.9：默认打开文件日志，每条流量同步追加到日志文件
		inboundOn = true, -- 3.2.9：默认打开入站抓包，进游戏就同时记服务器回包
		skipKnown = true, -- xloy: 自动跳过已抓过的协议 (StOriel 已知 verb / AccessData / 噪声 remote); 设 false = 全抓
]==],
    },
    { -- #3
        old = [==[	local function captureOut(self, method, args)]==],
        new = [==[	------------------------------------------------------------
	-- xloy 追加：自动跳过已抓过的协议（与 StOriel Probe / CatchAll 同一份已知名单）
	------------------------------------------------------------
	local KX_KNOWN_VERBS = {
		PlayerEvent = { addScriptObject = true, bullet = true, callsignChanged = true, charCheckpoint = true,
			charPivotTo = true, charRotType = true, clearVehicleCustomizationCreatedLocally = true, combatMode = true,
			controlsGuide = true, createWaypoint = true, customTweenService = true, damage = true, displayTip = true,
			emit = true, emitBlood = true, enterLocation = true, equipItem = true, guideCompleted = true,
			humFloor = true, humanoidState = true, indicator = true, insideLocation = true, interacted = true,
			loaded = true, modifyInventory = true, notify = true, playDispatch = true, propertyListener = true,
			questCompleted = true, questFastTravel = true, ragdoll = true, removeScriptObject = true,
			runOverVictim = true, selectiveObjReplicaSystem = true, sendMessageLocally = true,
			sendPhoneNotification = true, setStaminaOrFood = true, setVehicleDynamicLights = true,
			specialItemEquipped = true, starving = true, switchTrafficLights = true, takeDamage = true,
			tipLearned = true, tired = true, toolGrip = true, train = true, tweenServiceSet = true,
			vehicle = true, vehicleCollisionEmitters = true, violation = true, walkBlend = true,
			wantedPointsReason = true, ELS = true, platform = true, focusCamera = true, stopRefuel = true },
		PlayerFunc = { enterVehicle = true, entranceOpenAndClose = true, equipSpecialItem = true,
			hackingMinigame = true, handcuff = true, hideCharacterLocation = true, isPlayersVehicleBeingTowed = true,
			isPlayersVehicleStolen = true, miniGolf = true, moveVehicleInsideOutside = true, readData = true,
			readTextFilterResult = true, selectiveObjReplicaSystem = true, talkToMission = true,
			getTrackedPrompts = true, firstTimeSpawn = true, stopRespawnCharacter = true, sit = true,
			refuel = true },
		UnreliableEvent = { charRot = true },
	}
	local KX_KNOWN_LABELS = { AccessData = true }
	local KX_NOISE = { "ReportGoogleAnalyticsEvent", "HandshakeSystem" }

	local function kxName(inst)
		if inst == nil then return nil end
		local ok, n = pcall(function() return inst.Name end)
		if ok and type(n) == "string" then return n end
		return nil
	end

	-- 已抓过的协议返回 true（出站/入站通用）
	local function KX_skipKnown(inst, args)
		local S = K.S
		if S.intercept.skipKnown ~= true then return false end
		local nm = kxName(inst)
		if nm == nil then return false end
		if KX_KNOWN_LABELS[nm] then return true end
		for i = 1, #KX_NOISE do
			if string.find(nm, KX_NOISE[i], 1, true) ~= nil then return true end
		end
		local verb = args ~= nil and args[1] or nil
		if type(verb) == "string" then
			local set = KX_KNOWN_VERBS[nm]
			if set ~= nil and set[verb] then return true end
		end
		return false
	end

	local function captureOut(self, method, args)]==],
    },
    { -- #4
        old = [==[		if S.capturing then
			-- 1.99.0：同上，忽略名单非字符串交给 M.isIgnored 判 false，少调一次 type
			local itxt = it.ignoreList
			if itxt == nil or itxt == "" or not M.isIgnored(self) then
				local scr, line = M.callerInfo()
				M.addLog("出站", self, method, args, blocked, scr, line)
			end
		end
]==],
        new = [==[		if S.capturing then
			-- 1.99.0：同上，忽略名单非字符串交给 M.isIgnored 判 false，少调一次 type
			local itxt = it.ignoreList
			if itxt == nil or itxt == "" or not M.isIgnored(self) then
				-- xloy: 已抓过的协议不记录（拦截照旧生效）
				if KX_skipKnown(self, args) then
					S.stats.skippedKnown = (S.stats.skippedKnown or 0) + 1
				else
					local scr, line = M.callerInfo()
					M.addLog("出站", self, method, args, blocked, scr, line)
				end
			end
		end
]==],
    },
    { -- #5
        old = [==[		local ent = nil
		if S.capturing and not S.replaying then
			-- 2.0.0：同上，忽略名单非字符串交给 M.isIgnored 判 false，少调一次 type
			local itxt = it.ignoreList
			if itxt == nil or itxt == "" or not M.isIgnored(inst) then
				local scr, line = M.callerInfo()
				ent = M.addLog("入站", inst, kind, args, blocked, scr, line)
			end
		end
]==],
        new = [==[		local ent = nil
		if S.capturing and not S.replaying then
			-- 2.0.0：同上，忽略名单非字符串交给 M.isIgnored 判 false，少调一次 type
			local itxt = it.ignoreList
			if itxt == nil or itxt == "" or not M.isIgnored(inst) then
				-- xloy: 已抓过的协议不记录（拦截照旧生效）
				if KX_skipKnown(inst, args) then
					S.stats.skippedKnown = (S.stats.skippedKnown or 0) + 1
				else
					local scr, line = M.callerInfo()
					ent = M.addLog("入站", inst, kind, args, blocked, scr, line)
				end
			end
		end
]==],
    },
    { -- #6
        old = [==[			if S.hook.suppress == true or S.replaying or S.closed then
				if t0 ~= nil then
					return timedPass(t0, self, ...)
				end
				return old(self, ...)
			end
			local args = packN(...)
]==],
        new = [==[			if S.hook.suppress == true or S.replaying or S.closed then
				if t0 ~= nil then
					return timedPass(t0, self, ...)
				end
				return old(self, ...)
			end
			-- xloy: 已抓过的协议在最前面直接放行：不 pack 参数、不进采集、不写文件（省手机开销）
			if S.intercept.skipKnown == true then
				local v1 = select(1, ...)
				if type(v1) == "string" then
					local okn, nmx = pcall(kxName, self)
					if okn and nmx ~= nil then
						local kset = KX_KNOWN_VERBS[nmx]
						if KX_KNOWN_LABELS[nmx] or (kset ~= nil and kset[v1]) then
							return old(self, ...)
						end
					end
				end
			end
			local args = packN(...)
]==],
    },
    { -- #7
        old = [==[	task.spawn(function()
		local bT0 = os.clock() -- 1.7.0：启动线程总计时
		task.wait(0.1)
]==],
        new = [==[	task.spawn(function()
		local bT0 = os.clock() -- 1.7.0：启动线程总计时
		-- xloy: 先在挂钩子之前加载反作弊绕过 Stealth（已加载则复用）
		local kxStealth = "未加载"
		local okSt, stRes = pcall(function()
			local g0 = _G
			if type(getgenv) == "function" then
				local okE, env = pcall(getgenv)
				if okE and type(env) == "table" then g0 = env end
			end
			if type(rawget(g0, "StOrielStealth")) == "table" or type(rawget(_G, "StOrielStealth")) == "table" then
				return "已有 Stealth, 直接复用"
			end
			local url = "https://raw.githubusercontent.com/dtirhsnzt/storiel-hub/main/scripts/StOriel_Stealth.lua"
			local src2 = nil
			local okh, body = pcall(function() return game:HttpGet(url) end)
			if okh and type(body) == "string" and #body > 500 then src2 = body end
			if not src2 then
				for _, p in ipairs({ "scripts/StOriel_Stealth.lua", "StOriel_Stealth.lua" }) do
					local okr, r = pcall(readfile, p)
					if okr and type(r) == "string" and #r > 500 then src2 = r break end
				end
			end
			if not src2 then return "跳过(没拿到 Stealth 源码)" end
			if type(loadstring) ~= "function" then return "跳过(执行器没有 loadstring)" end
			local fn, err = loadstring(src2, "=StOriel_Stealth")
			if type(fn) ~= "function" then return "失败(编译): " .. tostring(err) end
			local okr, rerr = pcall(fn)
			if not okr then return "失败(运行): " .. tostring(rerr) end
			if type(rawget(g0, "StOrielStealth")) == "table" or type(rawget(_G, "StOrielStealth")) == "table" then
				return "OK"
			end
			return "已执行但未产出 StOrielStealth"
		end)
		kxStealth = okSt and (type(stRes) == "string" and stRes or tostring(stRes)) or ("失败: " .. tostring(stRes))
		K.S.stealthState = kxStealth
		pcall(function() print("[xloy 全能抓包] 反作弊绕过: " .. tostring(kxStealth)) end)
		task.wait(0.1)
]==],
    },
    { -- #8
        old = [==[K.notify(K.TOOL .. " v" .. K.VERSION, string.format("扫到 %d 个远程、%d 个脚本、%d 个资源。去游戏里玩一会儿，回来在「开始」页点绿色按钮，就能一键发给 AI。", #K.S.remotes, #K.S.scripts, K.res.totalCount()), "solar:compass-bold", 6)]==],
        new = [==[K.notify(K.TOOL .. " v" .. K.VERSION, string.format("反作弊绕过：%s；扫到 %d 个远程、%d 个脚本、%d 个资源（已抓过的协议自动跳过）。去游戏里玩一会儿，回来在「开始」页点绿色按钮，就能一键发给 AI。", tostring(K.S.stealthState or "?"), #K.S.remotes, #K.S.scripts, K.res.totalCount()), "solar:compass-bold", 6)]==],
    },
}

-- 3.0) 校验缓存: 补丁 #1 的锚点必须在, 否则说明缓存损坏/原版更新 → 丢掉缓存重新下载一次
do
    local a = string.find(src, PATCHES[1].old, 1, true)
    if a == nil and srcFrom == "cache" then
        log("本地缓存与当前原版不匹配, 重新下载...")
        if type(delfile) == "function" then pcall(delfile, CACHE_FILE) elseif type(deletefile) == "function" then pcall(deletefile, CACHE_FILE) end
        local okh2, body2 = pcall(function() return game:HttpGet(BASE_URL) end)
        if okh2 and type(body2) == "string" and #body2 > 1000000 then
            src = body2
            srcFrom = "http"
            if type(writefile) == "function" then pcall(writefile, CACHE_FILE, src) end
            log("重新下载原版完成 " .. tostring(#src) .. " 字节")
        end
    end
end

local allOk = true
for i = 1, #PATCHES do
    local p = PATCHES[i]
    local a, b = string.find(src, p.old, 1, true)
    if a == nil then
        allOk = false
        warn("[xloy全能抓包] 补丁 #" .. i .. " 没匹配上(原版被更新?); 直接跑原版(无反作弊绕过/不跳过旧协议)")
        break
    end
    src = string.sub(src, 1, a - 1) .. p.new .. string.sub(src, b + 1)
end

-- 3) 剩余的品牌字面量统一改名
local FROM, TO = "全能抓取工具", "xloy 全能抓包"
local parts = {}
local pos = 1
while true do
    local a, b = string.find(src, FROM, pos, true)
    if not a then break end
    parts[#parts + 1] = string.sub(src, pos, a - 1)
    parts[#parts + 1] = TO
    pos = b + 1
end
if #parts > 0 then
    parts[#parts + 1] = string.sub(src, pos)
    src = table.concat(parts)
end

-- 4) 执行
local fn, err = loadstring(src, "=xloy_Grab")
if type(fn) ~= "function" then
    warn("[xloy全能抓包] loadstring 失败: " .. tostring(err))
    return
end
log("补丁 " .. (allOk and "全部应用" or "部分失败") .. " (" .. tostring(srcFrom) .. "), 启动...")
local okr, rerr = pcall(fn)
if not okr then
    warn("[xloy全能抓包] 运行出错: " .. tostring(rerr))
end

