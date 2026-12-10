--------------------------------------------------------------------------------цйййй
-- AUTOFARM v2 + выбор типов монет (AutoFarm.SetCoinTypes)
-- Changes compared to the old version (based on the game's Coins/Pets/Select Pets scripts):
--  1. Remotes are called through the game's own Library.Network ("Join Coin" / "Farm Coin"),
--     the same way the game does it -> no need to click a coin manually anymore,
--     extra arguments/tokens are filled in by the game itself. The old remote hook is kept as a fallback.
--  2. Coins the server would reject anyway are skipped:
--     - locked zones (some "Coin" models have a PreventClick attribute),
--     - coins that are still falling (HasLanded is required),
--     - coins with Health <= 0 (dying).
--  3. The search radius adapts automatically to the game's CoinGrabDistance, and every
--     ProbeInterval seconds the script checks whether the server accepts coins farther away.
--  4. The pet closest to the coin is picked (like GetClosestPet in the game), not in list order.
--  5. If there are fewer free coins than pets, the extra pets join the "fattest" coins
--     (before, they just stood idle).
--  6. Hits: while no damage is being dealt - send them often; once Health starts dropping -
--     stop spamming (the game itself sends "Farm Coin" once on arrival). If damage stalls -
--     resume; if that happens 3 times, the script switches to constant hits
--     (like the old version).
--  7. Only pets that the server actually accepted (from the Join Coin response) are used to hit.
--  8. Coins with Health <= 0 are released immediately, TravelGrace is shortened.
--
-- Usage: AutoFarm.Start(locations) / AutoFarm.Stop() / AutoFarm.SetLocation(...)
--        AutoFarm.SetCoinTypes({ "Small Chests", "Large Chests", "Diamonds", ... })  -- какие группы монет ломать (пусто/nil = все)
--        CoinManager.GetCoinTypes()              -- список групп: Coins, Chests, Safes, Vaults + найденные (Diamonds, Presents...)
--        CoinManager.PrintTypes()                -- напечатать в консоль группы, какие монеты в них попали и сколько их на карте
--------------------------------------------------------------------------------
local CONFIG = {
	CoinsPath = { "__THINGS", "Coins" },
	PetsPath  = { "__THINGS", "Pets" },

	LocationAttr = "Area",
	IdAttr       = "ID",
	OwnerAttr    = "Owner",
	NameAttr     = "Name",   -- тип монеты (атрибут ставит игра в Coins.lua)

	SearchRadius   = math.huge, -- "auto" | number | math.huge (unlimited). Как в старом фарме: все монеты на карте
	ProbeInterval  = 15,     -- every N sec try a coin farther than the current radius
	ProbeFactor    = 1.5,    -- how many times farther to probe
	RequireLanded  = false,  -- only take coins that have landed (false = как в старом фарме)

	PetsPerCoin    = 1,      -- initial number of pets per coin
	MaxPetsPerCoin = 100,    -- cap when adding extra pets
	JoinExtraPets  = true,   -- send extra pets to already occupied coins

	LoopInterval   = 0.2,    -- fallback assignment loop (the main trigger is event-based)
	HitInterval    = 0.1,    -- how often to send hits when they are needed
	HitsPerPet     = 1,      -- сколько ударов на пета за один тик (2-3 = ломает быстрее, но больше нагрузка на сервер)
	Mode           = "Nearest", -- "Nearest" (ближайшие) | "Biggest" (от самых больших) | "Smallest" (от самых маленьких) | "Hop" (тест: пет бьёт монету HopTime сек и сразу прыгает на следующую)
	HopTime        = 0.3,    -- Hop: сколько секунд бить одну монету до переключения
	ManualHold     = 20,     -- сколько секунд не трогать петов, которых ты сам отправил кликом на монету (если она не сломалась раньше)
	InstantHit     = true,   -- ударить сразу, как сервер принял пета (не ждать следующего тика)
	FastRelease    = true,   -- как только Health <= 0 - сразу брать следующую монету, не ждать пока эта исчезнет
	StallResume    = 2.5,    -- sec without Health dropping -> start sending hits again
	SendDelay      = 0.01,   -- delay between assignments
	TravelGrace    = 10,     -- sec for travel: the coin is not dropped while Health hasn't changed
	StuckTimeout   = 5,      -- sec without Health change after combat started -> release the coin
	MaxAssignTime  = 15,     -- sec per coin without a Health attribute
	RejectCooldown = 5,      -- sec a rejected coin is skipped
	RejectMsgCooldown = 20,  -- same, if the server returned a text reason
	MaxHitsPerTick = 150,    -- max FireServer calls per tick

	-- ручная правка размера сундука, если авто-определение ошиблось.
	-- Ключ = название монеты (с локацией или без, регистр не важен), значение = "Small" | "Medium" | "Large"
	-- пример: ChestSizeOverrides = { ["Giant Rainbow Chest"] = "Medium", ["Mystic Chest"] = "Large" }
	ChestSizeOverrides = {},

	-- ТЕЛЕПОРТЫ (AFK+TP из EggsOpen): если персонаж сместился больше чем на столько студов,
	-- отказы сервера ("далеко" и т.п.) считаются устаревшими и монеты пробуются заново сразу.
	RejectMoveDist = 25,

	-- SAFE FARM: прячет игрока под землю в выбранной локации (как Safe Teleport у яиц), вокруг строится закрытая коробка
	SafeDepth  = 15, -- на сколько студов ниже монет прятаться (не фармит на глубине -> уменьши, например 8)
	SafeSize   = 16, -- внутренний размер коробки (X и Z)
	SafeHeight = 12, -- высота коробки
	SafeThick  = 4,  -- толщина стенок
	SafeCheck  = 0.5, -- как часто проверять, что игрок всё ещё в коробке (респавн, смена мира, смена локации)
	Debug = false, -- true = печатать в консоль отказы сервера (PetTools.Config.Debug = true)
}

--------------------------------------------------------------------------------
-- SERVICES AND UTILITIES
--------------------------------------------------------------------------------
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local StarterGui = game:GetService("StarterGui")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local LocalPlayer = Players.LocalPlayer

if _G.PetTools then
	if _G.PetTools.AutoFarm and _G.PetTools.AutoFarm.SafeStop then pcall(_G.PetTools.AutoFarm.SafeStop) end
	if _G.PetTools.AutoFarm then _G.PetTools.AutoFarm.Stop() end
	if _G.PetTools.Destroy then _G.PetTools.Destroy() end
end

local learnNotified = false

local function notify(text)
	pcall(function()
		StarterGui:SetCore("SendNotification", { Title = "Pets Farm", Text = text, Duration = 6 })
	end)
end

local function getByPath(root, path)
	local cur = root
	for _, name in ipairs(path) do
		cur = cur:WaitForChild(name, 5)
		if not cur then
			return nil
		end
	end
	return cur
end

local CoinsFolder = getByPath(Workspace, CONFIG.CoinsPath)
local PetsFolder = getByPath(Workspace, CONFIG.PetsPath)
if not CoinsFolder then return end

local function getPos(coin)
	local p = coin:FindFirstChild("POS") or coin:FindFirstChild("Coin")
	if p and p:IsA("BasePart") then return p.Position end
	return nil
end

local function getRootPos()
	local char = LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	return root and root.Position
end

local function coinId(coin)
	return tostring(coin:GetAttribute(CONFIG.IdAttr) or coin.Name)
end

local function coinLocation(coin)
	return tostring(coin:GetAttribute(CONFIG.LocationAttr) or "Unknown")
end

local function coinTypeName(coin)
	return tostring(coin:GetAttribute(CONFIG.NameAttr) or "Unknown")
end

-- фильтр групп монет: groups = { [normKey] = true } или nil (ломаем все группы).
-- Группы: Coins, Small Chests, Medium Chests, Large Chests, Safes, Vaults + то, что нашлось на карте (Diamonds, Presents, ...).
local TypeFilter = { groups = nil }

-- locations: nil (all) | "Name" | { "Name1", "Name2" } | { Name1 = true, ... }
local function makeFilter(locations)
	if type(locations) == "string" then
		return { [locations] = true }
	elseif type(locations) == "table" then
		local filter = {}
		for k, v in pairs(locations) do
			if type(k) == "number" then
				filter[tostring(v)] = true
			elseif v then
				filter[tostring(k)] = true
			end
		end
		return filter
	end
	return nil
end

--------------------------------------------------------------------------------
-- 0. SERVER COMMUNICATION
--   Main path: the game's Library.Network (like the game's Pets/Coins scripts).
--   Fallback path: intercepting a real call via hookmetamethod (clicking a coin).
--------------------------------------------------------------------------------
local Library
do
	local ok, lib = pcall(function()
		local fw = ReplicatedStorage:WaitForChild("Framework", 5)
		local mod = fw and fw:WaitForChild("Library", 5)
		return mod and require(mod)
	end)
	if ok and type(lib) == "table" then
		local t0 = os.clock()
		while not lib.Loaded and os.clock() - t0 < 15 do task.wait(0.1) end
		if lib.Loaded and type(lib.Network) == "table"
			and lib.Network.Invoke and lib.Network.Fire then
			Library = lib
		end
	end
end

local Net = { useLibrary = Library ~= nil, libFails = 0, libOk = 0 }
local autoClickFn -- задаётся ниже (нужны монеты); делает один клик по монете сам
local lastAutoClick = 0

local function valid(inst)
	return typeof(inst) == "Instance" and inst.Parent ~= nil
end
local function needRF() return not valid(_G.PetRF) end
local function needRE() return not valid(_G.PetRE) end

local function installHook()
	if _G.PetsHooked then return end
	if hookmetamethod and getnamecallmethod and newcclosure and checkcaller then
		_G.PetsHooked = true
		local old
		old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
			local method = getnamecallmethod()
			if (method == "InvokeServer" or method == "FireServer")
				and (needRF() or needRE())
				and not checkcaller()
			then
				local a, b = ...
				local n = select("#", ...)
				if typeof(self) == "Instance" and type(a) == "string" and tonumber(a) then
					if method == "InvokeServer" and needRF()
						and type(b) == "table" and type(b[1]) == "string"
						and string.sub(b[1], 1, 2) == "id"
					then
						_G.PetRF = self
						_G.PetRFExtra = table.pack(select(3, ...))
					elseif method == "FireServer" and needRE()
						and n == 2 and type(b) == "string"
						and string.sub(b, 1, 2) == "id"
					then
						_G.PetRE = self
					end
					if not needRF() and not needRE() then
						task.defer(notify, "Remotes saved, farm is ready")
					end
				end
			end
			return old(self, ...)
		end))
	end
end

--------------------------------------------------------------------------------
-- AUTO-FIND REMOTES (no coin click needed)
-- The game renames every remote to "RemoteFunction"/"RemoteEvent" and keeps the real mapping
-- in the private cache of Library.Network. The functions Network.Invoke / Fire / Fired have
-- the helper _remoteFunction / _remoteEvent as an upvalue: it returns the real remote by its
-- name and does NOT go through the game's anti-exploit check (_check).
-- Calling Library.Network.Invoke/Fire themselves from here is blocked by _check (it detects
-- executor threads, logs it and does nothing), so they are never called any more.
--------------------------------------------------------------------------------
local function getResolver(carrier, wantName)
	if type(carrier) ~= "function" then return nil end
	local okU, ups = pcall(debug.getupvalues, carrier)
	if not okU or type(ups) ~= "table" then return nil end
	for _, f in pairs(ups) do
		if type(f) == "function" then
			local n
			local okN, r = pcall(function() return debug.info(f, "n") end)
			if okN then n = r end
			if n ~= wantName then
				local okI, info = pcall(debug.getinfo, f)
				if okI and type(info) == "table" then n = info.name end
			end
			if n == wantName then return f end
		end
	end
	return type(ups[2]) == "function" and ups[2] or nil
end

local function findRemote(carrier, resolverName, class, name)
	local f = getResolver(carrier, resolverName)
	if not f then return nil end
	local ok, r = pcall(f, name)
	if ok and typeof(r) == "Instance" and r:IsA(class) then return r end
	return nil
end

local function resolveFarmRemotes()
	if not Library then return false end
	local net = Library.Network
	if needRF() then
		_G.PetRF = findRemote(net.Invoke, "_remoteFunction", "RemoteFunction", "Join Coin") or _G.PetRF
	end
	if needRE() then
		_G.PetRE = findRemote(net.Fire, "_remoteEvent", "RemoteEvent", "Farm Coin") or _G.PetRE
	end
	return not needRF() and not needRE()
end

if Library then
	Net.useLibrary = false -- never go through Library.Network.Invoke/Fire (blocked by _check)
	if not resolveFarmRemotes() then
		print("[Pets] ремоуты не найдены автоматически -> хук + автоклик")
		installHook()
	end
else
	print("[Pets] Library не загрузился -> хук + автоклик")
	installHook()
end

local function switchToHook()
	if not Net.useLibrary then return end
	Net.useLibrary = false
	installHook()
end

-- автопоиск ремоутов по имени (без ручного клика по монете)
local autoFindTried = false
local function autoFindRemotes()
	for _, d in ipairs(ReplicatedStorage:GetDescendants()) do
		local n = d.Name:lower()
		if needRF() and d:IsA("RemoteFunction") and n == "join coin" then
			_G.PetRF = d
		elseif needRE() and d:IsA("RemoteEvent") and n == "farm coin" then
			_G.PetRE = d
		end
	end
	return not needRF() and not needRE()
end

local function remotesReady()
	if Net.useLibrary then return true end
	if not needRF() and not needRE() then
		learnNotified = false
		return true
	end
	if Library and resolveFarmRemotes() then return true end
	if not autoFindTried then
		autoFindTried = true
		if autoFindRemotes() then
			print("[Pets] ремоуты найдены автоматически: " .. _G.PetRF:GetFullName() .. " / " .. _G.PetRE:GetFullName())
			return true
		end
		-- имена ремоутов в игре случайные и меняются каждый заход - по имени их не найти
	end
	-- вместо ручного клика: сами кликаем по монете, хук ловит настоящий вызов игры
	if autoClickFn and os.clock() - lastAutoClick > 2 then
		lastAutoClick = os.clock()
		task.spawn(autoClickFn)
	end
	return false
end

-- Join Coin: returns ok, result ({ [uid] = true | "reason text" })
local function netJoin(id, pets)
	if Net.useLibrary then
		local ok, res = pcall(Library.Network.Invoke, "Join Coin", id, pets)
		if ok and type(res) == "table" then
			Net.libOk += 1
		else
			Net.libFails += 1
			if Net.libOk == 0 and Net.libFails >= 5 then switchToHook() end
		end
		return ok, res
	end
	if needRF() then return false end
	return pcall(function()
		local extra = _G.PetRFExtra
		if extra and extra.n > 0 then
			return _G.PetRF:InvokeServer(id, pets, table.unpack(extra, 1, extra.n))
		end
		return _G.PetRF:InvokeServer(id, pets)
	end)
end

-- Farm Coin: a pet hits the coin
local function netHit(id, petId)
	if Net.useLibrary then
		Library.Network.Fire("Farm Coin", id, petId)
	elseif not needRE() then
		_G.PetRE:FireServer(id, petId)
	end
end

--------------------------------------------------------------------------------
-- 1. COINS
--------------------------------------------------------------------------------
local CoinManager = { AllCoins = {}, Rejected = {}, RejectedAt = {}, Connections = {} }

for _, c in ipairs(CoinsFolder:GetChildren()) do
	CoinManager.AllCoins[c] = true
end
table.insert(CoinManager.Connections, CoinsFolder.ChildAdded:Connect(function(c)
	CoinManager.AllCoins[c] = true
end))
table.insert(CoinManager.Connections, CoinsFolder.ChildRemoved:Connect(function(c)
	CoinManager.AllCoins[c] = nil
	CoinManager.Rejected[c] = nil
	CoinManager.RejectedAt[c] = nil
end))

-- отказ запоминает, ГДЕ стоял игрок: после телепорта (AFK+TP) отказ уже не действует
function CoinManager.Reject(coin, seconds)
	CoinManager.Rejected[coin] = os.clock() + (seconds or CONFIG.RejectCooldown)
	CoinManager.RejectedAt[coin] = getRootPos()
end

function CoinManager.IsRejected(coin, now)
	local untilT = CoinManager.Rejected[coin]
	if not untilT then return false end
	local at = CoinManager.RejectedAt[coin]
	local cur = at and getRootPos()
	if now >= untilT or (at and cur and (cur - at).Magnitude > CONFIG.RejectMoveDist) then
		CoinManager.Rejected[coin] = nil
		CoinManager.RejectedAt[coin] = nil
		return false
	end
	return true
end

-- Порядок локаций как в игре: берём его из меню телепорта в интерфейсе
-- (кнопки с именами локаций, порядок по LayoutOrder / положению на экране).
-- Кто не найден в интерфейсе - в конец, по имени.
local locRank, locScanAt = {}, 0

local function scanLocationUi(wanted)
	local missing = false
	for name in pairs(wanted) do
		if locRank[name] == nil then missing = true break end
	end
	if not missing or os.clock() - locScanAt < 10 then return end
	locScanAt = os.clock()

	local groups = {}
	for _, g in ipairs(LocalPlayer.PlayerGui:GetDescendants()) do
		if g:IsA("GuiObject") and wanted[g.Name] then
			local list = groups[g.Parent]
			if not list then list = {} groups[g.Parent] = list end
			list[#list + 1] = g
		end
	end

	local best
	for _, list in pairs(groups) do
		if not best or #list > #best then best = list end
	end
	if not best then return end

	table.sort(best, function(a, b)
		if a.LayoutOrder ~= b.LayoutOrder then return a.LayoutOrder < b.LayoutOrder end
		if a.AbsolutePosition.Y ~= b.AbsolutePosition.Y then return a.AbsolutePosition.Y < b.AbsolutePosition.Y end
		return a.AbsolutePosition.X < b.AbsolutePosition.X
	end)
	table.clear(locRank)
	for i, g in ipairs(best) do locRank[g.Name] = i end
end

function CoinManager.GetLocationNames()
	local set, names = {}, {}
	for coin in pairs(CoinManager.AllCoins) do
		local loc = coinLocation(coin)
		if not set[loc] then
			set[loc] = true
			table.insert(names, loc)
		end
	end
	pcall(scanLocationUi, set)
	table.sort(names, function(a, b)
		local ra, rb = locRank[a] or math.huge, locRank[b] or math.huge
		if ra ~= rb then return ra < rb end
		return a < b
	end)
	return names
end

-- категория монеты по landSound из игрового Directory (coin, chest, safe, vault, luckyblock...)
local catCache = {}
local function coinCategory(name)
	local cached = catCache[name]
	if cached then return cached end
	local ok, cat = pcall(function()
		return Library.Directory.Coins[name].landSound
	end)
	if ok and cat then
		cat = tostring(cat)
		catCache[name] = cat
		return cat
	end
	return "?"
end

-- имя монеты без названия локации в начале: "Heaven Island Large Coins" -> "Large Coins"
local function coinBaseName(coin)
	local name = coinTypeName(coin)
	local area = coinLocation(coin)
	local prefix = area .. " "
	if area ~= "Unknown" and #name > #prefix and string.sub(name, 1, #prefix) == prefix then
		return string.sub(name, #prefix + 1)
	end
	return name
end

-- ===== ГРУППЫ МОНЕТ =====
-- Каждая монета попадает ровно в одну группу:
--   1) по ключевым словам в названии (Diamonds, Presents) - они идут первыми, потому что у них своя категория в игре;
--   2) по категории игры (landSound): coin -> Coins, chest -> Chests, safe -> Safes, vault -> Vaults;
--   3) любая другая категория игры становится отдельной группой с её названием (lucky_block -> "Lucky Block");
--   4) если игровой Directory недоступен - угадываем по названию, иначе "Other".
local BASE_GROUPS = { "Coins", "Small Chests", "Medium Chests", "Large Chests", "Safes", "Vaults" } -- есть в списке всегда
local BASE_SET = {}
for _, g in ipairs(BASE_GROUPS) do BASE_SET[g] = true end

local CATEGORY_GROUP = {
	coin = "Coins", cardboard_coin = "Coins",
	chest = "Chests", cardboard_chest = "Chests",
	safe = "Safes", vault = "Vaults",
	luckyblock = "Lucky Blocks",
}
local NAME_GROUP = { -- { подстрока в названии (нижний регистр), группа }
	{ "diamond", "Diamonds" },
	{ "present", "Presents" },
	{ "gift", "Presents" },
}

local function normKey(s)
	local k = tostring(s):lower():gsub("[%s_%-]+", "")
	k = k:gsub("s$", "")
	return k
end

local function prettify(s)
	s = tostring(s):gsub("_", " ")
	return (s:gsub("(%a)([%w]*)", function(a, b) return a:upper() .. b end))
end

local groupCache = {}  -- [полное название монеты] = { name, key }
local knownGroups = {} -- дополнительные группы, которые уже встречались на карте (остаются в списке)

-- ===== РАЗМЕР СУНДУКОВ =====
-- Порядок:
--   1) ручной список CONFIG.ChestSizeOverrides;
--   2) целое СЛОВО в названии (без названия локации!): Mini/Tiny/Small, Medium, Large/Big/Huge/Giant/Mega;
--   3) если слов нет - сравниваем здоровье ТОЛЬКО с другими сундуками той же локации.
--      "Large" по здоровью даём только если в локации есть минимум 3 размера (иначе это скорее Medium).
local SIZE_WORDS = {
	{ "mini", "Small" }, { "tiny", "Small" }, { "small", "Small" },
	{ "medium", "Medium" },
	{ "large", "Large" }, { "big", "Large" }, { "huge", "Large" }, { "giant", "Large" }, { "mega", "Large" },
}
local chestHp = {}   -- [локация][название без локации] = макс. увиденное здоровье (только сундуки без слова-размера)
local sizeByHp = {}  -- [локация][название без локации] = "Small" | "Medium" | "Large"
local wordCache = {} -- [локация|название] = "Small" | "Medium" | "Large" | false
local hpDirty = {}

local function stripArea(typeName, area)
	local prefix = area .. " "
	if area ~= "Unknown" and #typeName > #prefix and typeName:sub(1, #prefix):lower() == prefix:lower() then
		return typeName:sub(#prefix + 1)
	end
	return typeName
end

local function sizeFromText(typeName, area)
	local key = area .. "|" .. typeName
	local cached = wordCache[key]
	if cached ~= nil then return cached end

	local result = false
	-- 1) ручные правки
	for name, size in pairs(CONFIG.ChestSizeOverrides or {}) do
		local n = tostring(name):lower()
		if n == typeName:lower() or n == stripArea(typeName, area):lower() then
			result = tostring(size):sub(1, 1):upper() .. tostring(size):sub(2):lower()
			break
		end
	end
	-- 2) слова (целиком, без названия локации)
	if not result then
		local base = stripArea(typeName, area):lower()
		local padded = " " .. (base:gsub("[^%a]+", " ")) .. " "
		for _, rule in ipairs(SIZE_WORDS) do
			if padded:find(" " .. rule[1] .. " ", 1, true) or padded:find(" " .. rule[1] .. "s ", 1, true) then
				result = rule[2]
				break
			end
		end
	end
	wordCache[key] = result
	return result
end

local function rebuildHpSizes(area)
	hpDirty[area] = false
	local sizes = {}
	sizeByHp[area] = sizes
	local list = {}
	for base, hp in pairs(chestHp[area] or {}) do list[#list + 1] = { name = base, hp = hp } end
	table.sort(list, function(a, b) return a.hp < b.hp end)
	local n = #list
	for i, e in ipairs(list) do
		local size = "Medium"
		if n == 2 then
			size = (i == 1) and "Small" or "Medium"
		elseif n >= 3 then
			local r = (i - 1) / (n - 1)
			size = r < 0.34 and "Small" or (r > 0.66 and "Large" or "Medium")
		end
		sizes[e.name] = size
	end
end

local function chestGroup(typeName, coin)
	local area = coin and coinLocation(coin) or "Unknown"
	local size = sizeFromText(typeName, area)
	if size then return size .. " Chests" end

	local base = stripArea(typeName, area)
	local hp = coin and coin:GetAttribute("Health")
	if type(hp) ~= "number" then hp = nil end
	chestHp[area] = chestHp[area] or {}
	local areaHp = chestHp[area]
	if areaHp[base] == nil then
		areaHp[base] = hp or 0
		hpDirty[area] = true
	elseif hp and hp > areaHp[base] then
		areaHp[base] = hp
		hpDirty[area] = true
	end
	if hpDirty[area] or not sizeByHp[area] then rebuildHpSizes(area) end
	return (sizeByHp[area][base] or "Medium") .. " Chests"
end

local function classify(typeName, coin)
	local cached = groupCache[typeName]
	if cached then return cached end

	local lname = typeName:lower()
	local group
	for _, rule in ipairs(NAME_GROUP) do
		if lname:find(rule[1], 1, true) then group = rule[2]; break end
	end
	if not group then
		local cat = coinCategory(typeName)
		if cat ~= "?" then
			group = CATEGORY_GROUP[cat] or prettify(cat)
		elseif lname:find("chest", 1, true) then group = "Chests"
		elseif lname:find("safe", 1, true) then group = "Safes"
		elseif lname:find("vault", 1, true) then group = "Vaults"
		elseif lname:find("coin", 1, true) then group = "Coins"
		else group = "Other" end
	end

	if group == "Chests" then -- размер может поменяться по мере появления данных: не кэшируем
		group = chestGroup(typeName, coin)
		return { name = group, key = normKey(group) }
	end

	cached = { name = group, key = normKey(group) }
	groupCache[typeName] = cached
	return cached
end

local function typeAllowed(coin)
	local groups = TypeFilter.groups
	if not groups then return true end
	return groups[classify(coinTypeName(coin), coin).key] == true
end

-- список для GUI: Coins, Chests, Safes, Vaults + найденные на карте (Diamonds, Presents, ...)
function CoinManager.GetCoinTypes()
	for coin in pairs(CoinManager.AllCoins) do
		local g = classify(coinTypeName(coin), coin).name
		if not BASE_SET[g] then knownGroups[g] = true end
	end
	local labels = {}
	for _, g in ipairs(BASE_GROUPS) do labels[#labels + 1] = g end
	local extra = {}
	for g in pairs(knownGroups) do extra[#extra + 1] = g end
	table.sort(extra)
	for _, g in ipairs(extra) do labels[#labels + 1] = g end
	return labels
end

-- в консоль: какие монеты в какую группу попали (удобно, если что-то оказалось не в той группе)
function CoinManager.PrintTypes()
	local groups, order = {}, {}
	for coin in pairs(CoinManager.AllCoins) do
		local tn = coinTypeName(coin)
		local g = classify(tn, coin).name
		local e = groups[g]
		if not e then
			e = { n = 0, names = {} }
			groups[g] = e
			order[#order + 1] = g
		end
		e.n += 1
		local label = coinLocation(coin) .. " / " .. coinBaseName(coin) .. " <" .. coinCategory(tn) .. ">"
		if g:find("Chests", 1, true) then
			local hp = chestHp[coinLocation(coin)] and chestHp[coinLocation(coin)][coinBaseName(coin)]
			label = label .. (hp and (" hp~" .. math.floor(hp)) or " (размер по слову/правке)")
		end
		e.names[label] = (e.names[label] or 0) + 1
	end
	table.sort(order)
	for _, g in ipairs(order) do
		local e = groups[g]
		print(string.format("[Pets] %s x%d", g, e.n))
		local lines = {}
		for label, n in pairs(e.names) do lines[#lines + 1] = label .. " x" .. n end
		table.sort(lines)
		for _, line in ipairs(lines) do print("[Pets]    " .. line) end
	end
end

-- is the coin suitable for farming (what the server will surely accept)
local coinUsable
coinUsable = function(coin)
	if not coin.Parent then return false end
	if coin:GetAttribute("IsFalling") == true then return false end
	if CONFIG.RequireLanded and coin:GetAttribute("HasLanded") == false then return false end
	local hp = coin:GetAttribute("Health")
	if hp ~= nil and hp <= 0 then return false end
	local model = coin:FindFirstChild("Coin")
	if not model then return false end -- model not created by the game yet
	if model:GetAttribute("PreventClick") then return false end -- locked zone
	return true
end

-- АВТОКЛИК: эмулируем настоящий клик мышью по ближайшей монете на экране.
-- Клик обрабатывает сам игровой скрипт -> он вызывает свой ремоут -> наш хук (checkcaller() = false) его запоминает.
autoClickFn = function()
	local ok, VIM = pcall(game.GetService, game, "VirtualInputManager")
	local cam = Workspace.CurrentCamera
	local origin = getRootPos()
	if not ok or not VIM or not cam or not origin then return end

	local best, bestD
	for coin in pairs(CoinManager.AllCoins) do
		if coinUsable(coin) then
			local pos = getPos(coin)
			if pos then
				local d = (pos - origin).Magnitude
				if not bestD or d < bestD then best, bestD = coin, d end
			end
		end
	end
	if not best then return end

	local pos = getPos(best)
	local sp, onScreen = cam:WorldToViewportPoint(pos)
	if not onScreen or sp.Z <= 0 then -- монеты нет на экране: на мгновение поворачиваем камеру на неё
		cam.CFrame = CFrame.lookAt(cam.CFrame.Position, pos)
		task.wait(0.15)
		sp, onScreen = cam:WorldToViewportPoint(pos)
		if not onScreen then return end
	end
	pcall(function()
		VIM:SendMouseMoveEvent(sp.X, sp.Y, game)
		VIM:SendMouseButtonEvent(sp.X, sp.Y, 0, true, game, 0)
		task.wait(0.05)
		VIM:SendMouseButtonEvent(sp.X, sp.Y, 0, false, game, 0)
	end)
end

-- coins of the selected locations (nil = all), closest first
function CoinManager.GetCoins(locations, origin, radius, skip)
	local filter = makeFilter(locations)
	local now = os.clock()
	local list = {}
	for coin in pairs(CoinManager.AllCoins) do
		if not (skip and skip[coin])
			and not CoinManager.IsRejected(coin, now)
			and (not filter or filter[coinLocation(coin)])
			and typeAllowed(coin)
			and coinUsable(coin)
		then
			local pos = getPos(coin)
			if pos then
				local dist = origin and (pos - origin).Magnitude or 0
				if dist <= radius then
					list[#list + 1] = { coin = coin, dist = dist, pos = pos }
				end
			end
		end
	end
	table.sort(list, function(a, b) return a.dist < b.dist end)
	return list
end

--------------------------------------------------------------------------------
-- 2. PETS
--------------------------------------------------------------------------------
local function isMine(pet)
	local owner = pet:GetAttribute(CONFIG.OwnerAttr)
	return owner ~= nil
		and (owner == LocalPlayer.Name or tostring(owner) == tostring(LocalPlayer.UserId))
end

-- list of { id, pos } of my pets
local function GetEquippedPets()
	local pets = {}
	if not PetsFolder then return pets end
	for _, pet in ipairs(PetsFolder:GetChildren()) do
		if isMine(pet) then
			local id = pet:GetAttribute(CONFIG.IdAttr) or pet.Name
			if id then
				local ok, cf = pcall(pet.GetPivot, pet)
				pets[#pets + 1] = { id = tostring(id), pos = ok and cf.Position or nil }
			end
		end
	end
	return pets
end

-- [coin] = { id, pets (accepted), pending (sent, awaiting reply), accepted,
--            assignedAt, lastHealth, lastProgress, started, quiet }
local assignments = {}
local Learn = { stalls = 0, needRepeat = true } -- true = бить постоянно, как в старой версии
local Radius = { current = nil, lastProbe = 0 }
local manualPets = {}                          -- [petId] = { coin, untilT }: петы, которых отправил вручную игрок
local maxHp   = setmetatable({}, { __mode = "k" }) -- [coin] = макс. увиденное здоровье (для режимов Biggest/Smallest)
local lastHop = setmetatable({}, { __mode = "k" }) -- (устарело, оставлено для SetMode)
-- HOP: настоящая ротация. Пул монет с постоянными слотами; каждые HopTime сек ВСЕ петы одновременно сдвигаются на следующий слот.
local Hop = { shift = 0, lastRotate = 0, lastForce = 0, petCoin = {}, slots = {}, origin = nil }

local function baseRadius()
	if CONFIG.SearchRadius ~= "auto" then return CONFIG.SearchRadius end
	if not Radius.current then
		local d = Library and Library.Settings and Library.Settings.CoinGrabDistance
		Radius.current = (type(d) == "number" and d > 0) and d or math.huge
	end
	return Radius.current
end

-- send a set of pets to a coin (isExtra - addition to an already accepted coin)
local function sendPets(coin, a, pets, isExtra)
	if #pets == 0 then return end
	if not remotesReady() then
		for _, id in ipairs(pets) do a.pending[id] = nil end -- FIX: пет мог быть помечен занятым заранее
		if not isExtra and assignments[coin] == a then assignments[coin] = nil end
		return
	end
	if CONFIG.Debug then -- детектор: пет уже числится на другой монете
		for _, a2 in pairs(assignments) do
			if a2 ~= a then
				for _, id in ipairs(pets) do
					if table.find(a2.pets, id) or a2.pending[id] then
						print("[Pets] ДУБЛЬ: пет " .. id .. " уже на другой монете")
					end
				end
			end
		end
	end
	for _, id in ipairs(pets) do a.pending[id] = true end

	task.spawn(function()
		local ok, res = netJoin(a.id, pets)
		for _, id in ipairs(pets) do a.pending[id] = nil end

		local acc, reason = {}, nil
		if ok and type(res) == "table" then
			for _, id in ipairs(pets) do
				local v = res[id]
				if v == true then
					acc[#acc + 1] = id
				elseif type(v) == "string" then
					reason = v
				end
			end
			if #acc == 0 then -- unknown key format: count any true
				local n = 0
				for _, v in pairs(res) do
					if v == true then n += 1 elseif type(v) == "string" then reason = v end
				end
				if n > 0 then acc = table.clone(pets) end
			end
		end

		if CONFIG.Mode == "Hop" and #acc > 0 then -- Hop: ответ мог прийти, когда пет уже ушёл дальше
			local fresh = {}
			for _, id in ipairs(acc) do
				if Hop.petCoin[id] == coin then fresh[#fresh + 1] = id end
			end
			if #fresh == 0 then return end
			acc = fresh
		end

		if #acc > 0 then
			local now = os.clock()
			for _, id in ipairs(acc) do a.pets[#a.pets + 1] = id end
			if not a.accepted then
				a.accepted = true
				a.acceptedAt = now
				a.lastProgress = now
				a.lastHealth = coin:GetAttribute("Health")
			end
			if CONFIG.InstantHit and assignments[coin] == a then -- сразу бьём, не ждём следующего тика hitAll
				for _, id in ipairs(acc) do netHit(a.id, id) end
			end
			local pos, origin = getPos(coin), getRootPos()
			if pos and origin then
				local d = (pos - origin).Magnitude
				-- server accepted a coin beyond the radius -> expand it
				if CONFIG.SearchRadius == "auto" and Radius.current and d > Radius.current then
					Radius.current = d
				end
			end
		else
			if isExtra then
				a.noExtraUntil = os.clock() + 10
			elseif assignments[coin] == a and #a.pets == 0 and next(a.pending) == nil then
				if CONFIG.Debug then
					local pos, origin = getPos(coin), getRootPos()
					print(string.format("[Pets] отказ: %s | причина: %s | дистанция: %s",
						coinTypeName(coin), tostring(reason or (ok and "пустой ответ" or "ошибка вызова")),
						(pos and origin) and tostring(math.floor((pos - origin).Magnitude)) or "?"))
				end
				assignments[coin] = nil
				CoinManager.Reject(coin, reason and CONFIG.RejectMsgCooldown or CONFIG.RejectCooldown)
			end
		end
	end)
end

-- Hits on accepted coins
-- очередь + курсор по кругу: если упёрлись в MaxHitsPerTick, в следующий тик начинаем с того места,
-- где остановились (раньше pairs() каждый раз начинал с одних и тех же монет, остальные недобивались)
local hitCursor = 0
local function hitAll()
	local now = os.clock()
	local queue, n = {}, 0
	for coin, a in pairs(assignments) do
		if a.accepted and coin.Parent then
			local fire = false
			if not a.started or Learn.needRepeat then
				fire = true
			elseif now - a.lastProgress > CONFIG.StallResume then
				fire = true
				if not a.quiet then
					a.quiet = true
					Learn.stalls += 1
					if Learn.stalls >= 3 and not Learn.needRepeat then
						Learn.needRepeat = true
					end
				end
			end
			if fire then
				local hp = coin:GetAttribute("Health")
				if not (hp ~= nil and hp <= 0) then -- уже сломана - не бьём впустую
					for _, petId in ipairs(a.pets) do
						n += 1
						queue[n] = { a.id, petId }
					end
				end
			end
		end
	end
	if n == 0 then return end

	local cap = math.max(1, tonumber(CONFIG.MaxHitsPerTick) or 100)
	local reps = math.max(1, math.floor(tonumber(CONFIG.HitsPerPet) or 1))
	local start = hitCursor % n
	local sent = 0
	for _ = 1, reps do
		for i = 0, n - 1 do
			if sent >= cap then break end
			local q = queue[(start + i) % n + 1]
			netHit(q[1], q[2])
			sent += 1
		end
		if sent >= cap then break end
	end
	hitCursor = (start + sent) % n
end

--------------------------------------------------------------------------------
-- 3. PET CONTROL
--------------------------------------------------------------------------------
local PetController = {}

function PetController.Reset()
	assignments = {}
	table.clear(manualPets)
	Hop.shift, Hop.lastRotate, Hop.lastForce, Hop.petCoin, Hop.slots, Hop.origin = 0, 0, 0, {}, {}, nil
end

local function trackProgress(coin, a, now)
	local hp = coin:GetAttribute("Health")
	if hp ~= nil and hp ~= a.lastHealth then
		if a.accepted then a.started = true end
		a.lastHealth = hp
		a.lastProgress = now
		a.quiet = false
	end
	return hp
end

function PetController.Distribute(locations)
	if CONFIG.Mode == "Hop" then return end -- Hop живёт в PetController.HopStep
	local pets = GetEquippedPets()
	if #pets == 0 then return end

	local origin = getRootPos()
	if not origin then return end

	local filter = makeFilter(locations)
	local now = os.clock()
	local busy = {}

	-- 1) check current assignments
	for coin, a in pairs(assignments) do
		local release, penalize = false, false
		if not coin.Parent or not getPos(coin) then
			release = true
		elseif filter and not filter[coinLocation(coin)] then
			release = true
		elseif not a.accepted and not typeAllowed(coin) then -- FIX: размер сундука по HP мог "прыгнуть" посреди добивания
			release = true
		else
			local hp = trackProgress(coin, a, now)
			if hp ~= nil and hp <= 0 then
				release = true
			elseif a.accepted then
				if hp ~= nil then
					local limit = a.started and CONFIG.StuckTimeout or CONFIG.TravelGrace
					if now - a.lastProgress > limit then
						release, penalize = true, true
					end
				elseif now - a.assignedAt > CONFIG.MaxAssignTime then
					release, penalize = true, true
				end
			elseif now - a.assignedAt > CONFIG.MaxAssignTime then
				release, penalize = true, true
			end
		end

		if release then
			assignments[coin] = nil
			if penalize then CoinManager.Reject(coin, a.started and 1.5 or nil) end -- FIX: недобитую монету банить недолго
		else
			for _, id in ipairs(a.pets) do busy[id] = true end
			for id in pairs(a.pending) do busy[id] = true end
		end
	end

	-- петы, которых игрок отправил кликом вручную: не трогаем, пока та монета жива
	for petId, m in pairs(manualPets) do
		local c = m.coin
		local hp = c.Parent and c:GetAttribute("Health")
		if now > m.untilT or not c.Parent or (hp ~= nil and hp <= 0) then
			manualPets[petId] = nil
		else
			busy[petId] = true
		end
	end

	local free = {}
	for _, p in ipairs(pets) do
		if not busy[p.id] then free[#free + 1] = p end
	end
	if #free == 0 then return end

	-- 2) radius (+ rare probe of a farther coin)
	local radius = baseRadius()
	local probeRadius = nil
	if CONFIG.SearchRadius == "auto" and radius ~= math.huge
		and now - Radius.lastProbe >= CONFIG.ProbeInterval then
		probeRadius = radius * CONFIG.ProbeFactor
	end

	local skipSet = assignments
	if next(manualPets) then -- монету, которую ломаешь вручную, автофарм не берёт
		skipSet = table.clone(assignments)
		for _, m in pairs(manualPets) do skipSet[m.coin] = true end
	end
	local list = CoinManager.GetCoins(locations, origin, probeRadius or radius, skipSet)
	local targets, probed = {}, false
	for _, item in ipairs(list) do
		if item.dist <= radius then
			targets[#targets + 1] = item
		elseif not probed then
			probed = true
			Radius.lastProbe = now
			targets[#targets + 1] = item
		end
	end
	if probeRadius and not probed then Radius.lastProbe = now end

	-- порядок монет по режиму
	local mode = CONFIG.Mode
	if mode == "Biggest" or mode == "Smallest" then
		for _, item in ipairs(targets) do
			local hp = item.coin:GetAttribute("Health")
			if type(hp) == "number" and hp > (maxHp[item.coin] or 0) then maxHp[item.coin] = hp end
			item.size = maxHp[item.coin] or 0
		end
		local big = mode == "Biggest"
		table.sort(targets, function(x, y)
			if x.size ~= y.size then
				if big then return x.size > y.size end
				return x.size < y.size
			end
			return x.dist < y.dist
		end)
	end

	-- 3) pet <-> coin: for each coin (nearest first) take the closest free pet
	local idx = 0
	local perCoin = math.min(#pets, math.max(1, math.floor(tonumber(CONFIG.PetsPerCoin) or 1)))
	for _, item in ipairs(targets) do
		if #free == 0 then break end
		local group = {}
		for _ = 1, perCoin do
			if #free == 0 then break end
			local bestI, bestD = 1, math.huge
			for i, p in ipairs(free) do
				local d = p.pos and (p.pos - item.pos).Magnitude or math.huge
				if d < bestD then bestD, bestI = d, i end
			end
			group[#group + 1] = free[bestI].id
			table.remove(free, bestI)
		end

		local coin = item.coin
		local a = {
			id = coinId(coin),
			pets = {}, pending = {},
			accepted = false,
			assignedAt = now,
			lastHealth = coin:GetAttribute("Health"),
			lastProgress = now,
			started = false,
			quiet = false,
		}
		for _, pid in ipairs(group) do a.pending[pid] = true end -- FIX: занят с момента планирования, а не после SendDelay
		assignments[coin] = a
		idx += 1
		task.delay((idx - 1) * CONFIG.SendDelay, function()
			if assignments[coin] == a then sendPets(coin, a, group, false) end
		end)
	end

	-- 4) extra pets -> the "fattest" accepted coins
	if CONFIG.JoinExtraPets and #free > 0 then
		local cands = {}
		for coin, a in pairs(assignments) do
			if a.accepted and coin.Parent and (a.noExtraUntil or 0) < now then
				local hp = coin:GetAttribute("Health")
				if hp and hp > 0 then
					local load = #a.pets
					for _ in pairs(a.pending) do load += 1 end
					cands[#cands + 1] = { coin = coin, a = a, hp = hp, load = load }
				end
			end
		end

		if #cands > 0 then
			local batches = {} -- [cand] = { ids }
			for _, p in ipairs(free) do
				local best, bestScore = nil, -1
				for _, c in ipairs(cands) do
					if c.load < CONFIG.MaxPetsPerCoin then
						local score = c.hp / (c.load + 1) -- estimated kill time
						if score > bestScore then bestScore, best = score, c end
					end
				end
				if not best then break end
				best.load += 1
				batches[best] = batches[best] or {}
				table.insert(batches[best], p.id)
			end
			for c, ids in pairs(batches) do
				for _, pid in ipairs(ids) do c.a.pending[pid] = true end -- FIX
				idx += 1
				task.delay((idx - 1) * CONFIG.SendDelay, function()
					if assignments[c.coin] == c.a then sendPets(c.coin, c.a, ids, true) end
				end)
			end
		end
	end
end

-- HOP-ротация. Пример: 12 монет, 12 петов, PetsPerCoin = 1 -> каждые HopTime сек КАЖДЫЙ пет перелетает на следующую монету
-- (пет i -> монета (i + shift) mod N), все 12 Join Coin уходят одновременно. Никаких "по очереди".
-- Пул = ближайшие floor(петов / PetsPerCoin) монет. Слоты пула постоянные: умершая монета заменяется ближайшей новой
-- в том же слоте, остальные петы не дёргаются. После телепорта пул собирается заново.
-- force = true: переразместить сразу (монета умерла / появилась), не двигая сдвиг.
function PetController.HopStep(locations, force)
	local now = os.clock()
	if force then
		if now - Hop.lastForce < 0.05 then return end
		Hop.lastForce = now
	elseif now - Hop.lastRotate < math.max(0.05, tonumber(CONFIG.HopTime) or 0.3) then
		return
	end

	local origin = getRootPos()
	if not origin then return end
	local pets = GetEquippedPets()
	if #pets == 0 then return end
	if not remotesReady() then return end

	-- петы, отправленные игроком вручную, не трогаем
	for petId, m in pairs(manualPets) do
		local c = m.coin
		local hp = c.Parent and c:GetAttribute("Health")
		if now > m.untilT or not c.Parent or (hp ~= nil and hp <= 0) then manualPets[petId] = nil end
	end
	local skip
	if next(manualPets) then
		skip = {}
		local rest = {}
		for _, m in pairs(manualPets) do skip[m.coin] = true end
		for _, p in ipairs(pets) do
			if not manualPets[p.id] then rest[#rest + 1] = p end
		end
		pets = rest
		if #pets == 0 then return end
	end

	local perCoin = math.max(1, math.floor(tonumber(CONFIG.PetsPerCoin) or 1))
	local want = math.max(1, math.floor(#pets / perCoin))

	local list = CoinManager.GetCoins(locations, origin, baseRadius(), skip)
	local okCoin = {}
	for _, item in ipairs(list) do okCoin[item.coin] = true end

	if not Hop.origin or (origin - Hop.origin).Magnitude > CONFIG.RejectMoveDist then
		Hop.slots, Hop.origin = {}, origin -- телепорт / первый запуск: пул заново
	end

	-- живые монеты остаются в своих слотах, пустые слоты добиваем ближайшими
	local slots, used = {}, {}
	for i = 1, want do
		local c = Hop.slots[i]
		if c and okCoin[c] then slots[i] = c; used[c] = true end
	end
	local ni = 1
	for i = 1, want do
		if not slots[i] then
			while list[ni] and used[list[ni].coin] do ni += 1 end
			local item = list[ni]
			if not item then break end
			slots[i] = item.coin
			used[item.coin] = true
			ni += 1
		end
	end
	local pool = {}
	for i = 1, want do
		if slots[i] then pool[#pool + 1] = slots[i] end
	end
	if #pool == 0 then return end
	Hop.slots = pool

	if not force then
		Hop.lastRotate = now
		Hop.shift += 1
	end
	local C = #pool
	table.sort(pets, function(x, y) return x.id < y.id end) -- стабильный порядок петов

	local old = assignments
	local plan, send = {}, {} -- plan[petId] = монета; send[coin] = { петы, которых надо отправить }
	for i, p in ipairs(pets) do
		local g = math.floor((i - 1) / perCoin)
		local coin = pool[(g + Hop.shift) % C + 1]
		plan[p.id] = coin
		local o = old[coin]
		local there = o and Hop.petCoin[p.id] == coin and (o.pending[p.id] or table.find(o.pets, p.id))
		if not there then -- уже на этой монете (или Join в пути) - не дёргаем
			local t = send[coin]
			if not t then t = {}; send[coin] = t end
			t[#t + 1] = p.id
		end
	end
	for id, coin in pairs(plan) do Hop.petCoin[id] = coin end

	local new = {}
	for _, coin in ipairs(pool) do
		local a = old[coin]
		if a then -- та же монета: оставляем объект (ответы Join Coin в пути попадут в него), убираем ушедших петов
			local keep = {}
			for _, id in ipairs(a.pets) do
				if plan[id] == coin then keep[#keep + 1] = id end
			end
			a.pets = keep
			for id in pairs(a.pending) do
				if plan[id] ~= coin then a.pending[id] = nil end
			end
		else
			a = {
				id = coinId(coin),
				pets = {}, pending = {},
				accepted = false,
				acceptedAt = now, assignedAt = now,
				lastHealth = coin:GetAttribute("Health"),
				lastProgress = now, started = false, quiet = false,
			}
		end
		new[coin] = a
	end
	assignments = new

	for coin, ids in pairs(send) do -- все Join Coin сразу, без SendDelay
		local a = new[coin]
		for _, id in ipairs(ids) do a.pending[id] = true end
		sendPets(coin, a, ids, false)
	end
end

--------------------------------------------------------------------------------
-- 4. AUTOFARM
--------------------------------------------------------------------------------
local AutoFarm = { Enabled = false, Location = nil }
local farmConnections = {}
local runId = 0

-- общий вход "раздай петов заново": в Hop - форс-ротация без сдвига, в остальных режимах - обычная раздача
local function redistribute(loc)
	if CONFIG.Mode == "Hop" then
		PetController.HopStep(loc, true)
	else
		PetController.Distribute(loc)
	end
end

-- key = имя поля в CONFIG: интервал читается каждый цикл, поэтому слайдеры в GUI работают на лету
local function loop(id, key, fn)
	task.spawn(function()
		local lastErr
		while AutoFarm.Enabled and runId == id do
			local ok, err = pcall(fn)
			if not ok and err ~= lastErr then
				lastErr = err
				warn("[Pets] ошибка в цикле " .. key .. ": " .. tostring(err))
			end
			task.wait(math.max(0.01, tonumber(CONFIG[key]) or 0.2))
		end
	end)
end

function AutoFarm.Start(locations)
	if AutoFarm.Enabled then return end
	AutoFarm.Enabled = true
	AutoFarm.Location = locations
	runId += 1
	local id = runId
	PetController.Reset()
	learnNotified = false

	loop(id, "LoopInterval", function()
		PetController.Distribute(AutoFarm.Location)
	end)
	loop(id, "HitInterval", hitAll)

	-- coin broken/spawned -> reassign right away, don't wait for the loop
	local pending = false
	local function quick()
		if pending then return end
		pending = true
		task.defer(function()
			pending = false
			if AutoFarm.Enabled and runId == id then
				pcall(redistribute, AutoFarm.Location)
			end
		end)
	end
	-- Hop: ротация по таймеру HopTime (каждый кадр проверяем, не пора ли)
	local lastHopErr
	table.insert(farmConnections, RunService.Heartbeat:Connect(function()
		if CONFIG.Mode ~= "Hop" then return end
		local ok, err = pcall(PetController.HopStep, AutoFarm.Location)
		if not ok and err ~= lastHopErr then
			lastHopErr = err
			warn("[Pets] ошибка Hop: " .. tostring(err))
		end
	end))
	table.insert(farmConnections, CoinsFolder.ChildRemoved:Connect(function(c)
		if assignments[c] then assignments[c] = nil end
		quick()
	end))
	-- новая монета/сундук: сразу пробуем (и ещё раз после приземления, пока она "падает")
	table.insert(farmConnections, CoinsFolder.ChildAdded:Connect(function()
		task.delay(0.1, quick)
		task.delay(0.5, quick)
		task.delay(1.2, quick)
	end))
	-- телепорт (AFK+TP): игрок оказался в другом месте -> сразу раздаём петов заново,
	-- не дожидаясь следующего тика цикла (на яйце игрок стоит доли секунды)
	local lastPos = getRootPos()
	table.insert(farmConnections, RunService.Heartbeat:Connect(function()
		local p = getRootPos()
		if p and lastPos and (p - lastPos).Magnitude > CONFIG.RejectMoveDist then quick() end
		if p then lastPos = p end
	end))
	-- монета добита (Health <= 0): сразу освобождаем петов, не ждём анимацию исчезновения
	table.insert(farmConnections, RunService.Heartbeat:Connect(function()
		if not CONFIG.FastRelease then return end
		local freed = false
		for coin, a in pairs(assignments) do
			local hp = coin:GetAttribute("Health")
			if hp ~= nil and hp <= 0 and a.accepted then
				assignments[coin] = nil
				freed = true
			end
		end
		if freed then quick() end
	end))
	-- the game fires "Remove Coin" before the folder is removed (there's a fade-out animation)
	if Library then
		pcall(function()
			local ev = findRemote(Library.Network.Fired, "_remoteEvent", "RemoteEvent", "Remove Coin")
			if not ev then return end
			table.insert(farmConnections, ev.OnClientEvent:Connect(function(cid)
				for coin, a in pairs(assignments) do
					if a.id == tostring(cid) then assignments[coin] = nil end
				end
				quick()
			end))
		end)
	end
end

function AutoFarm.Stop()
	AutoFarm.Enabled = false
	runId += 1
	PetController.Reset()
	for _, c in ipairs(farmConnections) do c:Disconnect() end
	table.clear(farmConnections)
end

function AutoFarm.SetLocation(locations)
	AutoFarm.Location = locations
end

-- то же самое, что выключить и включить чекбокс: сброс назначений и отказов, новые циклы.
-- GUI вызывает это после любой смены настроек, чтобы фарм не "залипал".
function AutoFarm.Restart()
	if not AutoFarm.Enabled then return end
	local loc = AutoFarm.Location
	AutoFarm.Stop()
	table.clear(CoinManager.Rejected)
	-- если Start упал с ошибкой, пробуем ещё раз: фарм не должен остаться выключенным из-за одной ошибки
	local ok, err = pcall(AutoFarm.Start, loc)
	if not ok then
		warn("[Pets] ошибка при перезапуске (пробую ещё раз): " .. tostring(err))
		AutoFarm.Enabled = false
		task.wait(0.5)
		pcall(AutoFarm.Start, loc)
	end
end

-- types: nil / {} = ломать все группы
--   { "Chests", "Diamonds", "Presents", ... }  (имена из GetCoinTypes; регистр не важен, "ALL: chest" тоже понимается)
-- Незнакомое имя группы тоже принимается: она может появиться на карте позже (например из сохранённого конфига).
function AutoFarm.SetCoinTypes(types)
	local groups, n = {}, 0
	local function add(entry)
		local name = (tostring(entry):gsub("^%s*[Aa][Ll][Ll]%s*:%s*", ""))
		name = name:match("^%s*(.-)%s*$")
		if name == "" then return end
		local mapped = CATEGORY_GROUP[name:lower()] -- старый формат: "chest", "coin"...
		local key = normKey(mapped or name)
		if key == normKey("Chests") then -- "Chests" = все размеры сразу
			for _, sz in ipairs({ "Small Chests", "Medium Chests", "Large Chests" }) do
				groups[normKey(sz)] = true
			end
		else
			groups[key] = true
		end
		n += 1
	end

	if type(types) == "table" then
		for k, v in pairs(types) do
			if type(k) == "number" then
				add(v)
			elseif v then
				add(k)
			end
		end
	elseif type(types) == "string" and types ~= "" then
		add(types)
	end

	TypeFilter.groups = (n > 0) and groups or nil
end

-- Игрок сам кликнул монету: сервер перекинул этих петов на неё, старые запросы автофарма для них мертвы.
-- Выкидываем их из наших назначений и сразу раздаём остальных петов заново.
function AutoFarm.OnManualJoin(cid, pets)
	if not AutoFarm.Enabled or type(pets) ~= "table" then return end
	cid = tostring(cid)
	local petSet, any = {}, false
	for _, id in pairs(pets) do petSet[tostring(id)] = true; any = true end
	if not any then return end

	local target
	for coin in pairs(CoinManager.AllCoins) do
		if coinId(coin) == cid then target = coin break end
	end
	local holdUntil = os.clock() + (tonumber(CONFIG.ManualHold) or 20)
	for coin, a in pairs(assignments) do
		if coin ~= target then
			local keep = {}
			for _, id in ipairs(a.pets) do
				if not petSet[id] then keep[#keep + 1] = id end
			end
			a.pets = keep
			for id in pairs(petSet) do a.pending[id] = nil end
			if #a.pets == 0 and next(a.pending) == nil then assignments[coin] = nil end
		end
	end
	if target then
		for id in pairs(petSet) do manualPets[id] = { coin = target, untilT = holdUntil } end
	end
	task.defer(function()
		if AutoFarm.Enabled then pcall(redistribute, AutoFarm.Location) end
	end)
end

-- хук только на ручные клики игрока (checkcaller() = false): запоминаем, каких петов он отправил и на какую монету
_G.PetsManualJoin = function(...)
	local af = _G.PetTools and _G.PetTools.AutoFarm
	if af and af.OnManualJoin then af.OnManualJoin(...) end
end
if hookmetamethod and getnamecallmethod and newcclosure and checkcaller and not _G.PetsManualHooked then
	_G.PetsManualHooked = true
	local oldNC
	oldNC = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
		if getnamecallmethod() == "InvokeServer" and not checkcaller() then
			local a, b = ...
			if type(a) == "string" and tonumber(a) and type(b) == "table"
				and type(b[1]) == "string" and string.sub(b[1], 1, 2) == "id"
			then
				local h = _G.PetsManualJoin
				if h then task.defer(h, a, table.clone(b)) end
			end
		end
		return oldNC(self, ...)
	end))
end

-- режимы: "Nearest" | "Biggest" | "Smallest" | "Hop"
function AutoFarm.SetMode(mode)
	CONFIG.Mode = mode
	table.clear(lastHop)
	if AutoFarm.Enabled then AutoFarm.Restart() end
end


--------------------------------------------------------------------------------
-- 5. SAFE FARM: автофарм из-под земли
--   SafeStart(locations): телепорт в выбранную локацию -> ниже на CONFIG.SafeDepth студов,
--   вокруг невидимая закрытая коробка (пол/потолок/стены) + ноуклип, позиция каждый кадр зажимается внутри.
--   Сам фарм - тот же AutoFarm (Start/Stop внутри). SafeStop: фарм стоп, игрока поднимает обратно наверх.
--------------------------------------------------------------------------------
local SAFE_NAME = "SafeTPBox_Farm"
local Safe = {
	Enabled = false, Gen = 0, Conns = {},
	Box = nil, Info = nil, Anchor = nil, Loc = nil,
	Saved = setmetatable({}, { __mode = "k" }),
}
for _, o in ipairs(Workspace:GetChildren()) do
	if o.Name == SAFE_NAME then pcall(function() o:Destroy() end) end
end

local function getRoot()
	local ch = LocalPlayer.Character
	return ch and ch:FindFirstChild("HumanoidRootPart")
end

local function safeFootOffset()
	local ch = LocalPlayer.Character
	local hum = ch and ch:FindFirstChildOfClass("Humanoid")
	local root = ch and ch:FindFirstChild("HumanoidRootPart")
	local off = 3
	if hum and root then
		off = hum.HipHeight + root.Size.Y / 2
		local ok, bbCF, bbSize = pcall(function() return ch:GetBoundingBox() end)
		if ok and bbCF and bbSize then
			local viaBox = root.Position.Y - (bbCF.Position.Y - bbSize.Y / 2)
			if viaBox > off and viaBox < 12 then off = viaBox end
		end
	end
	return off
end

local function safeRelease() -- вернуть CanCollide частям персонажа
	for d, was in pairs(Safe.Saved) do
		if d.Parent then pcall(function() d.CanCollide = was end) end
		Safe.Saved[d] = nil
	end
end

local function safeDestroyBox()
	if Safe.Box then pcall(function() Safe.Box:Destroy() end) end
	Safe.Box, Safe.Info = nil, nil
end

-- коробка вокруг pos (pos = центр HumanoidRootPart внутри коробки)
local function safeBuildBox(pos)
	local foot = safeFootOffset()
	local S, H, T = CONFIG.SafeSize, CONFIG.SafeHeight, CONFIG.SafeThick
	local floorTop = pos.Y - foot - 0.2
	local i = Safe.Info
	if Safe.Box and Safe.Box.Parent and i and i.cx == pos.X and i.cz == pos.Z and math.abs(i.floorTop - floorTop) < 0.75 then
		return
	end
	safeDestroyBox()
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
		p.Parent = parent or Workspace
		return p
	end
	local W = S + 2 * T
	local midY = floorTop + H / 2
	local floor = mk(SAFE_NAME, Vector3.new(W, T, W), Vector3.new(cx, floorTop - T / 2, cz))
	mk("Ceiling", Vector3.new(W, T, W), Vector3.new(cx, floorTop + H + T / 2, cz), floor)
	mk("WallPX", Vector3.new(T, H, W), Vector3.new(cx + S / 2 + T / 2, midY, cz), floor)
	mk("WallNX", Vector3.new(T, H, W), Vector3.new(cx - S / 2 - T / 2, midY, cz), floor)
	mk("WallPZ", Vector3.new(W, H, T), Vector3.new(cx, midY, cz + S / 2 + T / 2), floor)
	mk("WallNZ", Vector3.new(W, H, T), Vector3.new(cx, midY, cz - S / 2 - T / 2), floor)
	Safe.Box = floor
	Safe.Info = { cx = cx, cz = cz, floorTop = floorTop, foot = foot }
end

local function safeStanding(pos)
	local i = Safe.Info
	if not (Safe.Box and Safe.Box.Parent and i) then return false end
	local h = CONFIG.SafeSize / 2
	return math.abs(pos.X - i.cx) <= h and math.abs(pos.Z - i.cz) <= h
		and pos.Y >= i.floorTop and pos.Y <= i.floorTop + CONFIG.SafeHeight
end

-- якорь = монета, ближайшая к центру выбранной локации (если выбрано несколько - берём ту, где монет больше)
local function safePickAnchor(locations)
	local filter = makeFilter(locations)
	local byLoc = {}
	for coin in pairs(CoinManager.AllCoins) do
		if coin.Parent then
			local loc = coinLocation(coin)
			if not filter or filter[loc] then
				local pos = getPos(coin)
				if pos then
					local e = byLoc[loc]
					if not e then e = { n = 0, sum = Vector3.zero, list = {} }; byLoc[loc] = e end
					e.n += 1
					e.sum += pos
					e.list[#e.list + 1] = pos
				end
			end
		end
	end
	local bestLoc, best
	for loc, e in pairs(byLoc) do
		if not best or e.n > best.n then bestLoc, best = loc, e end
	end
	if not best then return nil end
	local c = best.sum / best.n
	local near, nd
	for _, pos in ipairs(best.list) do
		local d = ((pos.X - c.X) ^ 2 + (pos.Z - c.Z) ^ 2)
		if not nd or d < nd then near, nd = pos, d end
	end
	return near + Vector3.new(0, 3, 0), bestLoc
end

local function safeGoTo(anchor)
	local root = getRoot()
	if not root then return false end
	local low = anchor - Vector3.new(0, CONFIG.SafeDepth, 0)
	safeBuildBox(low)
	root.CFrame = CFrame.new(low) * root.CFrame.Rotation
	pcall(function()
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end)
	return true
end

local function safeNoclip()
	if not (Safe.Enabled and Safe.Box) then return end
	local ch = LocalPlayer.Character
	if not ch then return end
	for _, d in ipairs(ch:GetDescendants()) do
		if d:IsA("BasePart") then
			if Safe.Saved[d] == nil then Safe.Saved[d] = d.CanCollide end
			if d.CanCollide then d.CanCollide = false end
		end
	end
end

local function safeHold() -- каждый кадр: игрок не вылетает из коробки и не падает ниже пола
	safeNoclip()
	local i = Safe.Info
	local root = getRoot()
	if not (Safe.Enabled and i and Safe.Box and Safe.Box.Parent and root) then return end
	local p = root.Position
	local half = CONFIG.SafeSize / 2
	local dx, dz = p.X - i.cx, p.Z - i.cz
	local ceilY = i.floorTop + CONFIG.SafeHeight
	if math.abs(dx) > half + 8 or math.abs(dz) > half + 8 or p.Y < i.floorTop - 8 or p.Y > ceilY + 8 then
		safeRelease() -- унесло чужим телепортом: ноуклип снимаем, цикл ниже вернёт игрока в коробку
		return
	end
	local lim = half - 1.5
	local nx, nz = math.clamp(dx, -lim, lim), math.clamp(dz, -lim, lim)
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
end

function AutoFarm.IsSafe()
	return Safe.Enabled
end

function AutoFarm.SafeStart(locations)
	if Safe.Enabled then
		AutoFarm.Location = locations
		return
	end
	Safe.Enabled = true
	Safe.Gen += 1
	local gen = Safe.Gen
	Safe.Anchor, Safe.Loc = nil, nil

	AutoFarm.Stop()
	AutoFarm.Start(locations)

	table.insert(Safe.Conns, RunService.Stepped:Connect(safeNoclip))
	table.insert(Safe.Conns, RunService.Heartbeat:Connect(function()
		local ok, err = pcall(safeHold)
		if not ok then warn("[Pets] SafeFarm hold: " .. tostring(err)) end
	end))

	task.spawn(function()
		while Safe.Enabled and Safe.Gen == gen do
			pcall(function()
				local root = getRoot()
				if not root then return end
				local filter = makeFilter(AutoFarm.Location)
				local locChanged = Safe.Loc ~= nil and filter ~= nil and not filter[Safe.Loc]
				if Safe.Anchor and not locChanged and safeStanding(root.Position) then return end
				-- нужно (пере)спрятаться: первый запуск, сменили локацию, респавн или унесло телепортом
				local anchor, loc = safePickAnchor(AutoFarm.Location)
				if not anchor then return end -- монет выбранной локации пока нет (другой мир?) - ждём
				Safe.Anchor, Safe.Loc = anchor, loc
				safeGoTo(anchor)
				task.defer(function()
					if AutoFarm.Enabled and Safe.Enabled then pcall(redistribute, AutoFarm.Location) end
				end)
			end)
			task.wait(math.max(0.1, tonumber(CONFIG.SafeCheck) or 0.5))
		end
	end)
end

function AutoFarm.SafeStop()
	if not Safe.Enabled then return end
	Safe.Enabled = false
	Safe.Gen += 1
	AutoFarm.Stop()
	for _, c in ipairs(Safe.Conns) do c:Disconnect() end
	table.clear(Safe.Conns)
	-- поднимаем игрока обратно наверх ДО того, как уберём коробку (иначе улетит под карту)
	local root = getRoot()
	if root and Safe.Anchor and safeStanding(root.Position) then
		root.CFrame = CFrame.new(Safe.Anchor) * root.CFrame.Rotation
		pcall(function()
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end)
	end
	safeRelease()
	safeDestroyBox()
	Safe.Anchor, Safe.Loc = nil, nil
end

_G.PetTools = {
	GetPetCount = function() return #GetEquippedPets() end, -- сколько петов сейчас экипировано
	CoinManager = CoinManager,
	PetController = PetController,
	AutoFarm = AutoFarm,
	Config = CONFIG,
	Destroy = function()
		AutoFarm.SafeStop()
		AutoFarm.Stop()
		for _, c in ipairs(CoinManager.Connections) do c:Disconnect() end
		table.clear(CoinManager.Connections)
	end,
}
