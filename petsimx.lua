local Library = loadstring(game:HttpGet("https://raw.githubusercontent.com/Fishka132312/MeowlGui/refs/heads/main/source/library.lua"))()
local CheatName = "Evade"

-- ===== ТОКЕН ЗАПУСКА =====
-- Раньше при повторном запуске GUI старые циклы (while true) не умирали и продолжали ц12qje
-- со СТАРЫМИ флагами: перезапускали фарм со старыми локациями и воевали с новым GUI.
-- Теперь каждый запуск получает номер, а все циклы живут только пока он актуален.
local genv0 = (getgenv and getgenv()) or _G
genv0.__PetsGuiGen = (genv0.__PetsGuiGen or 0) + 1
local GUI_GEN = genv0.__PetsGuiGen

-- ===== СИГНАЛ ЗАКРЫТИЯ GUI =====
-- Скрипты с GitHub (грузятся ниже) подключаются к нему и сами останавливаются, когда GUI закрыт.
-- Использование в скрипте с GitHub:
--   local Sig = (getgenv and getgenv() or _G).PetsSignal
--   if Sig then
--       Sig.OnClose(function() --[[ остановить циклы, отключить коннекты, убрать GUI ]] end)
--   end
--   -- и в циклах: while not (Sig and Sig.Closed) do ... end
-- Сигнал создаётся ДО загрузки скриптов, поэтому он уже существует, когда они стартуют.
do
	-- повторный запуск GUI: гасим скрипты прошлого запуска
	local prev = genv0.PetsSignal
	if prev and not prev.Closed and prev.Fire then
		pcall(prev.Fire)
	end

	local listeners = {}
	local Sig = { Closed = false, Gen = GUI_GEN }

	-- fn вызовется один раз при закрытии GUI (если GUI уже закрыт - сразу).
	-- Возвращает объект с :Disconnect().
	function Sig.OnClose(fn)
		if type(fn) ~= "function" then return { Disconnect = function() end } end
		if Sig.Closed then
			task.spawn(fn)
			return { Disconnect = function() end }
		end
		local entry = { fn = fn }
		listeners[#listeners + 1] = entry
		return {
			Disconnect = function()
				entry.fn = nil
			end
		}
	end

	-- блокирует поток, пока GUI не закроют
	function Sig.Wait()
		while not Sig.Closed do task.wait(0.1) end
	end

	function Sig.Fire()
		if Sig.Closed then return end
		Sig.Closed = true
		for _, entry in ipairs(listeners) do
			local fn = entry.fn
			entry.fn = nil
			if fn then
				task.spawn(function()
					pcall(fn)
				end)
			end
		end
		listeners = {}
	end

	genv0.PetsSignal = Sig
end

local function alive()
	return genv0.__PetsGuiGen == GUI_GEN and not Library.Unloaded and not (genv0.PetsSignal and genv0.PetsSignal.Closed)
end

local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer


local scripts = {
  'AutoFarm/AutoCollectOrbsLootBags.lua',
  'AutoFarm/AutoFarm.lua',
  'AutoFarm/FarmStats.lua',
  'Eggs/EggsOpen.lua',
  'Eggs/JustAutoOpen.lua',
  'Auto/AutoCrafting.lua',
  'Auto/AutoIndex.lua',
  'Auto/AutoEnchant.lua',
  'Auto/AutoRankRewards.lua',
  'Misc/AntiLag.lua',
  'Custom/Teams.lua',
  'Custom/PetChanger.lua',
}

local baseUrl = 'https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/'
local failedScripts = {}

-- ===== ЗАГРУЗКА СКРИПТОВ (параллельно) =====
-- Если после этого что-то сломается из-за хуков __namecall - верни последовательную загрузку
-- (task.wait(0.1) между скриптами вместо параллели).
do
	local pending = #scripts
	for _, scriptName in ipairs(scripts) do
		task.spawn(function()
			local ok, err = pcall(function()
				local code = game:HttpGet(baseUrl .. scriptName)
				if not code then error("empty response") end
				loadstring(code)()
			end)
			if not ok then
				table.insert(failedScripts, scriptName)
			end
			pending -= 1
		end)
		task.wait(0.05) -- небольшой сдвиг, чтобы порядок запуска сохранился
	end
	local waited = 0
	while pending > 0 and waited < 30 do
		task.wait(0.1)
		waited += 0.1
	end
end

-- ===== ПРЕЗАГРУЗКА: все ожидания ДО создания окна =====
-- Окно появляется сразу целиком и с нужными цветами, а не достраивается на глазах.
do
	local function waitUntil(cond, max)
		local t = 0
		while not cond() and t < max do
			task.wait(0.25)
			t += 0.25
		end
	end

	waitUntil(function() return _G.PetTools end, 4)
	waitUntil(function() return _G.EggTools end, 4)

	-- локации и типы монет: появились и 2 сек не меняются (максимум 20 сек)
	local function snapshot()
		local T = _G.PetTools
		local cm = T and T.CoinManager
		if not cm then return 0, "" end
		local loc = cm.GetLocationNames()
		local types = cm.GetCoinTypes and cm.GetCoinTypes() or {}
		return #loc, table.concat(loc, "|") .. "##" .. table.concat(types, "|")
	end
	do
		local waited, stable, last = 0, 0, ""
		while waited < 20 do
			local n, sig = snapshot()
			if n > 0 and sig == last then
				stable += 0.5
				if stable >= 2 then break end
			else
				stable, last = 0, sig
			end
			task.wait(0.5)
			waited += 0.5
		end
	end

	-- экипированные петы: появились и 1.5 сек не меняются (максимум 10 сек)
	-- (раньше ждали только n > 0 -> окно строилось, когда прогрузилась часть петов, и слайдер получал меньший максимум)
	do
		local waited, stable, last = 0, 0, -1
		while waited < 10 do
			local T = _G.PetTools
			local n = 0
			if T and T.GetPetCount then
				local ok, v = pcall(T.GetPetCount)
				if ok and type(v) == "number" then n = v end
			end
			if n > 0 and n == last then
				stable += 0.5
				if stable >= 1.5 then break end
			else
				stable, last = 0, n
			end
			task.wait(0.5)
			waited += 0.5
		end
	end

	-- яйца на карте (до 10 сек)
	waitUntil(function()
		local E = _G.EggTools
		return E and #E.GetEggNames() > 0
	end, 10)
end

Library.Folders = {
    Directory = CheatName,
    Configs = CheatName .. "/Configs",
    Assets = CheatName .. "/Assets",
}

-- ===== ТЕМА =====
-- Поменяй THEME на: "Neon" | "Ocean" | "Toxic" | "Sunset" | "Rose"
local THEME = "Neon"

local THEMES = {
	Neon   = { Accent = Color3.fromRGB(150, 90, 255),  Gradient = Color3.fromRGB(255, 70, 170) },
	Ocean  = { Accent = Color3.fromRGB(0, 162, 255),   Gradient = Color3.fromRGB(0, 80, 180)   },
	Toxic  = { Accent = Color3.fromRGB(80, 255, 140),  Gradient = Color3.fromRGB(0, 160, 110)  },
	Sunset = { Accent = Color3.fromRGB(255, 150, 50),  Gradient = Color3.fromRGB(235, 50, 90)  },
	Rose   = { Accent = Color3.fromRGB(255, 110, 170), Gradient = Color3.fromRGB(150, 60, 220) },
}

local picked = THEMES[THEME] or THEMES.Neon
local Accent = picked.Accent
local Gradient = picked.Gradient

Library.Theme.Accent = Accent
Library.Theme.AccentGradient = Gradient
Library:ChangeTheme("Accent", Accent)
Library:ChangeTheme("AccentGradient", Gradient)
-- ===== ФИКС 1: не показываем GUI, пока не применится сохранённый пресет =====
-- Прячем ScreenGui ДО создания окна, чтобы оно не мелькало вообще.
local Holder = Library.Holder and Library.Holder.Instance
local Window
local guiRevealed = false
local hasPreset = false

pcall(function()
	local name = Library:GetAutoLoadConfig()
	hasPreset = name ~= nil and isfile(Library.Folders.Configs .. "/" .. name)
end)

local function revealGui()
	if guiRevealed then return end
	guiRevealed = true
	if Holder then Holder.Enabled = true end
	if Window and not Window.IsOpen then
		pcall(Window.RawSetOpen, Window, true)
	end
end

if hasPreset and Holder then
	Holder.Enabled = false
	task.delay(25, revealGui) -- страховка: если скрипт упадёт, GUI всё равно покажется
end

Window = Library:Window({
    Name = "Pet Sim X",
    SubName = "Meowl Sploit",
    Logo = "https://i.postimg.cc/R09KZw72/Bez-imeni-1.png"
})

-- ===== ФИКС 2: загрузка пресета больше не закрывает окно =====
-- Причина: в конфиге лежит кейбинд меню (MenuBind). При загрузке он вызывает свой callback,
-- а тот переключает окно (Toggle) или закрывает его (Hold) - окно пряталось, открыть можно было только на Z.
-- Пока идёт LoadConfig, блокируем Window:SetOpen.
local loadingPreset = 0
do
	local origLoad = Library.LoadConfig
	Library.LoadConfig = function(self, ...)
		loadingPreset += 1
		local ok, a, b = pcall(origLoad, self, ...)
		task.delay(0.5, function() loadingPreset -= 1 end)
		if not ok then error(a, 0) end
		return a, b
	end

	local origSetOpen = Window.SetOpen
	Window.RawSetOpen = origSetOpen
	Window.SetOpen = function(self, Bool)
		if loadingPreset > 0 then return end
		return origSetOpen(self, Bool)
	end
end



-- при закрытии GUI выключаем все включённые тоглы (их колбэки останавливают модули) и окна модулей
do
	local origUnload = Library.Unload
	Library.Unload = function(self, ...)
		local enabled = {}
		for flag, value in pairs(self.Flags) do
			if value == true and self.SetFlags[flag] then
				table.insert(enabled, self.SetFlags[flag])
			end
		end
		for _, set in ipairs(enabled) do
			pcall(set, false)
		end

		-- окна, открытые кнопками (не тоглами)
		if _G.AutoEnchantGui then _G.AutoEnchantGui = false end
		if _G.PetsChancesGui then _G.PetsChancesGui = false end

		-- сигнал всем скриптам с GitHub: GUI закрыт, заканчивайте работу
		local sig = genv0.PetsSignal
		if sig and sig.Fire then pcall(sig.Fire) end

		return origUnload(self, ...)
	end
end

-- Окно создалось скрытым. Если ScreenGui был выключен, а центрирование не посчиталось
-- (размер 0) - центрируем заново, на секунду включив GUI.
if hasPreset and Holder then
	local main = Window.Items and Window.Items["MainFrame"] and Window.Items["MainFrame"].Instance
	if main and main.AbsoluteSize.X == 0 then
		Holder.Enabled = true
		main.AnchorPoint = Vector2.new(0.5, 0.5)
		main.Position = UDim2.new(0.5, 0, 0.5, 0)
		task.wait()
		pcall(function() Window:SetCenter() end)
		Holder.Enabled = false
	end
end

-------------------------Helpers-----------------------

-- Приводит значение дропдауна к списку строк
local function normalize(Value)
	if type(Value) == "table" then
		local list = {}
		for k, v in pairs(Value) do
			if type(v) == "string" then
				table.insert(list, v)
			elseif v == true and type(k) == "string" then
				table.insert(list, k)
			end
		end
		table.sort(list)
		return list
	end
	if type(Value) == "string" and Value ~= "" then
		return { Value }
	end
	return {}
end

local function sameList(a, b)
	if #a ~= #b then return false end
	for i = 1, #a do
		if a[i] ~= b[i] then return false end
	end
	return true
end

-- "Растущий" список: имена только добавляются, никогда не пропадают.
-- Локации берутся из живых монет на карте, поэтому список мигал (локация без монет исчезала),
-- и каждое мигание вызывало Refresh, а Refresh в библиотеке СТИРАЕТ выбор и флаг.
local function newStableList(fetch)
	local known, list = {}, {}
	local self = {}
	function self.add(names)
		local changed = false
		for _, n in ipairs(names or {}) do
			if type(n) == "string" and n ~= "" and not known[n] then
				known[n] = true
				list[#list + 1] = n
				changed = true
			end
		end
		return changed
	end
	-- забыть всё накопленное (смена мира: локации прошлого мира больше не нужны)
	function self.reset()
		known, list = {}, {}
	end
	function self.items()
		local out, seen = {}, {}
		for _, n in ipairs(fetch()) do
			if known[n] and not seen[n] then seen[n] = true; out[#out + 1] = n end
		end
		for _, n in ipairs(list) do
			if not seen[n] then seen[n] = true; out[#out + 1] = n end
		end
		return out
	end
	return self
end

-- Обновляет список дропдауна ТОЛЬКО когда в нём появились новые имена, и возвращает выбор обратно.
-- Выбранные (в том числе из сохранённого пресета) имена всегда входят в список.
local function startListSync(dropdown, stable, getSelected, fetch, getWorld, onPrune)
	local dirty = false
	-- Смена мира: список локаций начинается заново (только локации нового мира), выбор из прошлого мира снимается.
	-- Ждём, пока монеты нового мира догрузятся и их набор перестанет меняться (максимум 20 сек).
	local lastWorld, settling, settleSince, oldSig, lastSig = nil, false, 0, nil, nil
	task.spawn(function()
		while alive() do
			task.wait(settling and 1 or 3)
			pcall(function()
				if getWorld then
					local w = getWorld()
					if w ~= nil then
						if lastWorld ~= nil and w ~= lastWorld then
							settling, settleSince, lastSig = true, os.clock(), nil
							oldSig = table.concat(fetch(), "|")
						end
						lastWorld = w
					end
				end

				if settling then
					local cur = fetch()
					local sig = table.concat(cur, "|")
					local timeout = os.clock() - settleSince > 20
					local settled = #cur > 0 and sig ~= oldSig and sig == lastSig
					lastSig = sig
					if settled or timeout then
						settling = false
						if #cur > 0 and sig ~= oldSig then
							stable.reset()
							stable.add(cur)
							local inList, keep = {}, {}
							for _, n in ipairs(stable.items()) do inList[n] = true end
							for _, n in ipairs(getSelected()) do
								if inList[n] then keep[#keep + 1] = n end
							end
							if onPrune then onPrune(keep) end
							dirty = true
						end
					else
						return -- мир ещё грузится: пока ничего не трогаем
					end
				end

				if stable.add(fetch()) then dirty = true end
				if stable.add(getSelected()) then dirty = true end
				if dirty and not dropdown.IsOpen then
					dirty = false
					dropdown:Refresh(stable.items(), table.clone(getSelected()))
				end
			end)
		end
	end)
end

-- Обновление списка в дропдауне (подбираем метод, который есть у библиотеки)
local function pushItems(dropdown, items)
	for _, method in ipairs({ "Refresh", "SetItems", "SetOptions", "SetValues" }) do
		if type(dropdown[method]) == "function" then
			if pcall(dropdown[method], dropdown, items) then
				return true
			end
		end
	end
	return false
end

-- После любой смены настроек фарма мягко перезапускаем его (как выкл/вкл чекбокса).
-- Дебаунс: пока двигаешь слайдер, перезапуск откладывается, сработает один раз после паузы.
local restartToken = 0
local function applyFarm()
	local tools = _G.PetTools
	if not (tools and tools.AutoFarm and tools.AutoFarm.Enabled) then return end
	restartToken += 1
	local my = restartToken
	task.delay(0.5, function()
		if my ~= restartToken then return end
		local t = _G.PetTools
		if t and t.AutoFarm and t.AutoFarm.Enabled and t.AutoFarm.Restart then
			pcall(t.AutoFarm.Restart)
		end
	end)
end

-------------------------Event-----------------------

local EventCat = Window:Category("Event")
local MainCat = Window:Category("Main")

-- создаётся первой, поэтому открыта при запуске
local EventPage = Window:Page({
		Name = "Auto Farm",
		Icon = "https://files.catbox.moe/45tmdr.png",
		Category = MainCat
})

local NoEventPage = Window:Page({
	Name = "Event",
	Icon = "https://files.catbox.moe/omancx.png",
	Category = EventCat
})

NoEventPage:Section({ Name = "Event", Side = 1, Icon = "https://files.catbox.moe/omancx.png" }):Paragraph({
	Name = "No event right now",
	Text = "There is no active event at the moment. Check back later."
})

--AutoFarm--
local AutoFarmSection = EventPage:Section({Name = "Auto Farm", Side = 1, Icon = "https://files.catbox.moe/asd5ld.png"})

AutoFarmSection:Image({
    Id = "https://tr.rbxcdn.com/180DAY-e56b664ddfffd78fa53a7674d75d7841/768/432/Image/Webp/noFilter",
    Height = 90,
    Rounded = true
})

AutoFarmSection:Paragraph({
    Name = "Auto Farm",
    Text = "Bubble farming is recommended only on VIP servers."
})

AutoFarmSection:Divider()

-- ===== УПРАВЛЕНИЕ ФАРМОМ ПЕТАМИ =====
-- Логика лежит в AutoFarm/AutoFarm.lua (он создаёт _G.PetTools при загрузке)
local selectedLocations = {}

local function getLocationItems()
	local tools = _G.PetTools
	return tools and tools.CoinManager.GetLocationNames() or {}
end

-- текущий мир игры (Library.WorldCmds.Get) - нужен, чтобы список локаций показывал только текущий мир
local gameLib
local function getWorld()
	if not gameLib then
		local fw = game:GetService("ReplicatedStorage"):FindFirstChild("Framework")
		local m = fw and fw:FindFirstChild("Library")
		if not m then return nil end
		local ok, lib = pcall(require, m)
		if not ok then return nil end
		gameLib = lib
	end
	local ok, w = pcall(function() return gameLib.WorldCmds.Get() end)
	return ok and w or nil
end

local function getTypeItems()
	local tools = _G.PetTools
	if tools and tools.CoinManager and tools.CoinManager.GetCoinTypes then
		return tools.CoinManager.GetCoinTypes()
	end
	return {}
end


local LocationDropdown = AutoFarmSection:Dropdown({
	Name = "Farm Locations",
	Tooltip = "Choose locations for pets farming",
	Flag = "FarmLocations",
	Items = getLocationItems(),
	Multi = true,
	Callback = function(Value)
		local list = normalize(Value)
		if sameList(list, selectedLocations) then return end -- тот же выбор (например, возврат после обновления списка)
		selectedLocations = list

		local tools = _G.PetTools
		if tools and tools.AutoFarm.Enabled then -- пустой выбор тоже применяем, иначе фарм молча продолжал бы старые локации
			tools.AutoFarm.Location = selectedLocations
			applyFarm()
		end
	end
})

local locStable = newStableList(getLocationItems)
locStable.add(getLocationItems())

-- ===== ВЫБОР ТИПОВ МОНЕТ =====
-- Группы монет: Coins, Chests, Safes, Vaults + найденные на карте (Diamonds, Presents, ...).
-- Локации выбираются отдельным списком выше: фарм = выбранные группы в выбранных локациях.
-- Ничего не выбрано = ломаем все группы.
do
	local tools = _G.PetTools
	if not (tools and tools.CoinManager and tools.CoinManager.GetCoinTypes) then
		Library:Notification({
			Title = "Pets Farm",
			Description = "AutoFarm.lua is outdated (no coin types). Update it on GitHub",
			Duration = 6
		})
	end
end

local selectedTypes = {}

local CoinTypeDropdown = AutoFarmSection:Dropdown({
	Name = "Coin Types",
	Tooltip = "What to break in the selected locations: Coins, Small/Medium/Large Chests, Safes, Vaults, Diamonds, Presents... (nothing selected = everything)",
	Flag = "FarmCoinTypes",
	Items = getTypeItems(),
	Multi = true,
	Callback = function(Value)
		local list = normalize(Value)
		if sameList(list, selectedTypes) then return end
		selectedTypes = list
		local tools = _G.PetTools
		if tools and tools.AutoFarm and tools.AutoFarm.SetCoinTypes then
			tools.AutoFarm.SetCoinTypes(list)
			applyFarm()
		end
	end
})

local typeStable = newStableList(getTypeItems)
typeStable.add(getTypeItems())

startListSync(CoinTypeDropdown, typeStable, function() return selectedTypes end, getTypeItems)

local farmGuiReady = false -- true после загрузки GUI и конфига (до этого без уведомлений)
local AfkTpToggle, TpUnderToggle -- created below; AFK + TP (eggs) and TP under zone exclude each other
local PetsFarmToggle
local LegitFarmToggle
local toggleSwitching = false -- защита от рекурсии, когда один тоггл сам выключает другой
PetsFarmToggle = AutoFarmSection:Toggle({
	Name = "Pets Auto Farm (Fast)",
	Tooltip = "Sends pets to coins in selected locations and spams hit requests (fast, not legit)",
	Flag = "PetsAutoFarm",
	Default = false,
	Callback = function(Value)
		local tools = _G.PetTools
		if not tools then
			Library:Notification({
				Title = "Pets Farm",
				Description = "AutoFarm.lua not loaded. Check console (F9)",
				Duration = 4
			})
			return
		end

		if Value then
			-- leave the hidden state (TP under zone) before restarting the farm; the manager below hides the player again
			if tools.AutoFarm.SafeStop then pcall(tools.AutoFarm.SafeStop) end
			if not toggleSwitching and LegitFarmToggle and Library.Flags["LegitFarm"] then
				toggleSwitching = true
				pcall(function() LegitFarmToggle:Set(false) end)
				toggleSwitching = false
			end
			if #selectedLocations == 0 then
				-- при запуске GUI конфиг может включить тоггл раньше, чем придут локации:
				-- тогда запустит блок автозапуска ниже
				selectedLocations = normalize(Library.Flags["FarmLocations"])
			end
			if #selectedLocations == 0 then
				-- при загрузке конфига локации могут прийти позже: тогда фарм запустит страж ниже
				if farmGuiReady then
					Library:Notification({
						Title = "Pets Farm",
						Description = "Select at least one location",
						Duration = 3
					})
				end
				return
			end
			tools.AutoFarm.Stop()
			if tools.AutoFarm.SetLegit then tools.AutoFarm.SetLegit(false) end
			tools.AutoFarm.Start(selectedLocations)
		else
			if tools.AutoFarm.IsSafe and tools.AutoFarm.IsSafe() then
				pcall(tools.AutoFarm.SafeStop) -- also stops the farm, lifts the player back up
			elseif not (tools.AutoFarm.IsLegit and tools.AutoFarm.IsLegit()) then
				tools.AutoFarm.Stop()
			end
		end
	end
})

-- ===== AFK + TP (EGGS) WHILE PETS AUTO FARM (FAST) RUNS =====
-- Runs as long as its toggle is on; farm toggles never stop it. Egg and amount come from the Eggs tab flags.
-- Home of the egg AFK+TP = the spot above the middle of the selected farm location while the fast farm runs, otherwise the
-- spot where the player stood when it started (Safe Teleport is forced on while it runs, so you hide under Home and only
-- hop to the egg for the purchase).
-- Plain "Auto Open Eggs" (Eggs tab) has priority: while it is on, this does nothing.
-- Mutually exclusive with TP under zone: turning one on turns the other off.
AfkTpToggle = AutoFarmSection:Toggle({
	Name = "AFK + TP (eggs)",
	Tooltip = "Opens the egg selected in the Eggs tab and stays on until you turn it off (farm toggles do not stop it). You stay hidden under the farm location while Pets Auto Farm (Fast) runs (otherwise under the spot where you stood when it started), hop to the egg only to buy, then return. Not used if Auto Open Eggs (Eggs tab) is on. Turns TP under zone off",
	Flag = "FarmAfkTp",
	Default = false,
	Callback = function(Value)
		if Value and TpUnderToggle and Library.Flags["FarmTpUnder"] then
			pcall(function() TpUnderToggle:Set(false) end)
		end
	end
})

-- ===== TP UNDER ZONE WHILE PETS AUTO FARM (FAST) RUNS =====
-- Hides the player under the selected farm location (AutoFarm.SafeStart: invisible closed box + noclip) while the fast farm runs.
-- The manager loop below starts/stops it; the farm itself is owned by the Pets Auto Farm (Fast) toggle and its guard.
TpUnderToggle = AutoFarmSection:Toggle({
	Name = "TP under zone",
	Tooltip = "Works only while Pets Auto Farm (Fast) is on. You are teleported under the selected farm location and hidden inside an invisible closed box (noclip). Turning it off brings you back up. Turns AFK + TP (eggs) off",
	Flag = "FarmTpUnder",
	Default = false,
	Callback = function(Value)
		if Value and AfkTpToggle and Library.Flags["FarmAfkTp"] then
			pcall(function() AfkTpToggle:Set(false) end)
		end
	end
})

AutoFarmSection:Divider()

do
	local owned = false

	local function releaseEggs()
		local et = _G.EggTools
		local auto = et and et.AutoOpen
		task.spawn(function()
			local t = os.clock()
			while auto and (auto.Busy or 0) > 0 and os.clock() - t < 6 do task.wait(0.1) end
			task.wait(0.3)
			if owned then return end
			if auto and not auto.Enabled then auto.Afk = false end
			if et and et.SetHomeCF then pcall(et.SetHomeCF, nil) end
			_G.SafeTeleport = Library.Flags["SafeTeleport"] and true or false
			if not _G.SafeTeleport and et and et.SafeTP and et.SafeTP.clear then pcall(et.SafeTP.clear) end
		end)
	end

	local lastNote = {}
	local function note(key, text)
		if os.clock() - (lastNote[key] or -1e9) < 30 then return end
		lastNote[key] = os.clock()
		Library:Notification({ Title = "Eggs", Description = "AFK + TP (eggs): " .. text, Duration = 4 })
	end

	task.spawn(function()
		while alive() do
			task.wait(1)
			local okLoop, err = pcall(function()
				local wanted = Library.Flags["FarmAfkTp"]
				local et, tools = _G.EggTools, _G.PetTools
				if not (et and et.AutoOpen and et.SetHomeCF and tools and tools.AutoFarm) then
					if wanted then note("tools", "EggsOpen.lua / AutoFarm.lua not loaded or outdated") end
					return
				end
				local auto, af = et.AutoOpen, tools.AutoFarm
				local want = wanted and not Library.Flags["FarmTpUnder"] and not Library.Flags["AutoOpenEggs"]

				if wanted and not owned then
					if Library.Flags["AutoOpenEggs"] then note("plain", "turn off Auto Open Eggs (Eggs tab), it has priority")
					elseif Library.Flags["FarmTpUnder"] then note("under", "turn off TP under zone") end
				end

				if owned then
					if not auto.Enabled or not auto.Afk then -- stopped elsewhere or taken over by plain auto-open
						owned = false
						releaseEggs()
					elseif not want then
						auto.Stop()
						owned = false
						releaseEggs()
					elseif af.Enabled and af.GetAnchor then
						local anchor = af.GetAnchor(af.Location)
						if anchor then et.SetHomeCF(CFrame.new(anchor)) end -- follows a changed farm location
					end
					return
				end

				if not want or auto.Enabled then return end
				local egg = normalize(Library.Flags["EggSelected"])[1] or (et.GetLearnedEgg and et.GetLearnedEgg())
				if not egg then
					note("egg", "select an egg in the Eggs tab first")
					return
				end
				local anchor = af.Enabled and af.GetAnchor and af.GetAnchor(af.Location)
				if af.Enabled and not anchor then
					note("anchor", "no coins of the selected location are loaded yet")
					return
				end
				local amount = tonumber(normalize(Library.Flags["EggAmount"])[1]) or 1
				_G.SafeTeleport = true
				-- farm running: Home = spot above the farm location; otherwise Home = where the player stands now
				et.SetHomeCF(anchor and CFrame.new(anchor) or nil)
				auto.Amount = amount
				auto.Afk = true
				auto.Start(egg, amount)
				owned = auto.Enabled
				if not owned then
					auto.Afk = false
					note("start", "could not start (egg not learned yet: open one egg by hand once)")
				end
			end)
			if not okLoop then note("err", tostring(err)) end
		end
	end)
end

-- ===== TP UNDER ZONE MANAGER =====
-- Active only while TP under zone is on, Pets Auto Farm (Fast) is running and Legit is off.
-- SafeStart restarts the farm once (Stop + Start) and keeps the player in the box; SafeStop lifts the player back up and
-- stops the farm, after which the Pets Auto Farm guard below restarts it if its toggle is still on.
task.spawn(function()
	while alive() do
		task.wait(1)
		pcall(function()
			local tools = _G.PetTools
			if not (tools and tools.AutoFarm and tools.AutoFarm.SafeStart and tools.AutoFarm.IsSafe) then return end
			local af = tools.AutoFarm
			if Library.Flags["FarmTpUnder"] and Library.Flags["FarmAfkTp"] and TpUnderToggle then
				pcall(function() TpUnderToggle:Set(false) end) -- both loaded on from the config: AFK + TP (eggs) wins
			end
			local legit = af.IsLegit and af.IsLegit()
			local want = Library.Flags["FarmTpUnder"] and not Library.Flags["FarmAfkTp"] and Library.Flags["PetsAutoFarm"]
				and af.Enabled and not legit
			if want and not af.IsSafe() then
				local locs = af.Location
				if not locs or #locs == 0 then locs = selectedLocations end
				if #locs == 0 then return end
				af.SafeStart(locs)
			elseif not want and af.IsSafe() then
				af.SafeStop()
			end
		end)
	end
end)

-- ===== LEGIT AUTO FARM =====
-- Pets go to coins by Join Coin requests only (one coin at a time, human-like delays), no hit spam.
-- Coin Types and Farm Locations are shared with the other farms. Legit and Pets Auto Farm (Fast) are never on together.
LegitFarmToggle = AutoFarmSection:Toggle({
	Name = "Legit Farm + Go to Egg (needs Legit Teleport)",
	Tooltip = "Needs Legit Teleport (General tab). Pets farm that looks like manual play: sends pets to the selected coin types in the selected locations with small delays between coins and no hit spam. Then, every chosen time, uses the teleporter to go to the area of the egg selected in the Eggs tab, walks to the egg, opens it for the chosen time (or until the coins run out), and uses the teleporter back to the first farm location. Without a selected egg it only farms. Tune it in Farm Settings (Legit)",
	Flag = "LegitFarm",
	Default = false,
	Callback = function(Value)
		local tools = _G.PetTools
		if not (tools and tools.AutoFarm and tools.AutoFarm.SetLegit) then
			if Value and farmGuiReady then
				Library:Notification({
					Title = "Pets Farm",
					Description = "AutoFarm.lua is outdated (no Legit Farm). Update it on GitHub",
					Duration = 5
				})
			end
			return
		end

		if Value then
			if farmGuiReady and not toggleSwitching and not Library.Flags["LegitTeleport"] then
				Library:Notification({
					Title = "Pets Farm",
					Description = "Turn on Legit Teleport first (General tab)",
					Duration = 4
				})
				toggleSwitching = true
				pcall(function() LegitFarmToggle:Set(false) end)
				toggleSwitching = false
				return
			end
			if tools.AutoFarm.SafeStop then pcall(tools.AutoFarm.SafeStop) end
			if not toggleSwitching and PetsFarmToggle and Library.Flags["PetsAutoFarm"] then
				toggleSwitching = true
				pcall(function() PetsFarmToggle:Set(false) end)
				toggleSwitching = false
			end
			if #selectedLocations == 0 then
				selectedLocations = normalize(Library.Flags["FarmLocations"])
			end
			if #selectedLocations == 0 then
				if farmGuiReady then
					Library:Notification({
						Title = "Pets Farm",
						Description = "Select at least one location",
						Duration = 3
					})
				end
				return -- the guard below starts it once locations are loaded
			end
			tools.AutoFarm.Stop()
			if tools.AutoFarm.SetCoinTypes then tools.AutoFarm.SetCoinTypes(selectedTypes) end
			tools.AutoFarm.SetLegit(true)
			tools.AutoFarm.Start(selectedLocations)
		else
			if not toggleSwitching and tools.AutoFarm.IsLegit and tools.AutoFarm.IsLegit() then
				tools.AutoFarm.Stop()
			end
		end
	end
})

-- Legit guard: toggle is on but the farm is not running (config applied late, locations loaded late)
task.spawn(function()
	while alive() do
		task.wait(1)
		pcall(function()
			if not Library.Flags["LegitFarm"] then return end
			if Library.Flags["PetsAutoFarm"] then return end
			local tools = _G.PetTools
			if not (tools and tools.AutoFarm and tools.AutoFarm.SetLegit) or tools.AutoFarm.Enabled then return end
			local locs = normalize(Library.Flags["FarmLocations"])
			if #locs == 0 then locs = selectedLocations end
			if #locs == 0 then return end
			selectedLocations = locs
			local types = normalize(Library.Flags["FarmCoinTypes"])
			if #types == 0 then types = selectedTypes end
			selectedTypes = types
			tools.AutoFarm.Stop()
			if tools.AutoFarm.SetCoinTypes then tools.AutoFarm.SetCoinTypes(types) end
			tools.AutoFarm.SetLegit(true)
			tools.AutoFarm.Start(locs)
		end)
	end
end)

-- Legit + egg trip (part of the "Legit Farm + Go to Egg" toggle): AutoFarm.SetLegitEgg (AutoFarm.lua section 6) runs the cycle farm -> teleport -> walk -> open -> teleport back.
-- The egg and amount come from the Eggs tab flags; syncLegitEgg (defined in Farm Settings (Legit)) pushes the state every second.
local syncLegitEgg

-- Постоянный "страж" автофарма.
-- Раньше автозапуск делал ~20 проверок за 10 сек и выходил, если флаг ещё false: конфиг применяется
-- в самом конце загрузки GUI (CreateSettingsPage), то есть позже, и фарм так и не стартовал.
-- Теперь страж работает всё время: пока чекбокс "Pets Auto Farm" включён, а фарм почему-то не идёт
-- (конфиг применился поздно, локации пришли поздно, Restart/Start упал с ошибкой) - он его запускает.
-- Выключается фарм ТОЛЬКО самим чекбоксом (флаг = false).
task.spawn(function()
	while alive() do
		task.wait(1)
		pcall(function()
			if not Library.Flags["PetsAutoFarm"] then return end
			local tools = _G.PetTools
			if not (tools and tools.AutoFarm) or tools.AutoFarm.Enabled then return end
			local locs = normalize(Library.Flags["FarmLocations"])
			if #locs == 0 then locs = selectedLocations end
			if #locs == 0 then return end -- локации ещё не подгрузились - попробуем на следующем тике
			selectedLocations = locs
			local types = normalize(Library.Flags["FarmCoinTypes"])
			if #types == 0 then types = selectedTypes end
			selectedTypes = types
			tools.AutoFarm.Stop()
			if tools.AutoFarm.SetCoinTypes then tools.AutoFarm.SetCoinTypes(types) end
			if tools.AutoFarm.SetLegit then tools.AutoFarm.SetLegit(false) end
			tools.AutoFarm.Start(locs)
		end)
	end
end)

startListSync(LocationDropdown, locStable, function() return selectedLocations end, getLocationItems, getWorld, function(keep)
	-- после смены мира: выбор оставляем только из локаций нового мира
	selectedLocations = keep
	local tools = _G.PetTools
	-- пустой выбор в работающий фарм не отдаём: он мог бы начать ломать монеты везде
	if #keep > 0 and tools and tools.AutoFarm and tools.AutoFarm.Enabled then
		tools.AutoFarm.Location = keep
		applyFarm()
	end
end)

local CollectSection = EventPage:Section({ Name = "Collect & Stats", Side = 2, Icon = "https://files.catbox.moe/qtltd4.png" })

CollectSection:Paragraph({
	Name = "Collect",
	Text = "Grabs drops around you and shows your farm stats per hour."
})

CollectSection:Divider()

local AutoCollectToggle = CollectSection:Toggle({
	Name = "Auto Collect LootBags/Orbs",
	Tooltip = "Automatically collects orbs and lootbags near you",
	Flag = "AutoCollectOrbsLootbags",
	Default = false,
	Callback = function(Value)
		_G.AutoCollectOrbsLootbags = Value
	end
})

local StatsToggle = CollectSection:Toggle({
	Name = "Stats",
	Tooltip = "Shows farm stats per hour on screen",
	Flag = "StatsFarm",
	Default = false,
	Callback = function(Value)
		_G.StatsFarm = Value
	end
})

-- ===== НАСТРОЙКИ ФАРМА ПЕТАМИ =====
-- Всё пишется прямо в _G.PetTools.Config (его читает AutoFarm.lua), так что работает и во время фарма.
local function farmCfg()
	local tools = _G.PetTools
	return tools and tools.Config
end

local function setCfg(key, value)
	local cfg = farmCfg()
	if cfg then cfg[key] = value end
	applyFarm()
end

local function cfgDefault(key, fallback)
	local cfg = farmCfg()
	local v = cfg and cfg[key]
	if v == nil then return fallback end
	return v
end

-- сколько петов сейчас экипировано
local function getPetCount()
	local tools = _G.PetTools
	if tools and tools.GetPetCount then
		local ok, n = pcall(tools.GetPetCount)
		if ok and type(n) == "number" then return n end
	end
	return 0
end

-- максимум слайдера = число петов на старте, но не меньше уже выбранного значения
-- (во время смены мира петы могут быть ещё не прогружены)
local PetCountAtStart = math.max(getPetCount(), math.floor(tonumber(cfgDefault("PetsPerCoin", 1)) or 1), 2)

local FarmSettings = EventPage:Section({
	Name = "Farm Settings (Fast)",
	Description = "Pets count and speed (applies instantly)",
	Side = 2,
	Icon = "https://files.catbox.moe/3giadu.png"
})

local PetsInfo = FarmSettings:Paragraph({
	Name = "Your pets",
	Text = "Equipped pets: " .. getPetCount()
})

task.spawn(function()
	local last = ""
	while alive() do
		task.wait(1)
		local n = getPetCount()
		local cfg = farmCfg()
		local want = cfg and math.floor(tonumber(cfg.PetsPerCoin) or 1) or 1
		local per = math.min(n, math.max(1, want))
		local text = "Equipped pets: " .. n .. "\nPets per coin now: " .. per
		if text ~= last then
			last = text
			pcall(function() PetsInfo:SetText(text) end)
		end
	end
end)

FarmSettings:Divider()

-- Сколько петов
local PetsPerCoinSlider
PetsPerCoinSlider = FarmSettings:Slider({
	Name = "Pets per coin",
	Tooltip = "How many pets go to each coin at first (max = your equipped pets). 1 = every pet takes its own coin. In Hop: 1 = N pets rotate over N coins",
	Flag = "FarmPetsPerCoin",
	Min = 1,
	Max = PetCountAtStart,
	Default = math.clamp(cfgDefault("PetsPerCoin", 1), 1, PetCountAtStart),
	Decimals = 1,
	Callback = function(Value)
		setCfg("PetsPerCoin", math.floor(Value))
	end
})

FarmSettings:Toggle({
	Name = "Send extra pets",
	Tooltip = "Free pets (when coins are fewer than pets) join already taken coins instead of standing idle",
	Flag = "FarmJoinExtra",
	Default = cfgDefault("JoinExtraPets", true) and true or false,
	Callback = function(Value)
		setCfg("JoinExtraPets", Value and true or false)
	end
})

-- Максимум слайдера только РАСТЁТ вместе с экипировкой. Выбранное значение никогда не подрезаем:
-- при смене мира счётчик петов временно падает, а AutoFarm сам берёт math.min(#pets, PetsPerCoin).
-- Библиотека GUI может называть метод по-разному, поэтому пробуем несколько вариантов.
local function setSliderMax(slider, max)
	if not slider then return false end
	for _, method in ipairs({ "SetMax", "UpdateMax", "SetMaximum", "SetMaxValue" }) do
		local fn = slider[method]
		if type(fn) == "function" then
			if pcall(fn, slider, max) then return true end
		end
	end
	for _, method in ipairs({ "SetRange", "UpdateRange" }) do
		local fn = slider[method]
		if type(fn) == "function" then
			if pcall(fn, slider, 1, max) then return true end
		end
	end
	if type(slider) == "table" then
		local ok = pcall(function() slider.Max = max end)
		return ok
	end
	return false
end

local appliedPetMax = PetCountAtStart
local sliderMaxWarned = false
task.spawn(function()
	while alive() do
		task.wait(1)
		local n = math.max(getPetCount(), 2)
		if n > appliedPetMax then
			if setSliderMax(PetsPerCoinSlider, n) then
				appliedPetMax = n
			elseif not sliderMaxWarned then
				sliderMaxWarned = true
			end
		end
	end
end)

FarmSettings:Divider()

-- Скорость
local HitSlider, LoopSlider, DelaySlider, MaxHitsSlider, HitsPerPetSlider

local SPEED_PRESETS = {
	Slow   = { HitInterval = 0.5,  LoopInterval = 0.5,  SendDelay = 0.05, MaxHitsPerTick = 30,  HitsPerPet = 1 },
	Normal = { HitInterval = 0.1,  LoopInterval = 0.1,  SendDelay = 0.01, MaxHitsPerTick = 150, HitsPerPet = 1 },
	Fast   = { HitInterval = 0.05, LoopInterval = 0.05, SendDelay = 0.01, MaxHitsPerTick = 200, HitsPerPet = 2 },
	Turbo  = { HitInterval = 0.05, LoopInterval = 0.05, SendDelay = 0,    MaxHitsPerTick = 300, HitsPerPet = 3 },
}

FarmSettings:Dropdown({
	Name = "Speed preset",
	Tooltip = "Quick speed profile. You can fine-tune below. Turbo may get you rate limited",
	Flag = "FarmSpeedPreset",
	Items = { "Slow", "Normal", "Fast", "Turbo" },
	Default = "Normal",
	Multi = false,
	Callback = function(Value)
		local preset = SPEED_PRESETS[normalize(Value)[1] or ""]
		if not preset then return end
		for key, val in pairs(preset) do setCfg(key, val) end
		-- двигаем слайдеры под пресет
		pcall(function() HitSlider:Set(preset.HitInterval) end)
		pcall(function() LoopSlider:Set(preset.LoopInterval) end)
		pcall(function() DelaySlider:Set(preset.SendDelay) end)
		pcall(function() MaxHitsSlider:Set(preset.MaxHitsPerTick) end)
		pcall(function() HitsPerPetSlider:Set(preset.HitsPerPet) end)
	end
})

HitSlider = FarmSettings:Slider({
	Name = "Hit interval",
	Tooltip = "Pause between pet hits. Lower = faster breaking",
	Flag = "FarmHitInterval",
	Min = 0.05,
	Max = 1,
	Default = math.clamp(cfgDefault("HitInterval", 0.2), 0.05, 1),
	Decimals = 0.05,
	Suffix = " s",
	Callback = function(Value)
		setCfg("HitInterval", Value)
	end
})

LoopSlider = FarmSettings:Slider({
	Name = "Assign interval",
	Tooltip = "How often pets are re-assigned to coins. Lower = pets switch to new coins faster",
	Flag = "FarmLoopInterval",
	Min = 0.05,
	Max = 1,
	Default = math.clamp(cfgDefault("LoopInterval", 0.2), 0.05, 1),
	Decimals = 0.05,
	Suffix = " s",
	Callback = function(Value)
		setCfg("LoopInterval", Value)
	end
})

DelaySlider = FarmSettings:Slider({
	Name = "Send delay",
	Tooltip = "Delay between sending pets to different coins. 0 = all at once",
	Flag = "FarmSendDelay",
	Min = 0,
	Max = 0.2,
	Default = math.clamp(cfgDefault("SendDelay", 0.02), 0, 0.2),
	Decimals = 0.01,
	Suffix = " s",
	Callback = function(Value)
		setCfg("SendDelay", Value)
	end
})

MaxHitsSlider = FarmSettings:Slider({
	Name = "Max hits per tick",
	Tooltip = "Cap on hit requests per tick. Lower it if the game lags or kicks you",
	Flag = "FarmMaxHitsPerTick",
	Min = 10,
	Max = 300,
	Default = math.clamp(cfgDefault("MaxHitsPerTick", 100), 10, 300),
	Decimals = 1,
	Callback = function(Value)
		setCfg("MaxHitsPerTick", math.floor(Value))
	end
})

HitsPerPetSlider = FarmSettings:Slider({
	Name = "Hits per pet",
	Tooltip = "Hit requests per pet each tick. Higher = coins break faster, but Turbo-level values may get you rate limited",
	Flag = "FarmHitsPerPet",
	Min = 1,
	Max = 5,
	Default = math.clamp(cfgDefault("HitsPerPet", 1), 1, 5),
	Decimals = 1,
	Callback = function(Value)
		setCfg("HitsPerPet", math.floor(Value))
	end
})

local FARM_MODES = {
	["Nearest"] = "Nearest",
	["Biggest first"] = "Biggest",
	["Smallest first"] = "Smallest",
	["Hop (test)"] = "Hop",
}

FarmSettings:Dropdown({
	Name = "Farm mode",
	Tooltip = "Nearest = closest coins. Biggest/Smallest first = by coin health. Hop = ALL pets jump together to the next coin every Hop time (pool = equipped pets / Pets per coin coins)",
	Flag = "FarmMode",
	Items = { "Nearest", "Biggest first", "Smallest first", "Hop (test)" },
	Default = "Nearest",
	Multi = false,
	Callback = function(Value)
		local mode = FARM_MODES[normalize(Value)[1] or ""]
		if mode then setCfg("Mode", mode) end
	end
})

FarmSettings:Slider({
	Name = "Hop time",
	Tooltip = "Hop mode: seconds between jumps. Every pet moves to the next coin at the same moment (Assign interval is not used in Hop)",
	Flag = "FarmHopTime",
	Min = 0.05,
	Max = 2,
	Default = math.clamp(cfgDefault("HopTime", 0.3), 0.05, 2),
	Decimals = 0.05,
	Suffix = " s",
	Callback = function(Value)
		setCfg("HopTime", Value)
	end
})

-- ===== FARM SETTINGS (LEGIT) =====
-- Written into _G.PetTools.Config (Legit* keys), read by AutoFarm.lua only while Legit Auto Farm is on.
local LegitSettings = EventPage:Section({
	Name = "Farm Settings (Legit)",
	Description = "Settings for Legit Auto Farm (applies instantly)",
	Side = 2,
	Icon = "https://files.catbox.moe/3giadu.png"
})

local LegitPetsSlider
LegitPetsSlider = LegitSettings:Slider({
	Name = "Pets per coin",
	Tooltip = "How many pets are sent to each coin request",
	Flag = "FarmLegitPetsPerCoin",
	Min = 1,
	Max = PetCountAtStart,
	Default = math.clamp(cfgDefault("LegitPetsPerCoin", 1), 1, PetCountAtStart),
	Decimals = 1,
	Callback = function(Value)
		setCfg("LegitPetsPerCoin", math.floor(Value))
	end
})

LegitSettings:Toggle({
	Name = "Send extra pets",
	Tooltip = "Idle pets (when coins are fewer than pets) join already taken coins",
	Flag = "FarmLegitJoinExtra",
	Default = cfgDefault("LegitJoinExtra", true) and true or false,
	Callback = function(Value)
		setCfg("LegitJoinExtra", Value and true or false)
	end
})

LegitSettings:Slider({
	Name = "Click delay",
	Tooltip = "Pause between two coin requests (randomized by about 20%). Higher = looks more manual, slower farm",
	Flag = "FarmLegitClickDelay",
	Min = 0.1,
	Max = 2,
	Default = math.clamp(cfgDefault("LegitClickDelay", 0.4), 0.1, 2),
	Decimals = 0.05,
	Suffix = " s",
	Callback = function(Value)
		setCfg("LegitClickDelay", Value)
	end
})

local LEGIT_MODES = {
	["Nearest"] = "Nearest",
	["Biggest first"] = "Biggest",
	["Smallest first"] = "Smallest",
}

LegitSettings:Dropdown({
	Name = "Farm mode",
	Tooltip = "Nearest = closest coins. Biggest/Smallest first = by coin health",
	Flag = "FarmLegitMode",
	Items = { "Nearest", "Biggest first", "Smallest first" },
	Default = "Nearest",
	Multi = false,
	Callback = function(Value)
		local mode = LEGIT_MODES[normalize(Value)[1] or ""]
		if mode then setCfg("LegitMode", mode) end
	end
})

LegitSettings:Slider({
	Name = "Hit fallback",
	Tooltip = "If a coin's health has not dropped for this many seconds, pets get hit requests too. 0 = never send hit requests",
	Flag = "FarmLegitFallback",
	Min = 0,
	Max = 10,
	Default = math.clamp(cfgDefault("LegitFallback", 3), 0, 10),
	Decimals = 0.5,
	Suffix = " s",
	Callback = function(Value)
		setCfg("LegitFallback", Value)
	end
})

LegitSettings:Divider()

local LegitEggInfo = LegitSettings:Paragraph({
	Name = "Egg trip",
	Text = "Off"
})

LegitSettings:Slider({
	Name = "Egg trip: farm time",
	Tooltip = "How long to farm coins in the first selected location between egg trips (1 minute to 1 hour)",
	Flag = "LegitEggFarmTime",
	Min = 60,
	Max = 3600,
	Default = math.clamp(cfgDefault("LegitEggFarmTime", 300), 60, 3600),
	Decimals = 1,
	Suffix = " s",
	Callback = function(Value)
		setCfg("LegitEggFarmTime", Value)
	end
})

LegitSettings:Slider({
	Name = "Egg trip: open time",
	Tooltip = "How long to open eggs per trip (1 minute to 10 hours). The trip ends earlier if the coins run out",
	Flag = "LegitEggOpenTime",
	Min = 60,
	Max = 36000,
	Default = math.clamp(cfgDefault("LegitEggOpenTime", 300), 60, 36000),
	Decimals = 1,
	Suffix = " s",
	Callback = function(Value)
		setCfg("LegitEggOpenTime", Value)
	end
})

syncLegitEgg = function(forcedOn)
	local tools = _G.PetTools
	local af = tools and tools.AutoFarm
	if not (af and af.SetLegitEgg) then return end
	local on = Library.Flags["LegitFarm"] and Library.Flags["LegitTeleport"] and true or false
	local et = _G.EggTools
	local egg = normalize(Library.Flags["EggSelected"])[1] or (et and et.GetLearnedEgg and et.GetLearnedEgg())
	local amount = tonumber(normalize(Library.Flags["EggAmount"])[1]) or 1
	af.SetLegitEgg(on, egg, amount)
end

task.spawn(function()
	local last = ""
	while alive() do
		task.wait(1)
		pcall(syncLegitEgg)
		local tools = _G.PetTools
		local af = tools and tools.AutoFarm
		if af and af.GetLegitEggStatus then
			local status, opened = af.GetLegitEggStatus()
			local text = tostring(status) .. "\nOpened: " .. tostring(opened)
			if text ~= last then
				last = text
				pcall(function() LegitEggInfo:SetText(text) end)
			end
		end
	end
end)

local legitAppliedMax = PetCountAtStart
task.spawn(function()
	while alive() do
		task.wait(1)
		local n = math.max(getPetCount(), 2)
		if n > legitAppliedMax and setSliderMax(LegitPetsSlider, n) then
			legitAppliedMax = n
		end
	end
end)

-------------------------Main-----------------------

local MainPage = Window:Page({
	Name = "General",
	Icon = "https://files.catbox.moe/ibf7ki.png",
	Category = MainCat
})

local TeleportSection = MainPage:Section({ Name = "Teleport", Side = 2, Icon = "https://files.catbox.moe/ibf7ki.png" })

local tpSwitching = false
local LegitTeleportToggle
-- Safe Teleport: сама логика (невидимая коробка + ноуклип) лежит в Eggs/EggsOpen.lua и Auto/AutoIndex.lua, тут только флаг
local SafeTeleportToggle = TeleportSection:Toggle({
	Name = "Safe Teleport",
	Tooltip = "Teleports of the scripts (eggs, machines) put you inside an invisible closed box with noclip: you do not touch the game parts and cannot fall out of the box",
	Flag = "SafeTeleport",
	Default = false,
	Callback = function(Value)
		_G.SafeTeleport = Value and true or false
		if Value and not tpSwitching and LegitTeleportToggle and Library.Flags["LegitTeleport"] then
			tpSwitching = true
			pcall(function() LegitTeleportToggle:Set(false) end)
			tpSwitching = false
		end
	end
})

-- Legit Teleport: the scripts do not teleport you, the character only walks by hand (Legit Rank Reward trips, egg trips of Legit Farm).
-- Safe Teleport and Legit Teleport exclude each other: turning one on turns the other off.
LegitTeleportToggle = TeleportSection:Toggle({
	Name = "Legit Teleport",
	Tooltip = "Rank Reward trips and the egg trips of Legit Farm are done like a player: game teleporter, then the character walks. Turns Safe Teleport off",
	Flag = "LegitTeleport",
	Default = false,
	Callback = function(Value)
		_G.LegitTeleport = Value and true or false
		if Value and not tpSwitching and Library.Flags["SafeTeleport"] then
			tpSwitching = true
			pcall(function() SafeTeleportToggle:Set(false) end)
			tpSwitching = false
		end
	end
})

-------------------------Eggs-----------------------
-- Логика лежит в Eggs/EggsOpen.lua (он создаёт _G.EggTools при загрузке)
local EggsCat = Window:Category("Eggs")
local EggsPage = Window:Page({
	Name = "Eggs",
	Icon = "https://files.catbox.moe/5ew30s.png",
	Category = EggsCat
})

local selectedEgg = nil
local selectedAmount = 1

local function getEggItems()
	local tools = _G.EggTools
	return tools and tools.GetEggNames() or {}
end


local EggSection = EggsPage:Section({ Name = "Egg Opener", Side = 1, Icon = "https://files.catbox.moe/5ew30s.png" })

local EggInfo = EggSection:Paragraph({
	Name = "Status",
	Text = "The script finds the egg remote by itself, nothing to do manually."
})

EggSection:Divider()

local EggDropdown = EggSection:Dropdown({
	Name = "Egg",
	Tooltip = "Choose the egg to open",
	Flag = "EggSelected",
	Items = getEggItems(),
	Multi = false,
	Callback = function(Value)
		selectedEgg = normalize(Value)[1]
		local tools = _G.EggTools
		if tools then tools.AutoOpen.Egg = selectedEgg end
	end
})

EggSection:Dropdown({
	Name = "Amount",
	Tooltip = "How many eggs per purchase",
	Flag = "EggAmount",
	Items = { "1", "3", "8" },
	Default = "1",
	Multi = false,
	Callback = function(Value)
		selectedAmount = tonumber(normalize(Value)[1]) or 1
		local tools = _G.EggTools
		if tools then tools.AutoOpen.Amount = selectedAmount end
	end
})

local AutoEggToggle
AutoEggToggle = EggSection:Toggle({
	Name = "Auto Open Eggs",
	Tooltip = "Opens the selected egg repeatedly",
	Flag = "AutoOpenEggs",
	Default = false,
	Callback = function(Value)
		local tools = _G.EggTools
		if not tools then
			Library:Notification({
				Title = "Eggs",
				Description = "EggsOpen.lua not loaded. Check console (F9)",
				Duration = 4
			})
			return
		end

		local auto = tools.AutoOpen

		if Value then
			local egg = selectedEgg or tools.GetLearnedEgg()
			if not egg then
				Library:Notification({
					Title = "Eggs",
					Description = "Select an egg first",
					Duration = 3
				})
				AutoEggToggle:Set(false)
				return
			end
			auto.Stop()
			auto.Amount = selectedAmount
			auto.Afk = false -- AFK + TP lives in the Auto Farm tab
			auto.Start(egg, selectedAmount)
		else
			auto.Stop()
		end
	end
})

-- AutoFarm.lua (Legit: farm + go to egg) switches this toggle when it reaches the egg
_G.SetAutoOpenEggs = function(on) AutoEggToggle:Set(on and true or false) end

EggSection:Button({
	Name = "Teleport to egg",
	Tooltip = "Teleports you next to the selected egg (once). Follows Safe Teleport",
	Callback = function()
		local tools = _G.EggTools
		local egg = selectedEgg or (tools and tools.GetLearnedEgg and tools.GetLearnedEgg())
		if not tools or not egg then
			Library:Notification({
				Title = "Eggs",
				Description = "Select an egg first",
				Duration = 3
			})
			return
		end
		if not tools.TeleportToEgg then
			Library:Notification({
				Title = "Eggs",
				Description = "EggsOpen.lua is outdated (no TeleportToEgg). Update it on GitHub",
				Duration = 4
			})
			return
		end
		task.spawn(function()
			local ok, why = tools.TeleportToEgg(egg)
			Library:Notification({
				Title = "Eggs",
				Description = ok and ("Teleported next to: " .. egg) or ("Failed: " .. tostring(why)),
				Duration = 3
			})
		end)
	end
})

-- Статус и автообновление списка яиц
task.spawn(function()
	local last = table.concat(getEggItems(), "|")
	local ticks = 0
	while alive() do
		task.wait(1)
		ticks += 1
		local tools = _G.EggTools
		if tools then
			local text = (tools.IsLearned and tools.IsLearned())
				and "Remote found"
				or "Remote not found yet (searching automatically...)"
			if tools.AutoOpen.Enabled then
				text = text .. "\nOpened: " .. tostring(tools.AutoOpen.Opened)
			end
			pcall(function() EggInfo:SetText(text) end)

			-- если авто-открытие остановилось само (ошибки) — снимаем переключатель
			if not tools.AutoOpen.Enabled and Library.Flags["AutoOpenEggs"] then
				pcall(function() AutoEggToggle:Set(false) end)
			end

			if ticks % 5 == 0 then
				local items = getEggItems()
				local sig = table.concat(items, "|")
				if sig ~= last and #items > 0 then
					last = sig
					pushItems(EggDropdown, items)
				end
			end
		end
	end
end)

local QuickSection = EggsPage:Section({ Name = "Quick Open", Side = 2, Icon = "https://files.catbox.moe/61a2kb.png" })

QuickSection:Paragraph({
	Name = "Quick Open",
	Text = "No setup needed: repeats the last egg you opened."
})

QuickSection:Divider()

local AutoOpenToggle = QuickSection:Toggle({
    Name = "Just Auto Open",
	Tooltip = "Keeps opening the last egg you opened manually",
    Flag = "AutoOpenLastEgg",
    Default = false,
    Callback = function(Value)
        _G.AutoOpenLastEgg  = Value
    end
})

local NoAnimToggle = QuickSection:Toggle({
	Name = "No Egg Animation",
	Tooltip = "Opens eggs instantly, without the hatch animation",
	Flag = "NoEggAnimation",
	Default = false,
	Callback = function(Value)
		_G.NoEggAnimation = Value

		if Value then
			local tools = _G.EggTools
			if not tools or not tools.IsNoAnimationReady then
				Library:Notification({
					Title = "Eggs",
					Description = "EggsOpen.lua not loaded. Check console (F9)",
					Duration = 4
				})
			elseif not tools.IsNoAnimationReady() then
				Library:Notification({
					Title = "Eggs",
					Description = "Animation hook is not ready yet or failed. Check console (F9)",
					Duration = 4
				})
			end
		end
	end
})

-- Синхронизация галочек Quick Open с переменными.
-- 1) Если конфиг включил галочку при запуске GUI, но Callback не сработал - переменная оставалась false,
--    и приходилось перевключать. Теперь любое изменение флага сразу переносится в переменную.
-- 2) Если скрипт сам выключил переменную (ошибки, нет денег, клавиша X) - галочка тоже снимается.
task.spawn(function()
	local lastFlag, lastAnimFlag = false, false
	local lastG = _G.AutoOpenLastEgg and true or false

	while alive() do
		task.wait(0.5)

		local f = Library.Flags["AutoOpenLastEgg"] and true or false
		if f ~= lastFlag then
			lastFlag = f
			_G.AutoOpenLastEgg = f
			lastG = f
		end

		local g = _G.AutoOpenLastEgg and true or false
		if g ~= lastG then
			lastG = g
			if g ~= f then
				pcall(function() AutoOpenToggle:Set(g) end)
			end
		end

		local a = Library.Flags["NoEggAnimation"] and true or false
		if a ~= lastAnimFlag then
			lastAnimFlag = a
			_G.NoEggAnimation = a
		end
	end
end)

-- PSX Classic leaderboard. BIG Games public API (no auth), board id copied from the site's own request.
-- GET /v1/leaderboards/:id?page&pageSize (max 100) and /:id/players/:userId. The API caches responses for 60s,
-- so polling more often than that can return the same numbers.
local LB = { Board = "PSXRebornEggs", Base = "https://ps99.biggamesapi.io/v1/leaderboards/", Rows = 25, Interval = 20, Top = nil, Ids = {}, Selected = nil }
local LBHttp = game:GetService("HttpService")

-- history of my own score: saved to MeowlLibrary/Leaderboard/<UserId>.json (name, rank, score), drawn by the Chart below
local LBStore = { Dir = Library.Folders.Directory .. "/Leaderboard", Every = 300, Keep = 30 * 86400, Points = {} }   -- point = { unixTime, score, rank }
LBStore.File = LBStore.Dir .. "/" .. LocalPlayer.UserId .. ".json"
local lbFiles = writefile and readfile and isfile and makefolder and isfolder

if lbFiles then
	pcall(function()
		if not isfile(LBStore.File) then return end
		local d = LBHttp:JSONDecode(readfile(LBStore.File))
		if type(d) ~= "table" or type(d.Points) ~= "table" then return end
		for _, p in ipairs(d.Points) do
			if type(p) == "table" and tonumber(p[1]) and tonumber(p[2]) then
				LBStore.Points[#LBStore.Points + 1] = { tonumber(p[1]), tonumber(p[2]), tonumber(p[3]) }
			end
		end
	end)
end

local function lbSave()
	if not lbFiles then return end
	pcall(function()
		if not isfolder(Library.Folders.Directory) then makefolder(Library.Folders.Directory) end
		if not isfolder(LBStore.Dir) then makefolder(LBStore.Dir) end
		writefile(LBStore.File, LBHttp:JSONEncode({
			Name = LocalPlayer.Name, DisplayName = LocalPlayer.DisplayName, UserId = LocalPlayer.UserId,
			Board = LB.Board, Points = LBStore.Points
		}))
	end)
end

local LBSection = EggsPage:Section({ Name = "PSX Leaderboard", Side = 2, Icon = "https://files.catbox.moe/61a2kb.png" })
local LBMe = LBSection:Paragraph({ Name = LocalPlayer.Name .. " (you)", Text = "-" })
local LBProgress = LBSection:Paragraph({ Name = "Progress", Text = "-" })
-- needs the Chart element in library.lua; without it the history is still saved to the file
local LBChart = LBSection.Chart and LBSection:Chart({
	Name = LocalPlayer.Name .. " - score",
	Flag = "LbChartRange",
	Height = 120,
	Default = "24H",
	MaxStored = 10000,
	Points = LBStore.Points
}) or nil
local LBTop = LBSection:Paragraph({ Name = "Top", Text = "-" })

local function lbGet(path)
	local ok, body = pcall(function() return game:HttpGet(LB.Base .. path) end)
	if not ok then return nil end
	local okJ, json = pcall(LBHttp.JSONDecode, LBHttp, body)
	if not okJ or type(json) ~= "table" or json.status ~= "ok" then return nil end
	return json.data
end

local function lbNum(n)
	local s = tostring(math.floor(tonumber(n) or 0))
	local r = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (r:gsub("^,", ""))
end

local function lbSet(paragraph, text)
	pcall(function() paragraph:SetText(text) end)
end

-- "#rank - score" for a UserID; withGap adds how much is needed to pass the player above
local function lbPlayerText(userId, withGap)
	local data = lbGet(LB.Board .. "/players/" .. userId)
	local entry = data and data.entry
	if not entry then return "Not in the top 10,000 (or request failed)" end
	local text = "#" .. entry.Rank .. "  -  " .. lbNum(entry.Value)
	if withGap and entry.Rank > 1 then
		-- pageSize 1 + page = rank-1 gives exactly the row above
		local above = lbGet(LB.Board .. "?page=" .. (entry.Rank - 1) .. "&pageSize=1")
		local row = above and above.entries and above.entries[1]
		if row then text = text .. "\nTo pass #" .. row.Rank .. ": " .. lbNum(row.Value - entry.Value + 1) end
	end
	return text, entry
end

-- progress over a period: baseline = last saved point at or before (now - secs); if tracking is younger, the first saved point
local function lbBaseline(secs)
	local pts = LBStore.Points
	if #pts == 0 then return nil end
	local cut = os.time() - secs
	for i = #pts, 1, -1 do
		if pts[i][1] <= cut then return pts[i], false end
	end
	return pts[1], true
end

local function lbSpan(s)
	if s < 3600 then return math.floor(s / 60) .. " min" end
	if s < 172800 then return string.format("%.1f h", s / 3600) end
	return string.format("%.1f d", s / 86400)
end

local function lbSigned(n)
	return (n > 0 and "+" or n < 0 and "-" or "") .. lbNum(math.abs(n))
end

local function lbProgressText(rank, value)
	local lines = {}
	for _, p in ipairs({ { "24h", 86400 }, { "7d", 604800 } }) do
		local base, partial = lbBaseline(p[2])
		local age = base and os.time() - base[1] or 0
		if base and age >= 60 then
			local moved = (base[3] or rank) - rank
			local note = (partial or age > p[2] * 1.25) and ("  (" .. lbSpan(age) .. " of data)") or ""
			lines[#lines + 1] = string.format("%s: %s pts  |  rank %s%s", p[1], lbSigned(value - base[2]),
				moved > 0 and ("up " .. moved) or moved < 0 and ("down " .. -moved) or "same", note)
		else
			lines[#lines + 1] = p[1] .. ": collecting data..."
		end
	end
	return table.concat(lines, "\n")
end

-- one saved point per LBStore.Every sec (rank + score), old points (> LBStore.Keep) are dropped
local function lbRecord(rank, value)
	local now = os.time()
	local last = LBStore.Points[#LBStore.Points]
	if last and now - last[1] < LBStore.Every then return end
	LBStore.Points[#LBStore.Points + 1] = { now, value, rank }
	local cut = now - LBStore.Keep
	while LBStore.Points[1] and LBStore.Points[1][1] < cut do table.remove(LBStore.Points, 1) end
	lbSave()
	if LBChart then pcall(function() LBChart:AddPoint(value, now) end) end
end

local function lbTrack(entry)
	local value, rank = tonumber(entry.Value), tonumber(entry.Rank)
	if not (value and rank) then return end
	lbRecord(rank, value)
	lbSet(LBProgress, lbProgressText(rank, value))
end

local function lbUserIdByName(name)
	local key = name:lower()
	if LB.Ids[key] then return LB.Ids[key] end
	local ok, id = pcall(function() return Players:GetUserIdFromNameAsync(name) end)
	if ok and id then
		LB.Ids[key] = id
		return id
	end
	return nil
end

local function lbUpdateTop()
	local top = lbGet(LB.Board .. "?page=1&pageSize=" .. LB.Rows)
	if not (top and type(top.entries) == "table") then
		lbSet(LBTop, "Request failed")
		return
	end
	local lines = {}
	for _, e in ipairs(top.entries) do
		local nm = e.DisplayName or e.Name or tostring(e.UserID)
		lines[#lines + 1] = string.format("#%d  %s  -  %s%s", e.Rank, nm, lbNum(e.Value), e.UserID == LocalPlayer.UserId and "  <" or "")
	end
	lbSet(LBTop, table.concat(lines, "\n"))
end

local function lbUpdateMe()
	local text, entry = lbPlayerText(LocalPlayer.UserId, true)
	lbSet(LBMe, text)
	if entry then lbTrack(entry) end
end

LBSection:Divider()

LBSection:Textbox({
	Flag = "LbNick",
	Placeholder = "Search nickname",
	Finished = true,
	Callback = function() task.spawn(function() if LB.UpdateFound then LB.UpdateFound() end end) end
})
local LBFound = LBSection:Paragraph({ Name = "Searched player", Text = "-" })

function LB.UpdateFound()
	local name = tostring(Library.Flags["LbNick"] or ""):gsub("%s", "")
	if name == "" then
		lbSet(LBFound, "-")
		return
	end
	local id = lbUserIdByName(name)
	lbSet(LBFound, id and (name .. ": " .. lbPlayerText(id, false)) or "Player not found")
end

LBSection:Divider()

local function lbPlayerNames()
	local names = {}
	for _, p in ipairs(Players:GetPlayers()) do names[#names + 1] = p.Name end
	table.sort(names)
	return names
end

local LBPickedInfo
local LBDropdown = LBSection:Dropdown({
	Name = "Players on server",
	Tooltip = "Pick a player to see his leaderboard score",
	Flag = "LbPlayer",
	Items = lbPlayerNames(),
	Multi = false,
	Callback = function(Value)
		LB.Selected = normalize(Value)[1]
		task.spawn(function() LB.UpdatePicked() end)
	end
})
LBPickedInfo = LBSection:Paragraph({ Name = "Selected player", Text = "-" })

function LB.UpdatePicked()
	if not LB.Selected then
		lbSet(LBPickedInfo, "-")
		return
	end
	local p = Players:FindFirstChild(LB.Selected)
	if not p then
		lbSet(LBPickedInfo, LB.Selected .. ": left the server")
		return
	end
	lbSet(LBPickedInfo, p.Name .. ": " .. lbPlayerText(p.UserId, false))
end

-- one loop: refresh scores every LB.Interval sec, keep the player list in sync every 3 sec
task.spawn(function()
	local sinceScores, sinceList = LB.Interval, 0
	local lastSig = table.concat(lbPlayerNames(), "|")
	local listDirty = false
	while alive() do
		if sinceScores >= LB.Interval then
			sinceScores = 0
			pcall(lbUpdateTop)
			pcall(lbUpdateMe)
			pcall(LB.UpdateFound)
			pcall(LB.UpdatePicked)
		end
		if sinceList >= 3 then
			sinceList = 0
			local names = lbPlayerNames()
			local sig = table.concat(names, "|")
			if sig ~= lastSig then
				lastSig = sig
				listDirty = true
			end
			if listDirty and not LBDropdown.IsOpen then
				listDirty = false
				pushItems(LBDropdown, names)
			end
		end
		task.wait(1)
		sinceScores += 1
		sinceList += 1
	end
end)

-------------------------Home Things-----------------------

local AutoCat = Window:Category("Auto")
-- Auto Machines: отдельная вкладка (Crafting + Enchant)
local MachinesPage = Window:Page({
	Name = "Auto Machines",
	Icon = "https://files.catbox.moe/0rhbrh.png",
	Category = AutoCat
})

local CraftSection = MachinesPage:Section({ Name = "Crafting", Side = 1, Icon = "https://files.catbox.moe/slyp4u.png" })

-- Golden и Rainbow можно включить вместе: каждый крафтит, только пока ты рядом со своей машиной (к ней ведут кнопки TP)
local AutoGoldenToggle, AutoRainbowToggle

-- Телепорт к Enchant / Fuse машине (делает Auto/AutoCrafting.lua, env.__MachineTP: сам ищет нужный мир и встаёт рядом с машиной)
local function userCommand(fn)
	local af = _G.PetTools and _G.PetTools.AutoFarm
	if af and af.NewCommand then af.NewCommand() end
	local epoch = af and af.WalkEpoch and af.WalkEpoch()
	local t0 = os.clock()
	while _G.RankTripBusy and os.clock() - t0 < 20 do task.wait(0.2) end
	while true do
		if epoch and af.WalkEpoch() ~= epoch then return false, "cancelled" end
		local ok, why = fn()
		local busy = why == "busy" or why == "already teleporting" or why == "another teleport is already running"
		if ok or not busy or os.clock() - t0 > 20 then return ok, why end
		task.wait(0.3)
	end
end

local function tpMachine(kind, title)
	local genv = (getgenv and getgenv()) or _G
	local tp = genv.__MachineTP
	if not tp then
		Library:Notification({ Title = title, Description = "AutoCrafting.lua is not loaded", Duration = 3 })
		return
	end
	Library:Notification({ Title = title, Description = "Teleporting...", Duration = 2 })
	task.spawn(function()
		local ok, why = userCommand(function() return tp.go(kind) end)
		Library:Notification({
			Title = title,
			Description = ok and "Teleported next to the machine" or ("Failed: " .. tostring(why)),
			Duration = 5
		})
	end)
end

-- Телепорт к машине по кнопке (крафт идёт только пока ты рядом с машиной)
local function tpToMachine(stateKey, title)
	local genv = (getgenv and getgenv()) or _G
	local st = genv[stateKey]
	if not (st and st.goToMachine) then
		Library:Notification({ Title = title, Description = "Script is not loaded yet", Duration = 3 })
		return
	end
	task.spawn(function()
		local ok, why = userCommand(st.goToMachine)
		Library:Notification({
			Title = title,
			Description = ok and "Teleported next to the machine" or ("Failed: " .. tostring(why)),
			Duration = 4
		})
	end)
end

AutoGoldenToggle = CraftSection:Toggle({
	Name = "Auto Golden",
	Tooltip = "Crafts golden pets while you stand near the Golden Machine (5-6 same pets). Use the TP button to get there",
	Flag = "AutoGoldenCraft",
	Default = false,
	Callback = function(Value)
		_G.AutoGoldenCraft = Value
	end
})

AutoRainbowToggle = CraftSection:Toggle({
	Name = "Auto Rainbow",
	Tooltip = "Crafts rainbow pets while you stand near the Rainbow Machine (6 same golden pets). Use the TP button to get there",
	Flag = "AutoRainbowCraft",
	Default = false,
	Callback = function(Value)
		_G.AutoRainbowCraft = Value
	end
})

local AutoDarkMatterToggle = CraftSection:Toggle({
	Name = "Auto Dark Matter",
	Tooltip = "Collects ready Dark Matter pets and returns you to the place you were. Waits while Auto Index or Auto Open Eggs is running",
	Flag = "AutoDarkMatter",
	Default = false,
	Callback = function(Value)
		_G.AutoDarkMatter = Value and true or false
	end
})

_G.AutoFusePets = _G.AutoFusePets or 3

CraftSection:Toggle({
	Name = "Auto Fuse",
	Tooltip = "Fuses identical pets (same pet, same version, any power) into one, in groups of the size set on the slider below. If you have fewer identical pets than that, nothing is fused. Fuse DESTROYS the pets you put in. With Auto Craft on, it runs right after Golden (and leaves the pets Rainbow / Dark Matter still need)",
	Flag = "AutoFuse",
	Default = false,
	Callback = function(Value)
		_G.AutoFuse = Value and true or false
	end
})

CraftSection:Button({
	Name = "TP to Golden Machine",
	Tooltip = "Teleports you next to the Golden Machine (to its world first if needed). Crafting works only while you are near it",
	Callback = function() tpToMachine("__AutoGolden", "Golden Machine") end
})

CraftSection:Button({
	Name = "TP to Rainbow Machine",
	Tooltip = "Teleports you next to the Rainbow Machine (to its world first if needed). Crafting works only while you are near it",
	Callback = function() tpToMachine("__AutoRainbow", "Rainbow Machine") end
})

CraftSection:Button({
	Name = "TP to Fuse Machine",
	Tooltip = "Teleports you next to the Fuse Pets machine (finds its world automatically)",
	Callback = function() tpMachine("fuse", "Fuse Machine") end
})

CraftSection:Button({
	Name = "TP to Dark Matter Machine",
	Tooltip = "Teleports you to the world with the Dark Matter machine, then next to it (no return)",
	Callback = function()
		local genv = (getgenv and getgenv()) or _G
		local st = genv.__AutoDarkMatter
		if not (st and st.goToMachine) then
			Library:Notification({ Title = "Dark Matter", Description = "AutoDarkMatter.lua not loaded. Check console (F9)", Duration = 4 })
			return
		end
		Library:Notification({ Title = "Dark Matter", Description = "Teleporting...", Duration = 2 })
		task.spawn(function()
			local ok, why = userCommand(st.goToMachine)
			Library:Notification({
				Title = "Dark Matter",
				Description = ok and "Teleported next to the Dark Matter Machine" or ("Failed: " .. tostring(why)),
				Duration = 5
			})
		end)
	end
})

_G.AutoGoldenPets = _G.AutoGoldenPets or 6
_G.AutoRainbowPets = _G.AutoRainbowPets or 6
_G.AutoDarkMatterPets = _G.AutoDarkMatterPets or 6

CraftSection:Slider({
	Name = "Golden pets per craft",
	Tooltip = "How many pets to put into one Golden craft",
	Flag = "AutoGoldenPets",
	Min = 1,
	Max = 6,
	Default = 6,
	Decimals = 1,
	Callback = function(Value)
		_G.AutoGoldenPets = Value
	end
})

CraftSection:Slider({
	Name = "Rainbow pets per craft",
	Tooltip = "How many golden pets to put into one Rainbow craft",
	Flag = "AutoRainbowPets",
	Min = 1,
	Max = 6,
	Default = 6,
	Decimals = 1,
	Callback = function(Value)
		_G.AutoRainbowPets = Value
	end
})

CraftSection:Slider({
	Name = "Dark Matter pets per craft",
	Tooltip = "How many identical Rainbow pets to put into one Dark Matter craft (1-6). Groups with fewer pets are skipped",
	Flag = "AutoDarkMatterPets",
	Min = 1,
	Max = 6,
	Default = 6,
	Decimals = 1,
	Callback = function(Value)
		_G.AutoDarkMatterPets = Value
	end
})

CraftSection:Slider({
	Name = "Pets per Fuse",
	Tooltip = "How many identical pets to put into one Fuse (the game allows 3 to 12). Groups with fewer pets are skipped",
	Flag = "AutoFusePets",
	Min = 3,
	Max = 12,
	Default = 3,
	Decimals = 1,
	Callback = function(Value)
		_G.AutoFusePets = Value
	end
})

-- Синхронизация тогглов с переменными
-- (переменные могут меняться клавишами Z / X внутри скриптов крафта)
-- Тоггл меняем ТОЛЬКО если переменную изменил сам скрипт, а не по сравнению с Library.Flags
task.spawn(function()
	local lastG = _G.AutoGoldenCraft and true or false
	local lastR = _G.AutoRainbowCraft and true or false

	while alive() do
		task.wait(1)

		local g = _G.AutoGoldenCraft and true or false
		if g ~= lastG then
			lastG = g
			pcall(function() AutoGoldenToggle:Set(g) end)
		end

		local r = _G.AutoRainbowCraft and true or false
		if r ~= lastR then
			lastR = r
			pcall(function() AutoRainbowToggle:Set(r) end)
		end
	end
end)

-- Auto Craft по числу петов в инвентаре (логика в Auto/AutoMachines.lua)
CraftSection:Divider()

_G.AutoCraftByInventory = _G.AutoCraftByInventory or false
_G.AutoCraftPetCount = _G.AutoCraftPetCount or 500

local AutoCraftByInvToggle = CraftSection:Toggle({
	Name = "Auto Craft at selected pet count",
	Tooltip = "As soon as you have the number of pets set on the slider below, you are teleported to every machine switched on above (Golden -> Fuse -> Rainbow -> Dark Matter, switched-off ones are skipped), it crafts there, and then you are teleported back to the same world and spot. Does not wait for Safe Teleport. With Legit Teleport on, the game teleporter is used (nearest area to each machine), you walk to the machine by hand, one craft every 3 seconds, then teleporter back and walk to the same spot. No need to press the TP buttons. While this is on, the toggles above only choose which machines to use",
	Flag = "AutoCraftByInventory",
	Default = false,
	Callback = function(Value)
		_G.AutoCraftByInventory = Value and true or false
	end
})

CraftSection:Slider({
	Name = "Pets needed to start crafting",
	Tooltip = "Auto Craft starts when you have exactly this many pets or more",
	Flag = "AutoCraftPetCount",
	Min = 100,
	Max = 1000,
	Default = 500,
	Decimals = 10,
	Callback = function(Value)
		_G.AutoCraftPetCount = Value
	end
})

local AutoCraftInfo = CraftSection:Paragraph({
	Name = "Auto Craft status",
	Text = "-"
})

local DarkMatterInfo = CraftSection:Paragraph({
	Name = "Auto Dark Matter",
	Text = "When a pet in the Dark Matter machine is ready: remembers where you stand, teleports to the machine, collects, goes back to your world and puts you on the same spot."
})

-- статус машины в GUI + синхронизация тоггла с переменной (_G.AutoDarkMatter можно менять из консоли)
task.spawn(function()
	local genv = (getgenv and getgenv()) or _G
	local lastOn = _G.AutoDarkMatter and true or false
	local lastText, lastCraftText
	while alive() do
		task.wait(1)
		local st = genv.__AutoDarkMatter
		if st and st.GetStatus then
			local text = tostring(st.GetStatus())
			if text ~= lastText then
				lastText = text
				pcall(function() DarkMatterInfo:SetText(text) end)
			end
		end
		if st and st.GetAutoCraftStatus then
			local ct = tostring(st.GetAutoCraftStatus())
			if ct ~= lastCraftText then
				lastCraftText = ct
				pcall(function() AutoCraftInfo:SetText(ct) end)
			end
		end

		local on = _G.AutoDarkMatter and true or false
		if on ~= lastOn then
			lastOn = on
			pcall(function() AutoDarkMatterToggle:Set(on) end)
		end
	end
end)

-- Auto Index: отдельная вкладка
local IndexPage = Window:Page({
	Name = "Auto Index",
	Icon = "https://files.catbox.moe/qzxx7p.png",
	Category = AutoCat
})

local IndexSection = IndexPage:Section({ Name = "Index", Side = 1, Icon = "https://files.catbox.moe/k9woxe.png" })

local IndexInfo = IndexSection:Paragraph({
	Name = "Status",
	Text = "-"
})

IndexSection:Divider()

local AutoIndexToggle = IndexSection:Toggle({
	Name = "Auto Index",
	Tooltip = "Hatches and crafts pets to complete your index",
	Flag = "AutoIndex",
	Default = false,
	Callback = function(Value)
		_G.AutoIndexFarm  = Value
	end
})

-- Функции AutoIndex.lua обращаются к модулям игры, после этого поток может потерять доступ к GUI
-- ("lacking capability Plugin"). Поэтому вызываем их в отдельном потоке и забираем только результат.
local function isolated(fn)
	local res
	task.spawn(function()
		res = table.pack(pcall(fn))
	end)
	while not res do task.wait() end
	return table.unpack(res, 1, res.n)
end

-- Dark Matter machine (слева, сразу под кнопкой): какие петы сейчас в машине и сколько минут до каждого
do
local IdxDM = IndexPage:Section({ Name = "Dark Matter machine", Side = 1, Icon = "https://files.catbox.moe/5u8pwe.png" })
local dmInfo = IdxDM:Paragraph({ Name = "Pets in the machine", Text = "-" })

-- Plan (справа сверху): что скрипт делает сейчас, кого собирает дальше и последние действия
local IdxPlan = IndexPage:Section({ Name = "Plan", Side = 2, Icon = "https://files.catbox.moe/8rtovs.png" })
local planNow = IdxPlan:Paragraph({ Name = "Doing now", Text = "-" })
local planNext = IdxPlan:Paragraph({ Name = "Next up", Text = "-" })
local planLog = IdxPlan:Paragraph({ Name = "Recent actions", Text = "-" })

task.spawn(function()
	local genv = (getgenv and getgenv()) or _G
	while alive() do
		task.wait(1)
		local okU, errU = pcall(function()
		local s = genv.__IndexFarm2

		-- список машины
		local text
		if not s then
			text = "AutoIndex.lua not loaded. Check console (F9)"
		elseif type(s.dmList) ~= "function" then
			text = "AutoIndex.lua is outdated (no Dark Matter list). Update it on GitHub"
		else
			local ok, list = isolated(s.dmList)
			if not ok or type(list) ~= "table" then
				text = "Could not read the machine queue: " .. tostring(list)
			elseif #list == 0 then
				text = "The machine is empty"
			else
				local ready = 0
				for _, p in ipairs(list) do
					if p.ready then ready += 1 end
				end
				local lines = { "In the machine: " .. #list .. (ready > 0 and (", ready: " .. ready) or "") }
				for i, p in ipairs(list) do
					if i > 20 then
						lines[#lines + 1] = "... +" .. (#list - 20) .. " more"
						break
					end
					local who = p.mine and "script" or "yours"
					if p.ready then
						lines[#lines + 1] = string.format("%d. %s - READY (%s)", i, p.name, who)
					else
						lines[#lines + 1] = string.format("%d. %s - %d min (%s) (%s)", i, p.name, math.ceil(p.left / 60), p.text, who)
					end
				end
				text = table.concat(lines, "\n")
			end
		end
		pcall(function() dmInfo:SetText(text) end)

		-- план
		local nowT, nextT, logT = "-", "-", "-"
		if s and type(s.plan) ~= "function" then
			nowT = "AutoIndex.lua is outdated (no plan). Update it on GitHub"
		elseif s then
			local ok, plan = isolated(s.plan)
			if ok and type(plan) == "table" then
				local cur = plan.current
				if cur then
					local l = {
						string.format("%s (%s)", tostring(cur.name), tostring(cur.variant)),
					}
					if cur.egg then
						l[#l + 1] = string.format("Egg: %s, chance %s%%", tostring(cur.egg), string.format("%.4g", (tonumber(cur.chance) or 0) * 100))
					end
					if cur.steps and #cur.steps > 0 then
						local parts = {}
						for i = #cur.steps, 1, -1 do parts[#parts + 1] = cur.steps[i] end
						l[#l + 1] = table.concat(parts, "  >  ")
					end
					if s.status then l[#l + 1] = "Now: " .. tostring(s.status) end
					nowT = table.concat(l, "\n")
				else
					nowT = s.status and tostring(s.status) or "Idle (Auto Index is not running)"
				end

				if plan.queue and #plan.queue > 0 then
					local l = {}
					for i, q in ipairs(plan.queue) do
						local need = (tonumber(q.need) or 0) > 0 and ("need " .. q.need) or "ready to craft"
						l[#l + 1] = string.format("%d. %s (%s), %s", i, tostring(q.name), tostring(q.variant), need)
					end
					nextT = table.concat(l, "\n")
				end

				if plan.log and #plan.log > 0 then
					local l = {}
					for i = #plan.log, 1, -1 do
						local e = plan.log[i]
						l[#l + 1] = string.format("[%s] %s%s", tostring(e.at), tostring(e.text), (e.count or 1) > 1 and (" (x" .. e.count .. ")") or "")
					end
					logT = table.concat(l, "\n")
				end
			else
				nowT = "Plan error: " .. tostring(plan)
				if s.status then nowT = nowT .. "\n" .. tostring(s.status) end
			end
		end
		pcall(function() planNow:SetText(nowT) end)
		pcall(function() planNext:SetText(nextT) end)
		pcall(function() planLog:SetText(logT) end)
		end)
		if not okU then
			pcall(function() dmInfo:SetText("GUI error: " .. tostring(errU)) end)
			pcall(function() planNow:SetText("GUI error: " .. tostring(errU)) end)
		end
	end
end)
end

-- Статус Auto Index: какие Remote нужно выучить (learn) + что скрипт делает сейчас.
-- Данные берём из состояния AutoIndex.lua (getgenv().__IndexFarm2)
local function remoteLearned(r)
	return typeof(r) == "Instance" and r.Parent ~= nil
end

task.spawn(function()
	local genv = (getgenv and getgenv()) or _G
	local lastOn = _G.AutoIndexFarm and true or false

	while alive() do
		task.wait(1)

		local lines = {}
		local okS, errS = pcall(function()
		local s = genv.__IndexFarm2

		if not s then
			lines[1] = "AutoIndex.lua not loaded. Check console (F9)"
		else
			lines[#lines + 1] = "Now: " .. tostring(s.status or "Idle")

			if type(s.indexProgress) == "function" then
				local ok, cur, total = isolated(s.indexProgress)
				if ok and cur and total then
					lines[#lines + 1] = "Index: " .. cur .. "/" .. total .. " pets"
				end
			end

			if s.invText then lines[#lines + 1] = "Inventory: " .. s.invText end

			local needs = s.needs or {}
			local function row(label, learned, hint)
				lines[#lines + 1] = label .. ": " .. (learned and "learned" or ("NOT learned - " .. hint))
			end

			row("Eggs", remoteLearned(s.eggRemote), "open any egg manually once")
			if needs.delete then
				row("Delete", remoteLearned(s.deleteRemote), "delete one pet manually")
			end
			if needs.golden then
				row("Golden", remoteLearned(s.goldRemote), "do one Golden craft manually")
			end
			if needs.rainbow then
				row("Rainbow", remoteLearned(s.rainbowRemote), "do one Rainbow craft manually")
			end
			if needs.coin then
				row("Coins", remoteLearned(s.coinRF) and remoteLearned(s.coinRE), "click any coin once")
			end
			if needs.darkmatter and type(s.dmInfo) == "function" then
				local okD, info = isolated(s.dmInfo)
				if okD and info then lines[#lines + 1] = info end
			end
		end

		end)
		if not okS then
			lines[#lines + 1] = "GUI error: " .. tostring(errS)
		end
		pcall(function() IndexInfo:SetText(table.concat(lines, "\n")) end)

		-- если фарм остановился сам (клавиша X, движение, конец целей) - выключаем тоггл
		local on = _G.AutoIndexFarm and true or false
		if on ~= lastOn then
			lastOn = on
			pcall(function() AutoIndexToggle:Set(on) end)
		end
	end
end)

-------------------------Index settings-----------------------
-- Всё пишется в _G.IndexCfg: AutoIndex.lua подхватывает изменения сам, на лету (перезапуск не нужен).
_G.IndexCfg = _G.IndexCfg or {}
local IndexCfg = _G.IndexCfg
IndexCfg.Variants = IndexCfg.Variants or { true, true, true }

local function idxBump()
	IndexCfg._v = (IndexCfg._v or 0) + 1
end

local function idxSet(key, value)
	IndexCfg[key] = value
	idxBump()
end

local function idxVariant(i, value)
	IndexCfg.Variants[i] = value and true or false
	idxBump()
end

-- Egg choice управляет и выбором яйца для пета, и порядком целей:
--   Best chance  = яйцо с лучшим шансом на пета, сначала самые лёгкие петы
--   Cheapest egg = самое дешёвое яйцо, сначала цели с дешёвыми яйцами
--   Any          = петы в случайном порядке
local IDX_EGG_CHOICE = {
	["Best chance"]  = { priority = "easy",   egg = "chance" },
	["Cheapest egg"] = { priority = "cheap",  egg = "cheap"  },
	["Any"]          = { priority = "random", egg = "chance" },
	["World by world"] = { priority = "order", egg = "order" },
}

local function idxApplyEggChoice(label)
	local c = IDX_EGG_CHOICE[label]
	if not c then return false end
	IndexCfg.Priority = c.priority
	IndexCfg.EggMode = c.egg
	idxBump()
	return true
end

-- редкости берём из игры (AutoIndex.lua их собрал), если не вышло - стандартный набор
local function idxRarities()
	local genv = (getgenv and getgenv()) or _G
	local s = genv.__IndexFarm2
	if s and type(s.rarities) == "table" and #s.rarities > 0 then
		return s.rarities
	end
	return { "Basic", "Rare", "Epic", "Legendary", "Mythical", "Secret" }
end

-- старые настройки редкостей (из прошлой версии GUI) сбрасываем: этих списков в GUI больше нет
IndexCfg.OnlyRarities = {}
IndexCfg.SkipRarities = {}
-- старые настройки, которых больше нет в GUI
IndexCfg.DeleteDarkMatter, IndexCfg.GoldenPets, IndexCfg.RainbowPets = true, 6, 6
idxBump()

do
	local genv = (getgenv and getgenv()) or _G
	local s = genv.__IndexFarm2
	if s and not s.hasCfg then
		pcall(function()
			Library:Notification({
				Title = "Auto Index",
				Description = "AutoIndex.lua is outdated (no settings support). Update it on GitHub",
				Duration = 6
			})
		end)
	end
end

local IDX_ICON = "https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Icons/index.png"

-- сюда складываем элементы GUI, чтобы пресеты могли двигать ползунки и тогглы
local ctl = {}

-- ===== ПРЕСЕТЫ =====
local PRESET_ORDER = { "Balanced", "Budget", "Rare Hunter", "Normals Only", "Golden & Rainbow", "AFK Saver" }

local PRESETS = {
	["Balanced"] = {
		desc = "Default. Easiest pets first, best-chance eggs, any price, everything on.",
		egg = "Best chance", price = 100, minC = 0, maxC = 100, maxEggs = 3000,
		normal = true, golden = true, rainbow = true, farm = true, stop = true,
	},
	["Budget"] = {
		desc = "Cheapest eggs only, and only eggs up to 10% of your coins. Gentle on your balance, no coin farming.",
		egg = "Cheapest egg", price = 10, minC = 0, maxC = 100, maxEggs = 3000,
		normal = true, golden = true, rainbow = true, farm = false, stop = true,
	},
	["Rare Hunter"] = {
		desc = "Only drops with 1% chance or lower and no limit on eggs per pet. Slow, but goes for the hard ones.",
		egg = "Best chance", price = 100, minC = 0, maxC = 1, maxEggs = 100000,
		normal = true, golden = true, rainbow = true, farm = true, stop = true,
	},
	["Normals Only"] = {
		desc = "Hatches normal pets only. No Golden or Rainbow crafting. Simple and fast.",
		egg = "Best chance", price = 100, minC = 0, maxC = 100, maxEggs = 1500,
		normal = true, golden = false, rainbow = false, farm = true, stop = true,
	},
	["Golden & Rainbow"] = {
		desc = "Focus on Golden and Rainbow pets. Normal pets are hatched only as craft material.",
		egg = "Best chance", price = 100, minC = 0, maxC = 100, maxEggs = 3000,
		normal = false, golden = true, rainbow = true, farm = true, stop = true,
	},
	["AFK Saver"] = {
		desc = "For leaving it running: random order, eggs up to 25% of your coins, keeps going if the character moves.",
		egg = "Any", price = 25, minC = 0, maxC = 100, maxEggs = 3000,
		normal = true, golden = true, rainbow = true, farm = true, stop = false,
	},
}

local function applyPreset(name)
	local p = PRESETS[name]
	if not p then return end

	-- 1) значения для скрипта
	idxApplyEggChoice(p.egg)
	IndexCfg.MaxPricePct = p.price
	IndexCfg.MinChance = p.minC
	IndexCfg.MaxChance = p.maxC
	IndexCfg.MaxExpectedOpens = p.maxEggs
	IndexCfg.Variants[1], IndexCfg.Variants[2], IndexCfg.Variants[3] = p.normal, p.golden, p.rainbow
	IndexCfg.CurrencyFarm = p.farm
	IndexCfg.StopOnMove = p.stop
	idxBump()

	-- 2) двигаем элементы GUI под пресет
	local function setUi(el, value)
		if el then pcall(function() el:Set(value) end) end
	end
	setUi(ctl.egg, p.egg)
	setUi(ctl.price, p.price)
	setUi(ctl.minC, p.minC)
	setUi(ctl.maxC, p.maxC)
	setUi(ctl.maxEggs, p.maxEggs)
	setUi(ctl.normal, p.normal)
	setUi(ctl.golden, p.golden)
	setUi(ctl.rainbow, p.rainbow)
	setUi(ctl.farm, p.farm)
	setUi(ctl.stop, p.stop)

	-- 3) если Set() вызвал колбэки, они могли записать то же самое; подстрахуемся ещё раз
	idxApplyEggChoice(p.egg)
	IndexCfg.MaxPricePct = p.price
	IndexCfg.MinChance = p.minC
	IndexCfg.MaxChance = p.maxC
	IndexCfg.MaxExpectedOpens = p.maxEggs
	IndexCfg.Variants[1], IndexCfg.Variants[2], IndexCfg.Variants[3] = p.normal, p.golden, p.rainbow
	IndexCfg.CurrencyFarm = p.farm
	IndexCfg.StopOnMove = p.stop
	idxBump()
end

local IdxPresets = IndexPage:Section({ Name = "Presets", Side = 1, Icon = IDX_ICON, Icon = "https://files.catbox.moe/f2cc2b.png" })

local PresetInfo = IdxPresets:Paragraph({
	Name = "Quick setups",
	Text = "Pick a preset to set Eggs and Targets in one tap. You can still change every setting afterwards."
})

IdxPresets:Divider()

IdxPresets:Dropdown({
	Name = "Preset",
	Tooltip = "Balanced, Budget, Rare Hunter, Normals Only, Golden & Rainbow, AFK Saver. Does not touch the Delete pets settings",
	Flag = "IdxPreset",
	Items = PRESET_ORDER,
	Multi = false,
	Callback = function(Value)
		local name = normalize(Value)[1]
		if not (name and PRESETS[name]) then return end
		applyPreset(name)
		pcall(function() PresetInfo:SetText(name .. ": " .. PRESETS[name].desc) end)
	end
})

-- Eggs (левая колонка)
local IdxEggs = IndexPage:Section({ Name = "Eggs", Side = 1, Icon = IDX_ICON })

IdxEggs:Paragraph({
	Name = "Which eggs to open",
	Text = "Changes apply instantly, even while Auto Index is running. Eggs are always opened in the biggest batch your account can."
})

IdxEggs:Divider()

ctl.egg = IdxEggs:Dropdown({
	Name = "Egg choice",
	Tooltip = "Best chance = the egg with the best drop chance for each pet, easiest pets first. Cheapest egg = the cheapest egg, cheap targets first. Any = missing pets in random order. World by world = from the first egg of the first world upwards",
	Flag = "IdxEggChoice",
	Items = { "Best chance", "Cheapest egg", "World by world", "Any" },
	Default = "Best chance",
	Multi = false,
	Callback = function(Value)
		idxApplyEggChoice(normalize(Value)[1] or "")
	end
})

IdxEggs:Dropdown({
	Name = "Don't hatch rarities",
	Tooltip = "Pets of the selected rarities are not targeted. They can still drop by chance. Nothing selected = hatch all",
	Flag = "IdxHatchSkip",
	Items = idxRarities(),
	Multi = true,
	Callback = function(Value) idxSet("HatchSkipRarities", normalize(Value)) end
})

do
	local s = ((getgenv and getgenv()) or _G).__IndexFarm2
	if s and type(s.worlds) == "table" then
		IdxEggs:Dropdown({
			Name = "Skip worlds",
			Tooltip = "Don't hatch eggs from the selected worlds. Nothing selected = all worlds",
			Flag = "IdxSkipWorlds",
			Items = s.worlds,
			Multi = true,
			Callback = function(Value) idxSet("SkipWorlds", normalize(Value)) end
		})
	end
end

IdxEggs:Button({
	Name = "Skip current target",
	Tooltip = "Drop the current pet for good (same as the C key). It won't be picked again until you turn Auto Index off and on",
	Callback = function()
		local s = ((getgenv and getgenv()) or _G).__IndexFarm2
		if s and s.running then s.skipRequested = true end
	end
})

IdxEggs:Slider({
	Name = "Restart if stuck for",
	Tooltip = "If nothing happens for this long, Auto Index restarts itself",
	Flag = "IdxStuckTime",
	Min = 90,
	Max = 600,
	Default = 120,
	Suffix = " s",
	Decimals = 10,
	Callback = function(Value) idxSet("StuckTime", Value) end
})

ctl.price = IdxEggs:Slider({
	Name = "Max egg price",
	Tooltip = "Don't buy eggs that cost more than this share of your coins of that world. 100 = any egg you can afford. 10 = only eggs costing up to a tenth of your balance. Below 100 it also won't farm coins for pricey eggs",
	Flag = "IdxMaxPrice",
	Min = 1,
	Max = 100,
	Default = 100,
	Suffix = " %",
	Decimals = 1,
	Callback = function(Value) idxSet("MaxPricePct", Value) end
})

ctl.minC = IdxEggs:Slider({
	Name = "Min drop chance",
	Tooltip = "Skip eggs where the pet drops less often than this. 0 = any. Higher = only common drops",
	Flag = "IdxMinChance",
	Min = 0,
	Max = 100,
	Default = 0,
	Suffix = " %",
	Decimals = 0.01,
	Callback = function(Value) idxSet("MinChance", Value) end
})

ctl.maxC = IdxEggs:Slider({
	Name = "Max drop chance",
	Tooltip = "Skip eggs where the pet drops more often than this. 100 = any. Lower = only rare drops",
	Flag = "IdxMaxChance",
	Min = 0.01,
	Max = 100,
	Default = 100,
	Suffix = " %",
	Decimals = 0.01,
	Callback = function(Value) idxSet("MaxChance", Value) end
})

ctl.maxEggs = IdxEggs:Slider({
	Name = "Max eggs per pet",
	Tooltip = "Skip pets that need more eggs than this on average. Far right = no limit (for the rarest pets)",
	Flag = "IdxMaxOpens",
	Min = 100,
	Max = 100000,
	Default = 3000,
	Suffix = " eggs",
	Decimals = 100,
	Callback = function(Value) idxSet("MaxExpectedOpens", Value) end
})

ctl.farm = IdxEggs:Toggle({
	Name = "Farm currency when broke",
	Tooltip = "When you can't afford the egg, go to the best area and break coins with your pets",
	Flag = "IdxCurrencyFarm",
	Default = true,
	Callback = function(Value) idxSet("CurrencyFarm", Value) end
})

ctl.stop = IdxEggs:Toggle({
	Name = "Stop when I move",
	Tooltip = "Turn Auto Index off if you walk the character yourself",
	Flag = "IdxStopOnMove",
	Default = true,
	Callback = function(Value) idxSet("StopOnMove", Value) end
})

-- Targets (правая колонка)
local IdxTargets = IndexPage:Section({ Name = "Targets", Side = 2, Icon = IDX_ICON })

IdxTargets:Paragraph({
	Name = "What to collect",
	Text = "Choose which pet types go into your index."
})

IdxTargets:Divider()

ctl.normal = IdxTargets:Toggle({
	Name = "Hatch Normal pets",
	Tooltip = "Hatch normal pets for the index",
	Flag = "IdxVarNormal",
	Default = true,
	Callback = function(Value) idxVariant(1, Value) end
})

ctl.golden = IdxTargets:Toggle({
	Name = "Craft/Hatch Golden pets",
	Tooltip = "Get Golden pets: craft them in the Golden Machine or hatch them from golden eggs",
	Flag = "IdxVarGolden",
	Default = true,
	Callback = function(Value) idxVariant(2, Value) end
})

ctl.rainbow = IdxTargets:Toggle({
	Name = "Craft/Hatch Rainbow pets",
	Tooltip = "Get Rainbow pets: craft them in the Rainbow Machine. Needs a lot of pets",
	Flag = "IdxVarRainbow",
	Default = true,
	Callback = function(Value) idxVariant(3, Value) end
})

-- Dark Matter: rainbow петы -> Dark Matter машина -> Dark Matter пет в индекс (остальные настройки Dark Matter ниже, после ползунков)
do
	ctl.dm = IdxTargets:Toggle({
		Name = "Craft Dark Matter pets",
		Tooltip = "Collects the Dark Matter pets for the index: hatches, crafts Golden -> Rainbow, puts the Rainbow pets into the Dark Matter machine in the Tech world, keeps farming while they cook and collects the ready ones the next time it comes to put new pets in (no extra trips to Tech)",
		Flag = "IdxDarkMatter",
		Default = false,
		Callback = function(Value) idxSet("DarkMatter", Value) end
	})
end

-- Dark Matter: rainbow петы -> Dark Matter машина (мир Tech) -> Dark Matter пет в индекс
do
	ctl.dmFirst = IdxTargets:Toggle({
		Name = "Dark Matter first (cheapest pets)",
		Tooltip = "Dark Matter targets go before everything else, the easiest (cheapest) pets first. The machine cooks in the background while the other targets are farmed. Off = Dark Matter is ranked like any other target",
		Flag = "IdxDarkMatterFirst",
		Default = true,
		Callback = function(Value) idxSet("DarkMatterFirst", Value) end
	})

	ctl.useOwn = IdxTargets:Toggle({
		Name = "Use my existing pets",
		Tooltip = "On: Golden, Rainbow and Dark Matter crafts also use pets already in your inventory. Off: only pets hatched or crafted during this run. Locked and equipped pets are never used",
		Flag = "IdxUseOwnPets",
		Default = true,
		Callback = function(Value) idxSet("UseOwnPets", Value) end
	})

	IdxTargets:Dropdown({
		Name = "Dark Matter: only rarities",
		Tooltip = "Only pets of these rarities are made Dark Matter. Nothing selected = any rarity",
		Flag = "IdxDMRarities",
		Items = idxRarities(),
		Multi = true,
		Callback = function(Value) idxSet("DarkMatterRarities", normalize(Value)) end
	})

end

-- Delete (правая колонка)
local IdxDelete = IndexPage:Section({ Name = "Delete pets", Side = 2, Icon = IDX_ICON, Icon = "https://files.catbox.moe/avb2iy.png" })

IdxDelete:Paragraph({
	Name = "Clean up the inventory",
	Text = "Deletes the pets that dropped from eggs during this run. Pets still needed for the index or crafts, locked, equipped, huge/titanic, Mythic, Event and Exclusive pets are never deleted."
})

IdxDelete:Divider()

IdxDelete:Toggle({
	Name = "Delete dropped pets",
	Tooltip = "Delete every pet that dropped, except the rarities chosen below. Off = nothing is deleted",
	Flag = "IdxDeleteJunk",
	Default = true,
	Callback = function(Value) idxSet("DeleteJunk", Value) end
})

IdxDelete:Dropdown({
	Name = "Keep rarities",
	Tooltip = "Pets of these rarities are never deleted. Until you touch this list, Mythical, Secret, Event and Exclusive are kept. Nothing selected = delete all dropped pets",
	Flag = "IdxKeepRarities",
	Items = idxRarities(),
	Multi = true,
	Callback = function(Value)
		idxSet("KeepRarities", normalize(Value))
	end
})

IdxDelete:Toggle({
	Name = "Keep shiny pets",
	Tooltip = "Never delete shiny pets",
	Flag = "IdxKeepShiny",
	Default = true,
	Callback = function(Value) idxSet("KeepShiny", Value) end
})

IdxDelete:Dropdown({
	Name = "Keep types",
	Tooltip = "These pet types are never deleted (they can still be used for crafting). Select Dark Matter to keep the pets collected from the machine",
	Flag = "IdxKeepTypes",
	Items = { "Normal", "Golden", "Rainbow", "Dark Matter" },
	Multi = true,
	Callback = function(Value) idxSet("KeepTypes", normalize(Value)) end
})

IdxDelete:Textbox({
	Flag = "IdxKeepNames",
	Placeholder = "Keep by name: cat, dragon",
	Finished = true,
	Callback = function(Value) idxSet("KeepNames", Value) end
})

IdxDelete:Slider({
	Name = "Spare craft copies",
	Tooltip = "Extra copies kept on top of what a craft needs",
	Flag = "IdxKeepExtra",
	Min = 0,
	Max = 20,
	Default = 4,
	Decimals = 1,
	Callback = function(Value) idxSet("KeepExtra", Value) end
})

IdxDelete:Slider({
	Name = "Free slots to keep",
	Tooltip = "When free space drops below this (plus one egg batch), junk is deleted. Auto Index stops if even one batch no longer fits",
	Flag = "IdxMinFreeSlots",
	Min = 0,
	Max = 100,
	Default = 5,
	Decimals = 1,
	Callback = function(Value) idxSet("MinFreeSlots", Value) end
})

IdxDelete:Slider({
	Name = "Min pets in inventory",
	Tooltip = "Nothing is deleted if fewer pets than this would remain",
	Flag = "IdxMinPetsLeft",
	Min = 0,
	Max = 200,
	Default = 20,
	Decimals = 1,
	Callback = function(Value) idxSet("MinPetsLeft", Value) end
})

local RewardsSection = MainPage:Section({ Name = "Rewards", Side = 1, Icon = "https://files.catbox.moe/omancx.png" })

RewardsSection:Paragraph({
	Name = "Rewards",
	Text = "Collects Rank and VIP rewards automatically as soon as they are ready."
})

RewardsSection:Divider()

local AutoRankToggle = RewardsSection:Toggle({
	Name = "Auto Rank Reward",
	Tooltip = "Collects the Rank reward every time its cooldown ends. Legit Teleport (General tab) on = game teleporter and walking by hand, otherwise it follows Safe Teleport",
	Flag = "AutoRankReward",
	Default = false,
	Callback = function(Value)
		_G.AutoRankReward = Value
	end
})

local AutoVipToggle = RewardsSection:Toggle({
	Name = "Auto VIP Reward",
	Tooltip = "Collects the VIP reward every time its cooldown ends",
	Flag = "AutoVipReward",
	Default = false,
	Callback = function(Value)
		_G.AutoVipReward = Value
	end
})

RewardsSection:Button({
	Name = "Test Rank Trip",
	Tooltip = "Test: goes to the Rank Reward spot (follows Safe Teleport) and back, timings are printed to the console",
	Callback = function()
		local f = _G.TestRankTrip
		if f then
			task.spawn(userCommand, f)
		else
			Library:Notification({ Title = "Rewards", Description = "AutoRankRewards is not loaded", Duration = 3 })
		end
	end
})

-- Синхронизация: если переменную поменяли из консоли, тоггл тоже переключится
task.spawn(function()
	local lastRank = _G.AutoRankReward and true or false
	local lastVip = _G.AutoVipReward and true or false

	while alive() do
		task.wait(1)

		local rk = _G.AutoRankReward and true or false
		if rk ~= lastRank then
			lastRank = rk
			pcall(function() AutoRankToggle:Set(rk) end)
		end

		local vp = _G.AutoVipReward and true or false
		if vp ~= lastVip then
			lastVip = vp
			pcall(function() AutoVipToggle:Set(vp) end)
		end
	end
end)

local EnchantSection = MachinesPage:Section({ Name = "Enchant", Side = 2, Icon = "https://files.catbox.moe/7s7rnw.png" })

EnchantSection:Paragraph({
	Name = "Auto Enchant",
	Text = "Opens a pet picker: choose up to 3 pets and any enchants, the script enchants them for you."
})

EnchantSection:Divider()

local AutoEnchantToggle = EnchantSection:Button({
	Name = "Auto Enchant",
	Tooltip = "Opens the Auto Enchant window (pick pets and enchants there)",
	Callback = function()
		if not _G.AutoEnchant then
			Library:Notification({
				Title = "Auto Enchant",
				Description = "AutoEnchant.lua not loaded. Check console (F9)",
				Duration = 4
			})
			return
		end
		_G.AutoEnchantGui = true
	end
})

EnchantSection:Button({
	Name = "TP to Enchant Machine",
	Tooltip = "Teleports you next to the Enchant Machine (finds its world automatically)",
	Callback = function() tpMachine("enchant", "Enchant Machine") end
})

-- Синхронизация: окно закрывается крестиком или переменной - тоггл тоже выключается
task.spawn(function()
	local last = _G.AutoEnchantGui and true or false

	while alive() do
		task.wait(0.5)

		local on = _G.AutoEnchantGui and true or false
		if on ~= last then
			last = on
			pcall(function() AutoEnchantToggle:Set(on) end)
		end
	end
end)

-------------------------Misc-----------------------

local GameCat = Window:Category("Game")
local MiscPage = Window:Page({
	Name = "Misc",
	Icon = "https://files.catbox.moe/91samw.png",
	Category = GameCat
})

--Performance--
local OptToggles = {}
local PerfSection = MiscPage:Section({ Name = "Performance", Side = 1, Icon = "https://files.catbox.moe/vrzgdu.png" })

PerfSection:Paragraph({
	Name = "Boost FPS",
	Text = "Turn on only the optimizer parts you need (Coins, Pets, Lighting, World sections) and cap your FPS."
})

PerfSection:Divider()

PerfSection:Toggle({
	Name = "Disable 3D Render",
	Tooltip = "Disables world rendering. Big FPS boost, screen goes black",
	Flag = "Disable3d",
	Default = false,
	Callback = function(Value)
		game:GetService("RunService"):Set3dRenderingEnabled(not Value)
	end
})

PerfSection:Slider({
	Name = "FPS Cap",
	Tooltip = "Frame limit. Press Apply FPS Cap to use it",
	Flag = "FpsCap",
	Min = 25,
	Max = 240,
	Default = 60,
	Suffix = " fps",
	Decimals = 1
})

PerfSection:Button({
	Name = "Apply FPS Cap",
	Tooltip = "Applies the selected FPS cap",
	Callback = function()
		local Value = Library.Flags["FpsCap"]

		if setfpscap then
			setfpscap(Value)

			Library:Notification({
				Title = "Performance",
				Description = "FPS cap set to " .. Value,
				Duration = 3
			})
		else
			Library:Notification({
				Title = "Error",
				Description = "Your executor doesn't support setfpscap",
				Duration = 4
			})
		end
	end
})

PerfSection:Button({
	Name = "Turn all optimizer parts off",
	Tooltip = "Switches off every optimizer checkbox below and restores everything",
	Callback = function()
		if _G.Optimizer then _G.Optimizer.SetAll(false) end
		for _, t in pairs(OptToggles) do
			pcall(function() t:Set(false) end)
		end
	end
})

--Optimizer: Coins / Pets / Lighting / World--
local PerfIcon = "https://files.catbox.moe/vrzgdu.png"

local function OptToggle(section, name, key, tip)
	OptToggles[key] = section:Toggle({
		Name = name,
		Tooltip = tip,
		Flag = "Opt_" .. key,
		Default = false,
		Callback = function(Value)
			if _G.Optimizer then _G.Optimizer.Set(key, Value) end
		end
	})
end

local OptCoins = MiscPage:Section({ Name = "Optimizer: Coins", Side = 1, Icon = PerfIcon })

OptToggle(OptCoins, "Remove far coins", "CoinsFar", "Coins farther than the distance below are taken out of the world and come back when you get close")

OptCoins:Slider({
	Name = "Coin distance",
	Tooltip = "Coins farther than this many studs are removed",
	Flag = "OptCoinDistance",
	Min = 100,
	Max = 3000,
	Default = 999,
	Decimals = 1,
	Suffix = " studs",
	Callback = function(Value)
		if _G.Optimizer then _G.Optimizer.Cfg.CoinDistance = Value end
	end
})

OptToggle(OptCoins, "Coin effects off", "CoinFX", "Removes particles and lights on coins and hit/explosion particles")
OptToggle(OptCoins, "Coin sounds off", "CoinSounds", "Mutes coin hit, chest and destroy sounds")

local OptPets = MiscPage:Section({ Name = "Optimizer: Pets", Side = 1, Icon = PerfIcon })

OptToggle(OptPets, "Hide pets", "HidePets", "Pets become invisible only for you, farming keeps working")
OptToggle(OptPets, "Hide coin selection FX", "PetSelectionFX", "Hides the circle and dotted line that show which coin a pet targets")
OptToggle(OptPets, "Disable pet effects", "PetEffects", "More FPS, but it touches an internal game module. Turn it off if something breaks")

local OptLight = MiscPage:Section({ Name = "Optimizer: Lighting", Side = 2, Icon = PerfIcon })

OptToggle(OptLight, "Simple lighting", "Lighting", "No shadows, fog, Atmosphere, Clouds and post effects")
OptToggle(OptLight, "Simple water & terrain", "Water", "No waves, reflections or terrain decoration")
OptToggle(OptLight, "Lowest graphics quality", "Quality", "Sets render quality to the minimum")

local OptWorld = MiscPage:Section({ Name = "Optimizer: World", Side = 2, Icon = PerfIcon })

OptToggle(OptWorld, "Clean map", "MapClean", "Removes map decorations and hides service folders (cannons, gates, teleports)")
OptToggle(OptWorld, "Hide other players", "HideOthers", "Removes other players' characters")
OptToggle(OptWorld, "Simple materials & textures", "Materials", "SmoothPlastic everywhere, no textures, decals hidden")
OptToggle(OptWorld, "Particles & lights off", "WorldFX", "Disables particles, trails, beams, fire, smoke and lights in the world")
OptToggle(OptWorld, "World GUI off", "WorldGui", "Hides billboards and surface GUIs in the world")
OptToggle(OptWorld, "World sounds off", "WorldSounds", "Mutes all sounds in the world")

--Utility--
local UtilSection = MiscPage:Section({ Name = "Utility", Side = 2, Icon = "https://files.catbox.moe/f8remu.png" })

UtilSection:Paragraph({
	Name = "Tools",
	Text = "Handy extras: stay online, reconnect, inspect remotes."
})

UtilSection:Divider()

UtilSection:Button({
	Name = "Anti AFK",
	Tooltip = "Stops the game from kicking you for being idle",
	Callback = function()
		loadstring(game:HttpGet('https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Misc/AntiAfk.lua'))()
	end
})

UtilSection:Button({
	Name = "Rejoin",
	Tooltip = "Rejoins the game",
	Callback = function()
		loadstring(game:HttpGet('https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Misc/Rejoin.lua'))()
	end
})

UtilSection:Button({
	Name = "Serverhop",
	Tooltip = "Join other server the game",
	Callback = function()
		loadstring(game:HttpGet('https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Misc/Serverhop.lua'))()
	end
})

UtilSection:Button({
	Name = "Remote Spy",
	Tooltip = "Opens Remote Spy to watch remote calls",
	Callback = function()
		loadstring(game:HttpGet('https://raw.githubusercontent.com/Fishka132312/Evade/refs/heads/main/Things/Misc/RemoteSpy.lua'))()
	end
})

-------------------------Custom-----------------------

local CustomCat = Window:Category("Custom")
local CustomPage = Window:Page({
	Name = "Custom",
	Icon = "https://files.catbox.moe/3a0ty0.png",
	Category = CustomCat
})

local CustomSection = CustomPage:Section({ Name = "Teams", Side = 1, Icon = "https://files.catbox.moe/ucuo9v.png" })

CustomSection:Paragraph({
	Name = "Pet Teams",
	Text = "Shows the Teams star in your inventory (bottom bar). Turn off to hide it completely."
})

CustomSection:Divider()

local TeamsToggle = CustomSection:Toggle({
	Name = "Teams",
	Tooltip = "Enable / disable Pet Teams in the inventory",
	Flag = "TeamsEnabled",
	Default = false,
	Callback = function(Value)
		local genv = (getgenv and getgenv()) or _G
		genv.TeamsEnabled = Value and true or false
	end
})

-- Синхронизация: если переменную поменяли из консоли - тоггл тоже переключится
task.spawn(function()
	local genv = (getgenv and getgenv()) or _G
	local last = genv.TeamsEnabled == true
	while alive() do
		task.wait(1)
		local t = genv.TeamsEnabled == true
		if t ~= last then
			last = t
			pcall(function() TeamsToggle:Set(t) end)
		end
	end
end)

local CustomPetsSection = CustomPage:Section({ Name = "Pets & Unlocks", Side = 2, Icon = "https://files.catbox.moe/g8eagk.png" })

CustomPetsSection:Paragraph({
	Name = "Customize",
	Text = "Change how your pets look and unlock extra items (visual, client-side)."
})

CustomPetsSection:Divider()

local PetsChangerToggle = CustomPetsSection:Toggle({
	Name = "Pets Changer",
	Tooltip = "Change your pets to any other pet, works with eggs and gifts too",
	Flag = "PetsChanger",
	Default = false,
	Callback = function(Value)
		_G.PetsChanger = Value
	end
})

CustomPetsSection:Button({
	Name = "Chances",
	Tooltip = "Opens the egg chances panel (luck, Golden / Rainbow / Shiny / Dark Matter %, favourite pet)",
	Callback = function()
		if _G.PetsChancesGui == nil then
			Library:Notification({
				Title = "Chances",
				Description = "PetChanger.lua not loaded. Check console (F9)",
				Duration = 4
			})
			return
		end
		_G.PetsChancesGui = not _G.PetsChancesGui
	end
})

local hoverboardsBusy = false
CustomPetsSection:Button({
	Name = "Unlock Hoverboards",
	Tooltip = "Unlocks all hoverboards on your client",
	Callback = function()
		if hoverboardsBusy then return end
		hoverboardsBusy = true
		task.spawn(function()
			local ok, err = pcall(function()
				loadstring(game:HttpGet('https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Custom/UnlockAllHoverboard.lua'))()
			end)
			Library:Notification({
				Title = "Hoverboards",
				Description = ok and "Hoverboards unlocked" or ("Failed: " .. tostring(err)),
				Duration = 3
			})
			task.wait(2)
			hoverboardsBusy = false
		end)
	end
})

local SettingsCat = Window:Category("Settings")

local UiPage = Library:CreateUiPage(Window)
table.insert(SettingsCat.Elements, UiPage)
local SettingsPage = Library:CreateSettingsPage(Window, KeybindList)
table.insert(SettingsCat.Elements, SettingsPage)
Window:Init()

-- конфиг уже применён (CreateSettingsPage) - даём окну дорисоваться и показываем
task.defer(function()
	task.wait(0.3)
	revealGui()
	task.wait(2)
	farmGuiReady = true
end)

task.defer(function()
	local desc = "All modules loaded"
	if #failedScripts > 0 then
		desc = "Failed to load: " .. table.concat(failedScripts, ", ")
	end
	pcall(function()
		Library:Notification({
			Title = "Pet Sim X",
			Description = desc,
			Duration = 5
		})
	end)
end)
