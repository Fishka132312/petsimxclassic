-- Gingerbread Farm standalone (Pet Simulator X): check every world -> break the chest with pets -> hop to a small server.dqwqe
-- Put it into the executor autoexec folder; no GUI or AutoFarm.lua needed. _G.GingerSolo = false stops it.
local CONFIG = {
	ServerWait = 3,      -- seconds to wait for a chest in a freshly joined server
	WorldWait = 2,       -- seconds to wait for a chest after changing world
	LootWait = 3,        -- seconds to stay after breaking the chest
	StallTimeout = 90,   -- give up if chest HP does not change for this long
	RejoinBlock = 15 * 60,
	Folder = "GingerSolo",
	IdAttr = "ID",
	OwnerAttr = "Owner",
}

if not game:IsLoaded() then game.Loaded:Wait() end

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local StarterGui = game:GetService("StarterGui")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TeleportService = game:GetService("TeleportService")
local Http = game:GetService("HttpService")
local LocalPlayer = Players.LocalPlayer

local env = (getgenv and getgenv()) or _G
local RUN_ID = (env.__GingerSoloRun or 0) + 1
env.__GingerSoloRun = RUN_ID
_G.GingerSolo = true
_G.GingerSoloSkip = false

local function alive()
	return env.__GingerSoloRun == RUN_ID and _G.GingerSolo ~= false
end

local function notify(text)
	pcall(function()
		StarterGui:SetCore("SendNotification", { Title = "Ginger Farm", Text = text, Duration = 5 })
	end)
end

local things = Workspace:WaitForChild("__THINGS", 60)
local CoinsFolder = things and things:WaitForChild("Coins", 60)
local PetsFolder = things and things:WaitForChild("Pets", 60)
if not (CoinsFolder and PetsFolder) then
	notify("Game folders not found")
	return
end

local Library
do
	local fw = ReplicatedStorage:WaitForChild("Framework", 60)
	local mod = fw and fw:WaitForChild("Library", 60)
	local ok, lib = pcall(function() return require(mod) end)
	if ok and type(lib) == "table" then
		local t0 = os.clock()
		while not lib.Loaded and os.clock() - t0 < 60 do task.wait(0.1) end
		if lib.Loaded then Library = lib end
	end
end
if not Library then
	notify("Game Library not loaded")
	return
end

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

local function changeWorld(area, world)
	local function there()
		local ok, w = pcall(Library.WorldCmds.Get)
		return ok and w == world and padOf(area) ~= nil and not Library.Variables.Teleporting
	end
	local function waitThere(sec)
		local t0 = os.clock()
		while not there() and os.clock() - t0 < sec do task.wait(0.2) end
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
	if WC.Get() ~= a.world then
		if changeWorld(area, a.world) then return true end
		Library.Variables.Teleporting = true
		if not loadWorld(a.world) then return false, "world failed to load" end
	end
	local pad = padOf(area)
	if not pad then return false, "no teleport pad for the area" end
	local hum, root = charParts()
	if not hum then return false, "character not ready" end
	local remote = findRemote(Library.Network.Fire, "_remoteEvent", "RemoteEvent", "Performed Teleport")
	if not remote then return false, "Performed Teleport remote not found" end
	pcall(Library.Signal.Fire, "Teleporting")
	task.wait(0.25)
	local cf = pad.CFrame
	root.Parent:PivotTo(cf + cf.UpVector * (hum.HipHeight + root.Size.Y / 2))
	remote:FireServer(area)
	task.wait(0.25)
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
				task.wait(0.5)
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

local function chestPos(coin)
	local p = coin:FindFirstChild("POS") or coin:FindFirstChild("Coin")
	return p and p:IsA("BasePart") and p.Position or nil
end

local done = setmetatable({}, { __mode = "k" })

local function findChest()
	for _, coin in ipairs(CoinsFolder:GetChildren()) do
		local hp = coin:GetAttribute("Health")
		if not done[coin] and chestPos(coin) and not (hp and hp <= 0)
			and tostring(coin:GetAttribute("Name")):lower():find("gingerbread chest", 1, true) then
			return coin
		end
	end
	return nil
end

local function waitForChest(sec)
	local t0 = os.clock()
	while alive() and not _G.GingerSoloSkip do
		local chest = findChest()
		if chest then return chest end
		local waited = os.clock() - t0
		local loaded = #CoinsFolder:GetChildren() > 0
		if waited > sec * 3 or (waited > sec and loaded) then break end
		task.wait(0.2)
	end
	return nil
end

local function breakChest(coin)
	local join = findRemote(Library.Network.Invoke, "_remoteFunction", "RemoteFunction", "Join Coin")
	local hit = findRemote(Library.Network.Fire, "_remoteEvent", "RemoteEvent", "Farm Coin")
	if not (join and hit) then
		notify("Pet remotes not found")
		return false
	end

	local pos = chestPos(coin)
	local _, root = charParts()
	if root and pos then
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = { LocalPlayer.Character, CoinsFolder, PetsFolder }
		local side = pos + Vector3.new(6, 0, 0)
		local ray = Workspace:Raycast(side + Vector3.new(0, 8, 0), Vector3.new(0, -60, 0), params)
		root.Parent:PivotTo(CFrame.new(side.X, (ray and ray.Position.Y or pos.Y) + 4, side.Z))
		root.AssemblyLinearVelocity = Vector3.zero
	end

	local id = tostring(coin:GetAttribute("ID") or coin.Name)
	local joined, lastJoin = {}, 0
	local lastHp, lastChange = coin:GetAttribute("Health"), os.clock()

	while alive() and coin.Parent and not _G.GingerSoloSkip do
		local hp = coin:GetAttribute("Health")
		if hp and hp <= 0 then break end
		if hp ~= lastHp then lastHp, lastChange = hp, os.clock() end
		if os.clock() - lastChange > CONFIG.StallTimeout then break end

		local missing = {}
		for _, pet in ipairs(GetEquippedPets()) do
			if not joined[pet.id] then missing[#missing + 1] = pet.id end
		end
		if #missing > 0 and os.clock() - lastJoin > 2 then
			lastJoin = os.clock()
			local ok, res = pcall(join.InvokeServer, join, id, missing)
			if ok and type(res) == "table" then
				for _, petId in ipairs(missing) do
					if res[petId] == true then joined[petId] = true end
				end
			end
		end
		for petId in pairs(joined) do hit:FireServer(id, petId) end
		task.wait(0.1)
	end

	local hp = coin:GetAttribute("Health")
	return (not coin.Parent or (hp ~= nil and hp <= 0)) and next(joined) ~= nil
end

local function otherWorlds()
	local current = Library.WorldCmds.Get()
	local list, seen = {}, {}
	for name, def in pairs(Library.Directory.Areas) do
		local world = def.world
		if world and world ~= current and not seen[world] then
			local area = firstArea(world) or (areaUsable(name) and name) or nil
			if area then
				seen[world] = true
				list[#list + 1] = { world = world, area = area }
			end
		end
	end
	table.sort(list, function(x, y) return tostring(x.world) < tostring(y.world) end)
	return list
end

local function tryChest(chest)
	if not chest then return false end
	notify("Chest found, attacking")
	local broke = breakChest(chest)
	done[chest] = true
	if broke then task.wait(CONFIG.LootWait) end
	return broke
end

-- returns after the chest is broken or every world is checked
local function sweep()
	if tryChest(waitForChest(CONFIG.ServerWait)) then return end
	for _, w in ipairs(otherWorlds()) do
		if not alive() or _G.GingerSoloSkip then return end
		notify("Checking world " .. tostring(w.world))
		local ok, arrived = pcall(teleportByPad, w.area, alive)
		if ok and arrived and tryChest(waitForChest(CONFIG.WorldWait)) then return end
	end
end

local file = CONFIG.Folder .. "/visited.json"

local function loadVisited()
	local list = {}
	pcall(function()
		for serverId, at in pairs(Http:JSONDecode(readfile(file))) do
			if os.time() - at < CONFIG.RejoinBlock then list[serverId] = at end
		end
	end)
	list[game.JobId] = os.time()
	pcall(function()
		if not isfolder(CONFIG.Folder) then makefolder(CONFIG.Folder) end
		writefile(file, Http:JSONEncode(list))
	end)
	return list
end

local function hop()
	local visited = loadVisited()
	local failed = false
	local conn = TeleportService.TeleportInitFailed:Connect(function(player)
		if player == LocalPlayer then failed = true end
	end)
	pcall(function()
		local cursor
		for _ = 1, 3 do
			local url = ("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&excludeFullGames=true&limit=100"):format(game.PlaceId)
			if cursor then url = url .. "&cursor=" .. Http:UrlEncode(cursor) end
			local data = Http:JSONDecode(game:HttpGet(url))
			local servers = {}
			for _, s in ipairs(data.data) do
				if not visited[s.id] and s.playing and s.playing < s.maxPlayers - 1 then
					servers[#servers + 1] = s
				end
			end
			table.sort(servers, function(x, y) return x.playing < y.playing end)
			for _, s in ipairs(servers) do
				if not alive() then return end
				failed = false
				local ok = pcall(function()
					TeleportService:TeleportToPlaceInstance(game.PlaceId, s.id, LocalPlayer)
				end)
				if not ok then failed = true end
				local t0 = os.clock()
				while not failed and os.clock() - t0 < 10 do task.wait(0.5) end
				task.wait(1)
			end
			cursor = data.nextPageCursor
			if not cursor then return end
			task.wait(2)
		end
	end)
	conn:Disconnect()
end

task.spawn(function()
	local t0 = os.clock()
	while alive() and not (charParts() and Library.WorldCmds.Get()) and os.clock() - t0 < 60 do task.wait(0.3) end
	while alive() do
		local ok = pcall(sweep)
		if not alive() then return end
		_G.GingerSoloSkip = false
		if not ok then notify("Sweep error") end
		notify("Hopping")
		hop()
		task.wait(10) -- reached only if no server was joined
	end
end)
