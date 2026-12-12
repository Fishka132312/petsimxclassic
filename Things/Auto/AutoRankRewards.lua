-- AutoRankRewards: авто-сбор Rank Rewards и VIP Rewards (Remote ищется сам).йй
-- Управляется GUI (petsimx.lua) через глобальные переменные (обе выключены изначально):
--   _G.AutoRankReward = true/false  -- собирать Rank Reward каждый раз, когда откатился
--   _G.AutoVipReward  = true/false  -- собирать VIP Reward каждый раз, когда откатился
--   _G.RankTimer()    -- возвращает строку с таймерами Rank / VIP
--   _G.SetRankSpot()  -- встать у сундука Rank Reward в первом мире и вызвать: место запомнится (true/false)
--   _G.TestRankTrip(withRedeem) -- тестовая поездка к Rank Reward и обратно (withRedeem=true - ещё и забрать награду). Печатает тайминги в консоль
-- Повторный запуск: env.__AutoRankRewards.Destroy() гасит прошлую копию (RUN_ID отсекает наложение запусков).
-- Закрытие GUI: env.PetsSignal вызывает Destroy (поток останавливается, глобальные флаги сбрасываются).
--
-- Rank Reward забирается в первом мире: скрипт запоминает мир и место, телепортируется туда,
-- забирает награду и возвращает обратно.
--
-- Remote-ы ("Redeem Rank Rewards", "Redeem VIP Rewards") в игре переименованы в "RemoteFunction",
-- настоящие имена лежат в кэше Library.Network. Скрипт берёт у Network.Invoke помощник _remoteFunction(name),
-- который возвращает настоящий ремоут по имени и не проходит античит-проверку _check.
-- Сам Library.Network.Invoke отсюда не вызывается. Если по имени не нашлось - запасной поиск по строкам в GC.

local env = (getgenv and getgenv()) or _G
local KEY = "__AutoRankRewards"

-- ===== SETTINGS =====
local CHECK_INTERVAL = 1      -- как часто (сек) проверять, откатился ли ревард
local RETRY_DELAY    = 10     -- пауза после неудачной попытки (сек)
local MAX_FAILS      = 3      -- после стольких неудач подряд...
local FAIL_PAUSE     = 300    -- ...пауза (сек), чтобы не гонять телепортами по кругу
local RANK_AREA      = "Town" -- область первого мира, куда телепортироваться
local SPOT_FILE      = "AutoRankSpot.json"
local INDEX_KEY      = "__IndexFarm2" -- AutoIndex.lua: на время поездки ставится на паузу
local VIP_COOLDOWN   = 14400  -- кулдаун VIP-реварда (сек), как в игре
local FIND_INTERVAL  = 10     -- как часто (сек) повторять поиск Remote, пока он не найден
local TP_START_WAIT  = 3      -- сколько ждать признака старта телепорта, прежде чем пробовать следующий способ
local TP_DONE_WAIT   = 25     -- сколько ждать окончания уже начавшегося телепорта
local TP_TOTAL_WAIT  = 60     -- общий лимит одного teleport() (сек)
local REDEEM_TRIES   = 3      -- попыток забрать награду внутри одной поездки
local DEBUG          = true   -- печатать этапы поездки в консоль
-- ====================

local prev = env[KEY]
if prev then
	if prev.Destroy then pcall(prev.Destroy) end
	local t0 = os.clock()
	while prev.busy and os.clock() - t0 < 90 do task.wait(0.2) end -- дать прошлой копии вернуть игрока на место
	if prev.thread then pcall(task.cancel, prev.thread) end
end

local RUN_ID = (env.__AutoRankRewardsRun or 0) + 1
env.__AutoRankRewardsRun = RUN_ID

local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Library = require(RS:WaitForChild("Framework"):WaitForChild("Library"))
while not Library.Loaded do RunService.Heartbeat:Wait() end
if env.__AutoRankRewardsRun ~= RUN_ID then return end

_G.AutoRankReward = false
_G.AutoVipReward = false

local state = { active = true, busy = false, thread = nil }
env[KEY] = state

local t_log = os.clock()
local function log(...)
	if DEBUG then print(string.format("[RankTrip +%.1fs]", os.clock() - t_log), ...) end
end

-- SafeTP is owned by EggsOpen.lua (exported as EggTools.SafeTP); resolved lazily, nil when Safe Teleport is off
local function safeTP()
	local tools = _G.EggTools
	local S = tools and tools.SafeTP
	return S and S.on() and S or nil
end

--------------------------------------------------------------------------------
-- REMOTE LOOKUP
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

local remotes = {}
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
	if not helper then return nil end
	local r = safeResolve(helper, NAMES[kind])
	if not (r and r:IsA("RemoteFunction")) then
		r = nil
		if WORD[kind] then r = scanFor(helper, WORD[kind]) end
	end
	if r then
		remotes[kind] = r
		return r
	end
	return nil
end

--------------------------------------------------------------------------------
-- SERVER TIME
--------------------------------------------------------------------------------
local offset = nil -- серверное время минус os.time()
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
-- TELEPORT (способы взяты из AutoIndex.lua)
--------------------------------------------------------------------------------
local player = game:GetService("Players").LocalPlayer
local Http = game:GetService("HttpService")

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

local function timed(sec, fn, ...)
	local args, res = table.pack(...), nil
	task.spawn(function() res = table.pack(pcall(fn, table.unpack(args, 1, args.n))) end)
	local t0 = os.clock()
	while not res and os.clock() - t0 < sec do task.wait(0.05) end
	return res or table.pack(false, "timeout")
end

-- the game silently refuses to teleport during an egg animation / while actions are blocked
local function canAct()
	if (Library.Variables.OpeningEgg or 0) > 0 then return false end
	local ok, res = pcall(Library.WorldCmds.CanDoAction)
	return not (ok and res == false)
end

-- noclip + box clamp of SafeTP would pull the player back after a same-area teleport
local function releaseSafe()
	local tools = _G.EggTools
	local S = tools and tools.SafeTP
	if S then pcall(S.release) end
end

-- each strategy returns: ok, error message, confirmed (the game itself confirmed the teleport)
local STRATEGIES = {
	function(area) -- game function (synchronous: returns success, msg)
		local fn = gameTeleportFn()
		if not fn then return false, "no game function" end
		local r = timed(40, fn, area)
		if not r[1] then
			Library.Variables.Teleporting = false
			return false, tostring(r[2])
		end
		if not r[2] then return false, tostring(r[3]) end
		return true, nil, true
	end,
	function(area) -- button in the Teleport window
		local gui = Library.GUI and Library.GUI.Teleport
		local btn = gui and gui.Holder and gui.Holder:FindFirstChild(area)
		if not btn then return false, "no button" end
		local fired = false
		if firesignal then fired = pcall(firesignal, btn.Activated) end
		if not fired and getconnections then
			for _, c in ipairs(getconnections(btn.Activated)) do
				if pcall(function() c:Fire() end) then fired = true end
			end
		end
		if fired then task.wait(0.6) end
		return fired, "button not fired"
	end,
	function(area) -- Force Teleport
		local r = timed(20, Library.Network.Invoke, "Force Teleport", area)
		if not r[1] then return false, tostring(r[2]) end
		if r[2] == false then return false, tostring(r[3]) end
		return true, nil, true
	end,
}

local function waitFor(cond, timeout)
	local t0 = os.clock()
	while not cond() and os.clock() - t0 < timeout do task.wait(0.1) end
	return cond()
end

local function arrived(a)
	local map = getMap()
	return not Library.Variables.Teleporting and curWorld() == a.world
		and map and map:FindFirstChild("Teleports") and getRoot() and true or false
end

-- Success needs proof that a teleport really happened (game confirmation / flag / map swap / big jump);
-- "same world + not busy" alone is true even when nothing happened.
-- The next strategy fires only after the previous one is clearly dead, so teleports never stack.
local function teleport(area)
	local a = Library.Directory.Areas[area]
	if not a or not areaUsable(area) then return false end
	local deadline = os.clock() + TP_TOTAL_WAIT
	log("teleport ->", area)
	for _ = 1, 3 do
		for i, try in ipairs(STRATEGIES) do
			if os.clock() > deadline then break end
			waitFor(function() return canAct() and not Library.Variables.Teleporting end, 20)
			releaseSafe()
			local root0 = getRoot()
			local pos0, map0 = root0 and root0.Position, getMap()
			local okC, ok, err, confirmed = pcall(try, area)
			err = tostring(err or "")
			if okC and ok then
				local t0, started = os.clock(), confirmed == true
				while os.clock() - t0 < TP_DONE_WAIT and os.clock() < deadline do
					if not started then
						local root = getRoot()
						started = Library.Variables.Teleporting or getMap() ~= map0
							or (root and pos0 and (root.Position - pos0).Magnitude > 40)
						if not started and os.clock() - t0 > TP_START_WAIT then break end
					end
					if started and arrived(a) then
						task.wait(0.3)
						log("arrived via strategy", i)
						return true
					end
					task.wait()
				end
				log("strategy", i, "gave no arrival")
			else
				log("strategy", i, "failed:", okC and err or tostring(ok))
				if err:find("access", 1, true) or err:find("Unknown area", 1, true) then return false end
				if err:find("already teleporting", 1, true) or err:find("Cannot perform", 1, true)
					or err:find("right now", 1, true) then
					task.wait(0.5)
					break
				end
			end
		end
		if os.clock() > deadline then break end
	end
	Library.Variables.Teleporting = false
	log("teleport FAILED", area)
	return false
end

local function moveTo(cf, hide)
	local root, char = getRoot()
	if not root then return false end
	local S = hide and safeTP()
	if S then cf = S.dest(cf) end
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
	local S = safeTP()
	local pos = S and S.real(root.Position) or root.Position
	local best, dist
	for _, tp in ipairs(tps:GetChildren()) do
		if tp:IsA("BasePart") and areaUsable(tp.Name) then
			local d = (tp.Position - pos).Magnitude
			if not dist or d < dist then best, dist = tp.Name, d end
		end
	end
	return best
end

--------------------------------------------------------------------------------
-- COLLECT SPOT
--------------------------------------------------------------------------------
local savedSpot = nil
pcall(function()
	if isfile and isfile(SPOT_FILE) then savedSpot = Http:JSONDecode(readfile(SPOT_FILE)) end
end)

local function setRankSpot()
	local root = getRoot()
	local area = nearestArea()
	if not (root and area) then return false end
	local cf, S = root.CFrame, safeTP()
	if S and S.standing(root.Position) then cf = cf + Vector3.new(0, S.DEPTH, 0) end
	savedSpot = { area = area, cf = { cf:GetComponents() } }
	pcall(function() writefile(SPOT_FILE, Http:JSONEncode(savedSpot)) end)
	return true
end
_G.SetRankSpot = setRankSpot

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
	-- teleport is needed even in the same world: it loads the area
	if not a or not teleport(area) then return false end
	local target
	if savedSpot then
		target = CFrame.new(table.unpack(savedSpot.cf))
	else
		local obj = findRankObject()
		if obj then
			local pos = obj:IsA("Model") and obj:GetPivot().Position or obj.Position
			target = CFrame.new(pos + Vector3.new(0, 4, 0))
		end
	end
	if target then
		moveTo(target, true)
	elseif safeTP() then
		local root = getRoot()
		if root then moveTo(root.CFrame, true) end
	end
	task.wait(1)
	return true
end

-- AutoIndex двигает персонажа сам, поэтому на время поездки выключаем его
local function pauseIndex()
	if not _G.AutoIndexFarm then return false end
	_G.AutoIndexFarm = false
	local t0 = os.clock()
	while env[INDEX_KEY] and env[INDEX_KEY].mainActive and os.clock() - t0 < 30 do task.wait(0.2) end
	return true
end

-- LEGIT (_G.LegitRankCollect): телепорт игры -> пешком к сундуку -> action -> телепорт назад -> пешком на то же место.
-- Ходьба и телепорт берутся из AutoFarm.lua (_G.PetTools.AutoFarm.LegitTeleport / LegitWalk).
local function legitTrip(action)
	local af = _G.PetTools and _G.PetTools.AutoFarm
	if not (af and af.LegitTeleport and af.LegitWalk) then
		warn("[RankTrip] Legit Collect needs the new AutoFarm.lua")
		return false
	end
	local function alive() return state.active end

	-- ждём, пока фарм к яйцу дойдёт/телепортируется (открытие яиц прерывать можно)
	local t0 = os.clock()
	while af.IsMoving() and os.clock() - t0 < 180 do task.wait(0.3) end
	if af.IsMoving() then return false end

	_G.RankTripBusy = true -- legit фарм и яйца встают на паузу
	local wasAuto, egg, amount = false, nil, nil
	local result = false
	local ok, err = pcall(function()
		task.wait(1)
		local auto = _G.EggTools and _G.EggTools.AutoOpen
		if auto and auto.Enabled and not auto.Afk then -- Auto Open Eggs включён вручную (AFK+TP сам встаёт на паузу)
			wasAuto, egg, amount = true, auto.Egg, auto.Amount
			if _G.SetAutoOpenEggs then pcall(_G.SetAutoOpenEggs, false) end
			task.wait(0.3)
			if auto.Enabled then auto.Stop() end
		end
		local w0 = os.clock()
		while (Library.Variables.Teleporting or (Library.Variables.OpeningEgg or 0) > 0
			or Library.Variables.UsingMachine) and os.clock() - w0 < 12 do
			task.wait(0.1)
		end

		local root = getRoot()
		if not root then return end
		local S = safeTP()
		local pos = S and S.real(root.Position) or root.Position
		local homeArea = nearestArea()
		if not homeArea then return end
		releaseSafe()

		local area = savedSpot and savedSpot.area or RANK_AREA
		local okTp, why = af.LegitTeleport(area, alive)
		if not okTp then
			log("legit teleport failed:", why)
			return
		end

		local target
		if savedSpot then
			target = CFrame.new(table.unpack(savedSpot.cf)).Position
		else
			local obj = findRankObject()
			if obj then target = obj:IsA("Model") and obj:GetPivot().Position or obj.Position end
		end
		if target then
			log("walk to the reward", af.LegitWalk(target, 6, 60, alive))
		end
		task.wait(1)
		result = action()
		log("action result", tostring(result))
		task.wait(1)

		local back = af.LegitTeleport(homeArea, alive)
		if back then
			log("walk back", af.LegitWalk(pos, 3, 120, alive))
		end
		log("returned", tostring(back))
	end)
	if not ok then warn("[RankTrip] " .. tostring(err)) end

	if wasAuto and state.active then
		if _G.SetAutoOpenEggs then
			pcall(_G.SetAutoOpenEggs, true)
			task.wait(0.3)
		end
		local auto = _G.EggTools and _G.EggTools.AutoOpen
		if auto and not auto.Enabled then auto.Start(egg, amount) end
	end
	_G.RankTripBusy = false
	return result
end

-- запомнить место -> съездить -> выполнить action -> вернуться (возврат выполняется в любом случае)
local function trip(action)
	state.busy = true
	local wasIndex = pauseIndex()
	if _G.LegitRankCollect then
		local res = legitTrip(action)
		if wasIndex then _G.AutoIndexFarm = true end
		state.busy = false
		return res
	end
	local t0 = os.clock()
	while (Library.Variables.Teleporting or (Library.Variables.OpeningEgg or 0) > 0
		or Library.Variables.UsingMachine or env.__EggInCycle) and os.clock() - t0 < 12 do
		task.wait(0.1)
	end
	log("trip start, waited for idle", string.format("%.1fs", os.clock() - t0))

	local root = getRoot()
	local home
	if root then
		local S = safeTP()
		local hidden = S and S.standing(root.Position) or false
		home = {
			world = curWorld(), area = nearestArea(), hidden = hidden,
			cf = hidden and root.CFrame + Vector3.new(0, S.DEPTH, 0) or root.CFrame, -- always the real (above ground) point
		}
	end
	local result = false
	if home and home.world and home.area then
		local ok, res = pcall(function() return goToRankSpot() and action() end)
		result = ok and res
		log("action result", tostring(result))

		local back = false
		for _ = 1, 2 do
			local okB, r = pcall(teleport, home.area)
			if okB and r then back = true break end
			task.wait(1)
		end
		if back then
			moveTo(home.cf, home.hidden)
			task.wait(0.3)
			moveTo(home.cf, home.hidden) -- repeat in case the game corrected the position after loading
		end
		log("returned", tostring(back))
	end

	if wasIndex then _G.AutoIndexFarm = true end
	state.busy = false
	return result
end

--------------------------------------------------------------------------------
-- COOLDOWN CHECK
--------------------------------------------------------------------------------
-- возвращает, сколько секунд осталось (<= 0 можно собирать), или nil + причина
local function timeLeft(kind)
	local ok, res, why = pcall(function()
		local save = Library.Save.Get()
		if not save then return nil, "no save data" end
		if kind == "vip" then
			return save.VIPCooldown + VIP_COOLDOWN - nowServer()
		end
		local rank = Library.Directory.Ranks[save.Rank]
		if not rank then return nil, "unknown rank " .. tostring(save.Rank) end
		if #rank.rewards == 0 then return nil, "this rank has no rewards" end
		return save.RankTimer + rank.rewardCooldown - nowServer()
	end)
	if not ok then return nil, tostring(res) end
	return res, why
end

local function fmt(kind)
	local left, why = timeLeft(kind)
	if not left then return "unreadable (" .. tostring(why) .. ")" end
	if left <= 0 then return "READY" end
	left = math.ceil(left)
	return string.format("%02d:%02d:%02d", math.floor(left / 3600), math.floor(left / 60) % 60, left % 60)
end

_G.RankTimer = function()
	return "Rank: " .. fmt("rank") .. (_G.AutoRankReward and "" or " (auto off)")
		.. " | VIP: " .. fmt("vip") .. (_G.AutoVipReward and "" or " (auto off)")
end

--------------------------------------------------------------------------------
-- COLLECT
--------------------------------------------------------------------------------
local nextTry = { rank = 0, vip = 0 }
local fails = { rank = 0, vip = 0 }
local STAMP = { rank = "RankTimer", vip = "VIPCooldown" }

local function redeem(kind)
	local r = getRemote(kind)
	if not r then return false end
	local before = Library.Save.Get()[STAMP[kind]]
	pcall(function() return r:InvokeServer() end)
	-- проверяем по сохранению: таймер должен реально перезапуститься
	local t0 = os.clock()
	while os.clock() - t0 < 5 do
		local save = Library.Save.Get()
		if save and save[STAMP[kind]] ~= before then return true end
		task.wait(0.25)
	end
	return false
end

local function collect(kind)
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
		done = trip(function()
			for n = 1, REDEEM_TRIES do
				if redeem(kind) then return true end
				log("redeem attempt failed", n)
				task.wait(1)
			end
			return false
		end)
	else
		done = redeem(kind)
	end

	if done then
		fails[kind] = 0
		nextTry[kind] = os.clock() + 5
	else
		fails[kind] = fails[kind] + 1
		if fails[kind] >= MAX_FAILS then
			fails[kind] = 0
			nextTry[kind] = os.clock() + FAIL_PAUSE
		else
			nextTry[kind] = os.clock() + RETRY_DELAY
		end
	end
end

state.thread = task.spawn(function()
	while state.active do
		for _, d in ipairs({ { "rank", "AutoRankReward" }, { "vip", "AutoVipReward" } }) do
			if state.active and _G[d[2]] then
				pcall(collect, d[1])
			end
		end
		task.wait(CHECK_INTERVAL)
	end
end)

-- test trigger: _G.TestRankTrip() = only go to the Rank Reward spot and back; TestRankTrip(true) also redeems
_G.TestRankTrip = function(withRedeem)
	if state.busy then return false, "trip already running" end
	t_log = os.clock()
	task.spawn(function()
		local res = trip(function()
			task.wait(2)
			if withRedeem then return redeem("rank") end
			return true
		end)
		log("TEST DONE, result", tostring(res))
	end)
	return true
end

local destroyed, sigConn = false, nil

function state.Destroy()
	if destroyed then return end
	destroyed = true
	state.active = false
	if sigConn then pcall(function() sigConn:Disconnect() end) end
	-- во время поездки поток сам закончит возврат игрока и выйдет из цикла
	if not state.busy and state.thread then pcall(task.cancel, state.thread) end
	if env.__AutoRankRewardsRun == RUN_ID then
		_G.AutoRankReward = false
		_G.AutoVipReward = false
		_G.LegitRankCollect = nil
		_G.RankTripBusy = nil
		if _G.SetRankSpot == setRankSpot then _G.SetRankSpot = nil end
		_G.RankTimer = nil
		_G.TestRankTrip = nil
	end
	if env[KEY] == state then env[KEY] = nil end
end

local sig = env.PetsSignal
if sig and sig.OnClose then
	sigConn = sig.OnClose(function() state.Destroy() end)
end
