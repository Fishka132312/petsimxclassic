-- LocalScript: авто-открытие яиц, которые ты открывал вручную.
-- Управление через переменную:
--   _G.AutoOpenLastEgg = true   -- включить
--   _G.AutoOpenLastEgg = false  -- выключить
-- Сначала открой яйцо вручную один раз: скрипт запомнит вызов и будет его повторять.
-- Повторный запуск: env.__AutoEggLast.Destroy() гасит прошлую копию (RUN_ID отсекает наложение запусков).
-- Закрытие GUI: env.PetsSignal вызывает Destroy (поток, коннекты, переменная сбрасывается в false).
-- Хук __namecall ставится один раз за сессию и после Destroy становится пассивным.

local env = (getgenv and getgenv()) or _G
local KEY = "__AutoEggLast"            -- новое состояние (старый __AutoEggOpener не трогаем)
local HOOK_KEY = "__AutoEggLastHook"   -- новый хук

local DELAY = 0.4          -- пауза между открытиями (сек), не ставь слишком низко
local MAX_FAILS = 3        -- ошибок вызова подряд -> переменная сбрасывается в false
local MAX_REFUSALS = 10   -- отказов сервера подряд (нет денег и т.д.) -> сброс в false
local STOP_KEY = Enum.KeyCode.X  -- клавиша экстренной остановки
local STOP_ON_MOVE = false -- true = выключать при движении персонажа

-- выключаем предыдущие копии (и этого скрипта, и старой версии)
for _, k in ipairs({ KEY, "__AutoEggOpener" }) do
	local prev = env[k]
	if prev then
		if prev.Destroy then
			pcall(prev.Destroy)
		else
			prev.active = false
			prev.running = false
			if prev.thread then pcall(task.cancel, prev.thread) end
			for _, c in ipairs(prev.connections or {}) do pcall(function() c:Disconnect() end) end
		end
	end
end
local RUN_ID = (env.__AutoEggLastRun or 0) + 1
env.__AutoEggLastRun = RUN_ID

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local player = Players.LocalPlayer

-- Последнее открытое яйцо сохраняется в файл, чтобы после перезахода
-- не нужно было открывать яйцо вручную (галочка в GUI работает сразу).
local SAVE_FILE = "AutoEggLast.json"
local canFile = type(writefile) == "function" and type(readfile) == "function" and type(isfile) == "function"

local function remotePath(inst)
	local path, cur = {}, inst
	while cur and cur ~= game do
		table.insert(path, 1, cur.Name)
		cur = cur.Parent
	end
	if cur ~= game then return nil end
	return path
end

local function resolvePath(path)
	local cur = game
	for _, name in ipairs(path) do
		cur = cur and cur:FindFirstChild(name)
		if not cur then return nil end
	end
	return cur
end

local lastSaved
local function saveLast(ev, method, args)
	if not canFile then return end
	local list = {}
	for i = 1, args.n do
		local v = args[i]
		local t = type(v)
		if not (t == "string" or t == "number" or t == "boolean") then return end -- таблицы и Instance не сохраняем
		list[i] = v
	end
	local path = remotePath(ev)
	if not path then return end
	local ok, json = pcall(HttpService.JSONEncode, HttpService, { path = path, method = method, args = list, n = args.n })
	if ok and json ~= lastSaved then
		lastSaved = json
		pcall(writefile, SAVE_FILE, json)
	end
end

local function loadLast()
	if not canFile then return nil end
	local okE, exists = pcall(isfile, SAVE_FILE)
	if not (okE and exists) then return nil end
	local okR, raw = pcall(readfile, SAVE_FILE)
	if not okR then return nil end
	local okD, data = pcall(HttpService.JSONDecode, HttpService, raw)
	if not (okD and type(data) == "table" and type(data.path) == "table" and type(data.args) == "table") then return nil end
	return data
end

local Library = require(ReplicatedStorage:WaitForChild("Framework"):WaitForChild("Library"))
while not Library.Loaded do
	RunService.Heartbeat:Wait()
end
if env.__AutoEggLastRun ~= RUN_ID then return end

local state = {
	active = true,
	connections = {},
	thread = nil,
	eggs = Library.Directory.Eggs or {},
	event = nil,
	method = nil,
	args = nil,
}
env[KEY] = state

if _G.AutoOpenLastEgg == nil then
	_G.AutoOpenLastEgg = false
end

local saved = loadLast()
local function tryRestore()
	if state.args or not saved then return end
	local ev = resolvePath(saved.path)
	if ev and (saved.method == "InvokeServer" or saved.method == "FireServer") then
		state.event = ev
		state.method = saved.method
		state.args = table.pack(table.unpack(saved.args, 1, saved.n or #saved.args))
	end
end
tryRestore()

local function isMoving()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	return hum ~= nil and hum.MoveDirection.Magnitude > 0.1
end

local function turnOff()
	_G.AutoOpenLastEgg = false
end

-- Главный цикл: работает всегда, но покупает только когда переменная = true
state.thread = task.spawn(function()
	local fails, refusals = 0, 0

	while state.active do
		local on = _G.AutoOpenLastEgg and true or false

		if not on then
			fails, refusals = 0, 0
			task.wait(0.1)
		else
			local ev, method, args = state.event, state.method, state.args

			if not (ev and method and args) then
				tryRestore()
				task.wait(0.25)
			elseif STOP_ON_MOVE and isMoving() then
				turnOff()
			else
				local res = table.pack(pcall(function()
					return ev[method](ev, table.unpack(args, 1, args.n))
				end))

				local stop
				if not res[1] then
					fails += 1
					refusals = 0
					if fails >= MAX_FAILS then stop = true end
				elseif method == "InvokeServer" and res[2] == false then
					fails = 0
					refusals += 1
					if refusals >= MAX_REFUSALS then stop = true end
				else
					fails, refusals = 0, 0
				end

				if stop then
					turnOff()
					fails, refusals = 0, 0
				else
					task.wait(DELAY)
				end
			end
		end
	end
end)

-- Хук ставится один раз за сессию и только запоминает вызов.
-- Ничего не запускает сам: включает/выключает только переменная.
if not env[HOOK_KEY] then
	env[HOOK_KEY] = true

	local oldNamecall
	oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
		local method = getnamecallmethod()

		if method == "InvokeServer" or method == "FireServer" then
			local s = env[KEY]
			if s and s.active and not checkcaller() then
				local first = ...
				if typeof(first) == "string" and s.eggs[first] then
					s.event = self
					s.method = method
					s.args = table.pack(...)
					task.defer(saveLast, self, method, s.args)
				end
			end
		end

		return oldNamecall(self, ...)
	end))
end

table.insert(state.connections, UserInputService.InputBegan:Connect(function(input, processed)
	if not processed and input.KeyCode == STOP_KEY then
		turnOff()
	end
end))

local destroyed = false
function state.Destroy()
	if destroyed then return end
	destroyed = true
	state.active = false
	state.running = false
	if state.thread then pcall(task.cancel, state.thread) end
	for _, c in ipairs(state.connections) do pcall(function() c:Disconnect() end) end
	table.clear(state.connections)
	if env.__AutoEggLastRun == RUN_ID then _G.AutoOpenLastEgg = false end
	if env[KEY] == state then env[KEY] = nil end
end

local sig = env.PetsSignal
if sig and sig.OnClose then
	table.insert(state.connections, sig.OnClose(state.Destroy))
end
