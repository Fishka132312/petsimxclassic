-- PerHourCounter
-- Под каждой валютой в PlayerGui.Main.Right показывает уменьшенную копию со скоростью фарма в час (/h).
-- Скорость считается по последним 5 минутам и пересчитывается на час (получено минус потрачено).
-- Первые MIN_ELAPSED секунд после запуска показывается "...", пока не наберётся достаточно данных.
--
-- Подсчёт идёт ВСЕГДА, с момента запуска скрипта. Переменная только показывает/прячет GUI:
--   _G.StatsFarm = true   -> копии с изменением за последние 5 минут на экране
--   _G.StatsFarm = false  -> копий нет, но подсчёт продолжается
-- Включишь снова: цифры сразу актуальные, счёт не сбрасывается.
--
-- Повторный запуск: env.__FarmStats.Destroy() гасит прошлую копию (RUN_ID отсекает наложение запусков).
-- Новая копия считает с нуля, потому что это новый запуск.
-- Закрытие GUI: env.PetsSignal вызывает Destroy (подсчёт останавливается, копии удаляются).
-- Если _G.StatsFarm не задана, при запуске она ставится в true.

local FLAG = "StatsFarm"

local env = (getgenv and getgenv()) or _G
local UMB_KEY = "__FarmStats"
if env[UMB_KEY] and env[UMB_KEY].Destroy then
	pcall(env[UMB_KEY].Destroy)
	env[UMB_KEY] = nil
end
local RUN_ID = (env.__FarmStatsRun or 0) + 1
env.__FarmStatsRun = RUN_ID
if _G[FLAG] == nil then
	_G[FLAG] = true -- запустил скрипт = хочешь видеть статы. Хочешь, чтобы GUI стартовал скрытым — false
end

local function enabled()
	return _G[FLAG] and true or false
end

local Players = game:GetService("Players")

---------------- НАСТРОЙКИ ----------------
local WINDOW      = 300      -- за сколько последних секунд показывать изменение (5 мин)
local SCALE_W     = 0.8      -- ширина копии относительно оригинала
local SCALE_H     = 0.75     -- высота копии относительно оригинала
local SUFFIX      = "/h"     -- приписка после числа
local MIN_ELAPSED = 10       -- сколько секунд копить данные, прежде чем показывать скорость
local IGNORE      = { Rank = true } -- какие фреймы пропускать
-------------------------------------------

local alive = true
local shown = false      -- показан ли сейчас GUI
local conns = {}         -- общие подключения
local tracked = {}       -- [frame] = st (подсчёт + копия)
local right

local function disconnectAll(list)
	for _, c in ipairs(list) do pcall(function() c:Disconnect() end) end
	table.clear(list)
end

local function destroyClone(st)
	disconnectAll(st.cloneConns)
	if st.clone then pcall(function() st.clone:Destroy() end) end
	st.clone, st.cAmount = nil, nil
end

-- убрать все копии, в том числе оставшиеся от старой версии скрипта
local function removeAllClones()
	for _, st in pairs(tracked) do destroyClone(st) end
	if right then
		for _, ch in ipairs(right:GetChildren()) do
			if ch:GetAttribute("PerHourClone") then pcall(function() ch:Destroy() end) end
		end
	end
end

-- выгрузка (регистрируем сразу, чтобы повторный запуск и сигнал GUI могли остановить копию, которая ещё ждёт загрузку GUI)
local instance = {}
local destroyed, sigConn = false, nil

function instance.Destroy()
	if destroyed then return end
	destroyed = true
	if sigConn then pcall(function() sigConn:Disconnect() end) end
	if env[UMB_KEY] == instance then env[UMB_KEY] = nil end
	alive = false
	shown = false
	disconnectAll(conns)
	for _, st in pairs(tracked) do
		disconnectAll(st.conns)
		destroyClone(st)
	end
	table.clear(tracked)
	removeAllClones()
end

env[UMB_KEY] = instance
local sig = env.PetsSignal
if sig and sig.OnClose then
	sigConn = sig.OnClose(function() instance.Destroy() end)
end

local player = Players.LocalPlayer
right = player:WaitForChild("PlayerGui"):WaitForChild("Main"):WaitForChild("Right")
if not alive or env.__FarmStatsRun ~= RUN_ID then return end

local MULT = { K = 1e3, M = 1e6, B = 1e9, T = 1e12, QA = 1e15, QI = 1e18, SX = 1e21, SP = 1e24, OC = 1e27, NO = 1e30, DC = 1e33 }
local SHORT = { "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc" }

local function parse(text)
	text = tostring(text):gsub("<[^>]->", ""):gsub("[,%s]", "")
	local num, suf = text:match("^([%d%.]+)(%a*)")
	num = tonumber(num)
	if not num then return nil end
	if suf ~= "" then
		local m = MULT[suf:upper()]
		if m then num *= m end
	end
	return num
end

local function short(n)
	if n < 999.5 then return tostring(math.floor(n + 0.5)) end
	local i = 1
	while n >= 1000 and i < #SHORT do n /= 1000; i += 1 end
	local s = n >= 100 and string.format("%.0f", n) or n >= 10 and string.format("%.1f", n) or string.format("%.2f", n)
	if s:find("%.") then
		s = s:gsub("%.?0+$", "") -- нули убираем только после точки ("1.50" -> "1.5", "150" остаётся "150")
	end
	return s .. SHORT[i]
end

-- ================== ПОДСЧЁТ (работает всегда) ==================
local function updateText(st)
	if not st.start then return end -- значение ещё ни разу не прочиталось
	local now = os.clock()
	local cutoff = now - WINDOW
	-- samples[1] = значение, которое было в начале окна
	while #st.samples >= 2 and st.samples[2].t <= cutoff do
		table.remove(st.samples, 1)
	end
	if not st.cAmount then return end
	-- сколько секунд реально набрано (максимум WINDOW)
	local elapsed = math.min(WINDOW, now - st.start)
	if elapsed < MIN_ELAPSED then
		st.cAmount.Text = "..."
		return
	end
	-- изменение за окно, пересчитанное на час
	local diff = (st.last - st.samples[1].v) / elapsed * 3600
	local abs = math.abs(diff)
	local sign = ""
	if abs >= 0.5 then sign = diff > 0 and "+" or "-" end
	st.cAmount.Text = sign .. short(abs) .. SUFFIX
end

-- ================== GUI (зависит от переменной) ==================
local function makeClone(st)
	if st.clone or not alive then return end
	local frame = st.frame
	if not frame.Parent then return end

	-- 1:1 копия
	local clone = frame:Clone()
	for _, d in ipairs(clone:GetDescendants()) do
		if d:IsA("LuaSourceContainer") then d:Destroy() end
	end
	clone.Name = frame.Name .. " PerHour"
	clone:SetAttribute("PerHourClone", true)
	clone.Size = UDim2.new(
		frame.Size.X.Scale * SCALE_W, frame.Size.X.Offset * SCALE_W,
		frame.Size.Y.Scale * SCALE_H, frame.Size.Y.Offset * SCALE_H
	)
	clone.LayoutOrder = frame.LayoutOrder + 1
	clone.Visible = frame.Visible

	-- в копии оставляем только наш текст, все остальные надписи удаляем
	local cAmount = clone:FindFirstChild("Amount")
	if not cAmount then
		clone:Destroy()
		return
	end
	for _, d in ipairs(clone:GetDescendants()) do
		if d:IsA("TextLabel") or d:IsA("TextButton") or d:IsA("TextBox") then
			if d ~= cAmount then d:Destroy() end
		end
	end
	cAmount.Visible = true
	cAmount.Text = "0"
	clone.Parent = right

	st.clone, st.cAmount = clone, cAmount
	table.insert(st.cloneConns, frame:GetPropertyChangedSignal("LayoutOrder"):Connect(function()
		clone.LayoutOrder = frame.LayoutOrder + 1
	end))
	table.insert(st.cloneConns, frame:GetPropertyChangedSignal("Visible"):Connect(function()
		clone.Visible = frame.Visible
	end))

	updateText(st) -- сразу показать актуальное значение
end

local function setup(frame)
	if tracked[frame] or IGNORE[frame.Name] or frame:GetAttribute("PerHourClone") then return end
	if not frame:IsA("GuiObject") then return end
	local amount = frame:FindFirstChild("Amount")
	if not (amount and amount:IsA("TextLabel")) then return end

	-- источник числа: видимая надпись с числом в оригинале (или Amount)
	local icon = frame:FindFirstChild("Icon")
	local function readValue()
		for _, d in ipairs(frame:GetDescendants()) do
			if d:IsA("TextLabel") and d.Visible and d ~= amount
				and not (icon and d:IsDescendantOf(icon)) then
				local v = parse(d.Text)
				if v then return v end
			end
		end
		return parse(amount.Text)
	end

	local st = {
		frame = frame, last = nil, samples = {}, start = nil,
		conns = {}, cloneConns = {},
	}
	tracked[frame] = st

	st.poll = function()
		local v = readValue()
		if not v or v == st.last then return end
		local now = os.clock()
		st.start = st.start or now
		st.last = v
		table.insert(st.samples, { t = now, v = v })
		updateText(st) -- сразу показать изменение
	end
	st.poll() -- запоминаем стартовое значение

	table.insert(st.conns, frame.AncestryChanged:Connect(function(_, parent)
		if parent then return end
		disconnectAll(st.conns)
		destroyClone(st)
		tracked[frame] = nil
	end))

	if shown then makeClone(st) end
end

for _, child in ipairs(right:GetChildren()) do setup(child) end
table.insert(conns, right.ChildAdded:Connect(function(child)
	task.wait(0.1) -- даём игре создать надписи внутри
	if alive then setup(child) end
end))

-- цикл подсчёта: идёт всегда
task.spawn(function()
	local acc = 0
	while alive do
		acc += task.wait(0.2)
		if not alive then break end
		for _, st in pairs(tracked) do st.poll() end
		if acc >= 1 then
			acc = 0
			for _, st in pairs(tracked) do updateText(st) end
		end
	end
end)

-- ================== ПЕРЕКЛЮЧАТЕЛЬ GUI ==================
removeAllClones() -- копии от старой версии скрипта, если остались

task.spawn(function()
	while alive do
		local want = enabled()
		if want and not shown then
			shown = true
			for _, st in pairs(tracked) do makeClone(st) end
		elseif not want and shown then
			shown = false
			removeAllClones()
		end
		task.wait(0.2)
	end
end)
