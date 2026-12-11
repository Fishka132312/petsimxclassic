-- UnlockAllHoverboard: показывает ВСЕ ховерборды в окне Hoverboards как открытые, клик экипирует локально.цц
-- Повторный запуск: env.HoverboardUnload() выгружает прошлую копию.
-- Закрытие GUI: env.PetsSignal вызывает ту же выгрузку.
local env = (getgenv and getgenv()) or _G

if env.HoverboardUnload then
	pcall(env.HoverboardUnload)
	env.HoverboardUnload = nil
end

local dead = false
local myConns = {}
local disabledConns = {}
local hooked = {}
local addedNames = {}
local busy = false
local Library

local function fireStat(stat)
	busy = true
	pcall(function()
		Library.Signal.Fire("Stat Changed", stat)
	end)
	busy = false
end

local function UnlockAll()
	local save = Library.Save.Get()
	if not save or type(save.Hoverboards) ~= "table" then return end
	local changed = false
	for name in pairs(Library.Directory.Hoverboards) do
		if not table.find(save.Hoverboards, name) then
			table.insert(save.Hoverboards, name)
			addedNames[name] = true
			changed = true
		end
	end
	if changed then
		fireStat("Hoverboards")
	end
end

local sigConn
local function unload()
	dead = true
	if sigConn then pcall(function() sigConn:Disconnect() end) end
	for _, c in ipairs(myConns) do
		pcall(function() c:Disconnect() end)
	end
	table.clear(myConns)
	for _, c in ipairs(disabledConns) do
		pcall(function() c:Enable() end)
	end
	table.clear(disabledConns)
	table.clear(hooked)
	-- убираем добавленные локально борды
	if Library then
		pcall(function()
			local save = Library.Save.Get()
			for i = #save.Hoverboards, 1, -1 do
				if addedNames[save.Hoverboards[i]] then
					table.remove(save.Hoverboards, i)
				end
			end
			table.clear(addedNames)
			fireStat("Hoverboards")
		end)
	end
	if env.HoverboardUnload == unload then
		env.HoverboardUnload = nil
	end
end
env.HoverboardUnload = unload

local sig = env.PetsSignal
if sig and sig.OnClose then
	sigConn = sig.OnClose(unload)
end

Library = require(game.ReplicatedStorage:WaitForChild("Framework"):WaitForChild("Library"))
while not Library.Loaded do
	task.wait()
	if dead then return end
end
if dead then return end

local holder = Library.GUI.Hoverboards.Container.Holder

local function EquipLocal(name)
	if not Library.Directory.Hoverboards[name] then return end
	local save = Library.Save.Get()
	local ok = pcall(function()
		save.EquippedHoverboard = name
	end)
	if not ok then return end
	fireStat("EquippedHoverboard")
end

local function HookButton(btn)
	if dead or hooked[btn] or not btn:IsA("GuiButton") then return end
	if not Library.Directory.Hoverboards[btn.Name] then return end
	hooked[btn] = true

	for _, conn in ipairs(getconnections(btn.Activated)) do
		conn:Disable()
		disabledConns[#disabledConns + 1] = conn
	end

	myConns[#myConns + 1] = btn.Activated:Connect(function()
		EquipLocal(btn.Name)
	end)
end

-- новые кнопки (их создаст Update() после разблокировки)
myConns[#myConns + 1] = holder.ChildAdded:Connect(function(child)
	task.wait()
	HookButton(child)
end)

-- если сервер пришлёт свои данные и перезапишет список — добавляем борды снова
myConns[#myConns + 1] = Library.Signal.Fired("Stat Changed"):Connect(function(stat)
	if not busy and not dead and stat == "Hoverboards" then
		task.defer(UnlockAll)
	end
end)

for _, child in ipairs(holder:GetChildren()) do
	HookButton(child)
end

UnlockAll()
