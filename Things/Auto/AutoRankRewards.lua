-- LocalScript: авто-сбор Rank Rewards и VIP Rewards (Remote ищется сам)
--
-- Управление переменными (обе выключены изначально):
--   _G.AutoRankReward = true   -- собирает Rank Reward каждый раз, когда откатился
--   _G.AutoRankReward = false  -- не собирает
--   _G.AutoVipReward  = true   -- собирает VIP Reward каждый раз, когда откатился
--   _G.AutoVipReward  = false  -- не собирает
-- Повторный запуск скрипта отключает прошлую копию.
--
-- Rank Reward забирается в первом мире: скрипт запоминает мир и место, телепортируется туда,
-- забирает награду и возвращает обратно. Таймер пишется в консоль (F9).
--   _G.RankTimer()    -- показать таймеры прямо сейчас
--   _G.SetRankSpot()  -- встань у сундука Rank Reward в первом мире и выполни: место запомнится
--
-- Remote-ы ("Redeem Rank Rewards", "Redeem VIP Rewards") в игре переименованы в "RemoteFunction",
-- настоящие имена лежат в кэше Library.Network. Скрипт берёт у Network.Invoke помощник _remoteFunction(name),
-- который возвращает настоящий ремоут по имени и не проходит античит-проверку _check.
-- Сам Library.Network.Invoke отсюда не вызывается. Если по имени не нашлось - запасной поиск по строкам в GC.

local env = (getgenv and getgenv()) or _G
local KEY = "__AutoRankRewards"

-- ===== НАСТРОЙКИ =====
local CHECK_INTERVAL = 1      -- как часто (сек) проверять, откатился ли ревард
local RETRY_DELAY    = 10     -- пауза после неудачной попытки (сек)
local MAX_FAILS      = 3      -- после стольких неудач подряд...
local FAIL_PAUSE     = 300    -- ...пауза (сек), чтобы не гонять телепортами по кругу
local TIMER_PRINT    = 10     -- как часто (сек) писать таймер в F9
local RANK_AREA      = "Town" -- область первого мира, куда телепортироваться
local SPOT_FILE      = "AutoRankSpot.json"
local INDEX_KEY      = "__IndexFarm2" -- AutoIndex.lua: на время поездки ставится на паузу
local VIP_COOLDOWN   = 14400  -- кулдаун VIP-реварда (сек), как в игре
local FIND_INTERVAL  = 10     -- как часто (сек) повторять поиск Remote, пока он не найден
-- ======================

-- выключаем прошлую копию
local prev = env[KEY]
if prev then
	prev.active = false
	local t0 = os.clock()
	while prev.busy and os.clock() - t0 < 90 do task.wait(0.2) end -- дать прошлой копии вернуть тебя на место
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
-- ТЕЛЕПОРТ (способы взяты из AutoIndex.lua)
--------------------------------------------------------------------------------
local player = game:GetService("Players").LocalPlayer
local Http = game:GetService("HttpService")

local function log(msg) print("[AutoRankRewards] " .. msg) end

local function curWorld()
	local ok, w = pcall(Library.WorldCmds.Get)
	return ok and w or nil
end

local function getMap()
	local ok, map = pcall(Library.WorldCmds.GetMap)
	if ok and typeof(map) == "Instance" and map.Parent then return map end
	return nil
end

local function getRoot()
	local char = player.Character
	return char and char:FindFirstChild("HumanoidRootPart"), char
end

local function areaUsable(an)
	local a = an and Library.Directory.Areas[an]
	if not a then return false end
	local ok, res = pcall(function()
		local WC = Library.WorldCmds
		return WC.HasAccess(a.world) and WC.HasArea(an) and WC.HasTeleport(an)
	end)
	return ok and res and true or false
end

local function gameTeleportFn()
	if not getsenv then return nil end
	for _, d in ipairs(player.PlayerScripts:GetDescendants()) do
		if d.Name == "Teleport" and (d:IsA("LocalScript") or d:IsA("ModuleScript")) then
			local ok, senv = pcall(getsenv, d)
			if ok and type(senv) == "table" and type(senv.Teleport) == "function" then return senv.Teleport end
		end
	end
	return nil
end

local STRATEGIES = {
	function(area) -- функция игры
		local fn = gameTeleportFn()
		if fn then task.spawn(pcall, fn, area) end
		return fn ~= nil
	end,
	function(area) -- кнопка в окне Teleport
		local gui = Library.GUI and Library.GUI.Teleport
		local btn = gui and gui.Holder and gui.Holder:FindFirstChild(area)
		if not btn then return false end
		if firesignal and pcall(firesignal, btn.Activated) then return true end
		local fired = false
		if getconnections then
			for _, c in ipairs(getconnections(btn.Activated)) do
				if pcall(function() c:Fire() end) then fired = true end
			end
		end
		return fired
	end,
	function(area) -- Force Teleport
		task.spawn(pcall, Library.Network.Invoke, "Force Teleport", area)
		return true
	end,
}

local function teleport(area)
	local a = Library.Directory.Areas[area]
	if not a or not areaUsable(area) then
		warn("[AutoRankRewards] нет доступа к области или не куплен телепорт: " .. tostring(area))
		return false
	end
	for _ = 1, 3 do
		for _, try in ipairs(STRATEGIES) do
			local ok, fired = pcall(try, area)
			if ok and fired then
				local t0, started = os.clock(), false
				task.wait(0.8)
				while os.clock() - t0 < 25 do
					local busy = Library.Variables.Teleporting
					if busy then started = true end
					local map = getMap()
					if not busy and curWorld() == a.world and map and map:FindFirstChild("Teleports") and getRoot() then
						task.wait(0.5)
						return true
					end
					if not started and os.clock() - t0 > 5 then break end
					task.wait(0.2)
				end
			end
		end
	end
	Library.Variables.Teleporting = false
	return false
end

local function moveTo(cf)
	local root, char = getRoot()
	if not root then return false end
	char:PivotTo(cf)
	root.AssemblyLinearVelocity = Vector3.zero
	return true
end

-- ближайшая к игроку область текущего мира (чтобы потом вернуться)
local function nearestArea()
	local root = getRoot()
	local map = getMap()
	local tps = map and map:FindFirstChild("Teleports")
	if not (root and tps) then return nil end
	local best, dist
	for _, tp in ipairs(tps:GetChildren()) do
		if tp:IsA("BasePart") and areaUsable(tp.Name) then
			local d = (tp.Position - root.Position).Magnitude
			if not dist or d < dist then best, dist = tp.Name, d end
		end
	end
	return best
end

--------------------------------------------------------------------------------
-- МЕСТО СБОРА
--------------------------------------------------------------------------------
local savedSpot = nil
pcall(function()
	if isfile and isfile(SPOT_FILE) then savedSpot = Http:JSONDecode(readfile(SPOT_FILE)) end
end)

_G.SetRankSpot = function()
	local root = getRoot()
	local area = nearestArea()
	if not (root and area) then
		warn("[AutoRankRewards] не смог определить место, подойди ближе к сундуку и повтори")
		return
	end
	savedSpot = { area = area, cf = { root.CFrame:GetComponents() } }
	pcall(function() writefile(SPOT_FILE, Http:JSONEncode(savedSpot)) end)
	log("место Rank Reward запомнено (область " .. area .. ")")
end

-- если место не задано вручную: ищем на карте объект со словами rank + chest/reward
local function findRankObject()
	local map = getMap()
	if not map then return nil end
	for _, d in ipairs(map:GetDescendants()) do
		local n = d.Name:lower()
		if (d:IsA("Model") or d:IsA("BasePart")) and n:find("rank", 1, true)
			and (n:find("chest", 1, true) or n:find("reward", 1, true)) then
			return d
		end
	end
	return nil
end

local function goToRankSpot()
	local area = savedSpot and savedSpot.area or RANK_AREA
	local a = Library.Directory.Areas[area]
	-- телепорт нужен, даже если мир тот же: так подгружается нужная область
	if not a or not teleport(area) then return false end
	if savedSpot then
		moveTo(CFrame.new(table.unpack(savedSpot.cf)))
	else
		local obj = findRankObject()
		if obj then
			local pos = obj:IsA("Model") and obj:GetPivot().Position or obj.Position
			moveTo(CFrame.new(pos + Vector3.new(0, 4, 0)))
			log("встаю у объекта: " .. obj:GetFullName())
		else
			log("сундук на карте не найден, пробую из области " .. area .. " (лучше задай _G.SetRankSpot())")
		end
	end
	task.wait(1.5)
	return true
end

-- AutoIndex двигает персонажа сам, поэтому на время поездки выключаем его
local function pauseIndex()
	if not _G.AutoIndexFarm then return false end
	_G.AutoIndexFarm = false
	local t0 = os.clock()
	while env[INDEX_KEY] and env[INDEX_KEY].mainActive and os.clock() - t0 < 30 do task.wait(0.2) end
	log("AutoIndex на паузе")
	return true
end

-- запомнить место -> съездить -> выполнить action -> вернуться
local function trip(action)
	state.busy = true
	local wasIndex = pauseIndex()
	local t0 = os.clock()
	while (Library.Variables.Teleporting or (Library.Variables.OpeningEgg or 0) > 0
		or Library.Variables.UsingMachine or env.__EggInCycle) and os.clock() - t0 < 20 do
		task.wait(0.2)
	end

	local root = getRoot()
	local home = root and { world = curWorld(), area = nearestArea(), cf = root.CFrame }
	local result = false
	if not (home and home.world and home.area) then
		warn("[AutoRankRewards] не понял, где ты сейчас стоишь - не телепортирую")
	else
		log("ты в мире " .. tostring(home.world) .. " (область " .. home.area .. "), еду за наградой")
		local ok, res = pcall(function() return goToRankSpot() and action() end)
		result = ok and res
		if not ok then warn("[AutoRankRewards] ошибка: " .. tostring(res)) end

		local back = false
		for _ = 1, 3 do
			local okB, r = pcall(teleport, home.area)
			if okB and r then back = true break end
			task.wait(2)
		end
		if back then
			moveTo(home.cf)
			task.wait(0.5)
			moveTo(home.cf) -- повтор, если игра поправила позицию после загрузки
			log("вернул обратно")
		else
			warn("[AutoRankRewards] не смог вернуть в область " .. home.area)
		end
	end

	if wasIndex then _G.AutoIndexFarm = true end
	state.busy = false
	return result
end

--------------------------------------------------------------------------------
-- ПРОВЕРКА КУЛДАУНА
--------------------------------------------------------------------------------
-- возвращает, сколько секунд осталось (<= 0 можно собирать), или nil + причина
local function timeLeft(kind)
	local ok, res, why = pcall(function()
		local save = Library.Save.Get()
		if not save then return nil, "нет сохранения" end
		if kind == "vip" then
			return save.VIPCooldown + VIP_COOLDOWN - nowServer()
		end
		local rank = Library.Directory.Ranks[save.Rank]
		if not rank then return nil, "неизвестный ранг " .. tostring(save.Rank) end
		if #rank.rewards == 0 then return nil, "у этого ранга нет наград" end
		return save.RankTimer + rank.rewardCooldown - nowServer()
	end)
	if not ok then return nil, tostring(res) end
	return res, why
end

local function fmt(kind)
	local left, why = timeLeft(kind)
	if not left then return "не читается (" .. tostring(why) .. ")" end
	if left <= 0 then return "ГОТОВО" end
	left = math.ceil(left)
	return string.format("%02d:%02d:%02d", math.floor(left / 3600), math.floor(left / 60) % 60, left % 60)
end

_G.RankTimer = function()
	log("Rank: " .. fmt("rank") .. (_G.AutoRankReward and "" or " (авто выкл)")
		.. " | VIP: " .. fmt("vip") .. (_G.AutoVipReward and "" or " (авто выкл)"))
end

--------------------------------------------------------------------------------
-- СБОР
--------------------------------------------------------------------------------
local nextTry = { rank = 0, vip = 0 }
local fails = { rank = 0, vip = 0 }
local STAMP = { rank = "RankTimer", vip = "VIPCooldown" }

local function redeem(kind, label)
	local r = getRemote(kind)
	if not r then return false end
	local before = Library.Save.Get()[STAMP[kind]]
	local ok, res, msg = pcall(function() return r:InvokeServer() end)
	-- проверяем по сохранению: таймер должен реально перезапуститься
	local t0 = os.clock()
	while os.clock() - t0 < 5 do
		local save = Library.Save.Get()
		if save and save[STAMP[kind]] ~= before then
			log(label .. " reward СОБРАН, новый таймер: " .. fmt(kind))
			return true
		end
		task.wait(0.25)
	end
	warn("[AutoRankRewards] " .. label .. " не собран. Ответ сервера: " .. tostring(res) .. " / " .. tostring(msg)
		.. (ok and "" or " (ошибка вызова)"))
	return false
end

local function collect(kind, label)
	if os.clock() < nextTry[kind] then return end
	local left = timeLeft(kind)
	if not left or left > -1 then return end -- ещё откатывается (+1 сек запас) или таймер не читается
	if not getRemote(kind) then
		nextTry[kind] = os.clock() + FIND_INTERVAL
		return
	end

	local done
	if kind == "rank" then
		if Library.Shared.IsTradingPlaza then return end
		done = trip(function() return redeem(kind, label) end)
	else
		done = redeem(kind, label)
	end

	if done then
		fails[kind] = 0
		nextTry[kind] = os.clock() + 5
	else
		fails[kind] = fails[kind] + 1
		if fails[kind] >= MAX_FAILS then
			fails[kind] = 0
			nextTry[kind] = os.clock() + FAIL_PAUSE
			warn("[AutoRankRewards] " .. label .. ": несколько неудач, пауза " .. FAIL_PAUSE .. " сек")
		else
			nextTry[kind] = os.clock() + RETRY_DELAY
		end
	end
end

state.thread = task.spawn(function()
	local lastPrint = 0
	while state.active do
		if (_G.AutoRankReward or _G.AutoVipReward) and os.clock() - lastPrint >= TIMER_PRINT then
			lastPrint = os.clock()
			pcall(_G.RankTimer)
		end
		for _, d in ipairs({ { "rank", "Rank", "AutoRankReward" }, { "vip", "VIP", "AutoVipReward" } }) do
			if state.active and _G[d[3]] then
				local ok, err = pcall(collect, d[1], d[2])
				if not ok then warn("[AutoRankRewards] ошибка: " .. tostring(err)) end
			end
		end
		task.wait(CHECK_INTERVAL)
	end
end)

log("загружен. Авто ВЫКЛЮЧЕНО, включи: _G.AutoRankReward = true  /  _G.AutoVipReward = true")
