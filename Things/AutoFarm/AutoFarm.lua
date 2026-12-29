-- AutoFarm: pets auto-farm coins + coin type selection + Safe Farm (farm from under the ground)
local CONFIG = {
	CoinsPath = { "__THINGS", "Coins" },
	PetsPath  = { "__THINGS", "Pets" },

	LocationAttr = "Area",
	IdAttr       = "ID",
	OwnerAttr    = "Owner",
	NameAttr     = "Name",   -- coin type (attribute is set by the game in Coins.lua)

	SearchRadius   = math.huge, -- "auto" | number | math.huge (unlimited). Like the old farm: all coins on the map
	ProbeInterval  = 15,     -- every N sec try a coin farther than the current radius
	ProbeFactor    = 1.5,    -- how many times farther to probe
	RequireLanded  = false,  -- only take coins that have landed (false = like the old farm)

	PetsPerCoin    = 1,      -- initial number of pets per coin
	MaxPetsPerCoin = 100,    -- cap when adding extra pets
	JoinExtraPets  = true,   -- send extra pets to already occupied coins

	LoopInterval   = 0.2,    -- fallback assignment loop (the main trigger is event-based)
	HitInterval    = 0.1,    -- how often to send hits when they are needed
	HitsPerPet     = 1,      -- hits per pet per tick (2-3 = breaks faster, more server load)
	Mode           = "Nearest", -- "Nearest" | "Biggest" | "Smallest" | "Hop" (test: a pet hits a coin for HopTime sec and jumps to the next one)
	HopTime        = 0.3,    -- Hop: seconds to hit one coin before switching
	ManualHold     = 20,     -- seconds to leave alone pets you sent by clicking a coin yourself (unless it breaks earlier)
	InstantHit     = true,   -- hit right after the server accepts the pet (do not wait for the next tick)
	FastRelease    = true,   -- Health <= 0 -> take the next coin at once, do not wait for this one to disappear
	StallResume    = 2.5,    -- sec without Health dropping -> start sending hits again
	SendDelay      = 0.01,   -- delay between assignments
	TravelGrace    = 10,     -- sec for travel: the coin is not dropped while Health hasn't changed
	StuckTimeout   = 5,      -- sec without Health change after combat started -> release the coin
	MaxAssignTime  = 15,     -- sec per coin without a Health attribute
	RejectCooldown = 5,      -- sec a rejected coin is skipped
	RejectMsgCooldown = 20,  -- same, if the server returned a text reason
	MaxHitsPerTick = 150,    -- max FireServer calls per tick

	-- LEGIT mode (AutoFarm.SetLegit(true)): coins are selected through the game's own click logic (Signal "Select Coin"),
	-- so pets run to the coin and hit it themselves. One coin request at a time with a human-like delay.
	-- Hit remotes are only a fallback when a coin's Health has not dropped for LegitFallback seconds (0 = never).
	LegitPetsPerCoin = 1,     -- pets sent per coin (each pet is sent by its own click)
	LegitJoinExtra   = true,  -- idle pets join already taken coins
	LegitClickDelay  = 0.4,   -- base delay between two coin requests (randomized +-20%)
	LegitMode        = "Nearest", -- "Nearest" | "Biggest" | "Smallest"
	LegitFallback    = 3,

	-- Legit egg trip (AutoFarm.SetLegitEgg): teleporter to the first farm location -> farm LegitEggFarmTime -> teleporter to the first location of the egg's world
	-- -> walk -> open eggs for LegitEggOpenTime (or until the balance is spent) -> teleporter back to the first farm location
	LegitHoverboard       = true, -- ride the equipped hoverboard on long legit walks
	LegitEggFarmTime      = 300,  -- sec of farming between egg trips (GUI: 1 min .. 1 h)
	LegitEggUntilBroke    = false, -- true: ignore LegitEggOpenTime, open until the balance is spent
	LegitEggGoRich        = false, -- true: no farm timer, a trip starts when coins cover LegitEggMinEggs and lasts until broke
	LegitEggMinEggs       = 20,
	LegitEggOpenTime      = 300,  -- max sec spent opening eggs per trip (GUI: 1 min .. 10 h)
	LegitEggStandDist     = 6,    -- studs from the egg center to stand at
	LegitEggNearDist      = 60,   -- closer than this to the egg (or to selected coins on return) = no teleport needed
	LegitEggWalkTimeout   = 120,  -- sec to walk to the egg
	LegitEggLeaveDist     = 12,   -- studs to walk away from the egg when done
	LegitEggLeaveWait     = 1.5,  -- sec to wait after walking away, before the teleport
	LegitEggRetryCooldown = 10,   -- sec before another trip after a failed one

	-- Potions (boosts) during legit farm + egg trips (AutoFarm.SetBoosts / GUI: Farm Settings (Legit))
	BoostCheck  = 1,   -- sec between potion checks
	BoostRefill = 3,   -- use the next potion when the active one has this many sec left (or is not active)
	BoostMinUse = 0.5, -- farm potions: use a new one only if the farm time left is at least this share of its duration
	BoostHoldMax = 0.5, -- farm potions: when the farm time is over, keep farming while the active potion has at most this share of its duration left

	-- manual chest size override if auto-detection is wrong.
	-- Key = coin name (with or without location, case-insensitive), value = "Small" | "Medium" | "Large"
	-- example: ChestSizeOverrides = { ["Giant Rainbow Chest"] = "Medium", ["Mystic Chest"] = "Large" }
	ChestSizeOverrides = {},

	-- TELEPORTS (AFK+TP from EggsOpen): if the character moved more than this many studs,
	-- server refusals ("too far" etc.) are treated as outdated and coins are retried at once.
	RejectMoveDist = 25,

	-- SAFE FARM: hides the player under the selected location (like Safe Teleport at eggs) inside a closed box
	GingerDepth = 30, -- Safe Teleport: depth under the location while waiting for the chest
	GingerFightDepth = 12, -- Safe Teleport: depth under the floor while breaking (smaller = higher)
	GingerLootWait = 1.5, -- seconds to wait for loot before returning
	GingerLingerMin = 2, -- Legit without Server Hop: random stay at the broken chest before returning (sec)
	GingerLingerMax = 9,
	-- Legit without Server Hop: random pauses {min, max} in seconds, used only without the GUI sliders
	GingerArrivePause = { 2, 5 },   -- after a teleport to the chest, before doing anything
	GingerWalkPause = { 1.5, 3 },   -- after the pets are sent, before walking to the chest
	GingerLeavePause = { 2, 5 },    -- before teleporting back, if there was no stay at the chest
	GingerBackPause = { 2, 5 },     -- after teleporting back, before walking
	GingerResumePause = { 1, 3 },   -- after walking back, before other automation resumes
	GingerRemoteAfter = 30, -- Legit: sec without any pet sent by the game before a remote join (0 = never)
	SafeDepth  = 30, -- how many studs below the coins to hide (no farming at this depth -> lower it, e.g. 8)
	SafeSize   = 16, -- inner box size (X and Z)
	SafeHeight = 12, -- box height
	SafeThick  = 4,  -- wall thickness
	SafeCheck  = 0.5, -- how often to check the player is still in the box (respawn, world change, location change)
}

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local StarterGui = game:GetService("StarterGui")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local LocalPlayer = Players.LocalPlayer

if _G.PetTools then
	if _G.PetTools.AutoFarm and _G.PetTools.AutoFarm.SafeStop then pcall(_G.PetTools.AutoFarm.SafeStop) end
	if _G.PetTools.AutoFarm then _G.PetTools.AutoFarm.Stop() end
	if _G.PetTools.Destroy then _G.PetTools.Destroy() end
end

local env = (getgenv and getgenv()) or _G
local RUN_ID = (env.__PetToolsRun or 0) + 1
env.__PetToolsRun = RUN_ID
env.__PetToolsOff = false

local learnNotified = false

local function notify(text)
	pcall(function()
		StarterGui:SetCore("SendNotification", { Title = "Pets Farm", Text = text, Duration = 6 })
	end)
end

local function getByPath(root, path)
	local cur = root
	for _, name in ipairs(path) do
		cur = cur:WaitForChild(name, 5)
		if not cur then
			return nil
		end
	end
	return cur
end

local CoinsFolder = getByPath(Workspace, CONFIG.CoinsPath)
local PetsFolder = getByPath(Workspace, CONFIG.PetsPath)
if not CoinsFolder then return end

local function getPos(coin)
	local p = coin:FindFirstChild("POS") or coin:FindFirstChild("Coin")
	if p and p:IsA("BasePart") then return p.Position end
	return nil
end

local function getRootPos()
	local char = LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	return root and root.Position
end

local function coinId(coin)
	return tostring(coin:GetAttribute(CONFIG.IdAttr) or coin.Name)
end

local function coinLocation(coin)
	return tostring(coin:GetAttribute(CONFIG.LocationAttr) or "Unknown")
end

local function coinTypeName(coin)
	return tostring(coin:GetAttribute(CONFIG.NameAttr) or "Unknown")
end

local TypeFilter = { groups = nil }

local function makeFilter(locations)
	if type(locations) == "string" then
		return { [locations] = true }
	elseif type(locations) == "table" then
		local filter = {}
		for k, v in pairs(locations) do
			if type(k) == "number" then
				filter[tostring(v)] = true
			elseif v then
				filter[tostring(k)] = true
			end
		end
		return filter
	end
	return nil
end

-- 0. SERVER COMMUNICATION
local Library
do
	local ok, lib = pcall(function()
		local fw = ReplicatedStorage:WaitForChild("Framework", 5)
		local mod = fw and fw:WaitForChild("Library", 5)
		return mod and require(mod)
	end)
	if ok and type(lib) == "table" then
		local t0 = os.clock()
		while not lib.Loaded and os.clock() - t0 < 15 do task.wait(0.1) end
		if lib.Loaded and type(lib.Network) == "table"
			and lib.Network.Invoke and lib.Network.Fire then
			Library = lib
		end
	end
end

local Net = { useLibrary = Library ~= nil, libFails = 0, libOk = 0 }
local autoClickFn
local lastAutoClick = 0

local function valid(inst)
	return typeof(inst) == "Instance" and inst.Parent ~= nil
end
local function needRF() return not valid(_G.PetRF) end
local function needRE() return not valid(_G.PetRE) end

local function installHook()
	if _G.PetsHooked then return end
	if hookmetamethod and getnamecallmethod and newcclosure and checkcaller then
		_G.PetsHooked = true
		local old
		old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
			local method = getnamecallmethod()
			if (method == "InvokeServer" or method == "FireServer")
				and (needRF() or needRE())
				and not env.__PetToolsOff
				and not checkcaller()
			then
				local a, b = ...
				local n = select("#", ...)
				if typeof(self) == "Instance" and type(a) == "string" and tonumber(a) then
					if method == "InvokeServer" and needRF()
						and type(b) == "table" and type(b[1]) == "string"
						and string.sub(b[1], 1, 2) == "id"
					then
						_G.PetRF = self
						_G.PetRFExtra = table.pack(select(3, ...))
					elseif method == "FireServer" and needRE()
						and n == 2 and type(b) == "string"
						and string.sub(b, 1, 2) == "id"
					then
						_G.PetRE = self
					end
					if not needRF() and not needRE() then
						task.defer(notify, "Remotes saved, farm is ready")
					end
				end
			end
			return old(self, ...)
		end))
	end
end

-- the helper _remoteFunction / _remoteEvent as an upvalue: it returns the real remote by its
-- name and does NOT go through the game's anti-exploit check (_check).
-- Calling Library.Network.Invoke/Fire themselves from here is blocked by _check (it detects
local function getResolver(carrier, wantName)
	if type(carrier) ~= "function" then return nil end
	local okU, ups = pcall(debug.getupvalues, carrier)
	if not okU or type(ups) ~= "table" then return nil end
	for _, f in pairs(ups) do
		if type(f) == "function" then
			local n
			local okN, r = pcall(function() return debug.info(f, "n") end)
			if okN then n = r end
			if n ~= wantName then
				local okI, info = pcall(debug.getinfo, f)
				if okI and type(info) == "table" then n = info.name end
			end
			if n == wantName then return f end
		end
	end
	return type(ups[2]) == "function" and ups[2] or nil
end

local function findRemote(carrier, resolverName, class, name)
	local f = getResolver(carrier, resolverName)
	if not f then return nil end
	local ok, r = pcall(f, name)
	if ok and typeof(r) == "Instance" and r:IsA(class) then return r end
	return nil
end

local function resolveFarmRemotes()
	if not Library then return false end
	local net = Library.Network
	if needRF() then
		_G.PetRF = findRemote(net.Invoke, "_remoteFunction", "RemoteFunction", "Join Coin") or _G.PetRF
	end
	if needRE() then
		_G.PetRE = findRemote(net.Fire, "_remoteEvent", "RemoteEvent", "Farm Coin") or _G.PetRE
	end
	return not needRF() and not needRE()
end

if Library then
	Net.useLibrary = false
	if not resolveFarmRemotes() then
		installHook()
	end
else
	installHook()
end

local function switchToHook()
	if not Net.useLibrary then return end
	Net.useLibrary = false
	installHook()
end

local autoFindTried = false
local function autoFindRemotes()
	for _, d in ipairs(ReplicatedStorage:GetDescendants()) do
		local n = d.Name:lower()
		if needRF() and d:IsA("RemoteFunction") and n == "join coin" then
			_G.PetRF = d
		elseif needRE() and d:IsA("RemoteEvent") and n == "farm coin" then
			_G.PetRE = d
		end
	end
	return not needRF() and not needRE()
end

local function remotesReady()
	if Net.useLibrary then return true end
	if not needRF() and not needRE() then
		learnNotified = false
		return true
	end
	if Library and resolveFarmRemotes() then return true end
	if not autoFindTried then
		autoFindTried = true
		if autoFindRemotes() then
			return true
		end
	end
	if autoClickFn and os.clock() - lastAutoClick > 2 then
		lastAutoClick = os.clock()
		task.spawn(autoClickFn)
	end
	return false
end

local function netJoin(id, pets)
	if Net.useLibrary then
		local ok, res = pcall(Library.Network.Invoke, "Join Coin", id, pets)
		if ok and type(res) == "table" then
			Net.libOk += 1
		else
			Net.libFails += 1
			if Net.libOk == 0 and Net.libFails >= 5 then switchToHook() end
		end
		return ok, res
	end
	if needRF() then return false end
	return pcall(function()
		local extra = _G.PetRFExtra
		if extra and extra.n > 0 then
			return _G.PetRF:InvokeServer(id, pets, table.unpack(extra, 1, extra.n))
		end
		return _G.PetRF:InvokeServer(id, pets)
	end)
end

local function netHit(id, petId)
	if Net.useLibrary then
		Library.Network.Fire("Farm Coin", id, petId)
	elseif not needRE() then
		_G.PetRE:FireServer(id, petId)
	end
end

-- 1. COINS
local CoinManager = { AllCoins = {}, Rejected = {}, RejectedAt = {}, Connections = {} }

for _, c in ipairs(CoinsFolder:GetChildren()) do
	CoinManager.AllCoins[c] = true
end
table.insert(CoinManager.Connections, CoinsFolder.ChildAdded:Connect(function(c)
	CoinManager.AllCoins[c] = true
end))
table.insert(CoinManager.Connections, CoinsFolder.ChildRemoved:Connect(function(c)
	CoinManager.AllCoins[c] = nil
	CoinManager.Rejected[c] = nil
	CoinManager.RejectedAt[c] = nil
end))

function CoinManager.Reject(coin, seconds)
	CoinManager.Rejected[coin] = os.clock() + (seconds or CONFIG.RejectCooldown)
	CoinManager.RejectedAt[coin] = getRootPos()
end

function CoinManager.IsRejected(coin, now)
	local untilT = CoinManager.Rejected[coin]
	if not untilT then return false end
	local at = CoinManager.RejectedAt[coin]
	local cur = at and getRootPos()
	if now >= untilT or (at and cur and (cur - at).Magnitude > CONFIG.RejectMoveDist) then
		CoinManager.Rejected[coin] = nil
		CoinManager.RejectedAt[coin] = nil
		return false
	end
	return true
end

local locRank, locScanAt = {}, 0

local function scanLocationUi(wanted)
	local missing = false
	for name in pairs(wanted) do
		if locRank[name] == nil then missing = true break end
	end
	if not missing or os.clock() - locScanAt < 10 then return end
	locScanAt = os.clock()

	local groups = {}
	for _, g in ipairs(LocalPlayer.PlayerGui:GetDescendants()) do
		if g:IsA("GuiObject") and wanted[g.Name] then
			local list = groups[g.Parent]
			if not list then list = {} groups[g.Parent] = list end
			list[#list + 1] = g
		end
	end

	local best
	for _, list in pairs(groups) do
		if not best or #list > #best then best = list end
	end
	if not best then return end

	table.sort(best, function(a, b)
		if a.LayoutOrder ~= b.LayoutOrder then return a.LayoutOrder < b.LayoutOrder end
		if a.AbsolutePosition.Y ~= b.AbsolutePosition.Y then return a.AbsolutePosition.Y < b.AbsolutePosition.Y end
		return a.AbsolutePosition.X < b.AbsolutePosition.X
	end)
	table.clear(locRank)
	for i, g in ipairs(best) do locRank[g.Name] = i end
end

local seenLocs = {}

function CoinManager.GetLocationNames()
	local areas = Library and Library.Directory and Library.Directory.Areas
	if type(areas) ~= "table" then areas = {} end
	for name, def in pairs(areas) do
		if type(def) == "table" and def.world ~= nil then seenLocs[tostring(name)] = true end
	end
	for coin in pairs(CoinManager.AllCoins) do
		seenLocs[coinLocation(coin)] = true
	end

	local names, set, worldOf = {}, {}, {}
	for name in pairs(seenLocs) do
		set[name] = true
		names[#names + 1] = name
		local def = areas[name]
		worldOf[name] = type(def) == "table" and def.world ~= nil and tostring(def.world) or "~"
	end
	pcall(scanLocationUi, set)
	table.sort(names, function(a, b)
		if worldOf[a] ~= worldOf[b] then return worldOf[a] < worldOf[b] end
		local ra, rb = locRank[a] or math.huge, locRank[b] or math.huge
		if ra ~= rb then return ra < rb end
		return a < b
	end)
	return names
end

local catCache = {}
local function coinCategory(name)
	local cached = catCache[name]
	if cached then return cached end
	local ok, cat = pcall(function()
		return Library.Directory.Coins[name].landSound
	end)
	if ok and cat then
		cat = tostring(cat)
		catCache[name] = cat
		return cat
	end
	return "?"
end

local function coinBaseName(coin)
	local name = coinTypeName(coin)
	local area = coinLocation(coin)
	local prefix = area .. " "
	if area ~= "Unknown" and #name > #prefix and string.sub(name, 1, #prefix) == prefix then
		return string.sub(name, #prefix + 1)
	end
	return name
end

local BASE_GROUPS = { "Coins", "Small Chests", "Medium Chests", "Large Chests", "Safes", "Vaults" }
local BASE_SET = {}
for _, g in ipairs(BASE_GROUPS) do BASE_SET[g] = true end

local CATEGORY_GROUP = {
	coin = "Coins", cardboard_coin = "Coins",
	chest = "Chests", cardboard_chest = "Chests",
	safe = "Safes", vault = "Vaults",
	luckyblock = "Lucky Blocks",
}
local NAME_GROUP = {
	{ "diamond", "Diamonds" },
	{ "present", "Presents" },
	{ "gift", "Presents" },
}

local function normKey(s)
	local k = tostring(s):lower():gsub("[%s_%-]+", "")
	k = k:gsub("s$", "")
	return k
end

local function prettify(s)
	s = tostring(s):gsub("_", " ")
	return (s:gsub("(%a)([%w]*)", function(a, b) return a:upper() .. b end))
end

local groupCache = {}
local knownGroups = {}

local SIZE_WORDS = {
	{ "mini", "Small" }, { "tiny", "Small" }, { "small", "Small" },
	{ "medium", "Medium" },
	{ "large", "Large" }, { "big", "Large" }, { "huge", "Large" }, { "giant", "Large" }, { "mega", "Large" },
}
local chestHp = {}
local sizeByHp = {}
local wordCache = {}
local hpDirty = {}

local function stripArea(typeName, area)
	local prefix = area .. " "
	if area ~= "Unknown" and #typeName > #prefix and typeName:sub(1, #prefix):lower() == prefix:lower() then
		return typeName:sub(#prefix + 1)
	end
	return typeName
end

local function sizeFromText(typeName, area)
	local key = area .. "|" .. typeName
	local cached = wordCache[key]
	if cached ~= nil then return cached end

	local result = false
	for name, size in pairs(CONFIG.ChestSizeOverrides or {}) do
		local n = tostring(name):lower()
		if n == typeName:lower() or n == stripArea(typeName, area):lower() then
			result = tostring(size):sub(1, 1):upper() .. tostring(size):sub(2):lower()
			break
		end
	end
	if not result then
		local base = stripArea(typeName, area):lower()
		local padded = " " .. (base:gsub("[^%a]+", " ")) .. " "
		for _, rule in ipairs(SIZE_WORDS) do
			if padded:find(" " .. rule[1] .. " ", 1, true) or padded:find(" " .. rule[1] .. "s ", 1, true) then
				result = rule[2]
				break
			end
		end
	end
	wordCache[key] = result
	return result
end

local function rebuildHpSizes(area)
	hpDirty[area] = false
	local sizes = {}
	sizeByHp[area] = sizes
	local list = {}
	for base, hp in pairs(chestHp[area] or {}) do list[#list + 1] = { name = base, hp = hp } end
	table.sort(list, function(a, b) return a.hp < b.hp end)
	local n = #list
	for i, e in ipairs(list) do
		local size = "Medium"
		if n == 2 then
			size = (i == 1) and "Small" or "Medium"
		elseif n >= 3 then
			local r = (i - 1) / (n - 1)
			size = r < 0.34 and "Small" or (r > 0.66 and "Large" or "Medium")
		end
		sizes[e.name] = size
	end
end

local function chestGroup(typeName, coin)
	local area = coin and coinLocation(coin) or "Unknown"
	local size = sizeFromText(typeName, area)
	if size then return size .. " Chests" end

	local base = stripArea(typeName, area)
	local hp = coin and coin:GetAttribute("Health")
	if type(hp) ~= "number" then hp = nil end
	chestHp[area] = chestHp[area] or {}
	local areaHp = chestHp[area]
	if areaHp[base] == nil then
		areaHp[base] = hp or 0
		hpDirty[area] = true
	elseif hp and hp > areaHp[base] then
		areaHp[base] = hp
		hpDirty[area] = true
	end
	if hpDirty[area] or not sizeByHp[area] then rebuildHpSizes(area) end
	return (sizeByHp[area][base] or "Medium") .. " Chests"
end

local function classify(typeName, coin)
	local cached = groupCache[typeName]
	if cached then return cached end

	local lname = typeName:lower()
	local group
	for _, rule in ipairs(NAME_GROUP) do
		if lname:find(rule[1], 1, true) then group = rule[2]; break end
	end
	if not group then
		local cat = coinCategory(typeName)
		if cat ~= "?" then
			group = CATEGORY_GROUP[cat] or prettify(cat)
		elseif lname:find("chest", 1, true) then group = "Chests"
		elseif lname:find("safe", 1, true) then group = "Safes"
		elseif lname:find("vault", 1, true) then group = "Vaults"
		elseif lname:find("coin", 1, true) then group = "Coins"
		else group = "Other" end
	end

	if group == "Chests" then
		group = chestGroup(typeName, coin)
		return { name = group, key = normKey(group) }
	end

	cached = { name = group, key = normKey(group) }
	groupCache[typeName] = cached
	return cached
end

local function typeAllowed(coin)
	local groups = TypeFilter.groups
	if not groups then return true end
	return groups[classify(coinTypeName(coin), coin).key] == true
end

function CoinManager.GetCoinTypes()
	for coin in pairs(CoinManager.AllCoins) do
		local g = classify(coinTypeName(coin), coin).name
		if not BASE_SET[g] then knownGroups[g] = true end
	end
	local labels = {}
	for _, g in ipairs(BASE_GROUPS) do labels[#labels + 1] = g end
	local extra = {}
	for g in pairs(knownGroups) do extra[#extra + 1] = g end
	table.sort(extra)
	for _, g in ipairs(extra) do labels[#labels + 1] = g end
	return labels
end

local coinUsable
coinUsable = function(coin)
	if not coin.Parent then return false end
	if coin:GetAttribute("IsFalling") == true then return false end
	if CONFIG.RequireLanded and coin:GetAttribute("HasLanded") == false then return false end
	local hp = coin:GetAttribute("Health")
	if hp ~= nil and hp <= 0 then return false end
	local model = coin:FindFirstChild("Coin")
	if not model then return false end
	if model:GetAttribute("PreventClick") then return false end
	return true
end

autoClickFn = function()
	local ok, VIM = pcall(game.GetService, game, "VirtualInputManager")
	local cam = Workspace.CurrentCamera
	local origin = getRootPos()
	if not ok or not VIM or not cam or not origin then return end

	local best, bestD
	for coin in pairs(CoinManager.AllCoins) do
		if coinUsable(coin) then
			local pos = getPos(coin)
			if pos then
				local d = (pos - origin).Magnitude
				if not bestD or d < bestD then best, bestD = coin, d end
			end
		end
	end
	if not best then return end

	local pos = getPos(best)
	local sp, onScreen = cam:WorldToViewportPoint(pos)
	if not onScreen or sp.Z <= 0 then
		cam.CFrame = CFrame.lookAt(cam.CFrame.Position, pos)
		task.wait(0.15)
		sp, onScreen = cam:WorldToViewportPoint(pos)
		if not onScreen then return end
	end
	pcall(function()
		VIM:SendMouseMoveEvent(sp.X, sp.Y, game)
		VIM:SendMouseButtonEvent(sp.X, sp.Y, 0, true, game, 0)
		task.wait(0.05)
		VIM:SendMouseButtonEvent(sp.X, sp.Y, 0, false, game, 0)
	end)
end

function CoinManager.GetCoins(locations, origin, radius, skip)
	local filter = makeFilter(locations)
	local now = os.clock()
	local list = {}
	for coin in pairs(CoinManager.AllCoins) do
		if not (skip and skip[coin])
			and not CoinManager.IsRejected(coin, now)
			and (not filter or filter[coinLocation(coin)])
			and typeAllowed(coin)
			and coinUsable(coin)
		then
			local pos = getPos(coin)
			if pos then
				local dist = origin and (pos - origin).Magnitude or 0
				if dist <= radius then
					list[#list + 1] = { coin = coin, dist = dist, pos = pos }
				end
			end
		end
	end
	table.sort(list, function(a, b) return a.dist < b.dist end)
	return list
end

--------------------------------------------------------------------------------
local function isMine(pet)
	local owner = pet:GetAttribute(CONFIG.OwnerAttr)
	return owner ~= nil
		and (owner == LocalPlayer.Name or tostring(owner) == tostring(LocalPlayer.UserId))
end

local function GetEquippedPets()
	local pets = {}
	if not PetsFolder then return pets end
	for _, pet in ipairs(PetsFolder:GetChildren()) do
		if isMine(pet) then
			local id = pet:GetAttribute(CONFIG.IdAttr) or pet.Name
			if id then
				local ok, cf = pcall(pet.GetPivot, pet)
				pets[#pets + 1] = { id = tostring(id), pos = ok and cf.Position or nil }
			end
		end
	end
	return pets
end

local assignments = {}
local Learn = { stalls = 0, needRepeat = true }
local Radius = { current = nil, lastProbe = 0 }
local manualPets = {}
local maxHp   = setmetatable({}, { __mode = "k" })
local lastHop = setmetatable({}, { __mode = "k" })
local Hop = { shift = 0, lastRotate = 0, lastForce = 0, petCoin = {}, slots = {}, origin = nil }

local Legit = { on = false, paused = false, requested = {}, sel = {}, nextAt = 0, hooked = (hookmetamethod and getnamecallmethod and newcclosure and checkcaller) ~= nil }

local function cfgMode()
	if Legit.on then
		local m = CONFIG.LegitMode
		if m == "Biggest" or m == "Smallest" then return m end
		return "Nearest"
	end
	return CONFIG.Mode
end

local function legitGap()
	local base = math.max(0.05, tonumber(CONFIG.LegitClickDelay) or 0.4)
	return base * (0.8 + math.random() * 0.4)
end

local function baseRadius()
	if CONFIG.SearchRadius ~= "auto" then return CONFIG.SearchRadius end
	if not Radius.current then
		local d = Library and Library.Settings and Library.Settings.CoinGrabDistance
		Radius.current = (type(d) == "number" and d > 0) and d or math.huge
	end
	return Radius.current
end

local function sendPets(coin, a, pets, isExtra)
	if #pets == 0 then return end
	if not remotesReady() then
		for _, id in ipairs(pets) do a.pending[id] = nil end
		if not isExtra and assignments[coin] == a then assignments[coin] = nil end
		return
	end
	for _, id in ipairs(pets) do a.pending[id] = true end

	task.spawn(function()
		local ok, res = netJoin(a.id, pets)
		for _, id in ipairs(pets) do a.pending[id] = nil end

		local acc, reason = {}, nil
		if ok and type(res) == "table" then
			for _, id in ipairs(pets) do
				local v = res[id]
				if v == true then
					acc[#acc + 1] = id
				elseif type(v) == "string" then
					reason = v
				end
			end
			if #acc == 0 then
				local n = 0
				for _, v in pairs(res) do
					if v == true then n += 1 elseif type(v) == "string" then reason = v end
				end
				if n > 0 then acc = table.clone(pets) end
			end
		end

		if CONFIG.Mode == "Hop" and #acc > 0 then
			local fresh = {}
			for _, id in ipairs(acc) do
				if Hop.petCoin[id] == coin then fresh[#fresh + 1] = id end
			end
			if #fresh == 0 then return end
			acc = fresh
		end

		if #acc > 0 then
			local now = os.clock()
			for _, id in ipairs(acc) do a.pets[#a.pets + 1] = id end
			if not a.accepted then
				a.accepted = true
				a.acceptedAt = now
				a.lastProgress = now
				a.lastHealth = coin:GetAttribute("Health")
			end
			if CONFIG.InstantHit and assignments[coin] == a then
				for _, id in ipairs(acc) do netHit(a.id, id) end
			end
			local pos, origin = getPos(coin), getRootPos()
			if pos and origin then
				local d = (pos - origin).Magnitude
				if CONFIG.SearchRadius == "auto" and Radius.current and d > Radius.current then
					Radius.current = d
				end
			end
		else
			if isExtra then
				a.noExtraUntil = os.clock() + 10
			elseif assignments[coin] == a and #a.pets == 0 and next(a.pending) == nil then
				assignments[coin] = nil
				CoinManager.Reject(coin, reason and CONFIG.RejectMsgCooldown or CONFIG.RejectCooldown)
			end
		end
	end)
end

local hitCursor = 0
local function hitAll()
	local now = os.clock()
	local queue, n = {}, 0
	for coin, a in pairs(assignments) do
		if a.accepted and coin.Parent then
			local fire = false
			if Legit.on then
				local fb = tonumber(CONFIG.LegitFallback) or 0
				fire = not Legit.paused and not _G.RankTripBusy and fb > 0 and now - a.lastProgress > fb
			elseif not a.started or Learn.needRepeat then
				fire = true
			elseif now - a.lastProgress > CONFIG.StallResume then
				fire = true
				if not a.quiet then
					a.quiet = true
					Learn.stalls += 1
					if Learn.stalls >= 3 and not Learn.needRepeat then
						Learn.needRepeat = true
					end
				end
			end
			if fire then
				local hp = coin:GetAttribute("Health")
				if not (hp ~= nil and hp <= 0) then
					for _, petId in ipairs(a.pets) do
						n += 1
						queue[n] = { a.id, petId }
					end
				end
			end
		end
	end
	if n == 0 then return end

	local cap = math.max(1, tonumber(CONFIG.MaxHitsPerTick) or 100)
	local reps = Legit.on and 1 or math.max(1, math.floor(tonumber(CONFIG.HitsPerPet) or 1))
	local start = hitCursor % n
	local sent = 0
	for _ = 1, reps do
		for i = 0, n - 1 do
			if sent >= cap then break end
			local q = queue[(start + i) % n + 1]
			netHit(q[1], q[2])
			sent += 1
		end
		if sent >= cap then break end
	end
	hitCursor = (start + sent) % n
end

--------------------------------------------------------------------------------
local PetController = {}

function PetController.Reset()
	assignments = {}
	table.clear(manualPets)
	table.clear(Legit.requested)
	Legit.nextAt = 0
	Legit.paused = false
	Hop.shift, Hop.lastRotate, Hop.lastForce, Hop.petCoin, Hop.slots, Hop.origin = 0, 0, 0, {}, {}, nil
end

local function trackProgress(coin, a, now)
	local hp = coin:GetAttribute("Health")
	if hp ~= nil and hp ~= a.lastHealth then
		if a.accepted then a.started = true end
		a.lastHealth = hp
		a.lastProgress = now
		a.quiet = false
	end
	return hp
end

function PetController.Distribute(locations)
	if Legit.on then return PetController.LegitStep(locations) end
	if CONFIG.Mode == "Hop" then return end
	local pets = GetEquippedPets()
	if #pets == 0 then return end

	local origin = getRootPos()
	if not origin then return end

	local filter = makeFilter(locations)
	local now = os.clock()
	local busy = {}

	for coin, a in pairs(assignments) do
		local release, penalize = false, false
		if not coin.Parent or not getPos(coin) then
			release = true
		elseif filter and not filter[coinLocation(coin)] then
			release = true
		elseif not a.accepted and not typeAllowed(coin) then
			release = true
		else
			local hp = trackProgress(coin, a, now)
			if hp ~= nil and hp <= 0 then
				release = true
			elseif a.accepted then
				if hp ~= nil then
					local limit = a.started and CONFIG.StuckTimeout or CONFIG.TravelGrace
					if now - a.lastProgress > limit then
						release, penalize = true, true
					end
				elseif now - a.assignedAt > CONFIG.MaxAssignTime then
					release, penalize = true, true
				end
			elseif now - a.assignedAt > CONFIG.MaxAssignTime then
				release, penalize = true, true
			end
		end

		if release then
			assignments[coin] = nil
			if penalize then CoinManager.Reject(coin, a.started and 1.5 or nil) end
		else
			for _, id in ipairs(a.pets) do busy[id] = true end
			for id in pairs(a.pending) do busy[id] = true end
		end
	end

	for petId, m in pairs(manualPets) do
		local c = m.coin
		local hp = c.Parent and c:GetAttribute("Health")
		if now > m.untilT or not c.Parent or (hp ~= nil and hp <= 0) then
			manualPets[petId] = nil
		else
			busy[petId] = true
		end
	end

	local free = {}
	for _, p in ipairs(pets) do
		if not busy[p.id] then free[#free + 1] = p end
	end
	if #free == 0 then return end

	local radius = baseRadius()
	local probeRadius = nil
	if CONFIG.SearchRadius == "auto" and radius ~= math.huge
		and now - Radius.lastProbe >= CONFIG.ProbeInterval then
		probeRadius = radius * CONFIG.ProbeFactor
	end

	local skipSet = assignments
	if next(manualPets) then
		skipSet = table.clone(assignments)
		for _, m in pairs(manualPets) do skipSet[m.coin] = true end
	end
	local list = CoinManager.GetCoins(locations, origin, probeRadius or radius, skipSet)
	local targets, probed = {}, false
	for _, item in ipairs(list) do
		if item.dist <= radius then
			targets[#targets + 1] = item
		elseif not probed then
			probed = true
			Radius.lastProbe = now
			targets[#targets + 1] = item
		end
	end
	if probeRadius and not probed then Radius.lastProbe = now end

	local mode = CONFIG.Mode
	if mode == "Biggest" or mode == "Smallest" then
		for _, item in ipairs(targets) do
			local hp = item.coin:GetAttribute("Health")
			if type(hp) == "number" and hp > (maxHp[item.coin] or 0) then maxHp[item.coin] = hp end
			item.size = maxHp[item.coin] or 0
		end
		local big = mode == "Biggest"
		table.sort(targets, function(x, y)
			if x.size ~= y.size then
				if big then return x.size > y.size end
				return x.size < y.size
			end
			return x.dist < y.dist
		end)
	end

	local idx = 0
	local perCoin = math.min(#pets, math.max(1, math.floor(tonumber(CONFIG.PetsPerCoin) or 1)))
	for _, item in ipairs(targets) do
		if #free == 0 then break end
		local group = {}
		for _ = 1, perCoin do
			if #free == 0 then break end
			local bestI, bestD = 1, math.huge
			for i, p in ipairs(free) do
				local d = p.pos and (p.pos - item.pos).Magnitude or math.huge
				if d < bestD then bestD, bestI = d, i end
			end
			group[#group + 1] = free[bestI].id
			table.remove(free, bestI)
		end

		local coin = item.coin
		local a = {
			id = coinId(coin),
			pets = {}, pending = {},
			accepted = false,
			assignedAt = now,
			lastHealth = coin:GetAttribute("Health"),
			lastProgress = now,
			started = false,
			quiet = false,
		}
		for _, pid in ipairs(group) do a.pending[pid] = true end
		assignments[coin] = a
		idx += 1
		task.delay((idx - 1) * CONFIG.SendDelay, function()
			if assignments[coin] == a then sendPets(coin, a, group, false) end
		end)
	end

	if CONFIG.JoinExtraPets and #free > 0 then
		local cands = {}
		for coin, a in pairs(assignments) do
			if a.accepted and coin.Parent and (a.noExtraUntil or 0) < now then
				local hp = coin:GetAttribute("Health")
				if hp and hp > 0 then
					local load = #a.pets
					for _ in pairs(a.pending) do load += 1 end
					cands[#cands + 1] = { coin = coin, a = a, hp = hp, load = load }
				end
			end
		end

		if #cands > 0 then
			local batches = {}
			for _, p in ipairs(free) do
				local best, bestScore = nil, -1
				for _, c in ipairs(cands) do
					if c.load < CONFIG.MaxPetsPerCoin then
						local score = c.hp / (c.load + 1)
						if score > bestScore then bestScore, best = score, c end
					end
				end
				if not best then break end
				best.load += 1
				batches[best] = batches[best] or {}
				table.insert(batches[best], p.id)
			end
			for c, ids in pairs(batches) do
				for _, pid in ipairs(ids) do c.a.pending[pid] = true end
				idx += 1
				task.delay((idx - 1) * CONFIG.SendDelay, function()
					if assignments[c.coin] == c.a then sendPets(c.coin, c.a, ids, true) end
				end)
			end
		end
	end
end

-- One coin request per step, spaced by legitGap(). Never click a coin when all pets already sit on it (the game would toggle them off).
-- One click = one pet: if the game is set to group select (Settings.PetsControl = 2) it is switched to single select only for this call.
local function legitSelect(coin)
	local okS, settings = pcall(function() return Library.Save.Get().Settings end)
	local group = okS and type(settings) == "table" and settings.PetsControl == 2
	if group then settings.PetsControl = 1 end
	pcall(Library.Signal.Fire, "Select Coin", coin)
	if group then
		task.wait(0.15)
		settings.PetsControl = 2
	end
end

if Library and Library.Signal and Library.Signal.Fired then
	pcall(function()
		table.insert(CoinManager.Connections, Library.Signal.Fired("Coin Selected"):Connect(function(cid)
			Legit.sel[tostring(cid)] = os.clock()
		end))
	end)
end

function PetController.LegitStep(locations)
	if Legit.paused or _G.RankTripBusy then return end
	if not (Library and Library.Signal and Library.Signal.Fire) then return end
	local pets = GetEquippedPets()
	local total = #pets
	if total == 0 then return end
	local origin = getRootPos()
	if not origin then return end

	local filter = makeFilter(locations)
	local now = os.clock()
	local used = 0

	for coin, a in pairs(assignments) do
		local release, penalize = false, false
		if not coin.Parent or not getPos(coin) then
			release = true
		elseif filter and not filter[coinLocation(coin)] then
			release = true
		else
			local hp = trackProgress(coin, a, now)
			if hp ~= nil and hp <= 0 then
				release = true
			elseif not a.accepted and Legit.hooked and now - a.firedAt > 2.5 then
				release, penalize = true, true
			elseif hp ~= nil then
				local limit = a.started and CONFIG.StuckTimeout or CONFIG.TravelGrace
				if now - a.lastProgress > limit then release, penalize = true, true end
			elseif now - a.assignedAt > CONFIG.MaxAssignTime then
				release, penalize = true, true
			end
		end
		if release then
			assignments[coin] = nil
			if penalize then CoinManager.Reject(coin, a.started and 1.5 or nil) end
		else
			used += math.max(#a.pets, a.fired)
		end
	end

	local skip = table.clone(assignments)
	for petId, m in pairs(manualPets) do
		local c = m.coin
		local hp = c.Parent and c:GetAttribute("Health")
		if now > m.untilT or not c.Parent or (hp ~= nil and hp <= 0) then
			manualPets[petId] = nil
		else
			used += 1
			skip[c] = true
		end
	end

	local free = total - used
	if free <= 0 or now < Legit.nextAt then return end

	local clicks = math.min(free, math.max(1, math.floor(tonumber(CONFIG.LegitPetsPerCoin) or 1)))

	local list = CoinManager.GetCoins(locations, origin, baseRadius(), skip)
	local mode = cfgMode()
	if mode == "Biggest" or mode == "Smallest" then
		for _, item in ipairs(list) do
			local hp = item.coin:GetAttribute("Health")
			if type(hp) == "number" and hp > (maxHp[item.coin] or 0) then maxHp[item.coin] = hp end
			item.size = maxHp[item.coin] or 0
		end
		local big = mode == "Biggest"
		table.sort(list, function(x, y)
			if x.size ~= y.size then
				if big then return x.size > y.size end
				return x.size < y.size
			end
			return x.dist < y.dist
		end)
	end

	local target, a
	if list[1] then
		target = list[1].coin
		a = {
			id = coinId(target),
			pets = {}, pending = {},
			accepted = false,
			assignedAt = now,
			lastHealth = target:GetAttribute("Health"),
			lastProgress = now,
			started = false,
			quiet = false,
			fired = clicks,
			firedAt = now,
		}
		assignments[target] = a
	elseif CONFIG.LegitJoinExtra == true then
		local bestScore
		for coin, as in pairs(assignments) do
			local hp = coin:GetAttribute("Health")
			local load = math.max(#as.pets, as.fired)
			if as.accepted and coin.Parent and hp and hp > 0 and load < CONFIG.MaxPetsPerCoin then
				local score = hp / (load + 1)
				if not bestScore or score > bestScore then target, a, bestScore = coin, as, score end
			end
		end
		if not target then return end
		clicks = 1
		a.fired = math.min(total, math.max(#a.pets, a.fired) + 1)
	else
		return
	end

	Legit.nextAt = now + legitGap() * clicks
	local id = a.id
	local group = used == 0 and clicks >= total and total > 1 and list[1] ~= nil
	task.spawn(function()
		for i = 1, group and 1 or clicks do
			if i > 1 then task.wait(legitGap() * 0.5) end
			if not Legit.on or assignments[target] ~= a then return end
			local t0 = os.clock()
			Legit.requested[id] = t0
			if group then
				pcall(Library.Signal.Fire, "Group Select Coin", target)
			else
				legitSelect(target)
			end
			while Legit.on and assignments[target] == a and (Legit.sel[id] or 0) < t0 and os.clock() - t0 < 1.5 do
				task.wait(0.03)
			end
			if (Legit.sel[id] or 0) < t0 then
				a.fired = math.max(#a.pets, a.fired - (clicks - i + 1))
				return
			end
		end
	end)
end

function PetController.HopStep(locations, force)
	local now = os.clock()
	if force then
		if now - Hop.lastForce < 0.05 then return end
		Hop.lastForce = now
	elseif now - Hop.lastRotate < math.max(0.05, tonumber(CONFIG.HopTime) or 0.3) then
		return
	end

	local origin = getRootPos()
	if not origin then return end
	local pets = GetEquippedPets()
	if #pets == 0 then return end
	if not remotesReady() then return end

	for petId, m in pairs(manualPets) do
		local c = m.coin
		local hp = c.Parent and c:GetAttribute("Health")
		if now > m.untilT or not c.Parent or (hp ~= nil and hp <= 0) then manualPets[petId] = nil end
	end
	local skip
	if next(manualPets) then
		skip = {}
		local rest = {}
		for _, m in pairs(manualPets) do skip[m.coin] = true end
		for _, p in ipairs(pets) do
			if not manualPets[p.id] then rest[#rest + 1] = p end
		end
		pets = rest
		if #pets == 0 then return end
	end

	local perCoin = math.max(1, math.floor(tonumber(CONFIG.PetsPerCoin) or 1))
	local want = math.max(1, math.floor(#pets / perCoin))

	local list = CoinManager.GetCoins(locations, origin, baseRadius(), skip)
	local okCoin = {}
	for _, item in ipairs(list) do okCoin[item.coin] = true end

	if not Hop.origin or (origin - Hop.origin).Magnitude > CONFIG.RejectMoveDist then
		Hop.slots, Hop.origin = {}, origin
	end

	local slots, used = {}, {}
	for i = 1, want do
		local c = Hop.slots[i]
		if c and okCoin[c] then slots[i] = c; used[c] = true end
	end
	local ni = 1
	for i = 1, want do
		if not slots[i] then
			while list[ni] and used[list[ni].coin] do ni += 1 end
			local item = list[ni]
			if not item then break end
			slots[i] = item.coin
			used[item.coin] = true
			ni += 1
		end
	end
	local pool = {}
	for i = 1, want do
		if slots[i] then pool[#pool + 1] = slots[i] end
	end
	if #pool == 0 then return end
	Hop.slots = pool

	if not force then
		Hop.lastRotate = now
		Hop.shift += 1
	end
	local C = #pool
	table.sort(pets, function(x, y) return x.id < y.id end)

	local old = assignments
	local plan, send = {}, {}
	for i, p in ipairs(pets) do
		local g = math.floor((i - 1) / perCoin)
		local coin = pool[(g + Hop.shift) % C + 1]
		plan[p.id] = coin
		local o = old[coin]
		local there = o and Hop.petCoin[p.id] == coin and (o.pending[p.id] or table.find(o.pets, p.id))
		if not there then
			local t = send[coin]
			if not t then t = {}; send[coin] = t end
			t[#t + 1] = p.id
		end
	end
	for id, coin in pairs(plan) do Hop.petCoin[id] = coin end

	local new = {}
	for _, coin in ipairs(pool) do
		local a = old[coin]
		if a then
			local keep = {}
			for _, id in ipairs(a.pets) do
				if plan[id] == coin then keep[#keep + 1] = id end
			end
			a.pets = keep
			for id in pairs(a.pending) do
				if plan[id] ~= coin then a.pending[id] = nil end
			end
		else
			a = {
				id = coinId(coin),
				pets = {}, pending = {},
				accepted = false,
				acceptedAt = now, assignedAt = now,
				lastHealth = coin:GetAttribute("Health"),
				lastProgress = now, started = false, quiet = false,
			}
		end
		new[coin] = a
	end
	assignments = new

	for coin, ids in pairs(send) do
		local a = new[coin]
		for _, id in ipairs(ids) do a.pending[id] = true end
		sendPets(coin, a, ids, false)
	end
end

--------------------------------------------------------------------------------
local AutoFarm = { Enabled = false, Location = nil }
local farmConnections = {}
local runId = 0

local function redistribute(loc)
	if CONFIG.Mode == "Hop" and not Legit.on then
		PetController.HopStep(loc, true)
	else
		PetController.Distribute(loc)
	end
end

local function loop(id, key, fn)
	task.spawn(function()
		while AutoFarm.Enabled and runId == id do
			pcall(fn)
			task.wait(math.max(0.01, tonumber(CONFIG[key]) or 0.2))
		end
	end)
end

function AutoFarm.Start(locations)
	if AutoFarm.Enabled then return end
	AutoFarm.Enabled = true
	AutoFarm.Location = locations
	runId += 1
	local id = runId
	PetController.Reset()
	learnNotified = false

	loop(id, "LoopInterval", function()
		PetController.Distribute(AutoFarm.Location)
	end)
	loop(id, "HitInterval", hitAll)

	local pending = false
	local function quick()
		if pending then return end
		pending = true
		task.defer(function()
			pending = false
			if AutoFarm.Enabled and runId == id then
				pcall(redistribute, AutoFarm.Location)
			end
		end)
	end
	table.insert(farmConnections, RunService.Heartbeat:Connect(function()
		if CONFIG.Mode ~= "Hop" or Legit.on then return end
		pcall(PetController.HopStep, AutoFarm.Location)
	end))
	table.insert(farmConnections, CoinsFolder.ChildRemoved:Connect(function(c)
		if assignments[c] then assignments[c] = nil end
		quick()
	end))
	table.insert(farmConnections, CoinsFolder.ChildAdded:Connect(function()
		task.delay(0.1, quick)
		task.delay(0.5, quick)
		task.delay(1.2, quick)
	end))
	local lastPos = getRootPos()
	table.insert(farmConnections, RunService.Heartbeat:Connect(function()
		local p = getRootPos()
		if p and lastPos and (p - lastPos).Magnitude > CONFIG.RejectMoveDist then quick() end
		if p then lastPos = p end
	end))
	table.insert(farmConnections, RunService.Heartbeat:Connect(function()
		if not CONFIG.FastRelease then return end
		local freed = false
		for coin, a in pairs(assignments) do
			local hp = coin:GetAttribute("Health")
			if hp ~= nil and hp <= 0 and a.accepted then
				assignments[coin] = nil
				freed = true
			end
		end
		if freed then quick() end
	end))
	if Library then
		pcall(function()
			local ev = findRemote(Library.Network.Fired, "_remoteEvent", "RemoteEvent", "Remove Coin")
			if not ev then return end
			table.insert(farmConnections, ev.OnClientEvent:Connect(function(cid)
				for coin, a in pairs(assignments) do
					if a.id == tostring(cid) then assignments[coin] = nil end
				end
				quick()
			end))
		end)
	end
end

function AutoFarm.Stop()
	AutoFarm.Enabled = false
	runId += 1
	PetController.Reset()
	for _, c in ipairs(farmConnections) do c:Disconnect() end
	table.clear(farmConnections)
end

function AutoFarm.SetLocation(locations)
	AutoFarm.Location = locations
end

function AutoFarm.SetLegit(on)
	Legit.on = on and true or false
end

function AutoFarm.IsLegit()
	return Legit.on
end

function AutoFarm.Restart()
	if not AutoFarm.Enabled then return end
	if Legit.on then
		pcall(redistribute, AutoFarm.Location)
		return
	end
	local loc = AutoFarm.Location
	AutoFarm.Stop()
	table.clear(CoinManager.Rejected)
	local ok = pcall(AutoFarm.Start, loc)
	if not ok then
		AutoFarm.Enabled = false
		task.wait(0.5)
		pcall(AutoFarm.Start, loc)
	end
end

function AutoFarm.SetCoinTypes(types)
	local groups, n = {}, 0
	local function add(entry)
		local name = (tostring(entry):gsub("^%s*[Aa][Ll][Ll]%s*:%s*", ""))
		name = name:match("^%s*(.-)%s*$")
		if name == "" then return end
		local mapped = CATEGORY_GROUP[name:lower()]
		local key = normKey(mapped or name)
		if key == normKey("Chests") then
			for _, sz in ipairs({ "Small Chests", "Medium Chests", "Large Chests" }) do
				groups[normKey(sz)] = true
			end
		else
			groups[key] = true
		end
		n += 1
	end

	if type(types) == "table" then
		for k, v in pairs(types) do
			if type(k) == "number" then
				add(v)
			elseif v then
				add(k)
			end
		end
	elseif type(types) == "string" and types ~= "" then
		add(types)
	end

	TypeFilter.groups = (n > 0) and groups or nil
end

function AutoFarm.OnManualJoin(cid, pets)
	if type(pets) == "table" and AutoFarm.GingerJoined and AutoFarm.GingerJoined(cid, pets) then return end
	if not AutoFarm.Enabled or type(pets) ~= "table" then return end
	cid = tostring(cid)
	local petSet, any = {}, false
	for _, id in pairs(pets) do petSet[tostring(id)] = true; any = true end
	if not any then return end

	local target
	for coin in pairs(CoinManager.AllCoins) do
		if coinId(coin) == cid then target = coin break end
	end
	if Legit.on and target and Legit.requested[cid] and os.clock() - Legit.requested[cid] < 8 then
		local a = assignments[target]
		if a then
			local now = os.clock()
			local have = {}
			for _, id in ipairs(a.pets) do have[id] = true end
			for id in pairs(petSet) do
				if not have[id] then a.pets[#a.pets + 1] = id end
			end
			if not a.accepted then
				a.accepted = true
				a.acceptedAt = now
				a.lastProgress = now
				a.lastHealth = target:GetAttribute("Health")
			end
			return
		end
	end
	local holdUntil = os.clock() + (tonumber(CONFIG.ManualHold) or 20)
	for coin, a in pairs(assignments) do
		if coin ~= target then
			local keep = {}
			for _, id in ipairs(a.pets) do
				if not petSet[id] then keep[#keep + 1] = id end
			end
			a.pets = keep
			for id in pairs(petSet) do a.pending[id] = nil end
			if #a.pets == 0 and next(a.pending) == nil then assignments[coin] = nil end
		end
	end
	if target then
		for id in pairs(petSet) do manualPets[id] = { coin = target, untilT = holdUntil } end
	end
	task.defer(function()
		if AutoFarm.Enabled then pcall(redistribute, AutoFarm.Location) end
	end)
end

_G.PetsManualJoin = function(...)
	local af = _G.PetTools and _G.PetTools.AutoFarm
	if af and af.OnManualJoin then af.OnManualJoin(...) end
end
if hookmetamethod and getnamecallmethod and newcclosure and checkcaller and not _G.PetsManualHooked then
	_G.PetsManualHooked = true
	local oldNC
	oldNC = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
		if getnamecallmethod() == "InvokeServer" and not checkcaller() then
			local a, b = ...
			if type(a) == "string" and tonumber(a) and type(b) == "table"
				and type(b[1]) == "string" and string.sub(b[1], 1, 2) == "id"
			then
				local h = _G.PetsManualJoin
				if h then task.defer(h, a, table.clone(b)) end
			end
		end
		return oldNC(self, ...)
	end))
end

function AutoFarm.SetMode(mode)
	CONFIG.Mode = mode
	table.clear(lastHop)
	if AutoFarm.Enabled then AutoFarm.Restart() end
end

-- 5. SAFE FARM: auto-farm from under the ground
local SAFE_NAME = "SafeTPBox_Farm"
local Safe = {
	Enabled = false, Gen = 0, Conns = {},
	Box = nil, Info = nil, Anchor = nil, Loc = nil,
	Saved = setmetatable({}, { __mode = "k" }),
}
for _, o in ipairs(Workspace:GetChildren()) do
	if o.Name == SAFE_NAME then pcall(function() o:Destroy() end) end
end

local function getRoot()
	local ch = LocalPlayer.Character
	return ch and ch:FindFirstChild("HumanoidRootPart")
end

local function safeFootOffset()
	local ch = LocalPlayer.Character
	local hum = ch and ch:FindFirstChildOfClass("Humanoid")
	local root = ch and ch:FindFirstChild("HumanoidRootPart")
	local off = 3
	if hum and root then
		off = hum.HipHeight + root.Size.Y / 2
		local ok, bbCF, bbSize = pcall(function() return ch:GetBoundingBox() end)
		if ok and bbCF and bbSize then
			local viaBox = root.Position.Y - (bbCF.Position.Y - bbSize.Y / 2)
			if viaBox > off and viaBox < 12 then off = viaBox end
		end
	end
	return off
end

local function safeRelease()
	for d, was in pairs(Safe.Saved) do
		if d.Parent then pcall(function() d.CanCollide = was end) end
		Safe.Saved[d] = nil
	end
end

local function safeDestroyBox()
	if Safe.Box then pcall(function() Safe.Box:Destroy() end) end
	Safe.Box, Safe.Info = nil, nil
end

local function safeBuildBox(pos)
	local foot = safeFootOffset()
	local S, H, T = CONFIG.SafeSize, CONFIG.SafeHeight, CONFIG.SafeThick
	local floorTop = pos.Y - foot - 0.2
	local i = Safe.Info
	if Safe.Box and Safe.Box.Parent and i and i.cx == pos.X and i.cz == pos.Z and math.abs(i.floorTop - floorTop) < 0.75 then
		return
	end
	safeDestroyBox()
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
		p.Parent = parent or Workspace
		return p
	end
	local W = S + 2 * T
	local midY = floorTop + H / 2
	local floor = mk(SAFE_NAME, Vector3.new(W, T, W), Vector3.new(cx, floorTop - T / 2, cz))
	mk("Ceiling", Vector3.new(W, T, W), Vector3.new(cx, floorTop + H + T / 2, cz), floor)
	mk("WallPX", Vector3.new(T, H, W), Vector3.new(cx + S / 2 + T / 2, midY, cz), floor)
	mk("WallNX", Vector3.new(T, H, W), Vector3.new(cx - S / 2 - T / 2, midY, cz), floor)
	mk("WallPZ", Vector3.new(W, H, T), Vector3.new(cx, midY, cz + S / 2 + T / 2), floor)
	mk("WallNZ", Vector3.new(W, H, T), Vector3.new(cx, midY, cz - S / 2 - T / 2), floor)
	Safe.Box = floor
	Safe.Info = { cx = cx, cz = cz, floorTop = floorTop, foot = foot }
end

local function safeStanding(pos)
	local i = Safe.Info
	if not (Safe.Box and Safe.Box.Parent and i) then return false end
	local h = CONFIG.SafeSize / 2
	return math.abs(pos.X - i.cx) <= h and math.abs(pos.Z - i.cz) <= h
		and pos.Y >= i.floorTop and pos.Y <= i.floorTop + CONFIG.SafeHeight
end

local function safePickAnchor(locations)
	local filter = makeFilter(locations)
	local byLoc = {}
	for coin in pairs(CoinManager.AllCoins) do
		if coin.Parent then
			local loc = coinLocation(coin)
			if not filter or filter[loc] then
				local pos = getPos(coin)
				if pos then
					local e = byLoc[loc]
					if not e then e = { n = 0, sum = Vector3.zero, list = {} }; byLoc[loc] = e end
					e.n += 1
					e.sum += pos
					e.list[#e.list + 1] = pos
				end
			end
		end
	end
	local bestLoc, best
	for loc, e in pairs(byLoc) do
		if not best or e.n > best.n then bestLoc, best = loc, e end
	end
	if not best then return nil end
	local c = best.sum / best.n
	local near, nd
	for _, pos in ipairs(best.list) do
		local d = ((pos.X - c.X) ^ 2 + (pos.Z - c.Z) ^ 2)
		if not nd or d < nd then near, nd = pos, d end
	end
	return near + Vector3.new(0, 3, 0), bestLoc
end

local function safeGoTo(anchor, depth)
	local root = getRoot()
	if not root then return false end
	local low = anchor - Vector3.new(0, depth or CONFIG.SafeDepth, 0)
	safeBuildBox(low)
	root.CFrame = CFrame.new(low) * root.CFrame.Rotation
	pcall(function()
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end)
	return true
end

local function safeNoclip()
	if not (Safe.Enabled and Safe.Box) or (_G.RankTripBusy and not _G.GingerBusy) then return end
	local ch = LocalPlayer.Character
	if not ch then return end
	for _, d in ipairs(ch:GetDescendants()) do
		if d:IsA("BasePart") then
			if Safe.Saved[d] == nil then Safe.Saved[d] = d.CanCollide end
			if d.CanCollide then d.CanCollide = false end
		end
	end
end

local function safeHold()
	if _G.RankTripBusy and not _G.GingerBusy then safeRelease() return end
	safeNoclip()
	local i = Safe.Info
	local root = getRoot()
	if not (Safe.Enabled and i and Safe.Box and Safe.Box.Parent and root) then return end
	local p = root.Position
	local half = CONFIG.SafeSize / 2
	local dx, dz = p.X - i.cx, p.Z - i.cz
	local ceilY = i.floorTop + CONFIG.SafeHeight
	if math.abs(dx) > half + 8 or math.abs(dz) > half + 8 or p.Y < i.floorTop - 8 or p.Y > ceilY + 8 then
		safeRelease()
		return
	end
	local lim = half - 1.5
	local nx, nz = math.clamp(dx, -lim, lim), math.clamp(dz, -lim, lim)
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
end

function AutoFarm.IsSafe()
	return Safe.Enabled
end

function AutoFarm.GetAnchor(locations)
	local anchor, loc = safePickAnchor(locations)
	return anchor, loc
end

function AutoFarm.SafeStart(locations)
	if Safe.Enabled then
		AutoFarm.Location = locations
		return
	end
	Safe.Enabled = true
	Safe.Gen += 1
	local gen = Safe.Gen
	Safe.Anchor, Safe.Loc = nil, nil

	AutoFarm.Stop()
	Legit.on = false
	AutoFarm.Start(locations)

	table.insert(Safe.Conns, RunService.Stepped:Connect(safeNoclip))
	table.insert(Safe.Conns, RunService.Heartbeat:Connect(function()
		pcall(safeHold)
	end))

	task.spawn(function()
		while Safe.Enabled and Safe.Gen == gen do
			pcall(function()
				local root = getRoot()
				if not root or _G.RankTripBusy then return end
				local filter = makeFilter(AutoFarm.Location)
				local locChanged = Safe.Loc ~= nil and filter ~= nil and not filter[Safe.Loc]
				if Safe.Anchor and not locChanged and safeStanding(root.Position) then return end
				local anchor, loc = safePickAnchor(AutoFarm.Location)
				if not anchor then return end
				Safe.Anchor, Safe.Loc = anchor, loc
				safeGoTo(anchor)
				task.defer(function()
					if AutoFarm.Enabled and Safe.Enabled then pcall(redistribute, AutoFarm.Location) end
				end)
			end)
			task.wait(math.max(0.1, tonumber(CONFIG.SafeCheck) or 0.5))
		end
	end)
end

function AutoFarm.SafeStop(keepDown)
	if not Safe.Enabled then return end
	Safe.Enabled = false
	Safe.Gen += 1
	AutoFarm.Stop()
	for _, c in ipairs(Safe.Conns) do c:Disconnect() end
	table.clear(Safe.Conns)
	local root = getRoot()
	if not keepDown and root and Safe.Anchor and safeStanding(root.Position) then
		root.CFrame = CFrame.new(Safe.Anchor) * root.CFrame.Rotation
		pcall(function()
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end)
	end
	safeRelease()
	if not keepDown then
		safeDestroyBox()
		Safe.Anchor, Safe.Loc = nil, nil
	end
end

-- Lifts the player out of the farm box before it is removed (the box can outlive Safe.Enabled after a chest trip)
function AutoFarm.SafeLift()
	if Safe.Enabled then
		AutoFarm.SafeStop()
		return
	end
	local root = getRoot()
	if root and Safe.Anchor and safeStanding(root.Position) then
		root.CFrame = CFrame.new(Safe.Anchor) * root.CFrame.Rotation
		root.AssemblyLinearVelocity = Vector3.zero
	end
	safeRelease()
	safeDestroyBox()
	Safe.Anchor, Safe.Loc = nil, nil
end

-- 6. LEGIT EGG TRIP (only while Legit farm is on)
local LegitEgg = { on = false, egg = nil, amount = 1, token = 0, status = "Off", opened = 0, retryAt = {} }

do
	local PathfindingService = game:GetService("PathfindingService")
	local teleportFn, teleportFnSearched = nil, false

	local function timed(sec, fn, ...)
		local args, res = table.pack(...), nil
		task.spawn(function()
			res = table.pack(pcall(fn, table.unpack(args, 1, args.n)))
		end)
		local t0 = os.clock()
		while not res and os.clock() - t0 < sec do task.wait(0.05) end
		return res or table.pack(false, "timeout")
	end

	local function charParts()
		local ch = LocalPlayer.Character
		local hum = ch and ch:FindFirstChildOfClass("Humanoid")
		local root = ch and ch:FindFirstChild("HumanoidRootPart")
		if hum and root and hum.Health > 0 then return hum, root end
		return nil
	end

	local function flat(a, b)
		return Vector2.new(a.X - b.X, a.Z - b.Z).Magnitude
	end

	local function eggDef(egg)
		local ok, d = pcall(function() return Library.Directory.Eggs[egg] end)
		return ok and type(d) == "table" and d or nil
	end

	local function balanceOf(currency)
		local ok, v = pcall(function()
			local save = Library.Save.Get()
			if not save then return nil end
			local d = Library.Directory.Currency and Library.Directory.Currency[currency]
			if Library.Shared.IsHardcore and d and d.HardcoreSeparate then
				return (save.HardcoreCurrency and save.HardcoreCurrency[currency]) or 0
			end
			return save[currency] or 0
		end)
		return ok and tonumber(v) or nil
	end

	local function costOf(def)
		local hc = false
		pcall(function() hc = Library.Shared.IsHardcore and true or false end)
		return tonumber(hc and def.hardcoreCost or def.cost)
	end

	local function moneyInfo(egg)
		local def = eggDef(egg)
		if not def then return nil, nil end
		return costOf(def), balanceOf(def.currency)
	end

	local function pickAmount(egg, want)
		local cost, have = moneyInfo(egg)
		if not (cost and have) then return want end
		for _, m in ipairs({ 8, 3, 1 }) do
			if m <= want and have >= cost * m then return m end
		end
		return nil
	end

	local function findEggCenter(egg)
		local roots = {}
		local okM, map = pcall(function() return Library.WorldCmds.GetMap() end)
		if okM and typeof(map) == "Instance" then roots[#roots + 1] = map end
		local legacy = Workspace:FindFirstChild("__MAP")
		if legacy and legacy ~= map then roots[#roots + 1] = legacy end
		local origin = getRootPos()
		local best, bestD
		for _, r in ipairs(roots) do
			local n = 0
			for _, d in ipairs(r:GetDescendants()) do
				n += 1
				if n % 4000 == 0 then task.wait() end
				if d:GetAttribute("ID") == egg then
					local c = d:FindFirstChild("Center")
					if c and c:IsA("BasePart") then
						local dist = origin and (c.Position - origin).Magnitude or 0
						if not bestD or dist < bestD then best, bestD = c, dist end
					end
				end
			end
			if best then break end
		end
		return best
	end

	-- The game has no "teleport me" remote: its Teleport LocalScript moves the character to the area's teleport pad
	-- and then tells the server with the "Performed Teleport" remote. The same steps are repeated here.
	local function padOf(area)
		local okM, map = pcall(Library.WorldCmds.GetMap)
		if not (okM and typeof(map) == "Instance") then return nil end
		local tps = map:FindFirstChild("Teleports")
		return tps and tps:FindFirstChild(area)
	end

	local function canAct()
		local oe = Library.Variables.OpeningEgg
		if oe and oe > 0 then return false end
		local ok, res = pcall(Library.WorldCmds.CanDoAction)
		return not (ok and res == false)
	end

	local function areaUsable(area)
		local a = Library.Directory.Areas[area]
		if not a then return false end
		local WC = Library.WorldCmds
		local ok, res = pcall(function() return WC.HasAccess(a.world) and WC.HasArea(area) and WC.HasTeleport(area) end)
		return ok and res and true or false
	end

	-- WC.Load asks the server via Library.Network.Invoke("Request World"), and from an executor that call
	-- fails (Load returns false at once). For this one request a direct remote call is substituted.
	local function loadWorld(world, finalCF)
		local request = findRemote(Library.Network.Invoke, "_remoteFunction", "RemoteFunction", "Request World")
		if not request then
			return false
		end
		local load = Library.WorldCmds.Load
		local getUps = (debug and debug.getupvalues) or getupvalues
		local setUp = (debug and debug.setupvalue) or setupvalue
		if not (getUps and setUp) then
			return false
		end

		-- patch the Network module only inside Load itself, the rest of the game does not see it
		local swapped, count = {}, 0
		local okUps, ups = pcall(getUps, load)
		for index, value in pairs(okUps and ups or {}) do
			local okI, invoke = pcall(function() return type(value) == "table" and value.Invoke end)
			if okI and type(invoke) == "function" then
				local proxy = setmetatable({
					Invoke = function(name, ...)
						if name ~= "Request World" then return invoke(name, ...) end
						local res = table.pack(request:InvokeServer(...))
						return table.unpack(res, 1, res.n)
					end,
				}, { __index = value })
				if pcall(setUp, load, index, proxy) then
					swapped[index] = value
					count += 1
				end
			end
		end

		local ok, res = pcall(load, world, nil, finalCF)
		for index, value in pairs(swapped) do pcall(setUp, load, index, value) end
		if not ok then Library.Variables.LoadingWorld = false end
		return ok and res and true or false
	end

	-- Server Hop = no artificial delays in any teleport mode (_G.GingerNoDelay = false restores them)
	local function hopFast()
		return _G.GingerNoDelay ~= false
	end

	local function hopQuick()
		return hopFast() and (_G.GingerSweeping or (_G.GingerHopOn and _G.GingerHopOn())) and true or false
	end

	local function changeWorld(area, world)
		local function there()
			local ok, w = pcall(Library.WorldCmds.Get)
			return ok and w == world and padOf(area) ~= nil and not Library.Variables.Teleporting
		end
		local function waitThere(sec)
			local t0 = os.clock()
			while not there() and os.clock() - t0 < sec do task.wait(_G.GingerSweeping and hopFast() and 0 or 0.2) end
			return there()
		end
		Library.Variables.Teleporting = false

		Library.Variables.Teleporting = false
		local gui = Library.GUI and Library.GUI.Teleport
		local btn = gui and gui.Holder and gui.Holder:FindFirstChild(area)
		if btn and firesignal then
			pcall(firesignal, btn.Activated)
			if waitThere(25) then return true end
		end
		if getsenv then
			for _, d in ipairs(LocalPlayer.PlayerScripts:GetDescendants()) do
				if d.Name == "Teleport" and (d:IsA("LocalScript") or d:IsA("ModuleScript")) then
					local ok, senv = pcall(getsenv, d)
					if ok and type(senv) == "table" and type(senv.Teleport) == "function" then
						local r = timed(40, senv.Teleport, area)
						if waitThere(5) then return true end
						break
					end
				end
			end
		end

		return false
	end

	local function doTeleport(area)
		local WC = Library.WorldCmds
		local a = Library.Directory.Areas[area]
		local loaded = false
		if WC.Get() ~= a.world then
			if changeWorld(area, a.world) then
				-- the game may leave the player at the first area of the world: then move to the target at once
				local target, _, root = padOf(area), charParts()
				if target and root and (root.Position - target.Position).Magnitude < 60 then return true end
			else
				Library.Variables.Teleporting = true
				if not loadWorld(a.world) then return false, "world failed to load" end
			end
			Library.Variables.Teleporting = true
			loaded = true
		end
		local pad = padOf(area)
		if not pad then return false, "no teleport pad for the area" end
		local hum, root = charParts()
		if not hum then return false, "character not ready" end
		local remote = findRemote(Library.Network.Fire, "_remoteEvent", "RemoteEvent", "Performed Teleport")
		if not remote then return false, "Performed Teleport remote not found" end
		pcall(Library.Signal.Fire, "Teleporting")
		-- right after a world change there is no pause at the first area
		local quick = hopQuick()
		if not (loaded or quick) then task.wait(0.25) end
		local cf = pad.CFrame
		root.Parent:PivotTo(cf + cf.UpVector * (hum.HipHeight + root.Size.Y / 2))
		remote:FireServer(area)
		task.wait(quick and 0 or 0.25)
		return true
	end

	local function teleportByPad(area, alive)
		if not (Library and area and Library.Directory and Library.Directory.Areas) then return false, "no library" end
		if not areaUsable(area) then return false, "area not available" end
		local lastErr = "unknown"
		for _ = 1, 3 do
			local w0 = os.clock()
			while alive() and (Library.Variables.Teleporting or not canAct()) and os.clock() - w0 < 20 do task.wait(0.1) end
			if not alive() then return false, "stopped" end
			if not Library.Variables.Teleporting then
				Library.Variables.Teleporting = true
				local okCall, ok, err = pcall(doTeleport, area)
				Library.Variables.Teleporting = false
				if okCall and ok then
					task.wait(hopQuick() and 0 or (_G.GingerSweeping and 0.05 or 0.5))
					return true
				end
				lastErr = tostring(okCall and err or ok)
			end
			task.wait(1)
		end
		return false, lastErr
	end

	local function firstArea(world)
		local gui = Library.GUI and Library.GUI.Teleport
		local holder = gui and gui.Holder
		if not holder then return nil end
		local best, bestOrder
		for _, b in ipairs(holder:GetChildren()) do
			if b:IsA("GuiButton") then
				local a = Library.Directory.Areas[b.Name]
				if a and a.world == world and areaUsable(b.Name) and (not bestOrder or b.LayoutOrder < bestOrder) then
					best, bestOrder = b.Name, b.LayoutOrder
				end
			end
		end
		return best
	end

	-- ===== worlds without a teleport (Christmas Event): reached by the cannon at spawn =====
	-- a cannon is named after its destination world
	local function cannonArea(world)
		local WC = Library.WorldCmds
		for name, a in pairs(Library.Directory.Areas) do
			if a.world == world and Library.Directory.Worlds[world] then
				local ok, res = pcall(function()
					return WC.HasAccess(world) and WC.HasArea(name) and not WC.HasTeleport(name)
				end)
				if ok and res then return name end
			end
		end
		return nil
	end

	local legitWalk

	local function goByCannon(world, alive)
		local WC = Library.WorldCmds
		local function arrived() return WC.Get() == world and not Library.Variables.UsingCannon end
		if arrived() then return true end
		if WC.Get() ~= "Spawn" then
			local pad = firstArea("Spawn")
			if not pad then return false, "no teleport to Spawn" end
			local ok, why = teleportByPad(pad, alive)
			if not ok then return false, why end
		end
		local net = Library.Network
		local request = findRemote(net.Invoke, "_remoteFunction", "RemoteFunction", "Request Cannon Launch")
		local fire = findRemote(net.Fire, "_remoteEvent", "RemoteEvent", "Cannon Fire")
		if not (request and fire) then return false, "cannon remotes not found" end

		local lastErr = "cannon did not work"
		for attempt = 1, 3 do
			local t0 = os.clock()
			while alive() and not canAct() and os.clock() - t0 < 20 do task.wait(0.1) end
			if not alive() then return false, "stopped" end
			local okM, map = pcall(WC.GetMap)
			local folder = okM and typeof(map) == "Instance" and map:WaitForChild("Cannons", 10)
			local cannon = folder and folder:WaitForChild(world, 10)
			if not cannon then return false, "cannon not found" end
			local _, root = charParts()
			if not root then return false, "character not ready" end
			-- legit mode: use the game teleporter to the area closest to the cannon, then walk
			if _G.GingerMode and _G.GingerMode() == "legit" and (root.Position - cannon.Position).Magnitude > 80 then
				local best, bestD = nil, (root.Position - cannon.Position).Magnitude
				for name, a in pairs(Library.Directory.Areas) do
					local pad = a.world == "Spawn" and areaUsable(name) and padOf(name)
					if pad then
						local d = (pad.Position - cannon.Position).Magnitude
						if d < bestD then best, bestD = name, d end
					end
				end
				if best then
					local ok, why = teleportByPad(best, alive)
					if not ok then return false, why end
					_, root = charParts()
					if not root then return false, "character not ready" end
				end
			end
			local walked = false
			if _G.GingerMode and _G.GingerMode() == "legit" then
				walked = legitWalk(cannon.Position, function() return alive() and not Library.Variables.UsingCannon end)
					or Library.Variables.UsingCannon
			end
			-- legit mode never pivots: retry the walk on the next attempt
			if not walked and not arrived() and _G.GingerMode and _G.GingerMode() == "legit"
				and (root.Position - cannon.Position).Magnitude > 25 then
				lastErr = "could not walk to the cannon"
				task.wait(1)
				continue
			end
			if not walked and not arrived() and not (_G.GingerMode and _G.GingerMode() == "legit") then
				root.Parent:PivotTo(cannon.CFrame + Vector3.new(0, cannon.Size.Y / 2 + 3, 0))
				root.AssemblyLinearVelocity = Vector3.zero
			end
			task.wait(0.7)

			if not Library.Variables.UsingCannon then
				local res = timed(10, request.InvokeServer, request, world)
				if res[1] and res[2] then
					pcall(fire.FireServer, fire, WC.Get(), world)
					task.wait(1.3)
					loadWorld(world, cannon:GetAttribute("FinalPosition"))
				else
					lastErr = "server refused: " .. tostring(res[3] or res[2])
				end
			end

			local t1 = os.clock()
			while not arrived() and os.clock() - t1 < 15 do task.wait(0.1) end
			if arrived() then
				return true
			end
			task.wait(2)
		end
		return false, lastErr
	end

	local function teleportToArea(area, alive)
		local a = area and Library and Library.Directory and Library.Directory.Areas and Library.Directory.Areas[area]
		if a and not areaUsable(area) and cannonArea(a.world) then
			return goByCannon(a.world, alive)
		end
		return teleportByPad(area, alive)
	end

	local walk = { epoch = 0 }
	local UserInputService = game:GetService("UserInputService")
	local controls
	pcall(function()
		controls = require(LocalPlayer.PlayerScripts:WaitForChild("PlayerModule", 5)):GetControls()
	end)

	local scriptJumpUntil = 0

	local function userIsMoving()
		if controls then
			local ok, v = pcall(controls.GetMoveVector, controls)
			if ok and v and v.Magnitude > 0.2 then return true end
		end
		if UserInputService:GetFocusedTextBox() then return false end
		for _, key in ipairs({ Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D,
			Enum.KeyCode.Up, Enum.KeyCode.Down, Enum.KeyCode.Space }) do
			local scripted = key == Enum.KeyCode.Space and os.clock() < scriptJumpUntil
			if not scripted and UserInputService:IsKeyDown(key) then return true end
		end
		return false
	end

	local function stopWalking()
		local hum, root = charParts()
		if hum and root then pcall(function() hum:MoveTo(root.Position) end) end
	end

	function AutoFarm.WalkEpoch()
		return walk.epoch
	end

	function AutoFarm.WalkAborted(epoch)
		return epoch ~= walk.epoch
	end

	function AutoFarm.NewCommand()
		walk.epoch += 1
		stopWalking()
	end

	local function standPoint(center)
		local origin = getRootPos() or center.Position
		local away = (origin - center.Position) * Vector3.new(1, 0, 1)
		away = away.Magnitude > 0.1 and away.Unit or Vector3.new(0, 0, 1)
		local p = center.Position + away * (tonumber(CONFIG.LegitEggStandDist) or 6)
		local ignore = { LocalPlayer.Character, CoinsFolder }
		if PetsFolder then ignore[#ignore + 1] = PetsFolder end
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = ignore
		local hit = Workspace:Raycast(p + Vector3.new(0, 8, 0), Vector3.new(0, -40, 0), params)
		local y = hit and (hit.Position.Y + safeFootOffset()) or (center.Position.Y - 1)
		return Vector3.new(p.X, y, p.Z)
	end

	local function rayParams()
		local ignore = { LocalPlayer.Character, CoinsFolder }
		if PetsFolder then ignore[#ignore + 1] = PetsFolder end
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = ignore
		params.RespectCanCollide = true
		return params
	end

	local function jumpHeightOf(hum)
		local ok, h = pcall(function()
			if hum.UseJumpPower then return hum.JumpPower ^ 2 / (2 * Workspace.Gravity) end
			return hum.JumpHeight
		end)
		return ok and tonumber(h) or 7
	end

	local function obstacle(hum, root, goal)
		local dir = (goal - root.Position) * Vector3.new(1, 0, 1)
		if dir.Magnitude < 1 then return nil end
		dir = dir.Unit
		local params = rayParams()
		local feet = root.Position.Y - (hum.HipHeight + root.Size.Y / 2)
		local side = Vector3.new(-dir.Z, 0, dir.X) * 0.9
		local function hitAt(height)
			local from = Vector3.new(root.Position.X, feet + height, root.Position.Z)
			for _, offset in ipairs({ Vector3.zero, side, -side }) do
				local hit = Workspace:Raycast(from + offset, dir * 4, params)
				if hit and hit.Normal.Y < 0.6 then return true end
			end
			return false
		end
		if not (hitAt(0.6) or hitAt(2)) then return nil end
		if hitAt(math.max(3, jumpHeightOf(hum) * 0.85 + 1)) then return "high" end
		return "low"
	end

	local function freerSide(root, dir, flip)
		local params = rayParams()
		local sides = {}
		for _, sgn in ipairs({ 1, -1 }) do
			local aside = Vector3.new(-dir.Z, 0, dir.X) * sgn
			local hit = Workspace:Raycast(root.Position, aside * 12, params)
			sides[#sides + 1] = { dir = aside, free = hit and hit.Distance or 12 }
		end
		table.sort(sides, function(a, b) return a.free > b.free end)
		local pick = sides[1]
		if flip and sides[2].free >= 3 then pick = sides[2] end
		return pick.dir, pick.free
	end

	local PATH_AGENTS = {
		{ AgentRadius = 2.5, AgentHeight = 5, AgentCanJump = true, WaypointSpacing = 4 },
		{ AgentRadius = 1.5, AgentHeight = 5, AgentCanJump = true, WaypointSpacing = 4 },
		{ AgentRadius = 0.8, AgentHeight = 4, AgentCanJump = true, WaypointSpacing = 3 },
	}

	local function computePath(from, to, firstAgent)
		for i = firstAgent or 1, #PATH_AGENTS do
			local path = PathfindingService:CreatePath(PATH_AGENTS[i])
			local ok = pcall(path.ComputeAsync, path, from, to)
			if ok and path.Status == Enum.PathStatus.Success then
				return path:GetWaypoints()
			end
		end
		return nil
	end

	local function nearbyPath(root, target)
		local params = rayParams()
		for _, r in ipairs({ 8, 16 }) do
			for i = 0, 7 do
				local ang = i * math.pi / 4
				local p = target + Vector3.new(math.cos(ang) * r, 0, math.sin(ang) * r)
				local hit = Workspace:Raycast(p + Vector3.new(0, 25, 0), Vector3.new(0, -70, 0), params)
				if hit then
					local pts = computePath(root.Position, hit.Position + Vector3.new(0, 3, 0), 2)
					if pts then return pts end
				end
			end
		end
		return nil
	end

	local function jump(hum)
		if hum.Sit then hum.Sit = false end
		if hum.FloorMaterial == Enum.Material.Air then return end
		hum.Jump = true
		pcall(hum.ChangeState, hum, Enum.HumanoidStateType.Jumping)
	end

	local function freeDistance(hum, root, dir, maxDist)
		local params = rayParams()
		local feet = root.Position.Y - (hum.HipHeight + root.Size.Y / 2)
		local free = maxDist
		for _, h in ipairs({ 1, 3.5 }) do
			local from = Vector3.new(root.Position.X, feet + h, root.Position.Z)
			local hit = Workspace:Raycast(from, dir * maxDist, params)
			if hit and hit.Normal.Y < 0.6 and hit.Distance < free then free = hit.Distance end
		end
		return free
	end

	local function openDirection(hum, root, avoid)
		local best, bestScore = Vector3.new(0, 0, 1), -1
		local base = math.random() * math.pi * 2
		for i = 0, 11 do
			local ang = base + i * math.pi / 6
			local d = Vector3.new(math.cos(ang), 0, math.sin(ang))
			local score = freeDistance(hum, root, d, 14)
			if avoid and d:Dot(avoid) > 0.9 then score *= 0.5 end
			score += math.random() * 2
			if score > bestScore then best, bestScore = d, score end
		end
		return best
	end

	local function maneuver(dir, duration, jumpEvery, alive)
		local t0, lastJump = os.clock(), 0
		while alive() and os.clock() - t0 < duration do
			local hum, root = charParts()
			if not hum then return false end
			hum:MoveTo(root.Position + dir * 8)
			local now = os.clock()
			if jumpEvery and now - lastJump >= jumpEvery then
				jump(hum)
				lastJump = now
			end
			RunService.Heartbeat:Wait()
		end
		return true
	end

	local function onHover()
		return Library.Variables.UsingHoverboard and true or false
	end

	local function setHover(on)
		if onHover() == on then return true end
		local ok, button = pcall(function() return Library.GUI.Main.Tools.Hoverboard end)
		if ok and button and firesignal then
			pcall(firesignal, button.Activated)
		end
		local t0 = os.clock()
		while onHover() ~= on and os.clock() - t0 < 1 do task.wait(0.05) end
		if onHover() ~= on and getsenv then
			pcall(function()
				getsenv(LocalPlayer.PlayerScripts.Scripts.Game.Hoverboard).Toggle()
			end)
		end
		task.wait(0.3)
		return onHover() == on
	end

	-- On the board PlatformStand is true, so MoveTo does nothing: the game moves the character by Humanoid.MoveDirection.
	-- Humanoid:Move is applied after the control module (it resets the direction every frame).
	-- a real Space press, the same input a player gives (setting Humanoid.Jump alone did not work on the board)
	local function pressSpace()
		if UserInputService:GetFocusedTextBox() then return end
		scriptJumpUntil = os.clock() + 0.4
		task.spawn(function()
			local VIM = game:GetService("VirtualInputManager")
			pcall(VIM.SendKeyEvent, VIM, true, Enum.KeyCode.Space, false, game)
			task.wait(0.2)
			pcall(VIM.SendKeyEvent, VIM, false, Enum.KeyCode.Space, false, game)
		end)
	end

	-- true during a legit Gingerbread trip without Server Hop: walking gets curvier paths
	_G.GingerHuman = function()
		return _G.GingerBusy == true and not _G.GingerSweeping and _G.GingerMode ~= nil and _G.GingerMode() == "legit"
			and not (_G.GingerHopOn and _G.GingerHopOn())
	end

	-- keep = roaming: no braking, stay on the board at the end
	local function rideTo(target, stop, timeout, alive, keep)
		local hum, root = charParts()
		if not hum then return end
		stop = math.max(stop, 6)
		local far = CONFIG.LegitHoverboard and (keep or onHover() or flat(root.Position, target) > 15)
		if far then
			local okS, board = pcall(function() return Library.Save.Get().EquippedHoverboard end)
			far = okS and board ~= nil and board ~= "" and setHover(true)
		end
		if far then
			local dir, jumpUntil = Vector3.zero, 0
			local nextJump, seed = os.clock() + 1 + math.random() * 2, math.random() * 100
			RunService:BindToRenderStep("PetToolsHover", Enum.RenderPriority.Character.Value, function()
				local h = charParts()
				if h then
					h:Move(dir, false)
					-- the control module resets Jump every frame too
					if os.clock() < jumpUntil then h.Jump = true end
				end
			end)
			pcall(function()
				local points = computePath(root.Position, target, 1) or { { Position = target } }
				local i, t0, dt = 1, os.clock(), 1 / 60
				local checkPos, checkAt, stuck = root.Position, t0, 0
				while alive() and onHover() and os.clock() - t0 < timeout do
					local h, r = charParts()
					if not h or flat(r.Position, target) <= stop then break end
					while i < #points and flat(r.Position, points[i].Position) <= 10 do i += 1 end
					local goal = i < #points and points[i].Position or target
					local delta = (goal - r.Position) * Vector3.new(1, 0, 1)
					local left = flat(r.Position, target)
					local slow = keep == true and 1 or math.clamp(left / 70, 0.15, 1) -- brake before the target
					-- smooth weaving so the path is not a ruler line, none near the target
					local turn = left > 40 and math.noise(os.clock() * 0.6, seed) * (_G.GingerHuman() and 0.8 or 0.45) or 0
					dir = delta.Magnitude > 0.1 and CFrame.Angles(0, turn, 0):VectorToWorldSpace(delta.Unit) * slow or Vector3.zero
					-- let go early: the board coasts the rest of the way (speed * dt * 27 studs)
					local toTarget = (target - r.Position) * Vector3.new(1, 0, 1)
					local closing = toTarget.Magnitude > 0.1 and r.AssemblyLinearVelocity:Dot(toTarget.Unit) or 0
					if keep ~= true and left <= math.max(0, closing) * dt * 27 + stop * 0.5 then dir = Vector3.zero end
					-- jump = hoverboard dash, at random moments and never right before the target
					if os.clock() >= nextJump and (keep == true or left > (keep == "tour" and 25 or 80)) then
						pressSpace()
						jumpUntil = os.clock() + 0.15
						nextJump = os.clock() + 1.3 + math.random() * 2.5
					end
					if os.clock() - checkAt > 1.5 then
						if flat(r.Position, checkPos) < 8 then
							stuck += 1
							jump(h)
						else
							stuck = 0
						end
						if stuck >= 3 then break end
						checkPos, checkAt = r.Position, os.clock()
					end
					dt = RunService.Heartbeat:Wait()
				end
			end)
			RunService:UnbindFromRenderStep("PetToolsHover")
			local h = charParts()
			if h then h:Move(Vector3.zero, false) end
		end
		if keep or not onHover() then return end
		-- wait until the board stops coasting, only then check the real position
		local settleAt = os.clock()
		while alive() and onHover() and os.clock() - settleAt < 3 do
			local _, r = charParts()
			if not r or (r.AssemblyLinearVelocity * Vector3.new(1, 0, 1)).Magnitude < 4 then break end
			task.wait(0.05)
		end
		local h, r = charParts()
		-- arrived on the board: 50% chance to stay on it. Not arrived: get off, MoveTo needs the board off
		if h and flat(r.Position, target) <= stop and math.random() < 0.5 then return true end
		setHover(false)
	end

	-- human-like idling while waiting: a jump or a few steps around the spot, from time to time
	local idle = { at = 0, spot = nil }
	local function fidget()
		local hum, root = charParts()
		if not hum or onHover() or userIsMoving() then return end
		local now = os.clock()
		if not idle.spot or (idle.spot - root.Position).Magnitude > 20 then
			idle.spot, idle.at = root.Position, now + 1 + math.random() * 2
		end
		if now < idle.at then return end
		idle.at = now + 2 + math.random() * 5
		if math.random() < 0.3 then
			jump(hum)
			return
		end
		local angle = math.random() * math.pi * 2
		local goal = idle.spot + Vector3.new(math.cos(angle), 0, math.sin(angle)) * (3 + math.random() * 5)
		local delta = (goal - root.Position) * Vector3.new(1, 0, 1)
		if delta.Magnitude < 1 or freeDistance(hum, root, delta.Unit, delta.Magnitude) < delta.Magnitude then return end
		hum:MoveTo(goal)
		if math.random() < 0.25 then jump(hum) end
	end

	-- waiting for a chest: short, calm back and forth around the arrival point (spot), never far from it
	local ROAM = { dist = 12, leash = 25, boardSpeed = 0.25, boardChance = 0.15 }

	-- how far one can go from the point in this direction: stops before walls and ledges
	function ROAM.reach(hum, root, dir)
		local free = math.min(ROAM.dist, freeDistance(hum, root, dir, ROAM.dist + 4) - 4)
		local params = rayParams()
		local feet = root.Position.Y - (hum.HipHeight + root.Size.Y / 2)
		local good = 0
		for d = 2, free, 2 do
			local p = root.Position + dir * d
			local hit = Workspace:Raycast(Vector3.new(p.X, feet + 3, p.Z), Vector3.new(0, -7, 0), params)
			if not hit then break end
			good = d
		end
		return good
	end

	function ROAM.newSpot(hum, root)
		local look = root.CFrame.LookVector * Vector3.new(1, 0, 1)
		look = look.Magnitude > 0.1 and look.Unit or Vector3.new(0, 0, 1)
		local best, bestScore
		for _, deg in ipairs({ 0, 45, -45, 90 }) do
			local axis = CFrame.Angles(0, math.rad(deg), 0):VectorToWorldSpace(look)
			local front, back = ROAM.reach(hum, root, axis), ROAM.reach(hum, root, -axis)
			local score = math.min(front, back) * 2 + math.max(front, back)
			if not bestScore or score > bestScore + 3 then
				best, bestScore = { pos = root.Position, axis = axis, reach = { [1] = front, [-1] = back }, side = 1 }, score
			end
		end
		return best
	end

	-- one smooth move to the goal, on foot or on the board; false = blocked
	function ROAM.go(goal, wanted)
		local hum, root = charParts()
		if not hum then return true end
		local start = (goal - root.Position) * Vector3.new(1, 0, 1)
		if start.Magnitude < 1 then return true end
		local board = onHover()
		local dir = start.Unit * ROAM.boardSpeed
		if board then
			RunService:BindToRenderStep("PetToolsHover", Enum.RenderPriority.Character.Value, function()
				local h = charParts()
				if h then h:Move(dir, false) end
			end)
		else
			hum:MoveTo(goal)
		end
		local ok = true
		local t0, dt = os.clock(), 1 / 60
		local checkPos, checkAt = root.Position, t0
		local jumpAt = math.random() < 0.2 and t0 + 0.2 + math.random() * 0.5 or nil
		pcall(function()
			while wanted() and not userIsMoving() and os.clock() - t0 < 3 do
				local h, r = charParts()
				if not h then break end
				local delta = (goal - r.Position) * Vector3.new(1, 0, 1)
				-- board inertia (Hoverboard.lua: Velocity:Lerp(target, 0.035) per frame): coasts about speed * dt * 27 studs
				local stopDist = 1.5
				if board then
					stopDist = math.max(2, (r.AssemblyLinearVelocity * Vector3.new(1, 0, 1)).Magnitude * dt * 27)
				end
				if delta.Magnitude <= stopDist or delta:Dot(start) <= 0 then break end
				dir = delta.Unit * ROAM.boardSpeed
				if jumpAt and os.clock() >= jumpAt then
					jumpAt = nil
					if board then pressSpace() else jump(h) end
				end
				if os.clock() - checkAt > 0.5 then
					if flat(r.Position, checkPos) < 0.7 then
						ok = false
						break
					end
					checkPos, checkAt = r.Position, os.clock()
				end
				dt = RunService.Heartbeat:Wait()
			end
		end)
		if board then RunService:UnbindFromRenderStep("PetToolsHover") end
		local h, r = charParts()
		if h then
			if board then h:Move(Vector3.zero, false) else h:MoveTo(r.Position) end
		end
		return ok
	end

	local function roam(spot, wanted)
		if userIsMoving() then
			task.wait(3)
			return spot
		end
		local hum, root = charParts()
		if not hum then return spot end
		-- first call, or the character was moved somewhere else
		if not spot or flat(root.Position, spot.pos) > 80 then
			task.wait(0.5 + math.random())
			hum, root = charParts()
			if not hum then return spot end
			spot = ROAM.newSpot(hum, root)
		end

		if CONFIG.LegitHoverboard and math.random() < ROAM.boardChance then
			if onHover() then
				setHover(false)
			else
				local okS, board = pcall(function() return Library.Save.Get().EquippedHoverboard end)
				if okS and board ~= nil and board ~= "" then setHover(true) end
			end
		end

		hum, root = charParts()
		if not hum then return spot end
		if flat(root.Position, spot.pos) > ROAM.leash then
			-- drifted too far (board inertia): get off and walk back
			if onHover() then setHover(false) end
			ROAM.go(spot.pos, wanted)
		elseif math.random() < 0.15 then
			if onHover() then pressSpace() else jump(hum) end
		else
			local side = spot.side
			local dist = spot.reach[side] * (0.5 + math.random() * 0.5)
			if dist >= 3 then
				if not ROAM.go(spot.pos + spot.axis * side * dist, wanted) then
					spot.reach[side] = spot.reach[side] * 0.5
				end
			end
			spot.side = -side
		end

		local untilT = os.clock() + 1.5 + math.random() * 3
		while wanted() and os.clock() < untilT do
			task.wait(0.2)
		end
		return spot
	end

	function ROAM.board()
		if not CONFIG.LegitHoverboard then return false end
		local ok, board = pcall(function() return Library.Save.Get().EquippedHoverboard end)
		return ok and board ~= nil and board ~= "" and setHover(true)
	end

	function ROAM.ground(pos)
		local hit = Workspace:Raycast(pos + Vector3.new(0, 10, 0), Vector3.new(0, -40, 0), rayParams())
		return hit and hit.Position + Vector3.new(0, safeFootOffset(), 0)
	end

	-- horizontal radius of the chest model, so the character never walks into it
	function ROAM.chestRadius(coin)
		local center, radius = getPos(coin), 4
		for _, part in ipairs(coin:GetDescendants()) do
			if part:IsA("BasePart") then
				radius = math.max(radius, flat(part.Position, center) + math.max(part.Size.X, part.Size.Z) / 2)
			end
		end
		return math.min(radius, 30)
	end

	function ROAM.chestSpot(center, radius)
		local origin = getRootPos() or center
		local away = (origin - center) * Vector3.new(1, 0, 1)
		away = away.Magnitude > 0.1 and away.Unit or Vector3.new(0, 0, 1)
		away = CFrame.Angles(0, math.rad(math.random(-35, 35)), 0):VectorToWorldSpace(away)
		local p = center + away * (radius + 10 + math.random() * 8)
		return ROAM.ground(p) or Vector3.new(p.X, origin.Y, p.Z)
	end

	-- ride to a random far point of the location; false = not possible (no board, no points)
	function ROAM.tour(area, wanted)
		if userIsMoving() then task.wait(1) return true end
		if not ROAM.board() then return false end
		local _, root = charParts()
		if not root then return false end
		local list = {}
		for coin in pairs(CoinManager.AllCoins) do
			local pos = coin.Parent and coinLocation(coin) == area and getPos(coin)
			if pos and flat(root.Position, pos) > 30 and math.abs(root.Position.Y - pos.Y) < 20 then
				list[#list + 1] = pos
			end
		end
		for _ = 1, math.min(5, #list) do
			local pos = table.remove(list, math.random(#list))
			local back = (root.Position - pos) * Vector3.new(1, 0, 1)
			local goal = ROAM.ground(pos + back.Unit * 10)
			if goal and computePath(root.Position, goal, 1) then
				rideTo(goal, 8, 8, function() return wanted() and not userIsMoving() end, "tour")
				return true
			end
		end
		return false
	end

	-- Legit chest styles: what the character does near the chest while pets break it (one per chest)
	ROAM.styles = {
		{ name = "stand", board = true }, -- stop on the board facing the chest
		{ name = "foot", board = false }, -- stop, get off the board and wait
	}

	function ROAM.findStyle(name)
		for _, style in ipairs(ROAM.styles) do
			if style.name == name then return style end
		end
		return nil
	end

	function ROAM.pause(sec, wanted)
		local untilT, forced = os.clock() + sec, _G.GingerStyle
		while wanted() and os.clock() < untilT and _G.GingerStyle == forced do
			task.wait(0.1)
		end
	end

	-- a short move toward the chest turns the character to it
	function ROAM.face(center, radius, wanted)
		local _, root = charParts()
		if not root or flat(root.Position, center) < radius + 6 then return end
		local dir = ((center - root.Position) * Vector3.new(1, 0, 1)).Unit
		if root.CFrame.LookVector:Dot(dir) < 0.8 then
			ROAM.go(root.Position + dir * 4, wanted)
		end
	end

	-- one tick of the current style; state = {} is created once per chest
	function ROAM.perform(state, center, radius, wanted)
		if userIsMoving() then task.wait(1) return end
		local forced = ROAM.findStyle(_G.GingerStyle)
		local style = forced or state.style or ROAM.styles[math.random(#ROAM.styles)]
		if style ~= state.style then
			state.style = style
			_G.GingerStyleNow = style.name
			if style.board then
				ROAM.board()
			elseif onHover() then
				setHover(false)
			end
			ROAM.face(center, radius, wanted)
		end
		ROAM.pause(1, wanted)
	end

	-- test: _G.GingerStyleTest("foot") forces a style, _G.GingerStyleTest() returns to random
	_G.GingerStyleTest = function(name)
		_G.GingerStyle = ROAM.findStyle(name) and name or nil
		local info = string.format("style: %s, now: %s", _G.GingerStyle or "random", tostring(_G.GingerStyleNow))
		notify(info)
		return info
	end

	local function walkTo(target, stop, timeout, alive)
		if AutoFarm.WalkAborted(walk.epoch) then return false end
		local myEpoch, callerAlive = walk.epoch, alive
		local lastPos, lastAt = nil, os.clock()
		alive = function()
			if walk.epoch ~= myEpoch then return false end
			local hum, root = charParts()
			if root then
				local now = os.clock()
				if userIsMoving() then
					-- manual input: wait only while the keys are held, then keep going
					while userIsMoving() and walk.epoch == myEpoch and callerAlive() do task.wait(0.1) end
					lastPos = nil
					return walk.epoch == myEpoch and callerAlive()
				end
				if lastPos and (root.Position - lastPos).Magnitude > 60 + math.max(hum.WalkSpeed, onHover() and 150 or 0) * (now - lastAt) then
					stopWalking() -- teleported by something else: this walk is outdated
					return false
				end
				lastPos, lastAt = root.Position, now
			end
			return callerAlive()
		end

		if rideTo(target, stop, timeout, alive) then return true end

		local t0 = os.clock()
		local curveSeed, curveStep = math.random() * 100, 0
		local noPath, lastRing = 0, -1e9
		local anchor, anchorAt = nil, t0
		local lastWpAt = t0
		local esc, escRef, lastEscDir = 0, nil, nil

		local function escape(wpPos, big, high)
			local hum, root = charParts()
			if not hum then return end
			esc += 1
			local goal = (wpPos - root.Position) * Vector3.new(1, 0, 1)
			if goal.Magnitude < 0.5 then goal = (target - root.Position) * Vector3.new(1, 0, 1) end
			if goal.Magnitude < 0.1 then goal = root.CFrame.LookVector * Vector3.new(1, 0, 1) end
			local dir = goal.Magnitude > 0.1 and goal.Unit or Vector3.new(0, 0, 1)
			local aside = freerSide(root, dir, false)
			local kind = big and 5 or math.min(esc, 5)
			if high and kind == 1 then kind = 2 end
			local move, secs
			if kind == 1 then
				move, secs = dir, 0.7
			elseif kind == 2 then
				move, secs = (aside + dir * 0.4).Unit, 0.9
			elseif kind == 3 then
				move, secs = (-dir + aside * 0.3).Unit, 0.9
			elseif kind == 4 then
				move, secs = (-aside + dir * 0.4).Unit, 0.9
			end
			if not move or (kind > 1 and freeDistance(hum, root, move, 3) < 1.5) then
				move = openDirection(hum, root, lastEscDir)
				secs = math.min(3, 1.2 + 0.3 * math.max(0, esc - 4))
			end
			lastEscDir = move
			maneuver(move, secs, 0.45, alive)
		end

		while alive() and os.clock() - t0 < timeout do
			local hum, root = charParts()
			if not hum then return false end
			if flat(root.Position, target) <= stop then return true end
			if escRef and flat(root.Position, target) < escRef - 8 then esc, escRef = 0, nil end

			local points, first = nil, 2
			if esc >= 3 and esc % 3 == 0 then points = nearbyPath(root, target) end
			if not points then points = computePath(root.Position, target, math.min(#PATH_AGENTS, 1 + math.floor(esc / 2))) end
			if not points then
				noPath += 1
				if os.clock() - lastRing > 8 then
					lastRing = os.clock()
					points = nearbyPath(root, target)
				end
				if not points then
					points, first = { { Position = target, Action = Enum.PathWaypointAction.Walk } }, 1
				end
			else
				noPath = 0
			end

			local replan = false
			for i = first, #points do
				local wp = points[i]
				if wp.Action == Enum.PathWaypointAction.Jump then jump(hum) end
				-- small random offset on the middle points and a rare hop, like a real player
				local side = Vector3.zero
				if i < #points then
					side = Vector3.new(math.random() - 0.5, 0, math.random() - 0.5) * 3
				end
				if math.random() < 0.04 then jump(hum) end
				-- smooth sideways drift instead of a straight line, only where there is floor and no wall
				curveStep += 1
				local nextWp = points[i + 1]
				if _G.GingerHuman() and nextWp and esc == 0 and wp.Action ~= Enum.PathWaypointAction.Jump
					and nextWp.Action ~= Enum.PathWaypointAction.Jump then
					local ahead = (wp.Position - root.Position) * Vector3.new(1, 0, 1)
					if ahead.Magnitude > 0.5 then
						local drift = Vector3.new(-ahead.Unit.Z, 0, ahead.Unit.X) * math.noise(curveStep * 0.17, curveSeed) * 11
						local goal = wp.Position + drift
						local floor = ROAM.ground(goal)
						local path = (goal - root.Position) * Vector3.new(1, 0, 1)
						if floor and math.abs(floor.Y - safeFootOffset() - wp.Position.Y) < 3 and path.Magnitude > 0.5
							and freeDistance(hum, root, path.Unit, path.Magnitude) >= path.Magnitude then
							side = drift
						end
					end
				end
				wp = { Position = wp.Position + side, Action = wp.Action }
				hum:MoveTo(wp.Position)
				local s = os.clock()
				local lastJump, lastScan, highSince, obs = 0, 0, nil, nil
				while alive() and os.clock() - t0 < timeout do
					RunService.Heartbeat:Wait()
					local h2, r2 = charParts()
					if not h2 then return false end
					hum, root = h2, r2
					if flat(root.Position, target) <= stop then
						hum:MoveTo(root.Position)
						return true
					end
					local now = os.clock()
					if flat(root.Position, wp.Position) <= 3 then
						lastWpAt = now
						break
					end
					if now - lastScan >= 0.1 then
						lastScan = now
						obs = obstacle(hum, root, wp.Position)
						if obs == "low" then
							if now - lastJump > 0.45 then
								jump(hum)
								lastJump = now
							end
							highSince = nil
						elseif obs == "high" then
							highSince = highSince or now
						else
							highSince = nil
						end
					end

					local opening = Library and Library.Variables and tonumber(Library.Variables.OpeningEgg) or 0
					if hum.WalkSpeed < 1 or opening > 0 then
						anchor, anchorAt, lastWpAt = root.Position, now, now
					elseif not anchor or flat(root.Position, anchor) > 2.5 or math.abs(root.Position.Y - anchor.Y) > 4 then
						anchor, anchorAt = root.Position, now
					elseif now - anchorAt >= 1.2 or (highSince and now - highSince > 0.6) then
						escRef = escRef or flat(root.Position, target)
						escape(wp.Position, false, obs == "high")
						anchor, anchorAt, highSince = nil, os.clock(), nil
						replan = true
						break
					elseif now - lastWpAt > 12 then
						escRef = escRef or flat(root.Position, target)
						escape(wp.Position, true, false)
						anchor, anchorAt, lastWpAt = nil, os.clock(), os.clock()
						replan = true
						break
					end
					if now - s > 4 then replan = true break end
				end
				if replan or not alive() then break end
			end
			RunService.Heartbeat:Wait()
		end
		if walk.epoch ~= myEpoch then return false end
		local _, root = charParts()
		return root ~= nil and flat(root.Position, target) <= stop
	end

	local Boost = { farm = {}, egg = {}, seen = {}, retryAt = {}, dur = {}, peak = {} }
	local boostRemote

	local function saveData()
		local ok, s = pcall(function() return Library.Save.Get() end)
		return ok and type(s) == "table" and s or nil
	end

	local function boostRaw(save, name)
		return type(save.Boosts) == "table" and tonumber(save.Boosts[name]) or nil
	end

	local function boostCount(save, name)
		return type(save.BoostsInventory) == "table" and tonumber(save.BoostsInventory[name]) or 0
	end

	local function boostLeft(save, name)
		local v = boostRaw(save, name)
		if not v then
			Boost.seen[name] = nil
			return 0
		end
		local rec = Boost.seen[name]
		if not rec or rec.v ~= v then
			rec = { v = v, at = os.clock() }
			Boost.seen[name] = rec
		end
		if v > (Boost.peak[name] or 0) then Boost.peak[name] = v end
		return math.max(0, v - (os.clock() - rec.at))
	end

	local function fireBoost(name)
		if not (boostRemote and boostRemote.Parent) then
			boostRemote = findRemote(Library.Network.Fire, "_remoteEvent", "RemoteEvent", "Activate Boost")
		end
		if boostRemote then
			boostRemote:FireServer(name)
			return true
		end
		if not firesignal then return false end
		return pcall(function()
			for _, f in ipairs(Library.GUI.ExclusiveShop.Container.Boosts:GetChildren()) do
				if f:GetAttribute("Boost") == name then
					firesignal(f.Buttons.Use.Activated)
					return
				end
			end
			error("no button")
		end)
	end

	local function useBoost(name)
		local save = saveData()
		if not save then return false end
		local count0, raw0 = boostCount(save, name), boostRaw(save, name) or 0
		local left0 = boostLeft(save, name)
		if not fireBoost(name) then return false end
		local t0 = os.clock()
		while os.clock() - t0 < 3 do
			task.wait(0.2)
			local s = saveData()
			if s then
				local raw = boostRaw(s, name) or 0
				if boostCount(s, name) < count0 or raw > raw0 + 1 then
					local gained = boostLeft(s, name) - left0
					if gained > 10 then Boost.dur[name] = gained end
					return true
				end
			end
		end
		return false
	end

	local function tickBoosts(list, farmLeft)
		if #list == 0 then return end
		local save = saveData()
		if not save then return end
		local refill = tonumber(CONFIG.BoostRefill) or 3
		local minUse = tonumber(CONFIG.BoostMinUse) or 0.5
		for _, name in ipairs(list) do
			local now = os.clock()
			local worth = true
			if farmLeft then
				local dur = Boost.dur[name] or Boost.peak[name]
				if farmLeft <= 0 then
					worth = false
				elseif dur and farmLeft < dur * minUse then
					worth = false
				end
			end
			if worth and now >= (Boost.retryAt[name] or 0) and boostCount(save, name) > 0 and boostLeft(save, name) <= refill then
				Boost.retryAt[name] = now + 5
				if not useBoost(name) then Boost.retryAt[name] = os.clock() + 30 end
				save = saveData() or save
			end
		end
	end

	function AutoFarm.GetFarmBoostHold()
		if #Boost.farm == 0 then return 0 end
		local save = saveData()
		if not save then return 0 end
		local maxShare = tonumber(CONFIG.BoostHoldMax) or 0.5
		local hold = 0
		for _, name in ipairs(Boost.farm) do
			local left = boostLeft(save, name)
			local dur = Boost.dur[name] or Boost.peak[name]
			if left > 0 and dur and left <= dur * maxShare then
				hold = math.max(hold, left)
			end
		end
		return hold
	end

	local function boostManager(tok)
		while LegitEgg.on and LegitEgg.token == tok do
			task.wait(math.max(0.2, tonumber(CONFIG.BoostCheck) or 1))
			pcall(function()
				if _G.RankTripBusy or not Library or not (AutoFarm.Enabled and Legit.on) then return end
				if LegitEgg.atEgg then
					tickBoosts(Boost.egg)
				elseif not Legit.paused and not LegitEgg.moving then
					local farmLeft
					if LegitEgg.farmSince then
						farmLeft = (tonumber(CONFIG.LegitEggFarmTime) or 300) - (os.clock() - LegitEgg.farmSince)
					end
					tickBoosts(Boost.farm, farmLeft)
				end
			end)
		end
	end

	function AutoFarm.GetBoostNames()
		local names, seen = {}, {}
		local function add(n)
			if type(n) == "string" and n ~= "" and not seen[n] then
				seen[n] = true
				names[#names + 1] = n
			end
		end
		local save = saveData()
		if save then
			for _, key in ipairs({ "Boosts", "BoostsInventory" }) do
				if type(save[key]) == "table" then
					for n in pairs(save[key]) do add(n) end
				end
			end
		end
		pcall(function()
			for _, f in ipairs(Library.GUI.ExclusiveShop.Container.Boosts:GetChildren()) do
				add(f:GetAttribute("Boost"))
			end
		end)
		table.sort(names)
		return names
	end

	function AutoFarm.SetBoosts(farm, egg)
		local function copy(t)
			local out = {}
			if type(t) == "table" then
				for k, v in pairs(t) do
					if type(k) == "number" then out[#out + 1] = tostring(v) elseif v then out[#out + 1] = tostring(k) end
				end
			end
			table.sort(out)
			return out
		end
		Boost.farm, Boost.egg = copy(farm), copy(egg)
	end

	function AutoFarm.GetBoostStatus()
		local save = saveData()
		if not save then return "" end
		local lines, seen = {}, {}
		for _, list in ipairs({ Boost.farm, Boost.egg }) do
			for _, name in ipairs(list) do
				if not seen[name] then
					seen[name] = true
					local left = math.floor(boostLeft(save, name))
					local t = left > 0 and string.format("%d:%02d", left // 60, left % 60) or "off"
					lines[#lines + 1] = string.format("%s: %s, x%d", name, t, boostCount(save, name))
				end
			end
		end
		return table.concat(lines, "\n")
	end

	local function setAutoOpen(on, egg, want)
		local auto = _G.EggTools and _G.EggTools.AutoOpen
		if not auto then return false end
		if _G.SetAutoOpenEggs then
			pcall(_G.SetAutoOpenEggs, on)
			task.wait(0.3)
		end
		if on and not auto.Enabled then
			auto.Afk = false
			auto.Start(egg or auto.Egg, want or auto.Amount)
		elseif not on and auto.Enabled then
			auto.Stop()
		end
		return auto.Enabled == on
	end

	local function openEggs(egg, want, center, alive, deadline)
		local auto = _G.EggTools and _G.EggTools.AutoOpen
		if not auto then return "failed" end

		local function setAuto(on)
			setAutoOpen(on, egg, want)
		end

		local keep = LegitEgg.userAuto == true and auto.Enabled and not auto.Afk
		if not keep and auto.Enabled then setAuto(false) end
		if not pickAmount(egg, want) then return "broke" end
		LegitEgg.phaseEnd = deadline
		pcall(tickBoosts, Boost.egg)
		if keep then _G.EggPlainPause = false else setAuto(true) end
		if not auto.Enabled then return "failed" end
		LegitEgg.atEgg = true
		LegitEgg.moving = false

		local before, counted = LegitEgg.opened, 0
		local result = "stopped"
		pcall(function()
			while alive() and (auto.Enabled or _G.RankTripBusy) do
				if _G.RankTripBusy then
					counted = math.max(counted, auto.Opened)
					before, counted = before + counted, 0
					setAuto(false)
					local p0 = os.clock()
					while alive() and _G.RankTripBusy do
						LegitEgg.status = "Collecting rank reward"
						task.wait(0.3)
					end
					deadline += os.clock() - p0
					LegitEgg.phaseEnd = deadline
					if not alive() then break end
					setAuto(true)
					if not auto.Enabled then break end
				end
				if os.clock() >= deadline then result = "timeout" break end
				local amount = pickAmount(egg, want)
				if not amount then result = "broke" break end
				auto.Egg, auto.Amount = egg, amount
				local hum, root = charParts()
				if hum and flat(root.Position, center.Position) > (tonumber(CONFIG.LegitEggStandDist) or 6) + 10 then
					walkTo(standPoint(center), 3, 12, alive)
				end
				counted = math.max(counted, auto.Opened)
				LegitEgg.opened = before + counted
				local left = math.max(0, math.ceil(deadline - os.clock()))
				if deadline == math.huge then
					LegitEgg.status = string.format("Auto Open Eggs: %s x%d, until coins run out", egg, amount)
				else
					LegitEgg.status = string.format("Auto Open Eggs: %s x%d, %d:%02d left", egg, amount, math.floor(left / 60), left % 60)
				end
				task.wait(0.5)
			end
		end)
		LegitEgg.opened = before + math.max(counted, auto.Opened)
		LegitEgg.atEgg = false
		if keep then _G.EggPlainPause = true else setAuto(false) end
		LegitEgg.moving = true
		return result
	end

	local function farmNearby()
		local origin = getRootPos()
		if not origin then return false end
		return #CoinManager.GetCoins(AutoFarm.Location, origin, tonumber(CONFIG.LegitEggNearDist) or 60) > 0
	end

	local function currentFarmArea()
		local filter = makeFilter(AutoFarm.Location)
		local origin = getRootPos()
		local best, bestD
		for coin in pairs(CoinManager.AllCoins) do
			local loc = coinLocation(coin)
			if coin.Parent and (not filter or filter[loc]) then
				local pos = getPos(coin)
				if pos then
					local d = origin and (pos - origin).Magnitude or 0
					if not bestD or d < bestD then best, bestD = loc, d end
				end
			end
		end
		if best then return best end
		return filter and next(filter) or nil
	end

	local function homeArea()
		local filter = makeFilter(AutoFarm.Location)
		if not filter then return currentFarmArea() end
		local keys = {}
		for k in pairs(filter) do keys[#keys + 1] = k end
		table.sort(keys)
		local sig = table.concat(keys, "|")
		if LegitEgg.home and LegitEgg.homeSig == sig then return LegitEgg.home end
		for _, name in ipairs(CoinManager.GetLocationNames()) do
			if filter[name] then
				LegitEgg.home, LegitEgg.homeSig = name, sig
				return name
			end
		end
		return keys[1]
	end

	local function returnToFarm(area, alive)
		if farmNearby() then return true end
		if not area then return false end
		LegitEgg.status = "Teleporting back to " .. area
		local ok = teleportToArea(area, alive)
		if not ok then return false end
		local t0 = os.clock()
		while alive() and not farmNearby() and os.clock() - t0 < 10 do task.wait(0.3) end
		return true
	end

	local function runTrip(tok)
		local epoch = walk.epoch
		local function alive()
			return LegitEgg.on and LegitEgg.token == tok and AutoFarm.Enabled and Legit.on and not AutoFarm.WalkAborted(epoch)
		end
		local function farmAlive()
			return AutoFarm.Enabled and Legit.on and not AutoFarm.WalkAborted(epoch)
		end

		local egg, want = LegitEgg.egg, LegitEgg.amount
		local def = eggDef(egg)
		local farmArea = homeArea()
		local result = "failed"
		Legit.paused = true
		LegitEgg.moving = true

		local userAuto = _G.EggTools and _G.EggTools.AutoOpen
		LegitEgg.userAuto = userAuto ~= nil and userAuto.Enabled and not userAuto.Afk
		if LegitEgg.userAuto then _G.EggPlainPause = true end

		local ok = pcall(function()
			local center = findEggCenter(egg)
			local origin = getRootPos()
			local near = center and origin and (center.Position - origin).Magnitude <= (tonumber(CONFIG.LegitEggNearDist) or 60)
			local eggTools = _G.EggTools
			local eggArea = eggTools and eggTools.AreaOf and eggTools.AreaOf(def)
			local first
			LegitEgg.failReason = nil
			if not near then
				local a = eggArea and Library.Directory.Areas[eggArea]
				first = a and eggArea -- straight to the egg area, no stop at the first area of the world
				-- no teleport to the egg area itself: use the first area of its world (cannon worlds are handled by teleportToArea)
				if a and not areaUsable(eggArea) and not cannonArea(a.world) then
					first = firstArea(a.world)
				end
				if first then
					LegitEgg.status = "Teleporting to " .. first
					local okT, why = teleportToArea(first, alive)
					if not okT then
						LegitEgg.failReason = string.format("teleport to %s: %s", first, tostring(why))
						return
					end
				elseif a then
					LegitEgg.failReason = "no teleport to world " .. tostring(a.world)
					return
				end
				local t0 = os.clock()
				center = nil
				while alive() and not center and os.clock() - t0 < 12 do
					center = findEggCenter(egg)
					if not center then task.wait(0.5) end
				end
			end
			if not (center and alive()) then
				if alive() then
					local okW, world = pcall(Library.WorldCmds.Get)
					LegitEgg.failReason = string.format("egg not found, area %s, world %s", tostring(eggArea), okW and tostring(world) or "?")
				end
				return
			end

			LegitEgg.status = "Walking to " .. egg
			local reached = walkTo(standPoint(center), 3, tonumber(CONFIG.LegitEggWalkTimeout) or 120, alive)
			if not alive() then return end
			if not reached and first and first ~= eggArea then
				if not teleportToArea(eggArea, alive) then return end
				center = findEggCenter(egg)
				if not center then return end
				reached = walkTo(standPoint(center), 3, 30, alive)
				if not alive() then return end
			end

			local openTime = (CONFIG.LegitEggUntilBroke or LegitEgg.untilBroke) and math.huge or tonumber(CONFIG.LegitEggOpenTime) or 300
			local r = openEggs(egg, want, center, alive, os.clock() + openTime)
			result = (r == "broke" or r == "timeout" or r == "stopped") and "ok" or "failed"

			if r ~= "failed" and alive() then
				LegitEgg.status = "Leaving the egg"
				local t0 = os.clock()
				while alive() and (tonumber(Library.Variables.OpeningEgg) or 0) > 0 and os.clock() - t0 < 10 do
					task.wait(0.1)
				end
				local _, root = charParts()
				if root then
					local away = (root.Position - center.Position) * Vector3.new(1, 0, 1)
					away = away.Magnitude > 0.1 and away.Unit or Vector3.new(0, 0, 1)
					walkTo(root.Position + away * (tonumber(CONFIG.LegitEggLeaveDist) or 12), 3, 6, alive)
				end
				task.wait(tonumber(CONFIG.LegitEggLeaveWait) or 1.5)
			end
		end)
		if not ok then result = "failed" end
		if LegitEgg.failReason then notify("Egg trip: " .. LegitEgg.failReason) end

		local returned = false
		if farmAlive() then
			LegitEgg.status = "Returning to farm"
			local okR, r = pcall(returnToFarm, farmArea, farmAlive)
			returned = okR and r == true
		end
		_G.EggPlainPause = false
		LegitEgg.userAuto = false
		LegitEgg.atEgg = false
		PetController.Reset()
		Legit.paused = false
		LegitEgg.moving = false
		return result, returned
	end

	local function goHome(tok)
		local epoch = walk.epoch
		local function farmAlive()
			return LegitEgg.on and LegitEgg.token == tok and AutoFarm.Enabled and Legit.on and not AutoFarm.WalkAborted(epoch)
		end
		Legit.paused = true
		LegitEgg.moving = true
		local ok, r = pcall(returnToFarm, homeArea(), farmAlive)
		LegitEgg.moving = false
		PetController.Reset()
		Legit.paused = false
		return ok and r == true
	end

	local function manager(tok)
		local function mine() return LegitEgg.on and LegitEgg.token == tok end
		local farmSince, homed, homeRetryAt = os.clock(), false, 0
		while mine() do
			task.wait(0.5)
			LegitEgg.farmSince = farmSince
			local okLoop = pcall(function()
				if _G.RankTripBusy then
					farmSince += 0.5
					return
				end
				if not (AutoFarm.Enabled and Legit.on) then
					farmSince, homed = os.clock(), false
					LegitEgg.status = "Waiting for Legit Auto Farm"
					return
				end
				local egg = LegitEgg.egg
				if not egg then
					LegitEgg.status = "Select an egg in the Eggs tab"
					return
				end
				if not (Library and Library.Directory and Library.Save) then
					LegitEgg.status = "Game library not ready"
					return
				end
				-- "Go to egg now" button: skips the farm timer, potion hold and retry pause
				local forced = LegitEgg.now
				if forced and not pickAmount(egg, LegitEgg.amount) then
					LegitEgg.now = false
					LegitEgg.status = "Not enough coins for the egg"
					task.wait(3)
					return
				end
				-- Open Eggs While Farm was just turned on (or the script started): go at once if there are enough coins
				local soon = false
				if LegitEgg.soon and not forced then
					if pickAmount(egg, LegitEgg.amount) then
						soon = true
					else
						LegitEgg.soon = false
					end
				end
				-- a chest trip interrupted the farm or an egg trip: continue what was being done
				if LegitEgg.resume then
					local resume = LegitEgg.resume
					LegitEgg.resume = nil
					AutoFarm.NewCommand()
					if resume == "egg" and pickAmount(egg, LegitEgg.amount) then
						LegitEgg.retryAt[egg] = nil
						if CONFIG.LegitEggGoRich then LegitEgg.now = true else LegitEgg.soon = true end
						homed = true
					else
						local t0, e = os.clock(), walk.epoch
						LegitEgg.status = "Returning to farm"
						homed = goHome(tok) or walk.epoch ~= e
						homeRetryAt = os.clock() + 15
						farmSince += os.clock() - t0
					end
					return
				end
				local rich = false
				if CONFIG.LegitEggGoRich then
					LegitEgg.soon, soon = false, false
					local cost, have = moneyInfo(egg)
					rich = cost ~= nil and have ~= nil and have >= cost * (tonumber(CONFIG.LegitEggMinEggs) or 20)
				end
				if not homed and not forced and not soon then
					if os.clock() < homeRetryAt then return end
					LegitEgg.status = "Teleporting to the farm location"
					local e = walk.epoch
					homed = goHome(tok) or walk.epoch ~= e
					homeRetryAt = os.clock() + 15
					farmSince = os.clock()
					return
				end
				local waitLeft = (tonumber(CONFIG.LegitEggFarmTime) or 300) - (os.clock() - farmSince)
				if CONFIG.LegitEggGoRich and not forced and not rich then
					LegitEgg.status = string.format("Farming, waiting for coins for %d eggs", tonumber(CONFIG.LegitEggMinEggs) or 20)
					return
				end
				if waitLeft > 0 and not forced and not soon and not rich then
					LegitEgg.status = string.format("Farming, next trip in %d:%02d", math.floor(waitLeft / 60), math.ceil(waitLeft) % 60)
					return
				end
				local hold = AutoFarm.GetFarmBoostHold()
				if hold > 0 and not forced and not soon and not rich then
					LegitEgg.status = string.format("Farming, potion ends in %d:%02d", math.floor(hold / 60), math.ceil(hold) % 60)
					return
				end
				-- no trip until there are enough coins for at least one egg
				if not forced and not soon and not pickAmount(egg, LegitEgg.amount) then
					LegitEgg.status = "Farming, waiting for coins"
					return
				end
				local retry = LegitEgg.retryAt[egg]
				if retry and os.clock() < retry and not forced then
					LegitEgg.status = string.format("Trip failed (%s), retry in %ds", LegitEgg.failReason or "walk or open", math.ceil(retry - os.clock()))
					return
				end
				local e = walk.epoch
				LegitEgg.now, LegitEgg.soon = false, false
				LegitEgg.untilBroke, LegitEgg.tripping = forced or rich, true
				local okTrip, res, returned = pcall(runTrip, tok)
				LegitEgg.untilBroke, LegitEgg.tripping = false, false
				if not okTrip then error(res) end
				farmSince = os.clock()
				if walk.epoch ~= e then
					homed = true
					return
				end
				homed = returned
				homeRetryAt = os.clock() + 15
				if res ~= "ok" then
					LegitEgg.retryAt[egg] = os.clock() + (tonumber(CONFIG.LegitEggRetryCooldown) or 60)
				end
			end)
			if not okLoop then
				LegitEgg.status = "Error, retrying"
				Legit.paused = false
				LegitEgg.moving = false
			end
		end
	end

	function AutoFarm.LegitEggNow()
		if not (LegitEgg.on and AutoFarm.Enabled and Legit.on) then return false, "Legit AutoFarm is not running yet" end
		if LegitEgg.tripping then return false, "Already on an egg trip" end
		AutoFarm.NewCommand()
		LegitEgg.now = true
		return true
	end

	-- test: _G.EggWhere() or _G.EggWhere("Egg name") shows how the trip sees the egg
	_G.EggWhere = function(name)
		name = name or LegitEgg.egg
		local def = name and eggDef(name)
		local eggTools = _G.EggTools
		local area = eggTools and eggTools.AreaOf and eggTools.AreaOf(def)
		local a = area and Library.Directory.Areas[area]
		local info = string.format("%s: area %s, world %s, teleport %s, cannon %s, last fail: %s", tostring(name), tostring(area),
			tostring(a and a.world), tostring(a ~= nil and areaUsable(area)), tostring(a and cannonArea(a.world)),
			tostring(LegitEgg.failReason))
		notify(info)
		return info
	end

	function AutoFarm.LegitEggSoon()
		LegitEgg.soon = true
	end

	function AutoFarm.SetLegitEgg(on, egg, amount)
		if type(egg) == "string" and egg ~= "" then LegitEgg.egg = egg end
		local a = tonumber(amount)
		if a then LegitEgg.amount = (a == 3 or a == 8) and a or 1 end
		on = on and true or false
		if on == LegitEgg.on then return end
		LegitEgg.on = on
		LegitEgg.token += 1
		LegitEgg.resume = nil
		LegitEgg.now, LegitEgg.soon, LegitEgg.tripping, LegitEgg.untilBroke = false, false, false, false
		if on then
			LegitEgg.opened = 0
			LegitEgg.status = "Starting"
			task.spawn(manager, LegitEgg.token)
			task.spawn(boostManager, LegitEgg.token)
		else
			LegitEgg.status = "Off"
		end
	end

	AutoFarm.LegitTeleport = teleportToArea
	-- same, but an area without its own teleport falls back to the first area of its world
	function AutoFarm.TravelToArea(area, alive)
		local a = Library.Directory.Areas[area]
		if a and not areaUsable(area) and not cannonArea(a.world) then
			area = firstArea(a.world)
			if not area then return false, "no teleport to world " .. tostring(a.world) end
		end
		return teleportToArea(area, alive)
	end
	AutoFarm.LegitWalk = walkTo
	function AutoFarm.IsMoving()
		return LegitEgg.moving == true and LegitEgg.on
	end

	function AutoFarm.GetLegitEggStatus()
		return LegitEgg.status, LegitEgg.opened
	end

	-- ===== 7. GINGERBREAD CHEST =====
	-- While a trip runs _G.GingerBusy and _G.RankTripBusy are true (other automation waits).
	local Ginger = { on = false, token = 0, busy = false, status = "Off", pending = nil, conns = {}, done = setmetatable({}, { __mode = "k" }) }

	-- The game's Coins script draws coins with a random delay of up to 10 sec unless Directory.Coins[name].instantSpawn
	local Instant = { saved = {}, all = false, env = nil }

	function Instant.apply(all)
		pcall(function()
			for name, def in pairs(Library.Directory.Coins) do
				local want = _G.InstantCoins ~= false and (all or _G.InstantCoins == true
					or tostring(name):lower():find("gingerbread chest", 1, true) ~= nil)
				local old = Instant.saved[def]
				if want and old == nil then
					Instant.saved[def] = { value = def.instantSpawn }
					def.instantSpawn = true
				elseif not want and old then
					def.instantSpawn = old.value
					Instant.saved[def] = nil
				end
			end
		end)
	end

	function Instant.restore()
		for def, old in pairs(Instant.saved) do
			pcall(function() def.instantSpawn = old.value end)
		end
		table.clear(Instant.saved)
	end

	function Instant.script()
		if Instant.env then return Instant.env end
		if not getsenv then return nil end
		for _, d in ipairs(LocalPlayer.PlayerScripts:GetDescendants()) do
			if d.Name == "Coins" and d:IsA("LocalScript") then
				local ok, senv = pcall(getsenv, d)
				if ok and type(senv) == "table" and type(senv.AddCoin) == "function" then
					Instant.env = senv
					return senv
				end
			end
		end
		return nil
	end

	-- draws a coin the server already has but the game has not shown yet
	function Instant.draw(id, data)
		local senv = Instant.script()
		if not (senv and id and data) or CoinsFolder:FindFirstChild(id) then return end
		if type(senv.AddCoinInstant) == "function" then pcall(senv.AddCoinInstant, id, data) end
		if not CoinsFolder:FindFirstChild(id) then pcall(senv.AddCoin, id) end
	end

	-- test: how many coin types spawn instantly and whether the game's coin script was found
	_G.InstantCoinsTest = function()
		Instant.apply(Instant.all)
		local n = 0
		for _ in pairs(Instant.saved) do n += 1 end
		local info = string.format("instant coin types: %d, coin script: %s", n, tostring(Instant.script() ~= nil))
		notify(info)
		return info
	end

	local function findGinger()
		for coin in pairs(CoinManager.AllCoins) do
			local hp = coin:GetAttribute("Health")
			if coin.Parent and not Ginger.done[coin] and getPos(coin) and not (hp and hp <= 0)
				and coinTypeName(coin):lower():find("gingerbread chest", 1, true) then
				return coin
			end
		end
		return nil
	end

	local function areaHere()
		local origin = getRootPos()
		local best, bestD
		for coin in pairs(CoinManager.AllCoins) do
			local pos = coin.Parent and getPos(coin)
			if pos and origin then
				local d = (pos - origin).Magnitude
				if not bestD or d < bestD then best, bestD = coinLocation(coin), d end
			end
		end
		return best
	end

	-- our pets that the server has on this coin; nil = no answer
	local function serverPets(request, id, pets)
		if not request then return nil end
		local res = timed(3, request.InvokeServer, request)
		local list = res[1] and res[2]
		if type(list) ~= "table" then return nil end
		local data = list[id] or list[tonumber(id)]
		local there = {}
		for k, v in pairs(type(data) == "table" and type(data.pets) == "table" and data.pets or {}) do
			there[tostring(v)] = true
			if type(k) == "string" then there[k] = true end
		end
		local on = {}
		for _, p in ipairs(pets) do
			if there[p.id] then on[#on + 1] = p.id end
		end
		return on
	end

	-- Safe / no teleport: remote join + remote hits, same as fast AutoFarm.
	-- Legit: one "Group Select Coin" sends every pet at once (_G.GingerGroupSend = false: one by one); remotes as last fallback.
	-- Game logic: a single select takes a free pet (or one from another coin), and if all pets
	-- are already on this coin it recalls them, so never click more times than there are pets.
	local function breakGinger(coin, alive, legit)
		local id = coinId(coin)
		local startWorld = Library.WorldCmds.Get()
		local joined, lastJoin = {}, 0
		local clicks, clickAt, joinedByRemote = 0, 0, 0
		local startAt = os.clock()
		local lastHp, lastProgress = coin:GetAttribute("Health"), startAt
		local remote = not legit
		-- Legit: a remote "Join Coin" is invisible to the game (pets stay behind the player and cannot be sent by hand),
		-- so pets are sent through the game and the server list is only used to check the result
		local getCoins, leave, onServer, readyAt = nil, nil, 0, nil
		if legit then
			getCoins = findRemote(Library.Network.Invoke, "_remoteFunction", "RemoteFunction", "Get Coins")
			leave = findRemote(Library.Network.Invoke, "_remoteFunction", "RemoteFunction", "Leave Coin")
		end
		Ginger.target, Ginger.joined = id, joined
		-- a removed coin fades out before it is destroyed: the fade already means "broken"
		local model, alpha, faded = nil, 0, false

		while alive() and coin.Parent do
			local m = coin:FindFirstChild("Coin")
			if m and m:IsA("BasePart") then
				if m ~= model then
					model, alpha = m, m.Transparency
				elseif m.Transparency > alpha + 0.01 then
					faded = true
					break
				end
			end
			local now = os.clock()
			local hp = coin:GetAttribute("Health")
			if hp and hp <= 0 then break end
			if hp ~= lastHp then lastHp, lastProgress = hp, now end
			if now - lastProgress > 90 then break end

			local pets = GetEquippedPets()
			local missing = {}
			for _, p in ipairs(pets) do
				if not joined[p.id] then missing[#missing + 1] = p.id end
			end
			Ginger.status = string.format("Breaking: %d/%d pets, HP %s", legit and not remote and onServer or #pets - #missing, #pets, tostring(hp))

			if legit and not remote then
				local pos, origin = getPos(coin), getRootPos()
				local near = pos ~= nil and origin ~= nil and (pos - origin).Magnitude <= baseRadius()
				local ready = near and (coinUsable(coin) or now - startAt > 4) and not Library.Variables.Teleporting
				if not ready then
					lastProgress = now
				elseif now >= clickAt then
					readyAt = readyAt or now
					if _G.GingerDesyncTest and remotesReady() then
						_G.GingerDesyncTest = false
						netJoin(id, missing)
					end
					local on = serverPets(getCoins, id, pets)
					local confirmed = (Legit.sel[id] or 0) >= startAt
					onServer = on and #on or (confirmed and #pets or 0)
					if confirmed and onServer >= #pets then
						clicks = #pets
						Ginger.sentAt = Ginger.sentAt or os.clock()
						clickAt = os.clock() + 2
					else
						-- the server has the pets but the game never showed them: take them off and send again
						if not confirmed and on and #on > 0 and leave then
							timed(3, leave.InvokeServer, leave, id, on)
							task.wait(0.2)
						end
						local t0 = os.clock()
						Legit.requested[id] = t0
						if _G.GingerGroupSend ~= false then
							pcall(Library.Signal.Fire, "Group Select Coin", coin)
						else
							legitSelect(coin)
						end
						while alive() and coin.Parent and (Legit.sel[id] or 0) < t0 and os.clock() - t0 < 1.5 do
							task.wait(0.03)
						end
						local sent = (Legit.sel[id] or 0) >= t0
						if sent then
							Ginger.sentAt = Ginger.sentAt or os.clock()
							clicks = math.max(clicks, 1)
							lastProgress = os.clock()
						end
						clickAt = os.clock() + ((sent and _G.GingerGroupSend == false) and 0.05 or 1)
					end
				end
				local stalled = os.clock() - lastProgress > math.max(3, tonumber(CONFIG.LegitFallback) or 0)
				if stalled and clicks > 0 and remotesReady() then
					for _, p in ipairs(pets) do netHit(id, p.id) end
				end
				-- last resort for AFK: the game did not send a single pet for a long time
				local after = tonumber(CONFIG.GingerRemoteAfter) or 0
				remote = after > 0 and clicks == 0 and onServer == 0 and readyAt ~= nil and os.clock() - readyAt > after
			end

			if remote and remotesReady() then
				if #missing > 0 and now - lastJoin > 0.5 then
					lastJoin = now
					local ok, res = netJoin(id, missing)
					if ok and type(res) == "table" then
						local accepted, any = {}, false
						for _, petId in ipairs(missing) do
							if res[petId] == true then accepted[#accepted + 1] = petId end
						end
						for _, v in pairs(res) do
							if v == true then any = true break end
						end
						if #accepted == 0 and any then accepted = missing end
						for _, petId in ipairs(accepted) do
							joined[petId] = true
							joinedByRemote += 1
						end
					end
				end
				local reps = legit and 1 or math.max(1, math.floor(tonumber(CONFIG.HitsPerPet) or 1))
				for _ = 1, reps do
					for petId in pairs(joined) do netHit(id, petId) end
				end
			end

			_G.GingerPetsInfo = string.format("mode %s, pets on server %d/%d, shown by game %s, joined by remote %d, HP %s",
				legit and "legit" or "fast", onServer, #pets, tostring((Legit.sel[id] or 0) >= startAt), joinedByRemote,
				tostring(coin:GetAttribute("Health")))
			task.wait(math.max(0.01, tonumber(CONFIG.HitInterval) or 0.1))
		end

		local hp = coin:GetAttribute("Health")
		local gone = faded or not coin.Parent or (hp ~= nil and hp <= 0)
		Ginger.target = nil
		return gone and (next(joined) ~= nil or clicks > 0 or onServer > 0) and Library.WorldCmds.Get() == startWorld
	end

	-- test: how the pets were sent to the last chest + last error
	-- test of the stuck pets fix: _G.GingerDesyncTest = true (the next legit chest gets a remote join first)
	_G.GingerPetsTest = function()
		local info = _G.GingerPetsInfo or "no chest yet"
		if _G.GingerError then info = info .. " | error: " .. _G.GingerError end
		notify(info)
		return info
	end

	legitWalk = function(pos, alive)
		return walkTo(standPoint({ Position = pos }), 8, 90, alive)
	end

	local function nearestPadArea()
		local root = select(2, charParts())
		local okM, map = pcall(Library.WorldCmds.GetMap)
		local tps = okM and typeof(map) == "Instance" and map:FindFirstChild("Teleports")
		if not (root and tps) then return nil end
		local best, bestD
		for _, tp in ipairs(tps:GetChildren()) do
			if tp:IsA("BasePart") and areaUsable(tp.Name) then
				local d = (tp.Position - root.Position).Magnitude
				if not bestD or d < bestD then best, bestD = tp.Name, d end
			end
		end
		return best
	end

	local function placeAt(cf)
		local hum, root = charParts()
		if not hum then return false end
		root.Parent:PivotTo(cf)
		root.AssemblyLinearVelocity = Vector3.zero
		return true
	end

	local function hideUnder(pos, loc, depth)
		-- Safe Teleport may be turned off in the middle of a trip
		if _G.GingerMode and _G.GingerMode() ~= "safe" then return end
		local anchor = pos + Vector3.new(0, 3, 0)
		local eggTP = _G.EggTools and _G.EggTools.SafeTP
		if eggTP then eggTP.release() end
		local first = not Safe.Enabled
		if first then
			Safe.Enabled = true
			Safe.Gen += 1
		end
		Safe.Anchor, Safe.Loc = anchor, loc
		safeGoTo(anchor, depth or CONFIG.GingerDepth)
		if first then
			table.insert(Safe.Conns, RunService.Stepped:Connect(safeNoclip))
			table.insert(Safe.Conns, RunService.Heartbeat:Connect(function() pcall(safeHold) end))
		end
	end

	-- Depth is measured from the floor: chest parts are unreliable while it is still spawning.
	local function hideUnderChest(coin)
		local pos, loc = getPos(coin), coinLocation(coin)
		local pad = padOf(loc)
		local floorY = pad and pad.Position.Y
		if not floorY then
			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.FilterDescendantsInstances = { LocalPlayer.Character, CoinsFolder, PetsFolder }
			local hit = Workspace:Raycast(pos + Vector3.new(0, 5, 0), Vector3.new(0, -80, 0), params)
			floorY = hit and hit.Position.Y or pos.Y - 10
		end
		hideUnder(Vector3.new(pos.X, math.min(floorY, pos.Y), pos.Z), loc, CONFIG.GingerFightDepth)
	end

	local function sinkOnArrival(area, sink)
		return RunService.Heartbeat:Connect(function()
			pcall(function()
				local pad, root = padOf(area), getRoot()
				if not (pad and root) then return end
				local d = root.Position - pad.Position
				if d.Y > -6 and Vector3.new(d.X, 0, d.Z).Magnitude < 30 then sink(pad) end
			end)
		end)
	end

	-- delay in seconds: GUI slider (random = 0..value), CONFIG ranges without the GUI
	local function gingerDelay(name)
		if _G.GingerDelayCfg then
			local value, random = _G.GingerDelayCfg(name)
			value = tonumber(value)
			if value then return random and math.random() * value or value end
		end
		if name == "Loot" then return tonumber(CONFIG.GingerLootWait) or 1.5 end
		local range = CONFIG["Ginger" .. name .. "Pause"]
		if name == "Stay" then range = { CONFIG.GingerLingerMin, CONFIG.GingerLingerMax } end
		return range[1] + math.random() * math.max(0, range[2] - range[1])
	end

	-- test: _G.GingerDelaysTest() rolls every delay once
	_G.GingerDelaysTest = function()
		local parts = {}
		for _, name in ipairs({ "Arrive", "Walk", "Loot", "Stay", "Leave", "Back", "Resume" }) do
			parts[#parts + 1] = string.format("%s %.1f", name, gingerDelay(name))
		end
		local info = table.concat(parts, ", ")
		notify(info)
		return info
	end

	local function gingerTrip(area, tok)
		Ginger.busy = true
		_G.GingerBusy = true
		local t0 = os.clock()
		while _G.RankTripBusy and os.clock() - t0 < 60 do task.wait(0.3) end
		_G.RankTripBusy = true

		-- remember the activity before NewCommand cancels it; the egg manager resumes it after the chest
		if LegitEgg.on and AutoFarm.Enabled and Legit.on and _G.GingerMode and _G.GingerMode() == "legit" then
			LegitEgg.resume = LegitEgg.resume or (LegitEgg.tripping and "egg" or "farm")
		end
		AutoFarm.NewCommand()
		local function alive()
			return Ginger.on and Ginger.token == tok
		end

		t0 = os.clock()
		while (LegitEgg.moving or LegitEgg.atEgg) and os.clock() - t0 < 15 do task.wait(0.3) end
		local prevPause = _G.EggPlainPause
		_G.EggPlainPause = true

		local home, moved, hideBack = nil, false, false
		local roamed = false
		local mode = _G.GingerMode and _G.GingerMode() or "plain"
		local paused, lingered = false, false
		_G.GingerPauses = {}

		local function pause(name, label, active)
			if mode ~= "legit" or (_G.GingerHopOn and _G.GingerHopOn()) then return end
			local sec = gingerDelay(name)
			_G.GingerPauses[name] = math.floor(sec * 10 + 0.5) / 10
			local untilT = os.clock() + sec
			while active() and os.clock() < untilT do
				Ginger.status = string.format("%s, %d s", label, math.ceil(untilT - os.clock()))
				task.wait(0.1)
			end
		end

		local ok, err = pcall(function()
			local _, root = charParts()
			if not root then return end
			-- return point = spot ABOVE the location, even if the player is under it now
			local cf, under = root.CFrame, false
			local eggs = _G.EggTools
			if Safe.Anchor and safeStanding(root.Position) then
				cf, under = CFrame.new(Safe.Anchor) * cf.Rotation, true
			elseif eggs and eggs.SafeTP and eggs.SafeTP.standing(root.Position) then
				cf, under = cf + Vector3.new(0, eggs.SafeTP.DEPTH, 0), true
			end
			hideBack = mode == "safe" and (under or AutoFarm.Enabled or (eggs and eggs.AutoOpen.Enabled) or false)
			local world = Library.WorldCmds.Get()
			home = { world = world, area = nearestPadArea() or firstArea(world) or cannonArea(world), cf = cf }

			if not (hopFast() and _G.GingerHopOn and _G.GingerHopOn()) then task.wait(0.2) end
			pcall(AutoFarm.SafeStop, mode == "safe")
			AutoFarm.Stop()

			local chest = findGinger()
			if not chest then
				if not area then return end
				Ginger.status = "Teleporting to " .. area
				moved = true
				local conn = mode == "safe" and sinkOnArrival(area, function(pad) hideUnder(pad.Position, area) end)
				local okT, tpOk, why = pcall(teleportToArea, area, alive)
				if conn then conn:Disconnect() end
				if not okT then error(tpOk) end
				if not tpOk then return end
				local pad = mode == "safe" and not findGinger() and padOf(area)
				if pad then hideUnder(pad.Position, area) end
				pause("Arrive", "Arrived", alive)
				paused = true
				local w0 = os.clock()
				local searchTime = tonumber(_G.GingerSearchTime and _G.GingerSearchTime()) or 20
				local spot = nil
				while alive() and not chest and os.clock() - w0 < searchTime do
					chest = findGinger()
					if not chest then
						if mode == "legit" then
							roamed = true
							local function waiting()
								return alive() and not findGinger() and os.clock() - w0 < searchTime
							end
							if not ROAM.tour(area, waiting) then
								spot = roam(spot, waiting)
							end
							task.wait(0.1)
						else
							task.wait(hopQuick() and 0.05 or 0.5)
						end
					end
				end
			end

			if chest and alive() then
				local pos = getPos(chest)
				local _, r = charParts()
				moved = true
				local coinArea = coinLocation(chest)
				local done, broke = false, false
				local function attack()
					local okB, res = pcall(breakGinger, chest, alive, mode == "legit")
					broke, done = okB and res == true, true
					_G.GingerError = not okB and tostring(res) or nil
					-- one chest per server: the GUI hops as soon as this flag is set, without finishing the walk
					if broke and alive() and _G.GingerHopOn and _G.GingerHopOn() then
						local extra = hopFast() and tonumber(_G.GingerHopLootWait) or 0
						if extra > 0 then task.wait(extra) end
						_G.GingerBrokenAt = os.clock()
						_G.GingerBrokenHere = true
					end
				end
				local function walking()
					return alive() and not done
				end
				if mode == "legit" then
					local far = not roamed and r ~= nil and (r.Position - pos).Magnitude > 80
					local hopping = _G.GingerHopOn and _G.GingerHopOn()
					-- without Server Hop a far chest: teleport first, then send the pets
					-- (pets sent from far away stay behind and only the remote hits work)
					if far and not hopping then
						Ginger.status = "Teleporting to " .. tostring(coinArea)
						teleportToArea(coinArea, walking)
						paused = false
					end
					if not paused then pause("Arrive", "Arrived", walking) end
					-- send the pets, the character walks at the same time (after a pause without Server Hop)
					Ginger.sentAt = nil
					task.spawn(attack)
					if not hopping then
						-- pets are sent only near the chest, so do not wait forever
						local s0 = os.clock()
						while walking() and not Ginger.sentAt and os.clock() - s0 < 6 do task.wait(0.1) end
						if Ginger.sentAt then pause("Walk", "Pets sent", walking) end
					end
					if far and hopping then
						teleportToArea(coinArea, walking)
					end
					local radius = ROAM.chestRadius(chest)
					if walking() then
						walkTo(ROAM.chestSpot(pos, radius), 6, 40, walking)
					end
					local state = {}
					while alive() and not done do
						local _, cur = charParts()
						if cur and flat(cur.Position, pos) < radius + 30 then
							ROAM.perform(state, pos, radius, walking)
						else
							fidget()
						end
						task.wait(0.1)
					end
				else
					if mode == "safe" then
						hideUnderChest(chest)
					else
						placeAt(CFrame.new(standPoint({ Position = pos })))
					end
					attack()
				end
				if alive() then
					Ginger.done[chest] = true
					local hopping = _G.GingerHopOn and _G.GingerHopOn()
					local lootWait = not hopping and gingerDelay("Loot") or 0
					if lootWait > 0 then task.wait(lootWait) end

					-- stay near the chest for a random time, a new chest ends the wait
					if mode == "legit" and not hopping and done then
						lingered = true
						local stay = tonumber(_G.GingerLinger) or gingerDelay("Stay")
						_G.GingerLastLinger = stay
						if stay > 0 then
							if onHover() and math.random() < 0.5 then setHover(false) end
							local untilT = os.clock() + stay
							-- a new chest ends the wait, but not before the minimum stay
							local minT = os.clock() + math.min(stay, 2)
							while alive() and os.clock() < untilT and (not Ginger.pending or os.clock() < minT) do
								Ginger.status = string.format("Staying at the chest, %d s", math.ceil(untilT - os.clock()))
								fidget()
								task.wait(0.1)
							end
						end
					end
				end
			end
		end)
		Ginger.target = nil
		if onHover() and not (_G.GingerBrokenHere and hopFast()) then pcall(setHover, false) end
		-- Safe Teleport + server hop: stay hidden until the hop instead of surfacing
		local stayUnder = mode == "safe" and _G.GingerBrokenHere and _G.GingerHopOn and _G.GingerHopOn()
		if stayUnder then
			task.spawn(function()
				while Ginger.on and Ginger.token == tok and _G.GingerHopOn() do
					task.wait(0.5)
				end
				if not (Ginger.busy or Ginger.sweeping or AutoFarm.Enabled) then pcall(AutoFarm.SafeStop) end
			end)
		else
			pcall(AutoFarm.SafeStop, mode == "safe")
		end

		local resume = mode == "legit" and LegitEgg.on and LegitEgg.resume
		if resume and moved and not _G.GingerBrokenHere then pause("Leave", "Leaving", alive) end

		if not resume and moved and home and home.area and not _G.GingerBrokenHere and env.__PetToolsRun == RUN_ID then
			Ginger.status = "Returning to " .. home.area
			local function yes() return env.__PetToolsRun == RUN_ID end
			pause("Leave", "Leaving", alive)
			Ginger.status = "Returning to " .. home.area
			local back, why = false, nil
			local function homeCF()
				local eggs = _G.EggTools
				if hideBack and _G.GingerMode() == "safe" and eggs and eggs.SafeTP then return eggs.SafeTP.dest(home.cf) end
				return home.cf
			end
			local conn = hideBack and sinkOnArrival(home.area, function() placeAt(homeCF()) end)
			for _ = 1, 2 do
				local okT, r, w = pcall(teleportToArea, home.area, yes)
				back, why = okT and r == true, w or r
				if back then break end
				task.wait(1)
			end
			if conn then conn:Disconnect() end
			if back and mode == "legit" then
				pause("Back", "Back", alive)
				AutoFarm.NewCommand() -- the cannon flight must not count as manual movement
				local shift = Vector3.zero
				if _G.GingerHuman() then
					shift = Vector3.new(math.random() - 0.5, 0, math.random() - 0.5) * 8
					local floor = ROAM.ground(home.cf.Position + shift)
					if not floor or math.abs(floor.Y - home.cf.Position.Y) > 4 then shift = Vector3.zero end
				end
				walkTo(home.cf.Position + shift, 10, 120, yes)
				pause("Resume", "Resuming", alive)
			elseif back then
				placeAt(homeCF())
				task.wait(0.3)
				placeAt(homeCF())
			end
		end

		PetController.Reset()
		_G.EggPlainPause = prevPause
		_G.RankTripBusy = false
		_G.GingerBusy = false
		Ginger.busy = false
	end

	-- test: _G.GingerTripTest("Area name") runs a chest trip without a chest (about 20 sec), then the activity must resume
	_G.GingerTripTest = function(area)
		if not Ginger.on or Ginger.busy or Ginger.sweeping then return "turn on Gingerbread Farm and wait until it is idle" end
		if not Library.Directory.Areas[area] then return "unknown area: " .. tostring(area) end
		task.spawn(gingerTrip, area, Ginger.token)
		return "started"
	end

	-- test: _G.SmartState()
	_G.SmartState = function()
		local info = string.format("trip %s, resume %s, go rich %s, status: %s", tostring(LegitEgg.tripping == true),
			tostring(LegitEgg.resume), tostring(CONFIG.LegitEggGoRich), tostring(LegitEgg.status))
		notify(info)
		return info
	end

	-- Server Hop: visits every teleport world (not cannon worlds, chests do not spawn there) and looks for a chest.
	-- Returns "found", "empty", "busy" or "stopped". wanted() = false cancels it.
	function AutoFarm.GingerSweep(wanted)
		if not Ginger.on then return "stopped" end
		if Ginger.busy or Ginger.sweeping or _G.GingerConfigReady == false then return "busy" end
		if Ginger.pending or findGinger() then return "found" end

		local tok = Ginger.token
		local function alive()
			return Ginger.on and Ginger.token == tok and (not wanted or wanted() and true or false)
		end
		local function found()
			return Ginger.pending ~= nil or findGinger() ~= nil
		end

		local t0 = os.clock()
		while alive() and (_G.RankTripBusy or LegitEgg.moving or LegitEgg.atEgg) and os.clock() - t0 < 30 do task.wait(0.3) end
		if not alive() then return "stopped" end
		if _G.RankTripBusy then return "busy" end

		Ginger.sweeping = true
		_G.GingerSweeping = true
		Instant.all = true
		Instant.apply(true)
		_G.GingerBusy, _G.RankTripBusy = true, true
		local prevPause = _G.EggPlainPause
		_G.EggPlainPause = true
		local mode = _G.GingerMode and _G.GingerMode() or "plain"

		local ok = pcall(function()
			AutoFarm.NewCommand()
			pcall(AutoFarm.SafeStop, mode == "safe")
			AutoFarm.Stop()

			local c0 = os.clock()
			while alive() and not charParts() and os.clock() - c0 < 20 do task.wait(0.5) end

			local instant = _G.GingerInstantCheck and _G.GingerInstantCheck()
			local legitCheck = not instant and _G.GingerLocationCheck and _G.GingerLocationCheck()
			local current = Library.WorldCmds.Get()

			-- locations of a world that have a teleport, in the order of the game teleporter
			local function areasOf(world)
				local gui = Library.GUI and Library.GUI.Teleport
				local holder = gui and gui.Holder
				local list = {}
				for name, def in pairs(Library.Directory.Areas) do
					if def.world == world and areaUsable(name) then
						local button = holder and holder:FindFirstChild(name)
						list[#list + 1] = { name = name, order = button and button.LayoutOrder or math.huge }
					end
				end
				table.sort(list, function(x, y)
					if x.order ~= y.order then return x.order < y.order end
					return x.name < y.name
				end)
				return list
			end

			local function teleport(area)
				for _ = 1, 2 do
					pcall(AutoFarm.SafeStop, mode == "safe")
					AutoFarm.NewCommand()
					local conn = mode == "safe" and sinkOnArrival(area, function(pad) hideUnder(pad.Position, area) end)
					local okT, res = pcall(teleportToArea, area, alive)
					if conn then conn:Disconnect() end
					if okT and res == true then return true end
					if not alive() or found() then break end
					task.wait(0.5)
				end
				return false
			end

			-- waits only until the coins stop appearing, so nothing is skipped
			local function settle(old)
				local SETTLE, MAX_WAIT = 0.3, 15
				local w0 = os.clock()
				local peak, grewAt = 0, w0
				while alive() and not found() and os.clock() - w0 < MAX_WAIT do
					local count = 0
					for coin in pairs(CoinManager.AllCoins) do
						if not old[coin] then count += 1 end
					end
					if count > peak then peak, grewAt = count, os.clock() end
					if peak > 0 and os.clock() - grewAt >= SETTLE then break end
					task.wait(0.05)
				end
			end

			-- the server's coin list: the game draws these coins with a random delay of up to 10 sec
			local request = instant and findRemote(Library.Network.Invoke, "_remoteFunction", "RemoteFunction", "Get Coins")
			local warned = false

			local chestId, chestData
			-- true = chest in this world, false = no chest, nil = no usable answer
			local function askServer(old)
				if not request then return nil end
				local oldIds = {}
				for coin in pairs(old) do oldIds[coinId(coin)] = true end
				for _ = 1, 3 do
					local res = timed(5, request.InvokeServer, request)
					local list = res[1] and res[2]
					if type(list) == "table" and next(list) then
						local stale, chest = false, false
						for id, data in pairs(list) do
							-- coins of the previous world: the server has not moved the player yet
							if oldIds[tostring(id)] then stale = true break end
							if type(data) == "table" and type(data.n) == "string" and (tonumber(data.h) or 1) > 0
								and data.n:lower():find("gingerbread chest", 1, true) then
								chest = true
								chestId, chestData = tostring(id), data
							end
						end
						if not stale then return chest end
					end
					if not alive() or found() then break end
					task.wait(0.3)
				end
				return nil
			end

			local worlds, seen = {}, {}
			local started = os.clock()
			for _, def in pairs(Library.Directory.Areas) do
				local world = def.world
				if world and world ~= current and not seen[world] then
					seen[world] = true
					local areas = areasOf(world)
					if #areas > 0 then
						worlds[#worlds + 1] = { world = world, areas = areas }
					end
				end
			end
			table.sort(worlds, function(x, y) return tostring(x.world) < tostring(y.world) end)
			-- the current world goes first: its locations are visited only with the location check
			table.insert(worlds, 1, { world = current, areas = legitCheck and areasOf(current) or {}, here = true })
			_G.GingerSweepWorlds = {}

			for i, w in ipairs(worlds) do
				if not alive() or found() then return end
				Ginger.status = string.format("Checking world %s (%d/%d)", tostring(w.world), i, #worlds)
				-- coins that existed before the teleport belong to the previous world
				local old = {}
				if not w.here then
					for coin in pairs(CoinManager.AllCoins) do old[coin] = true end
				end

				-- 1 sec between worlds (legit options only)
				if not w.here and not hopFast() then
					local d0 = os.clock()
					while alive() and not found() and os.clock() - d0 < 1 do task.wait(0.05) end
					if not alive() or found() then return end
				end

				local arrived = w.here or teleport(w.areas[1].name)
				if arrived then
					table.insert(_G.GingerSweepWorlds, tostring(w.world))
					local answer
					if instant then answer = askServer(old) end
					if instant and answer == nil and not warned then
						warned = true
						notify("Get Coins gave no answer, using the normal check")
					end
					-- the location check runs right away, while the coins are still loading
					if legitCheck then
						for j = w.here and 1 or 2, #w.areas do
							if not alive() or found() then return end
							local area = w.areas[j].name
							Ginger.status = "Checking location " .. area
							if teleport(area) then
								local w0 = os.clock()
								while alive() and not found() and os.clock() - w0 < (hopFast() and 0.1 or 0.3) do task.wait() end
							end
						end
					end
					if answer == nil then
						-- coins that are still loading are not skipped
						settle(old)
					elseif answer then
						-- the chest is on the server: wait until the game draws it
						Ginger.status = "Chest found, waiting for it to appear"
						local w0 = os.clock()
						while alive() and not found() and os.clock() - w0 < 15 do
							if os.clock() - w0 > 0.3 then Instant.draw(chestId, chestData) end
							task.wait(0.05)
						end
					end
				end
			end
			_G.GingerSweepTime = os.clock() - started
			if instant then
				notify(string.format("Checked %d worlds in %.1f sec", #_G.GingerSweepWorlds, os.clock() - started))
			end
		end)

		if onHover() then pcall(setHover, false) end
		pcall(AutoFarm.SafeStop, mode == "safe")
		PetController.Reset()
		_G.EggPlainPause = prevPause
		_G.GingerBusy, _G.RankTripBusy = false, false
		Ginger.sweeping = false
		_G.GingerSweeping = false
		Instant.all = false
		if Ginger.on then Instant.apply(false) end

		if Ginger.on and Ginger.token == tok and found() then return "found" end
		if not ok or not alive() then return "stopped" end
		return "empty"
	end

	local function onAnnounce(text)
		if not Ginger.on or type(text) ~= "string" then return end
		text = text:gsub("<[^>]->", ""):gsub("%s+", " ")
		local area = text:match("[Gg]ingerbread [Cc]hest has spawned in (.-) %(")
		if not area then return end
		for name in pairs(Library.Directory.Areas) do
			if name:lower() == area:lower() then
				if Ginger.lastArea ~= name or os.clock() - (Ginger.lastAt or 0) > 30 then
					Ginger.lastArea, Ginger.lastAt, Ginger.pending = name, os.clock(), name
				end
				return
			end
		end
	end

	function AutoFarm.SetGinger(on)
		on = on and true or false
		if on == Ginger.on or not (Library and Library.Directory) then return end
		Ginger.on = on
		Ginger.token += 1
		for _, c in ipairs(Ginger.conns) do c:Disconnect() end
		table.clear(Ginger.conns)
		Ginger.pending, Ginger.reactAt, Ginger.seen = nil, nil, nil
		if not on then
			Ginger.status = "Off"
			Instant.restore()
			return
		end

		local function watch(obj)
			if not (obj:IsA("TextLabel") or obj:IsA("TextButton")) then return end
			table.insert(Ginger.conns, obj:GetPropertyChangedSignal("Text"):Connect(function() onAnnounce(obj.Text) end))
		end
		for _, d in ipairs(LocalPlayer.PlayerGui:GetDescendants()) do watch(d) end
		table.insert(Ginger.conns, LocalPlayer.PlayerGui.DescendantAdded:Connect(function(d)
			watch(d)
			if d:IsA("TextLabel") then onAnnounce(d.Text) end
		end))
		pcall(function()
			table.insert(Ginger.conns, game:GetService("TextChatService").MessageReceived:Connect(function(m) onAnnounce(m.Text) end))
		end)

		Instant.apply(false)
		local tok = Ginger.token
		task.spawn(function()
			while Ginger.on and Ginger.token == tok do
				if not Ginger.busy and not Ginger.sweeping and _G.GingerConfigReady ~= false then
					Ginger.status = "Waiting for a Gingerbread Chest"
					local chest = findGinger()
					if Ginger.pending or chest then
						-- reaction delay (GUI slider) + up to 20% random, so the trip does not start the same instant every time.
						-- Not used with Server Hop.
						local delay = not (_G.GingerHopOn and _G.GingerHopOn())
							and tonumber(_G.GingerReactDelay and _G.GingerReactDelay()) or 0
						if delay > 0 and not Ginger.reactAt then
							-- random delay: 0..slider, otherwise exactly the slider
							local wait = delay
							if _G.GingerRandomDelay and _G.GingerRandomDelay() then
								wait = delay * math.random()
							end
							_G.GingerLastDelay = wait
							Ginger.reactAt = os.clock() + wait
						end
						if chest then Ginger.seen, Ginger.seenWorld = chest, Library.WorldCmds.Get() end
						local left = delay > 0 and Ginger.reactAt - os.clock() or 0
						if left > 0 then
							Ginger.status = string.format("Chest spawned, going in %d s", math.ceil(left))
						else
							-- someone else broke the chest while we were waiting (same world only: elsewhere it can't be seen)
							local broken = Ginger.seen and not chest and not Ginger.seen.Parent
								and Ginger.seenWorld == Library.WorldCmds.Get()
							local area = Ginger.pending
							Ginger.pending, Ginger.reactAt, Ginger.seen = nil, nil, nil
							if not broken then gingerTrip(area, tok) end
						end
					else
						Ginger.reactAt, Ginger.seen = nil, nil
					end
				end
				task.wait(_G.GingerNoDelay ~= false and 0.05 or 0.3)
			end
		end)
	end

	function AutoFarm.GingerState()
		if Ginger.busy or Ginger.sweeping or Ginger.pending or findGinger() then return "chest" end
		if not next(CoinManager.AllCoins) then return "loading" end
		return "none"
	end

	function AutoFarm.GetGingerStatus()
		return Ginger.status
	end

	function AutoFarm.GingerJoined(cid, pets)
		if Ginger.target ~= tostring(cid) then return false end
		for _, id in pairs(pets) do Ginger.joined[tostring(id)] = true end
		return true
	end

end

local destroyed, sigConn, tools = false, nil, nil

local function destroy()
	if destroyed then return end
	destroyed = true
	if sigConn then pcall(function() sigConn:Disconnect() end) end
	local current = env.__PetToolsRun == RUN_ID
	if current then env.__PetToolsOff = true end
	LegitEgg.on = false
	LegitEgg.token += 1
	_G.EggPlainPause = false
	pcall(AutoFarm.SetGinger, false)
	pcall(AutoFarm.SafeStop)
	pcall(AutoFarm.Stop)
	for _, c in ipairs(CoinManager.Connections) do pcall(function() c:Disconnect() end) end
	table.clear(CoinManager.Connections)
	if current then _G.PetsManualJoin = nil end
	if _G.PetTools == tools then _G.PetTools = nil end
end

tools = {
	GetPetCount = function() return #GetEquippedPets() end,
	CoinManager = CoinManager,
	PetController = PetController,
	AutoFarm = AutoFarm,
	Config = CONFIG,
	Destroy = destroy,
}
_G.PetTools = tools

local sig = env.PetsSignal
if sig and sig.OnClose then
	sigConn = sig.OnClose(destroy)
end