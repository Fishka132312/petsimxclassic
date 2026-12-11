-- MachineTP: телепорт к машинам Enchant / Fuse (с поиском нужного мира). API в env.__MachineTP:
--   tp.go("enchant" | "fuse") -> true | false, причина (в нужный мир, потом встаёт РЯДОМ с машиной); tp.near(kind) -> bool; tp.busy(); tp.Destroy()
-- Где стоит машина, заранее неизвестно: сначала текущий мир, затем по очереди остальные (в первую доступную область каждого). Найденный мир запоминается.
-- Повторный запуск гасит прошлую копию (RUN_ID). Закрытие GUI: env.PetsSignal вызывает Destroy (прерывает идущий телепорт).
local env = (getgenv and getgenv()) or _G
if env.__MachineTP and env.__MachineTP.Destroy then
	pcall(env.__MachineTP.Destroy)
end
local RUN_ID = (env.__MachineTPRun or 0) + 1
env.__MachineTPRun = RUN_ID
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Library = require(RS:WaitForChild("Framework"):WaitForChild("Library"))
while not Library.Loaded do RunService.Heartbeat:Wait() end
if env.__MachineTPRun ~= RUN_ID then return end

-- MACHINE_AREA: с какой области начинать (нет такой - первая область первого мира); NEAR_DISTANCE: ближе - считаем, что рядом;
-- TELEPORT_RETRIES: кругов попыток (в каждом 3 способа); WAIT_MAP_SEC: сколько ждать модель машины после телепорта в мир
local MACHINE_AREA      = "Town"
local NEAR_DISTANCE     = 60
local TELEPORT_RETRIES  = 5
local WAIT_MAP_SEC      = 12
local WORDS = { enchant = { "enchant" }, fuse = { "fuse" } }

local state = { active = true }
local function isBusy() return state.active end

local Players = game:GetService("Players")
local player = Players.LocalPlayer
local Dir = Library.Directory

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

-- способы телепорта по порядку; успех = мир реально сменился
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

local FAR_DISTANCE = 60
-- точка рядом с машиной на земле: пробует 8 направлений лучом вниз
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

-- kind -> имя мира, где нашли машину (живёт между перезапусками)
local cache = env.__MachineTPCache or {}
env.__MachineTPCache = cache
local busy = false

local function matches(kind, name)
	name = name:lower()
	for _, w in ipairs(WORDS[kind]) do
		if name:find(w, 1, true) then return true end
	end
	return false
end

-- модель машины в карте ТЕКУЩЕГО мира: сначала Interactive, потом любая модель со словом machine
local function findInMap(kind)
	local okMap, map = pcall(Library.WorldCmds.GetMap)
	if not (okMap and typeof(map) == "Instance") then return nil end
	local inter = map:FindFirstChild("Interactive")
	if inter then
		for _, c in ipairs(inter:GetChildren()) do
			if (c:IsA("Model") or c:IsA("BasePart")) and matches(kind, c.Name) then return c end
		end
	end
	for _, d in ipairs(map:GetDescendants()) do
		if (d:IsA("Model") or d:IsA("BasePart")) and d.Name:lower():find("machine", 1, true) and matches(kind, d.Name) then
			return d
		end
	end
	return nil
end

local function rootPart()
	return player.Character and player.Character:FindFirstChild("HumanoidRootPart")
end

local function near(kind)
	local inst = findInMap(kind)
	local root = rootPart()
	if not (inst and root) then return false end
	return (root.Position - machinePos(inst)).Magnitude <= NEAR_DISTANCE
end

local function firstAreaOfWorld(w)
	local pick, bestMult
	for an, a in pairs(Dir.Areas) do
		if a.world == w and not a.hidden and areaUsable(an) then
			local m = a.mult or math.huge
			if not bestMult or m < bestMult then pick, bestMult = an, m end
		end
	end
	return pick
end

-- порядок поиска миров: запомненный, мир MACHINE_AREA, остальные по worldOrder
local function worldOrderList(kind)
	local list, seen = {}, {}
	local function add(w) if w and not seen[w] then seen[w] = true; list[#list + 1] = w end end
	add(cache[kind])
	local ma = machineArea()
	add(ma and Dir.Areas[ma] and Dir.Areas[ma].world)
	local rest = {}
	for wn, w in pairs(Dir.Worlds) do rest[#rest + 1] = { n = wn, o = w.worldOrder or math.huge } end
	table.sort(rest, function(x, y) if x.o ~= y.o then return x.o < y.o end return tostring(x.n) < tostring(y.n) end)
	for _, r in ipairs(rest) do add(r.n) end
	return list
end

local function waitForMachine(kind, sec)
	local t0, last = os.clock(), 0
	local inst = findInMap(kind)
	while not inst and os.clock() - t0 < sec do
		if os.clock() - last > 3 then
			last = os.clock()
			local root = rootPart()
			if root then pcall(function() player:RequestStreamAroundAsync(root.Position) end) end
		end
		task.wait(0.5)
		inst = findInMap(kind)
	end
	return inst
end

local function standNext(inst)
	local char = player.Character or player.CharacterAdded:Wait()
	local root = char:WaitForChild("HumanoidRootPart")
	pcall(function() player:RequestStreamAroundAsync(machinePos(inst)) end)
	local stand, look = standPoint(inst, root.Position)
	char:PivotTo(CFrame.lookAt(stand, Vector3.new(look.X, stand.Y, look.Z)))
	task.wait(0.5)
end

-- 1) машина в текущем мире; 2) обход миров: телепорт в первую область, ожидание модели; найденный мир пишется в cache
local function goInner(kind)
	if Library.Shared.IsTradingPlaza then return false, "Trading Plaza: телепорты отключены" end

	local inst = findInMap(kind)
	if inst then
		cache[kind] = curWorld()
		standNext(inst)
		return true
	end

	local tried = {}
	for _, w in ipairs(worldOrderList(kind)) do
		if not state.active then return false, "остановлено" end
		if w ~= curWorld() then
			local area = firstAreaOfWorld(w)
			if area then
				local ok, err = safeTeleport(area)
				tried[#tried + 1] = tostring(w) .. (ok and "" or (" (" .. tostring(err) .. ")"))
				if ok then
					inst = waitForMachine(kind, WAIT_MAP_SEC)
					if inst then
						cache[kind] = w
						standNext(inst)
						return true
					end
				end
			end
		else
			inst = waitForMachine(kind, 3)
			if inst then cache[kind] = w; standNext(inst); return true end
		end
	end
	return false, "машина не найдена. Проверены миры: " .. (#tried > 0 and table.concat(tried, ", ") or "нет доступных")
end

local api = {}

function api.near(kind) return WORDS[kind] ~= nil and near(kind) end

function api.go(kind)
	if not state.active then return false, "остановлено" end
	if not WORDS[kind] then return false, "неизвестная машина: " .. tostring(kind) end
	if busy then return false, "уже телепортирует" end
	busy = true
	local ok, res, why = pcall(goInner, kind)
	busy = false
	if not ok then return false, tostring(res) end
	return res and true or false, why
end

function api.busy() return busy end

local sigConn
function api.Destroy()
	if not state.active then return end
	state.active = false
	if sigConn then pcall(function() sigConn:Disconnect() end) end
	if env.__MachineTP == api then env.__MachineTP = nil end
end

env.__MachineTP = api

local sig = env.PetsSignal
if sig and sig.OnClose then
	sigConn = sig.OnClose(function() api.Destroy() end)
end
