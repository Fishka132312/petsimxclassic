-- LocalScript: авто-сбор Rank Rewards и VIP Rewards (Remote ищется сам)
--
-- Управление переменными (обе выключены изначально):
--   _G.AutoRankReward = true   -- собирает Rank Reward каждый раз, когда откатился
--   _G.AutoRankReward = false  -- не собирает
--   _G.AutoVipReward  = true   -- собирает VIP Reward каждый раз, когда откатился
--   _G.AutoVipReward  = false  -- не собирает
-- Повторный запуск скрипта отключает прошлую копию.
--
-- Remote-ы ("Redeem Rank Rewards", "Redeem VIP Rewards") в игре переименованы в "RemoteFunction",
-- настоящие имена лежат в кэше Library.Network. Скрипт берёт у Network.Invoke помощник _remoteFunction(name),
-- который возвращает настоящий ремоут по имени и не проходит античит-проверку _check.
-- Сам Library.Network.Invoke отсюда не вызывается. Если по имени не нашлось - запасной поиск по строкам в GC.

local env = (getgenv and getgenv()) or _G
local KEY = "__AutoRankRewards"

-- ===== НАСТРОЙКИ =====
local CHECK_INTERVAL = 1      -- как часто (сек) проверять, откатился ли ревард
local RETRY_DELAY    = 30     -- пауза после неудачной попытки (сек)
local VIP_COOLDOWN   = 14400  -- кулдаун VIP-реварда (сек), как в игре
local FIND_INTERVAL  = 10     -- как часто (сек) повторять поиск Remote, пока он не найден
-- ======================

-- выключаем прошлую копию
local prev = env[KEY]
if prev then
	prev.active = false
	if prev.thread then pcall(task.cancel, prev.thread) end
end

local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Library = require(RS:WaitForChild("Framework"):WaitForChild("Library"))
while not Library.Loaded do RunService.Heartbeat:Wait() end

-- переменные выключены изначально
_G.AutoRankReward = false
_G.AutoVipReward = false

local state = { active = true, thread = nil }
env[KEY] = state

--------------------------------------------------------------------------------
-- ПОИСК REMOTE
--------------------------------------------------------------------------------
local function dbgName(f)
	local n
	local okN, r = pcall(function() return debug.info(f, "n") end)
	if okN then n = r end
	if type(n) ~= "string" or n == "" then
		local okI, info = pcall(debug.getinfo, f)
		if okI and type(info) == "table" then n = info.name end
	end
	return n
end

local function findHelper(carrier, wantName)
	if type(carrier) ~= "function" or not debug.getupvalues then return nil end
	local okU, ups = pcall(debug.getupvalues, carrier)
	if not okU or type(ups) ~= "table" then return nil end
	for _, f in pairs(ups) do
		if type(f) == "function" and dbgName(f) == wantName then return f end
	end
	return nil
end

-- вызов помощника с таймаутом: неизвестное имя может не вернуть nil, а зависнуть
local function safeResolve(helper, name)
	local result, done = nil, false
	local th = task.spawn(function()
		local ok, r = pcall(helper, name)
		if ok and typeof(r) == "Instance" then result = r end
		done = true
	end)
	local t0 = os.clock()
	while not done and os.clock() - t0 < 1 do task.wait() end
	if not done then pcall(task.cancel, th) end
	return result
end

local function getHelper()
	local net = Library.Network
	if type(net) ~= "table" then return nil end
	return findHelper(net.Invoke, "_remoteFunction")
end

-- запасной поиск: строки в константах функций игры, в которых есть "redeem" и нужное слово
local function scanFor(helper, word)
	if not getgc or not debug.getconstants then return nil end
	local okG, funcs = pcall(getgc, false)
	if not okG or type(funcs) ~= "table" then return nil end
	local seen = {}
	for i, f in ipairs(funcs) do
		if type(f) == "function" then
			local okC, cons = pcall(debug.getconstants, f)
			if okC and type(cons) == "table" then
				for _, c in pairs(cons) do
					if type(c) == "string" and #c >= 4 and #c <= 60 and not seen[c] then
						local l = c:lower()
						if l:find("redeem", 1, true) and l:find(word, 1, true) then
							seen[c] = true
							local r = safeResolve(helper, c)
							if r and r:IsA("RemoteFunction") then return r, c end
						end
					end
				end
			end
		end
		if i % 3000 == 0 then task.wait() end
	end
	return nil
end

local remotes = {}  -- rank / vip / time
local lastFind = { rank = -1e9, vip = -1e9, time = -1e9 }

local function remoteOk(r)
	return typeof(r) == "Instance" and r.Parent ~= nil
end

-- kind: "rank" | "vip" | "time"
local NAMES = { rank = "Redeem Rank Rewards", vip = "Redeem VIP Rewards", time = "Get OSTime" }
local WORD = { rank = "rank", vip = "vip" }

local function getRemote(kind)
	if remoteOk(remotes[kind]) then return remotes[kind] end
	remotes[kind] = nil
	if os.clock() - lastFind[kind] < FIND_INTERVAL then return nil end
	lastFind[kind] = os.clock()

	local helper = getHelper()
	if not helper then
		warn("[AutoRankRewards] не найден помощник _remoteFunction (нужны debug.getupvalues и debug.info)")
		return nil
	end
	local r = safeResolve(helper, NAMES[kind])
	local how = NAMES[kind]
	if not (r and r:IsA("RemoteFunction")) then
		r, how = nil, nil
		if WORD[kind] then r, how = scanFor(helper, WORD[kind]) end
	end
	if r then
		remotes[kind] = r
		print("[AutoRankRewards] remote найден (" .. kind .. "): " .. tostring(how))
		return r
	end
	if kind ~= "time" then
		warn("[AutoRankRewards] remote не найден (" .. kind .. ")")
	end
	return nil
end

--------------------------------------------------------------------------------
-- СЕРВЕРНОЕ ВРЕМЯ
--------------------------------------------------------------------------------
local offset = nil   -- серверное время минус os.time()
local function nowServer()
	if not offset then
		local r = getRemote("time")
		if r then
			local ok, t = pcall(function() return r:InvokeServer() end)
			if ok and type(t) == "number" then offset = t - os.time() end
		end
	end
	return os.time() + (offset or 0)
end

--------------------------------------------------------------------------------
-- ПРОВЕРКА КУЛДАУНА
--------------------------------------------------------------------------------
-- true = можно собирать, false = ещё откатывается / нечего собирать, nil = не удалось определить
local function rankReady()
	local ok, res = pcall(function()
		local save = Library.Save.Get()
		if not save then return nil end
		local rank = Library.Directory.Ranks[save.Rank]
		if not rank or #rank.rewards == 0 then return false end
		return nowServer() - save.RankTimer >= rank.rewardCooldown
	end)
	if ok then return res end
	return nil
end

local function vipReady()
	local ok, res = pcall(function()
		local save = Library.Save.Get()
		if not save then return nil end
		return nowServer() - save.VIPCooldown >= VIP_COOLDOWN
	end)
	if ok then return res end
	return nil
end

--------------------------------------------------------------------------------
-- СБОР
--------------------------------------------------------------------------------
local nextTry = { rank = 0, vip = 0 }

local function collect(kind, label, readyFn)
	if os.clock() < nextTry[kind] then return end
	local ready = readyFn()
	if ready == false then return end  -- откатывается или нечего собирать (nil = не смогли определить, пробуем всё равно)

	local r = getRemote(kind)
	if not r then
		nextTry[kind] = os.clock() + FIND_INTERVAL
		return
	end

	local ok, res = pcall(function() return r:InvokeServer() end)
	if ok and res then
		print("[AutoRankRewards] " .. label .. " reward собран")
		nextTry[kind] = os.clock() + 5      -- дать сохранению обновиться
	else
		nextTry[kind] = os.clock() + RETRY_DELAY
	end
end

state.thread = task.spawn(function()
	while state.active do
		if _G.AutoRankReward then
			pcall(collect, "rank", "Rank", rankReady)
		end
		if _G.AutoVipReward then
			pcall(collect, "vip", "VIP", vipReady)
		end
		task.wait(CHECK_INTERVAL)
	end
end)
