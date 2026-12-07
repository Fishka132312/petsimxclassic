local Library = loadstring(game:HttpGet("https://raw.githubusercontent.com/Fishka132312/MeowlGui/refs/heads/main/source/library.lua"))() -----ыыыйййцц
local CheatName = "Evade"

local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer

local DEBUG = true -- печатает в F9 что приходит из дропдауна; потом поставь false

local function dprint(...)
	if DEBUG then print("[GUI]", ...) end
end

local scripts = {
  'AutoFarm/AutoCollectOrbsLootBags.lua',
  'AutoFarm/AutoFarm.lua',
  'AutoFarm/FarmStats.lua',
  'Eggs/EggsOpen.lua',
  'Eggs/JustAutoOpen.lua',
  'Auto/AutoGolden.lua',
  'Auto/AutoRainbow.lua',
  'Auto/AutoIndex.lua',
  'Auto/AutoEnchant.lua',
  'Auto/AutoRankRewards.lua',
  'Misc/AntiLag.lua',
  'Misc/AntiLagDa.lua',
  'Custom/Teams.lua',
  'Custom/PetChanger.lua',
}

local baseUrl = 'https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/'
local failedScripts = {}

for i, scriptName in ipairs(scripts) do
    local fullUrl = baseUrl .. scriptName
    
    local success, err = pcall(function()
        local code = game:HttpGet(fullUrl)
        if code then
            loadstring(code)()
        else
            warn("Не удалось получить код для: " .. scriptName)
            table.insert(failedScripts, scriptName)
        end
    end)
    
    if not success then
        warn("Ошибка при загрузке " .. scriptName .. ": " .. tostring(err))
        table.insert(failedScripts, scriptName)
    end
    
    task.wait(0.5)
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
local Window = Library:Window({
    Name = "Pet Sim X",
    SubName = "Meowl Sploit",
    Logo = "https://i.postimg.cc/R09KZw72/Bez-imeni-1.png"
})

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

-- Обновление списка в дропдауне (подбираем метод, который есть у библиотеки)
local function pushItems(dropdown, items)
	for _, method in ipairs({ "Refresh", "SetItems", "SetOptions", "SetValues" }) do
		if type(dropdown[method]) == "function" then
			if pcall(dropdown[method], dropdown, items) then
				dprint("список обновлён методом", method)
				return true
			end
		end
	end
	dprint("у дропдауна нет метода обновления списка")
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

local AutoFarmCat = Window:Category("Event")
local EventPage = Window:Page({
		Name = "Auto Farm",
		Icon = "https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Icons/autofarm.png",
		Category = AutoFarmCat
})

--AutoFarm--
local AutoFarmSection = EventPage:Section({Name = "Auto Farm", Side = 1, Icon = "https://i.postimg.cc/tCDF4BRx/Bez-imeni-1.png"})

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
do
	local waited = 0
	while not _G.PetTools and waited < 4 do
		task.wait(0.25)
		waited += 0.25
	end
end

local selectedLocations = {}

local function getLocationItems()
	local tools = _G.PetTools
	return tools and tools.CoinManager.GetLocationNames() or {}
end

local function getTypeItems()
	local tools = _G.PetTools
	if tools and tools.CoinManager and tools.CoinManager.GetCoinTypes then
		return tools.CoinManager.GetCoinTypes()
	end
	return {}
end

-- Ждём, пока монеты загрузятся: списки локаций и типов должны появиться и 2 сек не меняться (максимум 20 сек)
do
	local waited, stable, last = 0, 0, ""
	while waited < 20 do
		local sig = table.concat(getLocationItems(), "|") .. "##" .. table.concat(getTypeItems(), "|")
		if #getLocationItems() > 0 and sig == last then
			stable += 0.5
			if stable >= 2 then break end
		else
			stable = 0
			last = sig
		end
		task.wait(0.5)
		waited += 0.5
	end
	dprint("локаций на старте:", #getLocationItems(), "| типов монет:", #getTypeItems())
end

local LocationDropdown = AutoFarmSection:Dropdown({
	Name = "Farm Locations",
	Tooltip = "Choose locations for pets farming",
	Flag = "FarmLocations",
	Items = getLocationItems(),
	Multi = true,
	Callback = function(Value)
		if DEBUG then
			dprint("callback:", typeof(Value), Value)
			if type(Value) == "table" then
				for k, v in pairs(Value) do dprint("   ", k, v) end
			end
		end

		selectedLocations = normalize(Value)
		dprint("выбрано:", table.concat(selectedLocations, ", "))

		local tools = _G.PetTools
		if tools and tools.AutoFarm.Enabled and #selectedLocations > 0 then
			tools.AutoFarm.Location = selectedLocations
			applyFarm()
		end
	end
})

if DEBUG then
	for k, v in pairs(LocationDropdown) do dprint("dropdown:", k, typeof(v)) end
end

-- ===== ВЫБОР ТИПОВ МОНЕТ =====
-- Группы монет: Coins, Chests, Safes, Vaults + найденные на карте (Diamonds, Presents, ...).
-- Локации выбираются отдельным списком выше: фарм = выбранные группы в выбранных локациях.
-- Ничего не выбрано = ломаем все группы.
do
	local tools = _G.PetTools
	if not (tools and tools.CoinManager and tools.CoinManager.GetCoinTypes) then
		warn("[GUI] В загруженном AutoFarm.lua нет GetCoinTypes: на GitHub лежит старая версия, залей новую")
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
		selectedTypes = list
		dprint("типы монет:", table.concat(list, ", "))
		local tools = _G.PetTools
		if tools and tools.AutoFarm and tools.AutoFarm.SetCoinTypes then
			tools.AutoFarm.SetCoinTypes(list)
			applyFarm()
		end
	end
})

dprint("Coin Types items:", table.concat(getTypeItems(), ", "))

-- Автообновление списка групп (например, когда на карте появились Presents).
-- Выбор запоминаем и возвращаем обратно после обновления списка.
task.spawn(function()
	local last = table.concat(getTypeItems(), "|")
	while true do
		task.wait(5)
		local items = getTypeItems()
		local sig = table.concat(items, "|")
		if sig ~= last and #items > 0 then
			last = sig
			local keep = table.clone(selectedTypes)
			pushItems(CoinTypeDropdown, items)
			if #keep > 0 then
				pcall(function() CoinTypeDropdown:Set(keep) end)
			end
		end
	end
end)

local PetsFarmToggle = AutoFarmSection:Toggle({
	Name = "Pets Auto Farm",
	Tooltip = "Sends pets to coins in selected locations",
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
			if #selectedLocations == 0 then
				Library:Notification({
					Title = "Pets Farm",
					Description = "Select at least one location",
					Duration = 3
				})
				return
			end
			tools.AutoFarm.Stop()
			tools.AutoFarm.Start(selectedLocations)
		else
			tools.AutoFarm.Stop()
		end
	end
})

-- Автообновление списка локаций
task.spawn(function()
	local last = table.concat(getLocationItems(), "|")
	while true do
		task.wait(5)
		local items = getLocationItems()
		local sig = table.concat(items, "|")
		if sig ~= last and #items > 0 then
			last = sig
			pushItems(LocationDropdown, items)
		end
	end
end)

local CollectSection = EventPage:Section({ Name = "Collect & Stats", Side = 2, Icon = "https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Icons/stats.png" })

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

-- сколько петов сейчас экипировано (ждём, пока они появятся в Workspace.__THINGS.Pets)
local function getPetCount()
	local tools = _G.PetTools
	if tools and tools.GetPetCount then
		local ok, n = pcall(tools.GetPetCount)
		if ok and type(n) == "number" then return n end
	end
	return 0
end

do
	local waited = 0
	while getPetCount() == 0 and waited < 5 do
		task.wait(0.5)
		waited += 0.5
	end
end
-- максимум слайдеров = число петов на старте (минимум 2, чтобы слайдер не вырождался)
local PetCountAtStart = math.max(getPetCount(), 2)
dprint("петов экипировано:", getPetCount())

local FarmSettings = EventPage:Section({
	Name = "Farm Settings",
	Description = "Pets count and speed (applies instantly)",
	Side = 2,
	Icon = "https://i.postimg.cc/tCDF4BRx/Bez-imeni-1.png"
})

local PetsInfo = FarmSettings:Paragraph({
	Name = "Your pets",
	Text = "Equipped pets: " .. getPetCount()
})

task.spawn(function()
	local last = ""
	while true do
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
FarmSettings:Slider({
	Name = "Pets per coin",
	Tooltip = "How many pets go to each coin at first (max = your equipped pets). 1 = every pet takes its own coin",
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

FarmSettings:Slider({
	Name = "Max pets per coin",
	Tooltip = "Limit for extra pets on a single coin",
	Flag = "FarmMaxPetsPerCoin",
	Min = 1,
	Max = PetCountAtStart,
	Default = math.clamp(cfgDefault("MaxPetsPerCoin", 100), 1, PetCountAtStart),
	Decimals = 1,
	Callback = function(Value)
		setCfg("MaxPetsPerCoin", math.floor(Value))
	end
})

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
	Tooltip = "Nearest = closest coins. Biggest/Smallest first = by coin health. Hop = each pet hits a coin briefly, then jumps to the next one",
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
	Tooltip = "Hop mode: seconds a pet hits one coin before jumping to the next. For fast hopping also lower Assign interval",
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

-------------------------Eggs-----------------------
-- Логика лежит в Eggs/EggsOpen.lua (он создаёт _G.EggTools при загрузке)
do
	local waited = 0
	while not _G.EggTools and waited < 4 do
		task.wait(0.25)
		waited += 0.25
	end
end

local EggsCat = Window:Category("Eggs")
local EggsPage = Window:Page({
	Name = "Eggs",
	Icon = "https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Icons/eggs.png",
	Category = EggsCat
})

local selectedEgg = nil
local selectedAmount = 1

local function getEggItems()
	local tools = _G.EggTools
	return tools and tools.GetEggNames() or {}
end

-- Ждём, пока скрипт отсканирует яйца на карте
do
	local waited = 0
	while #getEggItems() == 0 and waited < 10 do
		task.wait(0.5)
		waited += 0.5
	end
	dprint("яиц на старте:", #getEggItems())
end

local EggSection = EggsPage:Section({ Name = "Egg Opener", Side = 1, Icon = "https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Icons/eggs.png" })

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
		dprint("яйцо:", tostring(selectedEgg))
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

EggSection:Slider({
	Name = "Delay",
	Tooltip = "Pause between purchases. Do not set too low",
	Flag = "EggDelay",
	Min = 0.05,
	Max = 2,
	Default = 0.3,
	Decimals = 0.05,
	Suffix = " s",
	Callback = function(Value)
		local tools = _G.EggTools
		if tools then tools.AutoOpen.Delay = Value end
	end
})

EggSection:Toggle({
	Name = "Teleport to egg",
	Tooltip = "Teleports to the egg if you are too far away",
	Flag = "EggTeleport",
	Default = false,
	Callback = function(Value)
		local tools = _G.EggTools
		if tools then tools.AutoOpen.Teleport = Value end
	end
})

EggSection:Toggle({
	Name = "AFK + TP",
	Tooltip = "Remembers where you stand when turned on; hops to the egg only to buy, then returns and waits for the cooldown",
	Flag = "EggAfkTp",
	Default = false,
	Callback = function(Value)
		local tools = _G.EggTools
		if tools then tools.SetAfk(Value) end
	end
})

EggSection:Toggle({
	Name = "Wait animation",
	Tooltip = "Waits for the opening animation before the next purchase",
	Flag = "EggWaitAnim",
	Default = false,
	Callback = function(Value)
		local tools = _G.EggTools
		if tools then tools.AutoOpen.WaitAnimation = Value end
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
			auto.Delay = Library.Flags["EggDelay"] or auto.Delay
			auto.Teleport = Library.Flags["EggTeleport"] and true or false
			auto.Afk = Library.Flags["EggAfkTp"] and true or false
			auto.WaitAnimation = Library.Flags["EggWaitAnim"] and true or false
			auto.Start(egg, selectedAmount)
		else
			auto.Stop()
		end
	end
})

EggSection:Button({
	Name = "Open Once",
	Tooltip = "Buys the selected egg a single time",
	Callback = function()
		local tools = _G.EggTools
		local egg = selectedEgg or (tools and tools.GetLearnedEgg())
		if not tools or not egg then
			Library:Notification({
				Title = "Eggs",
				Description = "Select an egg first",
				Duration = 3
			})
			return
		end
		task.spawn(function()
			local ok, msg = tools.OpenOnce(egg, selectedAmount)
			Library:Notification({
				Title = "Eggs",
				Description = ok and ("Opened: " .. egg) or ("Failed: " .. tostring(msg)),
				Duration = 3
			})
		end)
	end
})

EggSection:Button({
	Name = "Refresh egg list",
	Tooltip = "Rescans eggs on the map",
	Callback = function()
		local tools = _G.EggTools
		if not tools then return end
		task.spawn(function()
			tools.Refresh()
			local items = getEggItems()
			pushItems(EggDropdown, items)
			Library:Notification({
				Title = "Eggs",
				Description = "Found eggs: " .. #items,
				Duration = 3
			})
		end)
	end
})

-- Статус и автообновление списка яиц
task.spawn(function()
	local last = table.concat(getEggItems(), "|")
	local ticks = 0
	while true do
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

local QuickSection = EggsPage:Section({ Name = "Quick Open", Side = 2, Icon = "https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Icons/quick_open.png" })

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


-------------------------Home Things-----------------------

local AutoCat = Window:Category("Auto")
local AutoPage = Window:Page({
	Name = "Auto",
	Icon = "https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Icons/auto.png",
	Category = AutoCat
})

local CraftSection = AutoPage:Section({ Name = "Crafting", Side = 1, Icon = "https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Icons/crafting.png" })

local AutoGoldenToggle = CraftSection:Toggle({
	Name = "Auto Golden",
	Tooltip = "Crafts golden pets in the Golden Machine (5-6 same pets)",
	Flag = "AutoGoldenCraft",
	Default = false,
	Callback = function(Value)
		_G.AutoGoldenCraft = Value
	end
})

local AutoRainbowToggle = CraftSection:Toggle({
	Name = "Auto Rainbow",
	Tooltip = "Crafts rainbow pets in the Rainbow Machine (6 same golden pets)",
	Flag = "AutoRainbowCraft",
	Default = false,
	Callback = function(Value)
		_G.AutoRainbowCraft = Value
	end
})

_G.AutoGoldenPets = _G.AutoGoldenPets or 6
_G.AutoRainbowPets = _G.AutoRainbowPets or 6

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

-- Синхронизация тогглов с переменными
-- (переменные могут меняться клавишами Z / X внутри скриптов крафта)
-- Тоггл меняем ТОЛЬКО если переменную изменил сам скрипт, а не по сравнению с Library.Flags
task.spawn(function()
	local genv = (getgenv and getgenv()) or _G
	local lastG = _G.AutoGoldenCraft and true or false
	local lastR = _G.AutoRainbowCraft and true or false

	while true do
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

local IndexSection = AutoPage:Section({ Name = "Index", Side = 2, Icon = "https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Icons/index.png" })

local IndexInfo = IndexSection:Paragraph({
	Name = "Status",
	Text = "Waiting for AutoIndex.lua..."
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

-- Статус Auto Index: какие Remote нужно выучить (learn) + что скрипт делает сейчас.
-- Данные берём из состояния AutoIndex.lua (getgenv().__IndexFarm2)
local function remoteLearned(r)
	return typeof(r) == "Instance" and r.Parent ~= nil
end

task.spawn(function()
	local genv = (getgenv and getgenv()) or _G
	local lastOn = _G.AutoIndexFarm and true or false

	while true do
		task.wait(1)

		local s = genv.__IndexFarm2
		local lines = {}

		if not s then
			lines[1] = "AutoIndex.lua not loaded. Check console (F9)"
		else
			lines[#lines + 1] = "Now: " .. tostring(s.status or "Idle")

			if type(s.indexProgress) == "function" then
				local ok, cur, total = pcall(s.indexProgress)
				if ok and cur and total then
					lines[#lines + 1] = "Index: " .. cur .. "/" .. total .. " pets"
				end
			end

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

local function idxSet(key, value)
	IndexCfg[key] = value
	IndexCfg._v = (IndexCfg._v or 0) + 1
end

local function idxVariant(i, value)
	IndexCfg.Variants[i] = value and true or false
	IndexCfg._v = (IndexCfg._v or 0) + 1
end

-- подпись в списке -> значение для AutoIndex.lua
local IDX_PRIORITY = {
	["Easiest first"]      = "easy",
	["Rarest first"]       = "rare",
	["Cheapest eggs first"] = "cheap",
	["Random"]             = "random",
}
local IDX_EGG_MODE = {
	["Best chance"]        = "chance",
	["Cheapest egg"]       = "cheap",
	["Best value"]         = "value",
}
local IDX_OPEN_MODE = { ["Auto"] = 0, ["1"] = 1, ["3"] = 3, ["8"] = 8 }

-- редкости берём из игры (AutoIndex.lua их собрал), если не вышло - стандартный набор
local function idxRarities()
	local genv = (getgenv and getgenv()) or _G
	local s = genv.__IndexFarm2
	if s and type(s.rarities) == "table" and #s.rarities > 0 then
		return s.rarities
	end
	return { "Basic", "Rare", "Epic", "Legendary", "Mythical", "Secret" }
end

do
	local genv = (getgenv and getgenv()) or _G
	local s = genv.__IndexFarm2
	if s and not s.hasCfg then
		warn("[GUI] AutoIndex.lua на GitHub старой версии: настройки индекса работать не будут, залей новую")
		pcall(function()
			Library:Notification({
				Title = "Auto Index",
				Description = "AutoIndex.lua is outdated (no settings support). Update it on GitHub",
				Duration = 6
			})
		end)
	end
end

local IdxTargets = AutoPage:Section({ Name = "Index Targets", Side = 2, Icon = "https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Icons/index.png" })

IdxTargets:Paragraph({
	Name = "What to hunt",
	Text = "Pick which pets Auto Index goes after and which eggs it opens. Changes apply instantly, even while it is running."
})

IdxTargets:Divider()

IdxTargets:Toggle({
	Name = "Normal pets",
	Tooltip = "Collect normal pets in the index",
	Flag = "IdxVarNormal",
	Default = true,
	Callback = function(Value) idxVariant(1, Value) end
})

IdxTargets:Toggle({
	Name = "Golden pets",
	Tooltip = "Collect Golden pets (craft in the Golden Machine or hatch from golden eggs)",
	Flag = "IdxVarGolden",
	Default = true,
	Callback = function(Value) idxVariant(2, Value) end
})

IdxTargets:Toggle({
	Name = "Rainbow pets",
	Tooltip = "Collect Rainbow pets (craft in the Rainbow Machine). Needs a lot of pets",
	Flag = "IdxVarRainbow",
	Default = true,
	Callback = function(Value) idxVariant(3, Value) end
})

IdxTargets:Dropdown({
	Name = "Target order",
	Tooltip = "Easiest first = pets that drop most often. Rarest first = lowest drop chance first. Cheapest eggs first = cheapest egg price first. Random = any missing pet",
	Flag = "IdxPriority",
	Items = { "Easiest first", "Rarest first", "Cheapest eggs first", "Random" },
	Default = "Easiest first",
	Multi = false,
	Callback = function(Value)
		local v = IDX_PRIORITY[normalize(Value)[1] or ""]
		if v then idxSet("Priority", v) end
	end
})

IdxTargets:Dropdown({
	Name = "Egg choice",
	Tooltip = "Which egg to open for a pet that drops from several eggs. Best chance = fewest opens. Cheapest egg = lowest price per open. Best value = lowest total price (opens x price)",
	Flag = "IdxEggMode",
	Items = { "Best chance", "Cheapest egg", "Best value" },
	Default = "Best chance",
	Multi = false,
	Callback = function(Value)
		local v = IDX_EGG_MODE[normalize(Value)[1] or ""]
		if v then idxSet("EggMode", v) end
	end
})

IdxTargets:Dropdown({
	Name = "Only these rarities",
	Tooltip = "Hunt only pets of the chosen rarities (nothing selected = all rarities)",
	Flag = "IdxOnlyRarities",
	Items = idxRarities(),
	Multi = true,
	Callback = function(Value)
		idxSet("OnlyRarities", normalize(Value))
	end
})

IdxTargets:Dropdown({
	Name = "Don't craft rarities",
	Tooltip = "Pets of these rarities are never put into the Golden / Rainbow machines",
	Flag = "IdxSkipRarities",
	Items = idxRarities(),
	Multi = true,
	Callback = function(Value)
		idxSet("SkipRarities", normalize(Value))
	end
})

IdxTargets:Slider({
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

IdxTargets:Slider({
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

IdxTargets:Slider({
	Name = "Max eggs per pet",
	Tooltip = "Skip pets that need more eggs than this on average. Move to the far right = no limit (for the rarest pets)",
	Flag = "IdxMaxOpens",
	Min = 100,
	Max = 100000,
	Default = 3000,
	Suffix = " eggs",
	Decimals = 100,
	Callback = function(Value) idxSet("MaxExpectedOpens", Value) end
})

local IdxAdvanced = AutoPage:Section({ Name = "Index Advanced", Side = 2, Icon = "https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Icons/index.png" })

IdxAdvanced:Paragraph({
	Name = "Behaviour",
	Text = "Hatching speed, travel, crafting and junk deletion."
})

IdxAdvanced:Divider()

IdxAdvanced:Dropdown({
	Name = "Eggs per open",
	Tooltip = "Auto = the most your account can open at once (8 > 3 > 1)",
	Flag = "IdxOpenMode",
	Items = { "Auto", "1", "3", "8" },
	Default = "Auto",
	Multi = false,
	Callback = function(Value)
		local v = IDX_OPEN_MODE[normalize(Value)[1] or ""]
		if v ~= nil then idxSet("OpenMode", v) end
	end
})

IdxAdvanced:Slider({
	Name = "Hatch delay",
	Tooltip = "Pause between egg opens",
	Flag = "IdxDelay",
	Min = 0,
	Max = 3,
	Default = 0.4,
	Suffix = " s",
	Decimals = 0.05,
	Callback = function(Value) idxSet("Delay", Value) end
})

IdxAdvanced:Toggle({
	Name = "Wait for egg animation",
	Tooltip = "Off = fast hatching (don't wait for the animation). On = slower but safer",
	Flag = "IdxWaitAnim",
	Default = false,
	Callback = function(Value) idxSet("WaitAnimation", Value) end
})

IdxAdvanced:Toggle({
	Name = "Mixed variants",
	Tooltip = "On = look for missing pets across all selected variants at once and take the best target. Off = first all normal, then golden, then rainbow. Applies on the next start",
	Flag = "IdxMixed",
	Default = true,
	Callback = function(Value) idxSet("Mixed", Value) end
})

IdxAdvanced:Toggle({
	Name = "Use golden eggs",
	Tooltip = "Golden eggs give Golden pets right away (no crafting) when that is cheaper",
	Flag = "IdxGoldenEggs",
	Default = true,
	Callback = function(Value) idxSet("UseGoldenEggs", Value) end
})

IdxAdvanced:Toggle({
	Name = "Continue after a pet",
	Tooltip = "After getting a pet, go for the next one. Off = stop after the first pet",
	Flag = "IdxContinue",
	Default = true,
	Callback = function(Value) idxSet("ContinueAfter", Value) end
})

IdxAdvanced:Toggle({
	Name = "Farm currency when broke",
	Tooltip = "When you can't afford the egg, go to the best area and break coins with your pets",
	Flag = "IdxCurrencyFarm",
	Default = true,
	Callback = function(Value) idxSet("CurrencyFarm", Value) end
})

IdxAdvanced:Toggle({
	Name = "Stop when I move",
	Tooltip = "Turn Auto Index off if you walk the character yourself",
	Flag = "IdxStopOnMove",
	Default = true,
	Callback = function(Value) idxSet("StopOnMove", Value) end
})

IdxAdvanced:Slider({
	Name = "Area travel penalty",
	Tooltip = "How much it costs (in eggs) to change area. Higher = stays in one area longer",
	Flag = "IdxTravelArea",
	Min = 0,
	Max = 500,
	Default = 30,
	Decimals = 5,
	Callback = function(Value) idxSet("TravelArea", Value) end
})

IdxAdvanced:Slider({
	Name = "World travel penalty",
	Tooltip = "How much it costs (in eggs) to change world. Higher = avoids changing worlds",
	Flag = "IdxTravelWorld",
	Min = 0,
	Max = 2000,
	Default = 300,
	Decimals = 10,
	Callback = function(Value) idxSet("TravelWorld", Value) end
})

IdxAdvanced:Slider({
	Name = "Pets per Golden craft",
	Tooltip = "How many normal pets go into one Golden craft for the index",
	Flag = "IdxGoldenPets",
	Min = 5,
	Max = 6,
	Default = 6,
	Decimals = 1,
	Callback = function(Value) idxSet("GoldenPets", Value) end
})

IdxAdvanced:Slider({
	Name = "Pets per Rainbow craft",
	Tooltip = "How many Golden pets go into one Rainbow craft for the index",
	Flag = "IdxRainbowPets",
	Min = 5,
	Max = 6,
	Default = 6,
	Decimals = 1,
	Callback = function(Value) idxSet("RainbowPets", Value) end
})

IdxAdvanced:Toggle({
	Name = "Delete junk pets",
	Tooltip = "Deletes useless pets that dropped during this run (Mythic/Secret/Event/Exclusive, locked, equipped and shiny are protected)",
	Flag = "IdxDeleteJunk",
	Default = true,
	Callback = function(Value) idxSet("DeleteJunk", Value) end
})

IdxAdvanced:Toggle({
	Name = "Delete: dry run",
	Tooltip = "Only prints in the console (F9) what would be deleted, deletes nothing",
	Flag = "IdxDryRun",
	Default = false,
	Callback = function(Value) idxSet("DryRun", Value) end
})

IdxAdvanced:Toggle({
	Name = "Keep shiny pets",
	Tooltip = "Never delete shiny pets",
	Flag = "IdxKeepShiny",
	Default = true,
	Callback = function(Value) idxSet("KeepShiny", Value) end
})

IdxAdvanced:Slider({
	Name = "Keep at least pets",
	Tooltip = "Don't delete if fewer than this many pets would stay in the inventory",
	Flag = "IdxMinPetsLeft",
	Min = 0,
	Max = 200,
	Default = 20,
	Decimals = 1,
	Callback = function(Value) idxSet("MinPetsLeft", Value) end
})

IdxAdvanced:Slider({
	Name = "Extra copies for crafts",
	Tooltip = "Spare copies kept on top of what a craft needs before extra pets count as junk",
	Flag = "IdxKeepExtra",
	Min = 0,
	Max = 10,
	Default = 4,
	Decimals = 1,
	Callback = function(Value) idxSet("KeepExtra", Value) end
})

local RewardsSection = AutoPage:Section({ Name = "Rewards", Side = 1 })

RewardsSection:Paragraph({
	Name = "Rewards",
	Text = "Collects Rank and VIP rewards automatically as soon as they are ready."
})

RewardsSection:Divider()

local AutoRankToggle = RewardsSection:Toggle({
	Name = "Auto Rank Reward",
	Tooltip = "Collects the Rank reward every time its cooldown ends",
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

-- Синхронизация: если переменную поменяли из консоли, тоггл тоже переключится
task.spawn(function()
	local lastRank = _G.AutoRankReward and true or false
	local lastVip = _G.AutoVipReward and true or false

	while true do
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

local EnchantSection = AutoPage:Section({ Name = "Enchant", Side = 2 })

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

-- Синхронизация: окно закрывается крестиком или переменной - тоггл тоже выключается
task.spawn(function()
	local last = _G.AutoEnchantGui and true or false

	while true do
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
	Icon = "https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Icons/misc.png",
	Category = GameCat
})

--Performance--
local PerfSection = MiscPage:Section({ Name = "Performance", Side = 1, Icon = "https://i.postimg.cc/CxnfNm71/Bez-imeni-1.png" })

PerfSection:Paragraph({
	Name = "Boost FPS",
	Text = "Pick an Anti Lag level and cap your FPS to keep the game smooth."
})

PerfSection:Divider()

PerfSection:Toggle({
	Name = "Anti Lag",
	Tooltip = "Lag reduction",
	Flag = "AntiLag",
	Default = false,
	Callback = function(Value)
		_G.AntiLagEnabled = Value
	end
})

PerfSection:Toggle({
	Name = "Anti Lag 2",
	Tooltip = "Removes things on map",
	Flag = "AntiLag2",
	Default = false,
	Callback = function(Value)
		_G.AntiLagEnabled1 = Value
	end
})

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

--Utility--
local UtilSection = MiscPage:Section({ Name = "Utility", Side = 2, Icon = "https://i.postimg.cc/CxnfNm71/Bez-imeni-1.png" })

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
	Icon = "https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Icons/custom.png",
	Category = CustomCat
})

local CustomSection = CustomPage:Section({ Name = "Teams", Side = 1 })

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
	while true do
		task.wait(1)
		local t = genv.TeamsEnabled == true
		if t ~= last then
			last = t
			pcall(function() TeamsToggle:Set(t) end)
		end
	end
end)

local CustomPetsSection = CustomPage:Section({ Name = "Pets & Unlocks", Side = 2 })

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
