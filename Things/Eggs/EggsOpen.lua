--------------------------------------------------------------------------------da
-- CONFIG
--------------------------------------------------------------------------------
local CONFIG = {
	TeleportDistance = 10, -- if teleport is on and you are farther than this from the egg, teleport to it
	MaxFailures      = 5,  -- every N failures in a row -> a notification is shown (auto-open NEVER stops by itself)
	FailDelay        = 0,  -- pause after a failed purchase
	SpamPerFrame     = 4,    -- plain auto-open (no AFK+TP): purchase calls fired per frame. There are NO delays in this mode
	SpamMaxInflight  = 64,   -- plain auto-open: safety cap of calls waiting for a server reply (only stops runaway thread growth)
	PipeCdWindow     = 2,    -- plain auto-open: a refusal within this many sec after a success = server cooldown, not an error (not counted)
	NotifyEvery      = 5,    -- plain auto-open: min seconds between error notifications
	LegitRange       = 30,  -- Legit Open: buys only while you are this close to the egg (studs)
	LegitDelay       = 1,   -- Legit Open: seconds between two purchase requests (GUI slider)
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

-- ===== SAFE TELEPORT: HIDING UNDER THE MAP + NOCLIP =====
-- On by default (_G.SafeTeleport; the Safe Teleport toggle in the GUI switches it).
-- Every script teleport (via SafeTP.dest) puts the player SafeTP.DEPTH studs BELOW the target,
-- so other players on the server cannot see him. Underground:
--   * noclip is enabled (CanCollide of all character parts = false, every frame, in Stepped + Heartbeat);
--   * an invisible closed box is built around the point and the position is clamped inside it every frame
--     (the character neither falls further nor leaves the box).
-- If the player is carried far from the box by someone else's teleport (respawn, world change), noclip is released automatically.
-- Eggs do not open / the server ignores actions at this depth -> lower DEPTH (e.g. 8).
local SafeTP = {
	DEPTH = 15, SIZE = 16, HEIGHT = 12, THICK = 4, MAXBOXES = 8,
	ORDER = {}, PARTS = {}, INFO = setmetatable({}, { __mode = "k" }), N = 0,
	NAME = "SafeTPBox_Eggs", CURRENT = nil,
	SAVED = setmetatable({}, { __mode = "k" }),
}
if _G.SafeTeleport == nil then _G.SafeTeleport = true end
do
	for _, o in ipairs(workspace:GetChildren()) do
		if o.Name == SafeTP.NAME or o.Name == "SafeTPPlatform_Eggs" then pcall(function() o:Destroy() end) end
	end
end

function SafeTP.on()
	return _G.SafeTeleport == true
end

-- distance from the HumanoidRootPart center to the lowest point of the character (feet)
local function safeFootOffset()
	local lp = game:GetService("Players").LocalPlayer
	local char = lp and lp.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local off = 3
	if hum and root then
		off = hum.HipHeight + root.Size.Y / 2
		local ok, bbCF, bbSize = pcall(function() return char:GetBoundingBox() end)
		if ok and bbCF and bbSize then
			local bottom = bbCF.Position.Y - bbSize.Y / 2
			local viaBox = root.Position.Y - bottom
			if viaBox > off and viaBox < 12 then off = viaBox end
		end
	end
	return off
end

-- releases noclip (restores CanCollide of character parts) and lets the player out of the box
function SafeTP.release()
	SafeTP.CURRENT = nil
	for d, was in pairs(SafeTP.SAVED) do
		if d.Parent then pcall(function() d.CanCollide = was end) end
		SafeTP.SAVED[d] = nil
	end
end

-- removes all boxes (when Safe Teleport is turned off)
function SafeTP.clear()
	SafeTP.release()
	for k, f in pairs(SafeTP.PARTS) do
		SafeTP.PARTS[k] = nil
		pcall(function() f:Destroy() end)
	end
	table.clear(SafeTP.ORDER)
end

-- box around pos (pos = where the HumanoidRootPart center will be). Makes it the current one.
function SafeTP.box(pos)
	local foot = safeFootOffset()
	local S, H, T = SafeTP.SIZE, SafeTP.HEIGHT, SafeTP.THICK
	local floorTop = pos.Y - foot - 0.2

	for _, f in pairs(SafeTP.PARTS) do
		local i = SafeTP.INFO[f]
		if f.Parent and i
			and math.abs(pos.X - i.cx) <= S / 2 - 2 and math.abs(pos.Z - i.cz) <= S / 2 - 2
			and math.abs(floorTop - i.floorTop) <= 0.75 then
			SafeTP.CURRENT = f
			return f
		end
	end

	local cx, cz = pos.X, pos.Z
	local function mk(name, size, center, parent)
		local p = Instance.new("Part")
		p.Name = name
		p.Anchored = true
		p.CanCollide = true
		p.CanTouch = false
		p.CanQuery = false
		p.CastShadow = false
		p.Transparency = 1
		p.Size = size
		p.CFrame = CFrame.new(center)
		p.Parent = parent or workspace
		return p
	end
	local W = S + 2 * T
	local midY = floorTop + H / 2
	local floor = mk(SafeTP.NAME, Vector3.new(W, T, W), Vector3.new(cx, floorTop - T / 2, cz))
	mk("Ceiling", Vector3.new(W, T, W), Vector3.new(cx, floorTop + H + T / 2, cz), floor)
	mk("WallPX", Vector3.new(T, H, W), Vector3.new(cx + S / 2 + T / 2, midY, cz), floor)
	mk("WallNX", Vector3.new(T, H, W), Vector3.new(cx - S / 2 - T / 2, midY, cz), floor)
	mk("WallPZ", Vector3.new(W, H, T), Vector3.new(cx, midY, cz + S / 2 + T / 2), floor)
	mk("WallNZ", Vector3.new(W, H, T), Vector3.new(cx, midY, cz - S / 2 - T / 2), floor)

	SafeTP.N += 1
	SafeTP.PARTS[SafeTP.N] = floor
	SafeTP.INFO[floor] = { cx = cx, cz = cz, floorTop = floorTop, foot = foot }
	table.insert(SafeTP.ORDER, SafeTP.N)
	SafeTP.CURRENT = floor

	local i = 1
	while #SafeTP.ORDER > SafeTP.MAXBOXES and i <= #SafeTP.ORDER do
		local k = SafeTP.ORDER[i]
		local op = SafeTP.PARTS[k]
		if op ~= SafeTP.CURRENT then
			table.remove(SafeTP.ORDER, i)
			SafeTP.PARTS[k] = nil
			if op then pcall(function() op:Destroy() end) end
		else
			i += 1
		end
	end
	return floor
end

-- cf (real target) -> cf DEPTH studs lower; a box is built around it and noclip is enabled.
-- If Safe Teleport is off, returns cf unchanged and removes the boxes.
function SafeTP.dest(cf)
	if not SafeTP.on() then
		if next(SafeTP.PARTS) then SafeTP.clear() end
		return cf
	end
	local low = cf + Vector3.new(0, -SafeTP.DEPTH, 0)
	SafeTP.box(low.Position)
	return low
end

-- whether the point is inside any of our boxes
function SafeTP.standing(pos)
	for _, f in pairs(SafeTP.PARTS) do
		local i = SafeTP.INFO[f]
		if f.Parent and i then
			local h = SafeTP.SIZE / 2
			if math.abs(pos.X - i.cx) <= h and math.abs(pos.Z - i.cz) <= h
				and pos.Y >= i.floorTop and pos.Y <= i.floorTop + SafeTP.HEIGHT then
				return true
			end
		end
	end
	return false
end

-- "real" position above ground (for distances to eggs, coins etc.): if hidden, raise by DEPTH
function SafeTP.real(pos)
	if SafeTP.on() and SafeTP.standing(pos) then
		return pos + Vector3.new(0, SafeTP.DEPTH, 0)
	end
	return pos
end

-- hide the player right where he stands now (after a teleport done by the game itself)
function SafeTP.sinkHere()
	if not SafeTP.on() then return end
	local ch = game:GetService("Players").LocalPlayer.Character
	local root = ch and ch:FindFirstChild("HumanoidRootPart")
	if not root or SafeTP.standing(root.Position) then return end
	root.CFrame = SafeTP.dest(root.CFrame)
	pcall(function()
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end)
end

-- noclip and box-holding loops. On script re-run the old connections are disconnected.
do
	local gk = "__SafeTPConns_" .. SafeTP.NAME
	if type(_G[gk]) == "table" then
		for _, c in ipairs(_G[gk]) do pcall(function() c:Disconnect() end) end
	end
	local RunService = game:GetService("RunService")
	local LP = game:GetService("Players").LocalPlayer

	-- noclip: called both before physics (Stepped) and after it (Heartbeat), so the game/Humanoid cannot restore collision in time
	local function noclip()
		local f = SafeTP.CURRENT
		if not f then return end
		if not f.Parent or not SafeTP.on() then
			SafeTP.release()
			return
		end
		local ch = LP.Character
		if not ch then return end
		for _, d in ipairs(ch:GetDescendants()) do
			if d:IsA("BasePart") then
				if SafeTP.SAVED[d] == nil then SafeTP.SAVED[d] = d.CanCollide end
				if d.CanCollide then d.CanCollide = false end
			end
		end
	end
	local c1 = RunService.Stepped:Connect(noclip)

	-- holding: the player is always inside the box and never falls below the floor
	local c2 = RunService.Heartbeat:Connect(function()
		noclip()
		local f = SafeTP.CURRENT
		if not f then return end
		local i = SafeTP.INFO[f]
		local ch = LP.Character
		local root = ch and ch:FindFirstChild("HumanoidRootPart")
		if not (i and f.Parent and root) then return end
		local p = root.Position
		local half = SafeTP.SIZE / 2
		local dx, dz = p.X - i.cx, p.Z - i.cz
		local ceilY = i.floorTop + SafeTP.HEIGHT
		-- far outside the box = carried away by someone else's teleport (respawn, world change): release
		if math.abs(dx) > half + 8 or math.abs(dz) > half + 8 or p.Y < i.floorTop - 8 or p.Y > ceilY + 8 then
			SafeTP.release()
			return
		end
		local lim = half - 1.5
		local nx = math.clamp(dx, -lim, lim)
		local nz = math.clamp(dz, -lim, lim)
		local ny = p.Y
		local v = root.AssemblyLinearVelocity
		local vx, vy, vz = v.X, v.Y, v.Z
		local changed = false
		if nx ~= dx then vx = 0; changed = true end
		if nz ~= dz then vz = 0; changed = true end
		if p.Y < i.floorTop + i.foot - 0.4 then
			ny = i.floorTop + i.foot + 0.1
			vy = math.max(vy, 0); changed = true
		elseif p.Y > ceilY - 3 then
			ny = ceilY - 3
			vy = math.min(vy, 0); changed = true
		end
		if changed then
			root.CFrame = CFrame.new(i.cx + nx, ny, i.cz + nz) * root.CFrame.Rotation
			root.AssemblyLinearVelocity = Vector3.new(vx, vy, vz)
		end
	end)
	_G[gk] = { c1, c2 }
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
	local origin = rootPart and SafeTP.real(rootPart.Position)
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

-- eggs of ALL worlds from the game's Directory (the map only holds the current world's eggs)
local function directoryEggs()
	local lib = getLib()
	local dir = lib and lib.Directory
	if not (dir and type(dir.Eggs) == "table" and type(dir.Areas) == "table") then return nil end
	local info = {}
	for id, def in pairs(dir.Eggs) do
		if type(def) == "table" and def.hatchable ~= false then
			-- event eggs may have no area: keep them, sorted to the end of the list
			local area = def.area and dir.Areas[def.area]
			local world = type(area) == "table" and area.world
			info[id] = { world = world and tostring(world) or "~", cost = tonumber(def.cost) or math.huge }
		end
	end
	return next(info) and info or nil
end

local lastListScan = 0
function EggTools.GetEggNames()
	-- rescan the map from time to time: the world may have changed since the last scan
	if os.clock() - lastListScan > 15 then
		lastListScan = os.clock()
		task.spawn(scanEggs)
	end
	local names = {}
	local info = directoryEggs()
	if info then
		-- eggs standing on the current map are always listed, whatever the Directory says about them
		for id, list in pairs(eggCache) do
			if not info[id] then
				for _, inst in ipairs(list) do
					if inst.Parent then
						info[id] = { world = "~", cost = readPrice(inst) or math.huge }
						break
					end
				end
			end
		end
		for id in pairs(info) do names[#names + 1] = id end
		-- by world, then by price; a Golden egg goes right after its regular version
		local function key(id)
			local golden = id:sub(1, #GOLDEN_PREFIX) == GOLDEN_PREFIX
			local base = golden and id:sub(#GOLDEN_PREFIX + 1) or id
			if golden and not info[base] then base, golden = id, false end
			return info[base].world, info[base].cost, base, golden
		end
		table.sort(names, function(a, b)
			local wa, ca, na, ga = key(a)
			local wb, cb, nb, gb = key(b)
			if wa ~= wb then return wa < wb end
			if ca ~= cb then return ca < cb end
			if na ~= nb then return na < nb end
			return (not ga) and gb
		end)
		return names
	end

	-- game Directory not available: only the eggs found on the map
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

-- one-time teleport next to the egg (GUI button "Teleport to egg"); follows Safe Teleport like the other teleports
function EggTools.TeleportToEgg(eggId)
	if type(eggId) ~= "string" or eggId == "" then
		return false, "Egg not selected"
	end
	-- Legit Teleport: go to the egg's world first and walk to the egg
	if _G.GingerMode and _G.GingerMode() == "legit" then
		return EggTools.GoToEgg(eggId)
	end
	local _, center = nearestEgg(eggId)
	if not center then
		scanEggs()
		_, center = nearestEgg(eggId)
	end
	if not center then
		return false, "Egg not found on this map"
	end
	local root = getRoot()
	if not root then
		return false, "No character"
	end
	root.CFrame = SafeTP.dest(CFrame.new(center.Position + CONFIG.AfkEggOffset))
	pcall(function()
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end)
	return true
end

local AutoOpen = {
	Enabled = false,
	Egg = nil,
	Amount = 1,
	Delay = 0.3,      -- AFK+TP ONLY: pause after each successful cycle. Plain auto-open ignores it (no delays)
	Teleport = false,
	WaitAnimation = false,
	Legit = false,    -- Legit Open: one purchase at a time, the next one only after the reply and the animation
	Afk = false,      -- AFK+TP: stand at Home, hop to the egg only for the purchase
	Home = nil,       -- CFrame of the spot to return to
	Origin = nil,     -- where you stood when auto-open was started (real spot, above the box); you are returned here on Stop
	Busy = 0,         -- how many auto-open loop threads are running right now (Stop waits for them to exit)
	Opened = 0,
	Token = nil,
}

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

-- ===== WORLD AND AutoRankRewards TRIPS =====
-- Teleport only in the world where it was enabled, and do not interfere with auto rank while it is on a trip.
local function curWorld()
	local lib = getLib()
	local ok, w = pcall(function() return lib.WorldCmds.Get() end)
	return ok and w or nil
end

local function tripBusy()
	local rank = env.__AutoRankRewards
	return rank ~= nil and rank.busy == true
end

local function rightWorld()
	if Lib and Lib.Variables and Lib.Variables.Teleporting then return false end
	return AutoOpen.World == nil or curWorld() == AutoOpen.World
end

local function blocked()
	return tripBusy() or not rightWorld()
end

-- Area of an egg. Event eggs have area = "" in the Directory, so it is taken from the egg currency.
local EVENT_EGG_AREAS = { ["Gingerbread"] = "Christmas", ["Halloween Candy"] = "Halloween" }
function EggTools.AreaOf(def)
	if type(def) ~= "table" then return nil end
	if type(def.area) == "string" and def.area ~= "" then return def.area end
	if def.hatchable and not def.disabled then return EVENT_EGG_AREAS[def.currency] end
	return nil
end

-- Legit travel to any egg: game teleporter (or the cannon) to the egg's world, then walk. Uses AutoFarm.lua.
function EggTools.GoToEgg(eggId, alive)
	alive = alive or function() return true end
	local lib = getLib()
	local dir = lib and lib.Directory
	local def = dir and dir.Eggs[eggId]
	local areaName = EggTools.AreaOf(def)
	local area = areaName and dir.Areas[areaName]
	local af = _G.PetTools and _G.PetTools.AutoFarm
	if not (af and af.TravelToArea) then return false, "AutoFarm.lua is not loaded or outdated" end

	local t0 = os.clock()
	while _G.RankTripBusy and alive() and os.clock() - t0 < 60 do task.wait(0.3) end
	if _G.RankTripBusy or not alive() then return false, "busy with another trip" end
	_G.RankTripBusy = true

	local okRun, ok, why = pcall(function()
		af.NewCommand()
		scanEggs()
		local _, center, dist = nearestEgg(eggId)
		if not center or dist > 60 or (area and curWorld() ~= area.world) then
			if not area then return false, "the game has no location for this egg" end
			local moved, reason = af.TravelToArea(areaName, alive)
			if not moved then return false, "teleport: " .. tostring(reason) end
			local w0 = os.clock()
			repeat
				task.wait(0.5)
				scanEggs()
				_, center = nearestEgg(eggId)
			until center or not alive() or os.clock() - w0 > 12
		end
		if not (center and alive()) then return false, "egg not found in its world" end
		local root = getRoot()
		if not root then return false, "no character" end
		local away = (root.Position - center.Position) * Vector3.new(1, 0, 1)
		away = away.Magnitude > 0.1 and away.Unit or Vector3.new(0, 0, 1)
		local stand = center.Position + away * 6 - Vector3.new(0, 1, 0)
		if not af.LegitWalk(stand, 3, 120, alive) then return false, "could not walk to the egg" end
		return true
	end)

	_G.RankTripBusy = false
	if not okRun then return false, tostring(ok) end
	return ok, why
end

-- Remember the current position as the AFK spot
local function currentRealCF()
	local r = getRoot()
	if not r then return nil end
	local cf = r.CFrame
	if SafeTP.on() and SafeTP.standing(r.Position) then
		cf = cf + Vector3.new(0, SafeTP.DEPTH, 0) -- already below: take the point above the box
	end
	return cf
end

function EggTools.SetHome()
	local cf = currentRealCF()
	if cf then
		AutoOpen.Home = cf
		AutoOpen.World = curWorld()
		return true
	end
	return false
end

-- Turn AFK+TP on/off. Turning it ON remembers where you are standing right now.
function EggTools.SetAfk(value)
	value = value and true or false
	AutoOpen.Afk = value
	if value and not AutoOpen.HomeFixed then
		if not EggTools.SetHome() then AutoOpen.Home = nil end
	end
	return value
end

-- Fixed Home (set by the GUI: the spot above the farm location). While AutoOpen.HomeFixed is true, Start and SetAfk keep it
-- instead of taking the current position. SetHomeCF(nil) releases it.
function EggTools.SetHomeCF(cf)
	AutoOpen.Home = cf
	AutoOpen.World = curWorld()
	AutoOpen.HomeFixed = cf ~= nil
	return cf ~= nil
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

local function isMoneyRefusal(msg, eggId, amount)
	local text = tostring(msg or ""):lower()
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
	if r and home and rightWorld() then
		r.CFrame = SafeTP.dest(home)
		pcall(function()
			r.AssemblyLinearVelocity = Vector3.zero
			r.AssemblyAngularVelocity = Vector3.zero
		end)
	end
end

local function toEgg(center)
	local r = getRoot()
	if not r then return false end
	r.CFrame = SafeTP.dest(CFrame.new(center.Position + CONFIG.AfkEggOffset))
	pcall(function()
		r.AssemblyLinearVelocity = Vector3.zero
		r.AssemblyAngularVelocity = Vector3.zero
	end)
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

	-- auto rank may have started or the world changed while waiting
	if blocked() then return false, "paused", true end

	local egg, center = nearestEgg(eggId)
	if not (egg and center) then
		scanEggs() -- the list is outdated after a world change: refresh right away, not once per 15 seconds
		egg, center = nearestEgg(eggId)
	end
	if not (egg and center) then
		task.wait(0.3)
		return false, "Egg not found on the map"
	end

	-- 3) hop to the egg and buy.
	--    "too fast" (cooldown) -> DON'T go Home, keep spamming the purchase right here until it goes through.
	--    "not enough money"    -> go Home and wait for money (handled by the caller).
	local ping = 0
	pcall(function() ping = LocalPlayer:GetNetworkPing() end)
	local cycleStart = os.clock()
	env.__EggInCycle = true -- auto rank waits until we are back at Home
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
		if not alive() or blocked() then break end
		if isMoneyRefusal(msg, eggId, amount) then
			moneyRefused = true
			break
		end
		lastIsCd = cdOnRefuse(cd, callTime)
		if os.clock() >= deadline then break end
		local r = getRoot()
		if r and (SafeTP.real(r.Position) - center.Position).Magnitude > 12 then
			toEgg(center) -- got pushed away / rubber-banded
		end
		task.wait(CONFIG.AfkRetryWait)
		if blocked() then break end
	end

	if ok and Captured.method == "FireServer" then
		-- FireServer returns instantly: give the packet time to reach the server before we leave
		task.wait(ping * 0.5 + 0.05)
	end

	-- 4) opened or no money (or gave up) -> go back to the spot
	goHome()
	env.__EggInCycle = false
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
	if afk and not tripBusy() then goHome() end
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

-- Legit Open: one purchase request, then a fixed pause (CONFIG.LegitDelay). No teleports, you have to stand at the egg.
local function legitOpenOnce(id, token, state)
	local function alive() return AutoOpen.Enabled and AutoOpen.Token == token and AutoOpen.Legit end
	if tripBusy() or (Lib and Lib.Variables and Lib.Variables.Teleporting) then task.wait(0.5) return end

	local _, center, dist = nearestEgg(id)
	if not center and os.clock() - state.scanned > 5 then
		state.scanned = os.clock()
		scanEggs()
		_, center, dist = nearestEgg(id)
	end
	AutoOpen.FarFromEgg = not (center and dist and dist <= CONFIG.LegitRange)
	if AutoOpen.FarFromEgg then task.wait(0.3) return end

	local amount = tonumber(AutoOpen.Amount) or 1
	if affordable(id, amount) == false then
		waitForMoney(id, amount, token, false)
		return
	end

	local sentAt = os.clock()
	local okCall, ok, msg = pcall(EggTools.OpenOnce, id, amount)
	if not okCall then ok, msg = false, tostring(ok) end
	if not alive() then return end

	if ok then
		state.fails = 0
		AutoOpen.Opened = AutoOpen.Opened + amount
	elseif isMoneyRefusal(msg, id, amount) then
		waitForMoney(id, amount, token, false)
		return
	else
		state.fails = state.fails + 1
		if state.fails % 10 == 0 then notify("Legit Open: server refuses (still retrying): " .. tostring(msg)) end
	end

	while alive() and os.clock() - sentAt < CONFIG.LegitDelay do
		task.wait(0.05)
	end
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
	if AutoOpen.Afk and not AutoOpen.HomeFixed then EggTools.SetHome() end -- return to where you stand NOW (unless Home was fixed by SetHomeCF)
	AutoOpen.Origin = currentRealCF()
	AutoOpen.World = curWorld()
	AutoOpen.Paused = false
	AutoOpen.FarFromEgg = false

	task.spawn(function()
		AutoOpen.Busy += 1
		if not EggTools.IsLearned() then
			pcall(EggTools.AutoLearn, AutoOpen.Egg)
		end
		local fails = 0
		local pipe = { inflight = 0, lastOk = -1e9, lastNotify = -1e9, money = false }
		local legitState = { fails = 0, scanned = 0 }
		local function alive() return AutoOpen.Enabled and AutoOpen.Token == token end

		-- Legit Teleport: the egg may be in another world, travel there before opening
		if _G.GingerMode and _G.GingerMode() == "legit" then
			local moved, why = EggTools.GoToEgg(AutoOpen.Egg, alive)
			if not alive() then
				AutoOpen.Busy -= 1
				return
			end
			if moved then
				-- Home and the return point must belong to the new world
				if AutoOpen.Afk and not AutoOpen.HomeFixed then EggTools.SetHome() end
				AutoOpen.Origin = currentRealCF()
				AutoOpen.World = curWorld()
			else
				notify("Egg: " .. tostring(why))
			end
		end

		-- One iteration of the loop. It is run under pcall below, so ANY error
		-- inside it can't kill the auto-open thread.
		local function step()
			local id = AutoOpen.Egg
			env.__EggInCycle = false

			-- AutoFarm.lua (legit egg trip) pauses plain auto-open while the player is away from the egg; the toggle stays on
			if _G.EggPlainPause and not AutoOpen.Afk then
				task.wait(0.1)
				return
			end

			if AutoOpen.Legit and not AutoOpen.Afk then
				legitOpenOnce(id, token, legitState)
				return
			end

			if AutoOpen.Afk or AutoOpen.Teleport then
				if blocked() then
					AutoOpen.Paused = true
					task.wait(0.5)
					return
				end
				if AutoOpen.Paused then
					task.wait(1.5) -- let the world load and find the eggs again
					if blocked() then return end
					scanEggs()
					AutoOpen.Paused = false
				end
			end

			if AutoOpen.Teleport and not AutoOpen.Afk then
				local egg, center, dist = nearestEgg(id)
				local tpDist = CONFIG.TeleportDistance
				if egg and center and dist and dist > tpDist then
					local rootPart = getRoot()
					if rootPart then
						rootPart.CFrame = SafeTP.dest(CFrame.new(center.Position + Vector3.new(0, 3, 6)))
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

			if not AutoOpen.Afk then
				-- Plain auto-open: no delays. Purchase calls are fired back to back (CONFIG.SpamPerFrame per frame);
				-- the only yield is one frame per batch, otherwise the client would freeze.
				if pipe.money then
					pipe.money = false
					fails = 0
					waitForMoney(id, AutoOpen.Amount, token, false)
					return
				end
				local sent = 0
				while sent < CONFIG.SpamPerFrame and pipe.inflight < CONFIG.SpamMaxInflight and alive() do
					sent += 1
					pipe.inflight += 1
					local amountSent = AutoOpen.Amount
					task.spawn(function()
						local okCall, a, b = pcall(EggTools.OpenOnce, id, amountSent)
						local ok, msg
						if okCall then ok, msg = a, b else ok, msg = false, tostring(a) end
						pipe.inflight -= 1
						if not alive() then return end
						local t = os.clock()
						if ok then
							pipe.lastOk = t
							fails = 0
							AutoOpen.Opened = AutoOpen.Opened + (tonumber(amountSent) or 1)
						elseif t - pipe.lastOk < CONFIG.PipeCdWindow then
							-- server cooldown right after a success: expected when spamming, not an error
						elseif isMoneyRefusal(msg, id, amountSent) then
							pipe.money = true
						else
							fails = fails + 1
							if fails % CONFIG.MaxFailures == 0 and t - pipe.lastNotify >= CONFIG.NotifyEvery then
								pipe.lastNotify = t
								notify("Error (still retrying): " .. tostring(msg))
							end
						end
					end)
				end
				RunService.Heartbeat:Wait()
				return
			end

			local amountNow = AutoOpen.Amount
			local ok, msg, isCd, isMoney = afkOpenOnce(id, amountNow, token)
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
				-- Failure: NEVER stop auto-open. Just count it, notify once in a while and retry.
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
				-- unexpected script error: wait and keep going
				task.wait(CONFIG.FailDelay)
			end
		end
		env.__EggInCycle = false
		AutoOpen.Busy -= 1
	end)
end

function AutoOpen.Stop()
	local wasEnabled = AutoOpen.Enabled
	AutoOpen.Enabled = false
	if not wasEnabled then return end

	-- Safe Teleport: at stop time we sit under the map in the box -> lift back.
	-- AFK+TP: to Home (where we stood when enabled), otherwise to where we stood at start.
	local target = (AutoOpen.Afk and AutoOpen.Home) or AutoOpen.Origin
	if not target then return end
	task.spawn(function()
		-- wait until the loop really ends (otherwise it could visit the egg / Home once more and hide us again)
		local t = os.clock()
		while AutoOpen.Busy > 0 and os.clock() - t < 5 do
			task.wait(0.05)
		end
		if AutoOpen.Enabled then return end -- re-enabled in the meantime
		if _G.GingerBusy and SafeTP.on() then return end -- the chest trip moves the player itself: do not lift him up
		local r = getRoot()
		if not r or not rightWorld() or not SafeTP.standing(r.Position) then return end -- not under the map - touch nothing
		SafeTP.release() -- release noclip and leave the box
		r.CFrame = target
		pcall(function()
			r.AssemblyLinearVelocity = Vector3.zero
			r.AssemblyAngularVelocity = Vector3.zero
		end)
	end)
end

EggTools.AutoOpen = AutoOpen
EggTools.HasLegit = true
EggTools.Config = CONFIG
EggTools.SafeTP = SafeTP -- used by AutoRankRewards.lua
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

--------------------------------------------------------------------------------
-- 5. PET WEBHOOK
-- Config lives in _G.PetWebhookCfg (written by the GUI): Enabled, Url, Rarities (list), OnlyHatched.
-- New pets are detected by new uids in Save.Pets. "Hatched" = an egg signal happened around the moment the pet appeared.
--------------------------------------------------------------------------------
do
	local HttpService = game:GetService("HttpService")

	local Cfg = _G.PetWebhookCfg
	if type(Cfg) ~= "table" then
		Cfg = { Enabled = false, Url = "", Rarities = {}, OnlyHatched = true }
		_G.PetWebhookCfg = Cfg
	end

	local RARITY_ORDER = { "Basic", "Rare", "Epic", "Legendary", "Mythical", "Secret", "Exclusive", "Event" }
	local RARITY_COLOR = {
		Basic = 0x9E9E9E, Rare = 0x2ECC71, Epic = 0xF1C40F, Legendary = 0xFF69B4,
		Mythical = 0xFF8C00, Secret = 0x010101, Exclusive = 0x9B59B6, Event = 0x00BCD4,
		Huge = 0x9B59B6, Titanic = 0x7B1FA2,
	}
	local DEFAULT_COLOR = 0x95A5A6

	local Webhook = { Cfg = Cfg }

	function Webhook.GetRarities()
		local seen, list = {}, {}
		local dir = Lib and Lib.Directory and Lib.Directory.Pets
		if type(dir) == "table" then
			for _, d in pairs(dir) do
				if type(d) == "table" and type(d.rarity) == "string" then seen[d.rarity] = true end
			end
		end
		for _, r in ipairs(RARITY_ORDER) do
			if seen[r] then
				list[#list + 1] = r
				seen[r] = nil
			end
		end
		local rest = {}
		for r in pairs(seen) do rest[#rest + 1] = r end
		table.sort(rest)
		for _, r in ipairs(rest) do list[#list + 1] = r end
		list[#list + 1] = "Huge"
		list[#list + 1] = "Titanic"
		return list
	end

	local function normalizeUrl(url)
		url = tostring(url or ""):gsub("^%s+", ""):gsub("%s+$", "")
		if url == "" then return "" end
		if url:match("^%d+/[%w_%-]+$") then
			url = "https://discord.com/api/webhooks/" .. url
		end
		if not url:match("^https?://") then url = "https://" .. url end
		if not url:find("/api/webhooks/", 1, true) then return "" end
		return url
	end

	local function proxyUrl(url)
		local rest = url:match("webhooks/(.+)")
		return rest and ("https://webhook.lewisakura.moe/api/webhooks/" .. rest) or nil
	end

	local function httpRequest()
		return (syn and syn.request) or (http and http.request) or http_request or request
	end

	local function post(url, body)
		local req = httpRequest()
		if not req then return false, 0 end
		local ok, res = pcall(req, {
			Url = url,
			Method = "POST",
			Headers = { ["Content-Type"] = "application/json" },
			Body = body,
		})
		if not ok or type(res) ~= "table" then return false, 0 end
		local code = tonumber(res.StatusCode) or 0
		return code >= 200 and code < 300, code
	end

	-- direct first, then the proxy (some executors block discord.com)
	local function deliver(url, payload)
		local body = HttpService:JSONEncode(payload)
		for attempt = 1, 3 do
			local ok, code = post(url, body)
			if ok then return true end
			if code == 429 then
				task.wait(3)
			else
				local alt = proxyUrl(url)
				if alt and url:find("discord", 1, true) then
					local ok2 = post(alt, body)
					if ok2 then return true end
				end
				return false
			end
		end
		return false
	end

	local thumbCache = {}
	local function thumbUrl(asset)
		local id = tostring(asset or ""):match("%d+")
		if not id then return nil end
		if thumbCache[id] then return thumbCache[id] end
		local ok, body = pcall(function()
			return game:HttpGet("https://thumbnails.roblox.com/v1/assets?assetIds=" .. id .. "&size=420x420&format=Png")
		end)
		if ok and body then
			local ok2, data = pcall(function() return HttpService:JSONDecode(body) end)
			local row = ok2 and data and data.data and data.data[1]
			if row and row.imageUrl then
				thumbCache[id] = row.imageUrl
				return row.imageUrl
			end
		end
		return nil
	end

	local function petKind(p)
		if p.dm then return "Dark Matter" end
		if p.r then return "Rainbow" end
		if p.g then return "Golden" end
		return "Normal"
	end

	local function buildPayload(p, dir)
		local name = dir and dir.name or tostring(p.id)
		local rarity = dir and dir.rarity or "Unknown"
		local kind = petKind(p)

		local tag = rarity
		if dir and dir.titanic then tag = "Titanic" elseif dir and dir.huge then tag = "Huge" end

		local prefix = ""
		if p.sh then prefix = "Shiny " end
		if kind ~= "Normal" then prefix = prefix .. kind .. " " end

		local asset
		if dir then
			if p.dm then asset = dir.darkMatterThumbnail
			elseif p.r then asset = dir.rainbowThumbnail
			elseif p.g then asset = dir.goldenThumbnail end
			asset = asset or dir.thumbnail
		end

		local typeText = kind
		if p.sh then typeText = typeText .. " \226\156\168 Shiny" end

		local lines = {
			"**Pet**  \226\128\186  `" .. name .. "`",
			"**Rarity**  \226\128\186  `" .. rarity .. "`",
		}
		if tag ~= rarity then
			lines[#lines + 1] = "**Class**  \226\128\186  `" .. tag .. "`"
		end
		lines[#lines + 1] = "**Type**  \226\128\186  `" .. typeText .. "`"

		local embed = {
			title = "New " .. prefix .. name .. " Hatched!",
			description = table.concat(lines, "\n"),
			color = RARITY_COLOR[tag] or RARITY_COLOR[rarity] or DEFAULT_COLOR,
			fields = {
				{ name = "Account", value = "||" .. LocalPlayer.Name .. "||", inline = false },
			},
			footer = { text = tag .. " drop" },
			timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
		}
		local img = thumbUrl(asset)
		if img then embed.thumbnail = { url = img } end
		return {
			content = "@everyone",
			allowed_mentions = { parse = { "everyone" } },
			embeds = { embed },
		}
	end

	local function wanted(dir)
		if not dir then return false end
		local sel = Cfg.Rarities
		if type(sel) ~= "table" then return false end
		local set = {}
		for _, v in pairs(sel) do
			if type(v) == "string" then set[v] = true end
		end
		if dir.titanic and set.Titanic then return true end
		if dir.huge and set.Huge then return true end
		return set[dir.rarity] == true
	end

	local queue = {}
	local function push(payload)
		queue[#queue + 1] = payload
	end

	-- Test: sends a random real pet from the game's directory. Trigger: _G.PetWebhookTest = true
	-- (or call _G.EggTools.Webhook.Test()). Ignores the toggle and the rarity filter.
	function Webhook.Test()
		local url = normalizeUrl(Cfg.Url)
		if url == "" then return false, "Webhook URL is empty or invalid" end
		local dir = Lib and Lib.Directory and Lib.Directory.Pets
		if type(dir) ~= "table" then return false, "Pet directory not loaded" end
		local ids = {}
		for id, d in pairs(dir) do
			if type(d) == "table" and d.name and d.thumbnail then ids[#ids + 1] = id end
		end
		if #ids == 0 then return false, "No pets found in the directory" end
		local id = ids[math.random(#ids)]
		local d = dir[id]
		local pet = { id = id, sh = math.random() < 0.3 }
		local roll = math.random(4)
		if roll == 2 then pet.g = true elseif roll == 3 then pet.r = true elseif roll == 4 then pet.dm = true end
		local ok = deliver(url, buildPayload(pet, d))
		return ok, ok and ("Sent: " .. tostring(d.name)) or "Delivery failed"
	end

	-- sender: one message per second at most (Discord rate limit)
	task.spawn(function()
		while _G.EggToolsGen == myGen do
			if _G.PetWebhookTest then
				_G.PetWebhookTest = false
				task.spawn(function()
					local ok, msg = Webhook.Test()
					notify("Webhook test: " .. tostring(msg))
				end)
			end
			local item = table.remove(queue, 1)
			if item then
				local url = normalizeUrl(Cfg.Url)
				if url ~= "" then pcall(deliver, url, item) end
				task.wait(1)
			else
				task.wait(0.3)
			end
		end
	end)

	-- watcher: new uids in Save.Pets
	task.spawn(function()
		local known, pending = {}, {}
		local inited = false
		local t0 = os.clock()
		local lastEggAt = -1e9
		local lastSum = startCount + doneCount

		while _G.EggToolsGen == myGen do
			pcall(function()
				local lib = getLib()
				local save = lib and lib.Save and lib.Save.Get()
				local pets = save and save.Pets
				if type(pets) ~= "table" then return end

				local sum = startCount + doneCount
				if sum ~= lastSum or isOpening() then
					lastSum = sum
					lastEggAt = os.clock()
				end

				if not inited then
					if #pets == 0 and os.clock() - t0 < 20 then return end
					for _, p in ipairs(pets) do
						if p.uid then known[p.uid] = true end
					end
					inited = true
					return
				end

				local now = os.clock()
				for _, p in ipairs(pets) do
					local uid = p.uid
					if uid and not known[uid] then
						known[uid] = true
						pending[#pending + 1] = { pet = p, at = now, eggAt = lastEggAt }
					end
				end

				local i = 1
				while i <= #pending do
					local item = pending[i]
					if now - item.at >= 1.5 then
						table.remove(pending, i)
						local hatched = (not Cfg.OnlyHatched) or (not signalsHooked)
							or math.max(item.eggAt, lastEggAt) >= item.at - 4
						local dir = lib.Directory and lib.Directory.Pets and lib.Directory.Pets[item.pet.id]
						if Cfg.Enabled and hatched and wanted(dir) and normalizeUrl(Cfg.Url) ~= "" then
							local p, d = item.pet, dir
							task.spawn(function()
								local ok, payload = pcall(buildPayload, p, d)
								if ok then push(payload) end
							end)
						end
					else
						i += 1
					end
				end
			end)
			task.wait(0.25)
		end
	end)

	EggTools.Webhook = Webhook
end

--------------------------------------------------------------------------------
-- UNLOAD
-- Re-run: the next copy bumps _G.EggToolsGen (old loops exit by themselves) and stops AutoOpen.
-- GUI close: env.PetsSignal calls destroy -> same stop + SafeTP boxes are removed after the player is lifted back.
--------------------------------------------------------------------------------
local destroyed, sigConn = false, nil

local function destroy()
	if destroyed then return end
	destroyed = true
	if sigConn then pcall(function() sigConn:Disconnect() end) end
	if _G.EggToolsGen == myGen then _G.EggToolsGen = myGen + 1 end
	pcall(AutoOpen.Stop)
	if _G.EggTools == EggTools then _G.EggTools = nil end
	task.spawn(function()
		-- AutoOpen.Stop lifts the player out of the box after the cycle ends: remove the boxes only after that
		local t = os.clock()
		while AutoOpen.Busy > 0 and os.clock() - t < 6 do task.wait(0.1) end
		task.wait(0.4)
		pcall(SafeTP.clear)
		env.__EggInCycle = false
	end)
end

local sig = env.PetsSignal
if sig and sig.OnClose then
	sigConn = sig.OnClose(destroy)
end