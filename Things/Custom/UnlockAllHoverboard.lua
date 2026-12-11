-- UnlockAllHoverboard (debug): те же функции + вывод трейсбека при любой ошибке.
local env = (getgenv and getgenv()) or _G

if env.HoverboardUnload then
	pcall(env.HoverboardUnload)
	env.HoverboardUnload = nil
end

local dead = false
local myConns = {}
local disabledConns = {}
local hooked = {}
local busy = false
local Library
local originalList
local fakeList

local function guard(name, f)
	return function(...)
		local args = table.pack(...)
		local ok, err = xpcall(function()
			return f(table.unpack(args, 1, args.n))
		end, function(e)
			return tostring(e) .. "\n" .. debug.traceback()
		end)
		if not ok then
			warn("[UH] ошибка в " .. name .. ": " .. err)
		end
	end
end

local function fireStat(stat)
	busy = true
	pcall(setthreadidentity, 8)
	local ok, err = xpcall(Library.Signal.Fire, function(e)
		return tostring(e) .. "\n" .. debug.traceback()
	end, "Stat Changed", stat)
	if not ok then
		warn("[UH] Fire(" .. stat .. ") ошибка: " .. tostring(err))
	end
	busy = false
end

local function setList(save, list)
	local ok = pcall(function()
		save.Hoverboards = list
	end)
	if not ok then
		pcall(setreadonly, save, false)
		ok = pcall(function()
			save.Hoverboards = list
		end)
	end
	return ok
end

local function UnlockAll()
	local save = Library.Save.Get()
	if not save then return end
	local cur = save.Hoverboards
	if type(cur) ~= "table" or cur == fakeList then return end

	local missing = false
	for name in pairs(Library.Directory.Hoverboards) do
		if not table.find(cur, name) then
			missing = true
			break
		end
	end
	if not missing then return end

	local new = {}
	for _, v in ipairs(cur) do
		new[#new + 1] = v
	end
	for name in pairs(Library.Directory.Hoverboards) do
		if not table.find(new, name) then
			new[#new + 1] = name
		end
	end

	if setList(save, new) then
		originalList = cur
		fakeList = new
		print("[UH] список бордов заменён, всего:", #new)
		fireStat("Hoverboards")
	else
		warn("[UH] не удалось записать save.Hoverboards")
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
	if Library and originalList then
		pcall(function()
			local save = Library.Save.Get()
			if save.Hoverboards == fakeList then
				setList(save, originalList)
				fireStat("Hoverboards")
			end
		end)
	end
	originalList, fakeList = nil, nil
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

	myConns[#myConns + 1] = btn.Activated:Connect(guard("клик по борду", function()
		EquipLocal(btn.Name)
	end))
end

myConns[#myConns + 1] = holder.ChildAdded:Connect(guard("ChildAdded", function(child)
	task.wait()
	HookButton(child)
end))

myConns[#myConns + 1] = Library.Signal.Fired("Stat Changed"):Connect(guard("Stat Changed", function(stat)
	if not busy and not dead and stat == "Hoverboards" then
		task.defer(guard("UnlockAll (defer)", UnlockAll))
	end
end))

local ok, err = xpcall(function()
	for _, child in ipairs(holder:GetChildren()) do
		HookButton(child)
	end
	UnlockAll()
end, function(e)
	return tostring(e) .. "\n" .. debug.traceback()
end)
if not ok then
	warn("[UH] ошибка при старте: " .. err)
end
