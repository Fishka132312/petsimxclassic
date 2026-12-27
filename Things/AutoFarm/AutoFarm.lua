-- AutoFarm v2: авто-фарм монет питомцами + выбор типов монет + Safe Farm (фарм из-под земли).ячсясчся
-- Управляется GUI (petsimx.lua) через глобальный объект PetTools (поля: AutoFarm, CoinManager, PetController, Config, GetPetCount, Destroy).
--   AutoFarm.Start(locations) / Stop() / Restart() / SetLocation(...) / SetMode(mode) / SafeStart(locations) / SafeStop()
--   AutoFarm.SetCoinTypes({ "Small Chests", "Diamonds", ... })  -- какие группы монет ломать (пусто/nil = все)
--   CoinManager.GetCoinTypes()  -- список групп: Coins, Chests, Safes, Vaults + найденные на карте
--   PetTools.Config             -- CONFIG ниже; интервалы читаются каждый цикл, поэтому меняются на лету
-- Повторный запуск: PetTools.Destroy() гасит прошлую копию (RUN_ID отсекает наложение запусков).
-- Закрытие GUI: env.PetsSignal вызывает Destroy (циклы, коннекты, коробка Safe Farm, хуки становятся пассивными).
--
-- Как работает:
--  1. Ремоуты "Join Coin" / "Farm Coin" вызываются через helper-ы Library.Network (как это делает игра).
--     Старый хук __namecall остаётся запасным вариантом, если ремоуты найти не удалось.
--  2. Пропускаются монеты, которые сервер всё равно отклонит: закрытые зоны (PreventClick),
--     ещё падающие монеты (HasLanded), монеты с Health <= 0.
--  3. Радиус поиска подстраивается под CoinGrabDistance игры, раз в ProbeInterval сек проверяется дальность.
--  4. К монете берётся ближайший пет; если монет меньше, чем петов, лишние петы идут на самые толстые монеты.
--  5. Удары: пока урона нет - шлём часто; когда Health падает - не спамим; если урон встал - возобновляем,
--     после 3 таких случаев бьём постоянно (как в старой версии). Бьют только петы, принятые сервером.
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

	-- LEGIT mode (AutoFarm.SetLegit(true)): coins are selected through the game's own click logic (Signal "Select Coin"),
	-- so pets run to the coin and hit it themselves. One coin request at a time with a human-like delay.
	-- Hit remotes are only a fallback when a coin's Health has not dropped for LegitFallback seconds (0 = never).
	LegitPetsPerCoin = 1,     -- pets sent per coin (each pet is sent by its own click)
	LegitJoinExtra   = true,  -- idle pets join already taken coins
	LegitClickDelay  = 0.4,   -- base delay between two coin requests (randomized +-20%)
	LegitMode        = "Nearest", -- "Nearest" | "Biggest" | "Smallest"
	LegitFallback    = 3,

	-- Legit egg trip (AutoFarm.SetLegitEgg): teleporter to the first farm location -> farm LegitEggFarmTime -> teleporter to the first location of the egg's world
	-- -> walk -> open eggs for LegitEggOpenTime (or until the balance is spent) -> teleporter back to the first farm location
	LegitEggFarmTime      = 300,  -- sec of farming between egg trips (GUI: 1 min .. 1 h)
	LegitEggUntilBroke    = false, -- true: ignore LegitEggOpenTime, open until the balance is spent
	LegitEggOpenTime      = 300,  -- max sec spent opening eggs per trip (GUI: 1 min .. 10 h)
	LegitEggStandDist     = 6,    -- studs from the egg center to stand at
	LegitEggNearDist      = 60,   -- closer than this to the egg (or to selected coins on return) = no teleport needed
	LegitEggWalkTimeout   = 120,  -- sec to walk to the egg
	LegitEggLeaveDist     = 12,   -- studs to walk away from the egg when done
	LegitEggLeaveWait     = 1.5,  -- sec to wait after walking away, before the teleport
	LegitEggRetryCooldown = 60,   -- sec before another trip after a failed one

	-- Potions (boosts) during legit farm + egg trips (AutoFarm.SetBoosts / GUI: Farm Settings (Legit))
	BoostCheck  = 1,   -- sec between potion checks
	BoostRefill = 3,   -- use the next potion when the active one has this many sec left (or is not active)
	BoostMinUse = 0.5, -- farm potions: use a new one only if the farm time left is at least this share of its duration
	BoostHoldMax = 0.5, -- farm potions: when the farm time is over, keep farming while the active potion has at most this share of its duration left

	-- ручная правка размера сундука, если авто-определение ошиблось.
	-- Ключ = название монеты (с локацией или без, регистр не важен), значение = "Small" | "Medium" | "Large"
	-- пример: ChestSizeOverrides = { ["Giant Rainbow Chest"] = "Medium", ["Mystic Chest"] = "Large" }
	ChestSizeOverrides = {},

	-- ТЕЛЕПОРТЫ (AFK+TP из EggsOpen): если персонаж сместился больше чем на столько студов,
	-- отказы сервера ("далеко" и т.п.) считаются устаревшими и монеты пробуются заново сразу.
	RejectMoveDist = 25,

	-- SAFE FARM: прячет игрока под землю в выбранной локации (как Safe Teleport у яиц), вокруг строится закрытая коробка
	GingerDepth = 30, -- глубина под локацией, пока ждём сундук (больше = ниже)
	GingerFightDepth = 12, -- глубина под локацией, пока петы бьют сундук (меньше = выше)
	GingerLootWait = 1.5, -- сколько секунд ждать лут перед возвратом
	GingerChestGap = 6, -- на сколько студов ниже НИЗА сундука прятаться (в сундуке - увеличь)
	SafeDepth  = 30, -- на сколько студов ниже монет прятаться (не фармит на глубине -> уменьши, например 8)
	SafeSize   = 16, -- внутренний размер коробки (X и Z)
	SafeHeight = 12, -- высота коробки
	SafeThick  = 4,  -- толщина стенок
	SafeCheck  = 0.5, -- как часто проверять, что игрок всё ещё в коробке (респавн, смена мира, смена локации)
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

local env = (getgenv and getgenv()) or _G
local RUN_ID = (env.__PetToolsRun or 0) + 1
env.__PetToolsRun = RUN_ID
env.__PetToolsOff = false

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
				and not env.__PetToolsOff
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
		installHook()
	end
else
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

local seenLocs = {} -- [location] = true

-- locations of ALL worlds (not only the current one), grouped by world
function CoinManager.GetLocationNames()
	local areas = Library and Library.Directory and Library.Directory.Areas
	if type(areas) ~= "table" then areas = {} end
	for name, def in pairs(areas) do
		if type(def) == "table" and def.world ~= nil then seenLocs[tostring(name)] = true end
	end
	for coin in pairs(CoinManager.AllCoins) do
		seenLocs[coinLocation(coin)] = true
	end

	local names, set, worldOf = {}, {}, {}
	for name in pairs(seenLocs) do
		set[name] = true
		names[#names + 1] = name
		local def = areas[name]
		worldOf[name] = type(def) == "table" and def.world ~= nil and tostring(def.world) or "~"
	end
	pcall(scanLocationUi, set)
	table.sort(names, function(a, b)
		if worldOf[a] ~= worldOf[b] then return worldOf[a] < worldOf[b] end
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

-- Legit state: requested[coinId] = time of the last click we made; hooked = Join Coin calls can be observed.
local Legit = { on = false, paused = false, requested = {}, sel = {}, nextAt = 0, hooked = (hookmetamethod and getnamecallmethod and newcclosure and checkcaller) ~= nil }

local function cfgMode()
	if Legit.on then
		local m = CONFIG.LegitMode
		if m == "Biggest" or m == "Smallest" then return m end
		return "Nearest"
	end
	return CONFIG.Mode
end

local function legitGap()
	local base = math.max(0.05, tonumber(CONFIG.LegitClickDelay) or 0.4)
	return base * (0.8 + math.random() * 0.4)
end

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
			if Legit.on then
				local fb = tonumber(CONFIG.LegitFallback) or 0
				fire = not Legit.paused and not _G.RankTripBusy and fb > 0 and now - a.lastProgress > fb
			elseif not a.started or Learn.needRepeat then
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
	local reps = Legit.on and 1 or math.max(1, math.floor(tonumber(CONFIG.HitsPerPet) or 1))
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
	table.clear(Legit.requested)
	Legit.nextAt = 0
	Legit.paused = false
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
	if Legit.on then return PetController.LegitStep(locations) end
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

-- LEGIT step: the game's own click logic does the work. Signal "Select Coin" makes the game call Join Coin itself,
-- set the pet's local target (so pets really run to the coin) and send Farm Coin when they arrive.
-- Our hook (OnManualJoin) sees those Join Coin calls and records which pets went to which coin.
-- One coin request per step, spaced by legitGap(). Never click a coin when all pets already sit on it (the game would toggle them off).
-- One click = one pet: if the game is set to group select (Settings.PetsControl = 2) it is switched to single select only for this call.
local function legitSelect(coin)
	local okS, settings = pcall(function() return Library.Save.Get().Settings end)
	local group = okS and type(settings) == "table" and settings.PetsControl == 2
	if group then settings.PetsControl = 1 end
	pcall(Library.Signal.Fire, "Select Coin", coin)
	if group then
		task.wait(0.15)
		settings.PetsControl = 2
	end
end

-- the game fires "Coin Selected" after a successful Join Coin; only then it marks the pet as farming
if Library and Library.Signal and Library.Signal.Fired then
	pcall(function()
		table.insert(CoinManager.Connections, Library.Signal.Fired("Coin Selected"):Connect(function(cid)
			Legit.sel[tostring(cid)] = os.clock()
		end))
	end)
end

function PetController.LegitStep(locations)
	if Legit.paused or _G.RankTripBusy then return end
	if not (Library and Library.Signal and Library.Signal.Fire) then return end
	local pets = GetEquippedPets()
	local total = #pets
	if total == 0 then return end
	local origin = getRootPos()
	if not origin then return end

	local filter = makeFilter(locations)
	local now = os.clock()
	local used = 0

	for coin, a in pairs(assignments) do
		local release, penalize = false, false
		if not coin.Parent or not getPos(coin) then
			release = true
		elseif filter and not filter[coinLocation(coin)] then
			release = true
		else
			local hp = trackProgress(coin, a, now)
			if hp ~= nil and hp <= 0 then
				release = true
			elseif not a.accepted and Legit.hooked and now - a.firedAt > 2.5 then
				release, penalize = true, true -- no Join Coin seen: the game refused or ignored the click
			elseif hp ~= nil then
				local limit = a.started and CONFIG.StuckTimeout or CONFIG.TravelGrace
				if now - a.lastProgress > limit then release, penalize = true, true end
			elseif now - a.assignedAt > CONFIG.MaxAssignTime then
				release, penalize = true, true
			end
		end
		if release then
			assignments[coin] = nil
			if penalize then CoinManager.Reject(coin, a.started and 1.5 or nil) end
		else
			used += math.max(#a.pets, a.fired)
		end
	end

	local skip = table.clone(assignments)
	for petId, m in pairs(manualPets) do
		local c = m.coin
		local hp = c.Parent and c:GetAttribute("Health")
		if now > m.untilT or not c.Parent or (hp ~= nil and hp <= 0) then
			manualPets[petId] = nil
		else
			used += 1
			skip[c] = true
		end
	end

	local free = total - used
	if free <= 0 or now < Legit.nextAt then return end

	local clicks = math.min(free, math.max(1, math.floor(tonumber(CONFIG.LegitPetsPerCoin) or 1)))

	local list = CoinManager.GetCoins(locations, origin, baseRadius(), skip)
	local mode = cfgMode()
	if mode == "Biggest" or mode == "Smallest" then
		for _, item in ipairs(list) do
			local hp = item.coin:GetAttribute("Health")
			if type(hp) == "number" and hp > (maxHp[item.coin] or 0) then maxHp[item.coin] = hp end
			item.size = maxHp[item.coin] or 0
		end
		local big = mode == "Biggest"
		table.sort(list, function(x, y)
			if x.size ~= y.size then
				if big then return x.size > y.size end
				return x.size < y.size
			end
			return x.dist < y.dist
		end)
	end

	local target, a
	if list[1] then
		target = list[1].coin
		a = {
			id = coinId(target),
			pets = {}, pending = {},
			accepted = false,
			assignedAt = now,
			lastHealth = target:GetAttribute("Health"),
			lastProgress = now,
			started = false,
			quiet = false,
			fired = clicks,
			firedAt = now,
		}
		assignments[target] = a
	elseif CONFIG.LegitJoinExtra == true then
		local bestScore
		for coin, as in pairs(assignments) do
			local hp = coin:GetAttribute("Health")
			local load = math.max(#as.pets, as.fired)
			if as.accepted and coin.Parent and hp and hp > 0 and load < CONFIG.MaxPetsPerCoin then
				local score = hp / (load + 1)
				if not bestScore or score > bestScore then target, a, bestScore = coin, as, score end
			end
		end
		if not target then return end
		clicks = 1
		a.fired = math.min(total, math.max(#a.pets, a.fired) + 1)
	else
		return
	end

	Legit.nextAt = now + legitGap() * clicks
	local id = a.id
	-- slider at max and no pet busy: the game's "Group Select Coin" sends all pets with one click
	local group = used == 0 and clicks >= total and total > 1 and list[1] ~= nil
	task.spawn(function()
		for i = 1, group and 1 or clicks do
			if i > 1 then task.wait(legitGap() * 0.5) end
			if not Legit.on or assignments[target] ~= a then return end
			local t0 = os.clock()
			Legit.requested[id] = t0
			if group then
				pcall(Library.Signal.Fire, "Group Select Coin", target)
			else
				legitSelect(target)
			end
			-- the game takes the closest not farming pet per click, so wait for its reply before the next click
			while Legit.on and assignments[target] == a and (Legit.sel[id] or 0) < t0 and os.clock() - t0 < 1.5 do
				task.wait(0.03)
			end
			if (Legit.sel[id] or 0) < t0 then
				a.fired = math.max(#a.pets, a.fired - (clicks - i + 1))
				return
			end
		end
	end)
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
	if CONFIG.Mode == "Hop" and not Legit.on then
		PetController.HopStep(loc, true)
	else
		PetController.Distribute(loc)
	end
end

-- key = имя поля в CONFIG: интервал читается каждый цикл, поэтому слайдеры в GUI работают на лету
local function loop(id, key, fn)
	task.spawn(function()
		while AutoFarm.Enabled and runId == id do
			pcall(fn)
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
	table.insert(farmConnections, RunService.Heartbeat:Connect(function()
		if CONFIG.Mode ~= "Hop" or Legit.on then return end
		pcall(PetController.HopStep, AutoFarm.Location)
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

-- Legit flag survives Stop/Restart; call SetLegit before Start. Safe Farm always runs in fast mode.
function AutoFarm.SetLegit(on)
	Legit.on = on and true or false
end

function AutoFarm.IsLegit()
	return Legit.on
end

-- то же самое, что выключить и включить чекбокс: сброс назначений и отказов, новые циклы.
-- GUI вызывает это после любой смены настроек, чтобы фарм не "залипал".
function AutoFarm.Restart()
	if not AutoFarm.Enabled then return end
	if Legit.on then -- legit reads config and location live; a restart would re-click coins the pets already sit on (the game toggles them off)
		pcall(redistribute, AutoFarm.Location)
		return
	end
	local loc = AutoFarm.Location
	AutoFarm.Stop()
	table.clear(CoinManager.Rejected)
	-- если Start упал с ошибкой, пробуем ещё раз: фарм не должен остаться выключенным из-за одной ошибки
	local ok = pcall(AutoFarm.Start, loc)
	if not ok then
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
	if type(pets) == "table" and AutoFarm.GingerJoined and AutoFarm.GingerJoined(cid, pets) then return end
	if not AutoFarm.Enabled or type(pets) ~= "table" then return end
	cid = tostring(cid)
	local petSet, any = {}, false
	for _, id in pairs(pets) do petSet[tostring(id)] = true; any = true end
	if not any then return end

	local target
	for coin in pairs(CoinManager.AllCoins) do
		if coinId(coin) == cid then target = coin break end
	end
	-- Legit: this Join Coin was made by the game for our own click -> record the pets on that assignment, not a manual hold
	if Legit.on and target and Legit.requested[cid] and os.clock() - Legit.requested[cid] < 8 then
		local a = assignments[target]
		if a then
			local now = os.clock()
			local have = {}
			for _, id in ipairs(a.pets) do have[id] = true end
			for id in pairs(petSet) do
				if not have[id] then a.pets[#a.pets + 1] = id end
			end
			if not a.accepted then
				a.accepted = true
				a.acceptedAt = now
				a.lastProgress = now
				a.lastHealth = target:GetAttribute("Health")
			end
			return
		end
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

local function safeGoTo(anchor, depth)
	local root = getRoot()
	if not root then return false end
	local low = anchor - Vector3.new(0, depth or CONFIG.SafeDepth, 0)
	safeBuildBox(low)
	root.CFrame = CFrame.new(low) * root.CFrame.Rotation
	pcall(function()
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end)
	return true
end

local function safeNoclip()
	if not (Safe.Enabled and Safe.Box) or (_G.RankTripBusy and not _G.GingerBusy) then return end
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
	if _G.RankTripBusy and not _G.GingerBusy then safeRelease() return end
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

-- Point above the middle of the selected location (the same spot Safe Farm hides under); returns nil while no coins of it are loaded.
function AutoFarm.GetAnchor(locations)
	local anchor, loc = safePickAnchor(locations)
	return anchor, loc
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
	Legit.on = false
	AutoFarm.Start(locations)

	table.insert(Safe.Conns, RunService.Stepped:Connect(safeNoclip))
	table.insert(Safe.Conns, RunService.Heartbeat:Connect(function()
		pcall(safeHold)
	end))

	task.spawn(function()
		while Safe.Enabled and Safe.Gen == gen do
			pcall(function()
				local root = getRoot()
				if not root or _G.RankTripBusy then return end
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

function AutoFarm.SafeStop(keepDown) -- keepDown: не поднимать наверх (коробка остаётся, игрок стоит в ней)
	if not Safe.Enabled then return end
	Safe.Enabled = false
	Safe.Gen += 1
	AutoFarm.Stop()
	for _, c in ipairs(Safe.Conns) do c:Disconnect() end
	table.clear(Safe.Conns)
	-- поднимаем игрока обратно наверх ДО того, как уберём коробку (иначе улетит под карту)
	local root = getRoot()
	if not keepDown and root and Safe.Anchor and safeStanding(root.Position) then
		root.CFrame = CFrame.new(Safe.Anchor) * root.CFrame.Rotation
		pcall(function()
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end)
	end
	safeRelease()
	if not keepDown then
		safeDestroyBox()
		Safe.Anchor, Safe.Loc = nil, nil
	end
end

--------------------------------------------------------------------------------
-- 6. LEGIT EGG TRIP (only while Legit farm is on)
--   Cycle: teleporter to the first farm location -> farm CONFIG.LegitEggFarmTime -> pause pet control, teleporter to the first
--   location of the egg's world (only by pressing buttons in the game's teleport window), walk to the egg like a character (pathfinding + jumps),
--   open eggs until the balance can't pay for one purchase -> teleport back to the farm area, resume Legit farm.
--   AutoFarm.SetLegitEgg(on, egg, amount) / AutoFarm.GetLegitEggStatus(). Eggs are opened by the Eggs tab's Auto Open Eggs.
--   While Legit.paused is true, LegitStep and the hit fallback do nothing (pets just follow the player).
--------------------------------------------------------------------------------
local LegitEgg = { on = false, egg = nil, amount = 1, token = 0, status = "Off", opened = 0, retryAt = {} }

do
	local PathfindingService = game:GetService("PathfindingService")
	local teleportFn, teleportFnSearched = nil, false

	local function timed(sec, fn, ...)
		local args, res = table.pack(...), nil
		task.spawn(function()
			res = table.pack(pcall(fn, table.unpack(args, 1, args.n)))
		end)
		local t0 = os.clock()
		while not res and os.clock() - t0 < sec do task.wait(0.05) end
		return res or table.pack(false, "timeout")
	end

	local function charParts()
		local ch = LocalPlayer.Character
		local hum = ch and ch:FindFirstChildOfClass("Humanoid")
		local root = ch and ch:FindFirstChild("HumanoidRootPart")
		if hum and root and hum.Health > 0 then return hum, root end
		return nil
	end

	local function flat(a, b)
		return Vector2.new(a.X - b.X, a.Z - b.Z).Magnitude
	end

	-- ===== money =====
	local function eggDef(egg)
		local ok, d = pcall(function() return Library.Directory.Eggs[egg] end)
		return ok and type(d) == "table" and d or nil
	end

	local function balanceOf(currency)
		local ok, v = pcall(function()
			local save = Library.Save.Get()
			if not save then return nil end
			local d = Library.Directory.Currency and Library.Directory.Currency[currency]
			if Library.Shared.IsHardcore and d and d.HardcoreSeparate then
				return (save.HardcoreCurrency and save.HardcoreCurrency[currency]) or 0
			end
			return save[currency] or 0
		end)
		return ok and tonumber(v) or nil
	end

	local function costOf(def)
		local hc = false
		pcall(function() hc = Library.Shared.IsHardcore and true or false end)
		return tonumber(hc and def.hardcoreCost or def.cost)
	end

	-- returns cost per egg, balance (either can be nil when unreadable; then the server decides)
	local function moneyInfo(egg)
		local def = eggDef(egg)
		if not def then return nil, nil end
		return costOf(def), balanceOf(def.currency)
	end

	-- largest purchase size (8 / 3 / 1, not above the wanted one) the balance pays for; nil = can't pay for anything
	local function pickAmount(egg, want)
		local cost, have = moneyInfo(egg)
		if not (cost and have) then return want end
		for _, m in ipairs({ 8, 3, 1 }) do
			if m <= want and have >= cost * m then return m end
		end
		return nil
	end

	-- ===== egg lookup =====
	local function findEggCenter(egg)
		local roots = {}
		local okM, map = pcall(function() return Library.WorldCmds.GetMap() end)
		if okM and typeof(map) == "Instance" then roots[#roots + 1] = map end
		local legacy = Workspace:FindFirstChild("__MAP")
		if legacy and legacy ~= map then roots[#roots + 1] = legacy end
		local origin = getRootPos()
		local best, bestD
		for _, r in ipairs(roots) do
			local n = 0
			for _, d in ipairs(r:GetDescendants()) do
				n += 1
				if n % 4000 == 0 then task.wait() end
				if d:GetAttribute("ID") == egg then
					local c = d:FindFirstChild("Center")
					if c and c:IsA("BasePart") then
						local dist = origin and (c.Position - origin).Magnitude or 0
						if not bestD or dist < bestD then best, bestD = c, dist end
					end
				end
			end
			if best then break end
		end
		return best
	end

	-- ===== teleporter: the game's own teleport without its window =====
	-- The game has no "teleport me" remote: its Teleport LocalScript moves the character to the area's teleport pad
	-- and then tells the server with the "Performed Teleport" remote. The same steps are repeated here.
	local function padOf(area)
		local okM, map = pcall(Library.WorldCmds.GetMap)
		if not (okM and typeof(map) == "Instance") then return nil end
		local tps = map:FindFirstChild("Teleports")
		return tps and tps:FindFirstChild(area)
	end

	local function canAct()
		local oe = Library.Variables.OpeningEgg
		if oe and oe > 0 then return false end
		local ok, res = pcall(Library.WorldCmds.CanDoAction)
		return not (ok and res == false)
	end

	local function areaUsable(area)
		local a = Library.Directory.Areas[area]
		if not a then return false end
		local WC = Library.WorldCmds
		local ok, res = pcall(function() return WC.HasAccess(a.world) and WC.HasArea(area) and WC.HasTeleport(area) end)
		return ok and res and true or false
	end

	-- WC.Load спрашивает сервер через Library.Network.Invoke("Request World"), а из экзекутора этот вызов
	-- не проходит (Load сразу отвечает false). На один этот запрос подставляем прямой вызов ремоута.
	local function loadWorld(world, finalCF)
		local request = findRemote(Library.Network.Invoke, "_remoteFunction", "RemoteFunction", "Request World")
		if not request then
			warn("[World] ремоут Request World не найден")
			return false
		end
		local load = Library.WorldCmds.Load
		local getUps = (debug and debug.getupvalues) or getupvalues
		local setUp = (debug and debug.setupvalue) or setupvalue
		if not (getUps and setUp) then
			warn("[World] экзекутор не умеет менять upvalue")
			return false
		end

		-- меняем модуль Network только внутри самой функции Load, остальная игра его не видит
		local swapped, count = {}, 0
		local okUps, ups = pcall(getUps, load)
		for index, value in pairs(okUps and ups or {}) do
			local okI, invoke = pcall(function() return type(value) == "table" and value.Invoke end)
			if okI and type(invoke) == "function" then
				local proxy = setmetatable({
					Invoke = function(name, ...)
						if name ~= "Request World" then return invoke(name, ...) end
						local res = table.pack(request:InvokeServer(...))
						warn("[World] Request World: " .. tostring(res[1]) .. " " .. tostring(res[2] or ""))
						return table.unpack(res, 1, res.n)
					end,
				}, { __index = value })
				if pcall(setUp, load, index, proxy) then
					swapped[index] = value
					count += 1
				end
			end
		end

		warn("[World] гружу " .. world .. ", подменено модулей: " .. count)
		local ok, res = pcall(load, world, nil, finalCF)
		for index, value in pairs(swapped) do pcall(setUp, load, index, value) end
		warn("[World] Load: ok=" .. tostring(ok) .. " ответ=" .. tostring(res))
		if not ok then Library.Variables.LoadingWorld = false end
		return ok and res and true or false
	end

	-- Another world: let the game's own teleport load it (its Teleport function, then its area button handler).
	local function changeWorld(area, world)
		local function there()
			local ok, w = pcall(Library.WorldCmds.Get)
			return ok and w == world and padOf(area) ~= nil and not Library.Variables.Teleporting
		end
		local function waitThere(sec)
			local t0 = os.clock()
			while not there() and os.clock() - t0 < sec do task.wait(0.2) end
			return there()
		end
		Library.Variables.Teleporting = false -- the game's function refuses while the flag is set

		Library.Variables.Teleporting = false
		local gui = Library.GUI and Library.GUI.Teleport
		local btn = gui and gui.Holder and gui.Holder:FindFirstChild(area)
		if btn and firesignal then
			pcall(firesignal, btn.Activated)
			if waitThere(25) then return true end
		end
		if getsenv then
			for _, d in ipairs(LocalPlayer.PlayerScripts:GetDescendants()) do
				if d.Name == "Teleport" and (d:IsA("LocalScript") or d:IsA("ModuleScript")) then
					local ok, senv = pcall(getsenv, d)
					if ok and type(senv) == "table" and type(senv.Teleport) == "function" then
						local r = timed(40, senv.Teleport, area)
						if not (r[1] and r[2]) then warn("[LegitEgg] game teleport: " .. tostring(r[3] or r[2])) end
						if waitThere(5) then return true end
						break
					end
				end
			end
		end

		return false
	end

	local function doTeleport(area)
		local WC = Library.WorldCmds
		local a = Library.Directory.Areas[area]
		if WC.Get() ~= a.world then
			if changeWorld(area, a.world) then return true end
			Library.Variables.Teleporting = true
			if not loadWorld(a.world) then return false, "world failed to load" end
		end
		local pad = padOf(area)
		if not pad then return false, "no teleport pad for the area" end
		local hum, root = charParts()
		if not hum then return false, "character not ready" end
		-- the real remote: Library.Network.Fire is blocked for executor threads
		local remote = findRemote(Library.Network.Fire, "_remoteEvent", "RemoteEvent", "Performed Teleport")
		if not remote then return false, "Performed Teleport remote not found" end
		pcall(Library.Signal.Fire, "Teleporting")
		task.wait(0.25)
		local cf = pad.CFrame
		root.Parent:PivotTo(cf + cf.UpVector * (hum.HipHeight + root.Size.Y / 2))
		remote:FireServer(area)
		task.wait(0.25)
		return true
	end

	local function teleportByPad(area, alive)
		if not (Library and area and Library.Directory and Library.Directory.Areas) then return false, "no library" end
		if not areaUsable(area) then return false, "area not available" end
		local lastErr = "unknown"
		for _ = 1, 3 do
			local w0 = os.clock()
			while alive() and (Library.Variables.Teleporting or not canAct()) and os.clock() - w0 < 20 do task.wait(0.1) end
			if not alive() then return false, "stopped" end
			if not Library.Variables.Teleporting then
				Library.Variables.Teleporting = true
				local okCall, ok, err = pcall(doTeleport, area)
				Library.Variables.Teleporting = false -- always, otherwise the game's own teleport would stay locked
				if okCall and ok then
					task.wait(0.5)
					return true
				end
				lastErr = tostring(okCall and err or ok)
				warn("[LegitEgg] teleport to " .. area .. " failed: " .. lastErr)
			end
			task.wait(1)
		end
		return false, lastErr
	end

	-- the very first area of this world in the teleport window (that we own the teleport to)
	local function firstArea(world)
		local gui = Library.GUI and Library.GUI.Teleport
		local holder = gui and gui.Holder
		if not holder then return nil end
		local best, bestOrder
		for _, b in ipairs(holder:GetChildren()) do
			if b:IsA("GuiButton") then
				local a = Library.Directory.Areas[b.Name]
				if a and a.world == world and areaUsable(b.Name) and (not bestOrder or b.LayoutOrder < bestOrder) then
					best, bestOrder = b.Name, b.LayoutOrder
				end
			end
		end
		return best
	end

	-- ===== миры без телепорта (Christmas Event): туда ведёт пушка на спавне =====
	-- пушка называется так же, как мир; по касанию игра сама стреляет и грузит мир
	local function cannonArea(world)
		local WC = Library.WorldCmds
		for name, a in pairs(Library.Directory.Areas) do
			if a.world == world and Library.Directory.Worlds[world] then
				local ok, res = pcall(function()
					return WC.HasAccess(world) and WC.HasArea(name) and not WC.HasTeleport(name)
				end)
				if ok and res then return name end
			end
		end
		return nil
	end

	local function goByCannon(world, alive)
		local WC = Library.WorldCmds
		local function arrived() return WC.Get() == world and not Library.Variables.UsingCannon end
		if arrived() then return true end
		if WC.Get() ~= "Spawn" then
			local pad = firstArea("Spawn")
			if not pad then return false, "no teleport to Spawn" end
			local ok, why = teleportByPad(pad, alive)
			if not ok then return false, why end
		end
		-- шаги те же, что в скрипте Cannons игры: запрос на запуск -> "Cannon Fire" -> загрузка мира
		local net = Library.Network
		local request = findRemote(net.Invoke, "_remoteFunction", "RemoteFunction", "Request Cannon Launch")
		local fire = findRemote(net.Fire, "_remoteEvent", "RemoteEvent", "Cannon Fire")
		if not (request and fire) then return false, "cannon remotes not found" end

		local function log(text) warn("[Cannon] " .. text) end
		local lastErr = "cannon did not work"
		for attempt = 1, 3 do
			local t0 = os.clock()
			while alive() and not canAct() and os.clock() - t0 < 20 do task.wait(0.1) end
			if not alive() then return false, "stopped" end
			local okM, map = pcall(WC.GetMap)
			local folder = okM and typeof(map) == "Instance" and map:WaitForChild("Cannons", 10)
			local cannon = folder and folder:WaitForChild(world, 10)
			if not cannon then return false, "cannon not found" end
			local _, root = charParts()
			if not root then return false, "character not ready" end
			log("попытка " .. attempt .. ", встаю у пушки")
			root.Parent:PivotTo(cannon.CFrame + Vector3.new(0, cannon.Size.Y / 2 + 3, 0))
			root.AssemblyLinearVelocity = Vector3.zero
			task.wait(0.7) -- сервер должен увидеть нас рядом с пушкой

			if not Library.Variables.UsingCannon then -- игра не запустила пушку сама
				local res = timed(10, request.InvokeServer, request, world)
				log("запрос на запуск: " .. tostring(res[2]) .. " " .. tostring(res[3] or ""))
				if res[1] and res[2] then
					pcall(fire.FireServer, fire, WC.Get(), world)
					task.wait(1.3) -- столько длится выстрел в самой игре
					loadWorld(world, cannon:GetAttribute("FinalPosition"))
				else
					lastErr = "server refused: " .. tostring(res[3] or res[2])
				end
			end

			local t1 = os.clock()
			while not arrived() and os.clock() - t1 < 15 do task.wait(0.1) end
			if arrived() then
				log("успех")
				return true
			end
			log("не получилось, мир сейчас: " .. tostring(WC.Get()))
			task.wait(2)
		end
		return false, lastErr
	end

	local function teleportToArea(area, alive)
		local a = area and Library and Library.Directory and Library.Directory.Areas and Library.Directory.Areas[area]
		if a and not areaUsable(area) and cannonArea(a.world) then
			return goByCannon(a.world, alive)
		end
		return teleportByPad(area, alive)
	end

	-- ===== walking =====
	-- epoch changes on every new command or user interrupt; trips started with an older epoch must not continue
	local USER_PAUSE = 60 -- sec without automatic trips after the user takes control
	local walk = { epoch = 0, blockedUntil = 0 }
	local UserInputService = game:GetService("UserInputService")
	local controls
	pcall(function()
		controls = require(LocalPlayer.PlayerScripts:WaitForChild("PlayerModule", 5)):GetControls()
	end)

	local function userIsMoving()
		if controls then
			local ok, v = pcall(controls.GetMoveVector, controls) -- keyboard, thumbstick, gamepad
			if ok and v and v.Magnitude > 0.2 then return true end
		end
		if UserInputService:GetFocusedTextBox() then return false end
		for _, key in ipairs({ Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D,
			Enum.KeyCode.Up, Enum.KeyCode.Down, Enum.KeyCode.Space }) do
			if UserInputService:IsKeyDown(key) then return true end
		end
		return false
	end

	local function stopWalking()
		local hum, root = charParts()
		if hum and root then pcall(function() hum:MoveTo(root.Position) end) end
	end

	function AutoFarm.WalkEpoch()
		return walk.epoch
	end

	function AutoFarm.WalkAborted(epoch)
		return epoch ~= walk.epoch or os.clock() < walk.blockedUntil
	end

	-- call on a manual action (TP button etc.): cancels the current route and lifts the user pause
	function AutoFarm.NewCommand()
		walk.epoch += 1
		walk.blockedUntil = 0
		stopWalking()
	end

	-- Point on the ground next to the egg on the side the player arrived from.
	local function standPoint(center)
		local origin = getRootPos() or center.Position
		local away = (origin - center.Position) * Vector3.new(1, 0, 1)
		away = away.Magnitude > 0.1 and away.Unit or Vector3.new(0, 0, 1)
		local p = center.Position + away * (tonumber(CONFIG.LegitEggStandDist) or 6)
		local ignore = { LocalPlayer.Character, CoinsFolder }
		if PetsFolder then ignore[#ignore + 1] = PetsFolder end
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = ignore
		local hit = Workspace:Raycast(p + Vector3.new(0, 8, 0), Vector3.new(0, -40, 0), params)
		local y = hit and (hit.Position.Y + safeFootOffset()) or (center.Position.Y - 1)
		return Vector3.new(p.X, y, p.Z)
	end

	local function rayParams()
		local ignore = { LocalPlayer.Character, CoinsFolder }
		if PetsFolder then ignore[#ignore + 1] = PetsFolder end
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = ignore
		params.RespectCanCollide = true
		return params
	end

	local function jumpHeightOf(hum)
		local ok, h = pcall(function()
			if hum.UseJumpPower then return hum.JumpPower ^ 2 / (2 * Workspace.Gravity) end
			return hum.JumpHeight
		end)
		return ok and tonumber(h) or 7
	end

	-- What is right in front of the legs on the way to "goal"?
	-- nil = free, "low" = can be jumped over, "high" = a wall taller than a jump (jumping is pointless, go around)
	local function obstacle(hum, root, goal)
		local dir = (goal - root.Position) * Vector3.new(1, 0, 1)
		if dir.Magnitude < 1 then return nil end
		dir = dir.Unit
		local params = rayParams()
		local feet = root.Position.Y - (hum.HipHeight + root.Size.Y / 2)
		local side = Vector3.new(-dir.Z, 0, dir.X) * 0.9
		local function hitAt(height)
			local from = Vector3.new(root.Position.X, feet + height, root.Position.Z)
			for _, offset in ipairs({ Vector3.zero, side, -side }) do
				local hit = Workspace:Raycast(from + offset, dir * 4, params)
				-- a sloped surface is walkable, only steep ones are obstacles
				if hit and hit.Normal.Y < 0.6 then return true end
			end
			return false
		end
		if not (hitAt(0.6) or hitAt(2)) then return nil end
		if hitAt(math.max(3, jumpHeightOf(hum) * 0.85 + 1)) then return "high" end
		return "low"
	end

	-- Side (left / right) with more free space, and how much free space it has.
	local function freerSide(root, dir, flip)
		local params = rayParams()
		local sides = {}
		for _, sgn in ipairs({ 1, -1 }) do
			local aside = Vector3.new(-dir.Z, 0, dir.X) * sgn
			local hit = Workspace:Raycast(root.Position, aside * 12, params)
			sides[#sides + 1] = { dir = aside, free = hit and hit.Distance or 12 }
		end
		table.sort(sides, function(a, b) return a.free > b.free end)
		local pick = sides[1]
		if flip and sides[2].free >= 3 then pick = sides[2] end
		return pick.dir, pick.free
	end

	local PATH_AGENTS = {
		{ AgentRadius = 2.5, AgentHeight = 5, AgentCanJump = true, WaypointSpacing = 4 },
		{ AgentRadius = 1.5, AgentHeight = 5, AgentCanJump = true, WaypointSpacing = 4 },
		{ AgentRadius = 0.8, AgentHeight = 4, AgentCanJump = true, WaypointSpacing = 3 },
	}

	-- Tries narrower agents when the wide one finds no way (narrow passages gave "no path" and the character pushed into the wall).
	local function computePath(from, to, firstAgent)
		for i = firstAgent or 1, #PATH_AGENTS do
			local path = PathfindingService:CreatePath(PATH_AGENTS[i])
			local ok = pcall(path.ComputeAsync, path, from, to)
			if ok and path.Status == Enum.PathStatus.Success then
				return path:GetWaypoints()
			end
		end
		return nil
	end

	-- No path to the target itself (it may sit in a spot the navmesh can't reach): walk to a reachable ground point around it.
	local function nearbyPath(root, target)
		local params = rayParams()
		for _, r in ipairs({ 8, 16 }) do
			for i = 0, 7 do
				local ang = i * math.pi / 4
				local p = target + Vector3.new(math.cos(ang) * r, 0, math.sin(ang) * r)
				local hit = Workspace:Raycast(p + Vector3.new(0, 25, 0), Vector3.new(0, -70, 0), params)
				if hit then
					local pts = computePath(root.Position, hit.Position + Vector3.new(0, 3, 0), 2)
					if pts then return pts end
				end
			end
		end
		return nil
	end

	-- Jump only from the ground, so it never turns into a mid-air jump.
	local function jump(hum)
		if hum.Sit then hum.Sit = false end
		if hum.FloorMaterial == Enum.Material.Air then return end
		hum.Jump = true
		pcall(hum.ChangeState, hum, Enum.HumanoidStateType.Jumping)
	end

	-- Free horizontal distance (up to maxDist) in a direction, measured at knee and chest height.
	local function freeDistance(hum, root, dir, maxDist)
		local params = rayParams()
		local feet = root.Position.Y - (hum.HipHeight + root.Size.Y / 2)
		local free = maxDist
		for _, h in ipairs({ 1, 3.5 }) do
			local from = Vector3.new(root.Position.X, feet + h, root.Position.Z)
			local hit = Workspace:Raycast(from, dir * maxDist, params)
			if hit and hit.Normal.Y < 0.6 and hit.Distance < free then free = hit.Distance end
		end
		return free
	end

	-- Random direction with the most open space; avoid = unit vector of the previous escape (not repeated).
	local function openDirection(hum, root, avoid)
		local best, bestScore = Vector3.new(0, 0, 1), -1
		local base = math.random() * math.pi * 2
		for i = 0, 11 do
			local ang = base + i * math.pi / 6
			local d = Vector3.new(math.cos(ang), 0, math.sin(ang))
			local score = freeDistance(hum, root, d, 14)
			if avoid and d:Dot(avoid) > 0.9 then score *= 0.5 end
			score += math.random() * 2
			if score > bestScore then best, bestScore = d, score end
		end
		return best
	end

	-- Timed manoeuvre: walks in dir (MoveTo is refreshed every frame) and jumps every jumpEvery sec at the same time.
	local function maneuver(dir, duration, jumpEvery, alive)
		local t0, lastJump = os.clock(), 0
		while alive() and os.clock() - t0 < duration do
			local hum, root = charParts()
			if not hum then return false end
			hum:MoveTo(root.Position + dir * 8)
			local now = os.clock()
			if jumpEvery and now - lastJump >= jumpEvery then
				jump(hum)
				lastJump = now
			end
			RunService.Heartbeat:Wait()
		end
		return true
	end

	-- Walks with Humanoid:MoveTo along a computed path. Jumps over low obstacles while walking.
	-- Stuck watchdog: no movement for ~1.2 sec -> escalating escapes (jump forward, sidestep + jump, jump backwards,
	-- other side, random open direction), every escape is followed by a new path (narrower agents after repeated fails).
	-- A second watchdog fires when no waypoint was reached for 12 sec (walking in circles).
	local function walkTo(target, stop, timeout, alive)
		if AutoFarm.WalkAborted(walk.epoch) then return false end
		local myEpoch, callerAlive = walk.epoch, alive
		local lastPos, lastAt = nil, os.clock()
		alive = function()
			if walk.epoch ~= myEpoch then return false end
			local hum, root = charParts()
			if root then
				local now = os.clock()
				-- manual input or a jump in position (teleport / respawn) cancels the script's route
				if userIsMoving() or (lastPos and (root.Position - lastPos).Magnitude > 60 + hum.WalkSpeed * (now - lastAt)) then
					walk.epoch += 1
					walk.blockedUntil = now + USER_PAUSE
					stopWalking()
					return false
				end
				lastPos, lastAt = root.Position, now
			end
			return callerAlive()
		end

		local t0 = os.clock()
		local noPath, lastRing = 0, -1e9
		local anchor, anchorAt = nil, t0 -- position the character has not left for anchorAt
		local lastWpAt = t0              -- last time a waypoint was reached
		local esc, escRef, lastEscDir = 0, nil, nil -- escapes in the current streak, distance to target at its start

		local function escape(wpPos, big, high)
			local hum, root = charParts()
			if not hum then return end
			esc += 1
			local goal = (wpPos - root.Position) * Vector3.new(1, 0, 1)
			if goal.Magnitude < 0.5 then goal = (target - root.Position) * Vector3.new(1, 0, 1) end
			if goal.Magnitude < 0.1 then goal = root.CFrame.LookVector * Vector3.new(1, 0, 1) end
			local dir = goal.Magnitude > 0.1 and goal.Unit or Vector3.new(0, 0, 1)
			local aside = freerSide(root, dir, false)
			local kind = big and 5 or math.min(esc, 5)
			if high and kind == 1 then kind = 2 end -- jumping forward into a tall wall is pointless
			local move, secs
			if kind == 1 then
				move, secs = dir, 0.7
			elseif kind == 2 then
				move, secs = (aside + dir * 0.4).Unit, 0.9
			elseif kind == 3 then
				move, secs = (-dir + aside * 0.3).Unit, 0.9
			elseif kind == 4 then
				move, secs = (-aside + dir * 0.4).Unit, 0.9
			end
			if not move or (kind > 1 and freeDistance(hum, root, move, 3) < 1.5) then
				move = openDirection(hum, root, lastEscDir)
				secs = math.min(3, 1.2 + 0.3 * math.max(0, esc - 4))
			end
			lastEscDir = move
			maneuver(move, secs, 0.45, alive)
		end

		while alive() and os.clock() - t0 < timeout do
			local hum, root = charParts()
			if not hum then return false end
			if flat(root.Position, target) <= stop then return true end
			if escRef and flat(root.Position, target) < escRef - 8 then esc, escRef = 0, nil end

			local points, first = nil, 2
			if esc >= 3 and esc % 3 == 0 then points = nearbyPath(root, target) end
			if not points then points = computePath(root.Position, target, math.min(#PATH_AGENTS, 1 + math.floor(esc / 2))) end
			if not points then
				noPath += 1
				if os.clock() - lastRing > 8 then
					lastRing = os.clock()
					points = nearbyPath(root, target)
				end
				if not points then
					points, first = { { Position = target, Action = Enum.PathWaypointAction.Walk } }, 1
				end
			else
				noPath = 0
			end

			local replan = false
			for i = first, #points do
				local wp = points[i]
				if wp.Action == Enum.PathWaypointAction.Jump then jump(hum) end
				hum:MoveTo(wp.Position)
				local s = os.clock()
				local lastJump, lastScan, highSince, obs = 0, 0, nil, nil
				while alive() and os.clock() - t0 < timeout do
					RunService.Heartbeat:Wait()
					local h2, r2 = charParts()
					if not h2 then return false end
					hum, root = h2, r2
					if flat(root.Position, target) <= stop then
						hum:MoveTo(root.Position)
						return true
					end
					local now = os.clock()
					if flat(root.Position, wp.Position) <= 3 then
						lastWpAt = now
						break
					end
					if now - lastScan >= 0.1 then
						lastScan = now
						obs = obstacle(hum, root, wp.Position)
						if obs == "low" then
							if now - lastJump > 0.45 then
								jump(hum)
								lastJump = now
							end
							highSince = nil
						elseif obs == "high" then
							highSince = highSince or now
						else
							highSince = nil
						end
					end

					-- frozen on purpose (egg animation, zero speed): not a stall
					local opening = Library and Library.Variables and tonumber(Library.Variables.OpeningEgg) or 0
					if hum.WalkSpeed < 1 or opening > 0 then
						anchor, anchorAt, lastWpAt = root.Position, now, now
					elseif not anchor or flat(root.Position, anchor) > 2.5 or math.abs(root.Position.Y - anchor.Y) > 4 then
						anchor, anchorAt = root.Position, now
					elseif now - anchorAt >= 1.2 or (highSince and now - highSince > 0.6) then
						escRef = escRef or flat(root.Position, target)
						escape(wp.Position, false, obs == "high")
						anchor, anchorAt, highSince = nil, os.clock(), nil
						replan = true
						break
					elseif now - lastWpAt > 12 then
						escRef = escRef or flat(root.Position, target)
						escape(wp.Position, true, false)
						anchor, anchorAt, lastWpAt = nil, os.clock(), os.clock()
						replan = true
						break
					end
					if now - s > 4 then replan = true break end
				end
				if replan or not alive() then break end
			end
			RunService.Heartbeat:Wait()
		end
		if walk.epoch ~= myEpoch then return false end
		local _, root = charParts()
		return root ~= nil and flat(root.Position, target) <= stop
	end

	-- ===== potions (boosts) =====
	-- Save.Boosts[name] = seconds left, Save.BoostsInventory[name] = owned count. Activation = "Activate Boost" remote.
	-- Farm potions are used while farming (legit farm on, not on a trip), egg potions while standing at the egg.
	-- A selected potion is used on cooldown: the next one as soon as the active one is (nearly) over.
	local Boost = { farm = {}, egg = {}, seen = {}, retryAt = {}, dur = {}, peak = {} }
	local boostRemote

	local function saveData()
		local ok, s = pcall(function() return Library.Save.Get() end)
		return ok and type(s) == "table" and s or nil
	end

	local function boostRaw(save, name)
		return type(save.Boosts) == "table" and tonumber(save.Boosts[name]) or nil
	end

	local function boostCount(save, name)
		return type(save.BoostsInventory) == "table" and tonumber(save.BoostsInventory[name]) or 0
	end

	-- seconds left; the server value is stored with the time it changed, so it keeps counting down between updates
	local function boostLeft(save, name)
		local v = boostRaw(save, name)
		if not v then
			Boost.seen[name] = nil
			return 0
		end
		local rec = Boost.seen[name]
		if not rec or rec.v ~= v then
			rec = { v = v, at = os.clock() }
			Boost.seen[name] = rec
		end
		if v > (Boost.peak[name] or 0) then Boost.peak[name] = v end
		return math.max(0, v - (os.clock() - rec.at))
	end

	local function fireBoost(name)
		if not (boostRemote and boostRemote.Parent) then
			boostRemote = findRemote(Library.Network.Fire, "_remoteEvent", "RemoteEvent", "Activate Boost")
		end
		if boostRemote then
			boostRemote:FireServer(name)
			return true
		end
		if not firesignal then return false end
		return pcall(function() -- fallback: press the Use button of the Exclusive Shop
			for _, f in ipairs(Library.GUI.ExclusiveShop.Container.Boosts:GetChildren()) do
				if f:GetAttribute("Boost") == name then
					firesignal(f.Buttons.Use.Activated)
					return
				end
			end
			error("no button")
		end)
	end

	-- activates one potion and waits for the server to confirm it; returns true when it was used
	local function useBoost(name)
		local save = saveData()
		if not save then return false end
		local count0, raw0 = boostCount(save, name), boostRaw(save, name) or 0
		local left0 = boostLeft(save, name)
		if not fireBoost(name) then return false end
		local t0 = os.clock()
		while os.clock() - t0 < 3 do
			task.wait(0.2)
			local s = saveData()
			if s then
				local raw = boostRaw(s, name) or 0
				if boostCount(s, name) < count0 or raw > raw0 + 1 then
					-- learn the potion duration: time left after the use minus the time that was left before it
					local gained = boostLeft(s, name) - left0
					if gained > 10 then Boost.dur[name] = gained end
					return true
				end
			end
		end
		return false
	end

	-- farmLeft (farm potions only): seconds of farm time left before the next egg trip.
	-- A new potion is used only if that time is long enough compared with the potion duration.
	local function tickBoosts(list, farmLeft)
		if #list == 0 then return end
		local save = saveData()
		if not save then return end
		local refill = tonumber(CONFIG.BoostRefill) or 3
		local minUse = tonumber(CONFIG.BoostMinUse) or 0.5
		for _, name in ipairs(list) do
			local now = os.clock()
			local worth = true
			if farmLeft then
				local dur = Boost.dur[name] or Boost.peak[name]
				if farmLeft <= 0 then
					worth = false
				elseif dur and farmLeft < dur * minUse then
					worth = false
				end
			end
			if worth and now >= (Boost.retryAt[name] or 0) and boostCount(save, name) > 0 and boostLeft(save, name) <= refill then
				Boost.retryAt[name] = now + 5
				if not useBoost(name) then Boost.retryAt[name] = os.clock() + 30 end
				save = saveData() or save
			end
		end
	end

	-- seconds the farm should still go on after the farm time is over: an active farm potion that is almost over is waited out
	function AutoFarm.GetFarmBoostHold()
		if #Boost.farm == 0 then return 0 end
		local save = saveData()
		if not save then return 0 end
		local maxShare = tonumber(CONFIG.BoostHoldMax) or 0.5
		local hold = 0
		for _, name in ipairs(Boost.farm) do
			local left = boostLeft(save, name)
			local dur = Boost.dur[name] or Boost.peak[name]
			if left > 0 and dur and left <= dur * maxShare then
				hold = math.max(hold, left)
			end
		end
		return hold
	end

	local function boostManager(tok)
		while LegitEgg.on and LegitEgg.token == tok do
			task.wait(math.max(0.2, tonumber(CONFIG.BoostCheck) or 1))
			pcall(function()
				if _G.RankTripBusy or not Library or not (AutoFarm.Enabled and Legit.on) then return end
				if LegitEgg.atEgg then
					tickBoosts(Boost.egg)
				elseif not Legit.paused and not LegitEgg.moving then
					local farmLeft
					if LegitEgg.farmSince then
						farmLeft = (tonumber(CONFIG.LegitEggFarmTime) or 300) - (os.clock() - LegitEgg.farmSince)
					end
					tickBoosts(Boost.farm, farmLeft)
				end
			end)
		end
	end

	-- names for the GUI: everything the player owns or has active + the potions listed in the Exclusive Shop
	function AutoFarm.GetBoostNames()
		local names, seen = {}, {}
		local function add(n)
			if type(n) == "string" and n ~= "" and not seen[n] then
				seen[n] = true
				names[#names + 1] = n
			end
		end
		local save = saveData()
		if save then
			for _, key in ipairs({ "Boosts", "BoostsInventory" }) do
				if type(save[key]) == "table" then
					for n in pairs(save[key]) do add(n) end
				end
			end
		end
		pcall(function()
			for _, f in ipairs(Library.GUI.ExclusiveShop.Container.Boosts:GetChildren()) do
				add(f:GetAttribute("Boost"))
			end
		end)
		table.sort(names)
		return names
	end

	-- farm / egg: lists of potion names (or { [name] = true })
	function AutoFarm.SetBoosts(farm, egg)
		local function copy(t)
			local out = {}
			if type(t) == "table" then
				for k, v in pairs(t) do
					if type(k) == "number" then out[#out + 1] = tostring(v) elseif v then out[#out + 1] = tostring(k) end
				end
			end
			table.sort(out)
			return out
		end
		Boost.farm, Boost.egg = copy(farm), copy(egg)
	end

	-- one line per selected potion: name, time left, owned count
	function AutoFarm.GetBoostStatus()
		local save = saveData()
		if not save then return "" end
		local lines, seen = {}, {}
		for _, list in ipairs({ Boost.farm, Boost.egg }) do
			for _, name in ipairs(list) do
				if not seen[name] then
					seen[name] = true
					local left = math.floor(boostLeft(save, name))
					local t = left > 0 and string.format("%d:%02d", left // 60, left % 60) or "off"
					lines[#lines + 1] = string.format("%s: %s, x%d", name, t, boostCount(save, name))
				end
			end
		end
		return table.concat(lines, "\n")
	end

	-- ===== opening: the "Auto Open Eggs" toggle of the Eggs tab =====
	-- Switches the Eggs tab toggle (or AutoOpen directly on an old GUI); returns true when the state matches.
	local function setAutoOpen(on, egg, want)
		local auto = _G.EggTools and _G.EggTools.AutoOpen
		if not auto then return false end
		if _G.SetAutoOpenEggs then
			pcall(_G.SetAutoOpenEggs, on)
			task.wait(0.3)
		end
		if on and not auto.Enabled then
			auto.Afk = false
			auto.Start(egg or auto.Egg, want or auto.Amount)
		elseif not on and auto.Enabled then
			auto.Stop()
		end
		return auto.Enabled == on
	end

	-- returns "broke" (balance used up) | "timeout" | "failed" | "stopped"
	local function openEggs(egg, want, center, alive, deadline)
		local auto = _G.EggTools and _G.EggTools.AutoOpen
		if not auto then return "failed" end

		local function setAuto(on)
			setAutoOpen(on, egg, want)
		end

		local keep = LegitEgg.userAuto == true and auto.Enabled and not auto.Afk -- the user's own Auto Open Eggs stays as it is
		if not keep and auto.Enabled then setAuto(false) end
		if not pickAmount(egg, want) then return "broke" end
		LegitEgg.phaseEnd = deadline
		pcall(tickBoosts, Boost.egg) -- egg potions go in before the first purchase
		if keep then _G.EggPlainPause = false else setAuto(true) end
		if not auto.Enabled then return "failed" end
		LegitEgg.atEgg = true
		LegitEgg.moving = false -- standing at the egg: the reward trip may interrupt

		local before, counted = LegitEgg.opened, 0
		local result = "stopped"
		pcall(function()
			while alive() and (auto.Enabled or _G.RankTripBusy) do
				if _G.RankTripBusy then
					counted = math.max(counted, auto.Opened)
					before, counted = before + counted, 0
					setAuto(false)
					local p0 = os.clock()
					while alive() and _G.RankTripBusy do
						LegitEgg.status = "Collecting rank reward"
						task.wait(0.3)
					end
					deadline += os.clock() - p0
					LegitEgg.phaseEnd = deadline
					if not alive() then break end
					setAuto(true)
					if not auto.Enabled then break end
				end
				if os.clock() >= deadline then result = "timeout" break end
				local amount = pickAmount(egg, want)
				if not amount then result = "broke" break end
				auto.Egg, auto.Amount = egg, amount
				local hum, root = charParts()
				if hum and flat(root.Position, center.Position) > (tonumber(CONFIG.LegitEggStandDist) or 6) + 10 then
					walkTo(standPoint(center), 3, 12, alive)
				end
				counted = math.max(counted, auto.Opened)
				LegitEgg.opened = before + counted
				local left = math.max(0, math.ceil(deadline - os.clock()))
				if deadline == math.huge then
					LegitEgg.status = string.format("Auto Open Eggs: %s x%d, until coins run out", egg, amount)
				else
					LegitEgg.status = string.format("Auto Open Eggs: %s x%d, %d:%02d left", egg, amount, math.floor(left / 60), left % 60)
				end
				task.wait(0.5)
			end
		end)
		LegitEgg.opened = before + math.max(counted, auto.Opened)
		LegitEgg.atEgg = false
		if keep then _G.EggPlainPause = true else setAuto(false) end
		LegitEgg.moving = true
		return result
	end

	-- ===== farm area bookkeeping =====
	local function farmNearby()
		local origin = getRootPos()
		if not origin then return false end
		return #CoinManager.GetCoins(AutoFarm.Location, origin, tonumber(CONFIG.LegitEggNearDist) or 60) > 0
	end

	-- coin Area attribute == Directory.Areas key; the nearest selected coin tells which area we farm in
	local function currentFarmArea()
		local filter = makeFilter(AutoFarm.Location)
		local origin = getRootPos()
		local best, bestD
		for coin in pairs(CoinManager.AllCoins) do
			local loc = coinLocation(coin)
			if coin.Parent and (not filter or filter[loc]) then
				local pos = getPos(coin)
				if pos then
					local d = origin and (pos - origin).Magnitude or 0
					if not bestD or d < bestD then best, bestD = loc, d end
				end
			end
		end
		if best then return best end
		return filter and next(filter) or nil
	end

	-- First selected farm location in the game's order; cached per selection because the other world's coins vanish during a trip
	local function homeArea()
		local filter = makeFilter(AutoFarm.Location)
		if not filter then return currentFarmArea() end
		local keys = {}
		for k in pairs(filter) do keys[#keys + 1] = k end
		table.sort(keys)
		local sig = table.concat(keys, "|")
		if LegitEgg.home and LegitEgg.homeSig == sig then return LegitEgg.home end
		for _, name in ipairs(CoinManager.GetLocationNames()) do
			if filter[name] then
				LegitEgg.home, LegitEgg.homeSig = name, sig
				return name
			end
		end
		return keys[1]
	end

	local function returnToFarm(area, alive)
		if farmNearby() then return true end
		if not area then return false end
		LegitEgg.status = "Teleporting back to " .. area
		local ok = teleportToArea(area, alive)
		if not ok then return false end
		local t0 = os.clock()
		while alive() and not farmNearby() and os.clock() - t0 < 10 do task.wait(0.3) end
		return true -- teleported: otherwise coins far from the pad would cause endless re-teleports
	end

	-- one full trip; returns "ok" | "failed"
	local function runTrip(tok)
		local epoch = walk.epoch
		local function alive()
			return LegitEgg.on and LegitEgg.token == tok and AutoFarm.Enabled and Legit.on and not AutoFarm.WalkAborted(epoch)
		end
		local function farmAlive()
			return AutoFarm.Enabled and Legit.on and not AutoFarm.WalkAborted(epoch)
		end

		local egg, want = LegitEgg.egg, LegitEgg.amount
		local def = eggDef(egg)
		local farmArea = homeArea()
		local result = "failed"
		Legit.paused = true
		LegitEgg.moving = true

		-- The user's own Auto Open Eggs may already be on: its checkbox is never touched, EggsOpen.lua only pauses it
		-- (_G.EggPlainPause) while the player is not at the egg.
		local userAuto = _G.EggTools and _G.EggTools.AutoOpen
		LegitEgg.userAuto = userAuto ~= nil and userAuto.Enabled and not userAuto.Afk
		if LegitEgg.userAuto then _G.EggPlainPause = true end

		local ok = pcall(function()
			local center = findEggCenter(egg)
			local origin = getRootPos()
			local near = center and origin and (center.Position - origin).Magnitude <= (tonumber(CONFIG.LegitEggNearDist) or 60)
			local eggArea = def and def.area
			local first
			if not near then
				local a = eggArea and Library.Directory.Areas[eggArea]
				first = a and (firstArea(a.world) or eggArea)
				if first then
					LegitEgg.status = "Teleporting to " .. first
					if not teleportToArea(first, alive) then return end
				end
				local t0 = os.clock()
				center = nil
				while alive() and not center and os.clock() - t0 < 12 do
					center = findEggCenter(egg)
					if not center then task.wait(0.5) end
				end
			end
			if not (center and alive()) then return end

			LegitEgg.status = "Walking to " .. egg
			local reached = walkTo(standPoint(center), 3, tonumber(CONFIG.LegitEggWalkTimeout) or 120, alive)
			if not alive() then return end
			-- no walkable path from the first location: teleport to the egg's own area and walk from there
			if not reached and first and first ~= eggArea then
				if not teleportToArea(eggArea, alive) then return end
				center = findEggCenter(egg)
				if not center then return end
				reached = walkTo(standPoint(center), 3, 30, alive)
				if not alive() then return end
			end

			local openTime = CONFIG.LegitEggUntilBroke and math.huge or tonumber(CONFIG.LegitEggOpenTime) or 300
			local r = openEggs(egg, want, center, alive, os.clock() + openTime)
			result = (r == "broke" or r == "timeout" or r == "stopped") and "ok" or "failed"

			-- done: step away from the egg, wait, and only then teleport back
			if r ~= "failed" and alive() then
				LegitEgg.status = "Leaving the egg"
				local t0 = os.clock()
				while alive() and (tonumber(Library.Variables.OpeningEgg) or 0) > 0 and os.clock() - t0 < 10 do
					task.wait(0.1)
				end
				local _, root = charParts()
				if root then
					local away = (root.Position - center.Position) * Vector3.new(1, 0, 1)
					away = away.Magnitude > 0.1 and away.Unit or Vector3.new(0, 0, 1)
					walkTo(root.Position + away * (tonumber(CONFIG.LegitEggLeaveDist) or 12), 3, 6, alive)
				end
				task.wait(tonumber(CONFIG.LegitEggLeaveWait) or 1.5)
			end
		end)
		if not ok then result = "failed" end

		-- back to the farm even if the egg part failed or the trip was cancelled (as long as the farm itself still runs)
		local returned = false
		if farmAlive() then
			LegitEgg.status = "Returning to farm"
			local okR, r = pcall(returnToFarm, farmArea, farmAlive)
			returned = okR and r == true
		end
		_G.EggPlainPause = false
		LegitEgg.userAuto = false
		LegitEgg.atEgg = false
		PetController.Reset()
		Legit.paused = false
		LegitEgg.moving = false
		return result, returned
	end

	local function goHome(tok)
		local epoch = walk.epoch
		local function farmAlive()
			return LegitEgg.on and LegitEgg.token == tok and AutoFarm.Enabled and Legit.on and not AutoFarm.WalkAborted(epoch)
		end
		Legit.paused = true
		LegitEgg.moving = true
		local ok, r = pcall(returnToFarm, homeArea(), farmAlive)
		LegitEgg.moving = false
		PetController.Reset()
		Legit.paused = false
		return ok and r == true
	end

	local function manager(tok)
		local function mine() return LegitEgg.on and LegitEgg.token == tok end
		local farmSince, homed, homeRetryAt = os.clock(), false, 0
		while mine() do
			task.wait(0.5)
			LegitEgg.farmSince = farmSince
			local okLoop = pcall(function()
				if _G.RankTripBusy then -- no new egg trip while the reward is being collected
					farmSince += 0.5
					return
				end
				if not (AutoFarm.Enabled and Legit.on) then
					farmSince, homed = os.clock(), false
					LegitEgg.status = "Waiting for Legit Auto Farm"
					return
				end
				local egg = LegitEgg.egg
				if not egg then
					LegitEgg.status = "Select an egg in the Eggs tab"
					return
				end
				if not (Library and Library.Directory and Library.Save) then
					LegitEgg.status = "Game library not ready"
					return
				end
				if AutoFarm.WalkAborted(walk.epoch) then
					farmSince, homed = os.clock(), true
					LegitEgg.status = "Paused: you took control"
					return
				end
				if not homed then
					if os.clock() < homeRetryAt then return end
					LegitEgg.status = "Teleporting to the farm location"
					local e = walk.epoch
					homed = goHome(tok) or walk.epoch ~= e
					homeRetryAt = os.clock() + 15
					farmSince = os.clock()
					return
				end
				local waitLeft = (tonumber(CONFIG.LegitEggFarmTime) or 300) - (os.clock() - farmSince)
				if waitLeft > 0 then
					LegitEgg.status = string.format("Farming, next trip in %d:%02d", math.floor(waitLeft / 60), math.ceil(waitLeft) % 60)
					return
				end
				local hold = AutoFarm.GetFarmBoostHold()
				if hold > 0 then
					LegitEgg.status = string.format("Farming, potion ends in %d:%02d", math.floor(hold / 60), math.ceil(hold) % 60)
					return
				end
				local retry = LegitEgg.retryAt[egg]
				if retry and os.clock() < retry then
					LegitEgg.status = string.format("Trip failed, retry in %ds", math.ceil(retry - os.clock()))
					return
				end
				local e = walk.epoch
				local res, returned = runTrip(tok)
				farmSince = os.clock()
				if walk.epoch ~= e then -- cancelled by the user: no return, no retry penalty
					homed = true
					return
				end
				homed = returned
				homeRetryAt = os.clock() + 15
				if res ~= "ok" then
					LegitEgg.retryAt[egg] = os.clock() + (tonumber(CONFIG.LegitEggRetryCooldown) or 60)
				end
			end)
			if not okLoop then
				LegitEgg.status = "Error, retrying"
				Legit.paused = false
				LegitEgg.moving = false
			end
		end
	end

	function AutoFarm.SetLegitEgg(on, egg, amount)
		if type(egg) == "string" and egg ~= "" then LegitEgg.egg = egg end
		local a = tonumber(amount)
		if a then LegitEgg.amount = (a == 3 or a == 8) and a or 1 end
		on = on and true or false
		if on == LegitEgg.on then return end
		LegitEgg.on = on
		LegitEgg.token += 1
		if on then
			LegitEgg.opened = 0
			LegitEgg.status = "Starting"
			task.spawn(manager, LegitEgg.token)
			task.spawn(boostManager, LegitEgg.token)
		else
			LegitEgg.status = "Off"
		end
	end

	-- used by AutoRankRewards.lua (Legit Collect)
	AutoFarm.LegitTeleport = teleportToArea -- (area, alive) -> ok, err
	AutoFarm.LegitWalk = walkTo             -- (position, stopDistance, timeout, alive) -> reached
	function AutoFarm.IsMoving()
		return LegitEgg.moving == true and LegitEgg.on
	end

	function AutoFarm.GetLegitEggStatus()
		return LegitEgg.status, LegitEgg.opened
	end

	-- ===== 7. GINGERBREAD CHEST =====
	-- AutoFarm.SetGinger(on): waits for the announcement / the chest, goes there with the legit teleport, walks up,
	-- sends pets with the game's own click logic, then teleports the player back.
	-- While a trip runs _G.GingerBusy and _G.RankTripBusy are true (other automation waits).
	local Ginger = { on = false, token = 0, busy = false, status = "Off", pending = nil, conns = {}, done = setmetatable({}, { __mode = "k" }) }

	local function gLog(...) print("[GINGER]", ...) end

	local function findGinger()
		for coin in pairs(CoinManager.AllCoins) do
			local hp = coin:GetAttribute("Health")
			if coin.Parent and not Ginger.done[coin] and getPos(coin) and not (hp and hp <= 0)
				and coinTypeName(coin):lower():find("gingerbread chest", 1, true) then
				return coin
			end
		end
		return nil
	end

	-- area of the closest coin = the area the player stands in
	local function areaHere()
		local origin = getRootPos()
		local best, bestD
		for coin in pairs(CoinManager.AllCoins) do
			local pos = coin.Parent and getPos(coin)
			if pos and origin then
				local d = (pos - origin).Magnitude
				if not bestD or d < bestD then best, bestD = coinLocation(coin), d end
			end
		end
		return best
	end

	-- remote = true: Join Coin + Farm Coin remotes. false (Legit): pets are sent with the game's own click logic
	-- and hit the chest themselves; remotes are used only if that does not damage it (LegitFallback > 0).
	local function breakGinger(coin, alive, remote, onStall)
		local id = coinId(coin)
		local startWorld = Library.WorldCmds.Get()
		local joined, lastJoin, lastReport = {}, 0, 0
		local clicked, nextClick, started = 0, 0, os.clock()
		local firstHp, damaged = coin:GetAttribute("Health"), false
		Ginger.target, Ginger.joined = id, joined
		local lastHp, lastProgress = coin:GetAttribute("Health"), os.clock()

		while alive() and coin.Parent do
			local now = os.clock()
			local hp = coin:GetAttribute("Health")
			if hp and hp <= 0 then break end
			if hp ~= lastHp then lastHp, lastProgress = hp, now end
			if now - lastProgress > 90 then gLog("HP не падает 90 сек, бросаю") break end

			local pets = GetEquippedPets() -- may still be loading after a world change
			local missing, count = {}, 0
			for _, p in ipairs(pets) do
				if joined[p.id] then count += 1 else missing[#missing + 1] = p.id end
			end
			Ginger.status = string.format("Breaking: %d/%d pets, HP %s", count, #pets, tostring(hp))

			if hp ~= firstHp then damaged = true end
			if onStall and not damaged and now - started > 10 then
				gLog("из-под локации урона нет, перехожу под сундук")
				onStall()
				onStall = nil
				table.clear(joined)
				lastJoin = 0
			end
			if not remote and not damaged and now - started > 25 and (tonumber(CONFIG.LegitFallback) or 0) > 0 then
				gLog("клики не наносят урон, перехожу на ремоут")
				remote = true
				table.clear(joined)
			end

			if not remote then
				if not Legit.hooked then count = clicked end
				-- never click when every pet is already there: the game would toggle them off
				if count < #pets and now >= nextClick then
					local group = count == 0 and #pets > 1
					Legit.requested[id] = now
					if group then
						pcall(Library.Signal.Fire, "Group Select Coin", coin)
					else
						legitSelect(coin)
					end
					while alive() and (Legit.sel[id] or 0) < now and os.clock() - now < 1.5 do task.wait(0.05) end
					if (Legit.sel[id] or 0) >= now then
						clicked = group and #pets or clicked + 1
						nextClick = os.clock() + legitGap()
					else
						gLog("игра не ответила на клик по сундуку")
						nextClick = os.clock() + 3
					end
				end
			elseif #missing > 0 and now - lastJoin > 2 then
				lastJoin = now
				if remotesReady() then
					local ok, res = netJoin(id, missing)
					if ok and type(res) == "table" then
						for _, petId in ipairs(missing) do
							if res[petId] == true then
								joined[petId] = true
							elseif res[petId] ~= nil then
								gLog("сервер не принял пета:", tostring(res[petId]))
							end
						end
					else
						gLog("Join Coin ошибка:", tostring(res))
					end
				else
					gLog("ремоуты Join Coin / Farm Coin не найдены")
				end
			end

			if now - lastReport > 5 then
				lastReport = now
				gLog(Ginger.status)
			end
			if remote then
				for petId in pairs(joined) do netHit(id, petId) end
			end
			task.wait(math.max(0.1, tonumber(CONFIG.HitInterval) or 0.1))
		end

		local hp = coin:GetAttribute("Health")
		local gone = not coin.Parent or (hp ~= nil and hp <= 0)
		Ginger.target = nil
		return gone and (next(joined) ~= nil or clicked > 0) and Library.WorldCmds.Get() == startWorld
	end

	-- area of the closest teleport pad (same way as AutoRankRewards.lua)
	local function nearestPadArea()
		local root = select(2, charParts())
		local okM, map = pcall(Library.WorldCmds.GetMap)
		local tps = okM and typeof(map) == "Instance" and map:FindFirstChild("Teleports")
		if not (root and tps) then return nil end
		local best, bestD
		for _, tp in ipairs(tps:GetChildren()) do
			if tp:IsA("BasePart") and areaUsable(tp.Name) then
				local d = (tp.Position - root.Position).Magnitude
				if not bestD or d < bestD then best, bestD = tp.Name, d end
			end
		end
		return best
	end

	local function placeAt(cf)
		local hum, root = charParts()
		if not hum then return false end
		root.Parent:PivotTo(cf)
		root.AssemblyLinearVelocity = Vector3.zero
		return true
	end

	-- Safe mode: hidden in the Safe Farm box under a point; AutoFarm.SafeStop brings the player back up
	local function hideUnder(pos, loc, depth)
		local anchor = pos + Vector3.new(0, 3, 0)
		local eggTP = _G.EggTools and _G.EggTools.SafeTP
		if eggTP then eggTP.release() end -- чтобы коробка яиц не тянула игрока к себе
		local first = not Safe.Enabled
		if first then
			Safe.Enabled = true
			Safe.Gen += 1
		end
		Safe.Anchor, Safe.Loc = anchor, loc
		safeGoTo(anchor, depth or CONFIG.GingerDepth)
		if first then
			table.insert(Safe.Conns, RunService.Stepped:Connect(safeNoclip))
			table.insert(Safe.Conns, RunService.Heartbeat:Connect(function() pcall(safeHold) end))
		end
	end

	-- under the chest, not inside it: measured from the lowest point of its parts
	local function hideUnderChest(coin)
		local pos = getPos(coin)
		local bottom = pos.Y
		for _, name in ipairs({ "Coin", "POS" }) do
			local p = coin:FindFirstChild(name)
			if p and p:IsA("BasePart") then
				local cf, size = p.CFrame, p.Size
				local half = (math.abs(cf.RightVector.Y) * size.X + math.abs(cf.UpVector.Y) * size.Y + math.abs(cf.LookVector.Y) * size.Z) / 2
				bottom = math.min(bottom, p.Position.Y - half)
			end
		end
		-- hideUnder puts the player at (point.Y + 3 - depth)
		hideUnder(Vector3.new(pos.X, bottom, pos.Z), coinLocation(coin), 3 + CONFIG.GingerChestGap)
	end

	-- каждый кадр во время телепорта: как только игрок появился на локации, сразу уводим вниз
	local function sinkOnArrival(area, sink)
		return RunService.Heartbeat:Connect(function()
			pcall(function()
				local pad, root = padOf(area), getRoot()
				if not (pad and root) then return end
				local d = root.Position - pad.Position
				if d.Y > -6 and Vector3.new(d.X, 0, d.Z).Magnitude < 30 then sink(pad) end
			end)
		end)
	end

	local function gingerTrip(area, tok)
		Ginger.busy = true
		_G.GingerBusy = true
		local t0 = os.clock()
		while _G.RankTripBusy and os.clock() - t0 < 60 do task.wait(0.3) end
		_G.RankTripBusy = true

		AutoFarm.NewCommand() -- cancels a running egg trip / route
		local function alive()
			return Ginger.on and Ginger.token == tok
		end

		t0 = os.clock()
		while (LegitEgg.moving or LegitEgg.atEgg) and os.clock() - t0 < 15 do task.wait(0.3) end
		local prevPause = _G.EggPlainPause
		_G.EggPlainPause = true

		local home, moved, hideBack = nil, false, false
		local mode = _G.GingerMode and _G.GingerMode() or "plain" -- "plain" | "safe" | "legit"
		gLog("режим:", mode)
		local ok, err = pcall(function()
			local _, root = charParts()
			if not root then return end
			-- точка возврата = место НАД локацией, даже если сейчас игрок под ней
			local cf, under = root.CFrame, false
			local eggs = _G.EggTools
			if Safe.Anchor and safeStanding(root.Position) then
				cf, under = CFrame.new(Safe.Anchor) * cf.Rotation, true
			elseif eggs and eggs.SafeTP and eggs.SafeTP.standing(root.Position) then
				cf, under = cf + Vector3.new(0, eggs.SafeTP.DEPTH, 0), true
			end
			hideBack = mode == "safe" and (under or AutoFarm.Enabled or (eggs and eggs.AutoOpen.Enabled) or false)
			local world = Library.WorldCmds.Get()
			home = { world = world, area = nearestPadArea() or firstArea(world) or cannonArea(world), cf = cf }

			task.wait(0.5) -- let the egg loop of the GUI stop
			pcall(AutoFarm.SafeStop, mode ~= "legit")
			AutoFarm.Stop() -- the GUI farm guard starts it again after the trip

			local chest = findGinger()
			if not chest then
				if not area then return end
				Ginger.status = "Teleporting to " .. area
				moved = true
				local conn = mode ~= "legit" and sinkOnArrival(area, function(pad) hideUnder(pad.Position, area) end)
				local okT, tpOk, why = pcall(teleportToArea, area, alive)
				if conn then conn:Disconnect() end
				if not okT then error(tpOk) end
				if not tpOk then gLog("телепорт не вышел:", why) return end
				-- Safe mode: wait for the chest hidden under the location
				local pad = mode ~= "legit" and not findGinger() and padOf(area)
				if pad then hideUnder(pad.Position, area) end
				local w0 = os.clock()
				while alive() and not chest and os.clock() - w0 < 60 do -- seconds to wait for the chest
					chest = findGinger()
					if not chest then task.wait(0.5) end
				end
			end

			if chest and alive() then
				local pos = getPos(chest)
				local _, r = charParts()
				moved = true
				if mode == "legit" and r and (r.Position - pos).Magnitude > 80 then
					teleportToArea(coinLocation(chest), alive)
				end
				if mode == "legit" then
					Ginger.status = "Walking to the chest"
					walkTo(standPoint({ Position = pos }), 4, 40, alive)
				elseif mode == "safe" then
					hideUnderChest(chest)
				else
					-- nothing enabled: stay under the location, closer to the surface for the fight
					local pad = padOf(coinLocation(chest))
					if pad then hideUnder(pad.Position, coinLocation(chest), CONFIG.GingerFightDepth) else hideUnderChest(chest) end
				end
				task.wait(1)
				local coinArea = coinLocation(chest)
				local broke = breakGinger(chest, alive, mode ~= "legit",
					mode == "plain" and function() hideUnderChest(chest) end or nil)
				gLog(broke and "сундук сломан" or "сундук не сломан")
				if broke and _G.GingerOnBroken then pcall(_G.GingerOnBroken, coinArea) end
				if alive() then
					Ginger.done[chest] = true
					task.wait(tonumber(CONFIG.GingerLootWait) or 1.5) -- loot
				end
			else
				gLog("сундук не найден (уже сломали?)")
			end
		end)
		if not ok then warn("[GINGER] " .. tostring(err)) end
		Ginger.target = nil
		pcall(AutoFarm.SafeStop, mode ~= "legit") -- does nothing unless the player is hidden

		-- back to the same world and the same spot, whatever happened above
		if moved and home and home.area and env.__PetToolsRun == RUN_ID then
			Ginger.status = "Returning to " .. home.area
			local function yes() return env.__PetToolsRun == RUN_ID end
			local back, why = false, nil
			local function homeCF()
				local eggs = _G.EggTools
				if hideBack and eggs and eggs.SafeTP then return eggs.SafeTP.dest(home.cf) end
				return home.cf
			end
			local conn = hideBack and sinkOnArrival(home.area, function() placeAt(homeCF()) end)
			for _ = 1, 2 do
				local okT, r, w = pcall(teleportToArea, home.area, yes)
				back, why = okT and r == true, w or r
				if back then break end
				task.wait(1)
			end
			if conn then conn:Disconnect() end
			if back and mode == "legit" then
				walkTo(home.cf.Position, 3, 120, yes)
			elseif back then
				placeAt(homeCF())
				task.wait(0.3)
				placeAt(homeCF()) -- the game may correct the position after loading
			else
				gLog("не смог вернуться:", tostring(why))
			end
		end

		PetController.Reset()
		_G.EggPlainPause = prevPause
		_G.RankTripBusy = false
		_G.GingerBusy = false
		Ginger.busy = false
	end

	local function onAnnounce(text)
		if not Ginger.on or type(text) ~= "string" then return end
		text = text:gsub("<[^>]->", ""):gsub("%s+", " ")
		local area = text:match("[Gg]ingerbread [Cc]hest has spawned in (.-) %(")
		if not area then return end
		for name in pairs(Library.Directory.Areas) do
			if name:lower() == area:lower() then
				if Ginger.lastArea ~= name or os.clock() - (Ginger.lastAt or 0) > 30 then
					Ginger.lastArea, Ginger.lastAt, Ginger.pending = name, os.clock(), name
					gLog("объявление:", name)
				end
				return
			end
		end
		gLog("неизвестная локация в объявлении:", area)
	end

	function AutoFarm.SetGinger(on)
		on = on and true or false
		if on == Ginger.on or not (Library and Library.Directory) then return end
		Ginger.on = on
		Ginger.token += 1
		for _, c in ipairs(Ginger.conns) do c:Disconnect() end
		table.clear(Ginger.conns)
		Ginger.pending = nil
		if not on then
			Ginger.status = "Off"
			return
		end

		local function watch(obj)
			if not (obj:IsA("TextLabel") or obj:IsA("TextButton")) then return end
			table.insert(Ginger.conns, obj:GetPropertyChangedSignal("Text"):Connect(function() onAnnounce(obj.Text) end))
		end
		for _, d in ipairs(LocalPlayer.PlayerGui:GetDescendants()) do watch(d) end -- old texts are not read
		table.insert(Ginger.conns, LocalPlayer.PlayerGui.DescendantAdded:Connect(function(d)
			watch(d)
			if d:IsA("TextLabel") then onAnnounce(d.Text) end
		end))
		pcall(function()
			table.insert(Ginger.conns, game:GetService("TextChatService").MessageReceived:Connect(function(m) onAnnounce(m.Text) end))
		end)

		local tok = Ginger.token
		task.spawn(function()
			while Ginger.on and Ginger.token == tok do
				if not Ginger.busy then
					Ginger.status = "Waiting for a Gingerbread Chest"
					if Ginger.pending or findGinger() then
						local area = Ginger.pending
						Ginger.pending = nil
						gingerTrip(area, tok)
					end
				end
				task.wait(1)
			end
		end)
	end

	-- для серверхопа: "chest" = сундук есть или идёт поход, "loading" = монеты ещё не прогрузились, "none" = сундука нет
	function AutoFarm.GingerState()
		if Ginger.busy or Ginger.pending or findGinger() then return "chest" end
		if not next(CoinManager.AllCoins) then return "loading" end
		return "none"
	end

	function AutoFarm.GetGingerStatus()
		return Ginger.status
	end

	-- called by OnManualJoin: which pets the game sent to the chest (legit mode)
	function AutoFarm.GingerJoined(cid, pets)
		if Ginger.target ~= tostring(cid) then return false end
		for _, id in pairs(pets) do Ginger.joined[tostring(id)] = true end
		return true
	end

end

local destroyed, sigConn, tools = false, nil, nil

local function destroy()
	if destroyed then return end
	destroyed = true
	if sigConn then pcall(function() sigConn:Disconnect() end) end
	local current = env.__PetToolsRun == RUN_ID
	if current then env.__PetToolsOff = true end
	LegitEgg.on = false
	LegitEgg.token += 1
	_G.EggPlainPause = false
	pcall(AutoFarm.SetGinger, false)
	pcall(AutoFarm.SafeStop)
	pcall(AutoFarm.Stop)
	for _, c in ipairs(CoinManager.Connections) do pcall(function() c:Disconnect() end) end
	table.clear(CoinManager.Connections)
	if current then _G.PetsManualJoin = nil end
	if _G.PetTools == tools then _G.PetTools = nil end
end

tools = {
	GetPetCount = function() return #GetEquippedPets() end, -- сколько петов сейчас экипировано
	CoinManager = CoinManager,
	PetController = PetController,
	AutoFarm = AutoFarm,
	Config = CONFIG,
	Destroy = destroy,
}
_G.PetTools = tools

local sig = env.PetsSignal
if sig and sig.OnClose then
	sigConn = sig.OnClose(destroy)
end
