-- LocalScript: Auto Enchant v3 (GUI = настоящий инвентарь игры)ку
--
-- При открытии открывается ОБЫЧНЫЙ инвентарь: те же ячейки петов, тот же поиск, та же сортировка.
-- Клик по пету - выбрать / снять выбор (зелёная подсветка). Справа от инвентаря панель с энчантами и кнопкой Start.
-- Закрывается обычным крестиком инвентаря.
--
-- Открытие / закрытие окна:
--   _G.AutoEnchant.Open()  _G.AutoEnchant.Close()  _G.AutoEnchant.Toggle()
--   или переменной: _G.AutoEnchantGui = true / false (выключена изначально; крестик в окне её сбрасывает)
--
-- Как работает:
--   * в окне отмечаешь любое количество петов (от 1 до всех в инвентаре) и любые нужные энчанты
--   * Start Enchant берёт случайные 3 пета из отмеченных и энчантит их; как только пет получил один из выбранных
--     энчантов, он убирается, а на его место берётся следующий случайный из отмеченных
--   * пока идёт энчант, кнопка превращается в Stop; окно можно закрыть, энчант продолжится. Заканчивается только по Stop
--     (или когда все отмеченные петы получили нужный энчант)
--   * отмеченные петы и энчанты запоминаются: при повторном открытии окна всё остаётся выделенным
-- Remote ("Enchant Pets") ищется сам: у Network.Invoke берётся помощник _remoteFunction(name), который отдаёт
-- настоящий ремоут по имени и не проходит античит-проверку. Запасной поиск - по строкам в GC.
-- Повторный запуск скрипта заменяет прошлую копию (выбор петов и энчантов сохраняется).

local env = (getgenv and getgenv()) or _G
local KEY, DATA_KEY = "__AutoEnchant", "__AutoEnchantData"

-- ===== НАСТРОЙКИ =====
local MAX_AT_ONCE   = 3      -- сколько петов энчантится одновременно (в игре максимум 3)
local ROLL_DELAY    = 2.5    -- пауза после каждого энчанта (сек), как в игре
local MAX_FAILS     = 3      -- сколько неудач подряд до остановки
local PANEL_WIDTH   = 262    -- ширина панели с энчантами (справа от инвентаря)
local CHUNK         = 72     -- сколько ячеек петов добавлять за раз при прокрутке
local SKIP_RARITIES = { Secret = true, Mythical = true, Event = true, Exclusive = true } -- как в игре: этих энчантить нельзя
-- ======================

if env[KEY] and env[KEY].Destroy then
	pcall(env[KEY].Destroy)
end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local player = Players.LocalPlayer
local PlayerGui = player:WaitForChild("PlayerGui")

local Library = require(RS:WaitForChild("Framework"):WaitForChild("Library"))
while not Library.Loaded do RunService.Heartbeat:Wait() end

_G.AutoEnchantGui = false

-- выбор петов и энчантов живёт отдельно от окна (и переживает повторный запуск скрипта)
local data = env[DATA_KEY]
if type(data) ~= "table" then
	data = { pool = {}, wanted = {} }
	env[DATA_KEY] = data
end
data.pool = data.pool or {}
data.wanted = data.wanted or {}

local S = {
	alive = true,
	open = false,
	enchanting = false,
	active = {},        -- uid, которые энчантятся прямо сейчас
	done = {},          -- uid, получившие нужный энчант за этот запуск
	finished = 0,
	total = 0,
	remote = nil,
	status = "Ready",
	statusColor = nil,
	gui = nil,
	cells = {},
	chips = {},
	raised = {},
	scroll = nil,       -- наш список петов внутри инвентаря
	sections = nil,
	conns = {},
	visible = {},       -- uid петов, которые сейчас показаны (с учётом поиска)
	qtoken = 0,
	ptoken = 0,
	order = 1,
	emptyLbl = nil,
}

--------------------------------------------------------------------------------
-- СТИЛЬ (как в Teams.lua)
--------------------------------------------------------------------------------
local THEME = {
	Panel = Color3.fromRGB(255, 255, 255),
	Card = Color3.fromRGB(207, 232, 255),
	Stroke = Color3.fromRGB(19, 48, 57),
	Accent = Color3.fromRGB(59, 177, 252),
	Soft = Color3.fromRGB(84, 122, 150),
	Red = Color3.fromRGB(238, 82, 82),
	Green = Color3.fromRGB(69, 239, 69),
	Orange = Color3.fromRGB(255, 170, 40),
	Gray = Color3.fromRGB(110, 128, 146),
	White = Color3.new(1, 1, 1),
}

local function tween(obj, t, props)
	local tw = TweenService:Create(obj, TweenInfo.new(t, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props)
	tw:Play()
	return tw
end

local function new(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do o[k] = v end
	if o:IsA("GuiObject") and props.ZIndex == nil and parent and parent:IsA("GuiObject") then
		o.ZIndex = parent.ZIndex + 1
	end
	o.Parent = parent
	return o
end

-- текст как в игре: Fredoka, белый с тёмной обводкой, сам подгоняет размер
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

-- шаблон настоящей кнопки из инвентаря игры (Equip Best / Unequip All)
local btnTemplate = nil
local function getTemplate()
	if btnTemplate == nil then
		btnTemplate = false
		local invGui = PlayerGui:FindFirstChild("Inventory")
		if invGui then
			for _, name in ipairs({ "EquipBest", "UnequipAll" }) do
				local o = invGui:FindFirstChild(name, true)
				if o and o:IsA("GuiButton") and o.BackgroundTransparency < 0.5 then
					btnTemplate = o
					break
				end
			end
		end
	end
	return btnTemplate
end

local function cloneStyled(parent, p)
	local tpl = getTemplate()
	if not tpl then return nil end
	local ok, c = pcall(function()
		local c = tpl:Clone()
		for _, d in ipairs(c:GetChildren()) do
			if not (d:IsA("UICorner") or d:IsA("UIStroke") or d:IsA("UIGradient")) then d:Destroy() end
		end
		local cr = c:FindFirstChildOfClass("UICorner")
		if cr then cr.CornerRadius = UDim.new(0, p.Radius or 8) end
		local sk = c:FindFirstChildOfClass("UIStroke")
		if sk then sk.Thickness = p.Stroke or 3 sk.ApplyStrokeMode = Enum.ApplyStrokeMode.Border end
		c.Name = p.Name or "Button"
		c.Visible = true
		c.AutoButtonColor = false
		c.BorderSizePixel = 0
		c.BackgroundTransparency = 0
		c.BackgroundColor3 = p.Color
		c.Size = p.Size
		c.Position = p.Position or UDim2.new()
		c.AnchorPoint = p.AnchorPoint or Vector2.new()
		c.Rotation = 0
		if c:IsA("TextButton") then c.Text = "" end
		if not c:FindFirstChildOfClass("UICorner") then new("UICorner", { CornerRadius = UDim.new(0, p.Radius or 8) }, c) end
		if not c:FindFirstChildOfClass("UIStroke") then
			new("UIStroke", { Color = THEME.Stroke, Thickness = p.Stroke or 3, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, c)
		end
		local g = c:FindFirstChildOfClass("UIGradient")
		if g then
			local ge = p.Grad or 185
			g.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(ge, ge, ge))
			g.Rotation = 90
		end
		c.ZIndex = parent.ZIndex + 1
		c.Parent = parent
		return c
	end)
	if ok and c then return c end
	return nil
end

-- кнопка с наведением/нажатием (anchor всегда по центру, поэтому не "уезжает" при увеличении)
local function makeButton(parent, p)
	local btn = cloneStyled(parent, p)
	if not btn then
		btn = new("TextButton", {
			Name = p.Name or "Button", Text = "", AutoButtonColor = false, BorderSizePixel = 0,
			BackgroundColor3 = p.Color, Size = p.Size, Position = p.Position or UDim2.new(),
			AnchorPoint = p.AnchorPoint or Vector2.new(),
		}, parent)
		new("UICorner", { CornerRadius = UDim.new(0, p.Radius or 8) }, btn)
		new("UIStroke", { Color = THEME.Stroke, Thickness = p.Stroke or 3, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, btn)
		local ge = p.Grad or 185
		new("UIGradient", { Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(ge, ge, ge)), Rotation = 90 }, btn)
	end
	local scale = new("UIScale", { Scale = 1 }, btn)
	local lbl = label(btn, {
		Name = "Label", Text = p.Text or "", AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(1, -8, 1, -6),
		MaxTextSize = p.TextSize or 18, StrokeThickness = p.TextStroke,
	})
	local hovered = false
	btn.MouseEnter:Connect(function() hovered = true tween(scale, 0.12, { Scale = 1.04 }) end)
	btn.MouseLeave:Connect(function() hovered = false tween(scale, 0.12, { Scale = 1 }) end)
	btn.MouseButton1Down:Connect(function() tween(scale, 0.08, { Scale = 0.95 }) end)
	btn.MouseButton1Up:Connect(function() tween(scale, 0.12, { Scale = hovered and 1.04 or 1 }) end)
	return btn, lbl
end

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
	return table.find(data.wanted, title) ~= nil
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

local function inBooth(uid)
	local ok, res = pcall(Library.Signal.Invoke, "Is Trading Booth Pet", uid)
	return ok and res
end

-- пул: только петы, которые ещё есть в инвентаре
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

--------------------------------------------------------------------------------
-- GUI
--------------------------------------------------------------------------------
local ui = {}
local confirmUntil = 0
local refreshCells   -- подсветка ячеек (определена ниже)
local rebuildPets    -- пересборка списка петов (определена ниже)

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
		ui.selTitle.Text = string.format("Selected pets: %d", #pool)
	end

	local lines = {}
	if S.enchanting and #S.active > 0 then
		for _, uid in ipairs(S.active) do
			local pet = Library.PetCmds.Get(uid)
			if pet then lines[#lines + 1] = petName(pet) end
		end
		ui.selInfo.Text = "Now: " .. table.concat(lines, ", ")
	else
		ui.selInfo.Text = #pool > 0 and ("Random " .. math.min(MAX_AT_ONCE, #pool) .. " at a time") or "Tap pets on the left"
	end

	local sample = {}
	if S.enchanting and #S.active > 0 then
		sample = S.active
	else
		for i = 1, math.min(MAX_AT_ONCE, #pool) do sample[i] = pool[i] end
	end
	ui.cost.Text = "Cost per roll: " .. costOf(sample)

	if refreshCells then refreshCells() end
end

local function refreshChips()
	if not ui.want then return end
	for title, chip in pairs(S.chips) do
		chip.BackgroundColor3 = isWanted(title) and THEME.Accent or THEME.Soft
		local st = chip:FindFirstChildOfClass("UIStroke")
		if st then st.Color = isWanted(title) and Color3.fromRGB(24, 84, 124) or THEME.Stroke end
	end
	ui.want.Text = #data.wanted > 0 and ("Looking for: " .. table.concat(data.wanted, ", ")) or "Pick at least one enchant"
end

local function updateStartButton()
	if not (ui.start and ui.startLbl) then return end
	if S.enchanting then
		ui.start.BackgroundColor3 = THEME.Red
		ui.startLbl.Text = "Stop"
	else
		ui.start.BackgroundColor3 = THEME.Accent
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

-- игровая подсказка рисуется отдельным GUI: поднимаем её над нашим окном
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

--------------------------------------------------------------------------------
-- СПИСОК ПЕТОВ ВНУТРИ НАСТОЯЩЕГО ИНВЕНТАРЯ
--------------------------------------------------------------------------------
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

-- рамка + значок поверх ячейки: выбран (зелёный) / энчантится сейчас (оранжевый) / готово (синий)
local function addMark(cell)
	local mark = new("Frame", {
		Name = "EnchMark", Size = UDim2.fromScale(1, 1), BackgroundColor3 = THEME.Green, BackgroundTransparency = 0.72,
		BorderSizePixel = 0, ZIndex = 50, Visible = false,
	}, cell)
	new("UICorner", { CornerRadius = UDim.new(0, 12) }, mark)
	new("UIStroke", { Color = THEME.Green, Thickness = 4, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, mark)
	local badge = new("Frame", {
		Name = "Badge", AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -3, 0, 3),
		Size = UDim2.fromOffset(24, 24), BackgroundColor3 = THEME.Green, BorderSizePixel = 0, ZIndex = 51,
	}, mark)
	new("UICorner", { CornerRadius = UDim.new(1, 0) }, badge)
	new("UIStroke", { Color = THEME.Stroke, Thickness = 2 }, badge)
	label(badge, { Name = "Txt", Text = "✓", Size = UDim2.fromScale(1, 1), MaxTextSize = 16, StrokeThickness = 1.4, ZIndex = 52 })
end

local function paintCell(uid, cell)
	local mark = cell:FindFirstChild("EnchMark")
	if not mark then return end
	local state
	if table.find(S.active, uid) then state = "active"
	elseif S.done[uid] then state = "done"
	elseif data.pool[uid] then state = "sel" end
	mark.Visible = state ~= nil
	if not state then return end
	local col = state == "active" and THEME.Orange or (state == "done" and THEME.Accent or THEME.Green)
	mark.BackgroundColor3 = col
	local ring = mark:FindFirstChildOfClass("UIStroke")
	if ring then ring.Color = col end
	local badge = mark:FindFirstChild("Badge")
	if badge then
		badge.BackgroundColor3 = col
		local t = badge:FindFirstChild("Txt")
		if t then t.Text = state == "active" and "..." or (state == "done" and "★" or "✓") end
	end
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
	pcall(Library.PetUI.Create, cell, uid)     -- фон, иконка и обычная подсказка игры при наведении
	cell.Name = uid
	cell.LayoutOrder = order
	cell.Visible = true
	local eq = cell:FindFirstChild("Equipped")
	if eq and eq:IsA("GuiObject") then eq.Visible = false end
	addMark(cell)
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

-- изменился список петов (энчант, удаление, новый пет): без пересборки во время энчанта, чтобы не сбрасывать прокрутку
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

local function stopEnchant(msg, color)
	S.enchanting = false
	S.active = {}
	updateStartButton()
	setStatus(msg or "Stopped", color or THEME.White)
	refreshInfo()
end

local function enchantLoop()
	S.enchanting = true
	S.active, S.done, S.finished = {}, {}, 0
	S.total = #poolList(true)
	updateStartButton()
	refreshInfo()

	local fails, rolls = 0, 0
	while S.alive and S.enchanting do
		-- 1) кто из текущих уже получил нужный энчант - выходит из работы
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

		-- 2) добираем случайных из пула до MAX_AT_ONCE
		if #S.active < MAX_AT_ONCE then
			local cands = {}
			for _, uid in ipairs(poolList(false)) do
				if not S.done[uid] and not table.find(S.active, uid) then
					local pet = Library.PetCmds.Get(uid)
					if hasWanted(pet) then
						S.done[uid] = true  -- уже с нужным энчантом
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

		-- 3) один энчант
		local remote = getRemote()
		local todo = table.clone(S.active)
		local wanted = table.clone(data.wanted)
		local ok, res, msg
		Library.Variables.UsingMachine = true
		if remote then
			ok, res, msg = pcall(function() return remote:InvokeServer(todo, true, wanted) end)
		else
			-- последний вариант: прямой вызов игры (может блокироваться античитом)
			ok, res, msg = pcall(Library.Network.Invoke, "Enchant Pets", todo, true, wanted)
		end
		Library.Variables.UsingMachine = false

		if ok and res then
			rolls += 1
			fails = 0
			setStatus(string.format("Enchanting... rolls: %d", rolls), THEME.White)
			task.wait(ROLL_DELAY)
		else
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

local function onStart()
	if S.enchanting then
		stopEnchant("Stopped", THEME.White)
		return
	end
	local pool = poolList(true)
	if #pool == 0 then setStatus("Select at least one pet", THEME.Red) return end
	if #data.wanted == 0 then setStatus("Pick at least one enchant", THEME.Red) return end

	-- у кого-то уже есть другие энчанты: они будут заменены (в игре тоже спрашивает подтверждение)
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
	task.spawn(enchantLoop)
end

-- панель справа от инвентаря: энчанты, счётчики, Start/Stop. Сама следит за положением окна инвентаря.
local function buildPanel()
	local guiOk, ignoreInset = pcall(function() return inv.Gui.IgnoreGuiInset end)
	local gui = new("ScreenGui", {
		Name = "AutoEnchantGui", ResetOnSpawn = false, IgnoreGuiInset = guiOk and ignoreInset or false,
		DisplayOrder = S.order, ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	}, PlayerGui)
	S.gui = gui

	local panel = new("Frame", {
		Name = "Panel", Size = UDim2.fromOffset(PANEL_WIDTH, 560), BackgroundColor3 = THEME.Card,
		BorderSizePixel = 0, Active = true, Visible = false,
	}, gui)
	new("UICorner", { CornerRadius = UDim.new(0, 14) }, panel)
	new("UIStroke", { Color = THEME.Stroke, Thickness = 4, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, panel)
	local pscale = new("UIScale", { Scale = 1 }, panel)

	-- заголовок
	local header = new("Frame", {
		Name = "Header", Size = UDim2.new(1, 0, 0, 40), BackgroundColor3 = THEME.Accent, BorderSizePixel = 0,
	}, panel)
	new("UICorner", { CornerRadius = UDim.new(0, 14) }, header)
	new("Frame", {
		Size = UDim2.new(1, 0, 0, 14), Position = UDim2.new(0, 0, 1, -14), BackgroundColor3 = THEME.Accent, BorderSizePixel = 0,
	}, header)
	label(header, {
		Name = "Title", Text = "Auto Enchant", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -20, 0, 28), MaxTextSize = 24,
	})

	-- счётчики
	local top = new("Frame", {
		Name = "Top", Position = UDim2.fromOffset(10, 46), Size = UDim2.new(1, -20, 0, 58), BackgroundTransparency = 1,
	}, panel)
	new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) }, top)
	ui.selTitle = label(top, { Name = "SelTitle", LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 26), TextXAlignment = Enum.TextXAlignment.Left, MaxTextSize = 20 })
	ui.selInfo = label(top, {
		Name = "SelInfo", LayoutOrder = 2, Size = UDim2.new(1, 0, 0, 28), TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, MaxTextSize = 14, StrokeThickness = 1.6,
	})

	-- выбрать всех показанных (с учётом поиска) / снять выбор
	local tools = new("Frame", { Name = "Tools", Position = UDim2.fromOffset(8, 108), Size = UDim2.new(1, -16, 0, 30), BackgroundTransparency = 1 }, panel)
	local allBtn = makeButton(tools, {
		Name = "SelectAll", Text = "Select all", Color = THEME.Accent, AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.25, -2, 0.5, 0), Size = UDim2.new(0.5, -6, 1, 0), TextSize = 15, TextStroke = 1.8, Stroke = 2.5, Grad = 215,
	})
	local clearBtn = makeButton(tools, {
		Name = "Clear", Text = "Clear", Color = THEME.Soft, AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.75, 2, 0.5, 0), Size = UDim2.new(0.5, -6, 1, 0), TextSize = 15, TextStroke = 1.8, Stroke = 2.5, Grad = 215,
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

	label(panel, {
		Name = "EnchantsTitle", Text = "Enchants", Position = UDim2.fromOffset(10, 144), Size = UDim2.new(1, -20, 0, 22),
		TextXAlignment = Enum.TextXAlignment.Left, MaxTextSize = 18,
	})

	-- низ: фиксированный блок, прижат к нижнему краю
	local BOTTOM_H = 152
	local bottom = new("Frame", {
		Name = "Bottom", AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 10, 1, -8),
		Size = UDim2.new(1, -20, 0, BOTTOM_H), BackgroundTransparency = 1,
	}, panel)
	new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }, bottom)
	ui.want = label(bottom, {
		Name = "Want", LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 32), TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, MaxTextSize = 14, StrokeThickness = 1.6,
	})
	ui.cost = label(bottom, {
		Name = "Cost", LayoutOrder = 2, Size = UDim2.new(1, 0, 0, 20), TextXAlignment = Enum.TextXAlignment.Left,
		MaxTextSize = 15, StrokeThickness = 1.8,
	})
	ui.status = label(bottom, {
		Name = "Status", LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 42), TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, MaxTextSize = 14, StrokeThickness = 1.6,
	})
	local startHolder = new("Frame", { Name = "StartHolder", LayoutOrder = 4, Size = UDim2.new(1, 0, 0, 44), BackgroundTransparency = 1 }, bottom)
	ui.start, ui.startLbl = makeButton(startHolder, {
		Name = "Start", Text = "Start Enchant", Color = THEME.Accent, AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(1, -8, 1, -4), TextSize = 20, Stroke = 3, Grad = 215,
	})
	ui.start.Activated:Connect(onStart)

	-- список энчантов
	local chipHolder = new("ScrollingFrame", {
		Name = "Chips", Position = UDim2.fromOffset(6, 168), Size = UDim2.new(1, -12, 1, -(168 + BOTTOM_H + 14)),
		BackgroundTransparency = 1, BorderSizePixel = 0, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y, ScrollBarThickness = 6, ScrollBarImageColor3 = THEME.Accent, ClipsDescendants = true,
	}, panel)
	new("UIGridLayout", { CellSize = UDim2.new(0.5, -4, 0, 32), CellPadding = UDim2.fromOffset(4, 4), SortOrder = Enum.SortOrder.LayoutOrder }, chipHolder)
	new("UIPadding", { PaddingTop = UDim.new(0, 3), PaddingBottom = UDim.new(0, 6), PaddingLeft = UDim.new(0, 3), PaddingRight = UDim.new(0, 6) }, chipHolder)

	for i, title in ipairs(buildEnchantList()) do
		local chip = new("TextButton", {
			Name = title, Text = "", AutoButtonColor = false, BackgroundColor3 = THEME.Soft, BorderSizePixel = 0, LayoutOrder = i,
		}, chipHolder)
		new("UICorner", { CornerRadius = UDim.new(0, 8) }, chip)
		new("UIStroke", { Color = THEME.Stroke, Thickness = 2.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, chip)
		label(chip, {
			Text = title, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(1, -8, 1, -6), MaxTextSize = 14, StrokeThickness = 1.6,
		})
		chip.Activated:Connect(function() toggleWanted(title) end)
		S.chips[title] = chip
	end

	-- панель всегда рядом с окном инвентаря: справа, а если места нет - слева
	local function syncPanel()
		local f = getInvFrame()
		local enabled = false
		pcall(function() enabled = inv.Gui.Enabled end)
		if not (f and f.Parent and enabled and f.AbsoluteSize.Y > 50) then
			panel.Visible = false
			return
		end
		local sc = math.clamp(f.AbsoluteSize.Y / 560, 0.55, 1.25)
		pscale.Scale = sc
		panel.Size = UDim2.fromOffset(PANEL_WIDTH, f.AbsoluteSize.Y / sc)
		local w = PANEL_WIDTH * sc
		local screenW = gui.AbsoluteSize.X
		local x = f.AbsolutePosition.X + f.AbsoluteSize.X + 8
		if x + w > screenW then
			local lx = f.AbsolutePosition.X - 8 - w
			x = lx >= 0 and lx or (screenW - w - 4)
		end
		panel.Position = UDim2.fromOffset(x, f.AbsolutePosition.Y)
		panel.Visible = true
	end
	S.conns[#S.conns + 1] = RunService.RenderStepped:Connect(syncPanel)
	syncPanel()
end

local function openGui()
	if S.open or not S.alive then return end
	local pets = getPetsFrame()
	if not pets then error("не найден список петов инвентаря (Library.GUI.Inventory.Main.Pets)") end
	S.open = true
	ui = {}
	S.cells, S.chips, S.visible = {}, {}, {}
	local okO, order = pcall(function() return inv.Gui.DisplayOrder end)
	S.order = (okO and order or 0) + 1

	-- открываем настоящий инвентарь
	pcall(function() inv.Gui.Enabled = true end)

	-- настоящий список скрываем, на его место ставим свой (такой же вид, но клик = выбрать пета)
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

	-- подписки: прокрутка, поиск инвентаря, изменение петов, закрытие инвентаря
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
		if not inv.Gui.Enabled then _G.AutoEnchantGui = false end   -- закрыли инвентарь крестиком
	end)

	poolList(true)            -- убираем петов, которых уже нет
	rebuildPets(false)
	refreshChips()
	updateStartButton()
	setStatus(S.status, S.statusColor)
	raiseOverlays()
	if not S.enchanting then
		task.spawn(function()
			getRemote()       -- заранее ищем remote
			if S.remote and not S.enchanting and S.open then setStatus("Ready (remote found)", THEME.White) end
		end)
	end
end

-- закрытие окна НЕ останавливает энчант: он идёт, пока не нажат Stop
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

	-- возвращаем настоящий список инвентаря и закрываем сам инвентарь (если он ещё открыт)
	local pets = getPetsFrame()
	if pets then pets.Visible = true end
	pcall(function() Library.Signal.Fire("Lock Changed") end)   -- игра сама обновит свой список
	pcall(function()
		if inv.Gui.Enabled then inv.Gui.Enabled = false end
	end)
end

--------------------------------------------------------------------------------
-- ПУБЛИЧНЫЙ API + СЛЕЖЕНИЕ ЗА ПЕРЕМЕННОЙ
--------------------------------------------------------------------------------
local api = {}
function api.Open() _G.AutoEnchantGui = true end
function api.Close() _G.AutoEnchantGui = false end
function api.Toggle() _G.AutoEnchantGui = not _G.AutoEnchantGui end
function api.IsOpen() return S.open end
function api.IsRunning() return S.enchanting end
function api.Stop() if S.enchanting then stopEnchant("Stopped", THEME.White) end end
function api.Destroy()
	S.alive = false
	S.enchanting = false
	Library.Variables.UsingMachine = false
	closeGui()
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
