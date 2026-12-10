-- LocalScript: Auto Dark Matter v1
--
-- Что делает (когда включён _G.AutoDarkMatter = true / тоггл Dark Matter в GUI: Auto -> Auto Machines):
--   1) каждые несколько секунд смотрит очередь Dark Matter машины (save.DarkMatterQueue);
--   2) если в ней есть ГОТОВЫЙ пет - запоминает, где ты стоишь (мир + точное место) и в каком мире/области ты сейчас;
--   3) телепортирует тебя в мир Tech к Dark Matter машине, забирает готовых петов (Redeem All);
--   4) телепортирует обратно в тот мир, где ты был, и ставит на запомненное место.
-- Если машина стоит в том же мире, где ты - обходится без телепорта между мирами (идёт к машине и обратно на место).
--
-- Кнопка в GUI "TP to Dark Matter Machine": телепорт в мир машины и к ней (без возврата) - env.__AutoDarkMatter.goToMachine().
--
-- Логика телепорта между мирами, поиска области/модели машины и сбора взята из AutoIndex.lua (3 способа телепорта,
-- каждый раз проверяется, что мир реально сменился). Remote-ы ("Redeem All Dark Matter Pets" / "Redeem Dark Matter Pet")
-- ищутся сами через помощник _remoteFunction у Network.Invoke, запасной вариант - Library.Network.Invoke.
--
-- Скрипт НЕ работает (ждёт), пока:
--   * включён Auto Index (_G.AutoIndexFarm) - он сам ходит к машине и телепортируется, два скрипта мешали бы друг другу;
--   * идёт авто-открытие яиц (EggTools.AutoOpen.Enabled) - ему нужно стоять у яйца / на своей AFK-точке;
--   * ты спрятан Safe Teleport-ом под картой (иначе вернуть на запомненное место было бы небезопасно).
-- Это можно поменять в НАСТРОЙКАХ ниже.
--
-- Область машины можно задать вручную: _G.DarkMatterArea = "Tech Spawn" (имя области из Teleport-окна) до запуска.
-- Повторный запуск скрипта заменяет прошлую копию.

local env = (getgenv and getgenv()) or _G
local KEY = "__AutoDarkMatter"

-- ===== НАСТРОЙКИ =====
local CHECK_INTERVAL    = 5      -- как часто смотреть очередь машины (сек)
local MACHINE_OFFSET    = 8      -- на каком расстоянии от машины встаём (студы)
local TELEPORT_RETRIES  = 6      -- кругов попыток телепорта (в каждом пробуются 3 способа)
local FAIL_COOLDOWN     = 60     -- после неудачной поездки не пытаться снова столько секунд
local PAUSE_WHEN_INDEX  = true   -- ждать, пока включён Auto Index
local PAUSE_WHEN_EGGS   = true   -- ждать, пока идёт авто-открытие яиц
local PAUSE_WHEN_HIDDEN = true   -- ждать, пока ты спрятан Safe Teleport-ом под картой
local RETURN_TOLERANCE  = 12     -- если после возврата дальше этого от запомненного места - ставим на него ещё раз
-- ======================

if env[KEY] and env[KEY].Destroy then
	pcall(env[KEY].Destroy)
end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer

local Library = require(RS:WaitForChild("Framework"):WaitForChild("Library"))
while not Library.Loaded do RunService.Heartbeat:Wait() end

local Dir = Library.Directory
local WC = Library.WorldCmds

local S = {
	alive = true,
	busy = false,
	status = "Idle",
	failUntil = 0,
	foundArea = nil,   -- область, где нашлась машина (запоминаем)
	scanAllDone = false,
	machine = nil,     -- кэш модели машины
	remotes = {},
	lastFind = {},
}

local function setStatus(text)
	S.status = tostring(text)
end

if _G.AutoDarkMatter == nil then _G.AutoDarkMatter = false end

if Library.Shared.IsTradingPlaza then
	setStatus("Trading Plaza: teleports are disabled")
end

--------------------------------------------------------------------------------
-- вспомогательное
--------------------------------------------------------------------------------
-- вызов с таймаутом: возвращает table.pack(pcall-результат) или { false, "timeout" }
local function timed(sec, fn, ...)
	local args, res = table.pack(...), nil
	task.spawn(function()
		res = table.pack(pcall(fn, table.unpack(args, 1, args.n)))
	end)
	local t0 = os.clock()
	while not res and os.clock() - t0 < sec do task.wait(0.05) end
	if not res then
		warn("[AutoDarkMatter] сервер не ответил за " .. sec .. " сек")
		return table.pack(false, "timeout")
	end
	return res
end

local function getRoot()
	local ch = player.Character
	return ch and ch:FindFirstChild("HumanoidRootPart")
end

local function waitRoot(sec)
	local t0 = os.clock()
	local r = getRoot()
	while not r and os.clock() - t0 < (sec or 10) do
		task.wait(0.2)
		r = getRoot()
	end
	return r
end

local function stopVelocity(root)
	pcall(function()
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end)
end

--------------------------------------------------------------------------------
-- телепорт между мирами (из AutoIndex.lua)
-- Смена мира делается внутри функции игры; из потока executor игра может отклонять внутренние вызовы,
-- поэтому пробуем 3 способа по очереди и каждый раз ПРОВЕРЯЕМ, что мир реально сменился.
--------------------------------------------------------------------------------
local isExec = isexecutorclosure or checkclosure or function() return false end
local GC
local function findFn(name, marker)
	if not getgc then return nil end
	GC = GC or getgc()
	for _, f in ipairs(GC) do
		if type(f) == "function" and islclosure(f) and not isExec(f) and debug.info(f, "n") == name then
			local ok, consts = pcall(debug.getconstants, f)
			if not ok or type(consts) ~= "table" or table.find(consts, marker) then
				return f
			end
		end
	end
end

local function findTeleportFn()
	if getsenv then
		for _, d in ipairs(player.PlayerScripts:GetDescendants()) do
			if d.Name == "Teleport" and (d:IsA("LocalScript") or d:IsA("ModuleScript")) then
				local ok, senv = pcall(getsenv, d)
				if ok and type(senv) == "table" and type(senv.Teleport) == "function" then
					return senv.Teleport
				end
			end
		end
	end
	return findFn("Teleport", "You are already teleporting!")
end

local function manualTeleport(area)
	if Library.Variables.Teleporting then return false, "You are already teleporting!" end
	if not WC.CanDoAction() then return false, "Cannot perform actions right now" end

	local a = Dir.Areas[area]
	if not a then return false, "Unknown area!" end
	if not (WC.HasAccess(a.world) and WC.HasArea(area) and WC.HasTeleport(area)) then
		return false, "no access to the world/area or teleport is not bought"
	end
	if WC.Get() ~= a.world and not WC.Load(a.world) then
		return false, "World failed to load!"
	end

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

local TeleportFn = findTeleportFn() or manualTeleport

local function curWorld()
	local ok, w = pcall(WC.Get)
	return ok and w or nil
end

local function arrived(area)
	local a = Dir.Areas[area]
	if not a or curWorld() ~= a.world then return false end
	local ok, map = pcall(WC.GetMap)
	return ok and typeof(map) == "Instance" and map.Parent ~= nil and map:FindFirstChild("Teleports") ~= nil
end

-- можно ли сейчас телепортироваться (не идёт анимация яйца, игра разрешает действия)
local function canAct()
	local oe = Library.Variables.OpeningEgg
	if oe and oe > 0 then return false end
	local ok, res = pcall(WC.CanDoAction)
	if ok and res == false then return false end
	return true
end

local function waitCanAct(sec)
	local t0 = os.clock()
	while S.alive and not canAct() and os.clock() - t0 < sec do
		task.wait(0.1)
	end
end

local function waitArrived(area, sec)
	local t0 = os.clock()
	local started = false
	task.wait(0.3)
	while os.clock() - t0 < sec do
		if Library.Variables.Teleporting then started = true end
		if not Library.Variables.Teleporting and arrived(area) then
			local c0 = os.clock()
			while not getRoot() and os.clock() - c0 < 10 do task.wait(0.2) end
			return true
		end
		if not started and os.clock() - t0 > 4 then return false end
		task.wait(0.2)
	end
	return false
end

local function viaGame(area)
	local r = timed(40, TeleportFn, area)
	local ok, success, msg = r[1], r[2], r[3]
	if not ok then
		Library.Variables.Teleporting = false -- функция игры упала и оставила флаг включённым
		return false, tostring(success)
	end
	if not success then return false, tostring(msg) end
	return true
end

local function viaUI(area)
	local gui = Library.GUI and Library.GUI.Teleport
	local holder = gui and gui.Holder
	local btn = holder and holder:FindFirstChild(area)
	if not btn then return false, "area button not found in the Teleport window: " .. area end
	local fired = false
	if firesignal then fired = pcall(firesignal, btn.Activated) end
	if not fired and getconnections then
		local okC, conns = pcall(getconnections, btn.Activated)
		if okC and type(conns) == "table" then
			for _, c in ipairs(conns) do
				if pcall(function() c:Fire() end) then fired = true end
			end
		end
	end
	if not fired then return false, "firesignal/getconnections are not available in this executor" end
	task.wait(0.6)
	return true
end

local function viaForce(area)
	local a = Dir.Areas[area]
	if not (a and WC.HasAccess(a.world) and WC.HasArea(area)) then
		return false, "no access to the area"
	end
	local r = timed(20, Library.Network.Invoke, "Force Teleport", area)
	local ok, res, msg = r[1], r[2], r[3]
	if not ok then return false, tostring(res) end
	if res == false then return false, tostring(msg) end
	return true
end

local STRATEGIES = {
	{ "game function", viaGame },
	{ "Teleport window button", viaUI },
	{ "Force Teleport", viaForce },
}

local function areaPadPos(area)
	local ok, map = pcall(WC.GetMap)
	if not (ok and typeof(map) == "Instance") then return nil end
	local tps = map:FindFirstChild("Teleports")
	local tp = tps and tps:FindFirstChild(area)
	if not tp then return nil end
	if tp:IsA("BasePart") then return tp.Position end
	if tp:IsA("Model") then return tp:GetPivot().Position end
	return nil
end

-- ждём, пока игра РЕАЛЬНО перенесёт персонажа на площадку области и он перестанет двигаться
local function waitLanded(area, startPos, sec)
	local t0 = os.clock()
	local lastP, stableSince = nil, nil
	while os.clock() - t0 < sec do
		local r = getRoot()
		local p = r and r.Position
		if p and not Library.Variables.Teleporting then
			local pad = areaPadPos(area)
			local moved = startPos == nil or (p - startPos).Magnitude > 20
			local near = pad ~= nil and Vector2.new(p.X - pad.X, p.Z - pad.Z).Magnitude < 80
			if moved or near then
				if lastP and (p - lastP).Magnitude < 0.5 then
					stableSince = stableSince or os.clock()
					if os.clock() - stableSince >= 0.3 then return true end
				else
					stableSince = nil
				end
			end
			lastP = p
		end
		task.wait(0.1)
	end
	return false
end

local function safeTeleport(area)
	local lastErr = "unknown"
	for attempt = 1, TELEPORT_RETRIES do
		if not S.alive then return false, "stopped" end
		for _, st in ipairs(STRATEGIES) do
			if not S.alive then return false, "stopped" end
			waitCanAct(20)
			local r0 = getRoot()
			local startPos = r0 and r0.Position
			local okS, errS = st[2](area)
			if okS and waitArrived(area, 25) then
				waitLanded(area, startPos, 6)
				return true
			end
			errS = tostring(errS or "teleport did not start / world did not load")
			lastErr = st[1] .. ": " .. errS
			if errS:find("do not have access", 1, true) or errS:find("do not own", 1, true)
				or errS:find("Unknown area", 1, true) or errS:find("no access", 1, true) then
				return false, lastErr
			end
			if errS:find("already teleporting", 1, true) then
				if attempt >= 3 then Library.Variables.Teleporting = false end
				break
			end
			if errS:find("Cannot perform actions", 1, true) or errS:find("right now", 1, true) then
				break
			end
		end
		if attempt < TELEPORT_RETRIES then task.wait(0.5) end
	end
	return false, lastErr
end

--------------------------------------------------------------------------------
-- области и модель Dark Matter машины (из AutoIndex.lua)
--------------------------------------------------------------------------------
local function areaUsable(an)
	local a = an and Dir.Areas[an]
	if not a then return false end
	local ok, res = pcall(function()
		return WC.HasAccess(a.world) and WC.HasArea(an) and WC.HasTeleport(an)
	end)
	return ok and res and true or false
end

-- области, где может стоять Dark Matter машина, от самой вероятной
local function areaCandidates(filter, limit)
	local list = {}
	for an, a in pairs(Dir.Areas) do
		if not a.hidden and filter(an, a) and areaUsable(an) then
			local w = Dir.Worlds[a.world]
			list[#list + 1] = { name = an, s1 = (w and w.worldOrder) or 0, s2 = a.mult or 0 }
		end
	end
	table.sort(list, function(x, y)
		if x.s1 ~= y.s1 then return x.s1 < y.s1 end
		if x.s2 ~= y.s2 then return x.s2 < y.s2 end
		return x.name < y.name
	end)
	local out = {}
	for i = 1, math.min(limit, #list) do out[i] = list[i].name end
	return out
end

local function townArea()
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

-- упорядоченный список областей-кандидатов (без повторов)
local function areaList()
	local out, seen = {}, {}
	local function add(an)
		if an and not seen[an] and areaUsable(an) then
			seen[an] = true
			out[#out + 1] = an
		end
	end
	add(_G.DarkMatterArea)
	add(S.foundArea)
	for _, an in ipairs(areaCandidates(function(_, a) return tostring(a.world or ""):lower():find("tech", 1, true) ~= nil end, 2)) do add(an) end
	for _, an in ipairs(areaCandidates(function(an) return an:lower():find("tech", 1, true) ~= nil end, 1)) do add(an) end
	add(townArea())
	return out
end

local function machinePos(inst)
	if inst:IsA("Model") then return inst:GetPivot().Position end
	return inst.Position
end

-- модель машины: только когда мы в мире этой области (иначе можно найти устаревшую/чужую модель)
local function findMachine(area)
	local a = Dir.Areas[area]
	if not a or curWorld() ~= a.world then
		S.machine = nil
		return nil
	end
	local cached = S.machine
	if cached and cached.Parent and cached:IsDescendantOf(workspace) then return cached end
	S.machine = nil

	-- точный путь из игры: <карта мира>.Interactive["Dark Matter Machine"]
	local okE, mapE = pcall(WC.GetMap)
	local inter = okE and typeof(mapE) == "Instance" and mapE:FindFirstChild("Interactive")
	local exact = inter and inter:FindFirstChild("Dark Matter Machine")
	if exact and (exact:IsA("Model") or exact:IsA("BasePart")) then
		S.machine = exact
		return exact
	end

	local function match(n)
		n = n:lower()
		if not n:find("machine", 1, true) and not n:find("matter", 1, true) then return false end
		return n:find("dark matter", 1, true) or n:find("darkmatter", 1, true) or n:find("dark", 1, true)
	end
	local roots = {}
	if okE and typeof(mapE) == "Instance" then roots[#roots + 1] = mapE end
	roots[#roots + 1] = workspace
	local camera = workspace.CurrentCamera
	for _, root in ipairs(roots) do
		local part
		for _, d in ipairs(root:GetDescendants()) do
			if (d:IsA("Model") or d:IsA("BasePart")) and match(d.Name)
				and not (camera and d:IsDescendantOf(camera))
				and not (player.Character and d:IsDescendantOf(player.Character)) then
				if d:IsA("Model") then
					S.machine = d
					return d
				end
				part = part or d
			end
		end
		if part then
			S.machine = part
			return part
		end
	end
	return nil
end

-- телепорт к машине в конкретной области. true | false, причина
local function goToMachineIn(area)
	local a = Dir.Areas[area]
	if not a then return false, "unknown area " .. tostring(area) end

	local teleported = false
	if curWorld() ~= a.world then
		local ok, err = safeTeleport(area)
		if not ok then return false, "teleport to '" .. area .. "' failed: " .. tostring(err) end
		teleported = true
		if curWorld() ~= a.world then
			return false, "the world did not change after the teleport (now: " .. tostring(curWorld()) .. ")"
		end
	end

	local inst = findMachine(area)
	if not inst and not teleported then
		-- мы в нужном мире, но карта вокруг не подгрузилась - телепорт в область
		local ok, err = safeTeleport(area)
		if not ok then return false, "teleport to '" .. area .. "' failed: " .. tostring(err) end
	end
	local t0 = os.clock()
	while not inst and os.clock() - t0 < 12 and S.alive do
		inst = findMachine(area)
		if not inst then task.wait(0.5) end
	end
	if not inst then return false, "machine model not found in '" .. area .. "'" end

	local root = waitRoot(10)
	local char = player.Character
	if not (root and char) then return false, "character is not ready" end
	local pos = machinePos(inst)
	local away = (root.Position - pos) * Vector3.new(1, 0, 1)
	away = away.Magnitude > 0.1 and away.Unit or Vector3.new(0, 0, 1)
	char:PivotTo(CFrame.new(pos + away * MACHINE_OFFSET + Vector3.new(0, 3, 0)))
	stopVelocity(root)
	task.wait(0.5)
	return true
end

-- к Dark Matter машине: перебираем вероятные области; если не нашлось - один раз обходим первую область каждого мира
local function goToMachine()
	local errs = {}
	local seen = {}
	local function try(an)
		if seen[an] or not S.alive then return false end
		seen[an] = true
		local ok, err = goToMachineIn(an)
		if ok then
			S.foundArea = an
			return true
		end
		errs[#errs + 1] = an .. ": " .. tostring(err)
		if S.foundArea == an then S.foundArea = nil end
		return false
	end

	for _, an in ipairs(areaList()) do
		if try(an) then return true end
	end

	if not S.scanAllDone and S.alive then
		S.scanAllDone = true
		local byWorld = {}
		for an, a in pairs(Dir.Areas) do
			if not a.hidden and areaUsable(an) then
				local cur = byWorld[a.world]
				if not cur or (a.mult or 0) < cur.m then byWorld[a.world] = { n = an, m = a.mult or 0 } end
			end
		end
		local triedWorld = {}
		for an in pairs(seen) do
			local a = Dir.Areas[an]
			if a then triedWorld[a.world] = true end
		end
		for w, v in pairs(byWorld) do
			if not triedWorld[w] and try(v.n) then return true end
		end
	end

	return false, #errs > 0 and table.concat(errs, " | ") or "no suitable areas (set _G.DarkMatterArea = \"<area name>\")"
end

--------------------------------------------------------------------------------
-- очередь машины: save.DarkMatterQueue = { слот -> { petId, readyTime, hardcore } }
--------------------------------------------------------------------------------
local function queue()
	local save = Library.Save.Get()
	local q = save and save.DarkMatterQueue
	return type(q) == "table" and q or {}
end

local function queueCount()
	local n = 0
	for _ in pairs(queue()) do n += 1 end
	return n
end

-- серверное время (как в игре: Get OSTime + прошедшее время клиента)
local t0s, c0s
local function serverNow()
	if not t0s then
		t0s, c0s = os.time(), os.clock()
		task.spawn(function()
			local ok, t = pcall(Library.Network.Invoke, "Get OSTime")
			if ok and tonumber(t) then
				t0s, c0s = tonumber(t), os.clock()
			end
		end)
	end
	return t0s + (os.clock() - c0s)
end

local function readySlots()
	local list, now = {}, serverNow()
	for slot, q in pairs(queue()) do
		if type(q) == "table" and (tonumber(q.readyTime) or math.huge) - now <= 1 then
			list[#list + 1] = slot
		end
	end
	return list
end

local function nextLeft()
	local best, now = nil, serverNow()
	for _, q in pairs(queue()) do
		if type(q) == "table" and tonumber(q.readyTime) then
			local left = q.readyTime - now
			if not best or left < best then best = left end
		end
	end
	return best
end

local function fmt(sec)
	sec = math.max(0, math.floor(sec or 0))
	local ok, s = pcall(Library.Functions.TimeString, sec)
	if ok and type(s) == "string" then return s end
	return string.format("%d:%02d:%02d", sec // 3600, sec % 3600 // 60, sec % 60)
end

--------------------------------------------------------------------------------
-- Remote-ы: настоящий ремоут по имени отдаёт помощник _remoteFunction (upvalue Network.Invoke).
-- Запасной вариант - сам Library.Network.Invoke.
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

local function getRemote(name)
	local r = S.remotes[name]
	if typeof(r) == "Instance" and r.Parent ~= nil then return r end
	S.remotes[name] = nil
	if os.clock() - (S.lastFind[name] or -1e9) < 30 then return nil end
	S.lastFind[name] = os.clock()
	local net = Library.Network
	local helper = type(net) == "table" and findHelper(net.Invoke, "_remoteFunction")
	if not helper then return nil end
	local found = safeResolve(helper, name)
	if found and found:IsA("RemoteFunction") then
		S.remotes[name] = found
		return found
	end
	return nil
end

local function invoke(name, ...)
	local args = table.pack(...)
	local r = getRemote(name)
	if r then
		return timed(15, function() return r:InvokeServer(table.unpack(args, 1, args.n)) end)
	end
	return timed(15, Library.Network.Invoke, name, table.unpack(args, 1, args.n))
end

-- забрать готовых петов (Redeem All; если не вышло - по слотам). true = очередь уменьшилась
local function collectReady()
	local ready = readySlots()
	if #ready == 0 then return false, "nothing is ready" end
	local before = queueCount()
	local function shrunk(sec)
		local t0 = os.clock()
		while queueCount() >= before and os.clock() - t0 < sec do task.wait(0.25) end
		return queueCount() < before
	end

	invoke("Redeem All Dark Matter Pets")
	if shrunk(3) then return true end

	for _, slot in ipairs(ready) do
		invoke("Redeem Dark Matter Pet", slot)
		task.wait(0.3)
	end
	if shrunk(3) then return true end
	return false, "the server did not give the pets (maybe they are not ready yet)"
end

--------------------------------------------------------------------------------
-- запомнить место и вернуться
--------------------------------------------------------------------------------
-- область (с площадкой телепорта), ближайшая к игроку в ТЕКУЩЕМ мире: по ней вернёмся в этот мир
local function nearestArea()
	local root = getRoot()
	if not root then return nil end
	local ok, map = pcall(WC.GetMap)
	local tps = ok and typeof(map) == "Instance" and map:FindFirstChild("Teleports")
	if not tps then return nil end
	local w = curWorld()
	local best, bd
	for _, tp in ipairs(tps:GetChildren()) do
		local a = Dir.Areas[tp.Name]
		if a and a.world == w then
			local pos = tp:IsA("BasePart") and tp.Position or (tp:IsA("Model") and tp:GetPivot().Position) or nil
			if pos then
				local d = (pos - root.Position).Magnitude
				if not bd or d < bd then best, bd = tp.Name, d end
			end
		end
	end
	return best
end

local function worldFallbackArea(world)
	local pick, bestMult
	for an, a in pairs(Dir.Areas) do
		if a.world == world and not a.hidden and areaUsable(an) then
			local m = a.mult or math.huge
			if not bestMult or m < bestMult then pick, bestMult = an, m end
		end
	end
	return pick
end

local function rememberPlace()
	local root = getRoot()
	if not root then return nil end
	return { world = curWorld(), cf = root.CFrame, area = nearestArea() }
end

local function returnToPlace(origin)
	if not origin then return true end
	if origin.world ~= nil and curWorld() ~= origin.world then
		local area = origin.area
		if not (area and areaUsable(area) and Dir.Areas[area] and Dir.Areas[area].world == origin.world) then
			area = worldFallbackArea(origin.world)
		end
		if not area then return false, "no area to return to the world '" .. tostring(origin.world) .. "'" end
		local ok, err = safeTeleport(area)
		if not ok then return false, "return teleport failed: " .. tostring(err) end
		if curWorld() ~= origin.world then
			return false, "the world did not change on return (now: " .. tostring(curWorld()) .. ")"
		end
	end
	for _ = 1, 2 do
		local root = waitRoot(15)
		if not root then return false, "character is not ready" end
		root.CFrame = origin.cf
		stopVelocity(root)
		task.wait(0.4)
		root = getRoot()
		if root and (root.Position - origin.cf.Position).Magnitude <= RETURN_TOLERANCE then return true end
	end
	return true
end

--------------------------------------------------------------------------------
-- поездка: запомнить место -> к машине -> забрать -> обратно -> на место
--------------------------------------------------------------------------------
local function runTrip()
	local origin = rememberPlace()
	if not origin then return false, "character is not ready" end

	setStatus("Dark Matter: going to the machine...")
	waitCanAct(20)
	local okM, errM = goToMachine()
	local collected, errC = false, nil
	if okM then
		setStatus("Dark Matter: collecting...")
		collected, errC = collectReady()
		task.wait(0.5)
	else
		errC = errM
	end

	-- возвращаемся В ЛЮБОМ СЛУЧАЕ, даже если забрать не вышло
	setStatus("Dark Matter: returning...")
	local okR, errR = returnToPlace(origin)
	if not okR then warn("[AutoDarkMatter] " .. tostring(errR)) end

	if collected then
		setStatus("Dark Matter: collected" .. (okR and "" or " (could not return: " .. tostring(errR) .. ")"))
		return true
	end
	return false, tostring(errC or errR or "unknown")
end

local function inSafeBox()
	local root = getRoot()
	if not root then return false end
	for _, o in ipairs(workspace:GetChildren()) do
		if o:IsA("BasePart") and o.Name:sub(1, 10) == "SafeTPBox_" then
			local p = o.Position
			local half = o.Size.X / 2
			local floorTop = p.Y + o.Size.Y / 2
			if math.abs(root.Position.X - p.X) <= half and math.abs(root.Position.Z - p.Z) <= half
				and root.Position.Y >= floorTop - 1 and root.Position.Y <= floorTop + 16 then
				return true
			end
		end
	end
	return false
end

local function pausedReason()
	if PAUSE_WHEN_INDEX and _G.AutoIndexFarm then return "Auto Index is running" end
	if PAUSE_WHEN_EGGS then
		local tools = _G.EggTools
		if tools and tools.AutoOpen and tools.AutoOpen.Enabled then return "Auto Open Eggs is running" end
	end
	if PAUSE_WHEN_HIDDEN and inSafeBox() then return "you are hidden by Safe Teleport" end
	if Library.Variables.Teleporting then return "teleporting" end
	return nil
end

--------------------------------------------------------------------------------
-- API
--------------------------------------------------------------------------------
local api = {}

function api.IsBusy() return S.busy end
function api.GetStatus() return S.status end

-- кнопка в GUI: в мир машины и к ней (без возврата). true | false, причина
function api.goToMachine()
	if S.busy then return false, "busy" end
	if Library.Shared.IsTradingPlaza then return false, "teleports are disabled in the Trading Plaza" end
	S.busy = true
	local ok, a, b = pcall(function()
		setStatus("Dark Matter: going to the machine...")
		waitCanAct(20)
		return goToMachine()
	end)
	S.busy = false
	if not ok then
		setStatus("Dark Matter: error")
		return false, tostring(a)
	end
	setStatus(a and "Dark Matter: at the machine" or "Dark Matter: could not reach the machine")
	return a, b
end

-- забрать готовых прямо сейчас (с запоминанием места и возвратом), независимо от тоггла
function api.collectNow()
	if S.busy then return false, "busy" end
	if #readySlots() == 0 then return false, "no pet is ready" end
	S.busy = true
	local ok, a, b = pcall(runTrip)
	S.busy = false
	if not ok then return false, tostring(a) end
	return a, b
end

function api.Destroy()
	S.alive = false
	if env[KEY] == api then env[KEY] = nil end
end

env[KEY] = api

task.spawn(function()
	while S.alive do
		task.wait(CHECK_INTERVAL)
		if not S.busy then
			pcall(function()
				local count = queueCount()
				if count == 0 then
					setStatus("Dark Matter machine is empty")
					return
				end
				local ready = #readySlots()
				if ready == 0 then
					setStatus("Next Dark Matter pet in " .. fmt(nextLeft() or 0))
					return
				end
				if not _G.AutoDarkMatter then
					setStatus(ready .. " Dark Matter pet(s) ready (Auto Dark Matter is off)")
					return
				end
				if os.clock() < S.failUntil then
					setStatus("Dark Matter: retry in " .. math.ceil(S.failUntil - os.clock()) .. "s")
					return
				end
				if Library.Shared.IsTradingPlaza then
					setStatus("Trading Plaza: teleports are disabled")
					return
				end
				local why = pausedReason()
				if why then
					setStatus(ready .. " ready, waiting: " .. why)
					return
				end

				S.busy = true
				local okT, a, b = pcall(runTrip)
				S.busy = false
				if not okT then
					warn("[AutoDarkMatter] error: " .. tostring(a))
					setStatus("Dark Matter: error")
					S.failUntil = os.clock() + FAIL_COOLDOWN
				elseif not a then
					warn("[AutoDarkMatter] trip failed: " .. tostring(b))
					setStatus("Dark Matter: failed: " .. tostring(b))
					S.failUntil = os.clock() + FAIL_COOLDOWN
				end
			end)
		end
	end
end)
