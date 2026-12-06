-- LocalScript: Auto Enchant (своя GUI с инвентарём)
--
-- Открытие / закрытие:
--   _G.AutoEnchant.Open()    _G.AutoEnchant.Close()    _G.AutoEnchant.Toggle()
--   или переменной:  _G.AutoEnchantGui = true / false  (выключена изначально; крестик в окне её тоже сбрасывает)
--
-- Что делает окно:
--   * показывает твоих петов (карточки как в игре, при наведении - обычная инфа игры), выбираешь до 3 петов
--   * справа список энчантов (как в Enchant_Pets.lua), отмечаешь любые, какие хочешь
--   * Start Enchant: энчантит выбранных петов по кругу, пока у каждого не появится хотя бы один из выбранных энчантов
-- Remote ("Enchant Pets") ищется сам: у Network.Invoke берётся помощник _remoteFunction(name), который отдаёт
-- настоящий ремоут по имени и не проходит античит-проверку. Запасной поиск - по строкам в GC.
-- Повторный запуск скрипта полностью заменяет прошлую копию.

local env = (getgenv and getgenv()) or _G
local KEY = "__AutoEnchant"

-- ===== НАСТРОЙКИ =====
local MAX_PETS       = 3      -- сколько петов можно выбрать (в игре максимум 3)
local ROLL_DELAY     = 2.5    -- пауза после каждого энчанта (сек), как в игре
local MAX_FAILS      = 3      -- сколько неудач подряд до остановки
local DISPLAY_ORDER  = 1000   -- поверх остального интерфейса
local SKIP_RARITIES  = { Secret = true, Mythical = true, Event = true, Exclusive = true }  -- как в игре: этих энчантить нельзя
-- ======================

if env[KEY] and env[KEY].Destroy then
	pcall(env[KEY].Destroy)
end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer
local PlayerGui = player:WaitForChild("PlayerGui")

local Library = require(RS:WaitForChild("Framework"):WaitForChild("Library"))
while not Library.Loaded do RunService.Heartbeat:Wait() end

_G.AutoEnchantGui = false

local S = {
	alive = true,
	open = false,
	enchanting = false,
	selected = {},     -- массив uid
	wanted = {},       -- массив названий выбранных энчантов
	remote = nil,
	gui = nil,
	cells = {},
	chips = {},
	raised = {},
	conns = {},
}

--------------------------------------------------------------------------------
-- ПОИСК REMOTE
--------------------------------------------------------------------------------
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

local function findHelper(carrier, wantName)
	if type(carrier) ~= "function" or not debug.getupvalues then return nil end
	local okU, ups = pcall(debug.getupvalues, carrier)
	if not okU or type(ups) ~= "table" then return nil end
	for _, f in pairs(ups) do
		if type(f) == "function" and dbgName(f) == wantName then return f end
	end
	return nil
end

-- вызов помощника с таймаутом: неизвестное имя может не вернуть nil, а зависнуть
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

-- запасной поиск: функция игры, которая ставит Variables.UsingMachine, а в константах у неё есть имя со словом "enchant"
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
		warn("[AutoEnchant] помощник _remoteFunction не найден (нужны debug.getupvalues и debug.info)")
		return nil
	end
	local found = safeResolve(helper, "Enchant Pets")
	local how = "Enchant Pets"
	if not (found and found:IsA("RemoteFunction")) then
		found, how = scanEnchant(helper)
	end
	if found then
		S.remote = found
		print("[AutoEnchant] remote найден: " .. tostring(how))
		return found
	end
	warn("[AutoEnchant] remote не найден")
	return nil
end

--------------------------------------------------------------------------------
-- ДАННЫЕ
--------------------------------------------------------------------------------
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
	return table.find(S.wanted, title) ~= nil
end

-- есть ли у пета хотя бы один из выбранных энчантов (как HasAutoEnchant в игре)
local function hasWanted(pet)
	for _, title in ipairs(powerTitles(pet)) do
		if isWanted(title) then return true end
	end
	return false
end

-- список энчантов, как GetEnchants в Enchant_Pets.lua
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

local function rollCost()
	local ok, total = pcall(function()
		local sum = 0
		for _, uid in ipairs(S.selected) do
			local pet = Library.PetCmds.Get(uid)
			if pet then
				sum += Library.RebornBalance.MachineCost(Library.Shared.EnchantCost, Library.Shared.EnchantHardcoreCost, pet.hc)
			end
		end
		local save = Library.Save.Get()
		local m = save and save.Mastery and save.Mastery.Enchanting
		if m and Library.Shared.MasteryXPToLevel(m) >= 99 then
			sum = math.round(sum * 0.75)
		end
		return sum
	end)
	if ok and type(total) == "number" then
		local okC, txt = pcall(Library.Functions.Commas, total)
		return okC and txt or tostring(total)
	end
	return "?"
end

--------------------------------------------------------------------------------
-- GUI
--------------------------------------------------------------------------------
local function new(class, props, parent)
	local inst = Instance.new(class)
	for k, v in pairs(props or {}) do inst[k] = v end
	inst.Parent = parent
	return inst
end

local COL = {
	bg = Color3.fromRGB(28, 34, 48), panel = Color3.fromRGB(38, 46, 64), text = Color3.fromRGB(235, 240, 250),
	dim = Color3.fromRGB(150, 165, 190), accent = Color3.fromRGB(59, 177, 252), green = Color3.fromRGB(69, 239, 69),
	cell = Color3.fromRGB(59, 177, 252), red = Color3.fromRGB(238, 82, 82), chipOff = Color3.fromRGB(60, 70, 94),
}

local ui = {}      -- ссылки на элементы
local confirmUntil = 0

local function setStatus(text, color)
	if ui.status then
		ui.status.Text = text
		ui.status.TextColor3 = color or COL.dim
	end
end

local function refreshSelected()
	if not ui.selLabel then return end
	local lines = {}
	for _, uid in ipairs(S.selected) do
		local pet = Library.PetCmds.Get(uid)
		if pet then
			local pw = powerTitles(pet)
			lines[#lines + 1] = petName(pet) .. (#pw > 0 and (" [" .. table.concat(pw, ", ") .. "]") or " [no enchants]")
		end
	end
	ui.selTitle.Text = string.format("Selected pets (%d/%d)", #S.selected, MAX_PETS)
	ui.selLabel.Text = #lines > 0 and table.concat(lines, "\n") or "Tap pets on the left to select"
	ui.cost.Text = "Cost per roll: " .. rollCost()

	for uid, cell in pairs(S.cells) do
		local on = table.find(S.selected, uid) ~= nil
		local eq = cell:FindFirstChild("Equipped")
		if eq and eq:IsA("GuiObject") then eq.Visible = on end
		cell.BackgroundColor3 = on and COL.green or COL.cell
	end
end

local function refreshChips()
	for title, chip in pairs(S.chips) do
		local on = isWanted(title)
		chip.BackgroundColor3 = on and COL.accent or COL.chipOff
		chip.TextColor3 = on and Color3.new(1, 1, 1) or COL.dim
	end
	ui.wantLabel.Text = #S.wanted > 0 and ("Looking for: " .. table.concat(S.wanted, ", ")) or "Pick at least one enchant"
end

local function toggleSelect(uid)
	if S.enchanting then return end
	local idx = table.find(S.selected, uid)
	if idx then
		table.remove(S.selected, idx)
	else
		if #S.selected >= MAX_PETS then
			setStatus("Max " .. MAX_PETS .. " pets", COL.red)
			return
		end
		local booth = false
		pcall(function() booth = Library.Signal.Invoke("Is Trading Booth Pet", uid) end)
		if booth then
			setStatus("This pet is in your trading booth", COL.red)
			return
		end
		table.insert(S.selected, uid)
	end
	confirmUntil = 0
	refreshSelected()
end

local function toggleWanted(title)
	if S.enchanting then return end
	local idx = table.find(S.wanted, title)
	if idx then table.remove(S.wanted, idx) else table.insert(S.wanted, title) end
	confirmUntil = 0
	refreshChips()
end

-- игровая подсказка рисуется отдельным GUI: поднимаем его над нашим окном
local function raiseOverlays()
	for _, g in ipairs(PlayerGui:GetChildren()) do
		if g:IsA("ScreenGui") and g ~= S.gui and g.DisplayOrder >= 0 and g.Name:lower():find("overlay", 1, true) then
			if S.raised[g] == nil then S.raised[g] = g.DisplayOrder end
			g.DisplayOrder = DISPLAY_ORDER + 1
		end
	end
end

local function restoreOverlays()
	for g, order in pairs(S.raised) do
		pcall(function() g.DisplayOrder = order end)
	end
	S.raised = {}
end

local function populatePets()
	for _, c in pairs(S.cells) do pcall(function() c:Destroy() end) end
	S.cells = {}

	local save = Library.Save.Get()
	if not save then return end
	local template = Library.Assets.UI.Inventory.Pet
	local sorted = Library.Shared.SortPets(save, table.clone(save.Pets))
	local count = 0
	for i, pet in ipairs(sorted) do
		local dir = Library.Directory.Pets[pet.id]
		if dir and not (dir.isPremium or dir.isGift or SKIP_RARITIES[dir.rarity]) then
			local uid = pet.uid
			local cell = template:Clone()
			Library.PetUI.Create(cell, uid)       -- фон, иконка и обычная подсказка игры при наведении
			cell.LayoutOrder = i
			cell.Parent = ui.holder
			cell.Activated:Connect(function() toggleSelect(uid) end)
			cell.MouseEnter:Connect(raiseOverlays)
			pcall(function() Library.GUIFX.ButtonFX(cell) end)
			S.cells[uid] = cell
			count += 1
		end
	end
	ui.empty.Visible = count == 0
end

local function stopEnchant(msg, color)
	S.enchanting = false
	if ui.start then ui.start.Text = "Start Enchant" ui.start.BackgroundColor3 = COL.accent end
	if msg then setStatus(msg, color) end
	refreshSelected()
end

local function enchantLoop()
	S.enchanting = true
	ui.start.Text = "Stop"
	ui.start.BackgroundColor3 = COL.red

	local fails, rolls = 0, 0
	while S.alive and S.enchanting and S.open do
		-- петы, у которых ещё нет нужного энчанта
		local todo = {}
		for _, uid in ipairs(S.selected) do
			local pet = Library.PetCmds.Get(uid)
			if pet and not hasWanted(pet) then todo[#todo + 1] = uid end
		end
		if #todo == 0 then
			stopEnchant("Done: every selected pet has a chosen enchant (rolls: " .. rolls .. ")", COL.green)
			return
		end

		local remote = getRemote()
		local ok, res, msg
		Library.Variables.UsingMachine = true
		if remote then
			ok, res, msg = pcall(function() return remote:InvokeServer(todo, true, table.clone(S.wanted)) end)
		else
			-- последний вариант: прямой вызов игры (может блокироваться античитом)
			ok, res, msg = pcall(Library.Network.Invoke, "Enchant Pets", todo, true, table.clone(S.wanted))
		end
		Library.Variables.UsingMachine = false

		if ok and res then
			rolls += 1
			fails = 0
			refreshSelected()
			setStatus(string.format("Enchanting... rolls: %d | pets left: %d", rolls, #todo), COL.accent)
			task.wait(ROLL_DELAY)
		else
			fails += 1
			setStatus("Failed: " .. tostring(msg or (ok and "server refused" or res)), COL.red)
			if not remote and fails >= 1 then
				stopEnchant("Enchant remote not found. Send me the remote name / index", COL.red)
				return
			end
			if fails >= MAX_FAILS then
				stopEnchant("Stopped: " .. tostring(msg or "server refused"), COL.red)
				return
			end
			task.wait(2)
		end
	end
	if S.enchanting then stopEnchant("Stopped") end
end

local function onStart()
	if S.enchanting then
		stopEnchant("Stopped", COL.dim)
		return
	end
	if #S.selected == 0 then setStatus("Select at least one pet", COL.red) return end
	if #S.wanted == 0 then setStatus("Pick at least one enchant", COL.red) return end

	-- у кого-то уже есть энчанты: они будут заменены (в игре тоже спрашивает подтверждение)
	local replaces = false
	for _, uid in ipairs(S.selected) do
		local pet = Library.PetCmds.Get(uid)
		if pet and pet.powers and #pet.powers > 0 and not hasWanted(pet) then replaces = true end
	end
	if replaces and os.clock() > confirmUntil then
		confirmUntil = os.clock() + 6
		ui.start.Text = "Confirm: enchants will be replaced"
		setStatus("Tap again within 6 seconds to confirm", COL.red)
		task.delay(6, function()
			if ui.start and not S.enchanting and os.clock() >= confirmUntil then
				ui.start.Text = "Start Enchant"
			end
		end)
		return
	end
	confirmUntil = 0
	task.spawn(enchantLoop)
end

local function buildGui()
	local gui = new("ScreenGui", {
		Name = "AutoEnchantGui", ResetOnSpawn = false, IgnoreGuiInset = true,
		DisplayOrder = DISPLAY_ORDER, ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	}, PlayerGui)
	S.gui = gui

	local main = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.66, 0.88),
		BackgroundColor3 = COL.bg, BorderSizePixel = 0,
	}, gui)
	new("UICorner", { CornerRadius = UDim.new(0, 14) }, main)
	new("UIStroke", { Color = COL.accent, Thickness = 2 }, main)
	new("UISizeConstraint", { MinSize = Vector2.new(520, 340), MaxSize = Vector2.new(900, 620) }, main)

	new("TextLabel", {
		Text = "Auto Enchant", Font = Enum.Font.GothamBold, TextSize = 22, TextColor3 = COL.text,
		BackgroundTransparency = 1, Position = UDim2.fromOffset(16, 8), Size = UDim2.new(1, -80, 0, 32),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, main)

	local close = new("TextButton", {
		Text = "X", Font = Enum.Font.GothamBold, TextSize = 18, TextColor3 = Color3.new(1, 1, 1),
		BackgroundColor3 = COL.red, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -12, 0, 10),
		Size = UDim2.fromOffset(34, 30), AutoButtonColor = true,
	}, main)
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, close)
	close.Activated:Connect(function() _G.AutoEnchantGui = false end)

	-- левая часть: петы
	local left = new("Frame", {
		Position = UDim2.fromOffset(12, 48), Size = UDim2.new(1, -262, 1, -60),
		BackgroundColor3 = COL.panel, BorderSizePixel = 0,
	}, main)
	new("UICorner", { CornerRadius = UDim.new(0, 10) }, left)

	local holder = new("ScrollingFrame", {
		Size = UDim2.new(1, -8, 1, -8), Position = UDim2.fromOffset(4, 4), BackgroundTransparency = 1,
		BorderSizePixel = 0, ScrollBarThickness = 6, CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
	}, left)
	new("UIGridLayout", {
		CellSize = UDim2.fromOffset(74, 74), CellPadding = UDim2.fromOffset(6, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, holder)
	new("UIPadding", { PaddingTop = UDim.new(0, 6), PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6) }, holder)
	ui.holder = holder
	ui.empty = new("TextLabel", {
		Text = "No pets available for enchanting", Font = Enum.Font.Gotham, TextSize = 16, TextColor3 = COL.dim,
		BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Visible = false,
	}, left)

	-- правая часть: выбор и энчанты
	local right = new("Frame", {
		AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -12, 0, 48), Size = UDim2.new(0, 238, 1, -60),
		BackgroundColor3 = COL.panel, BorderSizePixel = 0,
	}, main)
	new("UICorner", { CornerRadius = UDim.new(0, 10) }, right)

	ui.selTitle = new("TextLabel", {
		Text = "Selected pets", Font = Enum.Font.GothamBold, TextSize = 15, TextColor3 = COL.text,
		BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 6), Size = UDim2.new(1, -20, 0, 20),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, right)
	ui.selLabel = new("TextLabel", {
		Text = "", Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = COL.dim, TextWrapped = true,
		BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 26), Size = UDim2.new(1, -20, 0, 40),
		TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
	}, right)

	new("TextLabel", {
		Text = "Enchants (tap to pick)", Font = Enum.Font.GothamBold, TextSize = 15, TextColor3 = COL.text,
		BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 68), Size = UDim2.new(1, -20, 0, 20),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, right)

	local chipHolder = new("ScrollingFrame", {
		Position = UDim2.fromOffset(6, 90), Size = UDim2.new(1, -12, 1, -220), BackgroundTransparency = 1,
		BorderSizePixel = 0, ScrollBarThickness = 5, CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
	}, right)
	new("UIGridLayout", {
		CellSize = UDim2.new(0.5, -4, 0, 28), CellPadding = UDim2.fromOffset(4, 4), SortOrder = Enum.SortOrder.LayoutOrder,
	}, chipHolder)
	ui.chipHolder = chipHolder

	ui.wantLabel = new("TextLabel", {
		Text = "", Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = COL.dim, TextWrapped = true,
		BackgroundTransparency = 1, AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 10, 1, -98), Size = UDim2.new(1, -20, 0, 28),
		TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
	}, right)
	ui.cost = new("TextLabel", {
		Text = "", Font = Enum.Font.GothamBold, TextSize = 13, TextColor3 = COL.text,
		BackgroundTransparency = 1, AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 10, 1, -80), Size = UDim2.new(1, -20, 0, 16),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, right)
	ui.status = new("TextLabel", {
		Text = "Ready", Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = COL.dim, TextWrapped = true,
		BackgroundTransparency = 1, AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 10, 1, -48), Size = UDim2.new(1, -20, 0, 30),
		TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
	}, right)

	ui.start = new("TextButton", {
		Text = "Start Enchant", Font = Enum.Font.GothamBold, TextSize = 15, TextColor3 = Color3.new(1, 1, 1),
		BackgroundColor3 = COL.accent, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -8),
		Size = UDim2.new(1, -20, 0, 36), TextWrapped = true,
	}, right)
	new("UICorner", { CornerRadius = UDim.new(0, 10) }, ui.start)
	ui.start.Activated:Connect(onStart)

	-- чипы энчантов
	for i, title in ipairs(buildEnchantList()) do
		local chip = new("TextButton", {
			Text = title, Font = Enum.Font.GothamMedium, TextSize = 12, TextColor3 = COL.dim,
			BackgroundColor3 = COL.chipOff, LayoutOrder = i, TextScaled = true,
		}, chipHolder)
		new("UICorner", { CornerRadius = UDim.new(0, 8) }, chip)
		new("UITextSizeConstraint", { MaxTextSize = 13, MinTextSize = 8 }, chip)
		chip.Activated:Connect(function() toggleWanted(title) end)
		S.chips[title] = chip
	end
end

local function openGui()
	if S.open or not S.alive then return end
	S.open = true
	S.selected, S.cells = {}, {}
	buildGui()
	populatePets()
	refreshSelected()
	refreshChips()
	raiseOverlays()
	getRemote() -- заранее ищем remote, чтобы Start сработал сразу
	if S.remote then
		setStatus("Ready (remote found)", COL.dim)
	end
end

local function closeGui()
	if not S.open then return end
	S.open = false
	S.enchanting = false
	pcall(function() Library.InfoOverlay.Remove() end)
	restoreOverlays()
	if S.gui then pcall(function() S.gui:Destroy() end) end
	S.gui, S.cells, S.chips, ui = nil, {}, {}, {}
end

--------------------------------------------------------------------------------
-- ПУБЛИЧНЫЙ API + СЛЕЖЕНИЕ ЗА ПЕРЕМЕННОЙ
--------------------------------------------------------------------------------
local api = {}
function api.Open() _G.AutoEnchantGui = true end
function api.Close() _G.AutoEnchantGui = false end
function api.Toggle() _G.AutoEnchantGui = not _G.AutoEnchantGui end
function api.IsOpen() return S.open end
function api.Destroy()
	S.alive = false
	closeGui()
	for _, c in ipairs(S.conns) do pcall(function() c:Disconnect() end) end
	if _G.AutoEnchant == api then _G.AutoEnchant = nil end
end
_G.AutoEnchant = api
env[KEY] = api

task.spawn(function()
	while S.alive do
		local want = _G.AutoEnchantGui and true or false
		if want and not S.open then
			local ok, err = pcall(openGui)
			if not ok then
				warn("[AutoEnchant] ошибка при открытии: " .. tostring(err))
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
