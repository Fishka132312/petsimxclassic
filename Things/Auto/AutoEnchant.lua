-- Auto Enchant: pet/enchant selection window over the real inventory; enchants via remote "Enchant Pets".
-- API: _G.AutoEnchantGui = true/false, _G.AutoEnchant.Open/Close/Toggle/Stop/IsOpen/IsRunning().
-- Enchanting continues with the window closed; ends on Stop or when every selected pet has a wanted enchant.
-- Start requires being at the Enchant Machine, else env.__MachineTP.go("enchant") (needs AutoCrafting.lua loaded).
-- Selection persists in env.__AutoEnchantData across re-runs.
-- Re-running destroys the old copy (RUN_ID). env.PetsSignal calls api.Destroy on GUI close.
local env = (getgenv and getgenv()) or _G
local KEY, DATA_KEY = "__AutoEnchant", "__AutoEnchantData"

-- LEGIT_ROLL_DELAY: seconds per enchant in Legit Teleport mode. MAX_AT_ONCE: game limit is 3.
-- PANEL_WIDTH: pixels relative to the 574x287 inventory window. SKIP_RARITIES: cannot be enchanted (same as the game).
local MAX_AT_ONCE   = 3
local ROLL_DELAY    = 2.5
local LEGIT_ROLL_DELAY = 3
local MAX_FAILS     = 3
local PANEL_WIDTH   = 232
local CHUNK         = 72
local SKIP_RARITIES = { Secret = true, Mythical = true, Event = true, Exclusive = true }

if env[KEY] and env[KEY].Destroy then
	pcall(env[KEY].Destroy)
end
local RUN_ID = (env.__AutoEnchantRun or 0) + 1
env.__AutoEnchantRun = RUN_ID

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local player = Players.LocalPlayer
local PlayerGui = player:WaitForChild("PlayerGui")

local Library = require(RS:WaitForChild("Framework"):WaitForChild("Library"))
while not Library.Loaded do RunService.Heartbeat:Wait() end
if env.__AutoEnchantRun ~= RUN_ID then return end

-- Safe Teleport (_G.SafeTeleport, default on): SafeTP.dest puts the player DEPTH studs below the target in an invisible
-- noclip box, clamped every frame; noclip is released if the player ends up far away (respawn, world change).
-- If the server rejects enchants at that depth, lower DEPTH or set _G.SafeTeleportDepth before launch.
local SafeTP = {
	DEPTH = tonumber(_G.SafeTeleportDepth) or 30, SIZE = 16, HEIGHT = 12, THICK = 4, MAXBOXES = 8,
	ORDER = {}, PARTS = {}, INFO = setmetatable({}, { __mode = "k" }), N = 0,
	NAME = "SafeTPBox_Enchant", CURRENT = nil,
	SAVED = setmetatable({}, { __mode = "k" }),
}
if _G.SafeTeleport == nil then _G.SafeTeleport = true end
do
	for _, o in ipairs(workspace:GetChildren()) do
		if o.Name == SafeTP.NAME or o.Name == "SafeTPPlatform_Enchant" then pcall(function() o:Destroy() end) end
	end
end

function SafeTP.on()
	return _G.SafeTeleport == true
end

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

-- above-ground position (for machine distance): adds DEPTH if hidden
function SafeTP.real(pos)
	if SafeTP.on() and SafeTP.standing(pos) then
		return pos + Vector3.new(0, SafeTP.DEPTH, 0)
	end
	return pos
end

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

function SafeTP.ensureSunk(sec)
	if not SafeTP.on() then return end
	local LP = game:GetService("Players").LocalPlayer
	local t0 = os.clock()
	repeat
		local ch = LP.Character
		local root = ch and ch:FindFirstChild("HumanoidRootPart")
		if root and not SafeTP.standing(root.Position) then pcall(SafeTP.sinkHere) end
		task.wait(0.15)
	until os.clock() - t0 >= (sec or 2)
end

do
	local gk = "__SafeTPConns_" .. SafeTP.NAME
	if type(_G[gk]) == "table" then
		for _, c in ipairs(_G[gk]) do pcall(function() c:Disconnect() end) end
	end
	local RunService = game:GetService("RunService")
	local LP = game:GetService("Players").LocalPlayer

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
	SafeTP.conns = { c1, c2 }
end

-- lifts the player after Stop: waits for busy() == false (max 5s), releases noclip; no-op if not under the map
function SafeTP.liftUp(busy)
	if SafeTP.lifting then return end
	SafeTP.lifting = true
	task.spawn(function()
		local t0 = os.clock()
		while busy and busy() and os.clock() - t0 < 5 do task.wait(0.05) end
		SafeTP.lifting = false
		local ch = game:GetService("Players").LocalPlayer.Character
		local root = ch and ch:FindFirstChild("HumanoidRootPart")
		if not root or not SafeTP.standing(root.Position) then return end
		SafeTP.release()
		root.CFrame = root.CFrame + Vector3.new(0, SafeTP.DEPTH, 0)
		pcall(function()
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end)
	end)
end

_G.AutoEnchantGui = false

-- data.pool: uid -> true (selected pets); data.wanted: list of wanted enchant titles
local data = env[DATA_KEY]
if type(data) ~= "table" then
	data = { pool = {}, wanted = {} }
	env[DATA_KEY] = data
end
data.pool = data.pool or {}
data.wanted = data.wanted or {}

-- active = uids being enchanted, done = got a wanted enchant this run, travelling = teleport to machine in progress
local S = {
	alive = true,
	open = false,
	enchanting = false,
	travelling = false,
	active = {},
	done = {},
	finished = 0,
	total = 0,
	remote = nil,
	status = "Ready",
	statusColor = nil,
	gui = nil,
	cells = {},
	chips = {},
	raised = {},
	scroll = nil,
	sections = nil,
	conns = {},
	visible = {},
	qtoken = 0,
	ptoken = 0,
	order = 1,
	emptyLbl = nil,
}

local THEME = {
	Stroke = Color3.fromRGB(28, 69, 82),
	Accent = Color3.fromRGB(59, 177, 252),
	Red = Color3.fromRGB(252, 59, 59),
	Green = Color3.fromRGB(103, 255, 103),
	Gray = Color3.fromRGB(128, 128, 128),
	White = Color3.new(1, 1, 1),
}

local function new(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do o[k] = v end
	if o:IsA("GuiObject") and props.ZIndex == nil and parent and parent:IsA("GuiObject") then
		o.ZIndex = parent.ZIndex + 1
	end
	o.Parent = parent
	return o
end

local function label(parent, props)
	props = table.clone(props)
	local maxSize = props.MaxTextSize or 20
	local noStroke = props.NoStroke
	local strokeThick = props.StrokeThickness or (maxSize >= 16 and 2.6 or 2)
	props.MaxTextSize, props.NoStroke, props.StrokeThickness = nil, nil, nil
	local base = {
		BackgroundTransparency = 1, BorderSizePixel = 0, Font = Enum.Font.FredokaOne,
		TextColor3 = THEME.White, TextScaled = true, Text = "",
	}
	for k, v in pairs(props) do base[k] = v end
	local l = new("TextLabel", base, parent)
	new("UITextSizeConstraint", { MaxTextSize = maxSize, MinTextSize = 6 }, l)
	if not noStroke then
		new("UIStroke", { Color = THEME.Stroke, Thickness = strokeThick }, l)
	end
	return l
end

local IMG = {
	blue = { "rbxassetid://6869680115", "rbxassetid://6903539993", "rbxassetid://6903534547" },
	red = { "rbxassetid://7045637481", "rbxassetid://7045637564", "rbxassetid://6903534547" },
}

local function setBtnLook(btn, kind)
	local t = IMG[kind]
	btn.Image, btn.HoverImage, btn.PressedImage = t[1], t[2], t[3]
end

local function imgButton(parent, p)
	local b = new("ImageButton", {
		Name = p.Name, BackgroundTransparency = 1, BorderSizePixel = 0, AutoButtonColor = false,
		ScaleType = Enum.ScaleType.Slice, SliceCenter = Rect.new(55, 55, 95, 95), SliceScale = p.Slice or 0.25,
		Size = p.Size, Position = p.Position or UDim2.new(), AnchorPoint = p.AnchorPoint or Vector2.new(),
		LayoutOrder = p.LayoutOrder or 0,
	}, parent)
	setBtnLook(b, p.Kind or "blue")
	new("UIPadding", {
		PaddingTop = UDim.new(0.1, 0), PaddingBottom = UDim.new(0.1, 0), PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6),
	}, b)
	local lbl = label(b, { Name = "Label", Text = p.Text or "", Size = UDim2.fromScale(1, 1), MaxTextSize = p.TextSize or 14, NoStroke = true })
	pcall(function() Library.GUIFX.ButtonFX(b) end)
	return b, lbl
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

-- _remoteFunction(name), an upvalue of Network.Invoke, returns the real remote without the anticheat check
local function findHelper(carrier, wantName)
	if type(carrier) ~= "function" or not debug.getupvalues then return nil end
	local okU, ups = pcall(debug.getupvalues, carrier)
	if not okU or type(ups) ~= "table" then return nil end
	for _, f in pairs(ups) do
		if type(f) == "function" and dbgName(f) == wantName then return f end
	end
	return nil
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

-- fallback: game function with constant "UsingMachine" and a string containing "enchant"
local function scanEnchant(helper)
	if not getgc or not debug.getconstants then return nil end
	local okG, funcs = pcall(getgc, false)
	if not okG or type(funcs) ~= "table" then return nil end
	local seen = {}
	for i, f in ipairs(funcs) do
		if type(f) == "function" then
			local okC, cons = pcall(debug.getconstants, f)
			if okC and type(cons) == "table" then
				local hasMachine = false
				for _, c in pairs(cons) do
					if c == "UsingMachine" then hasMachine = true break end
				end
				if hasMachine then
					for _, c in pairs(cons) do
						if type(c) == "string" and #c >= 4 and #c <= 60 and not seen[c] then
							local l = c:lower()
							if l:find("enchant", 1, true) and not l:find("get ", 1, true) and not l:find("cost", 1, true) then
								seen[c] = true
								local r = safeResolve(helper, c)
								if r and r:IsA("RemoteFunction") then return r, c end
							end
						end
					end
				end
			end
		end
		if i % 3000 == 0 then task.wait() end
	end
	return nil
end

local lastFind = -1e9
local function getRemote()
	local r = S.remote
	if typeof(r) == "Instance" and r.Parent ~= nil then return r end
	S.remote = nil
	if os.clock() - lastFind < 5 then return nil end
	lastFind = os.clock()

	local net = Library.Network
	local helper = type(net) == "table" and findHelper(net.Invoke, "_remoteFunction")
	if not helper then
		return nil
	end
	local found = safeResolve(helper, "Enchant Pets")
	if not (found and found:IsA("RemoteFunction")) then
		found = scanEnchant(helper)
	end
	if found then
		S.remote = found
		return found
	end
	return nil
end

local function petName(pet)
	local dir = Library.Directory.Pets[pet.id]
	local name = dir and dir.name or tostring(pet.id)
	if pet.dm then name = "Dark Matter " .. name
	elseif pet.r then name = "Rainbow " .. name
	elseif pet.g then name = "Golden " .. name end
	return name
end

local function powerTitles(pet)
	local out = {}
	for _, p in ipairs(pet.powers or {}) do
		local dir = Library.Directory.Powers[p[1]]
		local tier = dir and dir.tiers[p[2]]
		if tier then out[#out + 1] = tier.title end
	end
	return out
end

local function isWanted(title)
	return table.find(data.wanted, title) ~= nil
end

local function hasWanted(pet)
	for _, title in ipairs(powerTitles(pet)) do
		if isWanted(title) then return true end
	end
	return false
end

local function buildEnchantList()
	local powers = {}
	for id, dir in pairs(Library.Directory.Powers) do
		local open = true
		pcall(function() open = Library.RebornLock.PowerOpen(id) end)
		if open then powers[#powers + 1] = dir end
	end
	table.sort(powers, function(a, b) return (a.dropWeight or 0) < (b.dropWeight or 0) end)
	local list, seen = {}, {}
	for _, dir in ipairs(powers) do
		if dir.canDrop then
			for _, tier in ipairs(dir.tiers) do
				if tier.title and not seen[tier.title] then
					seen[tier.title] = true
					list[#list + 1] = tier.title
				end
			end
		end
	end
	return list
end

local function inBooth(uid)
	local ok, res = pcall(Library.Signal.Invoke, "Is Trading Booth Pet", uid)
	return ok and res
end

local function poolList(prune)
	local list = {}
	for uid in pairs(data.pool) do
		if Library.PetCmds.Get(uid) then
			list[#list + 1] = uid
		elseif prune then
			data.pool[uid] = nil
		end
	end
	return list
end

local function costOf(list)
	local ok, total = pcall(function()
		local sum = 0
		for _, uid in ipairs(list) do
			local pet = Library.PetCmds.Get(uid)
			if pet then
				sum += Library.RebornBalance.MachineCost(Library.Shared.EnchantCost, Library.Shared.EnchantHardcoreCost, pet.hc)
			end
		end
		local save = Library.Save.Get()
		local m = save and save.Mastery and save.Mastery.Enchanting
		if m and Library.Shared.MasteryXPToLevel(m) >= 99 then sum = math.round(sum * 0.75) end
		return sum
	end)
	if ok and type(total) == "number" then
		local okC, txt = pcall(Library.Functions.Commas, total)
		return okC and txt or tostring(total)
	end
	return "?"
end

local ui = {}
local confirmUntil = 0
local refreshCells
local rebuildPets

local function setStatus(text, color)
	S.status, S.statusColor = text, color
	if ui.status then
		ui.status.Text = text
		ui.status.TextColor3 = color or THEME.White
	end
end

local function refreshInfo()
	if not ui.selTitle then return end
	local pool = poolList(false)
	if S.enchanting then
		ui.selTitle.Text = string.format("Enchanted: %d / %d", S.finished, S.total)
	else
		ui.selTitle.Text = string.format("Pets: %d    Enchants: %d", #pool, #data.wanted)
	end

	local lines = {}
	if S.enchanting and #S.active > 0 then
		for _, uid in ipairs(S.active) do
			local pet = Library.PetCmds.Get(uid)
			if pet then lines[#lines + 1] = petName(pet) end
		end
		ui.selInfo.Text = "Now: " .. table.concat(lines, ", ")
	else
		ui.selInfo.Text = #pool > 0 and ("Random " .. math.min(MAX_AT_ONCE, #pool) .. " at a time") or "Pick pets in the inventory"
	end

	local sample = {}
	if S.enchanting and #S.active > 0 then
		sample = S.active
	else
		for i = 1, math.min(MAX_AT_ONCE, #pool) do sample[i] = pool[i] end
	end
	ui.cost.Text = costOf(sample)

	if refreshCells then refreshCells() end
end

local function refreshChips()
	if not ui.status then return end
	for title, chip in pairs(S.chips) do
		chip.ImageColor3 = isWanted(title) and THEME.White or THEME.Gray
	end
	refreshInfo()
end

local function updateStartButton()
	if not (ui.start and ui.startLbl) then return end
	if S.enchanting or S.travelling then
		setBtnLook(ui.start, "red")
		ui.startLbl.Text = "Stop"
	else
		setBtnLook(ui.start, "blue")
		ui.startLbl.Text = "Start Enchant"
	end
end

local function locked()
	if S.enchanting then
		setStatus("Press Stop to change the selection", THEME.Red)
		return true
	end
	return false
end

local function togglePet(uid)
	if locked() then return end
	if data.pool[uid] then
		data.pool[uid] = nil
	else
		data.pool[uid] = true
	end
	confirmUntil = 0
	refreshInfo()
end

local function toggleWanted(title)
	if locked() then return end
	local idx = table.find(data.wanted, title)
	if idx then table.remove(data.wanted, idx) else table.insert(data.wanted, title) end
	confirmUntil = 0
	refreshChips()
end

local function raiseOverlays()
	for _, g in ipairs(PlayerGui:GetChildren()) do
		if g:IsA("ScreenGui") and g ~= S.gui and g.DisplayOrder >= 0 and g.Name:lower():find("overlay", 1, true) then
			if S.raised[g] == nil then S.raised[g] = g.DisplayOrder end
			g.DisplayOrder = S.order + 1
		end
	end
end

local function restoreOverlays()
	for g, order in pairs(S.raised) do
		pcall(function() g.DisplayOrder = order end)
	end
	S.raised = {}
end

local inv = Library.GUI.Inventory
local petTemplate = Library.Assets.UI.Inventory.Pet

local function getPetsFrame()
	local ok, p = pcall(function() return inv.Main.Pets end)
	if ok and typeof(p) == "Instance" then return p end
	return nil
end

local function getInvFrame()
	local ok, f = pcall(function() return inv.Frame end)
	if ok and typeof(f) == "Instance" then return f end
	local ok2, f2 = pcall(function() return inv.Gui.Frame end)
	if ok2 and typeof(f2) == "Instance" then return f2 end
	return nil
end

local function getQueryBox()
	local ok, q = pcall(function() return inv.Frame.Bottom.Search.Query end)
	if ok and typeof(q) == "Instance" and q:IsA("TextBox") then return q end
	local ok2, q2 = pcall(function() return inv.Query end)
	if ok2 and typeof(q2) == "Instance" and q2:IsA("TextBox") then return q2 end
	return nil
end

local COPY_PROPS = {
	"Position", "Size", "AnchorPoint", "ZIndex", "LayoutOrder", "BackgroundColor3", "BackgroundTransparency",
	"BorderSizePixel", "ClipsDescendants", "ScrollBarThickness", "ScrollBarImageColor3",
	"ScrollBarImageTransparency", "ScrollingDirection", "ElasticBehavior", "VerticalScrollBarInset",
	"VerticalScrollBarPosition", "TopImage", "MidImage", "BottomImage",
}

local function paintCell(uid, cell)
	local eq = cell:FindFirstChild("Equipped")
	if eq and eq:IsA("GuiObject") then eq.Visible = data.pool[uid] == true end
end

refreshCells = function()
	for uid, cell in pairs(S.cells) do paintCell(uid, cell) end
end

local function createSection(name, realFrame, parent)
	local frame = new("Frame", {
		Name = name, BackgroundTransparency = 1, BorderSizePixel = 0, Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = realFrame and realFrame.LayoutOrder or (name == "Normal" and 1 or 0),
	}, parent)
	local realGrid = realFrame and realFrame:FindFirstChildOfClass("UIGridLayout")
	local grid
	if realGrid then
		grid = realGrid:Clone()
	else
		grid = Instance.new("UIGridLayout")
		grid.CellSize = UDim2.fromOffset(91, 91)
		grid.CellPadding = UDim2.fromOffset(20, 20)
		grid.SortOrder = Enum.SortOrder.LayoutOrder
	end
	grid.Parent = frame
	local realPad = realFrame and realFrame:FindFirstChildOfClass("UIPadding")
	if realPad then realPad:Clone().Parent = frame end
	return { frame = frame, list = {}, rendered = 0 }
end

local function makeCell(sec, order, pet)
	local uid = pet.uid
	local ok, cell = pcall(function() return petTemplate:Clone() end)
	if not ok or not cell then return end
	pcall(Library.PetUI.Create, cell, uid)
	cell.Name = uid
	cell.LayoutOrder = order
	cell.Visible = true
	local eq = cell:FindFirstChild("Equipped")
	if eq and eq:IsA("GuiObject") then eq.Visible = false end
	cell.Parent = sec.frame
	cell.Activated:Connect(function() togglePet(uid) end)
	cell.MouseEnter:Connect(raiseOverlays)
	pcall(function() Library.GUIFX.ButtonFX(cell) end)
	S.cells[uid] = cell
	paintCell(uid, cell)
end

local function renderMore(sec)
	if not sec or sec.rendered >= #sec.list then return end
	local last = math.min(#sec.list, sec.rendered + CHUNK)
	for i = sec.rendered + 1, last do
		makeCell(sec, i, sec.list[i])
	end
	sec.rendered = last
end

local function maybeLoadMore()
	local s = S.scroll
	if not S.open or not s or not s.Parent or not S.sections then return end
	if s.CanvasPosition.Y + s.AbsoluteWindowSize.Y > s.AbsoluteCanvasSize.Y - 700 then
		renderMore(S.sections.titanic)
		renderMore(S.sections.normal)
	end
end

local function listable(pet)
	local dir = Library.Directory.Pets[pet.id]
	if dir and not (dir.isPremium or dir.isGift or SKIP_RARITIES[dir.rarity]) then return dir end
	return nil
end

local function matchesQuery(pet, dir, q)
	if q == "" then return true end
	if string.find(string.lower(petName(pet)), q, 1, true) then return true end
	if string.find(string.lower(tostring(dir.rarity or "")), q, 1, true) then return true end
	if dir.huge and string.find("huge", q, 1, true) then return true end
	if dir.titanic and string.find("titanic", q, 1, true) then return true end
	return false
end

rebuildPets = function(keepScroll)
	if not (S.open and S.scroll and S.sections) then return end
	local qb = getQueryBox()
	local q = qb and string.lower(qb.Text) or ""
	q = string.match(q, "^%s*(.-)%s*$") or ""
	local pos = S.scroll.CanvasPosition

	for _, c in pairs(S.cells) do pcall(function() c:Destroy() end) end
	S.cells, S.visible = {}, {}
	for _, sec in pairs(S.sections) do sec.list, sec.rendered = {}, 0 end

	local save = Library.Save.Get()
	local normalList, titanicList = {}, {}
	if save then
		local sorted = Library.Shared.SortPets(save, table.clone(save.Pets))
		for _, pet in ipairs(sorted) do
			local dir = listable(pet)
			if dir and matchesQuery(pet, dir, q) then
				S.visible[#S.visible + 1] = pet.uid
				table.insert(dir.titanic and titanicList or normalList, pet)
			end
		end
	end
	S.sections.normal.list = normalList
	S.sections.titanic.list = titanicList
	S.sections.titanic.frame.Visible = #titanicList > 0
	renderMore(S.sections.titanic)
	renderMore(S.sections.normal)
	if S.emptyLbl then S.emptyLbl.Visible = (#normalList + #titanicList) == 0 end
	S.scroll.CanvasPosition = keepScroll and pos or Vector2.new()
	refreshInfo()
	task.delay(0.15, maybeLoadMore)
end

local function schedulePets()
	S.ptoken += 1
	local mine = S.ptoken
	task.delay(0.3, function()
		if mine ~= S.ptoken or not S.open then return end
		if S.enchanting then
			for uid, cell in pairs(S.cells) do
				if not Library.PetCmds.Get(uid) then
					pcall(function() cell:Destroy() end)
					S.cells[uid] = nil
				end
			end
			refreshInfo()
		else
			rebuildPets(true)
		end
	end)
end

local function cancelTravel()
	local tp = env.__MachineTP
	if tp and tp.cancel then pcall(tp.cancel) end
end

local function stopEnchant(msg, color)
	S.enchanting = false
	cancelTravel()
	S.active = {}
	SafeTP.liftUp(function() return S.loopRunning end)
	updateStartButton()
	setStatus(msg or "Stopped", color or THEME.White)
	refreshInfo()
end

-- at the machine: MachineTP.near("enchant") or hidden in our box (DEPTH below the real position)
local function nearEnchant()
	local tp = env.__MachineTP
	if not tp then return false end
	local ch = player.Character
	local root = ch and ch:FindFirstChild("HumanoidRootPart")
	if root and SafeTP.standing(root.Position) then return true end
	return tp.near("enchant") and true or false
end

local function sinkAtEnchant()
	if not S.alive or not SafeTP.on() then return end
	local tp = env.__MachineTP
	if not (tp and tp.near("enchant")) then return end
	pcall(SafeTP.sinkHere)
end

local function ensureAtEnchant()
	local tp = env.__MachineTP
	if not tp then return false, "AutoCrafting.lua is not loaded" end
	if nearEnchant() then return true end
	setStatus("Going to the Enchant Machine...", THEME.White)
	return tp.go("enchant")
end

-- loop: 1) drop pets that got a wanted enchant; 2) refill randomly from pool up to MAX_AT_ONCE; 3) InvokeServer(uids, true, wantedTitles).
-- Left the machine -> MachineTP.go and retry (not a failure); MAX_FAILS consecutive failures -> stop.
local function enchantLoopInner()
	S.enchanting = true
	S.active, S.done, S.finished = {}, {}, 0
	S.total = #poolList(true)
	updateStartButton()
	refreshInfo()

	local fails, rolls, farTries = 0, 0, 0
	local farm = _G.PetTools and _G.PetTools.AutoFarm
	local startEpoch = farm and farm.WalkEpoch and farm.WalkEpoch()
	while S.alive and S.enchanting do
		local keep = {}
		for _, uid in ipairs(S.active) do
			local pet = Library.PetCmds.Get(uid)
			if pet then
				if hasWanted(pet) then
					S.done[uid] = true
					S.finished += 1
				else
					keep[#keep + 1] = uid
				end
			end
		end
		S.active = keep

		if #S.active < MAX_AT_ONCE then
			local cands = {}
			for _, uid in ipairs(poolList(false)) do
				if not S.done[uid] and not table.find(S.active, uid) then
					local pet = Library.PetCmds.Get(uid)
					if hasWanted(pet) then
						S.done[uid] = true
						S.finished += 1
					else
						cands[#cands + 1] = uid
					end
				end
			end
			while #S.active < MAX_AT_ONCE and #cands > 0 do
				local uid = table.remove(cands, math.random(#cands))
				if not inBooth(uid) then S.active[#S.active + 1] = uid end
			end
		end
		refreshInfo()

		if #S.active == 0 then
			stopEnchant(string.format("Done: %d pets got the enchant (rolls: %d)", S.finished, rolls), THEME.Green)
			return
		end

		sinkAtEnchant()
		local remote = getRemote()
		local todo = table.clone(S.active)
		local wanted = table.clone(data.wanted)
		local ok, res, msg
		local tRoll = os.clock()
		Library.Variables.UsingMachine = true
		if remote then
			ok, res, msg = pcall(function() return remote:InvokeServer(todo, true, wanted) end)
		else
			ok, res, msg = pcall(Library.Network.Invoke, "Enchant Pets", todo, true, wanted)
		end
		Library.Variables.UsingMachine = false
		if not (S.alive and S.enchanting) then return end -- stopped during the roll: do not travel anywhere

		if ok and res then
			rolls += 1
			fails, farTries = 0, 0
			setStatus(string.format("Enchanting... rolls: %d", rolls), THEME.White)
			if _G.LegitTeleport == true then
				task.wait(math.max(0.1, LEGIT_ROLL_DELAY - (os.clock() - tRoll)))
			else
				task.wait(ROLL_DELAY)
			end
		elseif (env.__MachineTP and not nearEnchant()) and farTries < 3 then
			farTries += 1
			if startEpoch and farm.WalkEpoch() ~= startEpoch then -- the user went elsewhere: do not pull them back
				stopEnchant("Stopped: the route was cancelled", THEME.White)
				return
			end
			setStatus("Returning to the Enchant Machine...", THEME.White)
			local af = _G.PetTools and _G.PetTools.AutoFarm
			local epoch = af and af.WalkEpoch and af.WalkEpoch()
			env.__MachineTP.go("enchant")
			if epoch and af.WalkAborted(epoch) then
				stopEnchant("Stopped: the route was cancelled", THEME.White)
				return
			end
			task.wait(1)
			sinkAtEnchant()
		else
			farTries = 0
			fails += 1
			if not remote then
				stopEnchant("Enchant remote not found", THEME.Red)
				return
			end
			setStatus("Failed: " .. tostring(msg or (ok and "server refused" or res)), THEME.Red)
			if fails >= MAX_FAILS then
				stopEnchant("Stopped: " .. tostring(msg or "server refused"), THEME.Red)
				return
			end
			task.wait(2)
		end
	end
	if S.enchanting then stopEnchant("Stopped") end
end

local function enchantLoop()
	S.loopRunning = true
	local ok, err = pcall(enchantLoopInner)
	S.loopRunning = false
	if not ok then
		if S.enchanting then stopEnchant("Error: " .. tostring(err), THEME.Red) end
	end
end

local function onStart()
	if S.travelling then -- second press while travelling = cancel
		S.travelId = (S.travelId or 0) + 1
		S.travelling = false
		cancelTravel()
		updateStartButton()
		setStatus("Stopped", THEME.White)
		return
	end
	if S.enchanting then
		stopEnchant("Stopped", THEME.White)
		return
	end
	local pool = poolList(true)
	if #pool == 0 then setStatus("Select at least one pet", THEME.Red) return end
	if #data.wanted == 0 then setStatus("Pick at least one enchant", THEME.Red) return end

	local replaces = false
	for _, uid in ipairs(pool) do
		local pet = Library.PetCmds.Get(uid)
		if pet and pet.powers and #pet.powers > 0 and not hasWanted(pet) then replaces = true break end
	end
	if replaces and os.clock() > confirmUntil then
		confirmUntil = os.clock() + 6
		if ui.startLbl then ui.startLbl.Text = "Confirm" end
		setStatus("Existing enchants will be replaced. Tap again to confirm", THEME.Red)
		task.delay(6, function()
			if ui.startLbl and not S.enchanting and os.clock() >= confirmUntil then updateStartButton() end
		end)
		return
	end
	confirmUntil = 0
	S.travelling = true
	S.travelId = (S.travelId or 0) + 1
	local myId = S.travelId
	updateStartButton()
	local af = _G.PetTools and _G.PetTools.AutoFarm
	if af and af.NewCommand then af.NewCommand() end
	local epoch = af and af.WalkEpoch and af.WalkEpoch()
	local function aborted() return epoch ~= nil and af.WalkAborted(epoch) end
	task.spawn(function()
		-- a teleport error does not stop enchanting: retry until success or Stop
		local ok, why
		while S.alive and S.travelId == myId do
			local t1 = os.clock()
			while _G.RankTripBusy and not aborted() and os.clock() - t1 < 20 do task.wait(0.2) end -- let the cancelled trip finish
			if aborted() then break end
			ok, why = ensureAtEnchant()
			if ok or S.travelId ~= myId or aborted() then break end
			local wait = 5
			setStatus("Can't reach the Enchant Machine: " .. tostring(why) .. ". Retrying in " .. wait .. "s...", THEME.Red)
			local t0 = os.clock()
			while S.alive and S.travelId == myId and os.clock() - t0 < wait do task.wait(0.2) end
		end
		if not S.alive or S.travelId ~= myId then return end
		S.travelling = false
		updateStartButton()
		if not ok and aborted() then
			setStatus("Stopped: the route was cancelled", THEME.White)
			return
		end
		sinkAtEnchant()
		enchantLoop()
	end)
end

-- panel is laid out in 574x287 inventory pixels and scaled with UIScale
local REF_H = 287
local function buildPanel()
	local guiOk, ignoreInset = pcall(function() return inv.Gui.IgnoreGuiInset end)
	local gui = new("ScreenGui", {
		Name = "AutoEnchantGui", ResetOnSpawn = false, IgnoreGuiInset = guiOk and ignoreInset or false,
		DisplayOrder = S.order, ZIndexBehavior = Enum.ZIndexBehavior.Global,
	}, PlayerGui)
	S.gui = gui

	local root = new("Frame", {
		Name = "Panel", Size = UDim2.fromOffset(PANEL_WIDTH, REF_H), BackgroundColor3 = THEME.White,
		BorderSizePixel = 0, Active = true, Visible = false, ZIndex = 1,
	}, gui)
	local pscale = new("UIScale", { Scale = 1 }, root)
	new("UICorner", { CornerRadius = UDim.new(0.075, 0) }, root)
	new("UIStroke", { Color = THEME.Stroke, Thickness = 5.234, ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual, LineJoinMode = Enum.LineJoinMode.Round }, root)

	local bg1 = new("Frame", {
		Name = "bg", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.51), Size = UDim2.fromScale(1.02, 1.05),
		Rotation = -4.5, ZIndex = -4, BackgroundColor3 = THEME.Stroke, BorderSizePixel = 0,
	}, root)
	new("UICorner", { CornerRadius = UDim.new(0.1, 0) }, bg1)
	local bg2 = new("Frame", {
		Name = "bg", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.494, 0.52), Size = UDim2.fromScale(1.014, 1.03),
		Rotation = -2, ZIndex = -3, BackgroundColor3 = THEME.Accent, BorderSizePixel = 0,
	}, root)
	new("UICorner", { CornerRadius = UDim.new(0.1, 0) }, bg2)
	local pattern = new("ImageLabel", {
		Name = "pattern", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = 1,
		Image = "rbxassetid://6511368117", ImageColor3 = Color3.fromRGB(59, 180, 255), ImageTransparency = 0.95,
		ScaleType = Enum.ScaleType.Tile, TileSize = UDim2.fromOffset(100, 100),
	}, root)
	new("UICorner", { CornerRadius = UDim.new(0.1, 0) }, pattern)

	label(root, {
		Name = "Title", Text = "Auto Enchant", AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(-0.03, 0, 0.07, -12),
		Size = UDim2.fromScale(0.9, 0.18), Rotation = -2, ZIndex = 50, TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Bottom, MaxTextSize = 50, StrokeThickness = 4.113,
	})

	ui.selTitle = label(root, {
		Name = "SelTitle", Position = UDim2.fromOffset(12, 14), Size = UDim2.new(1, -24, 0, 20),
		TextXAlignment = Enum.TextXAlignment.Left, MaxTextSize = 17, StrokeThickness = 2.2,
	})
	ui.selInfo = label(root, {
		Name = "SelInfo", Position = UDim2.fromOffset(12, 34), Size = UDim2.new(1, -24, 0, 14),
		TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = THEME.Accent, MaxTextSize = 12, StrokeThickness = 1.8,
	})

	local tools = new("Frame", { Name = "Tools", Position = UDim2.fromOffset(12, 52), Size = UDim2.new(1, -24, 0, 26), BackgroundTransparency = 1 }, root)
	local allBtn = imgButton(tools, { Name = "SelectAll", Text = "Select all", Size = UDim2.new(0.5, -3, 1, 0), Slice = 0.23, TextSize = 14 })
	local clearBtn = imgButton(tools, {
		Name = "Clear", Text = "Clear", Kind = "red", AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0.5, -3, 1, 0), Slice = 0.23, TextSize = 14,
	})
	allBtn.Activated:Connect(function()
		if locked() then return end
		for _, uid in ipairs(S.visible) do data.pool[uid] = true end
		refreshInfo()
	end)
	clearBtn.Activated:Connect(function()
		if locked() then return end
		data.pool = {}
		refreshInfo()
	end)

	local holder = new("ScrollingFrame", {
		Name = "Holder", Position = UDim2.fromOffset(8, 84), Size = UDim2.new(1, -16, 0, 119), BackgroundTransparency = 1,
		BorderSizePixel = 0, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, ClipsDescendants = true,
		ScrollingDirection = Enum.ScrollingDirection.Y, ElasticBehavior = Enum.ElasticBehavior.WhenScrollable,
		ScrollBarThickness = 8, ScrollBarImageColor3 = THEME.Accent,
		TopImage = "rbxassetid://5722188468", MidImage = "rbxassetid://5722187782", BottomImage = "rbxassetid://5722186442",
	}, root)
	new("UIGridLayout", { CellSize = UDim2.new(0.5, -5, 0, 27), CellPadding = UDim2.fromOffset(4, 5), SortOrder = Enum.SortOrder.LayoutOrder }, holder)
	new("UIPadding", { PaddingTop = UDim.new(0, 3), PaddingBottom = UDim.new(0, 3), PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 10) }, holder)
	for i, title in ipairs(buildEnchantList()) do
		local chip = imgButton(holder, { Name = title, Text = title, Size = UDim2.new(), Slice = 0.22, TextSize = 13, LayoutOrder = i })
		chip.ImageColor3 = THEME.Gray
		chip.Activated:Connect(function() toggleWanted(title) end)
		S.chips[title] = chip
	end

	ui.status = label(root, {
		Name = "Status", Position = UDim2.fromOffset(12, 205), Size = UDim2.new(1, -24, 0, 22), TextWrapped = true,
		MaxTextSize = 13, StrokeThickness = 1.8,
	})
	local costRow = new("Frame", { Name = "CostRow", Position = UDim2.fromOffset(12, 228), Size = UDim2.new(1, -24, 0, 17), BackgroundTransparency = 1 }, root)
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal, HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center, SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4),
	}, costRow)
	new("ImageLabel", {
		Name = "Diamond Icon", LayoutOrder = 1, Size = UDim2.new(0, 11, 1, 0), BackgroundTransparency = 1,
		Image = "rbxassetid://7786012670", ScaleType = Enum.ScaleType.Fit,
	}, costRow)
	ui.cost = new("TextLabel", {
		Name = "Cost", LayoutOrder = 2, Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, BackgroundTransparency = 1,
		Font = Enum.Font.FredokaOne, TextSize = 16, TextColor3 = THEME.White, Text = "0",
	}, costRow)
	new("UIGradient", { Color = ColorSequence.new(Color3.fromRGB(187, 255, 251), Color3.fromRGB(67, 246, 255)), Rotation = 90 }, ui.cost)
	new("UIStroke", { Color = THEME.Stroke, Thickness = 2.243, ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual, LineJoinMode = Enum.LineJoinMode.Bevel }, ui.cost)

	ui.start, ui.startLbl = imgButton(root, {
		Name = "Start", Text = "Start Enchant", Position = UDim2.fromOffset(12, 248), Size = UDim2.new(1, -24, 0, 28), Slice = 0.26, TextSize = 17,
	})
	ui.start.Activated:Connect(onStart)

	local function syncPanel()
		local f = getInvFrame()
		local enabled = false
		pcall(function() enabled = inv.Gui.Enabled end)
		if not (f and f.Parent and enabled and f.AbsoluteSize.Y > 50) then
			root.Visible = false
			return
		end
		local k = f.AbsoluteSize.Y / REF_H
		local screenW = gui.AbsoluteSize.X
		local fw = f.AbsoluteSize.X
		local gap = fw * 0.05
		local avail = screenW - fw - gap - 8
		local pw = math.clamp(avail / k, 170, PANEL_WIDTH)
		pscale.Scale = k
		root.Size = UDim2.fromOffset(pw, REF_H)
		local left = math.max(4, (screenW - (fw + gap + pw * k)) / 2)
		local dx = left - f.AbsolutePosition.X
		if math.abs(dx) > 1 then
			local fp = f.Position
			f.Position = UDim2.new(fp.X.Scale, fp.X.Offset + dx, fp.Y.Scale, fp.Y.Offset)
		end
		root.Position = UDim2.fromOffset(left + fw + gap, f.AbsolutePosition.Y)
		root.Visible = true
	end
	S.conns[#S.conns + 1] = RunService.RenderStepped:Connect(syncPanel)
	syncPanel()
end

local function openGui()
	if S.open or not S.alive then return end
	local pets = getPetsFrame()
	if not pets then error("inventory pets list not found (Library.GUI.Inventory.Main.Pets)") end
	S.open = true
	ui = {}
	S.cells, S.chips, S.visible = {}, {}, {}
	local okO, order = pcall(function() return inv.Gui.DisplayOrder end)
	S.order = (okO and order or 0) + 1

	local fr0 = getInvFrame()
	S.basePos = fr0 and fr0.Position or nil
	pcall(function() inv.Gui.Enabled = true end)

	pets.Visible = false
	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "AutoEnchantPets"
	for _, p in ipairs(COPY_PROPS) do
		pcall(function() scroll[p] = pets[p] end)
	end
	scroll.CanvasSize = UDim2.new()
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.Visible = true
	local list = pets:FindFirstChildOfClass("UIListLayout")
	if list then
		list:Clone().Parent = scroll
	else
		new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 20) }, scroll)
	end
	local pad = pets:FindFirstChildOfClass("UIPadding")
	if pad then pad:Clone().Parent = scroll end
	S.sections = {
		normal = createSection("Normal", pets:FindFirstChild("Normal"), scroll),
		titanic = createSection("Titanic", pets:FindFirstChild("Titanic"), scroll),
	}
	scroll.Parent = pets.Parent
	S.scroll = scroll

	S.emptyLbl = label(pets.Parent, {
		Name = "AutoEnchantEmpty", Text = "No pets available\nfor enchanting", AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0.8, 0, 0, 56), MaxTextSize = 20, Visible = false,
	})

	buildPanel()

	S.conns[#S.conns + 1] = scroll:GetPropertyChangedSignal("CanvasPosition"):Connect(maybeLoadMore)
	S.conns[#S.conns + 1] = scroll:GetPropertyChangedSignal("AbsoluteCanvasSize"):Connect(maybeLoadMore)
	local qb = getQueryBox()
	if qb then
		S.conns[#S.conns + 1] = qb:GetPropertyChangedSignal("Text"):Connect(function()
			S.qtoken += 1
			local mine = S.qtoken
			task.delay(0.15, function()
				if mine == S.qtoken and S.open then rebuildPets(false) end
			end)
		end)
	end
	S.conns[#S.conns + 1] = Library.Signal.Fired("Stat Changed"):Connect(function(stat)
		if stat == "Pets" then schedulePets() end
	end)
	S.conns[#S.conns + 1] = inv.Gui:GetPropertyChangedSignal("Enabled"):Connect(function()
		if not inv.Gui.Enabled then _G.AutoEnchantGui = false end
	end)

	poolList(true)
	rebuildPets(false)
	refreshChips()
	updateStartButton()
	setStatus(S.status, S.statusColor)
	raiseOverlays()
	if not S.enchanting then
		task.spawn(function()
			getRemote()
			if S.remote and not S.enchanting and S.open then setStatus("Ready (remote found)", THEME.White) end
		end)
	end
end

-- closing the window does NOT stop enchanting
local function closeGui()
	if not (S.open or S.scroll or S.gui) then return end
	S.open = false
	for _, c in ipairs(S.conns) do pcall(function() c:Disconnect() end) end
	S.conns = {}
	pcall(function() Library.InfoOverlay.Remove() end)
	restoreOverlays()
	if S.scroll then pcall(function() S.scroll:Destroy() end) end
	if S.emptyLbl then pcall(function() S.emptyLbl:Destroy() end) end
	if S.gui then pcall(function() S.gui:Destroy() end) end
	S.scroll, S.sections, S.emptyLbl, S.gui = nil, nil, nil, nil
	S.cells, S.chips, S.visible, ui = {}, {}, {}, {}

	local pets = getPetsFrame()
	if pets then pets.Visible = true end
	local fr1 = getInvFrame()
	if fr1 and S.basePos then pcall(function() fr1.Position = S.basePos end) end
	S.basePos = nil
	pcall(function() Library.Signal.Fire("Lock Changed") end)
	pcall(function()
		if inv.Gui.Enabled then inv.Gui.Enabled = false end
	end)
end

local api = {}
function api.Open() _G.AutoEnchantGui = true end
function api.Close() _G.AutoEnchantGui = false end
function api.Toggle() _G.AutoEnchantGui = not _G.AutoEnchantGui end
function api.IsOpen() return S.open end
function api.IsRunning() return S.enchanting end
function api.Stop() if S.enchanting then stopEnchant("Stopped", THEME.White) end end
local destroyed, sigConn = false, nil
function api.Destroy()
	if destroyed then return end
	destroyed = true
	if sigConn then pcall(function() sigConn:Disconnect() end) end
	S.alive = false
	S.enchanting = false
	SafeTP.lifting = false
	SafeTP.liftUp(nil)
	if env[KEY] == api then Library.Variables.UsingMachine = false end
	closeGui()
	for _, c in ipairs(SafeTP.conns or {}) do pcall(function() c:Disconnect() end) end
	SafeTP.clear()
	if _G.AutoEnchant == api then _G.AutoEnchant = nil end
	if env[KEY] == api then env[KEY] = nil end
end
_G.AutoEnchant = api
env[KEY] = api

local sig = env.PetsSignal
if sig and sig.OnClose then
	sigConn = sig.OnClose(function() api.Destroy() end)
end

task.spawn(function()
	while S.alive do
		local want = _G.AutoEnchantGui and true or false
		if want and not S.open then
			local ok = pcall(openGui)
			if not ok then
				S.open = false
				pcall(closeGui)
				_G.AutoEnchantGui = false
			end
		elseif not want and S.open then
			closeGui()
		end
		task.wait(0.15)
	end
end)
