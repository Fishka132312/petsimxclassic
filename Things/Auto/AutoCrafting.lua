-- AutoMachines: Golden + Rainbow + Dark Matter + Fuse + Auto Craft by pet count. Controlled by petsimx.lua via _G and getgenv() state:
-- _G.AutoGoldenCraft / AutoGoldenPets(1-6) -> env.__AutoGolden.goToMachine()
-- _G.AutoRainbowCraft / AutoRainbowPets(1-6) -> env.__AutoRainbow.goToMachine()
-- _G.AutoDarkMatter / AutoDarkMatterPets(1-6) -> env.__AutoDarkMatter.goToMachine() / GetStatus() / GetAutoCraftStatus() / collectNow()
-- _G.AutoFuse / AutoFusePets(3-12), _G.AutoCraftByInventory / AutoCraftPetCount(100-1000), _G.SafeTeleport
-- MachineTP (Fuse / Enchant Machine, env.__MachineTP) also lives here.
-- Legit Teleport (_G.LegitTeleport): game teleport to the area nearest the machine, walk there, craft every 3s,
-- then teleport home and walk back (AutoFarm.lua: LegitTeleport / LegitWalk).
-- Re-running calls env.__AutoMachines.Destroy() (RUN_ID blocks overlap). env.PetsSignal calls Destroy on GUI close.
local env = (getgenv and getgenv()) or _G
local UMB_KEY, HOOK_KEY = "__AutoMachines", "__AutoMachinesHook"

if env[UMB_KEY] and env[UMB_KEY].Destroy then
	pcall(env[UMB_KEY].Destroy)
end
local RUN_ID = (env.__AutoMachinesRun or 0) + 1
env.__AutoMachinesRun = RUN_ID
env.__AutoMachinesOff = false

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer

local Library = require(RS:WaitForChild("Framework"):WaitForChild("Library"))
while not Library.Loaded do RunService.Heartbeat:Wait() end
if env.__AutoMachinesRun ~= RUN_ID then return end

local Dir = Library.Directory
local WC = Library.WorldCmds

local function stopCrafterState(s)
	if type(s) ~= "table" then return end
	local wasRunning = s.running
	s.active, s.running, s.tping, s.batch = false, false, false, false
	if s.thread then pcall(task.cancel, s.thread) end
	if type(s.connections) == "table" then
		for _, c in ipairs(s.connections) do pcall(function() c:Disconnect() end) end
	end
	if wasRunning then pcall(function() Library.Variables.UsingMachine = false end) end
end

-- teleport lock: only one module moves the player at a time
local tpBusy = false

local function timed(sec, fn, ...)
	local args, res = table.pack(...), nil
	task.spawn(function() res = table.pack(pcall(fn, table.unpack(args, 1, args.n))) end)
	local t0 = os.clock()
	while not res and os.clock() - t0 < sec do task.wait(0.05) end
	if not res then
		return table.pack(false, "timeout")
	end
	return res
end

local function getRoot()
	local ch = player.Character
	return ch and ch:FindFirstChild("HumanoidRootPart")
end

local function waitRoot(sec)
	local t0 = os.clock()
	local r = getRoot()
	while not r and os.clock() - t0 < (sec or 10) do
		task.wait(0.2)
		r = getRoot()
	end
	return r
end

local function stopVelocity(root)
	pcall(function()
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end)
end

-- Safe Teleport (_G.SafeTeleport): the player is put SAFE_DEPTH studs below the machine in an invisible noclip box.
-- Boxes are named MachineSafeBox so other scripts don't treat them as egg hideouts.
-- If the machine rejects actions at that depth, lower SAFE_DEPTH.
local SAFE_DEPTH = 15
local SafeTP = {
	DEPTH = SAFE_DEPTH, SIZE = 16, HEIGHT = 12, THICK = 4, MAXBOXES = 6,
	ORDER = {}, PARTS = {}, INFO = setmetatable({}, { __mode = "k" }), N = 0,
	NAME = "MachineSafeBox", CURRENT = nil,
	SAVED = setmetatable({}, { __mode = "k" }),
}
do
	local old = env.__MachineSafeConns
	if type(old) == "table" then
		for _, c in ipairs(old) do pcall(function() c:Disconnect() end) end
	end
	for _, o in ipairs(workspace:GetChildren()) do
		if o.Name == SafeTP.NAME then pcall(function() o:Destroy() end) end
	end
end

function SafeTP.on() return _G.SafeTeleport == true end

local function safeFootOffset()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local off = 3
	if hum and root then
		off = hum.HipHeight + root.Size.Y / 2
		local ok, bbCF, bbSize = pcall(function() return char:GetBoundingBox() end)
		if ok and bbCF and bbSize then
			local viaBox = root.Position.Y - (bbCF.Position.Y - bbSize.Y / 2)
			if viaBox > off and viaBox < 12 then off = viaBox end
		end
	end
	return off
end

function SafeTP.release()
	SafeTP.CURRENT = nil
	for d, was in pairs(SafeTP.SAVED) do
		if d.Parent then pcall(function() d.CanCollide = was end) end
		SafeTP.SAVED[d] = nil
	end
end

function SafeTP.clear()
	SafeTP.release()
	for k, f in pairs(SafeTP.PARTS) do
		SafeTP.PARTS[k] = nil
		pcall(function() f:Destroy() end)
	end
	table.clear(SafeTP.ORDER)
end

function SafeTP.box(pos)
	local foot = safeFootOffset()
	local S_, H, T = SafeTP.SIZE, SafeTP.HEIGHT, SafeTP.THICK
	local floorTop = pos.Y - foot - 0.2

	for _, f in pairs(SafeTP.PARTS) do
		local i = SafeTP.INFO[f]
		if f.Parent and i
			and math.abs(pos.X - i.cx) <= S_ / 2 - 2 and math.abs(pos.Z - i.cz) <= S_ / 2 - 2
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
	local W = S_ + 2 * T
	local midY = floorTop + H / 2
	local floor = mk(SafeTP.NAME, Vector3.new(W, T, W), Vector3.new(cx, floorTop - T / 2, cz))
	mk("Ceiling", Vector3.new(W, T, W), Vector3.new(cx, floorTop + H + T / 2, cz), floor)
	mk("WallPX", Vector3.new(T, H, W), Vector3.new(cx + S_ / 2 + T / 2, midY, cz), floor)
	mk("WallNX", Vector3.new(T, H, W), Vector3.new(cx - S_ / 2 - T / 2, midY, cz), floor)
	mk("WallPZ", Vector3.new(W, H, T), Vector3.new(cx, midY, cz + S_ / 2 + T / 2), floor)
	mk("WallNZ", Vector3.new(W, H, T), Vector3.new(cx, midY, cz - S_ / 2 - T / 2), floor)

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

-- real target -> CFrame DEPTH lower + box; unchanged if Safe Teleport is off
function SafeTP.dest(cf)
	if not SafeTP.on() then
		if next(SafeTP.PARTS) then SafeTP.clear() end
		return cf
	end
	local low = cf + Vector3.new(0, -SafeTP.DEPTH, 0)
	SafeTP.box(low.Position)
	return low
end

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

-- on stop: lift the player out of the box so they don't fall under the map
function SafeTP.shutdown()
	local ch = player.Character
	local root = ch and ch:FindFirstChild("HumanoidRootPart")
	if root and SafeTP.standing(root.Position) then
		SafeTP.release()
		root.CFrame = root.CFrame + Vector3.new(0, SafeTP.DEPTH, 0)
		stopVelocity(root)
	end
	SafeTP.clear()
end

-- above-ground position (for machine distance): adds DEPTH inside the box
function SafeTP.real(pos)
	if SafeTP.standing(pos) then return pos + Vector3.new(0, SafeTP.DEPTH, 0) end
	return pos
end

do
	local function noclip()
		local f = SafeTP.CURRENT
		if not f then return end
		if not f.Parent or not SafeTP.on() then
			SafeTP.release()
			return
		end
		local ch = player.Character
		if not ch then return end
		for _, d in ipairs(ch:GetDescendants()) do
			if d:IsA("BasePart") then
				if SafeTP.SAVED[d] == nil then SafeTP.SAVED[d] = d.CanCollide end
				if d.CanCollide then d.CanCollide = false end
			end
		end
	end
	local c1 = RunService.Stepped:Connect(noclip)

	local c2 = RunService.Heartbeat:Connect(function()
		local f = SafeTP.CURRENT
		if f and not SafeTP.on() then
			local ch = player.Character
			local root = ch and ch:FindFirstChild("HumanoidRootPart")
			if root and SafeTP.standing(root.Position) then
				root.CFrame = root.CFrame + Vector3.new(0, SafeTP.DEPTH, 0)
				stopVelocity(root)
			end
			SafeTP.clear()
			return
		end
		noclip()
		f = SafeTP.CURRENT
		if not f then return end
		local i = SafeTP.INFO[f]
		local ch = player.Character
		local root = ch and ch:FindFirstChild("HumanoidRootPart")
		if not (i and f.Parent and root) then return end
		local p = root.Position
		local half = SafeTP.SIZE / 2
		local dx, dz = p.X - i.cx, p.Z - i.cz
		local ceilY = i.floorTop + SafeTP.HEIGHT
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
	env.__MachineSafeConns = { c1, c2 }
end

local function curWorld()
	local ok, w = pcall(WC.Get)
	return ok and w or nil
end

local function areaUsable(an)
	local a = an and Dir.Areas[an]
	if not a then return false end
	local ok, res = pcall(function()
		return WC.HasAccess(a.world) and WC.HasArea(an) and WC.HasTeleport(an)
	end)
	return ok and res and true or false
end

-- a world without teleports (Christmas Event): returns its area, AutoFarm.lua gets back there by the cannon
local function cannonHome()
	local af = _G.PetTools and _G.PetTools.AutoFarm
	local world = curWorld()
	if not (af and af.LegitTeleport) or not world or world == "Spawn" then return nil end
	local ok, pick = pcall(function()
		if not (Dir.Worlds[world] and WC.HasAccess(world)) then return nil end
		local found
		for name, a in pairs(Dir.Areas) do
			if a.world == world then
				if WC.HasTeleport(name) then return nil end
				if WC.HasArea(name) then found = name end
			end
		end
		return found
	end)
	return ok and pick or nil
end

local function townArea()
	if areaUsable("Town") then return "Town" end
	local firstWorld, order
	for wn, w in pairs(Dir.Worlds) do
		local o = w.worldOrder or math.huge
		if not order or o < order then firstWorld, order = wn, o end
	end
	local pick, bestMult
	for an, a in pairs(Dir.Areas) do
		if a.world == firstWorld and not a.hidden then
			local m = a.mult or math.huge
			if not bestMult or m < bestMult then pick, bestMult = an, m end
		end
	end
	return pick
end

local function inMachineWorld(area)
	local a = area and Dir.Areas[area]
	return a ~= nil and curWorld() == a.world
end

local function machinePos(inst)
	if inst:IsA("Model") then return inst:GetPivot().Position end
	return inst.Position
end

-- ctx = { exact = name in map.Interactive, match = function(lowerName) -> bool, cache }
local function findModel(ctx, area)
	if not inMachineWorld(area) then ctx.cache = nil; return nil end
	local c = ctx.cache
	if c and c.Parent and c:IsDescendantOf(workspace) then return c end
	ctx.cache = nil

	local okMap, map = pcall(WC.GetMap)
	local hasMap = okMap and typeof(map) == "Instance"
	if hasMap then
		local inter = map:FindFirstChild("Interactive")
		local exact = inter and inter:FindFirstChild(ctx.exact)
		if exact and (exact:IsA("Model") or exact:IsA("BasePart")) then
			ctx.cache = exact
			return exact
		end
	end

	local camera = workspace.CurrentCamera
	local roots = {}
	if hasMap then roots[#roots + 1] = map end
	roots[#roots + 1] = workspace
	for _, root in ipairs(roots) do
		local part
		for _, d in ipairs(root:GetDescendants()) do
			if (d:IsA("Model") or d:IsA("BasePart")) and ctx.match(d.Name:lower())
				and not (camera and d:IsDescendantOf(camera))
				and not (player.Character and d:IsDescendantOf(player.Character)) then
				if d:IsA("Model") then ctx.cache = d; return d end
				part = part or d
			end
		end
		if part then ctx.cache = part; return part end
	end
	return nil
end

local function listMachineNames()
	local names, seen = {}, {}
	for _, d in ipairs(workspace:GetDescendants()) do
		if (d:IsA("Model") or d:IsA("BasePart")) and d.Name:lower():find("machine", 1, true) then
			local full = d:GetFullName()
			if not seen[full] and #names < 12 then seen[full] = true; names[#names + 1] = full end
		end
	end
	return names
end

local isExec = isexecutorclosure or checkclosure or function() return false end
local GC
local function findFn(name, marker)
	if not (getgc and islclosure) then return nil end
	GC = GC or getgc()
	for _, f in ipairs(GC) do
		if type(f) == "function" and islclosure(f) and not isExec(f) and debug.info(f, "n") == name then
			local ok, consts = pcall(debug.getconstants, f)
			if not ok or type(consts) ~= "table" or table.find(consts, marker) then return f end
		end
	end
end

local function manualTeleport(area)
	if Library.Variables.Teleporting then return false, "You are already teleporting!" end
	if not WC.CanDoAction() then return false, "Cannot perform actions right now" end
	local a = Dir.Areas[area]
	if not a then return false, "Unknown area!" end
	if not (WC.HasAccess(a.world) and WC.HasArea(area) and WC.HasTeleport(area)) then
		return false, "no access to the world/area or teleport is not bought"
	end
	if WC.Get() ~= a.world and not WC.Load(a.world) then return false, "World failed to load!" end
	local map = WC.GetMap()
	local tp = map and map.Teleports and map.Teleports:FindFirstChild(area)
	if not tp then return false, "No such teleport for area!" end
	local char = player.Character or player.CharacterAdded:Wait()
	local hum = char:WaitForChild("Humanoid")
	local root = char:WaitForChild("HumanoidRootPart")
	Library.Variables.Teleporting = true
	Library.Signal.Fire("Teleporting")
	task.wait(0.25)
	local cf = tp.CFrame
	char:PivotTo(cf + cf.UpVector * (hum.HipHeight + root.Size.Y / 2))
	pcall(Library.Network.Fire, "Performed Teleport", area)
	task.wait(0.25)
	Library.Variables.Teleporting = false
	return true
end

local TeleportFn
do
	local okF, f = pcall(function()
		if getsenv then
			for _, d in ipairs(player.PlayerScripts:GetDescendants()) do
				if d.Name == "Teleport" and (d:IsA("LocalScript") or d:IsA("ModuleScript")) then
					local ok, senv = pcall(getsenv, d)
					if ok and type(senv) == "table" and type(senv.Teleport) == "function" then return senv.Teleport end
				end
			end
		end
		return findFn("Teleport", "You are already teleporting!")
	end)
	TeleportFn = (okF and f) or manualTeleport
end

local function arrived(area)
	local a = Dir.Areas[area]
	if not a or curWorld() ~= a.world then return false end
	local ok, map = pcall(WC.GetMap)
	return ok and typeof(map) == "Instance" and map.Parent ~= nil and map:FindFirstChild("Teleports") ~= nil
end

local function canAct()
	local oe = Library.Variables.OpeningEgg
	if oe and oe > 0 then return false end
	local ok, res = pcall(WC.CanDoAction)
	if ok and res == false then return false end
	return true
end

local function waitCanAct(sec, keepGoing)
	local t0 = os.clock()
	while keepGoing() and not canAct() and os.clock() - t0 < sec do task.wait(0.1) end
end

local function waitArrived(area, sec, keepGoing)
	local t0, started = os.clock(), false
	task.wait(0.3)
	while os.clock() - t0 < sec and keepGoing() do
		if Library.Variables.Teleporting then started = true end
		if not Library.Variables.Teleporting and arrived(area) then
			local c0 = os.clock()
			while not getRoot() and os.clock() - c0 < 10 do task.wait(0.2) end
			return true
		end
		if not started and os.clock() - t0 > 4 then return false end
		task.wait(0.2)
	end
	return false
end

local function areaPadPos(area)
	local ok, map = pcall(WC.GetMap)
	if not (ok and typeof(map) == "Instance") then return nil end
	local tps = map:FindFirstChild("Teleports")
	local tp = tps and tps:FindFirstChild(area)
	if not tp then return nil end
	if tp:IsA("BasePart") then return tp.Position end
	if tp:IsA("Model") then return tp:GetPivot().Position end
	return nil
end

local function waitLanded(area, startPos, sec)
	local t0 = os.clock()
	local lastP, stableSince = nil, nil
	while os.clock() - t0 < sec do
		local r = getRoot()
		local p = r and r.Position
		if p and not Library.Variables.Teleporting then
			local pad = areaPadPos(area)
			local moved = startPos == nil or (p - startPos).Magnitude > 20
			local near = pad ~= nil and Vector2.new(p.X - pad.X, p.Z - pad.Z).Magnitude < 80
			if moved or near then
				if lastP and (p - lastP).Magnitude < 0.5 then
					stableSince = stableSince or os.clock()
					if os.clock() - stableSince >= 0.3 then return true end
				else
					stableSince = nil
				end
			end
			lastP = p
		end
		task.wait(0.1)
	end
	return false
end

-- teleport methods in order; success = world actually changed and the character landed
local TELEPORT_STRATEGIES = {
	{ "game function", function(area)
		local r = timed(40, TeleportFn, area)
		if not r[1] then Library.Variables.Teleporting = false; return false, tostring(r[2]) end
		if not r[2] then return false, tostring(r[3]) end
		return true
	end },
	{ "Teleport window button", function(area)
		local gui = Library.GUI and Library.GUI.Teleport
		local btn = gui and gui.Holder and gui.Holder:FindFirstChild(area)
		if not btn then return false, "area button not found in the Teleport window: " .. area end
		local fired = false
		if firesignal then fired = pcall(firesignal, btn.Activated) end
		if not fired and getconnections then
			local okC, conns = pcall(getconnections, btn.Activated)
			if okC and type(conns) == "table" then
				for _, c in ipairs(conns) do if pcall(function() c:Fire() end) then fired = true end end
			end
		end
		if not fired then return false, "firesignal/getconnections are not available in this executor" end
		task.wait(0.6)
		return true
	end },
	{ "Force Teleport", function(area)
		local a = Dir.Areas[area]
		if not (a and WC.HasAccess(a.world) and WC.HasArea(area)) then return false, "no access to the area" end
		local r = timed(20, Library.Network.Invoke, "Force Teleport", area)
		if not r[1] then return false, tostring(r[2]) end
		if r[2] == false then return false, tostring(r[3]) end
		return true
	end },
}

local function safeTeleport(area, keepGoing, retries)
	local lastErr = "unknown"
	for attempt = 1, retries do
		for _, st in ipairs(TELEPORT_STRATEGIES) do
			if not keepGoing() then return false, "stopped" end
			waitCanAct(20, keepGoing)
			local r0 = getRoot()
			local startPos = r0 and r0.Position
			local okS, errS = st[2](area)
			if okS and waitArrived(area, 25, keepGoing) then
				waitLanded(area, startPos, 6)
				return true
			end
			errS = tostring(errS or "teleport did not start / world did not load")
			lastErr = st[1] .. ": " .. errS
			if errS:find("do not have access", 1, true) or errS:find("do not own", 1, true)
				or errS:find("Unknown area", 1, true) or errS:find("no access", 1, true) then
				return false, lastErr
			end
			if errS:find("already teleporting", 1, true) then
				if attempt >= 3 then Library.Variables.Teleporting = false end
				break
			end
			if errS:find("Cannot perform actions", 1, true) or errS:find("right now", 1, true) then break end
		end
		if attempt < retries then task.wait(0.5) end
	end
	return false, lastErr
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

-- gets _remoteFunction(name) -> RemoteFunction from Network.Invoke upvalues (calling Network.Invoke itself gets blocked and logged)
local function getResolver(carrier, wantName)
	if type(carrier) ~= "function" or not debug.getupvalues then return nil end
	local okU, ups = pcall(debug.getupvalues, carrier)
	if not okU or type(ups) ~= "table" then return nil end
	for _, f in pairs(ups) do
		if type(f) == "function" and dbgName(f) == wantName then return f end
	end
	return type(ups[2]) == "function" and ups[2] or nil
end

-- Dark Matter craft remote, shared by the hook and auto craft
local dmHolder = env.__AutoMachinesDMHolder or {}
env.__AutoMachinesDMHolder = dmHolder

-- Single __namecall hook: catches InvokeServer(uids) while Library.Variables.UsingMachine and picks the remote by the first pet:
-- normal -> Golden, golden -> Rainbow, rainbow -> Dark Matter. Installed once per session; env.__AutoMachinesOff makes it passive.
if not env[HOOK_KEY] then
	env[HOOK_KEY] = true
	env.__AutoMachinesPending = false
	if hookmetamethod and newcclosure and getnamecallmethod then
		local old
		old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
			if getnamecallmethod() == "InvokeServer" and not env.__AutoMachinesOff then
				local g, r, dh = env.__AutoGolden, env.__AutoRainbow, env.__AutoMachinesDMHolder
				local needG = g and g.active and not g.remote
				local needR = r and r.active and not r.remote
				local needD = dh and not dh.remote
				if (needG or needR or needD) and not env.__AutoMachinesPending and not checkcaller() then
					local uids = ...
					local vars = Library.Variables
					if vars and vars.UsingMachine and type(uids) == "table" then
						env.__AutoMachinesPending = true
						local remote = self
						task.defer(function()
							local okP, pet = pcall(function() return uids[1] and Library.PetCmds.Get(uids[1]) end)
							if okP and pet and not pet.dm then
								local gg, rr, dd = env.__AutoGolden, env.__AutoRainbow, env.__AutoMachinesDMHolder
								if pet.r then
									if dd and not dd.remote then dd.remote = remote end
								elseif pet.g then
									if rr and rr.active and not rr.remote then rr.remote = remote end
								else
									if gg and gg.active and not gg.remote then gg.remote = remote end
								end
							end
							env.__AutoMachinesPending = false
						end)
					end
				end
			end
			return old(self, ...)
		end))
	end
end

-- NEAR_DISTANCE: at the machine; FAR_DISTANCE: crafting fails beyond it; DELAY: pause between crafts (s)
local NEAR_DISTANCE = 40
local FAR_DISTANCE  = 60
local TELEPORT_RETRIES = 5
local MACHINE_FAIL_COOLDOWN = 8
local DELAY = 0.5

local LEGIT_CRAFT_DELAY = 3
local LEGIT_NEAR = 60

local function legitOn() return _G.LegitTeleport == true end

local function legitTools()
	if not legitOn() then return nil end
	local af = _G.PetTools and _G.PetTools.AutoFarm
	if af and af.LegitTeleport and af.LegitWalk then return af end
	return nil
end

-- returns aborted(), guarded keepGoing() for a trip that starts now
local function walkGuard(keepGoing)
	local af = legitTools()
	local epoch = af and af.WalkEpoch and af.WalkEpoch()
	local function aborted() return epoch ~= nil and af.WalkAborted(epoch) end
	return aborted, function() return not aborted() and keepGoing() end
end

-- delay before next craft: legit = exactly LEGIT_CRAFT_DELAY between crafts (spent = time already elapsed)
local function craftGap(spent, normal)
	if legitOn() then return math.max(0.1, LEGIT_CRAFT_DELAY - (spent or 0)) end
	return normal
end

-- pauses legit farm during a legit trip (same flag as Auto Rank Reward)
local holdCount, holdPrev = 0, nil
local function holdFarm(on)
	if on then
		holdCount += 1
		if holdCount == 1 then holdPrev = _G.RankTripBusy; _G.RankTripBusy = true end
	else
		holdCount = math.max(0, holdCount - 1)
		if holdCount == 0 then _G.RankTripBusy = holdPrev; holdPrev = nil end
	end
end

local function withFarmHold(fn, ...)
	local held = legitTools() ~= nil
	if held then holdFarm(true) end
	local r = table.pack(pcall(fn, ...))
	if held then holdFarm(false) end
	if not r[1] then error(r[2], 0) end
	return table.unpack(r, 2, r.n)
end

-- wait for the legit egg trip to finish (egg opening must not be interrupted)
local function legitWaitEggTrip(af, keepGoing)
	local t0 = os.clock()
	while af.IsMoving and af.IsMoving() and keepGoing() and os.clock() - t0 < 180 do task.wait(0.3) end
end

local function legitFlat(a, b)
	return Vector2.new(a.X - b.X, a.Z - b.Z).Magnitude
end

-- nearest area of this world to a point (by teleport pads) -> name, distance
local function nearestAreaTo(world, pos)
	local ok, map = pcall(WC.GetMap)
	local tps = ok and typeof(map) == "Instance" and map:FindFirstChild("Teleports")
	if not tps then return nil end
	local best, bd
	for _, tp in ipairs(tps:GetChildren()) do
		local a = Dir.Areas[tp.Name]
		if a and a.world == world and areaUsable(tp.Name) then
			local pp = tp:IsA("BasePart") and tp.Position or (tp:IsA("Model") and tp:GetPivot().Position) or nil
			if pp then
				local d = (pp - pos).Magnitude
				if not bd or d < bd then best, bd = tp.Name, d end
			end
		end
	end
	return best, bd
end

local function legitStandPoint(inst, fromPos)
	local cf, size
	if inst:IsA("Model") then cf, size = inst:GetBoundingBox() else cf, size = inst.CFrame, inst.Size end
	local center = cf.Position
	local radius = math.clamp(math.max(size.X, size.Z) / 2 + 7, 10, 25)
	local baseY = center.Y - size.Y / 2
	local dir0 = (fromPos - center) * Vector3.new(1, 0, 1)
	dir0 = dir0.Magnitude > 0.1 and dir0.Unit or Vector3.new(0, 0, 1)
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Exclude
	rp.FilterDescendantsInstances = { player.Character, inst }
	for i = 0, 7 do
		local dir = CFrame.Angles(0, i * math.pi / 4, 0):VectorToWorldSpace(dir0)
		local pp = center + dir * radius
		local hit = workspace:Raycast(Vector3.new(pp.X, baseY + 30, pp.Z), Vector3.new(0, -80, 0), rp)
		if hit and math.abs(hit.Position.Y - baseY) < 15 then
			return hit.Position + Vector3.new(0, 3.5, 0)
		end
	end
	local pp = center + dir0 * radius
	return Vector3.new(pp.X, baseY + 4, pp.Z)
end

-- legit: game teleport to the machine's world -> nearest area if needed -> walk. true | false, reason
local function legitGoToMachine(area, ctx, keepGoing)
	local af = legitTools()
	if not af then return false, "Legit Teleport needs the new AutoFarm.lua" end
	local a = area and Dir.Areas[area]
	if not a then return false, "unknown area " .. tostring(area) end
	SafeTP.release()
	local _, guarded = walkGuard(keepGoing)
	keepGoing = guarded
	legitWaitEggTrip(af, keepGoing)
	holdFarm(true)
	local ok, res, why = pcall(function()
		if not keepGoing() then return false, "stopped" end
		if curWorld() ~= a.world then
			local okT, errT = af.LegitTeleport(area, keepGoing)
			if not okT then return false, "teleport to '" .. area .. "' failed: " .. tostring(errT) end
			if curWorld() ~= a.world then return false, "the world did not change after the teleport" end
		end

		local inst = findModel(ctx, area)
		local t0, lastStream = os.clock(), 0
		while not inst and os.clock() - t0 < 20 and keepGoing() do
			local r0 = getRoot()
			if r0 and os.clock() - lastStream > 3 then
				lastStream = os.clock()
				pcall(function() player:RequestStreamAroundAsync(r0.Position) end)
			end
			task.wait(0.5)
			inst = findModel(ctx, area)
		end
		if not inst then return false, "machine model not found in '" .. area .. "'" end

		local root = waitRoot(10)
		if not root then return false, "character is not ready" end
		local mpos = machinePos(inst)
		if (root.Position - mpos).Magnitude <= NEAR_DISTANCE then return true end

		-- teleport to the area nearest the machine only if it is noticeably closer than we are
		local best, bd = nearestAreaTo(a.world, mpos)
		if best and bd and bd + 30 < (root.Position - mpos).Magnitude then
			local okT, errT = af.LegitTeleport(best, keepGoing)
			if not okT then return false, "teleport to '" .. best .. "' failed: " .. tostring(errT) end
			inst = findModel(ctx, area) or inst
			root = waitRoot(10)
			if not root then return false, "character is not ready" end
			mpos = machinePos(inst)
		end

		pcall(function() player:RequestStreamAroundAsync(mpos) end)
		local stand = legitStandPoint(inst, root.Position)
		af.LegitWalk(stand, 4, 120, keepGoing)
		root = getRoot()
		if root and (root.Position - machinePos(inst)).Magnitude <= NEAR_DISTANCE then return true end
		return false, "could not walk to the machine"
	end)
	holdFarm(false)
	if not ok then return false, tostring(res) end
	return res, why
end

-- Golden/Rainbow factory. State is in env[cfg.key]. Crafts when _G[cfg.flagCraft] and at the machine (or in state.runBatch mode).
-- Machines take turns via the env.__MachineCraftUntil lock.
local function createCrafter(cfg)
	local KEY = cfg.key

	local prev = env[KEY]
	local knownRemote = prev and prev.remote
	local prevWasCrafting = prev and prev.running
	if prev then stopCrafterState(prev) end
	if prevWasCrafting then Library.Variables.UsingMachine = false end

	_G[cfg.flagCraft] = false

	local state = { active = true, running = false, remote = knownRemote, thread = nil, connections = {} }
	env[KEY] = state
	local function isBusy() return state.running or state.tping end

	local function eligible(pet)
		local d = Dir.Pets[pet.id]
		if not d then return false end
		local r = d.rarity
		if d.isPremium or d.isGift then return false end
		if (pet.g and true or false) ~= cfg.wantGolden or pet.r or pet.dm or pet.l then return false end
		if r == "Event" or r == "Exclusive" then return false end
		if table.find(cfg.skipRarities, r) then return false end
		if Library.Shared.IsHardcore and not pet.hc then return false end
		return true
	end

	local function inBooth(uid)
		local ok, res = pcall(Library.Signal.Invoke, "Is Trading Booth Pet", uid)
		return ok and res
	end

	local function keepsAPet(chosen)
		local save = Library.Save.Get()
		if not save then return false end
		for _, p in ipairs(save.Pets) do
			if not (table.find(chosen, p.uid) or (not p.hc and Library.Shared.IsHardcore)) then return true end
		end
		return false
	end

	local used, badGroups = {}, {}

	local function findGroup(n)
		local save = Library.Save.Get()
		if not save then return nil end
		local groups, order = {}, {}
		for _, pet in ipairs(save.Pets) do
			if not used[pet.uid] and eligible(pet) then
				local key = pet.id .. "|" .. (pet.hc and "hc" or "") .. "|" .. (pet.sh and "sh" or "")
				if not badGroups[key] then
					if not groups[key] then
						groups[key] = { hc = pet.hc or false, uids = {}, name = Dir.Pets[pet.id].name }
						order[#order + 1] = key
					end
					table.insert(groups[key].uids, pet.uid)
				end
			end
		end

		local ready = {}
		for _, key in ipairs(order) do
			if #groups[key].uids >= n then ready[#ready + 1] = key end
		end
		if #ready == 0 then return nil end

		if cfg.randomGroup then
			for i = #ready, 2, -1 do
				local j = math.random(i)
				ready[i], ready[j] = ready[j], ready[i]
			end
		else
			table.sort(ready)
		end

		for _, key in ipairs(ready) do
			local g = groups[key]
			local chosen = {}
			for i = 1, n do chosen[i] = g.uids[i] end
			if keepsAPet(chosen) then return key, g, chosen end
		end
		return nil
	end

	local mctx = {
		exact = cfg.machineName,
		match = function(n)
			if not n:find("machine", 1, true) then return false end
			for _, w in ipairs(cfg.machineWords) do
				if n:find(w, 1, true) then return true end
			end
			return false
		end,
	}
	local machineFailUntil, noInstUntil = 0, 0

	local function machineArea()
		if areaUsable(cfg.machineArea) then return cfg.machineArea end
		return townArea()
	end

	local function isNearMachine(area)
		if not inMachineWorld(area) then return false end
		local inst = findModel(mctx, area)
		local root = getRoot()
		if not (inst and root) then return false end
		return (SafeTP.real(root.Position) - machinePos(inst)).Magnitude <= NEAR_DISTANCE
	end

	local function standPoint(inst, fromPos)
		local cf, size
		if inst:IsA("Model") then cf, size = inst:GetBoundingBox() else cf, size = inst.CFrame, inst.Size end
		local center = cf.Position
		local radius = math.clamp(math.max(size.X, size.Z) / 2 + 7, 10, 25)
		local baseY = center.Y - size.Y / 2
		local dir0 = (fromPos - center) * Vector3.new(1, 0, 1)
		dir0 = dir0.Magnitude > 0.1 and dir0.Unit or Vector3.new(0, 0, 1)
		local rp = RaycastParams.new()
		rp.FilterType = Enum.RaycastFilterType.Exclude
		rp.FilterDescendantsInstances = { player.Character, inst }
		for i = 0, 7 do
			local dir = CFrame.Angles(0, i * math.pi / 4, 0):VectorToWorldSpace(dir0)
			local p = center + dir * radius
			local hit = workspace:Raycast(Vector3.new(p.X, baseY + 30, p.Z), Vector3.new(0, -80, 0), rp)
			if hit and math.abs(hit.Position.Y - baseY) < 15 then
				return hit.Position + Vector3.new(0, 3.5, 0), center
			end
		end
		local p = center + dir0 * radius
		return Vector3.new(p.X, baseY + 4, p.Z), center
	end

	local function ensureAtMachine(force)
		local area = machineArea()
		if not area then return false, "no area with machines found" end
		if not force and isNearMachine(area) then return true end
		if machineFailUntil > os.clock() then return false, "machine unavailable (will retry later)" end

		local function fail(msg)
			machineFailUntil = os.clock() + MACHINE_FAIL_COOLDOWN
			return false, msg
		end

		if legitTools() then
			local okL, errL = legitGoToMachine(area, mctx, isBusy)
			if not okL then return fail(tostring(errL)) end
			return true
		end

		local teleported = false
		if not inMachineWorld(area) then
			local ok, err = safeTeleport(area, isBusy, TELEPORT_RETRIES)
			if not ok then return fail("teleport to '" .. area .. "' failed: " .. tostring(err)) end
			teleported = true
			if not inMachineWorld(area) then return fail("the world did not change after the teleport") end
		end

		local char = player.Character or player.CharacterAdded:Wait()
		local root = char:WaitForChild("HumanoidRootPart")
		local inst = findModel(mctx, area)
		if not inst and not teleported then
			local ok, err = safeTeleport(area, isBusy, TELEPORT_RETRIES)
			if not ok then return fail("teleport to '" .. area .. "' failed: " .. tostring(err)) end
			char = player.Character or player.CharacterAdded:Wait()
			root = char:WaitForChild("HumanoidRootPart")
		end
		local t0, lastStream = os.clock(), 0
		while not inst and os.clock() - t0 < 30 and isBusy() do
			inst = findModel(mctx, area)
			if not inst then
				if os.clock() - lastStream > 3 then
					lastStream = os.clock()
					pcall(function() player:RequestStreamAroundAsync(root.Position) end)
				end
				task.wait(0.5)
			end
		end
		if not inst then
			local nm = listMachineNames()
			return fail("model '" .. cfg.machineName .. "' not found. Similar objects: " .. (#nm > 0 and table.concat(nm, "; ") or "none"))
		end

		char = player.Character or player.CharacterAdded:Wait()
		root = char:WaitForChild("HumanoidRootPart")
		pcall(function() player:RequestStreamAroundAsync(machinePos(inst)) end)
		local stand, look = standPoint(inst, SafeTP.real(root.Position))
		char:PivotTo(SafeTP.dest(CFrame.lookAt(stand, Vector3.new(look.X, stand.Y, look.Z))))
		stopVelocity(root)
		task.wait(0.5)
		return true
	end

	local function nearMachine()
		local area = machineArea()
		if not area or not inMachineWorld(area) then return false end
		if os.clock() < noInstUntil then return false end
		local inst = findModel(mctx, area)
		local root = getRoot()
		if not (inst and root) then noInstUntil = os.clock() + 3; return false end
		return (SafeTP.real(root.Position) - machinePos(inst)).Magnitude <= FAR_DISTANCE
	end

	-- teleport without the tpBusy lock (caller holds it). Returns true | false, reason
	function state._go()
		if state.tping then return false, "already teleporting" end
		state.tping = true
		machineFailUntil, noInstUntil = 0, 0
		local ok, res, why = pcall(ensureAtMachine, true)
		state.tping = false
		if not ok then return false, tostring(res) end
		return res and true or false, why
	end

	function state.goToMachine()
		if tpBusy then return false, "another teleport is already running" end
		tpBusy = true
		local ok, why = state._go()
		tpBusy = false
		return ok, why
	end

	function state.stop() stopCrafterState(state) end

	local crafts, fails = 0, 0

	local function craftStep()
		if not nearMachine() then
			if not state.batch then task.wait(1) end
			return "far"
		end
		local n = math.clamp(math.floor(tonumber(_G[cfg.flagPets]) or cfg.petsPerCraft), 1, 6)
		local key, group, chosen = findGroup(n)
		if not key then
			used, badGroups = {}, {}
			if not state.batch then task.wait(2) end
			return "idle"
		end

		local blocked = false
		for _, uid in ipairs(chosen) do
			if inBooth(uid) then used[uid] = true; blocked = true end
		end
		if blocked then
			task.wait(cfg.blockedDelay)
			return "retry"
		end

		local rows = Library.RebornBalance.MachineRows(Library.Shared[cfg.oddsKey], group.hc)
		if #rows < n then
			n = #rows
			for i = #chosen, n + 1, -1 do chosen[i] = nil end
		end
		for _, uid in ipairs(chosen) do used[uid] = true end

		local tCraft = os.clock()
		while (env.__MachineCraftUntil or 0) > os.clock() do task.wait(0.05) end
		env.__MachineCraftUntil = os.clock() + 20
		Library.Variables.UsingMachine = true
		local res = table.pack(pcall(function() return state.remote:InvokeServer(chosen) end))
		if cfg.postWait > 0 then task.wait(cfg.postWait) end
		Library.Variables.UsingMachine = false
		env.__MachineCraftUntil = 0

		if res[1] and res[2] then
			crafts += 1
			fails = 0
		else
			fails += 1
			badGroups[key] = true
			if fails >= 3 then
				fails = 0
				task.wait(10)
				used, badGroups = {}, {}
			end
		end
		task.wait(craftGap(os.clock() - tCraft, DELAY))
		return (res[1] and res[2]) and "ok" or "fail"
	end

	function state.runBatch(maxSec)
		if not state.remote then state.batch = false; return 0, "remote not found (do one craft manually)" end
		state.batch = true
		local total, fails = 0, 0
		local t0 = os.clock()
		while state.active and os.clock() - t0 < (maxSec or 300) do
			local ok, r = pcall(craftStep)
			if not ok then
				Library.Variables.UsingMachine = false
				env.__MachineCraftUntil = 0
				break
			end
			if r == "ok" then
				total += 1; fails = 0
			elseif r == "idle" or r == "far" then
				break
			elseif r == "fail" then
				fails += 1
				if fails >= 6 then break end
			end
		end
		state.batch = false
		return total
	end

	local function nameScore(name)
		local l = name:lower()
		for _, bad in ipairs({ "get ", "odds", "info", "data", "cost", "check", "remaining", "^is ", "unlock", "claim" }) do
			if l:find(bad) then return -1 end
		end
		local sc = 0
		if l:find("^use") then sc += 3 end
		if l:find("convert") or l:find("craft") or l:find("activate") then sc += 2 end
		if l:find("machine") then sc += 2 end
		if l:find(cfg.searchWord, 1, true) then sc += 1 end
		return sc
	end

	local function findRemote()
		if not getgc then return nil, "getgc is not available" end
		local net = Library.Network
		local resolver = type(net) == "table" and getResolver(net.Invoke, "_remoteFunction")
		if not resolver then return nil, "_remoteFunction not found" end

		local okG, funcs = pcall(getgc, false)
		if not okG or type(funcs) ~= "table" then return nil, "getgc failed" end

		local seen, best = {}, nil
		for i, f in ipairs(funcs) do
			if type(f) == "function" then
				local okC, cons = pcall(debug.getconstants, f)
				if okC and type(cons) == "table" then
					for _, c in pairs(cons) do
						if type(c) == "string" and #c >= 4 and #c <= 60 and not seen[c]
							and c:lower():find(cfg.searchWord, 1, true) then
							seen[c] = true
							local ok, r = pcall(resolver, c)
							if ok and typeof(r) == "Instance" and r:IsA("RemoteFunction") then
								local sc = nameScore(c)
								if sc >= 0 and (not best or sc > best.score) then
									best = { name = c, remote = r, score = sc }
								end
							end
						end
					end
				end
			end
			if i % 3000 == 0 then task.wait() end
		end
		if best then return best.remote, best.name end
		return nil, "no suitable name found"
	end

	task.spawn(function()
		local tries = 0
		while state.active and not state.remote and tries < 12 do
			local r = findRemote()
			if r then
				if not state.remote then
					state.remote = r
				end
				return
			end
			tries += 1
			task.wait(5)
		end
	end)

	state.thread = task.spawn(function()
		local wasOn = false
		while state.active do
			local on = _G[cfg.flagCraft] and true or false
			if on and not wasOn then
				used, badGroups = {}, {}
				crafts, fails = 0, 0
			end
			wasOn = on

			if state.batch or _G.AutoCraftByInventory then
				state.running = false
				task.wait(0.2)
			elseif not on then
				state.running = false
				task.wait(0.1)
			elseif not state.remote then
				state.running = false
				task.wait(0.25)
			else
				state.running = true
				local ok = pcall(craftStep)
				if not ok then
					Library.Variables.UsingMachine = false
					env.__MachineCraftUntil = 0
					task.wait(1)
				end
			end
		end
	end)

	return state
end

local goldenState = createCrafter({
	title = "AutoGolden", key = "__AutoGolden",
	flagCraft = "AutoGoldenCraft", flagPets = "AutoGoldenPets", petsPerCraft = 6,
	machineName = "Golden Machine", machineWords = { "golden", "gold" }, machineArea = "Town",
	searchWord = "gold", oddsKey = "GoldMachineOdds",
	wantGolden = false,
	randomGroup = false, skipRarities = {},
	postWait = 0.5, blockedDelay = 0.1,
})

local rainbowState = createCrafter({
	title = "AutoRainbow", key = "__AutoRainbow",
	flagCraft = "AutoRainbowCraft", flagPets = "AutoRainbowPets", petsPerCraft = 6,
	machineName = "Rainbow Machine", machineWords = { "rainbow" }, machineArea = "Town",
	searchWord = "rainbow", oddsKey = "RainbowMachineOdds",
	wantGolden = true,
	randomGroup = true, skipRarities = {},
	postWait = 0, blockedDelay = 0.05,
})

-- Dark Matter: when save.DarkMatterQueue has a ready pet: save position -> machine (Tech world) -> Redeem All -> return.
-- _G.DarkMatterArea overrides the area.
local darkMatterApi
do
	local CHECK_INTERVAL    = 5
	local MACHINE_OFFSET    = 8
	local DM_TELEPORT_RETRIES = 6
	local FAIL_COOLDOWN     = 60
	local PAUSE_WHEN_INDEX  = true
	local PAUSE_WHEN_EGGS   = true
	local PAUSE_WHEN_HIDDEN = true
	local RETURN_TOLERANCE  = 12

	local KEY = "__AutoDarkMatter"
	if env[KEY] and env[KEY].Destroy then pcall(env[KEY].Destroy) end

	local S = {
		alive = true, busy = false, status = "Idle", failUntil = 0,
		foundArea = nil, scanAllDone = false, remotes = {}, lastFind = {},
	}
	local function alive() return S.alive end
	local function setStatus(text) S.status = tostring(text) end

	if _G.AutoDarkMatter == nil then _G.AutoDarkMatter = false end
	if Library.Shared.IsTradingPlaza then setStatus("Trading Plaza: teleports are disabled") end

	local mctx = {
		exact = "Dark Matter Machine",
		match = function(n)
			if not n:find("machine", 1, true) and not n:find("matter", 1, true) then return false end
			return n:find("dark matter", 1, true) or n:find("darkmatter", 1, true) or n:find("dark", 1, true)
		end,
	}

	local function areaCandidates(filter, limit)
		local list = {}
		for an, a in pairs(Dir.Areas) do
			if not a.hidden and filter(an, a) and areaUsable(an) then
				local w = Dir.Worlds[a.world]
				list[#list + 1] = { name = an, s1 = (w and w.worldOrder) or 0, s2 = a.mult or 0 }
			end
		end
		table.sort(list, function(x, y)
			if x.s1 ~= y.s1 then return x.s1 < y.s1 end
			if x.s2 ~= y.s2 then return x.s2 < y.s2 end
			return x.name < y.name
		end)
		local out = {}
		for i = 1, math.min(limit, #list) do out[i] = list[i].name end
		return out
	end

	local function areaList()
		local out, seen = {}, {}
		local function add(an)
			if an and not seen[an] and areaUsable(an) then
				seen[an] = true
				out[#out + 1] = an
			end
		end
		add(_G.DarkMatterArea)
		add(S.foundArea)
		for _, an in ipairs(areaCandidates(function(_, a) return tostring(a.world or ""):lower():find("tech", 1, true) ~= nil end, 2)) do add(an) end
		for _, an in ipairs(areaCandidates(function(an) return an:lower():find("tech", 1, true) ~= nil end, 1)) do add(an) end
		add(townArea())
		return out
	end

	local function goToMachineIn(area, ctx)
		ctx = ctx or mctx
		local a = Dir.Areas[area]
		if not a then return false, "unknown area " .. tostring(area) end
		if legitTools() then return legitGoToMachine(area, ctx, alive) end

		local teleported = false
		if curWorld() ~= a.world then
			local ok, err = safeTeleport(area, alive, DM_TELEPORT_RETRIES)
			if not ok then return false, "teleport to '" .. area .. "' failed: " .. tostring(err) end
			teleported = true
			if curWorld() ~= a.world then
				return false, "the world did not change after the teleport (now: " .. tostring(curWorld()) .. ")"
			end
		end

		local inst = findModel(ctx, area)
		if not inst and not teleported then
			local ok, err = safeTeleport(area, alive, DM_TELEPORT_RETRIES)
			if not ok then return false, "teleport to '" .. area .. "' failed: " .. tostring(err) end
		end
		local t0 = os.clock()
		while not inst and os.clock() - t0 < 12 and S.alive do
			inst = findModel(ctx, area)
			if not inst then task.wait(0.5) end
		end
		if not inst then return false, "machine model not found in '" .. area .. "'" end

		local root = waitRoot(10)
		local char = player.Character
		if not (root and char) then return false, "character is not ready" end
		local pos = machinePos(inst)
		local away = (SafeTP.real(root.Position) - pos) * Vector3.new(1, 0, 1)
		away = away.Magnitude > 0.1 and away.Unit or Vector3.new(0, 0, 1)
		char:PivotTo(SafeTP.dest(CFrame.new(pos + away * MACHINE_OFFSET + Vector3.new(0, 3, 0))))
		stopVelocity(root)
		task.wait(0.5)
		return true
	end

	local function goToMachine()
		local errs, seen = {}, {}
		local aborted = walkGuard(alive)
		local function try(an)
			if seen[an] or not S.alive or aborted() then return false end
			seen[an] = true
			local ok, err = goToMachineIn(an)
			if ok then
				S.foundArea = an
				return true
			end
			errs[#errs + 1] = an .. ": " .. tostring(err)
			if S.foundArea == an then S.foundArea = nil end
			return false
		end

		for _, an in ipairs(areaList()) do
			if try(an) then return true end
		end

		if not S.scanAllDone and S.alive and not aborted() then
			S.scanAllDone = true
			local byWorld = {}
			for an, a in pairs(Dir.Areas) do
				if not a.hidden and areaUsable(an) then
					local cur = byWorld[a.world]
					if not cur or (a.mult or 0) < cur.m then byWorld[a.world] = { n = an, m = a.mult or 0 } end
				end
			end
			local triedWorld = {}
			for an in pairs(seen) do
				local a = Dir.Areas[an]
				if a then triedWorld[a.world] = true end
			end
			for w, v in pairs(byWorld) do
				if not triedWorld[w] and try(v.n) then return true end
			end
		end

		return false, #errs > 0 and table.concat(errs, " | ") or "no suitable areas (set _G.DarkMatterArea = \"<area name>\")"
	end

	-- save.DarkMatterQueue = { slot -> { petId, readyTime, hardcore } }
	local function queue()
		local save = Library.Save.Get()
		local q = save and save.DarkMatterQueue
		return type(q) == "table" and q or {}
	end

	local function queueCount()
		local n = 0
		for _ in pairs(queue()) do n += 1 end
		return n
	end

	local t0s, c0s
	local function serverNow()
		if not t0s then
			t0s, c0s = os.time(), os.clock()
			task.spawn(function()
				local ok, t = pcall(Library.Network.Invoke, "Get OSTime")
				if ok and tonumber(t) then t0s, c0s = tonumber(t), os.clock() end
			end)
		end
		return t0s + (os.clock() - c0s)
	end

	local function readySlots()
		local list, now = {}, serverNow()
		for slot, q in pairs(queue()) do
			if type(q) == "table" and (tonumber(q.readyTime) or math.huge) - now <= 1 then
				list[#list + 1] = slot
			end
		end
		return list
	end

	local function nextLeft()
		local best, now = nil, serverNow()
		for _, q in pairs(queue()) do
			if type(q) == "table" and tonumber(q.readyTime) then
				local left = q.readyTime - now
				if not best or left < best then best = left end
			end
		end
		return best
	end

	local function fmt(sec)
		sec = math.max(0, math.floor(sec or 0))
		local ok, s = pcall(Library.Functions.TimeString, sec)
		if ok and type(s) == "string" then return s end
		return string.format("%d:%02d:%02d", sec // 3600, sec % 3600 // 60, sec % 60)
	end

	local function leftText(left)
		if left <= 1 then return "ready" end
		local m = math.ceil(left / 60)
		if m >= 60 then return string.format("%dh %dmin", m // 60, m % 60) end
		return m .. " min"
	end

	local function describePads()
		local rows, now = {}, serverNow()
		for slot, q in pairs(queue()) do
			if type(q) == "table" then
				local id = q.petId or q.id or q[1]
				local d = id and Dir.Pets[id]
				rows[#rows + 1] = {
					slot = slot,
					left = (tonumber(q.readyTime) or math.huge) - now,
					name = d and d.name or tostring(id or "?"),
				}
			end
		end
		if #rows == 0 then return "-" end
		table.sort(rows, function(a, b)
			if a.left ~= b.left then return a.left < b.left end
			return tostring(a.slot) < tostring(b.slot)
		end)
		local lines = {}
		for _, r in ipairs(rows) do
			lines[#lines + 1] = r.name .. " - " .. (r.left == math.huge and "?" or leftText(r.left))
		end
		return table.concat(lines, "\n")
	end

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

	local function getRemote(name)
		local r = S.remotes[name]
		if typeof(r) == "Instance" and r.Parent ~= nil then return r end
		S.remotes[name] = nil
		if os.clock() - (S.lastFind[name] or -1e9) < 30 then return nil end
		S.lastFind[name] = os.clock()
		local net = Library.Network
		local helper = type(net) == "table" and getResolver(net.Invoke, "_remoteFunction")
		if not helper then return nil end
		local found = safeResolve(helper, name)
		if found and found:IsA("RemoteFunction") then
			S.remotes[name] = found
			return found
		end
		return nil
	end

	local function invoke(name, ...)
		local args = table.pack(...)
		local r = getRemote(name)
		if r then
			return timed(15, function() return r:InvokeServer(table.unpack(args, 1, args.n)) end)
		end
		return timed(15, Library.Network.Invoke, name, table.unpack(args, 1, args.n))
	end

	local function collectReady()
		local ready = readySlots()
		if #ready == 0 then return false, "nothing is ready" end
		local before = queueCount()
		local function shrunk(sec)
			local t0 = os.clock()
			while queueCount() >= before and os.clock() - t0 < sec do task.wait(0.25) end
			return queueCount() < before
		end

		invoke("Redeem All Dark Matter Pets")
		if shrunk(3) then return true end

		for _, slot in ipairs(ready) do
			invoke("Redeem Dark Matter Pet", slot)
			task.wait(0.3)
		end
		if shrunk(3) then return true end
		return false, "the server did not give the pets (maybe they are not ready yet)"
	end

	local function nearestArea()
		local root = getRoot()
		if not root then return nil end
		local ok, map = pcall(WC.GetMap)
		local tps = ok and typeof(map) == "Instance" and map:FindFirstChild("Teleports")
		if not tps then return nil end
		local w = curWorld()
		local best, bd
		for _, tp in ipairs(tps:GetChildren()) do
			local a = Dir.Areas[tp.Name]
			if a and a.world == w then
				local pos = tp:IsA("BasePart") and tp.Position or (tp:IsA("Model") and tp:GetPivot().Position) or nil
				if pos then
					local d = (pos - root.Position).Magnitude
					if not bd or d < bd then best, bd = tp.Name, d end
				end
			end
		end
		return best
	end

	local function worldFallbackArea(world)
		local pick, bestMult
		for an, a in pairs(Dir.Areas) do
			if a.world == world and not a.hidden and areaUsable(an) then
				local m = a.mult or math.huge
				if not bestMult or m < bestMult then pick, bestMult = an, m end
			end
		end
		return pick
	end

	local function rememberPlace()
		local root = getRoot()
		if not root then return nil end
		local cf = root.CFrame
		if SafeTP.standing(root.Position) then cf = cf + Vector3.new(0, SafeTP.DEPTH, 0) end
		local cannon = cannonHome()
		return { world = curWorld(), cf = cf, area = cannon or nearestArea(), cannon = cannon }
	end

	-- legit: game teleport to own area (if other world or far) -> walk to the old position
	local function legitReturn(origin)
		local af = legitTools()
		if not af then return true end
		SafeTP.release()
		local _, alive = walkGuard(alive)
		legitWaitEggTrip(af, alive)
		holdFarm(true)
		local ok, res, why = pcall(function()
			local root = waitRoot(15)
			if not root then return false, "character is not ready" end
			local target = origin.cf.Position
			local sameWorld = origin.world == nil or curWorld() == origin.world
			if not (sameWorld and (root.Position - target).Magnitude <= LEGIT_NEAR) then
				local area = origin.area
				if not (area and (area == origin.cannon or areaUsable(area)) and Dir.Areas[area] and (origin.world == nil or Dir.Areas[area].world == origin.world)) then
					area = origin.world and worldFallbackArea(origin.world) or nil
				end
				if not area then return false, "no area to return to the world '" .. tostring(origin.world) .. "'" end
				local okT, errT = af.LegitTeleport(area, alive)
				if not okT then return false, "return teleport failed: " .. tostring(errT) end
				root = waitRoot(15)
				if not root then return false, "character is not ready" end
			end
			af.LegitWalk(target, 3, 120, alive)
			return true
		end)
		holdFarm(false)
		if not ok then return false, tostring(res) end
		return res, why
	end

	local function returnToPlaceRaw(origin)
		if not origin then return true end
		if legitTools() then return legitReturn(origin) end
		if origin.cannon and curWorld() ~= origin.world then
			local af = _G.PetTools and _G.PetTools.AutoFarm
			if not (af and af.LegitTeleport) then return false, "AutoFarm.lua is needed to use the cannon" end
			local okCall, ok, why = pcall(af.LegitTeleport, origin.cannon, alive)
			if not (okCall and ok) then return false, "cannon: " .. tostring(okCall and why or ok) end
		end
		if origin.world ~= nil and curWorld() ~= origin.world then
			local area = origin.area
			if not (area and areaUsable(area) and Dir.Areas[area] and Dir.Areas[area].world == origin.world) then
				area = worldFallbackArea(origin.world)
			end
			if not area then return false, "no area to return to the world '" .. tostring(origin.world) .. "'" end
			local ok, err = safeTeleport(area, alive, DM_TELEPORT_RETRIES)
			if not ok then return false, "return teleport failed: " .. tostring(err) end
			if curWorld() ~= origin.world then
				return false, "the world did not change on return (now: " .. tostring(curWorld()) .. ")"
			end
		end
		for _ = 1, 2 do
			local root = waitRoot(15)
			if not root then return false, "character is not ready" end
			root.CFrame = origin.cf
			stopVelocity(root)
			task.wait(0.4)
			root = getRoot()
			if root and (root.Position - origin.cf.Position).Magnitude <= RETURN_TOLERANCE then return true end
		end
		return true
	end

	local function returnToPlace(origin)
		SafeTP.release()
		local a, b = returnToPlaceRaw(origin)
		if a then SafeTP.clear() end
		return a, b
	end

	-- trip: save position -> machine -> collect -> return (return runs regardless of the result)
	local function runTrip()
		local origin = rememberPlace()
		if not origin then return false, "character is not ready" end

		local aborted = walkGuard(alive)
		if aborted() then return false, "stopped by the user" end
		if origin.cannon then holdFarm(true) end
		setStatus("Dark Matter: going to the machine...")
		waitCanAct(20, alive)
		local okM, errM = goToMachine()
		local collected, errC = false, nil
		if okM then
			setStatus("Dark Matter: collecting...")
			collected, errC = collectReady()
			task.wait(0.5)
		else
			errC = errM
		end

		setStatus("Dark Matter: returning...")
		local okR, errR = false, "stopped by the user"
		if not aborted() then okR, errR = returnToPlace(origin) end
		if origin.cannon then holdFarm(false) end

		if collected then
			setStatus("Dark Matter: collected" .. (okR and "" or " (could not return: " .. tostring(errR) .. ")"))
			return true
		end
		return false, tostring(errC or errR or "unknown")
	end

	local function inSafeBox()
		local root = getRoot()
		if not root then return false end
		for _, o in ipairs(workspace:GetChildren()) do
			if o:IsA("BasePart") and o.Name:sub(1, 10) == "SafeTPBox_" then
				local p = o.Position
				local half = o.Size.X / 2
				local floorTop = p.Y + o.Size.Y / 2
				if math.abs(root.Position.X - p.X) <= half and math.abs(root.Position.Z - p.Z) <= half
					and root.Position.Y >= floorTop - 1 and root.Position.Y <= floorTop + 16 then
					return true
				end
			end
		end
		return false
	end

	local function pausedReason()
		if PAUSE_WHEN_INDEX and _G.AutoIndexFarm then return "Auto Index is running" end
		if PAUSE_WHEN_EGGS then
			local tools = _G.EggTools
			if tools and tools.AutoOpen and tools.AutoOpen.Enabled then return "Auto Open Eggs is running" end
		end
		if PAUSE_WHEN_HIDDEN and inSafeBox() then return "you are hidden by Safe Teleport" end
		if Library.Variables.Teleporting then return "teleporting" end
		if tpBusy then return "another machine teleport is running" end
		return nil
	end

	local api = {}

	function api.IsBusy() return S.busy end
	function api.GetStatus() return S.status end

	function api.goToMachine()
		if S.busy then return false, "busy" end
		if tpBusy then return false, "another teleport is already running" end
		if Library.Shared.IsTradingPlaza then return false, "teleports are disabled in the Trading Plaza" end
		S.busy, tpBusy = true, true
		local ok, a, b = pcall(function()
			setStatus("Dark Matter: going to the machine...")
			waitCanAct(20, alive)
			return goToMachine()
		end)
		S.busy, tpBusy = false, false
		if not ok then
			setStatus("Dark Matter: error")
			return false, tostring(a)
		end
		setStatus(a and "Dark Matter: at the machine" or "Dark Matter: could not reach the machine")
		return a, b
	end

	function api.collectNow()
		if S.busy then return false, "busy" end
		if tpBusy then return false, "another teleport is already running" end
		if #readySlots() == 0 then return false, "no pet is ready" end
		S.busy, tpBusy = true, true
		local ok, a, b = pcall(withFarmHold, runTrip)
		S.busy, tpBusy = false, false
		if not ok then return false, tostring(a) end
		return a, b
	end

	function api.Destroy()
		S.alive = false
		if env[KEY] == api then env[KEY] = nil end
	end

	-- Auto Craft: when pet count >= _G.AutoCraftPetCount, visits Golden -> Fuse -> Rainbow -> Dark Matter,
	-- then returns the player. The Golden/Rainbow/Dark Matter/Fuse toggles only select machines.
	local DM_PETS_PER_CRAFT = 6
	local ORCH_CHECK, ORCH_COOLDOWN = 3, 60
	local orch = { status = "Auto Craft: off", failUntil = 0 }

	local function dmNameScore(name)
		local l = name:lower()
		if not (l:find("dark", 1, true) and (l:find("matter", 1, true) or l:find("machine", 1, true))) then return -1 end
		for _, bad in ipairs({ "get ", "odds", "info", "data", "cost", "check", "remaining", "^is ", "unlock", "claim",
			"redeem", "queue", "ready", "delete", "sell", "fuse", "lock", "favorite", "time" }) do
			if l:find(bad) then return -1 end
		end
		local sc = 0
		if l:find("^use") then sc += 3 end
		if l:find("convert") or l:find("craft") or l:find("activate") or l:find("start") or l:find("add") or l:find("insert") then sc += 2 end
		if l:find("machine") then sc += 2 end
		return sc
	end

	local function findDMRemote()
		if not getgc then return nil, "getgc is not available" end
		local net = Library.Network
		local resolver = type(net) == "table" and getResolver(net.Invoke, "_remoteFunction")
		if not resolver then return nil, "_remoteFunction not found" end
		local okG, funcs = pcall(getgc, false)
		if not okG or type(funcs) ~= "table" then return nil, "getgc failed" end
		local seen, best = {}, nil
		for i, f in ipairs(funcs) do
			if type(f) == "function" then
				local okC, cons = pcall(debug.getconstants, f)
				if okC and type(cons) == "table" then
					for _, c in pairs(cons) do
						if type(c) == "string" and #c >= 4 and #c <= 60 and not seen[c] and c:lower():find("dark", 1, true) then
							seen[c] = true
							local ok, r = pcall(resolver, c)
							if ok and typeof(r) == "Instance" and r:IsA("RemoteFunction") then
								local sc = dmNameScore(c)
								if sc >= 0 and (not best or sc > best.score) then best = { name = c, remote = r, score = sc } end
							end
						end
					end
				end
			end
			if i % 3000 == 0 then task.wait() end
		end
		if best then return best.remote, best.name end
		return nil, "no suitable name found"
	end

	task.spawn(function()
		local tries = 0
		while S.alive and not dmHolder.remote and tries < 12 do
			local r = findDMRemote()
			if r then
				if not dmHolder.remote then
					dmHolder.remote = r
				end
				return
			end
			tries += 1
			task.wait(5)
		end
	end)

	local function dmEligible(pet)
		local d = Dir.Pets[pet.id]
		if not d or d.isPremium or d.isGift then return false end
		if not pet.r or pet.dm or pet.l then return false end
		if d.rarity == "Event" or d.rarity == "Exclusive" then return false end
		if Library.Shared.IsHardcore and not pet.hc then return false end
		return true
	end

	local function dmGroup(used, bad, n)
		local save = Library.Save.Get()
		if not save then return nil end
		local groups, order = {}, {}
		for _, pet in ipairs(save.Pets) do
			if not used[pet.uid] and dmEligible(pet) then
				local key = pet.id .. "|" .. (pet.hc and "hc" or "") .. "|" .. (pet.sh and "sh" or "")
				if not bad[key] then
					if not groups[key] then groups[key] = {}; order[#order + 1] = key end
					table.insert(groups[key], pet.uid)
				end
			end
		end
		table.sort(order)
		for _, key in ipairs(order) do
			local uids = groups[key]
			if #uids >= n then
				local chosen = {}
				for i = 1, n do chosen[i] = uids[i] end
				local keeps = false
				for _, p in ipairs(save.Pets) do
					if not (table.find(chosen, p.uid) or (not p.hc and Library.Shared.IsHardcore)) then keeps = true; break end
				end
				if keeps then return key, chosen end
			end
		end
		return nil
	end

	local function dmCraftAll()
		local remote = dmHolder.remote
		if not remote then return 0, "Dark Matter machine remote not found" end
		local n = math.clamp(math.floor(tonumber(_G.AutoDarkMatterPets) or DM_PETS_PER_CRAFT), 1, 6)
		local used, bad = {}, {}
		local total, fails = 0, 0
		local t0 = os.clock()
		while S.alive and os.clock() - t0 < 300 do
			local key, chosen = dmGroup(used, bad, n)
			if not key then break end
			local blocked = false
			for _, uid in ipairs(chosen) do
				local okB, inB = pcall(Library.Signal.Invoke, "Is Trading Booth Pet", uid)
				if okB and inB then used[uid] = true; blocked = true end
			end
			if not blocked then
				for _, uid in ipairs(chosen) do used[uid] = true end
				local tCraft = os.clock()
				while (env.__MachineCraftUntil or 0) > os.clock() do task.wait(0.05) end
				env.__MachineCraftUntil = os.clock() + 20
				Library.Variables.UsingMachine = true
				local res = table.pack(pcall(function() return remote:InvokeServer(chosen) end))
				task.wait(0.3)
				Library.Variables.UsingMachine = false
				env.__MachineCraftUntil = 0
				if res[1] and res[2] then
					total += 1; fails = 0
				else
					fails += 1
					bad[key] = true
					if fails >= 2 then break end
				end
				task.wait(craftGap(os.clock() - tCraft, DELAY))
			end
		end
		return total
	end

	local FUSE_DELAY = 1.5
	local fuseStatus = ""
	local fuseCtx = {
		exact = "Fuse Machine",
		match = function(n) return n:find("fuse", 1, true) ~= nil and (n:find("machine", 1, true) ~= nil or n:find("pets", 1, true) ~= nil) end,
	}

	-- Fuse: N identical pets (id + version, strength ignored) -> one via "Fuse Pets"; these rarities are never fused
	local FUSE_SKIP_RARITIES = { Event = true, Exclusive = true, Secret = true, Mythical = true }

	local function fuseEligible(pet)
		local d = Dir.Pets[pet.id]
		if not d or d.isPremium or d.isGift or FUSE_SKIP_RARITIES[d.rarity] then return false end
		if pet.l then return false end
		if Library.Shared.IsHardcore and not pet.hc then return false end
		return true
	end

	local function fuseGroup(used, bad, n, skip)
		local save = Library.Save.Get()
		if not save then return nil end
		local groups, order = {}, {}
		for _, pet in ipairs(save.Pets) do
			local skipped = skip and ((skip.g and pet.g and not pet.r and not pet.dm) or (skip.r and pet.r and not pet.dm))
			if not used[pet.uid] and not skipped and fuseEligible(pet) then
				local key = pet.id .. "|" .. (pet.hc and "hc" or "") .. "|" .. (pet.g and "g" or "") .. (pet.r and "r" or "")
					.. (pet.dm and "dm" or "") .. (pet.sh and "sh" or "")
				if not bad[key] then
					if not groups[key] then groups[key] = {}; order[#order + 1] = key end
					table.insert(groups[key], pet.uid)
				end
			end
		end
		table.sort(order)
		for _, key in ipairs(order) do
			local uids = groups[key]
			if #uids >= n then
				local chosen = {}
				for i = 1, n do chosen[i] = uids[i] end
				return key, chosen
			end
		end
		return nil
	end

	-- skip = { g = true } keeps golden (for Rainbow), { r = true } keeps rainbow (for Dark Matter). Returns fuse count, error text
	local function fuseAll(maxSec, skip)
		local nMin = math.floor(tonumber(Library.Shared.FuseMinPets) or 3)
		local nMax = math.floor(tonumber(Library.Shared.FuseMaxPets) or 12)
		local n = math.clamp(math.floor(tonumber(_G.AutoFusePets) or nMin), nMin, nMax)
		local used, bad = {}, {}
		local total, fails, lastErr = 0, 0, nil
		local t0 = os.clock()
		while S.alive and os.clock() - t0 < (maxSec or 300) do
			local key, chosen = fuseGroup(used, bad, n, skip)
			if not key then break end
			local blocked = false
			for _, uid in ipairs(chosen) do
				local okB, inB = pcall(Library.Signal.Invoke, "Is Trading Booth Pet", uid)
				if okB and inB then used[uid] = true; blocked = true end
			end
			if not blocked then
				for _, uid in ipairs(chosen) do used[uid] = true end
				local tCraft = os.clock()
				while (env.__MachineCraftUntil or 0) > os.clock() do task.wait(0.05) end
				env.__MachineCraftUntil = os.clock() + 20
				Library.Variables.UsingMachine = true
				local r = invoke("Fuse Pets", chosen)
				task.wait(1.2)
				Library.Variables.UsingMachine = false
				env.__MachineCraftUntil = 0
				if r[1] and r[2] then
					total += 1; fails = 0
				else
					fails += 1
					bad[key] = true
					lastErr = tostring(r[3] or r[2] or "unknown")
					if fails >= 3 then break end
				end
				task.wait(craftGap(os.clock() - tCraft, FUSE_DELAY))
			end
		end
		return total, lastErr
	end

	local function petCount()
		local save = Library.Save.Get()
		return (save and type(save.Pets) == "table") and #save.Pets or 0
	end

	local function runAutoCraft()
		local useG, useR, useD, useF = _G.AutoGoldenCraft, _G.AutoRainbowCraft, _G.AutoDarkMatter, _G.AutoFuse
		local origin = rememberPlace()
		if not origin then return false, "character is not ready" end
		local summary = {}
		local aborted = walkGuard(alive)
		if aborted() then return false, "stopped by the user" end
		if origin.cannon then holdFarm(true) end
		waitCanAct(20, alive)

		local function crafter(label, st)
			orch.status = "Auto Craft: " .. label .. "..."
			st.batch = true
			local ok, why = st._go()
			if not ok then
				st.batch = false
				summary[#summary + 1] = label .. ": " .. tostring(why)
				return
			end
			local n, err = st.runBatch(300)
			summary[#summary + 1] = label .. " x" .. tostring(n) .. (err and (" (" .. err .. ")") or "")
		end

		if useG and S.alive and not aborted() then crafter("Golden", goldenState) end

		if useF and S.alive and not aborted() then
			orch.status = "Auto Craft: Fuse..."
			local area = townArea()
			if area then
				goToMachineIn(area, fuseCtx)
			end
			local n, err = fuseAll(300, { g = useR and true or false, r = useD and true or false })
			summary[#summary + 1] = "Fuse x" .. tostring(n) .. (err and (" (" .. err .. ")") or "")
		end

		if useR and S.alive and not aborted() then crafter("Rainbow", rainbowState) end

		if useD and S.alive and not aborted() then
			orch.status = "Auto Craft: Dark Matter..."
			local ok, why = goToMachine()
			if ok then
				if #readySlots() > 0 then pcall(collectReady) end
				local n, err = dmCraftAll()
				summary[#summary + 1] = "Dark Matter x" .. tostring(n) .. (err and (" (" .. err .. ")") or "")
			else
				summary[#summary + 1] = "Dark Matter: " .. tostring(why)
			end
		end

		orch.status = "Auto Craft: returning..."
		local okR, errR = false, "stopped by the user"
		if not aborted() then okR, errR = returnToPlace(origin) end
		if origin.cannon then holdFarm(false) end
		return true, table.concat(summary, ", ") .. (okR and "" or (" | could not return: " .. tostring(errR)))
	end

	function api.GetAutoCraftStatus()
		if fuseStatus ~= "" and _G.AutoFuse and not _G.AutoCraftByInventory then
			return orch.status .. "\nAuto Fuse: " .. fuseStatus
		end
		return orch.status
	end

	task.spawn(function()
		local failUntil = 0
		while S.alive do
			task.wait(3)
			pcall(function()
				if not _G.AutoFuse then fuseStatus = ""; return end
				if _G.AutoCraftByInventory then return end
				if os.clock() < failUntil then return end
				if S.busy or tpBusy or Library.Variables.Teleporting then return end
				if Library.Variables.UsingMachine or (env.__MachineCraftUntil or 0) > os.clock() then return end
				local n, err = fuseAll(60)
				if n > 0 then
					fuseStatus = "fused x" .. n
				elseif err then
					fuseStatus = "failed: " .. err
					failUntil = os.clock() + 30
				else
					fuseStatus = "waiting for enough identical pets"
				end
			end)
		end
	end)

	task.spawn(function()
		while S.alive do
			task.wait(ORCH_CHECK)
			pcall(function()
				if not _G.AutoCraftByInventory then orch.status = "Auto Craft: off"; return end
				if not (_G.AutoGoldenCraft or _G.AutoRainbowCraft or _G.AutoDarkMatter or _G.AutoFuse) then
					orch.status = "Auto Craft: switch on Golden / Rainbow / Dark Matter / Fuse above"
					return
				end
				local need = math.clamp(math.floor(tonumber(_G.AutoCraftPetCount) or 500), 100, 1000)
				local have = petCount()
				if have < need then orch.status = "Auto Craft: waiting (" .. have .. " / " .. need .. " pets)"; return end
				if os.clock() < orch.failUntil then
					orch.status = "Auto Craft: next try in " .. math.ceil(orch.failUntil - os.clock()) .. "s"
					return
				end
				if Library.Shared.IsTradingPlaza then orch.status = "Auto Craft: teleports are disabled in the Trading Plaza"; return end
				if _G.AutoIndexFarm then orch.status = "Auto Craft: waiting, Auto Index is running"; return end
				if S.busy or tpBusy or Library.Variables.Teleporting then return end

				S.busy, tpBusy = true, true
				local aborted = walkGuard(alive)
				local okT, _, b = pcall(withFarmHold, runAutoCraft)
				S.busy, tpBusy = false, false
				if not okT then
					orch.status = "Auto Craft: error"
					orch.failUntil = os.clock() + ORCH_COOLDOWN
				else
					orch.status = "Auto Craft: done - " .. tostring(b)
					if petCount() >= need then orch.failUntil = os.clock() + ORCH_COOLDOWN end
				end
				if aborted() then orch.failUntil = os.clock() + ORCH_COOLDOWN end
			end)
		end
	end)

	env[KEY] = api
	darkMatterApi = api

	task.spawn(function()
		while S.alive do
			task.wait(CHECK_INTERVAL)
			if not S.busy then
				pcall(function()
					local count = queueCount()
					if count == 0 then
						setStatus("Dark Matter machine is empty")
						return
					end
					local ready = #readySlots()
					if ready == 0 then
						setStatus("Dark Matter pets:\n" .. describePads())
						return
					end
					if not _G.AutoDarkMatter then
						setStatus(ready .. " Dark Matter pet(s) ready (Auto Dark Matter is off)\n" .. describePads())
						return
					end
					if os.clock() < S.failUntil then
						setStatus("Dark Matter: retry in " .. math.ceil(S.failUntil - os.clock()) .. "s")
						return
					end
					if Library.Shared.IsTradingPlaza then
						setStatus("Trading Plaza: teleports are disabled")
						return
					end
					local why = pausedReason()
					if why then
						setStatus(ready .. " ready, waiting: " .. why .. "\n" .. describePads())
						return
					end

					S.busy, tpBusy = true, true
					local okT, a, b = pcall(withFarmHold, runTrip)
					S.busy, tpBusy = false, false
					if not okT then
						setStatus("Dark Matter: error")
						S.failUntil = os.clock() + FAIL_COOLDOWN
					elseif not a then
						setStatus("Dark Matter: failed: " .. tostring(b))
						S.failUntil = os.clock() + FAIL_COOLDOWN
					end
				end)
			end
		end
	end)
end

-- env.__MachineTP: go("enchant"|"fuse") -> true | false, reason; near(kind); busy(); Destroy().
-- Machine location is unknown in advance: check the current world, then the others (first accessible area of each).
-- Legit Teleport: game teleport + walking; otherwise Safe / direct teleport.
local machineTP
do
	local MTP_NEAR, WAIT_MAP_SEC = 60, 12
	local WORDS = { enchant = { "enchant" }, fuse = { "fuse" } }
	-- world searched first (name substring) until the machine's world is cached
	local WORLD_HINT = { enchant = "fantasy", fuse = "town" }
	local state = { active = true }
	local cancelled = false -- api.cancel(): abort the current teleport/walk
	local goAborted
	local function isBusy() return state.active and not cancelled and not (goAborted and goAborted()) end

	if env.__MachineTP and env.__MachineTP.Destroy then pcall(env.__MachineTP.Destroy) end

	local cache = env.__MachineTPCache or {}
	env.__MachineTPCache = cache
	local busy = false

	local function matches(kind, name)
		name = name:lower()
		for _, w in ipairs(WORDS[kind]) do
			if name:find(w, 1, true) then return true end
		end
		return false
	end

	-- machine model in the CURRENT world: Interactive first, then any model with "machine" in its name
	local function findInMap(kind)
		local okMap, map = pcall(WC.GetMap)
		if not (okMap and typeof(map) == "Instance") then return nil end
		local inter = map:FindFirstChild("Interactive")
		if inter then
			for _, c in ipairs(inter:GetChildren()) do
				if (c:IsA("Model") or c:IsA("BasePart")) and matches(kind, c.Name) then return c end
			end
		end
		for _, d in ipairs(map:GetDescendants()) do
			if (d:IsA("Model") or d:IsA("BasePart")) and d.Name:lower():find("machine", 1, true) and matches(kind, d.Name) then
				return d
			end
		end
		return nil
	end

	-- machine ring (pad to stand on): searched among model parts and same-named Interactive objects
	local RING_WORDS = { "ring", "circle", "pad", "zone", "stand", "platform", "trigger", "touch", "spot", "hitbox", "radius", "region", "area", "aura", "glow" }
	local function ringOf(kind, inst)
		local roots = { inst }
		local okMap, map = pcall(WC.GetMap)
		local inter = okMap and typeof(map) == "Instance" and map:FindFirstChild("Interactive")
		if inter then
			for _, c in ipairs(inter:GetChildren()) do
				if c ~= inst and matches(kind, c.Name) then roots[#roots + 1] = c end
			end
		end
		local best, bs
		local function consider(d)
			if not d:IsA("BasePart") or math.max(d.Size.X, d.Size.Z) > 50 then return end
			local n, sc = d.Name:lower(), 0
			for _, w in ipairs(RING_WORDS) do
				if n:find(w, 1, true) then sc += 3 break end
			end
			if d:FindFirstChildOfClass("TouchTransmitter") then sc += 2 end
			if d.Size.Y <= 2 and math.max(d.Size.X, d.Size.Z) >= 6 then sc += 1 end
			if d:IsA("Part") and d.Shape == Enum.PartType.Cylinder then sc += 1 end
			if not d.CanCollide then sc += 1 end
			if sc >= 3 and (not bs or sc > bs) then best, bs = d, sc end
		end
		for _, r in ipairs(roots) do
			consider(r)
			for _, d in ipairs(r:GetDescendants()) do consider(d) end
		end
		return best
	end

	local function near(kind)
		local inst = findInMap(kind)
		local root = getRoot()
		if not (inst and root) then return false end
		return (SafeTP.real(root.Position) - machinePos(inst)).Magnitude <= MTP_NEAR
	end

	local function firstAreaOfWorld(w)
		local pick, bestMult
		for an, a in pairs(Dir.Areas) do
			if a.world == w and not a.hidden and areaUsable(an) then
				local m = a.mult or math.huge
				if not bestMult or m < bestMult then pick, bestMult = an, m end
			end
		end
		return pick
	end

	-- world search order: cached, Town, then the rest by worldOrder
	local function worldOrderList(kind)
		local list, seen = {}, {}
		local function add(w) if w and not seen[w] then seen[w] = true; list[#list + 1] = w end end
		add(cache[kind])
		local hint = WORLD_HINT[kind]
		if hint then
			local hinted = {}
			for wn in pairs(Dir.Worlds) do
				if tostring(wn):lower():find(hint, 1, true) then hinted[#hinted + 1] = wn end
			end
			table.sort(hinted, function(x, y) return tostring(x) < tostring(y) end)
			for _, wn in ipairs(hinted) do add(wn) end
		end
		local ma = townArea()
		add(ma and Dir.Areas[ma] and Dir.Areas[ma].world)
		local rest = {}
		for wn, w in pairs(Dir.Worlds) do rest[#rest + 1] = { n = wn, o = w.worldOrder or math.huge } end
		table.sort(rest, function(x, y) if x.o ~= y.o then return x.o < y.o end return tostring(x.n) < tostring(y.n) end)
		for _, r in ipairs(rest) do add(r.n) end
		return list
	end

	local function waitForMachine(kind, sec)
		local t0, last = os.clock(), 0
		local inst = findInMap(kind)
		while not inst and os.clock() - t0 < sec and isBusy() do
			if os.clock() - last > 3 then
				last = os.clock()
				local root = getRoot()
				if root then pcall(function() player:RequestStreamAroundAsync(root.Position) end) end
			end
			task.wait(0.5)
			inst = findInMap(kind)
		end
		return inst
	end

	-- normal mode: teleport next to the machine (below it with Safe Teleport)
	local function standNext(inst, kind)
		local char = player.Character or player.CharacterAdded:Wait()
		local root = char:WaitForChild("HumanoidRootPart")
		pcall(function() player:RequestStreamAroundAsync(machinePos(inst)) end)
		local ring = ringOf(kind, inst)
		local stand = ring and (ring.Position + Vector3.new(0, 3.5, 0)) or legitStandPoint(inst, SafeTP.real(root.Position))
		local look = machinePos(inst)
		char:PivotTo(SafeTP.dest(CFrame.lookAt(stand, Vector3.new(look.X, stand.Y, look.Z))))
		stopVelocity(root)
		task.wait(0.5)
	end

	-- legit: machine already in this world -> (if far) game teleport to the nearest area -> walk
	local function legitApproach(kind, inst)
		local af = legitTools()
		if not af then return false, "Legit Teleport needs the new AutoFarm.lua" end
		local root = waitRoot(10)
		if not root then return false, "character is not ready" end
		local mpos = machinePos(inst)
		local ring = ringOf(kind, inst)
		if ring then
			if legitFlat(root.Position, ring.Position) <= 3 then return true end
		elseif (root.Position - mpos).Magnitude <= MTP_NEAR then
			return true
		end
		local best, bd = nearestAreaTo(curWorld(), mpos)
		if best and bd and bd + 30 < (root.Position - mpos).Magnitude then
			local ok, err = af.LegitTeleport(best, isBusy)
			if not ok then return false, "teleport to '" .. best .. "' failed: " .. tostring(err) end
			inst = findInMap(kind) or inst
			root = waitRoot(10)
			if not root then return false, "character is not ready" end
			ring = ringOf(kind, inst)
		end
		pcall(function() player:RequestStreamAroundAsync(machinePos(inst)) end)
		if ring then
			af.LegitWalk(ring.Position, 1.5, 120, isBusy) -- straight into the ring
		else
			af.LegitWalk(legitStandPoint(inst, root.Position), 4, 120, isBusy)
		end
		root = getRoot()
		if root and (root.Position - machinePos(inst)).Magnitude <= MTP_NEAR then return true end
		return false, "could not walk to the machine"
	end

	local function arriveAt(kind, inst)
		if legitTools() then return legitApproach(kind, inst) end
		standNext(inst, kind)
		return true
	end

	-- teleport(area) -> ok, err: legit = game teleporter, otherwise all safeTeleport methods
	local function teleportTo(area)
		local af = legitTools()
		if af then return af.LegitTeleport(area, isBusy) end
		return safeTeleport(area, isBusy, TELEPORT_RETRIES)
	end

	-- 1) machine in the current world; 2) else visit each world and wait for the model; the found world is cached
	local function goInner(kind)
		if Library.Shared.IsTradingPlaza then return false, "Trading Plaza: teleports are disabled" end

		local inst = findInMap(kind)
		if inst then
			cache[kind] = curWorld()
			return arriveAt(kind, inst)
		end

		local tried = {}
		for _, w in ipairs(worldOrderList(kind)) do
			if not isBusy() then return false, "stopped" end
			if w ~= curWorld() then
				local area = firstAreaOfWorld(w)
				if area then
					local ok, err = teleportTo(area)
					tried[#tried + 1] = tostring(w) .. (ok and "" or (" (" .. tostring(err) .. ")"))
					if ok then
						inst = waitForMachine(kind, WAIT_MAP_SEC)
						if inst then
							cache[kind] = w
							return arriveAt(kind, inst)
						end
					end
				end
			else
				inst = waitForMachine(kind, 3)
				if inst then cache[kind] = w; return arriveAt(kind, inst) end
			end
		end
		return false, "machine not found. Checked worlds: " .. (#tried > 0 and table.concat(tried, ", ") or "none available")
	end

	local api = {}

	function api.near(kind) return WORDS[kind] ~= nil and near(kind) end

	function api.go(kind)
		if not state.active then return false, "stopped" end
		if not WORDS[kind] then return false, "unknown machine: " .. tostring(kind) end
		if busy or tpBusy then return false, "already teleporting" end
		cancelled = false
		goAborted = walkGuard(function() return true end)
		busy, tpBusy = true, true
		local af = legitTools()
		if af then
			SafeTP.release()
			legitWaitEggTrip(af, isBusy)
			holdFarm(true)
		end
		local ok, res, why = pcall(goInner, kind)
		if af then holdFarm(false) end
		busy, tpBusy = false, false
		if not ok then return false, tostring(res) end
		return res and true or false, why
	end

	function api.busy() return busy end

	-- aborts the running go(): walking and teleport stop, character stays where it is
	function api.cancel()
		if not busy then return end
		cancelled = true
		local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		local root = getRoot()
		if hum and root then pcall(function() hum:MoveTo(root.Position) end) end
	end

	function api.Destroy()
		if not state.active then return end
		state.active = false
		if env.__MachineTP == api then env.__MachineTP = nil end
	end

	env.__MachineTP = api
	machineTP = api
end

local instance = { Golden = goldenState, Rainbow = rainbowState, DarkMatter = darkMatterApi }
local destroyed, sigConn = false, nil

function instance.Destroy()
	if destroyed then return end
	destroyed = true
	local current = env.__AutoMachinesRun == RUN_ID
	if current then env.__AutoMachinesOff = true end
	if sigConn then pcall(function() sigConn:Disconnect() end) end
	stopCrafterState(goldenState)
	stopCrafterState(rainbowState)
	if darkMatterApi then pcall(darkMatterApi.Destroy) end
	if machineTP then pcall(machineTP.Destroy) end
	if current and env.__MachineSafeConns then
		for _, c in ipairs(env.__MachineSafeConns) do pcall(function() c:Disconnect() end) end
		env.__MachineSafeConns = nil
	end
	pcall(SafeTP.shutdown)
	if current then
		env.__MachineCraftUntil = 0
		pcall(function() Library.Variables.UsingMachine = false end)
	end
	if env[UMB_KEY] == instance then env[UMB_KEY] = nil end
end

env[UMB_KEY] = instance

local sig = env.PetsSignal
if sig and sig.OnClose then
	sigConn = sig.OnClose(function() instance.Destroy() end)
end
