-- PerHourCounter
-- Under each currency frame in PlayerGui.Main.Right shows a smaller copy with farm speed per hour (/h).
-- Speed = change over the last WINDOW seconds, scaled to one hour (gained minus spent).
-- First MIN_ELAPSED seconds show "..." until enough data is collected.
--
-- Counting ALWAYS runs from script start. The flag only shows/hides the GUI:
--   _G.StatsFarm = true   -> copies visible
--   _G.StatsFarm = false  -> copies removed, counting continues
-- If _G.StatsFarm is nil at start, it is set to false.
--
-- Re-run: env.__FarmStats.Destroy() kills the previous instance (RUN_ID prevents overlapping runs).
-- env.PetsSignal.OnClose also calls Destroy (counting stops, copies removed).
--
-- Copy sizing: original's AbsoluteSize * SCALE_W/SCALE_H, converted to Scale of `right`,
-- so all copies look the same on PC and mobile. Size constraints / UIScale / AutomaticSize
-- on the copy root are stripped, otherwise they override the shrink.

local FLAG = "StatsFarm"

local env = (getgenv and getgenv()) or _G
local UMB_KEY = "__FarmStats"
if env[UMB_KEY] and env[UMB_KEY].Destroy then
	pcall(env[UMB_KEY].Destroy)
	env[UMB_KEY] = nil
end
local RUN_ID = (env.__FarmStatsRun or 0) + 1
env.__FarmStatsRun = RUN_ID
if _G[FLAG] == nil then
	_G[FLAG] = false
end

local function enabled()
	return _G[FLAG] and true or false
end

local Players = game:GetService("Players")

---------------- SETTINGS ----------------
local WINDOW      = 300
local SCALE_W     = 0.8
local SCALE_H     = 0.75
local SUFFIX      = "/h"
local MIN_ELAPSED = 10
local IGNORE      = { Rank = true }
------------------------------------------

local alive = true
local shown = false
local conns = {}
local tracked = {} -- [frame] = st
local right

local function disconnectAll(list)
	for _, c in ipairs(list) do pcall(function() c:Disconnect() end) end
	table.clear(list)
end

local function destroyClone(st)
	disconnectAll(st.cloneConns)
	if st.clone then pcall(function() st.clone:Destroy() end) end
	st.clone, st.cAmount = nil, nil
end

-- also removes copies left by older versions of the script
local function removeAllClones()
	for _, st in pairs(tracked) do destroyClone(st) end
	if right then
		for _, ch in ipairs(right:GetChildren()) do
			if ch:GetAttribute("PerHourClone") then pcall(function() ch:Destroy() end) end
		end
	end
end

-- registered before waiting for GUI so a re-run / close signal can stop an instance still waiting
local instance = {}
local destroyed, sigConn = false, nil

function instance.Destroy()
	if destroyed then return end
	destroyed = true
	if sigConn then pcall(function() sigConn:Disconnect() end) end
	if env[UMB_KEY] == instance then env[UMB_KEY] = nil end
	alive = false
	shown = false
	disconnectAll(conns)
	for _, st in pairs(tracked) do
		disconnectAll(st.conns)
		destroyClone(st)
	end
	table.clear(tracked)
	removeAllClones()
end

env[UMB_KEY] = instance
local sig = env.PetsSignal
if sig and sig.OnClose then
	sigConn = sig.OnClose(function() instance.Destroy() end)
end

local player = Players.LocalPlayer
right = player:WaitForChild("PlayerGui"):WaitForChild("Main"):WaitForChild("Right")
if not alive or env.__FarmStatsRun ~= RUN_ID then return end

local MULT = { K = 1e3, M = 1e6, B = 1e9, T = 1e12, QA = 1e15, QI = 1e18, SX = 1e21, SP = 1e24, OC = 1e27, NO = 1e30, DC = 1e33 }
local SHORT = { "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc" }

local function parse(text)
	text = tostring(text):gsub("<[^>]->", ""):gsub("[,%s]", "")
	local num, suf = text:match("^([%d%.]+)(%a*)")
	num = tonumber(num)
	if not num then return nil end
	if suf ~= "" then
		local m = MULT[suf:upper()]
		if m then num *= m end
	end
	return num
end

local function short(n)
	if n < 999.5 then return tostring(math.floor(n + 0.5)) end
	local i = 1
	while n >= 1000 and i < #SHORT do n /= 1000; i += 1 end
	local s = n >= 100 and string.format("%.0f", n) or n >= 10 and string.format("%.1f", n) or string.format("%.2f", n)
	if s:find("%.") then
		s = s:gsub("%.?0+$", "") -- strip zeros only after the dot ("1.50" -> "1.5", "150" stays)
	end
	return s .. SHORT[i]
end

-- ================== COUNTING (always runs) ==================
local function updateText(st)
	if not st.start then return end
	local now = os.clock()
	local cutoff = now - WINDOW
	-- samples[1] = value at the start of the window
	while #st.samples >= 2 and st.samples[2].t <= cutoff do
		table.remove(st.samples, 1)
	end
	if not st.cAmount then return end
	local elapsed = math.min(WINDOW, now - st.start)
	if elapsed < MIN_ELAPSED then
		st.cAmount.Text = "..."
		return
	end
	local diff = (st.last - st.samples[1].v) / elapsed * 3600
	local abs = math.abs(diff)
	local sign = ""
	if abs >= 0.5 then sign = diff > 0 and "+" or "-" end
	st.cAmount.Text = sign .. short(abs) .. SUFFIX
end

-- ================== GUI (depends on flag) ==================
local function stripSizing(clone)
	clone.AutomaticSize = Enum.AutomaticSize.None
	for _, ch in ipairs(clone:GetChildren()) do
		if ch:IsA("UISizeConstraint") or ch:IsA("UIAspectRatioConstraint")
			or ch:IsA("UIScale") or ch:IsA("UIFlexItem") then
			ch:Destroy()
		end
	end
end

local function fitClone(st)
	local clone, frame = st.clone, st.frame
	if not clone then return end
	local fs, rs = frame.AbsoluteSize, right.AbsoluteSize
	if fs.X > 0 and fs.Y > 0 and rs.X > 0 and rs.Y > 0 then
		clone.Size = UDim2.fromScale(fs.X * SCALE_W / rs.X, fs.Y * SCALE_H / rs.Y)
	else
		-- GUI not laid out yet: fall back to scaling the original Size
		local s = frame.Size
		clone.Size = UDim2.new(s.X.Scale * SCALE_W, s.X.Offset * SCALE_W, s.Y.Scale * SCALE_H, s.Y.Offset * SCALE_H)
	end
end

local function makeClone(st)
	if st.clone or not alive then return end
	local frame = st.frame
	if not frame.Parent then return end

	local clone = frame:Clone()
	for _, d in ipairs(clone:GetDescendants()) do
		if d:IsA("LuaSourceContainer") then d:Destroy() end
	end
	clone.Name = frame.Name .. " PerHour"
	clone:SetAttribute("PerHourClone", true)
	stripSizing(clone)
	clone.LayoutOrder = frame.LayoutOrder + 1
	clone.Visible = frame.Visible

	-- keep only the Amount label in the copy
	local cAmount = clone:FindFirstChild("Amount")
	if not cAmount then
		clone:Destroy()
		return
	end
	for _, d in ipairs(clone:GetDescendants()) do
		if d:IsA("TextLabel") or d:IsA("TextButton") or d:IsA("TextBox") then
			if d ~= cAmount then d:Destroy() end
		end
	end
	cAmount.Visible = true
	cAmount.Text = "0"

	st.clone, st.cAmount = clone, cAmount
	fitClone(st)
	clone.Parent = right

	table.insert(st.cloneConns, frame:GetPropertyChangedSignal("LayoutOrder"):Connect(function()
		clone.LayoutOrder = frame.LayoutOrder + 1
	end))
	table.insert(st.cloneConns, frame:GetPropertyChangedSignal("Visible"):Connect(function()
		clone.Visible = frame.Visible
	end))
	table.insert(st.cloneConns, frame:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		fitClone(st)
	end))

	updateText(st)
end

local function setup(frame)
	if tracked[frame] or IGNORE[frame.Name] or frame:GetAttribute("PerHourClone") then return end
	if not frame:IsA("GuiObject") then return end
	local amount = frame:FindFirstChild("Amount")
	if not (amount and amount:IsA("TextLabel")) then return end

	-- value source: first visible numeric label in the original (outside Icon), else Amount
	local icon = frame:FindFirstChild("Icon")
	local function readValue()
		for _, d in ipairs(frame:GetDescendants()) do
			if d:IsA("TextLabel") and d.Visible and d ~= amount
				and not (icon and d:IsDescendantOf(icon)) then
				local v = parse(d.Text)
				if v then return v end
			end
		end
		return parse(amount.Text)
	end

	local st = {
		frame = frame, last = nil, samples = {}, start = nil,
		conns = {}, cloneConns = {},
	}
	tracked[frame] = st

	st.poll = function()
		local v = readValue()
		if not v or v == st.last then return end
		local now = os.clock()
		st.start = st.start or now
		st.last = v
		table.insert(st.samples, { t = now, v = v })
		updateText(st)
	end
	st.poll()

	table.insert(st.conns, frame.AncestryChanged:Connect(function(_, parent)
		if parent then return end
		disconnectAll(st.conns)
		destroyClone(st)
		tracked[frame] = nil
	end))

	if shown then makeClone(st) end
end

for _, child in ipairs(right:GetChildren()) do setup(child) end
table.insert(conns, right.ChildAdded:Connect(function(child)
	task.wait(0.1) -- let the game create labels inside
	if alive then setup(child) end
end))
table.insert(conns, right:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
	for _, st in pairs(tracked) do fitClone(st) end
end))

task.spawn(function()
	local acc = 0
	while alive do
		acc += task.wait(0.2)
		if not alive then break end
		for _, st in pairs(tracked) do st.poll() end
		if acc >= 1 then
			acc = 0
			for _, st in pairs(tracked) do updateText(st) end
		end
	end
end)

-- ================== GUI TOGGLE ==================
removeAllClones()

task.spawn(function()
	while alive do
		local want = enabled()
		if want and not shown then
			shown = true
			for _, st in pairs(tracked) do makeClone(st) end
		elseif not want and shown then
			shown = false
			removeAllClones()
		end
		task.wait(0.2)
	end
end)
