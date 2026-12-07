-- LocalScript: авто-крафт Rainbow Machine (6 одинаковых golden петов -> rainbow)
-- 1) Remote ищется автоматически (вручную крафтить не нужно). Если не нашёлся - сделай один крафт руками.
-- 2) Включай/выключай крафт переменной:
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

-- Один шаг крафта (вызывается циклом, пока переменная включена)
local crafts, fails = 0, 0

local function craftStep()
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

	Library.Variables.UsingMachine = true
	local res = table.pack(pcall(function()
		return state.remote:InvokeServer(chosen)
	end))
	Library.Variables.UsingMachine = false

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
