-- LocalScript: авто-крафт Rainbow Machine (6 одинаковых golden петов -> rainbow)
-- 1) Remote ищется автоматически (вручную крафтить не нужно). Если не нашёлся - сделай один крафт руками.
-- 2) Крафт идёт только пока ты рядом с машиной. К машине тебя телепортирует кнопка в GUI (state.goToMachine).
-- 3) Golden и Rainbow можно включить одновременно: каждый крафтит, только пока ты рядом со СВОЕЙ машиной
--    (к какой машине идти, решаешь кнопками TP в GUI). Обращения к машинам идут по очереди.
-- 4) Включай/выключай крафт переменной:
--      _G.AutoRainbowCraft = true   -- крафтит, пока есть подходящие golden петы
--      _G.AutoRainbowCraft = false  -- не крафтит
-- Переменная выключена изначально. Повторный запуск скрипта отключает прошлую копию.

local env = (getgenv and getgenv()) or _G
local KEY, HOOK_KEY = "__AutoRainbow", "__AutoRainbowHook"

-- ===== НАСТРОЙКИ =====
local PETS_PER_CRAFT = 6     -- по умолчанию; в гуишке меняется слайдером (_G.AutoRainbowPets, 1-6)
local DELAY          = 0.5   -- пауза между крафтами (сек)
local RANDOM_GROUP   = true  -- true = случайная группа, false = по алфавиту
local SKIP_RARITIES  = {}    -- например { "Secret", "Mythical" } — этих не трогать
-- ======================

-- Выключаем прошлую копию: она перестаёт работать (цикл и подписки убираются),
-- но уже пойманный Remote запоминаем.
local prev = env[KEY]
local knownRemote = prev and prev.remote
local prevWasCrafting = prev and prev.running
if prev then
	prev.active, prev.running = false, false
	if prev.thread then pcall(task.cancel, prev.thread) end
	for _, c in ipairs(prev.connections) do pcall(function() c:Disconnect() end) end
end

local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Library = require(RS:WaitForChild("Framework"):WaitForChild("Library"))
while not Library.Loaded do RunService.Heartbeat:Wait() end

-- если прошлую копию оборвали посреди крафта — снимаем флаг машины
if prevWasCrafting then Library.Variables.UsingMachine = false end

-- переменная выключена изначально
_G.AutoRainbowCraft = false

local state = { active = true, running = false, remote = knownRemote, pending = false, thread = nil, connections = {} }
env[KEY] = state
local function isBusy() return state.running or state.tping end

local function inList(list, v)
	for _, x in ipairs(list) do if x == v then return true end end
	return false
end

-- для Rainbow нужны ТОЛЬКО golden петы (не rainbow / не dark matter)
local function eligible(pet)
	local dir = Library.Directory.Pets[pet.id]
	if not dir then return false end
	local r = dir.rarity
	if dir.isPremium or dir.isGift then return false end
	if not pet.g or pet.r or pet.dm or pet.l then return false end
	if r == "Event" or r == "Exclusive" then return false end
	if inList(SKIP_RARITIES, r) then return false end
	if Library.Shared.IsHardcore and not pet.hc then return false end
	return true
end

local function inBooth(uid)
	local ok, res = pcall(Library.Signal.Invoke, "Is Trading Booth Pet", uid)
	return ok and res
end

local function keepsAPet(chosen)
	local save = Library.Save.Get()
	if not save then return false end
	for _, p in ipairs(save.Pets) do
		if not (table.find(chosen, p.uid) or (not p.hc and Library.Shared.IsHardcore)) then
			return true
		end
	end
	return false
end

local used, badGroups = {}, {}

local function findGroup(n)
	local save = Library.Save.Get()
	if not save then return nil end

	local groups, order = {}, {}
	for _, pet in ipairs(save.Pets) do
		if not used[pet.uid] and eligible(pet) then
			local key = pet.id .. "|" .. (pet.hc and "hc" or "") .. "|" .. (pet.sh and "sh" or "")
			if not badGroups[key] then
				if not groups[key] then
					groups[key] = { hc = pet.hc or false, uids = {}, name = Library.Directory.Pets[pet.id].name }
					order[#order + 1] = key
				end
				table.insert(groups[key].uids, pet.uid)
			end
		end
	end

	-- оставляем только группы, где хватает петов
	local ready = {}
	for _, key in ipairs(order) do
		if #groups[key].uids >= n then ready[#ready + 1] = key end
	end
	if #ready == 0 then return nil end

	if RANDOM_GROUP then
		for i = #ready, 2, -1 do
			local j = math.random(i)
			ready[i], ready[j] = ready[j], ready[i]
		end
	else
		table.sort(ready)
	end

	for _, key in ipairs(ready) do
		local g = groups[key]
		local chosen = {}
		for i = 1, n do chosen[i] = g.uids[i] end
		if keepsAPet(chosen) then return key, g, chosen end
	end
	return nil
end

--------------------------------------------------------------------------------
-- ТЕЛЕПОРТ К МАШИНЕ (перед крафтом)
-- Если ты уже рядом с машиной - просто крафтим. Если нет - телепортируемся в область машин
-- (при необходимости со сменой мира), находим модель машины, подходим к ней и крафтим.
-- Логика взята из AutoIndex (3 способа телепорта + проверка, что мир реально сменился).
--------------------------------------------------------------------------------
local MACHINE_NAME   = "Rainbow Machine"  -- имя модели машины в карте мира
local MACHINE_AREA   = "Town"         -- область, где стоят машины (если нет такой - авто: первая область первого мира)
local NEAR_DISTANCE  = 40             -- ближе этого расстояния (студы) считаем, что мы рядом с машиной
local MACHINE_OFFSET = 8              -- на каком расстоянии от машины встаём
local TELEPORT_RETRIES = 5            -- кругов попыток телепорта (в каждом пробуются 3 способа)
local MACHINE_FAIL_COOLDOWN = 8       -- сек до новой попытки после неудачи

local Players = game:GetService("Players")
local player = Players.LocalPlayer
local Dir = Library.Directory
local machineCache, machineFailUntil = nil, 0

local function curWorld()
	local ok, w = pcall(Library.WorldCmds.Get)
	return ok and w or nil
end

local function areaUsable(an)
	local a = an and Dir.Areas[an]
	if not a then return false end
	local ok, res = pcall(function()
		local WC = Library.WorldCmds
		return WC.HasAccess(a.world) and WC.HasArea(an) and WC.HasTeleport(an)
	end)
	return ok and res and true or false
end

-- область машин: MACHINE_AREA -> "Town" -> самая первая область первого мира
local function machineArea()
	if areaUsable(MACHINE_AREA) then return MACHINE_AREA end
	if areaUsable("Town") then return "Town" end
	local firstWorld, order
	for wn, w in pairs(Dir.Worlds) do
		local o = w.worldOrder or math.huge
		if not order or o < order then firstWorld, order = wn, o end
	end
	local pick, bestMult
	for an, a in pairs(Dir.Areas) do
		if a.world == firstWorld and not a.hidden then
			local m = a.mult or math.huge
			if not bestMult or m < bestMult then pick, bestMult = an, m end
		end
	end
	return pick
end

local function inMachineWorld(area)
	local a = area and Dir.Areas[area]
	return a ~= nil and curWorld() == a.world
end

local function machinePos(inst)
	if inst:IsA("Model") then return inst:GetPivot().Position end
	return inst.Position
end

-- ищем модель машины. Имя в игре может отличаться (Golden Machine / GoldenMachine / Gold Machine ...),
-- поэтому после точного пути берём ЛЮБУЮ модель, в имени которой есть "machine" и слово-метка (как в AutoIndex)
local MACHINE_WORDS = { "rainbow" }
local function nameMatches(n)
	n = n:lower()
	if not n:find("machine", 1, true) then return false end
	for _, w in ipairs(MACHINE_WORDS) do
		if n:find(w, 1, true) then return true end
	end
	return false
end

local function listMachineNames()
	local names, seen = {}, {}
	for _, d in ipairs(workspace:GetDescendants()) do
		if (d:IsA("Model") or d:IsA("BasePart")) and d.Name:lower():find("machine", 1, true) then
			local full = d:GetFullName()
			if not seen[full] and #names < 12 then seen[full] = true; names[#names + 1] = full end
		end
	end
	return names
end

local function findMachine(area)
	if not inMachineWorld(area) then machineCache = nil; return nil end
	if machineCache and machineCache.Parent and machineCache:IsDescendantOf(workspace) then return machineCache end
	machineCache = nil

	local okMap, map = pcall(Library.WorldCmds.GetMap)
	if okMap and typeof(map) == "Instance" then
		local inter = map:FindFirstChild("Interactive")
		local exact = inter and inter:FindFirstChild(MACHINE_NAME)
		if exact and (exact:IsA("Model") or exact:IsA("BasePart")) then
			machineCache = exact
			return exact
		end
	end

	local camera = workspace.CurrentCamera
	local roots = {}
	if okMap and typeof(map) == "Instance" then roots[#roots + 1] = map end
	roots[#roots + 1] = workspace
	for _, root in ipairs(roots) do
		local part
		for _, d in ipairs(root:GetDescendants()) do
			if (d:IsA("Model") or d:IsA("BasePart")) and nameMatches(d.Name)
				and not (camera and d:IsDescendantOf(camera))
				and not (player.Character and d:IsDescendantOf(player.Character)) then
				if d:IsA("Model") then machineCache = d; return d end
				part = part or d
			end
		end
		if part then machineCache = part; return part end
	end
	return nil
end

-- мы рядом с машиной? (в нужном мире и ближе NEAR_DISTANCE)
local function isNearMachine(area)
	if not inMachineWorld(area) then return false end
	local inst = findMachine(area)
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	if not (inst and root) then return false end
	return (root.Position - machinePos(inst)).Magnitude <= NEAR_DISTANCE
end

-- ----- телепорт -----
local isExec = isexecutorclosure or checkclosure or function() return false end
local GC
local function findFn(name, marker)
	if not (getgc and islclosure) then return nil end
	GC = GC or getgc()
	for _, f in ipairs(GC) do
		if type(f) == "function" and islclosure(f) and not isExec(f) and debug.info(f, "n") == name then
			local ok, consts = pcall(debug.getconstants, f)
			if not ok or type(consts) ~= "table" or table.find(consts, marker) then return f end
		end
	end
end

local function manualTeleport(area)
	local WC = Library.WorldCmds
	if Library.Variables.Teleporting then return false, "You are already teleporting!" end
	if not WC.CanDoAction() then return false, "Cannot perform actions right now" end
	local a = Dir.Areas[area]
	if not a then return false, "Unknown area!" end
	if not (WC.HasAccess(a.world) and WC.HasArea(area) and WC.HasTeleport(area)) then
		return false, "нет доступа к миру/области"
	end
	if WC.Get() ~= a.world and not WC.Load(a.world) then return false, "World failed to load!" end
	local map = WC.GetMap()
	local tp = map and map.Teleports and map.Teleports:FindFirstChild(area)
	if not tp then return false, "No such teleport for area!" end
	local char = player.Character or player.CharacterAdded:Wait()
	local hum = char:WaitForChild("Humanoid")
	local root = char:WaitForChild("HumanoidRootPart")
	Library.Variables.Teleporting = true
	Library.Signal.Fire("Teleporting")
	task.wait(0.25)
	local cf = tp.CFrame
	char:PivotTo(cf + cf.UpVector * (hum.HipHeight + root.Size.Y / 2))
	pcall(Library.Network.Fire, "Performed Teleport", area)
	task.wait(0.25)
	Library.Variables.Teleporting = false
	return true
end

local TeleportFn
do
	local okF, f = pcall(function()
		if getsenv then
			for _, d in ipairs(player.PlayerScripts:GetDescendants()) do
				if d.Name == "Teleport" and (d:IsA("LocalScript") or d:IsA("ModuleScript")) then
					local ok, senv = pcall(getsenv, d)
					if ok and type(senv) == "table" and type(senv.Teleport) == "function" then return senv.Teleport end
				end
			end
		end
		return findFn("Teleport", "You are already teleporting!")
	end)
	TeleportFn = (okF and f) or manualTeleport
end

local function timed(sec, fn, ...)
	local args, res = table.pack(...), nil
	task.spawn(function() res = table.pack(pcall(fn, table.unpack(args, 1, args.n))) end)
	local t0 = os.clock()
	while not res and os.clock() - t0 < sec do task.wait(0.05) end
	return res or table.pack(false, "timeout")
end

local function arrived(area)
	local a = Dir.Areas[area]
	if not a or curWorld() ~= a.world then return false end
	local ok, map = pcall(Library.WorldCmds.GetMap)
	return ok and typeof(map) == "Instance" and map.Parent ~= nil and map:FindFirstChild("Teleports") ~= nil
end

local function waitArrived(area, sec)
	local t0, started = os.clock(), false
	task.wait(0.3)
	while os.clock() - t0 < sec and state.active do
		if Library.Variables.Teleporting then started = true end
		if not Library.Variables.Teleporting and arrived(area) then
			local c0 = os.clock()
			while not (player.Character and player.Character:FindFirstChild("HumanoidRootPart")) and os.clock() - c0 < 10 do
				task.wait(0.2)
			end
			return true
		end
		if not started and os.clock() - t0 > 4 then return false end
		task.wait(0.2)
	end
	return false
end

local function waitCanAct(sec)
	local t0 = os.clock()
	while isBusy() and os.clock() - t0 < sec do
		local oe = Library.Variables.OpeningEgg
		local ok, res = pcall(Library.WorldCmds.CanDoAction)
		if not (oe and oe > 0) and not (ok and res == false) then return end
		task.wait(0.1)
	end
end

local TELEPORT_STRATEGIES = {
	{ "функция игры", function(area)
		local r = timed(40, TeleportFn, area)
		if not r[1] then Library.Variables.Teleporting = false; return false, tostring(r[2]) end
		if not r[2] then return false, tostring(r[3]) end
		return true
	end },
	{ "кнопка в окне Teleport", function(area)
		local gui = Library.GUI and Library.GUI.Teleport
		local btn = gui and gui.Holder and gui.Holder:FindFirstChild(area)
		if not btn then return false, "кнопка области не найдена" end
		local fired = false
		if firesignal then fired = pcall(firesignal, btn.Activated) end
		if not fired and getconnections then
			local okC, conns = pcall(getconnections, btn.Activated)
			if okC and type(conns) == "table" then
				for _, c in ipairs(conns) do if pcall(function() c:Fire() end) then fired = true end end
			end
		end
		if not fired then return false, "firesignal/getconnections недоступны" end
		task.wait(0.6)
		return true
	end },
	{ "Force Teleport", function(area)
		local r = timed(20, Library.Network.Invoke, "Force Teleport", area)
		if not r[1] then return false, tostring(r[2]) end
		if r[2] == false then return false, tostring(r[3]) end
		return true
	end },
}

local function safeTeleport(area)
	local lastErr = "unknown"
	for attempt = 1, TELEPORT_RETRIES do
		for _, st in ipairs(TELEPORT_STRATEGIES) do
			if not isBusy() then return false, "остановлено" end
			waitCanAct(20)
			local okS, errS = st[2](area)
			if okS and waitArrived(area, 25) then task.wait(0.3); return true end
			errS = tostring(errS or "телепорт не начался / мир не загрузился")
			lastErr = st[1] .. ": " .. errS
			if errS:find("do not have access", 1, true) or errS:find("Unknown area", 1, true) or errS:find("нет доступа", 1, true) then
				return false, lastErr
			end
			if errS:find("already teleporting", 1, true) then
				if attempt >= 3 then Library.Variables.Teleporting = false end
				break
			end
			if errS:find("Cannot perform actions", 1, true) or errS:find("right now", 1, true) then break end
		end
		if attempt < TELEPORT_RETRIES then task.wait(0.5) end
	end
	return false, lastErr
end

-- точка РЯДОМ с машиной (сбоку, на земле), а не внутри неё: берём габариты модели и пробуем 8 направлений
local FAR_DISTANCE = 60   -- дальше этого от машины и крафт не проходит -> телепортируем обратно (один раз)
local function standPoint(inst, fromPos)
	local cf, size
	if inst:IsA("Model") then cf, size = inst:GetBoundingBox() else cf, size = inst.CFrame, inst.Size end
	local center = cf.Position
	local radius = math.clamp(math.max(size.X, size.Z) / 2 + 7, 10, 25)
	local baseY = center.Y - size.Y / 2
	local dir0 = (fromPos - center) * Vector3.new(1, 0, 1)
	dir0 = dir0.Magnitude > 0.1 and dir0.Unit or Vector3.new(0, 0, 1)
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Exclude
	rp.FilterDescendantsInstances = { player.Character, inst }
	for i = 0, 7 do
		local dir = CFrame.Angles(0, i * math.pi / 4, 0):VectorToWorldSpace(dir0)
		local p = center + dir * radius
		local hit = workspace:Raycast(Vector3.new(p.X, baseY + 30, p.Z), Vector3.new(0, -80, 0), rp)
		if hit and math.abs(hit.Position.Y - baseY) < 15 then
			return hit.Position + Vector3.new(0, 3.5, 0), center
		end
	end
	local p = center + dir0 * radius
	return Vector3.new(p.X, baseY + 4, p.Z), center
end

-- Главная функция: гарантирует, что мы стоим у машины. true = можно крафтить
local function ensureAtMachine(force)
	local area = machineArea()
	if not area then return false, "не нашёл область с машинами" end

	-- уже рядом - ничего не делаем
	if not force and isNearMachine(area) then return true end

	if machineFailUntil > os.clock() then return false, "машина недоступна (повторю позже)" end
	local function fail(msg)
		machineFailUntil = os.clock() + MACHINE_FAIL_COOLDOWN
		warn("[" .. MACHINE_NAME .. "] " .. tostring(msg))
		return false, msg
	end

	-- 1) не в том мире -> телепорт в область машин
	local teleported = false
	if not inMachineWorld(area) then
		local ok, err = safeTeleport(area)
		if not ok then return fail("телепорт в «" .. area .. "» не удался: " .. tostring(err)) end
		teleported = true
		if not inMachineWorld(area) then return fail("после телепорта мир не сменился") end
	end

	-- 2) ищем модель машины (после смены мира карта подгружается не сразу - ждём до 30 сек)
	local char = player.Character or player.CharacterAdded:Wait()
	local root = char:WaitForChild("HumanoidRootPart")
	local inst = findMachine(area)
	if not inst and not teleported then
		local ok, err = safeTeleport(area)
		if not ok then return fail("телепорт в «" .. area .. "» не удался: " .. tostring(err)) end
		char = player.Character or player.CharacterAdded:Wait()
		root = char:WaitForChild("HumanoidRootPart")
	end
	local t0, lastStream = os.clock(), 0
	while not inst and os.clock() - t0 < 30 and isBusy() do
		inst = findMachine(area)
		if not inst then
			if os.clock() - lastStream > 3 then
				lastStream = os.clock()
				pcall(function() player:RequestStreamAroundAsync(root.Position) end)
			end
			task.wait(0.5)
		end
	end
	if not inst then local nm = listMachineNames()
	if not inst then return fail("модель «" .. MACHINE_NAME .. "» не найдена. Похожие объекты: " .. (#nm > 0 and table.concat(nm, "; ") or "нет")) end end

	-- 3) подходим к машине: прогружаем область вокруг неё и ставим персонажа рядом
	char = player.Character or player.CharacterAdded:Wait()
	root = char:WaitForChild("HumanoidRootPart")
	local pos = machinePos(inst)
	pcall(function() player:RequestStreamAroundAsync(pos) end)
	local stand, look = standPoint(inst, root.Position)
	char:PivotTo(CFrame.lookAt(stand, Vector3.new(look.X, stand.Y, look.Z)))
	print("[AutoRainbow] встал рядом с машиной")
	task.wait(0.5)
	return true
end

-- Один шаг крафта (вызывается циклом, пока переменная включена)
local crafts, fails = 0, 0
local noInstUntil, lastFarNote = 0, 0

-- крафт идёт ТОЛЬКО когда мы рядом с машиной (в её мире и ближе FAR_DISTANCE)
local function nearMachine()
	local area = machineArea()
	if not area or not inMachineWorld(area) then return false end
	if os.clock() < noInstUntil then return false end
	local inst = findMachine(area)
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	if not (inst and root) then noInstUntil = os.clock() + 3; return false end
	return (root.Position - machinePos(inst)).Magnitude <= FAR_DISTANCE
end

-- телепорт к машине по кнопке из GUI (работает и при выключенном чекбоксе). Возвращает true | false, причина
function state.goToMachine()
	if state.tping then return false, "уже телепортирует" end
	state.tping = true
	machineFailUntil, noInstUntil = 0, 0
	local ok, res, why = pcall(ensureAtMachine, true)
	state.tping = false
	if not ok then return false, tostring(res) end
	return res and true or false, why
end

local function craftStep()
	if not nearMachine() then
		if os.clock() - lastFarNote > 30 then
			lastFarNote = os.clock()
			print("[AutoRainbow] ты не у машины - крафт ждёт (нажми кнопку TP to ... Machine)")
		end
		task.wait(1)
		return
	end
	local n = math.clamp(math.floor(tonumber(_G.AutoRainbowPets) or PETS_PER_CRAFT), 1, 6)
	local key, group, chosen = findGroup(n)
	if not key then
		-- групп нет: ждём новых golden петов и пробуем снова с чистого листа
		used, badGroups = {}, {}
		task.wait(2)
		return
	end

	local blocked = false
	for _, uid in ipairs(chosen) do
		if inBooth(uid) then used[uid] = true; blocked = true end
	end
	if blocked then
		task.wait(0.05)
		return
	end

	local rows = Library.RebornBalance.MachineRows(Library.Shared.RainbowMachineOdds, group.hc)
	if #rows < n then
		n = #rows
		for i = #chosen, n + 1, -1 do chosen[i] = nil end
	end
	for _, uid in ipairs(chosen) do used[uid] = true end

	-- общий замок: Golden и Rainbow можно включить вместе, но к машине они обращаются по очереди
	while (env.__MachineCraftUntil or 0) > os.clock() do task.wait(0.05) end
	env.__MachineCraftUntil = os.clock() + 20   -- страховка: замок сам снимется, даже если скрипт оборвали посреди крафта
	Library.Variables.UsingMachine = true
	local res = table.pack(pcall(function()
		return state.remote:InvokeServer(chosen)
	end))
	Library.Variables.UsingMachine = false
	env.__MachineCraftUntil = 0

	if res[1] and res[2] then
		crafts += 1
		fails = 0
	else
		fails += 1
		badGroups[key] = true
		if fails >= 3 then
			fails = 0
			task.wait(10)
			used, badGroups = {}, {}
		end
	end

	task.wait(DELAY)
end

--------------------------------------------------------------------------------
-- АВТОПОИСК REMOTE (без ручного крафта)
-- Игра переименовывает все ремоуты в "RemoteFunction", а настоящие имена хранит в кэше
-- Library.Network. У Network.Invoke среди upvalue есть помощник _remoteFunction(name): он
-- возвращает настоящий ремоут по имени и НЕ проходит античит-проверку _check.
-- Имя ремоута машины мы не знаем, поэтому берём все строки со словом "rainbow" из констант
-- функций игры и пробуем каждую как имя: неверное имя просто вернёт nil.
-- Сам Library.Network.Invoke отсюда вызывать нельзя (_check блокирует и логирует).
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

-- чем выше, тем больше похоже на ремоут самого крафта; -1 = точно не он
local function nameScore(name)
	local l = name:lower()
	for _, bad in ipairs({ "get ", "odds", "info", "data", "cost", "check", "remaining", "^is ", "unlock", "claim" }) do
		if l:find(bad) then return -1 end
	end
	local sc = 0
	if l:find("^use") then sc += 3 end
	if l:find("convert") or l:find("craft") or l:find("activate") then sc += 2 end
	if l:find("machine") then sc += 2 end
	if l:find("rainbow") then sc += 1 end
	return sc
end

local function findRainbowRemote()
	if not getgc then return nil, "getgc недоступен" end
	local net = Library.Network
	local resolver = type(net) == "table" and getResolver(net.Invoke, "_remoteFunction")
	if not resolver then return nil, "_remoteFunction не найден" end

	local okG, funcs = pcall(getgc, false)
	if not okG or type(funcs) ~= "table" then return nil, "getgc не сработал" end

	local seen, best = {}, nil
	for i, f in ipairs(funcs) do
		if type(f) == "function" then
			local okC, cons = pcall(debug.getconstants, f)
			if okC and type(cons) == "table" then
				for _, c in pairs(cons) do
					if type(c) == "string" and #c >= 4 and #c <= 60 and not seen[c]
						and c:lower():find("rainbow", 1, true)
					then
						seen[c] = true
						local ok, r = pcall(resolver, c)
						if ok and typeof(r) == "Instance" and r:IsA("RemoteFunction") then
							local sc = nameScore(c)
							if sc >= 0 and (not best or sc > best.score) then
								best = { name = c, remote = r, score = sc }
							end
						end
					end
				end
			end
		end
		if i % 3000 == 0 then task.wait() end
	end
	if best then return best.remote, best.name end
	return nil, "подходящее имя не найдено"
end

task.spawn(function()
	local tries, lastErr = 0, nil
	while state.active and not state.remote and tries < 12 do
		local r, info = findRainbowRemote()
		if r then
			if not state.remote then
				state.remote = r
				print("[AutoRainbow] remote найден автоматически: " .. tostring(info))
			end
			return
		end
		lastErr = info
		tries += 1
		task.wait(5)
	end
	if state.active and not state.remote then
		warn("[AutoRainbow] remote не найден автоматически (" .. tostring(lastErr) .. "): сделай один крафт руками")
	end
end)

-- Главный цикл: работает всегда, но крафтит только при _G.AutoRainbowCraft = true
state.thread = task.spawn(function()
	local wasOn = false

	while state.active do
		local on = _G.AutoRainbowCraft and true or false

		if on and not wasOn then
			used, badGroups = {}, {}
			crafts, fails = 0, 0
		end
		wasOn = on

		if not on then
			state.running = false
			task.wait(0.1)
		elseif not state.remote then
			state.running = false
			task.wait(0.25)
		else
			state.running = true
			local ok = pcall(craftStep)
			if not ok then
				Library.Variables.UsingMachine = false
				env.__MachineCraftUntil = 0
				task.wait(1)
			end
		end
	end
end)

-- хук ставится один раз за сессию (читает актуальный state из env, повторный запуск его не дублирует).
-- Ловит InvokeServer(таблица uid) внутри Convert(); проверка «пет golden» делается уже после хука
if not env[HOOK_KEY] then
	env[HOOK_KEY] = true
	local old
	old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
		if getnamecallmethod() == "InvokeServer" then
			local s = env[KEY]
			if s and s.active and not s.remote and not s.pending and not checkcaller() then
				local uids = ...
				if Library.Variables.UsingMachine and type(uids) == "table" then
					s.pending = true
					local remote = self
					task.defer(function()
						local pet = uids[1] and Library.PetCmds.Get(uids[1])
						-- Rainbow-крафт принимает golden петов; у Golden-крафта петы ещё не golden
						if pet and pet.g and not pet.r and not pet.dm then
							s.remote = remote
						end
						s.pending = false
					end)
				end
			end
		end
		return old(self, ...)
	end))
end
