-- UnlockAllHoverboard: показывает все ховерборды в окне Hoverboards без замков, клик экипирует локально (серверу ничего не шлётся).
-- Повторный запуск гасит прошлую копию (RUN_ID). Закрытие GUI: env.PetsSignal вызывает Destroy (кнопки удаляются, оригинальные клики и замки возвращаются).
local env = (getgenv and getgenv()) or _G
if env.__HoverboardUnlock and env.__HoverboardUnlock.Destroy then
	pcall(env.__HoverboardUnlock.Destroy)
end
local RUN_ID = (env.__HoverboardUnlockRun or 0) + 1
env.__HoverboardUnlockRun = RUN_ID

local Library = require(game.ReplicatedStorage:WaitForChild("Framework"):WaitForChild("Library"))
while not Library.Loaded do task.wait() end
if env.__HoverboardUnlockRun ~= RUN_ID then return end

local holder = Library.GUI.Hoverboards.Container.Holder
local template = Library.Assets.UI.Hoverboards.Hoverboard

local state = { active = true }
local conns, disabled, created, hooked = {}, {}, {}, {}
local originalEquipped = Library.Save.Get().EquippedHoverboard

local function fire(stat)
	pcall(setthreadidentity, 8)
	pcall(Library.Signal.Fire, "Stat Changed", stat)
end

local function equip(name)
	if not state.active then return end
	local save = Library.Save.Get()
	if pcall(function() save.EquippedHoverboard = name end) then
		fire("EquippedHoverboard")
	end
end

local function style(btn)
	local equipped = Library.Save.Get().EquippedHoverboard == btn.Name
	pcall(function()
		btn.Locked.Visible = false
		btn.Icon.ImageColor3 = Color3.new(1, 1, 1)
		btn.Background.BackgroundColor3 = equipped and Color3.fromRGB(64, 252, 59) or Color3.fromRGB(59, 177, 252)
		btn.Equipped.Visible = equipped
		btn.LayoutOrder = 1
	end)
end

local function hook(btn)
	if hooked[btn] then return end
	hooked[btn] = true
	if not created[btn] then
		for _, c in ipairs(getconnections(btn.Activated)) do
			c:Disable()
			disabled[#disabled + 1] = c
		end
	end
	conns[#conns + 1] = btn.Activated:Connect(function() equip(btn.Name) end)
end

local function build(name, d)
	local ok, res = pcall(function()
		local b = template:Clone()
		b.Icon.Image = d.thumbnail
		b.Name = name
		for i = 1, 3 do
			local s = b.Speed:FindFirstChild(tostring(i))
			if s then s.Visible = d.speed >= i end
		end
		b.Parent = holder
		return b
	end)
	if not ok then
		warn("[UH] кнопка " .. name .. ": " .. tostring(res))
		return nil
	end
	created[res] = true
	return res
end

local function refresh()
	if not state.active then return end
	for name, d in pairs(Library.Directory.Hoverboards) do
		local btn = holder:FindFirstChild(name) or build(name, d)
		if btn then
			hook(btn)
			style(btn)
		end
	end
end

local api = {}
local sigConn

function api.Destroy()
	if not state.active then return end
	state.active = false
	if sigConn then pcall(function() sigConn:Disconnect() end) end
	for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
	for _, c in ipairs(disabled) do pcall(function() c:Enable() end) end
	for btn in pairs(created) do pcall(function() btn:Destroy() end) end
	table.clear(conns)
	table.clear(disabled)
	table.clear(created)
	table.clear(hooked)
	pcall(function() Library.Save.Get().EquippedHoverboard = originalEquipped end)
	fire("EquippedHoverboard")
	fire("Hoverboards")
	if env.__HoverboardUnlock == api then env.__HoverboardUnlock = nil end
end

env.__HoverboardUnlock = api

local sig = env.PetsSignal
if sig and sig.OnClose then
	sigConn = sig.OnClose(function() api.Destroy() end)
end

conns[#conns + 1] = Library.Signal.Fired("Stat Changed"):Connect(function(stat)
	if stat == "Hoverboards" or stat == "EquippedHoverboard" then
		task.defer(refresh)
		task.delay(0.1, refresh)
	end
end)

refresh()
