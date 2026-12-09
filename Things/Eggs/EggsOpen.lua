--------------------------------------------------------------------------------ыы22
-- CONFIG
--------------------------------------------------------------------------------
local CONFIG = {
	TeleportDistance = 10, -- if teleport is on and you are farther than this from the egg, teleport to it
	MaxFailures      = 5,  -- every N failures in a row -> a notification is shown (auto-open NEVER stops by itself)
	FailDelay        = 1,  -- pause after a failed purchase
	RescanInterval   = 15, -- how often to rescan eggs on the map
	AfkAttempts      = 8,    -- AFK+TP: how many purchase attempts at the egg before giving up and going back
	AfkRetryWait     = 0.05, -- AFK+TP: pause between attempts at the egg
	AfkStartWait     = 1,    -- AFK+TP: max wait for the animation-start signal after a purchase
	AfkMinCycle      = 0.35,  -- AFK+TP: minimum time of one full cycle (egg -> buy -> home). Needed with No Egg Animation, where the game's cooldown is ~0 and the teleports get too fast. Lower = faster
	AfkCooldownMax   = 2,   -- AFK+TP: max wait for the egg-opening animation to finish
	AfkHomeWait      = 0.35,  -- AFK+TP: minimum time to stand at Home after buying, before going to the egg again (on top of waiting for the animation). Lower = faster
	AfkEggOffset     = Vector3.new(0, 3, 6), -- AFK+TP: where to stand relative to the egg center
	AfkArriveWindow  = 0.3,  -- AFK+TP: how long (sec, + ping) to retry at the egg after arriving. After that a refusal = "cooldown not over" -> go Home right away
	AfkCdMargin      = 0.1,  -- AFK+TP: safety margin added to the learned cooldown
	AfkCdPrecision   = 0.15, -- AFK+TP: stop refining the cooldown when it is known this precisely
	AfkSpamMax       = 15,   -- AFK+TP: if the server says "too fast", keep spamming at the egg for at most this many seconds (then go Home)
	StealthDepthMin  = 15,   -- Hidden TP: minimum depth under the target (studs)
	StealthDepthMax  = 20,   -- Hidden TP: maximum depth under the target (studs)
	StealthPlatform  = Vector3.new(14, 1, 14), -- Hidden TP: size of the invisible platform under the player
	MoneyPoll        = 0.5,  -- how often (sec) to check the balance while waiting for money
	MoneyMargin      = 1.01, -- wait until balance >= price * amount * this (the price on the egg is rounded)
	MoneyWords       = { "enough", "afford", "insufficient", "not enough", "need more", "too poor" }, -- parts of the server's "no money" message (lowercase)
}

--------------------------------------------------------------------------------
-- SERVICES AND UTILITIES
--------------------------------------------------------------------------------
local env = (getgenv and getgenv()) or _G
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local StarterGui = game:GetService("StarterGui")
local LocalPlayer = Players.LocalPlayer

-- Re-run: stop the old version
if _G.EggTools and _G.EggTools.AutoOpen then
	pcall(_G.EggTools.AutoOpen.Stop)
end
_G.EggToolsGen = (_G.EggToolsGen or 0) + 1
local myGen = _G.EggToolsGen

local function notify(text)
	pcall(function()
		StarterGui:SetCore("SendNotification", { Title = "Eggs", Text = text, Duration = 6 })
	end)
end

local function getRoot()
	local char = LocalPlayer.Character
	return char and char:FindFirstChild("HumanoidRootPart")
end

--------------------------------------------------------------------------------
-- 0. CAPTURING THE REAL PURCHASE CALL
-- Remotes are encrypted, so we wait until you open an egg manually once.
-- The hook remembers the remote, the method and the arguments. After that we repeat
-- this call, substituting our own egg and amount.
-- The data is stored in env, so it survives a script restart.
--------------------------------------------------------------------------------
local Captured = env.__EggCapturedV2
if not Captured then
	Captured = { remote = nil, method = nil, args = nil }
	env.__EggCapturedV2 = Captured
end

-- disable the hook of the old script version (it used to call this function)
env.__EggIsEgg = nil

local Lib, Net
local eggCache = {} -- [eggId] = { inst, ... }
local eggOrder = {} -- [eggId] = position in the Workspace tree (1, 2, 3...)

-- A simple set table of egg names. The hook only READS it and doesn't call
-- any functions, so it doesn't break the game's scripts.
local EggNames = {}
env.__EggNamesV2 = EggNames

local function rebuildNames()
	local set = {}
	for id in pairs(eggCache) do set[id] = true end
	local d = Lib and Lib.Directory and Lib.Directory.Eggs
	if type(d) == "table" then
		for k in pairs(d) do
			if type(k) == "string" then set[k] = true end
		end
	end
	for k in pairs(EggNames) do EggNames[k] = nil end
	for k in pairs(set) do EggNames[k] = true end
end

if not env.__EggHookV2 then
	if hookmetamethod and getnamecallmethod and newcclosure and checkcaller then
		env.__EggHookV2 = true
		local oldNamecall
		oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
			local method = getnamecallmethod()
			if method == "InvokeServer" or method == "FireServer" then
				if not checkcaller() then
					local first = ...
					local names = env.__EggNamesV2
					if type(first) == "string" and names and names[first] then
						local c = env.__EggCapturedV2
						if c then
							c.remote = self
							c.method = method
							c.args = table.pack(...)
						end
					end
				end
			end
			return oldNamecall(self, ...)
		end))
	end
end

--------------------------------------------------------------------------------
-- 1. GAME LIBRARY AND Network.Invoke (fallback)
--------------------------------------------------------------------------------
local function getLib()
	if Lib then return Lib end
	local fw = ReplicatedStorage:FindFirstChild("Framework")
	local m = fw and fw:FindFirstChild("Library")
	if m and m:IsA("ModuleScript") then
		local ok, res = pcall(require, m)
		if ok and type(res) == "table" then Lib = res end
	end
	return Lib
end

local function pickNetwork(m)
	if type(m) ~= "table" then return nil end
	if type(m.Invoke) == "function" then return m end
	local n = m.Network
	if type(n) == "table" and type(n.Invoke) == "function" then return n end
	return nil
end

-- only called if the remote hasn't been captured, nothing is required at startup
local function resolveNetwork()
	if Net then return Net end
	Net = pickNetwork(getLib())
	if Net then return Net end

	local lib = ReplicatedStorage:FindFirstChild("Library")
	local client = lib and lib:FindFirstChild("Client")
	local mod = client and client:FindFirstChild("Network")
	if mod and mod:IsA("ModuleScript") then
		local ok, res = pcall(require, mod)
		if ok then Net = pickNetwork(res) end
	end
	return Net
end

local function isOpening()
	local v = Lib and Lib.Variables
	return v and (tonumber(v.OpeningEgg) or 0) > 0 or false
end

--------------------------------------------------------------------------------
-- 2. FINDING EGGS ON THE MAP
--------------------------------------------------------------------------------
local function scanEggs()
	local found = {}
	local order, seq = {}, 0 -- order of eggs as in the Workspace (Explorer) tree
	local map = Workspace:FindFirstChild("__MAP")
	local root = map or Workspace
	local n = 0
	for _, d in ipairs(root:GetDescendants()) do
		n = n + 1
		if n % 3000 == 0 then task.wait() end
		local id = d:GetAttribute("ID")
		if type(id) == "string" and d:FindFirstChild("Center") and d:FindFirstChild("PriceHUD") then
			local list = found[id]
			if not list then
				list = {}
				found[id] = list
				seq = seq + 1
				order[id] = seq
			end
			list[#list + 1] = d
		end
	end
	eggCache = found
	eggOrder = order
end

local function nearestEgg(eggId)
	local list = eggCache[eggId]
	if not list then return nil end
	local rootPart = getRoot()
	local origin = rootPart and rootPart.Position
	local best, bestCenter, bestDist
	for i = #list, 1, -1 do
		local inst = list[i]
		if not inst.Parent then
			table.remove(list, i)
		else
			local c = inst:FindFirstChild("Center")
			if c and c:IsA("BasePart") then
				local dist = origin and (c.Position - origin).Magnitude or 0
				if not bestDist or dist < bestDist then
					best, bestCenter, bestDist = inst, c, dist
				end
			end
		end
	end
	return best, bestCenter, bestDist
end

--------------------------------------------------------------------------------
-- 3. OPENING EGGS
--------------------------------------------------------------------------------
local EggTools = {}

function EggTools.Refresh() scanEggs() end

-- Egg order: pairs "regular egg -> its Golden version", pairs go by the price of the
-- regular egg (cheaper first). Price of the Golden egg is ignored when it has a regular one.
-- A Golden egg without a regular version is a group of its own (sorted by its own price).
-- Several copies of one egg -> the lowest price. Eggs without a readable price go to the end
-- (in Workspace order, then by name).
local PRICE_MULT = { K = 1e3, M = 1e6, B = 1e9, T = 1e12, QA = 1e15, QI = 1e18, SX = 1e21, SP = 1e24, OC = 1e27, NO = 1e30, DC = 1e33 }

local function readPrice(inst)
	local ok, price = pcall(function()
		local text = tostring(inst.PriceHUD.EggCost.Amount.Text):gsub("<[^>]->", ""):gsub("[,%s]", "")
		local num, suf = text:match("^([%d%.]+)(%a*)")
		num = tonumber(num)
		if not num then return nil end
		return num * (suf ~= "" and PRICE_MULT[suf:upper()] or 1)
	end)
	return ok and price or nil
end

local GOLDEN_PREFIX = "Golden "

local function sortEggNames(names)
	local has = {}
	for _, id in ipairs(names) do has[id] = true end

	local price = {}
	for _, id in ipairs(names) do
		local best
		for _, inst in ipairs(eggCache[id] or {}) do
			local p = inst.Parent and readPrice(inst)
			if p and (not best or p < best) then best = p end
		end
		price[id] = best or math.huge
	end

	-- group key = name of the regular egg; golden = true for the Golden version
	local function info(id)
		if id:sub(1, #GOLDEN_PREFIX) == GOLDEN_PREFIX then
			local base = id:sub(#GOLDEN_PREFIX + 1)
			if has[base] then return base, true end
		end
		return id, false
	end

	table.sort(names, function(a, b)
		local ka, ga = info(a)
		local kb, gb = info(b)
		if ka ~= kb then
			local pa, pb = price[ka] or price[a], price[kb] or price[b]
			if pa ~= pb then return pa < pb end
			local oa, ob = eggOrder[ka] or math.huge, eggOrder[kb] or math.huge
			if oa ~= ob then return oa < ob end
			return ka < kb
		end
		return (not ga) and gb -- regular first, then its Golden version
	end)
end

function EggTools.GetEggNames()
	local names = {}
	for id, list in pairs(eggCache) do
		for _, inst in ipairs(list) do
			if inst.Parent and inst:GetAttribute("Unlocked") ~= false then
				names[#names + 1] = id
				break
			end
		end
	end
	pcall(sortEggNames, names)
	return names
end

-- Whether the remote has been captured (true/false) and with which egg
function EggTools.IsLearned()
	return Captured.remote ~= nil and Captured.args ~= nil
end

function EggTools.GetLearnedEgg()
	local e = Captured.args and Captured.args[1]
	if type(e) == "string" and e ~= "" then return e end
	return nil
end

-- Build arguments from the captured template:
-- [1] = egg, and if two booleans follow - they are triple and octuple
local function buildArgs(eggId, amount)
	local src = Captured.args
	local args = table.pack(table.unpack(src, 1, src.n))
	args[1] = eggId
	if type(args[2]) == "boolean" and type(args[3]) == "boolean" then
		args[2] = (amount == 3)
		args[3] = (amount == 8)
	end
	return args
end

-- One purchase call. amount: 1, 3 or 8. Returns success, message
function EggTools.OpenOnce(eggId, amount)
	if type(eggId) ~= "string" or eggId == "" then
		return false, "Egg not selected"
	end
	amount = tonumber(amount) or 1

	-- not captured yet -> try to capture it ourselves (no manual opening needed)
	if not (Captured.remote and Captured.args) and EggTools.AutoLearn then
		EggTools.AutoLearn(eggId)
	end

	-- main path: repeat the captured call
	if Captured.remote and Captured.args then
		local args = buildArgs(eggId, amount)
		local remote, method = Captured.remote, Captured.method
		local res = table.pack(pcall(function()
			return remote[method](remote, table.unpack(args, 1, args.n))
		end))
		if not res[1] then
			return false, tostring(res[2])
		end
		if method == "InvokeServer" and res[2] == false then
			return false, res[3] or "server refused"
		end
		return true, res[3]
	end

	return false, "Remote not found (see console, F9)"
end

local AutoOpen = {
	Enabled = false,
	Egg = nil,
	Amount = 1,
	Delay = 0.3,
	Teleport = false,
	WaitAnimation = false,
	Afk = false,      -- AFK+TP: stand at Home, hop to the egg only for the purchase
	Home = nil,       -- CFrame of the spot to return to
	Stealth = false,  -- Hidden TP: every teleport lands 15-20 studs UNDER the target, on an invisible platform
	LastReal = nil,   -- last real (visible) teleport target, used to come back up when stopping
	Opened = 0,
	Token = nil,
}

--------------------------------------------------------------------------------
-- HIDDEN TP: teleport 15-20 studs under the target and put an invisible platform
-- under the player so he does not fall. Nobody sees him (he is under the map).
--------------------------------------------------------------------------------
local stealthPart

local function removePlatform()
	if stealthPart then
		pcall(function() stealthPart:Destroy() end)
		stealthPart = nil
	end
end

local function placePlatform(pos)
	local r = getRoot()
	if not r then return end
	if not (stealthPart and stealthPart.Parent) then
		local part = Instance.new("Part")
		part.Name = "EggStealthPlatform"
		part.Anchored = true
		part.CanCollide = true
		part.CanQuery = false
		part.CanTouch = false
		part.Transparency = 1
		part.Size = CONFIG.StealthPlatform
		part.Parent = Workspace
		stealthPart = part
	end
	-- distance from the root center to the soles of the feet
	local feet = 3
	pcall(function()
		local hum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
		if hum then feet = hum.HipHeight + r.Size.Y / 2 end
	end)
	stealthPart.CFrame = CFrame.new(pos.X, pos.Y - feet - stealthPart.Size.Y / 2, pos.Z)
end

-- Teleport to cf. hidden = true -> 15-20 studs lower + platform; false -> normal teleport, platform removed
local function tpTo(cf, hidden)
	local r = getRoot()
	if not r then return false end
	AutoOpen.LastReal = cf -- the real (visible) target, to come back up when stopping
	if hidden then
		local depth = CONFIG.StealthDepthMin + math.random() * (CONFIG.StealthDepthMax - CONFIG.StealthDepthMin)
		local pos = cf.Position - Vector3.new(0, depth, 0)
		placePlatform(pos)              -- platform FIRST, so there is no fall
		r.CFrame = CFrame.new(pos) * (cf - cf.Position)
	else
		removePlatform()
		r.CFrame = cf
	end
	pcall(function()
		r.AssemblyLinearVelocity = Vector3.zero
		r.AssemblyAngularVelocity = Vector3.zero
	end)
	return true
end

-- come back up to the real map (used when stopping / turning Hidden TP off)
local function leaveStealth()
	if not stealthPart then return end
	local target = (AutoOpen.Afk and AutoOpen.Home) or AutoOpen.LastReal
	if target then
		tpTo(target, false)
	else
		removePlatform()
	end
end

--------------------------------------------------------------------------------
-- AUTO-LEARN: get the real remote straight from the game's Network module
--
-- How the game hides remotes (Library.Client.Network): the server names every remote with
-- a hash (SHA1 of "Network3//<JobId>/<kind>/<name>"), the client then renames ALL of them to
-- "RemoteFunction"/"RemoteEvent" and keeps a private cache hash -> remote.
-- Network.Invoke has 3 upvalues: [1] _check (anti-exploit check), [2] _remoteFunction(name)
-- (returns the cached remote for a name), [3] _bindableFunctionTx.
-- We call ONLY _remoteFunction("Buy Egg"): it gives the real RemoteFunction without going
-- through _check. NEVER call Network.Invoke itself from here: _check detects executor
-- threads (getgenv in the environment), logs it via _G.Blunder and does nothing.
--------------------------------------------------------------------------------
local function findGameRemote(name)
	local net = resolveNetwork()
	if not net or type(net.Invoke) ~= "function" then
		return nil, "Network.Invoke not found"
	end
	local okU, ups = pcall(debug.getupvalues, net.Invoke)
	if not okU or type(ups) ~= "table" then
		return nil, "debug.getupvalues unavailable"
	end

	local function fnName(f)
		local okN, n = pcall(function() return debug.info(f, "n") end)
		if okN and type(n) == "string" and n ~= "" then return n end
		local okI, info = pcall(debug.getinfo, f)
		if okI and type(info) == "table" and type(info.name) == "string" then return info.name end
		return nil
	end

	-- 1) by function name; 2) by position (upvalue #2)
	local resolver
	for _, f in pairs(ups) do
		if type(f) == "function" and fnName(f) == "_remoteFunction" then
			resolver = f
			break
		end
	end
	if not resolver and type(ups[2]) == "function" then
		resolver = ups[2]
	end
	if not resolver then return nil, "_remoteFunction not found among upvalues" end

	local ok, r = pcall(resolver, name)
	if ok and typeof(r) == "Instance" and r:IsA("RemoteFunction") then
		return r
	end
	return nil, "resolver returned: " .. tostring(r)
end

local lastLearnTry = 0
function EggTools.AutoLearn(eggId)
	if Captured.remote and Captured.args then return true end
	if os.clock() - lastLearnTry < 3 then return false end
	lastLearnTry = os.clock()

	local remote, err = findGameRemote("Buy Egg")
	if not remote then
		warn("[Eggs] AutoLearn failed: " .. tostring(err))
		return false
	end

	Captured.remote = remote
	Captured.method = "InvokeServer"
	Captured.args = table.pack((type(eggId) == "string" and eggId ~= "") and eggId or "", false, false)

	return true
end

-- learn right at startup, as soon as the game's library is loaded
task.spawn(function()
	local t = 0
	while _G.EggToolsGen == myGen and not (Captured.remote and Captured.args) and t < 60 do
		if getLib() and EggTools.AutoLearn("") then break end
		task.wait(2)
		t += 2
	end
end)

-- Remember the current position as the AFK spot
function EggTools.SetHome()
	local r = getRoot()
	if r then
		AutoOpen.Home = r.CFrame
		return true
	end
	return false
end

-- Turn AFK+TP on/off. Turning it ON remembers where you are standing right now.
function EggTools.SetAfk(value)
	value = value and true or false
	AutoOpen.Afk = value
	if value then
		if not EggTools.SetHome() then AutoOpen.Home = nil end
	end
	return value
end

-- Hidden TP on/off (teleports 15-20 studs under the target + invisible platform)
function EggTools.SetStealth(value)
	value = value and true or false
	AutoOpen.Stealth = value
	if not value and not AutoOpen.Enabled then
		leaveStealth()
	end
	return value
end

-- The game's real cooldown = the egg opening animation.
-- We count "Opening Egg" (start) and "Done Opening Egg" (end) signals, so even an
-- instant animation can't be missed and an OLD animation can't be mistaken for ours.
local startCount, doneCount = 0, 0
local animStart, animDuration = nil, nil -- when the current animation started / how long the last one took
local signalsHooked = false
local function hookSignals()
	local lib = getLib()
	if not lib then return false end
	local gen = _G.EggToolsGen
	local ok = pcall(function()
		lib.Signal.Fired("Opening Egg"):Connect(function()
			if _G.EggToolsGen == gen then
				startCount = startCount + 1
				animStart = os.clock()
			end
		end)
		lib.Signal.Fired("Done Opening Egg"):Connect(function()
			if _G.EggToolsGen == gen then
				doneCount = doneCount + 1
				if animStart then animDuration = os.clock() - animStart end
			end
		end)
	end)
	if ok then signalsHooked = true end
	return ok
end
task.spawn(function()
	local t = 0
	while not hookSignals() and t < 30 do
		task.wait(0.5)
		t += 0.5
	end
end)

-- true while any egg animation (the cooldown) is still running
local function animActive()
	if isOpening() then return true end
	return signalsHooked and startCount > doneCount
end

local RunService = game:GetService("RunService")

-- Wait while an animation is running (until its real end).
local function waitAnimEnd(alive)
	local t = os.clock()
	while animActive() and alive() and os.clock() - t < CONFIG.AfkCooldownMax do
		RunService.Heartbeat:Wait()
	end
end

-- After a successful purchase: wait for OUR animation to start, then (almost) to finish.
-- `startBefore` = startCount right before the purchase call.
-- Returns true if our animation actually started (= the purchase really went through).
local function waitCooldown(startBefore, token)
	local t = os.clock()
	local function alive() return AutoOpen.Enabled and AutoOpen.Token == token end
	local started = true
	if signalsHooked then
		while startCount <= startBefore and not isOpening()
			and os.clock() - t < 1 and alive() do
			RunService.Heartbeat:Wait()
		end
		started = (startCount > startBefore) or isOpening()
	else
		task.wait(0.15)
	end
	waitAnimEnd(alive)
	return started
end

--------------------------------------------------------------------------------
-- AFK+TP: LEARNING THE REAL PURCHASE COOLDOWN
-- The end of the animation is NOT the end of the server cooldown, so the cooldown
-- is learned from the purchases themselves (time since the previous purchase):
--   success after X sec -> cooldown <= X (upper)
--   refusal after X sec -> cooldown >  X (lower)
-- We stand at Home until "last purchase + cooldown" and only then hop to the egg.
-- Values are kept in env per egg+amount, so a script restart doesn't reset them.
--------------------------------------------------------------------------------
local CdStore = env.__EggCdV1
if not CdStore then
	CdStore = {}
	env.__EggCdV1 = CdStore
end

local function cdGet(eggId, amount)
	local key = tostring(eggId) .. "#" .. tostring(amount)
	local cd = CdStore[key]
	if not cd then
		cd = { last = nil, lower = 0, upper = nil }
		CdStore[key] = cd
	end
	return cd
end

-- how many seconds after the last purchase to try again
local function cdTarget(cd)
	if not cd.last then return 0 end
	local lo, up = cd.lower, cd.upper
	if up then
		if up - lo <= CONFIG.AfkCdPrecision then
			return up + CONFIG.AfkCdMargin -- learned
		end
		return (lo + up) / 2 -- still refining: try in the middle
	end
	if lo <= 0 then return 0 end -- nothing known yet
	return math.max(lo * 1.5, lo + 0.5) -- only refusals so far: try later
end

local function cdOnSuccess(cd, callTime)
	if cd.last then
		local e = callTime - cd.last
		if not cd.upper or e < cd.upper then cd.upper = e end
		if cd.lower >= cd.upper then
			cd.lower = math.max(0, cd.upper - CONFIG.AfkCdPrecision)
		end
	end
	cd.last = callTime
end

-- returns true if the refusal looks like "cooldown not over yet"
local function cdOnRefuse(cd, callTime)
	if not cd.last then return false end -- never bought yet: real failure (money, locked egg...)
	local e = callTime - cd.last
	if e >= CONFIG.AfkCooldownMax then return false end
	if e > cd.lower then cd.lower = e end
	if cd.upper and cd.lower >= cd.upper then
		if cd.lower > cd.upper + 0.5 then
			cd.upper = nil -- cooldown became longer - learn it again
		else
			cd.upper = cd.lower + 0.2 -- just ping jitter
		end
	end
	return true
end


--------------------------------------------------------------------------------
-- MONEY: how much the player has / how much the egg costs
-- balance = Lib.Save.Get()[currency]   (same thing FarmStats reads from the GUI)
-- price   = number on the egg's PriceHUD.EggCost.Amount (shortened like "1.5M", so approximate)
--------------------------------------------------------------------------------
local MULT = { K = 1e3, M = 1e6, B = 1e9, T = 1e12, QA = 1e15, QI = 1e18, SX = 1e21, SP = 1e24, OC = 1e27, NO = 1e30, DC = 1e33 }
local function parseShort(text)
	text = tostring(text):gsub("<[^>]->", ""):gsub("[,%s]", "")
	local num, suf = text:match("^([%d%.]+)(%a*)")
	num = tonumber(num)
	if not num then return nil end
	if suf ~= "" then
		local m = MULT[suf:upper()]
		if m then num = num * m end
	end
	return num
end

-- returns balance, pricePerOne (either can be nil if unknown)
local function moneyInfo(eggId)
	local lib = getLib()
	local balance, price
	pcall(function()
		local def = lib.Directory.Eggs[eggId]
		local save = lib.Save.Get()
		if def and save then balance = tonumber(save[def.currency]) end
	end)
	local egg = nearestEgg(eggId)
	if egg then
		pcall(function()
			local hud = egg:FindFirstChild("PriceHUD")
			local cost = hud and hud:FindFirstChild("EggCost")
			local lbl = cost and cost:FindFirstChild("Amount")
			if lbl then price = parseShort(lbl.Text) end
		end)
	end
	return balance, price, egg
end

-- true = enough money, false = not enough, nil = can't tell
local function affordable(eggId, amount, margin)
	local balance, price, egg = moneyInfo(eggId)
	if balance and price then
		return balance >= price * (tonumber(amount) or 1) * (margin or 1)
	end
	local ca = egg and egg:GetAttribute("CanAfford") -- the game's own flag (for 1 egg)
	if ca ~= nil and (tonumber(amount) or 1) <= 1 then return ca and true or false end
	return nil
end

local lastRefuseMsg
local function isMoneyRefusal(msg, eggId, amount)
	local text = tostring(msg or ""):lower()
	if text ~= lastRefuseMsg then
		lastRefuseMsg = text
		print("[Eggs] server refused: " .. tostring(msg)) -- so you can see the real texts
	end
	local a = affordable(eggId, amount)
	if a == false then return true end
	for _, w in ipairs(CONFIG.MoneyWords) do
		if text:find(w, 1, true) then return true end
	end
	return false
end

local function goHome()
	local home = AutoOpen.Home
	local r = getRoot()
	if r and home then
		tpTo(home, AutoOpen.Stealth)
	end
end

local function toEgg(center)
	local r = getRoot()
	if not r then return false end
	tpTo(CFrame.new(center.Position + CONFIG.AfkEggOffset), AutoOpen.Stealth)
	return true
end

-- One AFK cycle: wait at Home until the cooldown is over -> egg -> buy -> Home
-- Returns ok, msg, isCooldown, isMoney
local function afkOpenOnce(eggId, amount, token)
	local function alive() return AutoOpen.Enabled and AutoOpen.Token == token end

	if not AutoOpen.Home then EggTools.SetHome() end
	if not (AutoOpen.Home and getRoot()) then
		return false, "Character not ready"
	end

	-- 1) at Home: a previous animation still running? wait for it
	if animActive() then
		waitAnimEnd(alive)
		if not alive() then return false, "stopped" end
	end

	-- 2) at Home: wait until the (learned) cooldown is over. Don't go to the egg too early.
	local cd = cdGet(eggId, amount)
	if cd.last then
		local readyAt = cd.last + cdTarget(cd)
		while os.clock() < readyAt and alive() do
			task.wait(math.min(0.1, readyAt - os.clock()))
		end
		if not alive() then return false, "stopped" end
	end

	-- 2b) no money -> don't even go to the egg, just wait here
	if affordable(eggId, amount) == false then
		return false, "not enough money", false, true
	end

	local egg, center = nearestEgg(eggId)
	if not (egg and center) then
		return false, "Egg not found on the map"
	end

	-- 3) hop to the egg and buy.
	--    "too fast" (cooldown) -> DON'T go Home, keep spamming the purchase right here until it goes through.
	--    "not enough money"    -> go Home and wait for money (handled by the caller).
	local ping = 0
	pcall(function() ping = LocalPlayer:GetNetworkPing() end)
	local cycleStart = os.clock()
	toEgg(center)

	local ok, msg = false, "no attempt"
	local startBefore = startCount
	local callTime = os.clock()
	local moneyRefused, lastIsCd = false, false
	local deadline = os.clock() + CONFIG.AfkSpamMax
	while true do
		startBefore = startCount
		callTime = os.clock()
		local okCall, a, b = pcall(EggTools.OpenOnce, eggId, amount)
		if okCall then ok, msg = a, b else ok, msg = false, tostring(a) end
		if ok then break end
		if not alive() then break end
		if isMoneyRefusal(msg, eggId, amount) then
			moneyRefused = true
			break
		end
		lastIsCd = cdOnRefuse(cd, callTime)
		if os.clock() >= deadline then break end
		local r = getRoot()
		local away = r and (r.Position - center.Position)
		if away and AutoOpen.Stealth then away = Vector3.new(away.X, 0, away.Z) end
		if away and away.Magnitude > 12 then
			toEgg(center) -- got pushed away / rubber-banded
		end
		task.wait(CONFIG.AfkRetryWait)
	end

	if ok and Captured.method == "FireServer" then
		-- FireServer returns instantly: give the packet time to reach the server before we leave
		task.wait(ping * 0.5 + 0.05)
	end

	-- 4) opened or no money (or gave up) -> go back to the spot
	goHome()
	local homeSince = os.clock()

	if ok then
		-- stand at Home until the animation is over
		local started = waitCooldown(startBefore, token)
		if not started and Captured.method == "FireServer" and signalsHooked then
			-- FireServer can't report a refusal; no animation = the server refused
			ok, msg = false, "no animation (refused)"
		end
	end

	if ok then
		cdOnSuccess(cd, callTime)
		local homeRest = CONFIG.AfkHomeWait - (os.clock() - homeSince)
		if homeRest > 0 and alive() then task.wait(homeRest) end
		local rest = CONFIG.AfkMinCycle - (os.clock() - cycleStart)
		if rest > 0 and alive() then task.wait(rest) end
		return true, msg, false, false
	end

	return false, msg, lastIsCd, moneyRefused
end

-- Stand still (at Home in AFK mode) until the player can afford the egg.
local function waitForMoney(eggId, amount, token, afk)
	local function alive() return AutoOpen.Enabled and AutoOpen.Token == token end
	if afk then goHome() end
	notify("Not enough money - waiting at the spot")
	AutoOpen.WaitingMoney = true
	while alive() do
		local a = affordable(eggId, amount, CONFIG.MoneyMargin)
		if a == true then break end
		task.wait(a == nil and 3 or CONFIG.MoneyPoll) -- can't tell the balance: re-check slowly, the loop will just try to buy
		if a == nil then break end
	end
	AutoOpen.WaitingMoney = false
end

function AutoOpen.Start(eggId, amount)
	if AutoOpen.Enabled then return end
	if eggId then AutoOpen.Egg = eggId end
	if amount then AutoOpen.Amount = tonumber(amount) or 1 end
	-- if no egg is selected - take the one that was opened manually
	if not AutoOpen.Egg then AutoOpen.Egg = EggTools.GetLearnedEgg() end
	if not AutoOpen.Egg then
		return
	end

	local token = {}
	AutoOpen.Token = token
	AutoOpen.Enabled = true
	AutoOpen.Opened = 0
	if AutoOpen.Afk then EggTools.SetHome() end -- return to where you stand NOW

	task.spawn(function()
		if not EggTools.IsLearned() then
			pcall(EggTools.AutoLearn, AutoOpen.Egg)
		end
		local fails = 0

		-- One iteration of the loop. It is run under pcall below, so ANY error
		-- inside it can't kill the auto-open thread.
		local function step()
			local id = AutoOpen.Egg

			if AutoOpen.Teleport and not AutoOpen.Afk then
				local egg, center, dist = nearestEgg(id)
				local rootPart = getRoot()
				if AutoOpen.Stealth and rootPart and center then
					-- we stand under the map: compare only the horizontal distance
					local d = rootPart.Position - center.Position
					dist = Vector3.new(d.X, 0, d.Z).Magnitude
				end
				if egg and center and dist and dist > CONFIG.TeleportDistance then
					if rootPart then
						tpTo(CFrame.new(center.Position + Vector3.new(0, 3, 6)), AutoOpen.Stealth)
						task.wait(0.3)
					end
				end
			end

			if AutoOpen.WaitAnimation and not AutoOpen.Afk then
				local t = os.clock()
				while animActive() and os.clock() - t < 25 and AutoOpen.Enabled and AutoOpen.Token == token do
					task.wait(0.05)
				end
			end

			local amountNow = AutoOpen.Amount
			local ok, msg, isCd, isMoney
			if AutoOpen.Afk then
				ok, msg, isCd, isMoney = afkOpenOnce(id, amountNow, token)
			else
				ok, msg = EggTools.OpenOnce(id, amountNow)
				if not ok then isMoney = isMoneyRefusal(msg, id, amountNow) end
			end
			if not ok and isMoney then
				-- not enough currency: stand at the chosen spot until it accumulates (not a failure)
				fails = 0
				waitForMoney(id, amountNow, token, AutoOpen.Afk)
			elseif ok then
				fails = 0
				AutoOpen.Opened = AutoOpen.Opened + (tonumber(amountNow) or 1)
				task.wait(math.max(0.05, AutoOpen.Delay))
			elseif isCd then
				-- AFK+TP: cooldown simply wasn't over. Not an error: we are already at Home,
				-- the next cycle waits there with the corrected cooldown.
				task.wait(0.05)
			else
				-- Failure: NEVER stop auto-open. Just count it, warn once in a while and retry.
				fails = fails + 1
				if fails % CONFIG.MaxFailures == 0 then
					notify("Error (still retrying): " .. tostring(msg))
				end
				task.wait(CONFIG.FailDelay)
			end
		end

		while AutoOpen.Enabled and AutoOpen.Token == token do
			local okStep, err = pcall(step)
			if not okStep then
				-- unexpected script error: log it, wait and keep going
				warn("[Eggs] error in auto-open loop (continuing): " .. tostring(err))
				task.wait(CONFIG.FailDelay)
			end
		end
		-- stopped: come back up from under the map (unless a new run has already started)
		if not AutoOpen.Enabled then pcall(leaveStealth) end
	end)
end

function AutoOpen.Stop()
	AutoOpen.Enabled = false
	pcall(leaveStealth)
end

EggTools.AutoOpen = AutoOpen
EggTools.Config = CONFIG
_G.EggTools = EggTools

--------------------------------------------------------------------------------
-- 4. DISABLING THE EGG OPENING ANIMATION
-- Controlled by a variable:
--   _G.NoEggAnimation = true   -- no animation (eggs open instantly)
--   _G.NoEggAnimation = false  -- normal animation
-- The replacement is installed once, after that the variable can be changed freely.
--------------------------------------------------------------------------------
if _G.NoEggAnimation == nil then
	_G.NoEggAnimation = false
end

local NoAnim = { Method = nil, Installed = false }

-- Instant replacement of OpenEgg: same signals and counter, but no animation
local function InstantOpen(eggName, pets)
	local vars = Lib.Variables

	env.__LastEggOpen = {
		egg = eggName,
		count = (type(pets) == "table") and #pets or 1,
	}

	vars.OpeningEgg = vars.OpeningEgg + 1
	Lib.Signal.Fire("Opening Egg", eggName)

	game:GetService("RunService").Heartbeat:Wait() -- one frame so other scripts can react

	vars.OpeningEgg = math.max(vars.OpeningEgg - 1, 0)
	Lib.Signal.Fire("Done Opening Egg", eggName)
end

local function installNoAnim()
	if env.__NoEggAnimInstalled then
		NoAnim.Installed = true
		NoAnim.Method = env.__NoEggAnimInstalled
		return
	end

	-- wait for the game library to load
	local waited = 0
	while not getLib() and waited < 20 do
		task.wait(0.5)
		waited += 0.5
	end
	if not Lib then
		return
	end
	while not Lib.Loaded do
		game:GetService("RunService").Heartbeat:Wait()
	end

	local isExec = isexecutorclosure or checkclosure or function() return false end

	local function looksRight(f)
		local ok, consts = pcall(debug.getconstants, f)
		if not ok or type(consts) ~= "table" then return true end
		return table.find(consts, "Opening Egg") ~= nil
	end

	local function findOpenEgg()
		if not (getgc and islclosure and debug.info) then return nil end
		for _, f in ipairs(getgc()) do
			if type(f) == "function" and islclosure(f) and not isExec(f)
				and debug.info(f, "n") == "OpenEgg" and looksRight(f) then
				return f
			end
		end
	end

	local target
	for _ = 1, 20 do -- wait up to ~10 sec in case the game is still loading
		target = findOpenEgg()
		if target then break end
		task.wait(0.5)
	end

	local method

	-- Method 1: function replacement. The wrapper checks the variable itself:
	-- on -> instant version, off -> original.
	if target and hookfunction then
		local old
		local ok = pcall(function()
			old = hookfunction(target, function(...)
				if _G.NoEggAnimation then
					return InstantOpen(...)
				end
				return old(...)
			end)
		end)
		if ok and old then method = "hookfunction" end
	end

	-- Method 2 (fallback): the game's subscriptions are disabled/enabled by the variable
	if not method and getconnections then
		local ok = pcall(function()
			local sources = {
				Lib.Network.Fired("Open Egg"),
				Lib.Signal.Fired("Open Egg"),
			}
			local original = {}
			for _, sig in ipairs(sources) do
				for _, c in ipairs(getconnections(sig)) do
					original[#original + 1] = c
				end
			end
			for _, sig in ipairs(sources) do
				sig:Connect(function(eggName, pets)
					if _G.NoEggAnimation then
						task.spawn(InstantOpen, eggName, pets)
					end
				end)
			end

			local applied = false
			task.spawn(function()
				while _G.EggToolsGen == myGen do
					local want = _G.NoEggAnimation and true or false
					if want ~= applied then
						applied = want
						for _, c in ipairs(original) do
							pcall(function()
								if want then c:Disable() else c:Enable() end
							end)
						end
					end
					task.wait(0.2)
				end
				-- script was restarted: restore the original subscriptions
				for _, c in ipairs(original) do pcall(function() c:Enable() end) end
			end)
		end)
		if ok then method = "getconnections" end
	end

	if method then
		env.__NoEggAnimInstalled = method
		NoAnim.Installed = true
		NoAnim.Method = method
	end
end

function EggTools.SetNoAnimation(value)
	_G.NoEggAnimation = value and true or false
end

function EggTools.IsNoAnimationReady()
	return NoAnim.Installed, NoAnim.Method
end

task.spawn(installNoAnim)

task.spawn(function()
	while _G.EggToolsGen == myGen do
		pcall(function()
			scanEggs()
			getLib()
			rebuildNames()
		end)
		task.wait(CONFIG.RescanInterval)
	end
end)

task.spawn(getLib)
