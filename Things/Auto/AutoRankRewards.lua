-- AutoRankRewards: auto-collects Rank and VIP Rewards. Controlled by petsimx.lua via _G (both off by default):
-- _G.AutoRankReward / _G.AutoVipReward = true/false (collect whenever off cooldown)
-- _G.RankTimer() -> Rank / VIP timer string; _G.SetRankSpot() -> remember current position as the Rank Reward chest (true/false)
-- _G.TestRankTrip(withRedeem): test trip to the chest and back, optionally redeeming
-- Re-running calls env.__AutoRankRewards.Destroy() on the old copy (RUN_ID blocks overlap). env.PetsSignal calls Destroy on GUI close.
-- Rank Reward is claimed in the first world: save world/position, teleport there, redeem, return.
-- The game renames its remotes to "RemoteFunction"; real names are in the Library.Network cache. _remoteFunction(name),
-- an upvalue of Network.Invoke, returns the real remote without the anticheat _check. Never call Network.Invoke for this lookup.

local env = (getgenv and getgenv()) or _G
local KEY = "__AutoRankRewards"

local CHECK_INTERVAL = 1
local RETRY_DELAY    = 10
local MAX_FAILS      = 3
local FAIL_PAUSE     = 300
local RANK_AREA      = "Town"
local SPOT_FILE      = "AutoRankSpot.json"
local INDEX_KEY      = "__IndexFarm2"
local VIP_COOLDOWN   = 14400
local FIND_INTERVAL  = 10
local TP_START_WAIT  = 3
local TP_DONE_WAIT   = 25
local TP_TOTAL_WAIT  = 60
local REDEEM_TRIES   = 3

local prev = env[KEY]
if prev then
	if prev.Destroy then pcall(prev.Destroy) end
	local t0 = os.clock()
	while prev.busy and os.clock() - t0 < 90 do task.wait(0.2) end -- let the previous copy return the player first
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

-- SafeTP is owned by EggsOpen.lua (exported as EggTools.SafeTP); resolved lazily, nil when Safe Teleport is off
local function safeTP()
	local tools = _G.EggTools
	local S = tools and tools.SafeTP
	return S and S.on() and S or nil
end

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

-- timeout: an unknown name may hang instead of returning nil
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

-- fallback: search GC function constants for strings containing "redeem" and the given word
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

local offset = nil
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
	function(area)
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
	function(area)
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
	function(area)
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
						return true
					end
					task.wait()
				end
			else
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

-- a world without teleports (Christmas Event): returns its area, AutoFarm.lua gets back there by the cannon
local function cannonHome()
	local af = _G.PetTools and _G.PetTools.AutoFarm
	local world = curWorld()
	if not (af and af.LegitTeleport) or not world or world == "Spawn" then return nil end
	local ok, pick = pcall(function()
		if not (Library.Directory.Worlds[world] and Library.WorldCmds.HasAccess(world)) then return nil end
		local found
		for name, a in pairs(Library.Directory.Areas) do
			if a.world == world then
				if Library.WorldCmds.HasTeleport(name) then return nil end
				if Library.WorldCmds.HasArea(name) then found = name end
			end
		end
		return found
	end)
	return ok and pick or nil
end

-- teleport back home: by the cannon for a world without teleports, otherwise the usual way
local function goHome(area, alive)
	local a = Library.Directory.Areas[area]
	if not a then return false end
	if areaUsable(area) then return teleport(area) end
	local af = _G.PetTools and _G.PetTools.AutoFarm
	if not (af and af.LegitTeleport) then return false end
	releaseSafe()
	local okCall, ok = pcall(af.LegitTeleport, area, alive or function() return state.active end)
	return okCall and ok and true or false
end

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

-- no saved spot: look for a map object named rank + chest/reward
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

-- AutoIndex moves the character itself, so it is paused during the trip
local function pauseIndex()
	if not _G.AutoIndexFarm then return false end
	_G.AutoIndexFarm = false
	local t0 = os.clock()
	while env[INDEX_KEY] and env[INDEX_KEY].mainActive and os.clock() - t0 < 30 do task.wait(0.2) end
	return true
end

-- Legit trip (_G.LegitTeleport): game teleport -> walk to chest -> action -> teleport back -> walk to the old position.
-- Teleport and walking come from _G.PetTools.AutoFarm.LegitTeleport / LegitWalk (AutoFarm.lua).
local function legitTrip(action)
	local af = _G.PetTools and _G.PetTools.AutoFarm
	if not (af and af.IsMoving and af.LegitWalk) then
		return false
	end
	local epoch = af.WalkEpoch and af.WalkEpoch()
	local function aborted() return epoch ~= nil and af.WalkAborted(epoch) end
	if aborted() then return false end
	local function alive() return state.active and not aborted() end

	-- wait for farm-to-egg travel to finish (egg opening may be interrupted)
	local t0 = os.clock()
	while af.IsMoving() and os.clock() - t0 < 180 do task.wait(0.3) end
	if af.IsMoving() then return false end

	_G.RankTripBusy = true -- pauses legit farm and eggs
	local wasAuto, egg, amount = false, nil, nil
	local result = false
	pcall(function()
		task.wait(1)
		local auto = _G.EggTools and _G.EggTools.AutoOpen
		if auto and auto.Enabled and not auto.Afk then -- manually enabled Auto Open Eggs (AFK+TP pauses itself)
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
		local homeArea = cannonHome() or nearestArea()
		if not homeArea then return end
		releaseSafe()

		local area = savedSpot and savedSpot.area or RANK_AREA
		if aborted() or not teleport(area) then return end

		local target
		if savedSpot then
			target = CFrame.new(table.unpack(savedSpot.cf)).Position
		else
			local obj = findRankObject()
			if obj then target = obj:IsA("Model") and obj:GetPivot().Position or obj.Position end
		end
		if target then
			af.LegitWalk(target, 6, 60, alive)
		end
		task.wait(1)
		if aborted() then return end
		result = action()
		task.wait(1)

		if aborted() then return end
		if goHome(homeArea, alive) then
			af.LegitWalk(pos, 3, 120, alive)
		end
	end)

	if wasAuto and state.active and not aborted() then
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

-- save position -> travel -> action -> return (return runs regardless of the result)
local function trip(action)
	state.busy = true
	local wasIndex = pauseIndex()
	if _G.LegitTeleport then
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

	local root = getRoot()
	local home
	if root then
		local S = safeTP()
		local hidden = S and S.standing(root.Position) or false
		home = {
			world = curWorld(), area = cannonHome() or nearestArea(), hidden = hidden,
			cf = hidden and root.CFrame + Vector3.new(0, S.DEPTH, 0) or root.CFrame, -- always the real (above ground) point
		}
	end
	local result = false
	if home and home.world and home.area then
		-- in a cannon world the farm must not move the player during the trip
		local hold, wasBusy = not areaUsable(home.area), _G.RankTripBusy
		if hold then _G.RankTripBusy = true end
		local ok, res = pcall(function() return goToRankSpot() and action() end)
		result = ok and res

		local back = false
		for _ = 1, 2 do
			local okB, r = pcall(goHome, home.area)
			if okB and r then back = true break end
			task.wait(1)
		end
		if back then
			moveTo(home.cf, home.hidden)
			task.wait(0.3)
			moveTo(home.cf, home.hidden) -- repeat in case the game corrected the position after loading
		end
		if hold then _G.RankTripBusy = wasBusy end
	end

	if wasIndex then _G.AutoIndexFarm = true end
	state.busy = false
	return result
end

-- returns seconds left (<= 0 means ready), or nil + reason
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

local nextTry = { rank = 0, vip = 0 }
local fails = { rank = 0, vip = 0 }
local STAMP = { rank = "RankTimer", vip = "VIPCooldown" }

local function redeem(kind)
	local r = getRemote(kind)
	if not r then return false end
	local before = Library.Save.Get()[STAMP[kind]]
	pcall(function() return r:InvokeServer() end)
	-- confirm via save data: the timer must actually restart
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
	if not left or left > -1 then return end -- still on cooldown (1s margin) or timer unreadable
	if not getRemote(kind) then
		nextTry[kind] = os.clock() + FIND_INTERVAL
		return
	end

	local done
	local af = _G.PetTools and _G.PetTools.AutoFarm
	local epoch = _G.LegitTeleport and af and af.WalkEpoch and af.WalkEpoch()
	if kind == "rank" then
		if Library.Shared.IsTradingPlaza then return end
		done = trip(function()
			for n = 1, REDEEM_TRIES do
				if redeem(kind) then return true end
				task.wait(1)
			end
			return false
		end)
	else
		done = redeem(kind)
	end

	if not done and kind == "rank" and epoch and af.WalkAborted(epoch) then
		nextTry[kind] = os.clock() + FAIL_PAUSE -- cancelled by the user
	elseif done then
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

_G.TestRankTrip = function(withRedeem)
	if state.busy then return false, "trip already running" end
	task.spawn(function()
		local res = trip(function()
			task.wait(2)
			if withRedeem then return redeem("rank") end
			return true
		end)
	end)
	return true
end

local destroyed, sigConn = false, nil

function state.Destroy()
	if destroyed then return end
	destroyed = true
	state.active = false
	if sigConn then pcall(function() sigConn:Disconnect() end) end
	-- during a trip the thread finishes returning the player, then exits on its own
	if not state.busy and state.thread then pcall(task.cancel, state.thread) end
	if env.__AutoRankRewardsRun == RUN_ID then
		_G.AutoRankReward = false
		_G.AutoVipReward = false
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
