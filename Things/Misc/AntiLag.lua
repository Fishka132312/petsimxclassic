--[[
    Optimizer.lua: one script replacing AntiLag / AntiLag2 / AntiLag3 / AntiLag4 / AntiLagDa.22
    Every part is toggled independently and is fully rolled back when switched off.
    Rollback writes the saved original only if the game did not change the property in the meantime.

    API (_G.Optimizer):
      Set(key, bool)  Get(key)  SetAll(bool)  Unload()  Cfg (settings, editable at runtime)

    Part keys:
      CoinsFar        coins farther than Cfg.CoinDistance are taken out of workspace, returned when close
      CoinFX          particles/lights on coins, hit particle templates
      CoinSounds      coin / hit / chest / destroy sounds (wraps Library.Audio.Play)
      HidePets        pets invisible locally (pet logic untouched)
      PetSelectionFX  SelectionCircle and DottedLine in Library.Debris
      PetEffects      Library.PetCmds.Effects disabled (internal game module, may break things)
      Lighting        shadows, fog, Atmosphere, Clouds, post effects, Technology
      Water           Terrain water and decoration
      Quality         lowest render quality
      MapClean        __MAP decorations (Areas) and service folders
      HideOthers      other players' characters
      Materials       SmoothPlastic, no textures, hidden decals, SurfaceAppearance detached
      WorldFX         particles, trails, beams, fire, smoke, lights in workspace
      WorldGui        Billboard/Surface GUIs in workspace
      WorldSounds     Sounds in workspace

    Lifecycle:
      Re-run: the new copy calls the old Unload (rollback) and bumps _G.OptimizerGen, so old loops exit by themselves.
      GUI close: env.PetsSignal.OnClose -> Unload() rolls everything back and removes _G.Optimizer.
    Nothing is destroyed: removed objects get Parent = nil and are put back on rollback.
]]

if _G.Optimizer and _G.Optimizer.Unload then
	pcall(_G.Optimizer.Unload)
end
_G.OptimizerGen = (_G.OptimizerGen or 0) + 1
local myGen = _G.OptimizerGen

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players           = game:GetService("Players")
local Lighting          = game:GetService("Lighting")
local RunService        = game:GetService("RunService")
local LocalPlayer       = Players.LocalPlayer

local Cfg = {
	CoinDistance      = 999, -- studs
	CoinRestoreMargin = 50,
	CoinCheck         = 1,   -- seconds
	Batch             = 400, -- objects per frame
	Timeout           = 15,  -- seconds to wait for game folders
}

local alive = true
local want  = {} -- key -> bool
local mods  = {} -- key -> module
local order = {}

local function live()
	return alive and _G.OptimizerGen == myGen
end

local Library, libFailed
local function getLibrary()
	if Library then return Library end
	if libFailed then return nil end
	local ok, res = pcall(function()
		local fw = ReplicatedStorage:WaitForChild("Framework", Cfg.Timeout)
		return require(fw:WaitForChild("Library", Cfg.Timeout))
	end)
	if not ok or not res then
		libFailed = true
		return nil
	end
	local t = 0
	while live() and not res.Loaded and t < 60 do
		task.wait(0.1)
		t = t + 0.1
	end
	if not live() or not res.Loaded then return nil end
	Library = res
	return Library
end

-- Property registry: ov[obj][prop] = { orig, owners, n }.
-- The original value is stored once; it is restored when the last owner (part) releases it.
local ov = setmetatable({}, { __mode = "k" })
local byOwner = {} -- owner -> { [obj] = { [prop] = true } }

local function getFn(o, p) return o[p] end
local function setFn(o, p, v) o[p] = v end

local function rawGet(obj, prop)
	local ok, cur = pcall(getFn, obj, prop)
	if not ok and gethiddenproperty then
		ok, cur = pcall(gethiddenproperty, obj, prop)
	end
	return ok, cur
end

local function rawSet(obj, prop, value)
	local ok = pcall(setFn, obj, prop, value)
	if not ok and sethiddenproperty then
		ok = pcall(sethiddenproperty, obj, prop, value)
	end
	return ok
end

local function same(a, b)
	if a == b then return true end
	if typeof(a) == "NumberRange" and typeof(b) == "NumberRange" then
		return a.Min == b.Min and a.Max == b.Max
	end
	return false
end

-- entry.applied = value read back right after our write (the engine may round it).
-- If the game changes the property while we hold it, its value becomes the new original and we write ours again.
-- Unreadable properties are never touched: they could not be restored.
local function setSaved(owner, obj, prop, value)
	local ok, cur = rawGet(obj, prop)
	if not ok then return end
	local props = ov[obj]
	local entry = props and props[prop]

	if entry then
		if not same(cur, entry.applied) then entry.orig = cur end
	else
		if same(cur, value) then return end
		if not props then
			props = {}
			ov[obj] = props
		end
		entry = { orig = cur, owners = {}, n = 0 }
		props[prop] = entry
	end

	if not entry.owners[owner] then
		entry.owners[owner] = true
		entry.n = entry.n + 1
		local list = byOwner[owner]
		if not list then
			-- Strong keys on purpose: a weak table lets the GC drop Instance proxies nobody else references,
			-- and their saved originals would be lost (the property would never be restored).
			list = {}
			byOwner[owner] = list
		end
		local pl = list[obj]
		if not pl then
			pl = {}
			list[obj] = pl
		end
		pl[prop] = true
	end

	if same(cur, value) then
		entry.applied = cur
	else
		rawSet(obj, prop, value)
		local okB, back = rawGet(obj, prop)
		entry.applied = okB and back or value
	end
end

local function releaseOwner(owner, sync)
	local list = byOwner[owner]
	byOwner[owner] = nil
	if not list then return end

	local objs = {}
	for obj in pairs(list) do objs[#objs + 1] = obj end

	for i = 1, #objs do
		local obj = objs[i]
		local props = ov[obj]
		local plist = list[obj]
		if props and plist then
			for prop in pairs(plist) do
				local entry = props[prop]
				if entry and entry.owners[owner] then
					entry.owners[owner] = nil
					entry.n = entry.n - 1
					if entry.n <= 0 then
						props[prop] = nil
						-- restore only if the value is still the one we wrote; otherwise the game changed it and its value stays
						local okC, cur = rawGet(obj, prop)
						if okC and same(cur, entry.applied) then
							rawSet(obj, prop, entry.orig)
						end
					end
				end
			end
		end
		if not sync and i % Cfg.Batch == 0 then RunService.Heartbeat:Wait() end
	end
end

-- Module: { key, start(m, ok), stop(m, sync), active, sid, conns, removed }.
-- ok() is true only while this exact enable session is current; every async step must check it.
local function newMod(key, start, stop)
	local m = {
		key = key, start = start, stop = stop,
		active = false, sid = 0, conns = {}, removed = {},
	}
	mods[key] = m
	order[#order + 1] = key
	return m
end

local function track(m, conn)
	m.conns[#m.conns + 1] = conn
	return conn
end

-- Parent = nil instead of Destroy so the object can be restored.
local function detach(m, obj, valid)
	if not obj or not obj.Parent then return end
	if not obj:IsDescendantOf(game) then return end
	m.removed[#m.removed + 1] = { obj = obj, parent = obj.Parent, valid = valid }
	pcall(function() obj.Parent = nil end)
end

-- Records whose parent was still detached by another part when this part rolled back (e.g. a SurfaceAppearance inside
-- a model MapClean removed). They are put back as soon as that parent returns to the game.
local deferred = {}

local function flushDeferred()
	local progress = true
	while progress do
		progress = false
		for i = #deferred, 1, -1 do
			local r = deferred[i]
			local drop = r.obj.Parent ~= nil
			if not drop and r.valid then
				local vok, res = pcall(r.valid)
				drop = not (vok and res)
			end
			if not drop and r.parent:IsDescendantOf(game) then
				pcall(function() r.obj.Parent = r.parent end)
				drop = true
				progress = true
			end
			if drop then table.remove(deferred, i) end
		end
	end
end

-- Strong references keep every touched object alive, so entries of destroyed objects are dropped here.
-- An object must have no Parent on two passes in a row, and must not be a root detached by us.
local stale = {}
local pruning = false

local function forget(owner, obj)
	local list = byOwner[owner]
	local pl = list and list[obj]
	if not pl then return end
	list[obj] = nil
	local props = ov[obj]
	if not props then return end
	for prop in pairs(pl) do
		local entry = props[prop]
		if entry and entry.owners[owner] then
			entry.owners[owner] = nil
			entry.n = entry.n - 1
			if entry.n <= 0 then props[prop] = nil end
		end
	end
end

local function pruneDead()
	if pruning then return end
	pruning = true

	local roots = {}
	for _, key in ipairs(order) do
		for _, r in ipairs(mods[key].removed) do roots[r.obj] = true end
	end
	for _, r in ipairs(deferred) do roots[r.obj] = true end

	local owners, objs = {}, {}
	for owner, list in pairs(byOwner) do
		for obj in pairs(list) do
			owners[#owners + 1] = owner
			objs[#objs + 1] = obj
		end
	end

	local nextStale = {}
	for i = 1, #objs do
		local obj = objs[i]
		local okP, parent = pcall(getFn, obj, "Parent")
		if okP and parent == nil and not roots[obj] then
			if stale[obj] then
				forget(owners[i], obj)
			else
				nextStale[obj] = true
			end
		end
		if i % Cfg.Batch == 0 then RunService.Heartbeat:Wait() end
	end

	stale = nextStale
	pruning = false
end

local function stopModule(m, sync)
	for _, c in ipairs(m.conns) do
		pcall(function() c:Disconnect() end)
	end
	m.conns = {}

	if m.stop then pcall(m.stop, m, sync) end
	releaseOwner(m.key, sync)

	-- reverse order: a parent is restored before its detached children
	local list = m.removed
	m.removed = {}
	for i = #list, 1, -1 do
		local r = list[i]
		local valid = true
		if r.valid then
			local vok, res = pcall(r.valid)
			valid = vok and res
		end
		if valid and r.parent then
			if r.parent:IsDescendantOf(game) then
				pcall(function() r.obj.Parent = r.parent end)
			else
				deferred[#deferred + 1] = r
			end
		end
		if not sync and i % Cfg.Batch == 0 then RunService.Heartbeat:Wait() end
	end
	flushDeferred()
end

local function eachBatched(list, ok, fn)
	for i = 1, #list do
		if not ok() then return end
		pcall(fn, list[i])
		if i % Cfg.Batch == 0 then RunService.Heartbeat:Wait() end
	end
end

-- Runs handler on all existing workspace descendants and on every new one, in per-frame batches.
local function watchWorkspace(m, ok, handler)
	local q, qh, qt = {}, 1, 0
	local running = false

	local function pump()
		if running then return end
		running = true
		task.defer(function()
			local n = 0
			while qh <= qt and ok() do
				local obj = q[qh]
				q[qh] = nil
				qh = qh + 1
				pcall(handler, obj)
				n = n + 1
				if n % Cfg.Batch == 0 then RunService.Heartbeat:Wait() end
			end
			if qh > qt then
				q, qh, qt = {}, 1, 0
			end
			running = false
		end)
	end

	track(m, workspace.DescendantAdded:Connect(function(obj)
		if not ok() then return end
		qt = qt + 1
		q[qt] = obj
		pump()
	end))

	task.spawn(function()
		eachBatched(workspace:GetDescendants(), ok, handler)
	end)
end

local DISABLE_ENABLED = {
	ParticleEmitter = true, Trail = true, Beam = true, Fire = true, Smoke = true,
	Sparkles = true, Highlight = true, PointLight = true, SpotLight = true,
	SurfaceLight = true, BillboardGui = true, SurfaceGui = true,
}

local function hideObj(owner, obj, transparency, sound)
	if obj:IsA("BasePart") then
		setSaved(owner, obj, "LocalTransparencyModifier", 1)
		if transparency then setSaved(owner, obj, "Transparency", 1) end
		setSaved(owner, obj, "CastShadow", false)
	elseif obj:IsA("Decal") then -- also Texture
		setSaved(owner, obj, "Transparency", 1)
	elseif DISABLE_ENABLED[obj.ClassName] or obj:IsA("Light") then
		setSaved(owner, obj, "Enabled", false)
	elseif sound and obj:IsA("Sound") then
		setSaved(owner, obj, "Volume", 0)
	end
end

local function hideTree(m, root, transparency, sound, withFuture, ok)
	pcall(hideObj, m.key, root, transparency, sound)
	for _, d in ipairs(root:GetDescendants()) do
		pcall(hideObj, m.key, d, transparency, sound)
	end
	if withFuture then
		track(m, root.DescendantAdded:Connect(function(d)
			task.defer(function()
				if ok() then pcall(hideObj, m.key, d, transparency, sound) end
			end)
		end))
	end
end

local function myChar(obj)
	local char = LocalPlayer and LocalPlayer.Character
	return char ~= nil and obj:IsDescendantOf(char)
end

local function isOtherPlayerPart(obj)
	local model = obj:FindFirstAncestorOfClass("Model")
	while model do
		local plr = Players:GetPlayerFromCharacter(model)
		if plr then return plr ~= LocalPlayer end
		model = model:FindFirstAncestorOfClass("Model")
	end
	return false
end

-- ================== COINS ==================
newMod("CoinsFar", function(m, ok)
	local L = getLibrary()
	if not L or not ok() then return end
	local folder = L.Things:WaitForChild("Coins", Cfg.Timeout)
	if not folder or not ok() then return end

	local info = {} -- [id] = { folder, pos, stored }
	m.info, m.folder = info, folder

	local function register(f)
		if not f:IsA("Folder") then return end
		local c = info[f.Name]
		if c and c.folder == f then
			c.stored = false -- we put it back ourselves
			return
		end
		local pos = f:FindFirstChild("POS")
		if not pos then return end
		info[f.Name] = { folder = f, pos = pos.Position, stored = false }
	end

	track(m, folder.ChildAdded:Connect(function(f)
		if ok() then register(f) end
	end))
	for _, f in ipairs(folder:GetChildren()) do register(f) end

	-- A stored coin is no longer in Things.Coins, so the game cannot remove it: we destroy it.
	track(m, L.Network.Fired("Remove Coin"):Connect(function(coinId)
		if not ok() then return end
		local key = tostring(coinId)
		local c = info[key]
		if not c then return end
		info[key] = nil
		if c.stored then c.folder:Destroy() end
	end))

	track(m, L.Signal.Fired("World Changed"):Connect(function()
		if not ok() then return end
		for _, c in pairs(info) do
			if c.stored then c.folder:Destroy() end
		end
		info = {}
		m.info = info
	end))

	task.spawn(function()
		while ok() do
			task.wait(Cfg.CoinCheck)
			local char = LocalPlayer.Character
			local root = ok() and char and char:FindFirstChild("HumanoidRootPart")
			if root then
				local p = root.Position
				local far = Cfg.CoinDistance
				local restoreAt = far - math.min(Cfg.CoinRestoreMargin, far * 0.2)
				for cid, c in pairs(info) do
					local f = c.folder
					local d = (c.pos - p).Magnitude
					if c.stored then
						if d <= restoreAt then
							f.Parent = folder -- ChildAdded -> register resets stored
						end
					elseif d > far then
						if f.Parent == folder then
							c.stored = true
							f.Parent = nil
						else
							info[cid] = nil
						end
					end
				end
			end
		end
	end)
end, function(m, sync)
	local info, folder = m.info, m.folder
	m.info, m.folder = nil, nil
	if not info or not folder then return end
	local n = 0
	for _, c in pairs(info) do
		if c.stored then
			c.stored = false
			pcall(function() c.folder.Parent = folder end)
			n = n + 1
			if not sync and n % Cfg.Batch == 0 then RunService.Heartbeat:Wait() end
		end
	end
end)

local COIN_FX = {
	ParticleEmitter = true, Beam = true, Trail = true,
	PointLight = true, SpotLight = true, SurfaceLight = true,
}

newMod("CoinFX", function(m, ok)
	local L = getLibrary()
	if not L or not ok() then return end
	m.backup = {}

	-- The game clones these templates on every hit: children are detached and restored later.
	task.spawn(function()
		local P = L.Assets:WaitForChild("Particles", 10)
		if not P or not ok() then return end
		for _, name in ipairs({ "Coin Damage", "Coin Explode" }) do
			local t = P:FindFirstChild(name)
			if t then
				local rec = { template = t, children = t:GetChildren() }
				m.backup[#m.backup + 1] = rec
				for _, ch in ipairs(rec.children) do
					pcall(function() ch.Parent = nil end)
				end
			end
		end
		for _, name in ipairs({ "New Coin Particle", "Pet Damage" }) do
			local t = P:FindFirstChild(name)
			if t and t:IsA("ParticleEmitter") then
				setSaved(m.key, t, "Lifetime", NumberRange.new(0))
			end
		end
	end)

	local folder = L.Things:WaitForChild("Coins", Cfg.Timeout)
	if not folder or not ok() then return end

	local function off(d)
		if COIN_FX[d.ClassName] then setSaved(m.key, d, "Enabled", false) end
	end
	track(m, folder.DescendantAdded:Connect(function(d)
		if ok() then pcall(off, d) end
	end))
	eachBatched(folder:GetDescendants(), ok, off)
end, function(m)
	local backup = m.backup or {}
	m.backup = nil
	for i = #backup, 1, -1 do
		local rec = backup[i]
		for _, ch in ipairs(rec.children) do
			pcall(function() ch.Parent = rec.template end)
		end
	end
end)

local blockedSounds = {}
for _, id in ipairs({
	6485234572, 6485234808, 6485234993,                                       -- hit
	6422233047, 6422233117, 12151937071, 12151936879, 12151936744,            -- coins
	6422233314, 6422233259, 6422233191, 12151937223,                          -- chests
	6958718789, 6958718747, 7029284027, 11648888186,                          -- safe / vault / special
	6958713639, 6958713793, 6958713747, 6958713692, 9395255388, 12970061125,  -- destruction
}) do
	blockedSounds[tostring(id)] = true
end

newMod("CoinSounds", function(m, ok)
	local L = getLibrary()
	if not L or not ok() then return end
	local orig = L.Audio.Play
	local wrapper = function(sound, ...)
		if ok() then
			local first = type(sound) == "table" and sound[1] or sound
			if first ~= nil then
				local key = tostring(first):match("%d+")
				if key and blockedSounds[key] then return end
			end
		end
		return orig(sound, ...)
	end
	m.lib, m.orig, m.wrapper = L, orig, wrapper
	L.Audio.Play = wrapper
end, function(m)
	local L, orig, wrapper = m.lib, m.orig, m.wrapper
	m.lib, m.orig, m.wrapper = nil, nil, nil
	-- If someone wrapped Play after us, leave it: our wrapper passes through once ok() is false.
	if L and orig and L.Audio.Play == wrapper then
		L.Audio.Play = orig
	end
end)

-- ================== PETS ==================
newMod("HidePets", function(m, ok)
	local L = getLibrary()
	if not L or not ok() then return end
	local folder = L.Things:WaitForChild("Pets", Cfg.Timeout)
	if not folder or not ok() then return end

	track(m, folder.DescendantAdded:Connect(function(d)
		if ok() then pcall(hideObj, m.key, d, false, true) end
	end))
	eachBatched(folder:GetDescendants(), ok, function(d)
		hideObj(m.key, d, false, true)
	end)
end)

newMod("PetSelectionFX", function(m, ok)
	local L = getLibrary()
	if not L or not ok() then return end
	local Debris = L.Debris
	if not Debris then return end

	local function check(inst)
		if not ok() then return end
		if inst.Name == "SelectionCircle" or inst.Name == "DottedLine" then
			hideTree(m, inst, false, false, false, ok)
			-- short-lived objects: the connection dies with them
			inst.DescendantAdded:Connect(function(d)
				if ok() then pcall(hideObj, m.key, d, false, false) end
			end)
		end
	end
	track(m, Debris.ChildAdded:Connect(check))
	for _, c in ipairs(Debris:GetChildren()) do check(c) end
end)

newMod("PetEffects", function(m, ok)
	local L = getLibrary()
	if not L or not ok() then return end
	local orig = L.PetCmds.Effects
	local wrapper = function(...)
		if ok() then return end
		return orig(...)
	end
	m.lib, m.orig, m.wrapper = L, orig, wrapper
	L.PetCmds.Effects = wrapper
end, function(m)
	local L, orig, wrapper = m.lib, m.orig, m.wrapper
	m.lib, m.orig, m.wrapper = nil, nil, nil
	if L and orig and L.PetCmds.Effects == wrapper then
		L.PetCmds.Effects = orig
	end
end)

-- ================== LIGHTING ==================
local function fixLighting(key, v)
	if v:IsA("PostEffect") or v:IsA("Clouds") then
		setSaved(key, v, "Enabled", false)
	elseif v:IsA("Atmosphere") then
		setSaved(key, v, "Density", 0)
		setSaved(key, v, "Haze", 0)
		setSaved(key, v, "Glare", 0)
	end
end

newMod("Lighting", function(m, ok)
	local k = m.key
	local function apply()
		setSaved(k, Lighting, "GlobalShadows", false)
		setSaved(k, Lighting, "FogEnd", 9e9)
		setSaved(k, Lighting, "FogStart", 9e9)
		setSaved(k, Lighting, "Brightness", 2)
		setSaved(k, Lighting, "EnvironmentDiffuseScale", 0)
		setSaved(k, Lighting, "EnvironmentSpecularScale", 0)
		setSaved(k, Lighting, "ShadowSoftness", 0)
	end
	apply()
	setSaved(k, Lighting, "Technology", Enum.Technology.Compatibility) -- hidden property, needs sethiddenproperty

	for _, v in ipairs(Lighting:GetDescendants()) do pcall(fixLighting, k, v) end
	local cam = workspace.CurrentCamera
	if cam then
		for _, v in ipairs(cam:GetChildren()) do pcall(fixLighting, k, v) end
		track(m, cam.ChildAdded:Connect(function(v)
			task.defer(function() if ok() then pcall(fixLighting, k, v) end end)
		end))
	end
	track(m, Lighting.DescendantAdded:Connect(function(v)
		task.defer(function() if ok() then pcall(fixLighting, k, v) end end)
	end))

	-- the game rewrites Lighting on world change: write our values again (setSaved keeps the game's value as the new original)
	task.spawn(function()
		while ok() do
			task.wait(1)
			if ok() then pcall(apply) end
		end
	end)
end)

newMod("Water", function(m, ok)
	local k = m.key
	local t = workspace.Terrain
	local function apply()
		setSaved(k, t, "Decoration", false)
		setSaved(k, t, "WaterWaveSize", 0)
		setSaved(k, t, "WaterWaveSpeed", 0)
		setSaved(k, t, "WaterReflectance", 0)
		setSaved(k, t, "WaterTransparency", 1)
	end
	apply()
	task.spawn(function()
		while ok() do
			task.wait(1)
			if ok() then pcall(apply) end
		end
	end)
end)

newMod("Quality", function(m, ok)
	local k = m.key
	local function apply()
		local okR, rendering = pcall(function() return settings().Rendering end)
		if okR and rendering then
			setSaved(k, rendering, "QualityLevel", Enum.QualityLevel.Level01)
			setSaved(k, rendering, "MeshPartDetailLevel", Enum.MeshPartDetailLevel.Level04)
		end
		-- the quality slider itself (applies at once; it is saved by Roblox, so it is rolled back on switch off / GUI close)
		local okG, gs = pcall(function() return UserSettings():GetService("UserGameSettings") end)
		if okG and gs then
			setSaved(k, gs, "SavedQualityLevel", Enum.SavedQualitySetting.QualityLevel1)
		end
	end
	apply()
	-- the engine / Automatic quality can put the level back: write it again
	task.spawn(function()
		while ok() do
			task.wait(1)
			if ok() then pcall(apply) end
		end
	end)
end)

-- ================== MAP ==================
-- mode: "delete" = detach from workspace, "hide" = keep but invisible/silent
local FOLDERS = {
	{ path = {"__MAP", "Cannons"},            mode = "hide"   },
	{ path = {"__MAP", "Boxes"},              mode = "delete" },
	{ path = {"__MAP", "Audio"},              mode = "hide"   },
	{ path = {"__MAP", "Interactive"},        mode = "hide"   },
	{ path = {"__MAP", "Gates"},              mode = "hide"   },
	{ path = {"__MAP", "PlayerSpawns"},       mode = "hide"   },
	{ path = {"__MAP", "Scavenger"},          mode = "hide"   },
	{ path = {"__MAP", "Teleports"},          mode = "hide"   },
	{ path = {"__MAP", "Areas", "Teleports"}, mode = "hide"   },
}

-- Decorations by name (case-insensitive, any depth inside the area folder). Always detached.
local AREA_NAMES = {
	Candy   = {"Chocolate Bar", "Lollipop", "Sucker", "Tree"},
	Haunted = {"Arch", "CryptShop", "Fence", "Gravestone", "Stump", "Tree"},
	Heaven  = {"GateDecor", "Egg", "Mesh", "Pillar"},
	Hell    = {"IslandRock", "Stump", "Tree"},
	Samurai = {"CherryBlossom", "GiantCherryBlossom", "Planter", "SamuraiHouse",
	           "SamuraiSpawnGate", "SamuraiShop", "SamuraiWall", "Shinto"},
	Shop    = {"Bridge", "Chains", "ColosseumWall", "Tree", "Shop Sign", "sign light"},
	Spawn   = {"Pillar", "Side", "Sign", "Tower"},
	Temple  = {"Tree"},
}

local function waitPath(path, ok)
	local cur = workspace
	for _, name in ipairs(path) do
		cur = cur:WaitForChild(name, Cfg.Timeout)
		if not cur or not ok() then return nil end
	end
	return cur
end

newMod("MapClean", function(m, ok)
	for _, entry in ipairs(FOLDERS) do
		task.spawn(function()
			local path = entry.path
			local parentPath = {}
			for i = 1, #path - 1 do parentPath[i] = path[i] end
			local parent = waitPath(parentPath, ok)
			if not parent then return end
			local name = path[#path]

			local function handle(ch)
				if not ok() or ch.Name ~= name then return end
				if entry.mode == "delete" then
					detach(m, ch)
				else
					hideTree(m, ch, true, true, true, ok)
				end
			end
			local existing = parent:FindFirstChild(name)
			if existing then handle(existing) end
			if ok() then track(m, parent.ChildAdded:Connect(handle)) end
		end)
	end

	task.spawn(function()
		local areas = waitPath({"__MAP", "Areas"}, ok)
		if not areas then return end
		for areaName, names in pairs(AREA_NAMES) do
			task.spawn(function()
				local folder = areas:WaitForChild(areaName, Cfg.Timeout)
				if not folder or not ok() then return end
				local set = {}
				for _, n in ipairs(names) do set[string.lower(n)] = true end
				local function check(obj)
					if ok() and set[string.lower(obj.Name)] then detach(m, obj) end
				end
				for _, d in ipairs(folder:GetDescendants()) do check(d) end
				track(m, folder.DescendantAdded:Connect(check))
			end)
		end
	end)
end)

newMod("HideOthers", function(m, ok)
	local function onCharacter(plr, char)
		if plr == LocalPlayer then return end
		-- restore only if the player is still in game and this is still their character
		detach(m, char, function()
			return plr.Parent ~= nil and plr.Character == char
		end)
	end
	local function onPlayer(plr)
		if plr.Character then onCharacter(plr, plr.Character) end
		track(m, plr.CharacterAdded:Connect(function(char)
			if ok() then onCharacter(plr, char) end
		end))
	end
	for _, plr in ipairs(Players:GetPlayers()) do onPlayer(plr) end
	track(m, Players.PlayerAdded:Connect(function(plr)
		if ok() then onPlayer(plr) end
	end))
end)

-- ================== WORLD (whole workspace, local character skipped) ==================
newMod("Materials", function(m, ok)
	local k = m.key
	watchWorkspace(m, ok, function(obj)
		if not obj.Parent or myChar(obj) then return end
		if obj:IsA("BasePart") then
			if obj:IsA("Terrain") then return end
			setSaved(k, obj, "CastShadow", false)
			setSaved(k, obj, "Reflectance", 0)
			setSaved(k, obj, "Material", Enum.Material.SmoothPlastic)
			setSaved(k, obj, "MaterialVariant", "")
			if obj.ClassName == "MeshPart" then
				setSaved(k, obj, "TextureID", "")
			end
		elseif obj:IsA("FileMesh") then
			setSaved(k, obj, "TextureId", "")
		elseif obj:IsA("Decal") then -- also Texture
			setSaved(k, obj, "Transparency", 1)
		elseif obj:IsA("SurfaceAppearance") then
			detach(m, obj)
		end
	end)
end)

local WORLD_EFFECTS = {
	ParticleEmitter = true, Trail = true, Beam = true, Fire = true,
	Smoke = true, Sparkles = true, Highlight = true,
}
local WORLD_LIGHTS = { PointLight = true, SpotLight = true, SurfaceLight = true }

newMod("WorldFX", function(m, ok)
	local k = m.key
	watchWorkspace(m, ok, function(obj)
		if not obj.Parent or myChar(obj) then return end
		local cls = obj.ClassName
		if WORLD_EFFECTS[cls] then
			setSaved(k, obj, "Enabled", false)
			if cls == "ParticleEmitter" then pcall(obj.Clear, obj) end
		elseif WORLD_LIGHTS[cls] then
			setSaved(k, obj, "Enabled", false)
			setSaved(k, obj, "Shadows", false)
		elseif cls == "Explosion" then
			setSaved(k, obj, "Visible", false)
		elseif cls == "ForceField" and isOtherPlayerPart(obj) then
			setSaved(k, obj, "Visible", false)
		end
	end)
end)

newMod("WorldGui", function(m, ok)
	local k = m.key
	watchWorkspace(m, ok, function(obj)
		if not obj.Parent or myChar(obj) then return end
		if obj:IsA("LayerCollector") then
			setSaved(k, obj, "Enabled", false)
		elseif obj:IsA("GuiBase3d") then
			setSaved(k, obj, "Visible", false)
		end
	end)
end)

newMod("WorldSounds", function(m, ok)
	local k = m.key
	watchWorkspace(m, ok, function(obj)
		if obj.Parent and obj:IsA("Sound") then
			setSaved(k, obj, "Volume", 0)
		end
	end)
end)

-- ================== API / LIFECYCLE ==================
local API = { Cfg = Cfg }
local sigConn

function API.Set(key, value)
	if mods[key] then want[key] = value and true or false end
end

function API.Get(key)
	return want[key] and true or false
end

function API.SetAll(value)
	for key in pairs(mods) do want[key] = value and true or false end
end

-- Idempotent. Rolls back every active part synchronously.
function API.Unload()
	if not alive then return end
	alive = false
	if sigConn then
		pcall(function() sigConn:Disconnect() end)
		sigConn = nil
	end
	for _, key in ipairs(order) do
		local m = mods[key]
		if m.active then
			m.active = false
			m.sid = m.sid + 1
			stopModule(m, true)
		end
	end
	if _G.Optimizer == API then _G.Optimizer = nil end
end

-- Reconciler: starts/stops parts to match `want`. If a newer copy took over, this one unloads itself.
task.spawn(function()
	local nextPrune = os.clock() + 30
	while live() do
		if os.clock() >= nextPrune then
			nextPrune = os.clock() + 30
			task.spawn(function()
				pcall(pruneDead)
				pruning = false
			end)
		end
		for _, key in ipairs(order) do
			local m = mods[key]
			local w = want[key] and true or false
			if w and not m.active then
				m.active = true
				m.sid = m.sid + 1
				local id = m.sid
				local function ok()
					return live() and m.active and m.sid == id
				end
				task.spawn(pcall, m.start, m, ok)
			elseif not w and m.active then
				m.active = false
				m.sid = m.sid + 1
				stopModule(m, false)
			end
		end
		task.wait(0.2)
	end
	API.Unload()
end)

_G.Optimizer = API

-- GUI close: PetsSignal fires, everything is rolled back and the optimizer turns off.
local env = (getgenv and getgenv()) or _G
local sig = env.PetsSignal
if sig and not sig.Closed and sig.OnClose then
	sigConn = sig.OnClose(function() API.Unload() end)
end
