-- LocalScript: IndexFarm v2 (fix удаления)eeeeeeeee
-- Индекс: обычный пет -> golden (Golden Machine) -> rainbow (Rainbow Machine)
-- Пока открывает яйца, следит за инвентарём и крафтит сам.
--
-- Remote-ы игры меняются при каждом входе, поэтому они ловятся хуком, а не хардкодятся:
--   * яйца: откроешь одно яйцо руками (нужно только если прямой вызов не сработал)
--   * Golden Machine: сделай ОДИН крафт вручную (ОК + подтверждение)
--   * Rainbow Machine: сделай ОДИН крафт вручную
--   * УДАЛЕНИЕ: удали вручную ОДНОГО ненужного пета (корзина -> выбрать пета -> Delete -> подтвердить)
-- Скрипт сам скажет в логе, когда ему нужен какой-то Remote. Фарм при этом НЕ останавливается (кроме яиц/крафта).
--
-- DARK MATTER (необязательно, выключено изначально; включается в GUI: Auto Index -> Targets -> Craft Dark Matter pets):
--   скрипт набирает N одинаковых RAINBOW петов (обычные -> golden -> rainbow), телепортируется в мир Tech к Dark Matter машине,
--   кладёт петов (чем больше N, тем быстрее: 1 пет ~ неделя, максимум ~ 30 минут), возвращается фармить дальше, а когда
--   таймер вышел - снова идёт в Tech и забирает готовых петов. Они попадают в индекс и (если включено) удаляются.
--
-- УПРАВЛЕНИЕ ПЕРЕМЕННОЙ (выключена изначально):
--   _G.AutoIndexFarm = true   -- включить фарм индекса
--   _G.AutoIndexFarm = false  -- выключить (останавливается и ждёт; можно включить снова)
-- Повторный запуск скрипта полностью отключает прошлую копию (пойманные Remote сохраняются).
--
-- НАСТРОЙКИ можно менять из GUI (petsimx.lua -> Auto -> Index Targets / Index Advanced): они пишутся в _G.IndexCfg
-- и применяются на лету. Блок НАСТРОЙКИ ниже - значения по умолчанию.

local env = (getgenv and getgenv()) or _G
local KEY, HOOK_KEY, HANDLER_KEY = "__IndexFarm2", "__IndexFarm2Hook_v4", "__IndexFarm2Handler"

-- ===== НАСТРОЙКИ =====
local VARIANTS           = { 1, 2, 3 }  -- порядок: 1 = обычные, 2 = golden, 3 = rainbow (можно { 1 } или { 3 })
local OPEN_MODE          = 0     -- 0 = авто (максимум, что доступно: 8 > 3 > 1), либо 1 / 3 / 8 вручную
local DELAY              = 0.4   -- пауза между открытиями (сек)
local WAIT_EGG_ANIMATION = false -- false = БЫСТРО: не ждать конца анимации яйца перед следующей покупкой (как в авто-опенере). true = ждать анимацию (медленно)
local FLUSH_INTERVAL    = 2     -- как часто (сек) проверять инвентарь на удаление; раньше проверялось каждый цикл
local MAX_EXPECTED_OPENS = 3000  -- цели, на которые в среднем нужно больше открытий, пропускаются
local MIN_CHANCE         = 0     -- минимальный суммарный шанс яйца на пета в % (0 = любой)
local GOLDEN_PETS        = 6     -- обычных петов на один golden-крафт (минимум 5)
local RAINBOW_PETS       = 6     -- golden петов на один rainbow-крафт (минимум 5)
local CRAFT_DELAY        = 0.3   -- пауза после крафта
local COOLDOWN           = 300   -- на сколько секунд откладывать цель после неудачи
local USE_GOLDEN_EGGS    = true  -- golden-яйца дают golden пета сразу (без крафта), если так выгоднее
local SKIP_RARITIES      = {}    -- например { "Secret" } - этих для крафта не трогать
local CONTINUE_AFTER     = true  -- после получения брать следующую цель
local MIXED_VARIANTS    = true  -- true = искать недостающих сразу по ВСЕМ вариантам из VARIANTS (обычные, Golden, Rainbow) и брать самую выгодную цель; false = по очереди: сначала все обычные, потом golden...
local TRAVEL_COST_AREA  = 30    -- штраф к цели за смену области в том же мире (в "эквиваленте открытых яиц"), чтобы скрипт не прыгал без нужды
local TRAVEL_COST_WORLD = 300   -- штраф за смену МИРА (самая тяжёлая и глючная телепортация)
local TELEPORT_RETRIES = 10    -- кругов попыток телепорта (в каждом пробуются 3 способа); паузы между кругами короткие
local BOOTSTRAP		 = true  -- при старте: если не пойманы Remote (яйца/удаление/Golden/Rainbow) - сам телепортирует куда надо и пишет в консоль, что сделать вручную
local GUIDED_SETUP	= true  -- пошаговая подготовка: скрипт ведёт тебя по шагам (яйцо -> пет на удаление -> golden-яйцо -> удаление -> Golden -> Rainbow) и подсказывает, что нажать. false = старая подготовка
local BOOTSTRAP_WAIT	= 180   -- сколько секунд ждать твоё ручное действие на каждом шаге подготовки
local MACHINE_AREA	= "Town" -- область с машинами Golden/Rainbow (если такой области нет - авто: первая область первого мира)
local MACHINE_FAIL_COOLDOWN = 45 -- сколько секунд не пытаться снова дойти до машины после неудачи (фарм яиц при этом идёт дальше)
local MACHINE_OFFSET	= 8	 -- на каком расстоянии от машины встаём (студы)

-- Dark Matter (вся логика лежит в таблице DM, чтобы не раздувать число локальных переменных файла)
local DM = {
	ENABLED = false, -- крафтить Dark Matter петов для индекса (GUI: Auto Index -> Targets)
	PETS    = 6,     -- rainbow петов в Dark Matter машину за раз
	AREA    = nil,   -- область с Dark Matter машиной; nil = авто (мир Tech). Если авто не нашло - впиши имя области, например "Tech Spawn"
	DELETE  = true,  -- удалять Dark Matter петов, которых скрипт забрал из машины, как только они засчитаны в индекс (ТВОИ петы, лежавшие в машине до запуска, не удаляются никогда)
	USE_OWN = true,  -- true = для всех крафтов (Golden, Rainbow, Dark Matter) берём и петов из инвентаря; false = только выбитых/скрафченных в этот запуск
	FIRST   = true,  -- Dark Matter цели идут В ПЕРВУЮ ОЧЕРЕДЬ, самые лёгкие (дешёвые) первыми: машина варит в фоне, пока фармятся остальные цели (GUI: Auto Index -> Targets)
	FAIL_COOLDOWN = 60, -- сек. не пытаться снова после неудачи
	cache = {},
	claims = {}, -- ожидающие записи: какие новые Dark Matter петы после Redeem считать "нашими" (см. DM.collect / DM.harvest)
}

-- автопоиск Remote (без телепорта к яйцу и без ручных действий)
local AUTO_REMOTES      = true  -- true = Remote яиц/удаления/Golden/Rainbow/монет ищутся сами при старте (через Network). Хук остаётся запасным вариантом
local QUIET             = true  -- true = никаких уведомлений/подсказок "сделай вручную" и никакой пошаговой подготовки с телепортами (если какой-то Remote не нашёлся - только запись в консоль). false = как раньше

-- удаление ненужных петов (ТОЛЬКО тех, что выпали из яиц за этот запуск скрипта)
local DELETE_JUNK        = true  -- включить авто-удаление
local DRY_RUN            = false -- true = только писать в лог, что удалил бы
local DELETE_BATCH       = 10    -- удалять пачкой, когда набралось столько ненужных
local DELETE_MAX         = 50    -- максимум петов за один проход удаления (защита)
local MIN_PETS_LEFT      = 20    -- если после удаления в инвентаре останется меньше - НЕ удаляем (защита)
local KEEP_RARITIES      = { "Mythical", "Mythic", "Secret", "Event", "Exclusive" } -- эти редкости не удаляем никогда (Mythic/Mythical защищены всегда, даже если пет просто выбит или скрафчен)
local KEEP_SHINY         = true  -- shiny петов не удаляем
local KEEP_EXTRA_COPIES  = 4     -- запас копий сверх нужного для крафта
local STOP_KEY           = Enum.KeyCode.X
local SKIP_KEY           = Enum.KeyCode.C  -- бросить текущую цель и перейти на СЛУЧАЙНУЮ другую нужную
local STOP_ON_MOVE       = true  -- true = если сам пошёл персонажем, фарм выключается (как раньше); false = не реагировать на движение

-- фарм валюты: если на яйцо не хватает - идём в лучшую область нужного мира, бьём монеты петами и копим
local CURRENCY_FARM = {
	ENABLED      = true,
	ANY_WORLD    = { ["Halloween Candy"] = true }, -- валюты, которые падают В ЛЮБОМ мире: для них берём лучшую область всей игры
	MIN_OPENS    = 20,    -- копить минимум на столько открытий яйца (чтобы не бегать туда-сюда)
	MAX_OPENS    = 400,   -- потолок запаса: на сколько открытий копить максимум
	BUFFER       = 1.5,   -- запас к ожидаемому числу открытий
	MAX_TIME     = 1200,  -- сек: после этого возвращаемся к яйцам, если хватает хотя бы на 1 открытие
	GIVE_UP_TIME = 3600,  -- сек: если за это время не набралось даже на 1 яйцо - цель откладывается
	STAGNATION   = 60,    -- сек без роста валюты -> область считается плохой, пробуем следующую
	AREA_BAD_COOLDOWN = 900, -- сек не возвращаться в «плохую» область
	COINS_WAIT   = 10,    -- сек ждать монеты после телепорта
	LEARN_WAIT   = 180,   -- сек ждать, пока ты кликнешь по монете (для поимки Remote-ов)
	-- параметры боя с монетами (из Farm.lua)
	-- какую монету бить: после замера урона петов берём самую «толстую», которую петы ломают за MAX_BREAK_TIME сек
	CENTER_TP      = true,  -- при нехватке валюты вставать не у точки телепорта, а в ЦЕНТР области (по монетам)
	CENTER_SETTLE  = 6,     -- сек ждать, пока подгрузятся монеты области, прежде чем считать центр
	BEST_COIN      = true,
	TP_TO_COIN     = true,  -- телепортировать игрока к выбранной монете (false = стоять на месте)
	MAX_BREAK_TIME = 40,    -- сек: дольше этого монету «лучшей» не считаем
	MAX_COIN_TIME  = 120,   -- сек на одну монету, потом бросаем её
	TOUGH_COOLDOWN = 600,   -- сек не трогать слишком крепкую монету
	TP_OFFSET = 6, TP_TOLERANCE = 6, TP_MIN_INTERVAL = 1.5, TP_SETTLE = 0.4, -- отступ от монеты (+ её радиус), пауза между телепортами, пауза перед назначением петов
	NEAR_RADIUS = 9999, PETS_PER_COIN = 2, ASSIGN_INTERVAL = 1.0, HIT_INTERVAL = 0.5, SEND_DELAY = 0.05,
	TRAVEL_GRACE = 20, STUCK_TIMEOUT = 10, MAX_ASSIGN_TIME = 30, REJECT_COOLDOWN = 25, MAX_HITS = 60,
}
-- ======================

-- ===== НАСТРОЙКИ ИЗ GUI =====
-- petsimx.lua пишет выбор в _G.IndexCfg, X.sync() копирует его в переменные выше (на лету, без перезапуска).
-- Если GUI ничего не менял - работают значения из блока НАСТРОЙКИ.
local X = {
	Priority  = "easy",   -- какую цель брать первой: "easy" (самые лёгкие) | "rare" (самые редкие) | "cheap" (яйца подешевле) | "random"
	EggMode   = "chance", -- какое яйцо выбирать для пета: "chance" (максимальный шанс) | "cheap" (самое дешёвое) | "value" (дешевле всего в сумме)
	MaxChance = 100,      -- не брать яйца, где шанс этого пета больше N % (100 = любые; ниже = только редкие дропы)
	MaxPricePct = 100,    -- не покупать яйца дороже N % от твоей валюты этого мира (100 = любые, на которые хватает)
	allowed   = nil,      -- nil = любые редкости; иначе { [редкость] = true } - только эти петы становятся целями
	lastV     = nil,
	RELAX     = true,    -- если целей нет, пробуем цели ТЯЖЕЛЕЕ лимита Max eggs per pet (вместо ожидания Dark Matter)
	RELAX_OPENS = 1000000, -- потолок для такого запасного режима (среднее число яиц на пета)
	relax     = false,
}
_G.IndexCfg = _G.IndexCfg or {}

-- вызов с таймаутом: если сервер не ответил, не висим вечно. Возвращает то же, что table.pack(pcall(...))
function X.timed(sec, fn, ...)
	local args, res = table.pack(...), nil
	task.spawn(function()
		res = table.pack(pcall(fn, table.unpack(args, 1, args.n)))
	end)
	local t0 = os.clock()
	while not res and os.clock() - t0 < sec do task.wait(0.05) end
	if not res then
		warn("[IndexFarm] сервер не ответил за " .. sec .. " сек")
		return table.pack(false, "timeout")
	end
	return res
end

-- выключаем старую копию, но сохраняем пойманные Remote
local prev = env[KEY]
local prevWasRunning = prev and prev.running
if prev then
	prev.active, prev.running = false, false
	-- прошлая копия перестаёт работать: оба её потока (управляющий и основной) останавливаются
	if prev.thread then pcall(task.cancel, prev.thread) end
	if prev.mainThread then pcall(task.cancel, prev.mainThread) end
	for _, c in ipairs(prev.connections) do pcall(function() c:Disconnect() end) end
end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer

-- ===== SAFE TELEPORT: ПРЯТКА ПОД КАРТОЙ + НОУКЛИП =====
-- Включено по умолчанию (_G.SafeTeleport; тогл Safe Teleport в GUI его переключает).
-- Каждый телепорт скрипта (через SafeTP.dest) опускает игрока на SafeTP.DEPTH студов НИЖЕ цели,
-- чтобы другие игроки на сервере его не видели. Под землёй:
--   * включается ноуклип (CanCollide всех частей персонажа = false, каждый кадр, в Stepped + Heartbeat);
--   * вокруг точки строится невидимая закрытая коробка, а позиция каждый кадр зажимается внутри неё
--     (персонаж не проваливается дальше и не вылетает наружу).
-- Если игрока унесло чужим телепортом (респавн, смена мира) далеко от коробки - ноуклип снимается сам.
-- Не открываются яйца / сервер не принимает действия на глубине -> уменьши DEPTH (например 15)
-- или задай _G.SafeTeleportDepth = 15 перед запуском скрипта.
local SafeTP = {
	DEPTH = tonumber(_G.SafeTeleportDepth) or 30, SIZE = 16, HEIGHT = 12, THICK = 4, MAXBOXES = 8,
	ORDER = {}, PARTS = {}, INFO = setmetatable({}, { __mode = "k" }), N = 0,
	NAME = "SafeTPBox_Index", CURRENT = nil,
	SAVED = setmetatable({}, { __mode = "k" }),
}
if _G.SafeTeleport == nil then _G.SafeTeleport = true end
do
	for _, o in ipairs(workspace:GetChildren()) do
		if o.Name == SafeTP.NAME or o.Name == "SafeTPPlatform_Index" then pcall(function() o:Destroy() end) end
	end
end

function SafeTP.on()
	return _G.SafeTeleport == true
end

-- расстояние от центра HumanoidRootPart до самой нижней точки персонажа (ступни)
local function safeFootOffset()
	local lp = game:GetService("Players").LocalPlayer
	local char = lp and lp.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local off = 3
	if hum and root then
		off = hum.HipHeight + root.Size.Y / 2
		local ok, bbCF, bbSize = pcall(function() return char:GetBoundingBox() end)
		if ok and bbCF and bbSize then
			local bottom = bbCF.Position.Y - bbSize.Y / 2
			local viaBox = root.Position.Y - bottom
			if viaBox > off and viaBox < 12 then off = viaBox end
		end
	end
	return off
end

-- снимает ноуклип (возвращает CanCollide частям персонажа) и отпускает игрока из коробки
function SafeTP.release()
	SafeTP.CURRENT = nil
	for d, was in pairs(SafeTP.SAVED) do
		if d.Parent then pcall(function() d.CanCollide = was end) end
		SafeTP.SAVED[d] = nil
	end
end

-- удаляет все коробки (когда Safe Teleport выключили)
function SafeTP.clear()
	SafeTP.release()
	for k, f in pairs(SafeTP.PARTS) do
		SafeTP.PARTS[k] = nil
		pcall(function() f:Destroy() end)
	end
	table.clear(SafeTP.ORDER)
end

-- коробка вокруг pos (pos = где будет стоять центр HumanoidRootPart). Делает её текущей.
function SafeTP.box(pos)
	local foot = safeFootOffset()
	local S, H, T = SafeTP.SIZE, SafeTP.HEIGHT, SafeTP.THICK
	local floorTop = pos.Y - foot - 0.2

	for _, f in pairs(SafeTP.PARTS) do
		local i = SafeTP.INFO[f]
		if f.Parent and i
			and math.abs(pos.X - i.cx) <= S / 2 - 2 and math.abs(pos.Z - i.cz) <= S / 2 - 2
			and math.abs(floorTop - i.floorTop) <= 0.75 then
			SafeTP.CURRENT = f
			return f
		end
	end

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
		p.Parent = parent or workspace
		return p
	end
	local W = S + 2 * T
	local midY = floorTop + H / 2
	local floor = mk(SafeTP.NAME, Vector3.new(W, T, W), Vector3.new(cx, floorTop - T / 2, cz))
	mk("Ceiling", Vector3.new(W, T, W), Vector3.new(cx, floorTop + H + T / 2, cz), floor)
	mk("WallPX", Vector3.new(T, H, W), Vector3.new(cx + S / 2 + T / 2, midY, cz), floor)
	mk("WallNX", Vector3.new(T, H, W), Vector3.new(cx - S / 2 - T / 2, midY, cz), floor)
	mk("WallPZ", Vector3.new(W, H, T), Vector3.new(cx, midY, cz + S / 2 + T / 2), floor)
	mk("WallNZ", Vector3.new(W, H, T), Vector3.new(cx, midY, cz - S / 2 - T / 2), floor)

	SafeTP.N += 1
	SafeTP.PARTS[SafeTP.N] = floor
	SafeTP.INFO[floor] = { cx = cx, cz = cz, floorTop = floorTop, foot = foot }
	table.insert(SafeTP.ORDER, SafeTP.N)
	SafeTP.CURRENT = floor

	local i = 1
	while #SafeTP.ORDER > SafeTP.MAXBOXES and i <= #SafeTP.ORDER do
		local k = SafeTP.ORDER[i]
		local op = SafeTP.PARTS[k]
		if op ~= SafeTP.CURRENT then
			table.remove(SafeTP.ORDER, i)
			SafeTP.PARTS[k] = nil
			if op then pcall(function() op:Destroy() end) end
		else
			i += 1
		end
	end
	return floor
end

-- cf (настоящая цель) -> cf на DEPTH студов ниже; вокруг него строится коробка и включается ноуклип.
-- Если Safe Teleport выключен, возвращает cf как есть и убирает коробки.
function SafeTP.dest(cf)
	if not SafeTP.on() then
		if next(SafeTP.PARTS) then SafeTP.clear() end
		return cf
	end
	local low = cf + Vector3.new(0, -SafeTP.DEPTH, 0)
	SafeTP.box(low.Position)
	return low
end

-- находится ли точка внутри какой-либо нашей коробки
function SafeTP.standing(pos)
	for _, f in pairs(SafeTP.PARTS) do
		local i = SafeTP.INFO[f]
		if f.Parent and i then
			local h = SafeTP.SIZE / 2
			if math.abs(pos.X - i.cx) <= h and math.abs(pos.Z - i.cz) <= h
				and pos.Y >= i.floorTop and pos.Y <= i.floorTop + SafeTP.HEIGHT then
				return true
			end
		end
	end
	return false
end

-- "настоящая" позиция над землёй (для расстояний до яиц, монет и т.п.): если мы спрятаны - поднимаем на DEPTH
function SafeTP.real(pos)
	if SafeTP.on() and SafeTP.standing(pos) then
		return pos + Vector3.new(0, SafeTP.DEPTH, 0)
	end
	return pos
end

-- спрятать игрока прямо там, где он сейчас стоит (после телепорта средствами самой игры)
function SafeTP.sinkHere()
	if not SafeTP.on() then return end
	local ch = game:GetService("Players").LocalPlayer.Character
	local root = ch and ch:FindFirstChild("HumanoidRootPart")
	if not root or SafeTP.standing(root.Position) then return end
	root.CFrame = SafeTP.dest(root.CFrame)
	pcall(function()
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end)
end

-- после телепорта средствами игры: прячем и ещё sec секунд следим - если игра (или подгрузка мира)
-- выкинула персонажа обратно на поверхность, прячем снова
function SafeTP.ensureSunk(sec)
	if not SafeTP.on() then return end
	local LP = game:GetService("Players").LocalPlayer
	local t0 = os.clock()
	repeat
		local ch = LP.Character
		local root = ch and ch:FindFirstChild("HumanoidRootPart")
		if root and not SafeTP.standing(root.Position) then pcall(SafeTP.sinkHere) end
		task.wait(0.15)
	until os.clock() - t0 >= (sec or 2)
end

-- циклы ноуклипа и удержания в коробке. При повторном запуске скрипта старые соединения отключаются.
do
	local gk = "__SafeTPConns_" .. SafeTP.NAME
	if type(_G[gk]) == "table" then
		for _, c in ipairs(_G[gk]) do pcall(function() c:Disconnect() end) end
	end
	local RunService = game:GetService("RunService")
	local LP = game:GetService("Players").LocalPlayer

	-- ноуклип: вызывается и до физики (Stepped), и после неё (Heartbeat) - игра/Humanoid не успевают вернуть коллизию
	local function noclip()
		local f = SafeTP.CURRENT
		if not f then return end
		if not f.Parent or not SafeTP.on() then
			SafeTP.release()
			return
		end
		local ch = LP.Character
		if not ch then return end
		for _, d in ipairs(ch:GetDescendants()) do
			if d:IsA("BasePart") then
				if SafeTP.SAVED[d] == nil then SafeTP.SAVED[d] = d.CanCollide end
				if d.CanCollide then d.CanCollide = false end
			end
		end
	end
	local c1 = RunService.Stepped:Connect(noclip)

	-- удержание: игрок всегда внутри коробки и никогда не проваливается ниже пола
	local c2 = RunService.Heartbeat:Connect(function()
		noclip()
		local f = SafeTP.CURRENT
		if not f then return end
		local i = SafeTP.INFO[f]
		local ch = LP.Character
		local root = ch and ch:FindFirstChild("HumanoidRootPart")
		if not (i and f.Parent and root) then return end
		local p = root.Position
		local half = SafeTP.SIZE / 2
		local dx, dz = p.X - i.cx, p.Z - i.cz
		local ceilY = i.floorTop + SafeTP.HEIGHT
		-- далеко за пределами коробки = унесло чужим телепортом (респавн, смена мира): отпускаем
		if math.abs(dx) > half + 8 or math.abs(dz) > half + 8 or p.Y < i.floorTop - 8 or p.Y > ceilY + 8 then
			SafeTP.release()
			return
		end
		local lim = half - 1.5
		local nx = math.clamp(dx, -lim, lim)
		local nz = math.clamp(dz, -lim, lim)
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
	end)
	_G[gk] = { c1, c2 }
end


local Library = require(RS:WaitForChild("Framework"):WaitForChild("Library"))
while not Library.Loaded do RunService.Heartbeat:Wait() end

local Dir = Library.Directory
local HC = Library.Shared.IsHardcore

-- если прошлую копию оборвали посреди работы - снимаем флаги, которые она могла оставить включёнными
if prevWasRunning then
	Library.Variables.UsingMachine = false
	Library.Variables.Teleporting = false
end

-- переменная управления: выключена изначально
_G.AutoIndexFarm = false

local function remoteOk(r)
	return typeof(r) == "Instance" and r.Parent ~= nil
end

local state = {
	active = true, running = false, connections = {},
	eggRemote = prev and remoteOk(prev.eggRemote) and prev.eggRemote or nil,
	eggMethod = prev and prev.eggMethod,
	goldRemote = prev and remoteOk(prev.goldRemote) and prev.goldRemote or nil,
	rainbowRemote = prev and remoteOk(prev.rainbowRemote) and prev.rainbowRemote or nil,
	dmConvRemote = prev and remoteOk(prev.dmConvRemote) and prev.dmConvRemote or nil,
	dmRedeemAllRemote = prev and remoteOk(prev.dmRedeemAllRemote) and prev.dmRedeemAllRemote or nil,
	dmRedeemRemote = prev and remoteOk(prev.dmRedeemRemote) and prev.dmRedeemRemote or nil,
	deleteRemote = prev and remoteOk(prev.deleteRemote) and prev.deleteRemote or nil,
	coinRF = prev and remoteOk(prev.coinRF) and prev.coinRF or nil,
	coinRE = prev and remoteOk(prev.coinRE) and prev.coinRE or nil,
	log = prev and prev.log or {}, -- журнал действий для GUI (последние ~30)
	dmOurs = prev and prev.dmOurs or {}, -- подписи слотов Dark Matter машины, в которые положил петов этот скрипт (всё остальное в машине - твоё)
	deleteDirectFailed = false,
	deleteHintAt = 0,
	skipRequested = false,
	skippedKeys = {}, -- цели, скипнутые кнопкой / клавишей: не берутся до перезапуска Auto Index
	tpBusy = false,
	pinned = nil,
	lastEgg = nil,
}
env[KEY] = state

-- ===== статус для GUI (da1.lua читает env.__IndexFarm2: status, needs, indexProgress, Remote-ы) =====
local function setStatus(text, isPrompt)
	state.status = text
	state.promptActive = isPrompt and true or false
end

-- журнал действий (показывается в GUI, вкладка Auto Index -> Plan). Одинаковые подряд события склеиваются в "xN"
local function logEvent(text)
	local log = state.log
	local last = log[#log]
	local stamp = os.date("%H:%M:%S")
	if last and last.text == text then
		last.count += 1
		last.at = stamp
	else
		log[#log + 1] = { text = text, count = 1, at = stamp }
		if #log > 30 then table.remove(log, 1) end
	end
end

-- снять "ACTION NEEDED" после того, как ожидание ручного действия закончилось
local function clearPrompt(text)
	if state.promptActive then setStatus(text or "Continuing...") end
end

-- on-screen notification (English only)
local function notify(text, dur)
	pcall(function()
		game:GetService("StarterGui"):SetCore("SendNotification", { Title = "IndexFarm", Text = text, Duration = dur or 12 })
	end)
end

-- подсказки про ручное действие для поимки Remote: при QUIET = true молчат
local function helpNotify(text, dur)
	if QUIET then return end
	notify(text, dur)
end

-- notification + GUI status: the script is waiting for a manual action
local function prompt(text)
	helpNotify(text, 12)
	setStatus("ACTION NEEDED: " .. text, true)
end

-- ===== АВТОПОИСК REMOTE (без телепортов, без ручных действий) =====
-- Игра переименовывает ремоуты, а настоящие имена хранит в кэше Library.Network. У Network.Invoke / Network.Fire
-- среди upvalue есть помощники _remoteFunction(name) / _remoteEvent(name): они возвращают настоящий ремоут по имени
-- и не проходят античит-проверку. Известные имена пробуем напрямую, Golden/Rainbow ещё ищем по константам в GC.
-- Сам Library.Network.Invoke для этого НЕ вызывается.
local autoRemotes
do -- отдельный блок, чтобы не раздувать число локальных переменных файла (лимит 200)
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

-- вызов помощника с таймаутом: неизвестное имя может не вернуть nil, а зависнуть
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

local function resolveFirst(helper, names, className)
	for _, n in ipairs(names) do
		local r = safeResolve(helper, n)
		if r and r:IsA(className) then return r, n end
	end
	return nil
end

local BAD_NAME = { "get ", "odds", "info", "data", "cost", "check", "remaining", "unlock", "claim" }
local function badName(name)
	local l = name:lower()
	for _, b in ipairs(BAD_NAME) do
		if l:find(b, 1, true) then return true end
	end
	return false
end

-- константы-строки всех функций GC, подходящих под фильтр
local function scanStrings(funcFilter, strFilter)
	if not getgc or not debug.getconstants then return {} end
	local okG, funcs = pcall(getgc, false)
	if not okG or type(funcs) ~= "table" then return {} end
	local out, seen = {}, {}
	for i, f in ipairs(funcs) do
		if type(f) == "function" then
			local okC, cons = pcall(debug.getconstants, f)
			if okC and type(cons) == "table" and funcFilter(cons) then
				for _, c in pairs(cons) do
					if type(c) == "string" and #c >= 4 and #c <= 60 and not seen[c] and strFilter(c:lower()) then
						seen[c] = true
						out[#out + 1] = c
					end
				end
			end
		end
		if i % 3000 == 0 then task.wait() end
	end
	return out
end

-- Golden/Rainbow: функция, которая ставит Variables.UsingMachine и вызывает Network.Invoke("<имя>", ...)
local function scanMachine(helper, word)
	local names = scanStrings(function(cons)
		for _, c in pairs(cons) do
			if c == "UsingMachine" then return true end
		end
		return false
	end, function(l) return l:find(word, 1, true) ~= nil and not badName(l) end)
	for _, n in ipairs(names) do
		local r = safeResolve(helper, n)
		if r and r:IsA("RemoteFunction") then return r, n end
	end
	return nil
end

-- монеты: запасной поиск по слову "coin" (берём только однозначный вариант)
local function scanCoin(rfHelper, reHelper, needRF, needRE)
	local names = scanStrings(function() return true end, function(l)
		return l:find("coin", 1, true) ~= nil and not badName(l)
	end)
	local rfs, res = {}, {}
	for _, n in ipairs(names) do
		if needRF and rfHelper then
			local r = safeResolve(rfHelper, n)
			if r and r:IsA("RemoteFunction") then rfs[#rfs + 1] = { r = r, n = n } end
		end
		if needRE and reHelper then
			local r = safeResolve(reHelper, n)
			if r and r:IsA("RemoteEvent") then res[#res + 1] = { r = r, n = n } end
		end
	end
	local function pick(list, pref)
		for _, c in ipairs(list) do
			if c.n:lower():find(pref, 1, true) then return c end
		end
		return #list == 1 and list[1] or nil
	end
	return pick(rfs, "join"), pick(res, "farm")
end

autoRemotes = function()
	if not AUTO_REMOTES then return end
	local net = Library.Network
	if type(net) ~= "table" then return end
	local rfHelper = findHelper(net.Invoke, "_remoteFunction")
	local reHelper = findHelper(net.Fire, "_remoteEvent")
	if not (rfHelper or reHelper) then
		warn("[IndexFarm] автопоиск Remote: помощник _remoteFunction/_remoteEvent не найден (нужен debug.getupvalues/debug.info)")
		return
	end

	local found, missing = {}, {}
	local function mark(field, r, n)
		if r then
			state[field] = r
			found[#found + 1] = field .. "=" .. tostring(n)
		else
			missing[#missing + 1] = field
		end
	end

	-- яйца
	if not remoteOk(state.eggRemote) then
		local r, n = nil, nil
		if rfHelper then r, n = resolveFirst(rfHelper, { "Buy Egg" }, "RemoteFunction") end
		mark("eggRemote", r, n)
		if r then state.eggMethod = "InvokeServer" end
	end
	-- удаление петов
	if state.needs.delete and not remoteOk(state.deleteRemote) then
		local r, n = nil, nil
		if rfHelper then r, n = resolveFirst(rfHelper, { "Delete Several Pets" }, "RemoteFunction") end
		mark("deleteRemote", r, n)
	end
	-- машины
	if state.needs.golden and not remoteOk(state.goldRemote) then
		local r, n = nil, nil
		if rfHelper then
			r, n = resolveFirst(rfHelper, { "Use Golden Machine" }, "RemoteFunction")
			if not r then r, n = scanMachine(rfHelper, "gold") end
		end
		mark("goldRemote", r, n)
	end
	if state.needs.rainbow and not remoteOk(state.rainbowRemote) then
		local r, n = nil, nil
		if rfHelper then
			r, n = resolveFirst(rfHelper, { "Use Rainbow Machine" }, "RemoteFunction")
			if not r then r, n = scanMachine(rfHelper, "rainbow") end
		end
		mark("rainbowRemote", r, n)
	end
	-- Dark Matter машина: Convert To Dark Matter / Redeem All Dark Matter Pets / Redeem Dark Matter Pet
	if state.needs.darkmatter and rfHelper then
		for _, d in ipairs({
			{ "dmConvRemote", "Convert To Dark Matter" },
			{ "dmRedeemAllRemote", "Redeem All Dark Matter Pets" },
			{ "dmRedeemRemote", "Redeem Dark Matter Pet" },
		}) do
			if not remoteOk(state[d[1]]) then
				local r, n = resolveFirst(rfHelper, { d[2] }, "RemoteFunction")
				mark(d[1], r, n)
			end
		end
	end
	-- монеты
	if state.needs.coin and not (remoteOk(state.coinRF) and remoteOk(state.coinRE)) then
		local rf, re, rfN, reN = nil, nil, nil, nil
		if rfHelper and not remoteOk(state.coinRF) then rf, rfN = resolveFirst(rfHelper, { "Join Coin" }, "RemoteFunction") end
		if reHelper and not remoteOk(state.coinRE) then re, reN = resolveFirst(reHelper, { "Farm Coin" }, "RemoteEvent") end
		local needRF, needRE = not rf and not remoteOk(state.coinRF), not re and not remoteOk(state.coinRE)
		if needRF or needRE then
			local sRF, sRE = scanCoin(rfHelper, reHelper, needRF, needRE)
			if sRF then rf, rfN = sRF.r, sRF.n end
			if sRE then re, reN = sRE.r, sRE.n end
		end
		if not remoteOk(state.coinRF) then mark("coinRF", rf, rfN) end
		if not remoteOk(state.coinRE) then mark("coinRE", re, reN) end
	end

	print("[IndexFarm] автопоиск Remote: найдено [" .. table.concat(found, ", ") .. "] не найдено [" .. table.concat(missing, ", ") .. "]")
end
end -- do

local VARIANT_EN = { "normal", "golden", "rainbow", "dark matter" }

function X.refreshNeeds()
	local function hasVar(v)
		for _, x in ipairs(VARIANTS) do if x == v then return true end end
		return false
	end
	-- какие Remote-ы вообще нужны при текущих настройках (GUI показывает только их)
	state.needs = {
		delete  = (DELETE_JUNK and not DRY_RUN) and true or false,
		golden  = (hasVar(2) or hasVar(3) or DM.ENABLED) and true or false,
		rainbow = (hasVar(3) or DM.ENABLED) and true or false,
		darkmatter = DM.ENABLED and true or false,
		coin    = CURRENCY_FARM.ENABLED and true or false,
	}
end
X.refreshNeeds()

if Library.Shared.IsTradingPlaza then
	setStatus("Trading Plaza: teleports are disabled, join a normal world")
	return
end

-- ===== вспомогательное =====
local isExec = isexecutorclosure or checkclosure or function() return false end
local GC

local function findFn(name, marker)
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

local CostFn = findFn("GetEggCost", "hardcoreCost")

local function isMoving()
	if not STOP_ON_MOVE then return false end
	local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	return hum ~= nil and hum.MoveDirection.Magnitude > 0.1
end

local function stop(reason)
	setStatus("Stopped: " .. tostring(reason))
	state.running = false
	_G.AutoIndexFarm = false -- otherwise the control thread would immediately turn the farm back on
end

local cooldown = {}
local function isCooling(k) return (cooldown[k] or 0) > os.clock() end
local function coolDown(k, sec) cooldown[k] = os.clock() + (sec or COOLDOWN) end

-- скип цели: больше не берём её, пока Auto Index не выключат и не включат заново
function X.skipTarget(t)
	if not (t and t.key) then return end
	if not state.skippedKeys[t.key] then
		state.skippedKeys[t.key] = true
		logEvent(string.format("Skipped: %s (%s), won't come back until Auto Index is restarted",
			tostring(t.name), VARIANT_EN[t.variant] or "?"))
	end
	if state.pinned == t.key then state.pinned = nil end
	if DM and DM.focusId == t.petId and t.variant == 4 then DM.focusId = nil end
end

-- анти-АФК
do
	local ok, VU = pcall(function() return game:GetService("VirtualUser") end)
	if ok and VU then
		table.insert(state.connections, player.Idled:Connect(function()
			pcall(function() VU:CaptureController(); VU:ClickButton2(Vector2.new()) end)
		end))
	end
end

table.insert(state.connections, player.CharacterAdded:Connect(function() state.lastEgg, state.lastArea, state.atMachine = nil, nil, nil end))

-- ===== телепорт =====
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
	local WC = Library.WorldCmds
	if Library.Variables.Teleporting then return false, "You are already teleporting!" end
	if not WC.CanDoAction() then return false, "Cannot perform actions right now" end

	local a = Dir.Areas[area]
	if not a then return false, "Unknown area!" end
	if not (WC.HasAccess(a.world) and WC.HasArea(area) and WC.HasTeleport(area)) then
		return false, "Нет доступа к миру/области или не куплен телепорт"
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

local TeleportFn = findTeleportFn()
if not TeleportFn then
	TeleportFn = manualTeleport
end

-- ===== телепорт между мирами =====
-- Смена мира делается через WorldCmds.Load внутри функции игры. Если вызывать её из потока executor,
-- игра может отклонять внутренние сетевые вызовы (как с яйцами), и мир не меняется.
-- Поэтому пробуем по очереди 3 способа и каждый раз ПРОВЕРЯЕМ, что мир реально сменился:
--   1) функция Teleport игры;  2) нажатие кнопки области в окне Teleport (выполняется в контексте игры);
--   3) Force Teleport (локальный BindableFunction игры).
local function curWorld()
	local ok, w = pcall(Library.WorldCmds.Get)
	return ok and w or nil
end

local function arrived(area)
	local a = Dir.Areas[area]
	if not a or curWorld() ~= a.world then return false end
	local ok, map = pcall(Library.WorldCmds.GetMap)
	return ok and typeof(map) == "Instance" and map.Parent ~= nil and map:FindFirstChild("Teleports") ~= nil
end

-- можно ли сейчас телепортироваться (не идёт анимация яйца, игра разрешает действия)
local function canAct()
	local oe = Library.Variables.OpeningEgg
	if oe and oe > 0 then return false end
	local ok, res = pcall(Library.WorldCmds.CanDoAction)
	if ok and res == false then return false end
	return true
end

-- ждём, пока можно действовать (яйца открываются быстро, поэтому перед телепортом даём анимации закончиться)
local function waitCanAct(sec)
	local t0 = os.clock()
	while state.running and not canAct() and os.clock() - t0 < sec do
		task.wait(0.1)
	end
end

-- ждём окончания телепорта/загрузки мира и появления персонажа
-- если телепорт даже не начался (игра отказала) - не ждём весь таймаут, а сразу возвращаем false для новой попытки
local function waitArrived(area, sec)
	local t0 = os.clock()
	local started = false
	task.wait(0.3)
	while os.clock() - t0 < sec do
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

local function viaGame(area)
	local r = X.timed(40, TeleportFn, area)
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
	if not btn then return false, "кнопка области «" .. area .. "» не найдена в окне телепортов" end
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
	if not fired then return false, "firesignal/getconnections недоступны в этом executor" end
	task.wait(0.6)
	return true
end

local function viaForce(area)
	local a = Dir.Areas[area]
	if not (a and Library.WorldCmds.HasAccess(a.world) and Library.WorldCmds.HasArea(area)) then
		return false, "нет доступа к области"
	end
	local r = X.timed(20, Library.Network.Invoke, "Force Teleport", area)
	local ok, res, msg = r[1], r[2], r[3]
	if not ok then return false, tostring(res) end
	if res == false then return false, tostring(msg) end
	return true
end

local TELEPORT_STRATEGIES = {
	{ "функция игры", viaGame },
	{ "кнопка в окне Teleport", viaUI },
	{ "Force Teleport", viaForce },
}

local function rootPos()
	local ch = player.Character
	local root = ch and ch:FindFirstChild("HumanoidRootPart")
	return root and root.Position or nil
end

-- позиция площадки телепорта области на текущей карте (куда игра ставит персонажа)
local function areaPadPos(area)
	local ok, map = pcall(Library.WorldCmds.GetMap)
	if not (ok and typeof(map) == "Instance") then return nil end
	local tps = map:FindFirstChild("Teleports")
	local tp = tps and tps:FindFirstChild(area)
	if not tp then return nil end
	if tp:IsA("BasePart") then return tp.Position end
	if tp:IsA("Model") then return tp:GetPivot().Position end
	return nil
end

-- Ждём, пока игра РЕАЛЬНО перенесёт персонажа в новую область и он перестанет двигаться.
-- Раньше прятались сразу после arrived(), а внутри одного мира arrived() верен ещё ДО переноса:
-- персонажа опускали на старом месте, а потом игра ставила его на поверхность новой области.
local function waitLanded(area, startPos, sec)
	local t0 = os.clock()
	local lastP, stableSince = nil, nil
	while os.clock() - t0 < sec do
		local p = rootPos()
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
	state.tpBusy = true
	local ok, err = X.safeTeleportInner(area)
	state.tpBusy = false
	return ok, err
end

function X.safeTeleportInner(area)
	local lastErr = "unknown"
	for attempt = 1, TELEPORT_RETRIES do
		if not state.running then return false, "остановлено" end
		for i, st in ipairs(TELEPORT_STRATEGIES) do
			if not state.running then return false, "остановлено" end
			waitCanAct(20) -- анимация яйца / запрет действий: ждём только пока это реально мешает
			-- отпускаем из старой коробки, чтобы удержание не тянуло персонажа назад во время телепорта игры
			pcall(SafeTP.release)
			local startPos = rootPos()
			local okS, errS = st[2](area)
			if okS and waitArrived(area, 25) then
				waitLanded(area, startPos, 6)
				SafeTP.ensureSunk(2)
				return true
			end
			errS = tostring(errS or "телепорт не начался / мир не загрузился")
			lastErr = st[1] .. ": " .. errS
			if errS:find("do not have access", 1, true) or errS:find("do not own", 1, true)
				or errS:find("Unknown area", 1, true) or errS:find("нет доступа", 1, true) then
				return false, lastErr
			end
			if errS:find("already teleporting", 1, true) then
				if attempt >= 3 then Library.Variables.Teleporting = false end
				break
			end
			-- игра сейчас не даёт действовать: другие способы не помогут, ждём и пробуем заново
			if errS:find("Cannot perform actions", 1, true) or errS:find("right now", 1, true) then
				break
			end
		end
		if attempt < TELEPORT_RETRIES then task.wait(0.5) end
	end
	return false, lastErr
end

-- ===== машины Golden / Rainbow (стоят в первом мире, область Town) =====
-- Из любого другого мира скрипт сам телепортирует в область машин, находит там модель и подходит к ней.
-- Крафт без подхода к машине НЕ делается: если дойти не вышло, цель продолжает фармиться яйцами, а крафт повторяется позже.
local machineCache, machineFail = {}, {}

local function machinePos(inst)
	if inst:IsA("Model") then return inst:GetPivot().Position end
	return inst.Position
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

-- область, где стоят машины: MACHINE_AREA -> "Town" -> авто (самая первая область первого мира)
local function machineArea()
	local pick
	if MACHINE_AREA and areaUsable(MACHINE_AREA) then
		pick = MACHINE_AREA
	elseif areaUsable("Town") then
		pick = "Town"
	else
		local firstWorld, order
		for wn, w in pairs(Dir.Worlds) do
			local o = w.worldOrder or math.huge
			if not order or o < order then firstWorld, order = wn, o end
		end
		local bestMult
		for an, a in pairs(Dir.Areas) do
			if a.world == firstWorld and not a.hidden then
				local m = a.mult or math.huge
				if not bestMult or m < bestMult then pick, bestMult = an, m end
			end
		end
	end
	return pick
end

-- области, где может стоять Dark Matter машина, от самой вероятной:
--   1) области МИРА Tech (ищем по названию мира, а не области: иначе выбирается область-портал "Tech ..." в стартовом мире),
--   2) область с "tech" в названии, 3) область с Golden/Rainbow машинами. Итого не больше 4
local function dmAreaCandidates(filter, limit)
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

function DM.areaList()
	local out, seen = {}, {}
	local function add(an)
		if an and not seen[an] then
			seen[an] = true
			out[#out + 1] = an
		end
	end
	for _, an in ipairs(dmAreaCandidates(function(_, a) return tostring(a.world or ""):lower():find("tech", 1, true) ~= nil end, 2)) do add(an) end
	for _, an in ipairs(dmAreaCandidates(function(an) return an:lower():find("tech", 1, true) ~= nil end, 1)) do add(an) end
	add(machineArea())
	if #out == 0 and not DM.areaWarned then
		DM.areaWarned = true
		local names = {}
		for wn in pairs(Dir.Worlds) do names[#names + 1] = tostring(wn) end
		table.sort(names)
		warn("[IndexFarm] Dark Matter: область машины не найдена. Миры игры: " .. table.concat(names, ", ") .. ". Впиши нужную область в DM.AREA")
	end
	return out
end

-- текущая область машины: DM.AREA (вручную) -> та, что перебирается сейчас -> где машина уже находилась -> самая вероятная
function DM.area()
	if DM.AREA and areaUsable(DM.AREA) then return DM.AREA end
	if DM.forceArea then return DM.forceArea end
	if DM.foundArea and areaUsable(DM.foundArea) then return DM.foundArea end
	return DM.areaList()[1]
end

-- мы сейчас в том мире, где стоит машина? (kind = "darkmatter" -> мир Tech, иначе мир Golden/Rainbow машин)
local function inMachineWorld(kind)
	local mArea = (kind == "darkmatter") and DM.area() or machineArea()
	local a = mArea and Dir.Areas[mArea]
	return a ~= nil and curWorld() == a.world
end

-- ищем модель машины по имени (ID/Remote игры не нужны): "Golden Machine" / "Rainbow Machine"
-- ВАЖНО: ищем только когда мы в мире машин, иначе можно найти устаревшую/чужую модель и "подойти" к ней не в том мире
local function findMachine(kind)
	if not inMachineWorld(kind) then
		machineCache[kind] = nil
		return nil
	end
	local cached = machineCache[kind]
	if cached and cached.Parent and cached:IsDescendantOf(workspace) then return cached end
	machineCache[kind] = nil

	-- точный путь из игры (Dark Matter Machine Animation.lua): <карта мира>.Interactive["Dark Matter Machine"]
	do
		local okE, mapE = pcall(Library.WorldCmds.GetMap)
		local inter = okE and typeof(mapE) == "Instance" and mapE:FindFirstChild("Interactive")
		local exact = inter and inter:FindFirstChild(
			(kind == "golden" and "Golden Machine") or (kind == "rainbow" and "Rainbow Machine") or "Dark Matter Machine")
		if exact and (exact:IsA("Model") or exact:IsA("BasePart")) then
			machineCache[kind] = exact
			return exact
		end
	end

	local words = (kind == "golden") and { "golden", "gold" }
		or ((kind == "darkmatter") and { "dark matter", "darkmatter", "dark" } or { "rainbow" })
	local function match(n)
		n = n:lower()
		if not n:find("machine", 1, true) and not (kind == "darkmatter" and n:find("matter", 1, true)) then return false end
		for _, w in ipairs(words) do
			if n:find(w, 1, true) then return true end
		end
		return false
	end
	local roots = {}
	local okMap, map = pcall(Library.WorldCmds.GetMap)
	if okMap and typeof(map) == "Instance" then roots[#roots + 1] = map end
	roots[#roots + 1] = workspace
	local camera = workspace.CurrentCamera
	for _, root in ipairs(roots) do
		local part
		for _, d in ipairs(root:GetDescendants()) do
			if (d:IsA("Model") or d:IsA("BasePart")) and match(d.Name)
				and not (camera and d:IsDescendantOf(camera))
				and not (player.Character and d:IsDescendantOf(player.Character)) then
				if d:IsA("Model") then
					machineCache[kind] = d
					return d
				end
				part = part or d
			end
		end
		if part then
			machineCache[kind] = part
			return part
		end
	end
	return nil
end

local function listMachineNames()
	local names, seen = {}, {}
	for _, d in ipairs(workspace:GetDescendants()) do
		if (d:IsA("Model") or d:IsA("BasePart")) and d.Name:lower():find("machine", 1, true) then
			local full = d:GetFullName()
			if not seen[full] and #names < 12 then
				seen[full] = true
				names[#names + 1] = full
			end
		end
	end
	return names
end

-- телепорт к машине: kind = "golden" | "rainbow". Возвращает true | false, причина
local function goToMachineRaw(kind)
	local mArea = (kind == "darkmatter") and DM.area() or machineArea()
	if not mArea then return false, (kind == "darkmatter") and "не нашёл область мира Tech (впиши имя в DM.AREA)" or "не нашёл область с машинами" end
	local mWorld = Dir.Areas[mArea].world

	-- уже стоим у этой машины в нужном мире
	if state.atMachine == kind and inMachineWorld(kind)
		and player.Character and player.Character:FindFirstChild("HumanoidRootPart") then
		return true
	end
	if (machineFail[kind] or 0) > os.clock() then return false, "машина недоступна (повторю позже)" end
	setStatus("Going to the " .. (kind == "golden" and "Golden" or (kind == "darkmatter" and "Dark Matter" or "Rainbow")) .. " Machine")

	local function fail(msg)
		machineFail[kind] = os.clock() + MACHINE_FAIL_COOLDOWN
		state.atMachine = nil
		return false, msg
	end

	-- 1) мы не в мире машин (яйцо в другом мире) -> сначала телепорт в Town
	local teleported = false
	if not inMachineWorld(kind) then
		local ok, err = safeTeleport(mArea)
		if not ok then return fail("телепорт в «" .. mArea .. "» не удался: " .. tostring(err)) end
		teleported = true
		if not inMachineWorld(kind) then
			return fail("после телепорта мир не сменился (сейчас: " .. tostring(curWorld()) .. ")")
		end
	end

	-- 2) ищем модель машины
	local inst = findMachine(kind)
	if not inst and not teleported then
		-- мы в нужном мире, но не рядом с машинами (карта могла не подгрузиться) - телепорт в область машин
		local ok, err = safeTeleport(mArea)
		if not ok then return fail("телепорт в «" .. mArea .. "» не удался: " .. tostring(err)) end
		teleported = true
	end
	local t0 = os.clock()
	while not inst and os.clock() - t0 < 12 and state.running do
		inst = findMachine(kind)
		if not inst then task.wait(0.5) end
	end
	if not inst then
		local names = listMachineNames()
		return fail("модель машины не найдена. Похожие объекты: " ..
			(#names > 0 and table.concat(names, "; ") or "нет"))
	end

	-- 3) подходим к машине
	local char = player.Character or player.CharacterAdded:Wait()
	local root = char:WaitForChild("HumanoidRootPart")
	local pos = machinePos(inst)
	local away = (root.Position - pos) * Vector3.new(1, 0, 1)
	away = away.Magnitude > 0.1 and away.Unit or Vector3.new(0, 0, 1)
	char:PivotTo(SafeTP.dest(CFrame.new(pos + away * MACHINE_OFFSET + Vector3.new(0, 3, 0))))
	task.wait(0.5)

	state.atMachine = kind
	state.lastEgg = nil          -- чтобы после крафта скрипт вернулся к яйцу
	state.lastArea = mArea
	state.lastWorld = mWorld
	return true
end

local function goToMachine(kind)
	local ok, err
	if kind == "darkmatter" and not (DM.AREA and areaUsable(DM.AREA)) then
		if (machineFail[kind] or 0) > os.clock() then return false, "машина недоступна (повторю позже)" end
		local errs, seen = {}, {}
		local function try(an)
			if seen[an] or not state.running then return false end
			seen[an] = true
			machineFail[kind] = nil
			DM.forceArea = an
			local okT, errT = goToMachineRaw(kind)
			DM.forceArea = nil
			if okT then
				DM.foundArea = an
				return true
			end
			errs[#errs + 1] = an .. ": " .. tostring(errT)
			if DM.foundArea == an then DM.foundArea = nil end
			return false
		end
		local found = DM.foundArea and try(DM.foundArea)
		if not found then
			for _, an in ipairs(DM.areaList()) do
				if try(an) then found = true break end
			end
		end
		-- не нашлось в вероятных областях: один раз за запуск обходим первую доступную область каждого мира
		if not found and not DM.scanAllDone and state.running then
			DM.scanAllDone = true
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
				if not triedWorld[w] and try(v.n) then found = true break end
			end
		end
		if found then return true end
		err = #errs > 0 and table.concat(errs, " | ") or "нет подходящих областей"
		machineFail[kind] = os.clock() + MACHINE_FAIL_COOLDOWN
		ok = false
	else
		ok, err = goToMachineRaw(kind)
	end
	if not ok then
		state.machineErr = tostring(err)
		if not tostring(err):find("повторю позже", 1, true) then
			warn("[IndexFarm] машина " .. tostring(kind) .. ": " .. tostring(err))
		end
	end
	return ok, err
end

-- режим открытия
-- как в оригинальном Eggs.lua: 3 = геймпасс "Triple Egg Open", 8 = save.OwnsOctupleEggs
local MAX_MODE = 1
function X.applyOpenMode()
	local save = Library.Save.Get()
	local hasTriple = Library.Gamepasses.Owns(Dir.Gamepasses["Triple Egg Open"].ID)
	local hasOctuple = save and save.OwnsOctupleEggs
	local best = hasOctuple and 8 or (hasTriple and 3 or 1)
	if OPEN_MODE == 0 then
		MAX_MODE = best
	elseif OPEN_MODE == 8 then
		MAX_MODE = hasOctuple and 8 or best
	elseif OPEN_MODE == 3 then
		MAX_MODE = (hasTriple or hasOctuple) and 3 or 1
	else
		MAX_MODE = 1
	end
end
X.applyOpenMode()

-- сколько яиц открыть за раз: максимум из доступных, на который хватает валюты
-- сколько у игрока валюты (как в Currency.lua: в хардкоре отдельные валюты лежат в HardcoreCurrency)
local function getCurrency(name)
	local save = Library.Save.Get()
	if not save then return 0 end
	local d = Dir.Currency and Dir.Currency[name]
	if HC and d and d.HardcoreSeparate then
		return (save.HardcoreCurrency and save.HardcoreCurrency[name]) or 0
	end
	return save[name] or 0
end

local function modeFor(cost, currency)
	local have = getCurrency(currency)
	for _, m in ipairs({ 8, 3, 1 }) do
		if m <= MAX_MODE and have >= cost * m then return m end
	end
	return nil
end

-- ===== доступность яйца =====
local function eggUnlocked(name, save, depth)
	depth = depth or 0
	if depth > 6 then return false end
	local e = Dir.Eggs[name]
	if not e then return false end
	if e.areaRequired and not Library.WorldCmds.HasArea(e.area) then return false end
	local req = e.eggRequired or ""
	if req ~= "" and req ~= name and not eggUnlocked(req, save, depth + 1) then return false end
	if (e.eggRequiredOpenAmount or 0) > 0 and req ~= "" then
		local opened = (HC and save.Hardcore.EggsOpened or save.EggsOpened)[req]
		if not opened or opened < e.eggRequiredOpenAmount then return false end
	end
	if name == "Dominus Egg" then
		if HC then
			if not save.Hardcore.OwnsDominusGate then return false end
		elseif not save.OwnsDominusGate then return false end
	end
	if name == "Hacker Egg" or name == "Hacker Golden Egg" then
		if HC then
			if not save.Hardcore.OwnsHackerGate then return false end
		elseif not save.OwnsHackerGate then return false end
	end
	return true
end

local function eggCost(egg)
	if CostFn then
		local ok, c = pcall(CostFn, egg)
		if ok and type(c) == "number" then return c end
	end
	return (HC and egg.hardcoreCost or egg.cost) or 0
end

local function resolveDrops(egg)
	local d = egg.drops
	if type(d) == "string" then
		local o = Dir.Eggs[d]
		d = o and o.drops
	end
	return type(d) == "table" and d or nil
end

-- ===== инвентарь и крафт =====
local used = {}
local farmed = {}                 -- uid -> true: пет выпал из яйца, которое открыл скрипт (объявлен ЗДЕСЬ, до bestGroup/countOf, иначе они видят глобальную nil)
local craftSnap, craftLast = nil, 0 -- снимок инвентаря перед крафтом (чтобы найти скрафченных петов и потом удалить их, когда они засчитаны в индекс)

local CRAFT = {
	golden = {
		label = "Golden", input = "normal", odds = "GoldMachineOdds",
		remote = "goldRemote", machine = "golden", n = math.max(5, GOLDEN_PETS),
	},
	rainbow = {
		label = "Rainbow", input = "golden", odds = "RainbowMachineOdds",
		remote = "rainbowRemote", machine = "rainbow", n = math.max(5, RAINBOW_PETS),
	},
}

-- какое яйцо лучше для одного и того же пета (score = ожидаемое число открытий, cost = цена яйца)
-- порядковый номер яйца "по мирам": мир -> область -> цена
function X.eggOrder(name)
	if not X.eggOrd then
		local list = {}
		for n, e in pairs(Dir.Eggs) do
			local a = e.area and Dir.Areas[e.area]
			if a then
				local w = Dir.Worlds[a.world]
				list[#list + 1] = { n = n, w = (w and w.worldOrder) or 1e9, m = a.mult or 0,
					g = (a.gate and a.gate.cost) or 0, a = tostring(e.area), c = eggCost(e) or 0 }
			end
		end
		table.sort(list, function(x, y)
			for _, k in ipairs({ "w", "m", "g", "a", "c", "n" }) do
				if x[k] ~= y[k] then return x[k] < y[k] end
			end
			return false
		end)
		X.eggOrd = {}
		for i, v in ipairs(list) do X.eggOrd[v.n] = i end
	end
	return X.eggOrd[name] or 100000
end

-- пет не нужен по фильтрам "не выбивать редкости" / "пропустить миры"
function X.skipped(petId, area)
	local pd = Dir.Pets[petId]
	local a = area and Dir.Areas[area]
	return (pd ~= nil and X.skipHatch ~= nil and X.skipHatch[pd.rarity] == true)
		or (a ~= nil and X.skipWorlds ~= nil and X.skipWorlds[a.world] == true)
end

function X.eggBetter(score, cost, curScore, curCost, egg, curEgg)
	local m = X.EggMode
	if m == "order" then return X.eggOrder(egg) < X.eggOrder(curEgg) end
	if m == "cheap" then
		if cost ~= curCost then return cost < curCost end
		return score < curScore
	elseif m == "value" then
		local a, b = score * cost, curScore * curCost
		if a ~= b then return a < b end
		return score < curScore
	end
	return score < curScore or (score == curScore and cost < curCost)
end

-- по какому числу сортируем цели (меньше = раньше). Цели, которые можно скрафтить прямо сейчас (need = 0), всегда первые
function X.base(c)
	if c.need == 0 then return -1e18 end
	local p, b = X.Priority, nil
	if p == "order" then b = X.eggOrder(c.egg) * 1e7 + math.min(c.score, 9e6)
	elseif p == "rare" then b = -(1 / c.chance) -- чем реже дроп, тем раньше
	elseif p == "cheap" then b = c.cost
	elseif p == "random" then
		c.rnd = c.rnd or (math.random() * 1000)
		b = c.rnd
	else b = c.score end
	-- Dark Matter: машина варит петов в фоне, поэтому её цели берём раньше всех остальных (внутри них - самые лёгкие первыми)
	if c.variant == 4 and DM.FIRST then b -= 1e15 end
	return b
end

-- список редкостей из Directory (для выпадающих списков в GUI)
do
	local okR = pcall(function()
		local order = { Basic = 1, Common = 1, Rare = 2, Epic = 3, Legendary = 4, Mythical = 5, Mythic = 5, Secret = 6, Event = 7, Exclusive = 8 }
		local seen, list = {}, {}
		for _, d in pairs(Dir.Pets) do
			local r = type(d) == "table" and d.rarity
			if type(r) == "string" and not seen[r] then
				seen[r] = true
				list[#list + 1] = r
			end
		end
		table.sort(list, function(a, b)
			local oa, ob = order[a] or 50, order[b] or 50
			if oa ~= ob then return oa < ob end
			return a < b
		end)
		state.rarities = list
		local worlds = {}
		for wn in pairs(Dir.Worlds) do worlds[#worlds + 1] = wn end
		table.sort(worlds, function(a, b) return (Dir.Worlds[a].worldOrder or 99) < (Dir.Worlds[b].worldOrder or 99) end)
		state.worlds = worlds
	end)
	state.hasCfg = true -- GUI по этому флагу понимает, что AutoIndex.lua новой версии
end

-- имя пета подходит под один из введённых кусков (без учёта регистра)
function X.nameHit(list, name)
	name = tostring(name or ""):lower()
	for _, part in ipairs(list or {}) do
		if name:find(part, 1, true) then return true end
	end
	return false
end

-- "cat, dog" -> { "cat", "dog" }
function X.parseNames(text)
	local list = {}
	for part in tostring(text or ""):lower():gmatch("[^,;]+") do
		part = part:match("^%s*(.-)%s*$")
		if part ~= "" then list[#list + 1] = part end
	end
	return list
end

-- можно ли делать этого пета Dark Matter (пустые фильтры = любого)
function X.dmAllowed(petId)
	local d = Dir.Pets[petId]
	if not d then return false end
	if X.dmRarities and next(X.dmRarities) and not X.dmRarities[d.rarity] then return false end
	return true
end

-- применить настройки из _G.IndexCfg (вызывается из управляющего потока, срабатывает только при изменении)
function X.sync()
	local c = _G.IndexCfg
	if type(c) ~= "table" or c._v == X.lastV then return end
	X.lastV = c._v

	local function num(v, lo, hi)
		v = tonumber(v)
		if v then return math.max(lo, math.min(hi, v)) end
	end
	local function bool(v, cur)
		if v == nil then return cur end
		return v and true or false
	end
	local function fill(dst, src)
		if type(src) ~= "table" then return end
		for i = #dst, 1, -1 do dst[i] = nil end
		for _, v in ipairs(src) do dst[#dst + 1] = v end
	end

	-- варианты: таблица меняется на месте, поэтому весь остальной код сразу видит новые значения
	if type(c.Variants) == "table" then
		local want = {}
		for v = 1, 3 do if c.Variants[v] then want[#want + 1] = v end end
		if #want > 0 then fill(VARIANTS, want) end
	end

	-- редкости: только эти петы становятся целями / эти редкости не крафтим
	if type(c.OnlyRarities) == "table" then
		if #c.OnlyRarities > 0 then
			X.allowed = {}
			for _, r in ipairs(c.OnlyRarities) do X.allowed[r] = true end
		else
			X.allowed = nil
		end
	end
	fill(SKIP_RARITIES, c.SkipRarities)
	local function set(src)
		local t = {}
		for _, k in ipairs(type(src) == "table" and src or {}) do t[k] = true end
		return t
	end
	X.skipHatch, X.skipWorlds = set(c.HatchSkipRarities), set(c.SkipWorlds)
	X.keepTypes, X.dmRarities = set(c.KeepTypes), set(c.DarkMatterRarities)
	X.keepNames = X.parseNames(c.KeepNames)
	local st = tonumber(c.StuckTime)
	if st then X.STUCK_TIME = math.max(90, math.min(600, st)) end
	X.minFree = tonumber(c.MinFreeSlots) or X.minFree
	fill(KEEP_RARITIES, c.KeepRarities) -- редкости, которые не удаляем (пусто = удалять всех, кроме защищённых)

	if c.Priority == "order" or c.Priority == "easy" or c.Priority == "rare" or c.Priority == "cheap" or c.Priority == "random" then X.Priority = c.Priority end
	if c.EggMode == "order" or c.EggMode == "chance" or c.EggMode == "cheap" or c.EggMode == "value" then X.EggMode = c.EggMode end

	local v
	v = num(c.MinChance, 0, 100);          if v then MIN_CHANCE = v end
	v = num(c.MaxChance, 0, 100);          if v then X.MaxChance = v end
	v = num(c.MaxPricePct, 0, 100);        if v then X.MaxPricePct = v end
	v = num(c.MaxExpectedOpens, 1, 1e12);  if v then MAX_EXPECTED_OPENS = (v >= 100000) and 1e12 or v end -- 100000 и выше = без лимита
	v = num(c.Delay, 0, 10);               if v then DELAY = v end
	v = num(c.TravelArea, 0, 100000);      if v then TRAVEL_COST_AREA = v end
	v = num(c.TravelWorld, 0, 100000);     if v then TRAVEL_COST_WORLD = v end
	v = num(c.MinPetsLeft, 0, 10000);      if v then MIN_PETS_LEFT = v end
	v = num(c.KeepExtra, 0, 100);          if v then KEEP_EXTRA_COPIES = math.floor(v) end
	v = num(c.GoldenPets, 5, 6);           if v then GOLDEN_PETS = math.floor(v) end
	v = num(c.RainbowPets, 5, 6);          if v then RAINBOW_PETS = math.floor(v) end
	CRAFT.golden.n = math.max(5, GOLDEN_PETS)
	CRAFT.rainbow.n = math.max(5, RAINBOW_PETS)

	MIXED_VARIANTS      = bool(c.Mixed, MIXED_VARIANTS)        -- применяется при следующем запуске
	USE_GOLDEN_EGGS     = bool(c.UseGoldenEggs, USE_GOLDEN_EGGS)
	CONTINUE_AFTER      = bool(c.ContinueAfter, CONTINUE_AFTER)
	WAIT_EGG_ANIMATION  = bool(c.WaitAnimation, WAIT_EGG_ANIMATION)
	STOP_ON_MOVE        = bool(c.StopOnMove, STOP_ON_MOVE)
	DELETE_JUNK         = bool(c.DeleteJunk, DELETE_JUNK)
	DRY_RUN             = bool(c.DryRun, DRY_RUN)
	KEEP_SHINY          = bool(c.KeepShiny, KEEP_SHINY)
	CURRENCY_FARM.ENABLED = bool(c.CurrencyFarm, CURRENCY_FARM.ENABLED)
	DM.ENABLED          = bool(c.DarkMatter, DM.ENABLED)
	DM.DELETE           = bool(c.DeleteDarkMatter, DM.DELETE)
	DM.FIRST            = bool(c.DarkMatterFirst, DM.FIRST)
	DM.USE_OWN          = bool(c.UseOwnPets, DM.USE_OWN)

	if c.OpenMode ~= nil then
		local m = tonumber(c.OpenMode)
		if m == 0 or m == 1 or m == 3 or m == 8 then
			OPEN_MODE = m
			pcall(X.applyOpenMode)
		end
	end
	pcall(X.refreshNeeds)
end

local function inList(list, v)
	for _, x in ipairs(list) do if x == v then return true end end
	return false
end

-- обычный/golden пет (rainbow, dark matter и прочие мутации в крафте не участвуют)
local function kindOf(pet)
	if pet.r or pet.dm or pet.l then return nil end
	return pet.g and "golden" or "normal"
end

-- то же + "rainbow" (rainbow петы нужны только для Dark Matter машины; в Golden/Rainbow крафте они по-прежнему не участвуют)
function DM.kind(pet)
	local k = kindOf(pet)
	if k then return k end
	if pet.r and not pet.g and not pet.dm and not pet.l then return "rainbow" end
	return nil
end

-- можно ли вообще крафтить этого пета в машинах
local function craftable(petId)
	local d = Dir.Pets[petId]
	if not d then return false end
	if d.isPremium or d.isGift then return false end
	if d.rarity == "Event" or d.rarity == "Exclusive" then return false end
	if inList(SKIP_RARITIES, d.rarity) then return false end
	return true
end

-- надетых петов в крафт не берём
local function isEquipped(save, pet)
	local ok, eq = pcall(Library.Shared.HasPetEquipped, save, pet)
	return ok and eq
end

-- самая большая группа одинаковых петов (одинаковые hc/shiny), которую можно положить в машину
local function bestGroup(petId, kind, ownOnly)
	local save = Library.Save.Get()
	if not save then return {}, false end
	local groups, best = {}, nil
	for _, pet in ipairs(save.Pets) do
		if tostring(pet.id) == petId and not used[pet.uid] and DM.kind(pet) == kind and (not HC or pet.hc) and (DM.USE_OWN or farmed[pet.uid])
			and not isEquipped(save, pet) then
			local k = (pet.hc and "hc" or "") .. "|" .. (pet.sh and "sh" or "")
			local g = groups[k]
			if not g then
				g = { hc = pet.hc or false, uids = {} }
				groups[k] = g
			end
			g.uids[#g.uids + 1] = pet.uid
			if not best or #g.uids > #best.uids then best = g end
		end
	end
	if best then return best.uids, best.hc end
	return {}, false
end

local function countOf(petId, kind, ownOnly)
	local uids = bestGroup(petId, kind, ownOnly)
	return #uids
end

local function inBooth(uid)
	local ok, res = pcall(Library.Signal.Invoke, "Is Trading Booth Pet", uid)
	return ok and res
end

local function keepsAPet(chosen)
	local save = Library.Save.Get()
	if not save then return false end
	for _, p in ipairs(save.Pets) do
		if not (table.find(chosen, p.uid) or (not p.hc and HC)) then
			return true
		end
	end
	return false
end

-- сколько ещё нужно ОТКРЫТЬ петов (обычных, либо golden из golden-яиц), чтобы дойти до цели
local function needFor(petId, variant, direct)
	if variant == 1 or (variant == 2 and direct) then return 1 end
	local GP, RP = CRAFT.golden.n, CRAFT.rainbow.n
	if variant == 4 then
		-- Dark Matter: нужно DM.count() rainbow петов; каждый rainbow = RP golden, каждый golden = GP обычных
		local own = not DM.USE_OWN
		local rbNeed = math.max(0, DM.count(HC) - countOf(petId, "rainbow", own))
		local goldNeed4 = math.max(0, rbNeed * RP - countOf(petId, "golden", own))
		if direct then return goldNeed4 end
		return math.max(0, goldNeed4 * GP - countOf(petId, "normal", own))
	end
	if variant == 2 then
		return math.max(0, GP - countOf(petId, "normal"))
	end
	local goldNeed = math.max(0, RP - countOf(petId, "golden"))
	if direct then return goldNeed end
	return math.max(0, goldNeed * GP - countOf(petId, "normal"))
end

-- один крафт. Возвращает "crafted" | "refused" | "wait" | "noremote" | "nomachine", craftInfo
local function craft(petId, what, ownOnly)
	local c = CRAFT[what]
	local uids, hc = bestGroup(petId, c.input, ownOnly)
	if #uids < c.n then return "wait" end

	local remote = state[c.remote]
	if not remoteOk(remote) then
		state[c.remote] = nil
		return "noremote", c
	end

	local chosen = {}
	for _, uid in ipairs(uids) do
		if inBooth(uid) then
			used[uid] = true
		else
			chosen[#chosen + 1] = uid
			if #chosen >= c.n then break end
		end
	end
	if #chosen < c.n or not keepsAPet(chosen) then return "wait" end

	-- машины стоят в первом мире: сначала подходим к машине (если не вышло - пробуем крафт и так)
	local okM, errM = goToMachine(c.machine)
	if not okM then
		return "nomachine", c
	end

	local row
	local okRows, rows = pcall(Library.RebornBalance.MachineRows, Library.Shared[c.odds], hc)
	if okRows and type(rows) == "table" and #rows > 0 then
		for i = #chosen, #rows + 1, -1 do chosen[i] = nil end
		row = rows[#chosen]
	end
	for _, uid in ipairs(chosen) do used[uid] = true end

	local dirPet = Dir.Pets[petId]

	setStatus(string.format("Crafting %s: %s x%d", c.label, dirPet and dirPet.name or petId, #chosen))

	-- снимок инвентаря до крафта: петы, которые появятся после него, считаем нашими (для авто-удаления)
	if not craftSnap then
		local snapNow, sv = {}, Library.Save.Get()
		if sv then
			for _, p in ipairs(sv.Pets) do snapNow[p.uid] = true end
		end
		craftSnap = snapNow
	end
	craftLast = os.clock()

	Library.Variables.UsingMachine = true
	local res = X.timed(15, function() return remote:InvokeServer(chosen) end)
	task.wait(0.5)
	Library.Variables.UsingMachine = false

	-- сейв обновляется не сразу: ждём, пока отданные в машину петы пропадут из инвентаря,
	-- иначе следующий шаг посчитает петов по старому сейву (лишний поход к яйцу / ложный "failed")
	local function gone()
		local sv = Library.Save.Get()
		if not sv then return false end
		local left = {}
		for _, p in ipairs(sv.Pets) do left[p.uid] = true end
		for _, uid in ipairs(chosen) do
			if left[uid] then return false end
		end
		return true
	end
	local tw = os.clock()
	while not gone() and os.clock() - tw < 4 do task.wait(0.2) end

	if (res[1] and res[2]) or gone() then
		logEvent(string.format("Crafted %s: %s x%d", c.label, dirPet and dirPet.name or petId, #chosen))
		return "crafted"
	end
	return "refused"
end

-- что крафтить для цели прямо сейчас.
-- Крафт идёт ПАЧКАМИ: пока не набрано всё, что нужно на следующий уровень целиком, петов только копим (яйца), а в мир с машиной
-- идём один раз и крафтим подряд всё. Раньше скрипт бегал к машине после каждых 6 петов.
local function tryCraft(t)
	if t.variant == 1 then return "wait" end
	local GP, RP = CRAFT.golden.n, CRAFT.rainbow.n
	if t.variant == 4 then
		-- Dark Matter: 1) хватает rainbow -> кладём в машину  2) хватает golden на все недостающие rainbow -> крафтим их подряд
		-- 3) хватает обычных на все недостающие golden -> крафтим их подряд
		local s0 = DM.convert(t.petId)
		if s0 ~= "wait" then return s0 end
		local own = not DM.USE_OWN
		local rbNeed = math.max(0, DM.count(HC) - countOf(t.petId, "rainbow", own))
		if rbNeed == 0 then return "wait" end
		local goldNeed = math.max(0, rbNeed * RP - countOf(t.petId, "golden", own))
		if goldNeed == 0 then
			return craft(t.petId, "rainbow", own)
		end
		if not t.direct and countOf(t.petId, "normal", own) >= goldNeed * GP then
			return craft(t.petId, "golden", own)
		end
		return "wait"
	end
	if t.variant == 2 then
		if t.direct then return "wait" end
		return craft(t.petId, "golden")
	end
	-- rainbow: golden хватает -> rainbow, иначе копим обычных на все недостающие golden и крафтим их подряд
	local goldNeed = math.max(0, RP - countOf(t.petId, "golden"))
	if goldNeed == 0 then
		return craft(t.petId, "rainbow")
	end
	if not t.direct and countOf(t.petId, "normal") >= goldNeed * GP then
		return craft(t.petId, "golden")
	end
	return "wait"
end

-- ===== удаление ненужных петов (только выпавших из яиц в этом запуске) =====
farmed = {}                       -- (объявлена выше, у local used)
local snapUids, snapEgg, snapTries = nil, nil, 0
local deletedTotal = 0
local lastFlushAt = 0

local collectableAll = {}         -- "id-вариант" -> true для всех петов индекса
for _, p in ipairs(Library.Shared.GetAllCollectablePets()) do
	local v = p.isGolden and 2 or (p.isRainbow and 3 or (p.isDarkMatter and 4 or 1))
	collectableAll[tostring(p.petId) .. "-" .. v] = true
end

local function snapshotPets()
	local s = {}
	local save = Library.Save.Get()
	if save then
		for _, pet in ipairs(save.Pets) do s[pet.uid] = true end
	end
	return s
end

-- после открытия яйца: новые uid, которых не было до покупки и которые реально есть в дропе этого яйца
-- если новых петов ещё нет (сейв не успел обновиться) - снимок сохраняется, проверим ещё раз (до 3 раз)
local function harvest()
	if not snapUids then return end
	local save = Library.Save.Get()
	local egg = Dir.Eggs[snapEgg]
	local drops = egg and resolveDrops(egg)
	local found = 0
	if save and drops then
		local ids = {}
		for _, d in ipairs(drops) do ids[tostring(d[1])] = true end
		local goldenEgg = egg.isGolden and true or false
		for _, pet in ipairs(save.Pets) do
			if not snapUids[pet.uid] and ids[tostring(pet.id)]
				and (pet.g and true or false) == goldenEgg and not pet.r and not pet.dm then
				if not farmed[pet.uid] then found += 1 end
				farmed[pet.uid] = true
			end
		end
	end
	snapTries += 1
	if found > 0 or snapTries >= (WAIT_EGG_ANIMATION and 3 or 12) or not (save and drops) then
		snapUids, snapTries = nil, 0
	end
end

-- после крафта: новые golden/rainbow петы (результат крафта) добавляем в список "наших" петов, чтобы удалить их, когда они засчитаны в индекс
local function harvestCrafts()
	if not craftSnap then return end
	local save = Library.Save.Get()
	if save then
		for _, pet in ipairs(save.Pets) do
			if not craftSnap[pet.uid] and (pet.g or pet.r) and not pet.dm then
				farmed[pet.uid] = true
			end
		end
	end
	if os.clock() - craftLast > 15 then craftSnap = nil end
end

-- ===== Dark Matter =====
-- Машина стоит в мире Tech. В неё кладутся N одинаковых RAINBOW петов (N = DM.count(): ползунок в GUI, максимум = сколько
-- разрешает игра). Пока они "варятся" (1 пет ~ неделя, максимум петов ~ 30 минут) скрипт фармит дальше; когда таймер вышел -
-- возвращается в Tech и забирает петов (Redeem All). Remote-ы: "Convert To Dark Matter", "Redeem All Dark Matter Pets",
-- "Redeem Dark Matter Pet" - ищутся автоматически, если не нашлись - вызываются через Library.Network.

-- сколько петов максимум можно положить (строки в настройках машины)
function DM.maxPets(hc)
	local key = hc and "hc" or "n"
	local c = DM.cache[key]
	if c and os.clock() - c.t < 10 then return c.n end
	local n = 6
	local ok, rows = pcall(Library.RebornBalance.MachineRows, Library.Shared.DarkMatterMachineSettings, hc and true or nil)
	if ok and type(rows) == "table" and #rows > 0 then n = #rows end
	DM.cache[key] = { t = os.clock(), n = n }
	return n
end

-- сколько петов кладём в этот раз: DM.PETS (из GUI), но не больше максимума игры; 0 = максимум
function DM.count(hc)
	local mx = DM.maxPets(hc)
	local n = tonumber(DM.PETS) or 0
	if n <= 0 then return mx end
	return math.max(1, math.min(math.floor(n), mx))
end

function DM.fmt(sec)
	sec = math.max(0, math.floor(sec or 0))
	local ok, s = pcall(Library.Functions.TimeString, sec)
	if ok and type(s) == "string" then return s end
	return string.format("%d:%02d:%02d", sec // 3600, sec % 3600 // 60, sec % 60)
end

-- ----- очередь машины (save.DarkMatterQueue: слот -> { petId, readyTime, hardcore }) -----
function DM.queue()
	local save = Library.Save.Get()
	local q = save and save.DarkMatterQueue
	return type(q) == "table" and q or {}
end

-- подпись слота очереди: пет + время готовности. Не зависит от номера слота (он может сдвинуться после выдачи соседнего)
function DM.sig(q)
	return tostring(q.petId) .. "|" .. tostring(q.readyTime)
end

-- слот положил этот скрипт? (всё, что лежало в машине до запуска или положено руками - ТВОЁ: забираем, но не удаляем)
function DM.mine(q)
	return state.dmOurs[DM.sig(q)] == true
end

function DM.queueCount()
	local n = 0
	for _ in pairs(DM.queue()) do n += 1 end
	return n
end

function DM.queuedIds()
	local ids = {}
	for _, q in pairs(DM.queue()) do
		if type(q) == "table" and q.petId ~= nil then ids[tostring(q.petId)] = true end
	end
	return ids
end

-- все слоты заняты (если игра не говорит, сколько слотов, считаем что свободно - сервер сам откажет)
function DM.full()
	if (DM.fullUntil or 0) > os.clock() then return true end
	local save = Library.Save.Get()
	local slots = save and save.DarkMatterSlots
	if type(slots) == "number" and slots > 0 then
		return DM.queueCount() >= slots
	end
	return false
end

-- есть куда положить петов: свободный слот ИЛИ готовый слот (его заберём, когда придём к машине класть новых)
function DM.hasRoom()
	if (DM.fullUntil or 0) > os.clock() then return false end
	local save = Library.Save.Get()
	local slots = save and save.DarkMatterSlots
	if type(slots) == "number" and slots > 0 then
		return DM.queueCount() - #DM.readySlots() < slots
	end
	return true
end

-- серверное время (как в игре: Get OSTime + прошедшее время клиента)
function DM.now()
	if not DM.t0 then
		-- сразу берём локальное время, а серверное запрашиваем в фоне, чтобы GUI не зависал на запросе
		DM.t0, DM.c0 = os.time(), os.clock()
		task.spawn(function()
			local ok, t = pcall(Library.Network.Invoke, "Get OSTime")
			if ok and tonumber(t) then
				DM.t0, DM.c0 = tonumber(t), os.clock()
			end
		end)
	end
	return DM.t0 + (os.clock() - DM.c0)
end

function DM.readySlots()
	local list, now = {}, DM.now()
	for slot, q in pairs(DM.queue()) do
		if type(q) == "table" and (tonumber(q.readyTime) or math.huge) - now <= 1 then list[#list + 1] = slot end
	end
	return list
end

-- сколько секунд до ближайшего готового пета (nil = очередь пуста)
function DM.nextLeft()
	local best, now = nil, DM.now()
	for _, q in pairs(DM.queue()) do
		if type(q) == "table" and tonumber(q.readyTime) then
			local left = q.readyTime - now
			if not best or left < best then best = left end
		end
	end
	return best
end

function DM.ready()
	return (DM.collectFailUntil or 0) < os.clock() and #DM.readySlots() > 0
end

-- то же, но не чаще раза в 5 сек (для проверки внутри цикла фарма)
-- (больше не используется: раньше скрипт бросал яйца и бежал в Tech, как только пет доварился.
-- Теперь готовых петов забираем только когда и так стоим у машины - пришли класть новых rainbow)
function DM.due() return false end

-- сколько rainbow нужно держать для Dark Matter этого пета (0 = не нужно)
function DM.wanted(id, owned)
	if not DM.ENABLED then return 0 end
	if DM.focusId ~= id and DM.parkedId ~= id then return 0 end -- копим запас только для пета, которого сейчас делаем (остальные не копим)
	local k = id .. "-4"
	if not collectableAll[k] or owned[k] then return 0 end
	if DM.queuedIds()[id] then return 0 end
	if not craftable(id) then return 0 end
	return DM.count(HC)
end

-- ----- вызовы сервера -----
function DM.ensureRemotes()
	if remoteOk(state.dmConvRemote) and remoteOk(state.dmRedeemAllRemote) then return end
	if os.clock() - (DM.lastResolve or -1e9) < 60 then return end
	DM.lastResolve = os.clock()
	pcall(X.refreshNeeds)
	pcall(autoRemotes)
end

-- remote из state[field] (найденный автопоиском), иначе напрямую через Library.Network. Возвращает table.pack(pcall-результат)
function DM.invoke(name, field, ...)
	local args = table.pack(...)
	local r = state[field]
	if remoteOk(r) then
		return X.timed(15, function() return r:InvokeServer(table.unpack(args, 1, args.n)) end)
	end
	state[field] = nil
	return X.timed(15, Library.Network.Invoke, name, table.unpack(args, 1, args.n))
end

-- положить DM.count() rainbow петов в машину. "wait" = ещё не хватает петов | "queued" | "refused" | "nomachine"
function DM.convert(petId)
	if (DM.convertFailUntil or 0) > os.clock() then return "wait" end
	local uids, hc = bestGroup(petId, "rainbow", not DM.USE_OWN)
	local n = DM.count(hc)
	if #uids < n or not DM.hasRoom() then return "wait" end

	local chosen = {}
	for _, uid in ipairs(uids) do
		if inBooth(uid) then
			used[uid] = true
		else
			chosen[#chosen + 1] = uid
			if #chosen >= n then break end
		end
	end
	if #chosen < n or not keepsAPet(chosen) then return "wait" end

	DM.ensureRemotes()
	local okM, errM = goToMachine("darkmatter")
	if not okM then
		warn("[IndexFarm] Dark Matter: не дошёл до машины: " .. tostring(errM))
		return "nomachine"
	end
	-- мы у машины: сначала забираем готовых (освобождаем слоты), потом кладём новых
	if DM.ready() then
		DM.collect()
		task.wait(0.5)
	end
	if DM.full() then
		setStatus("Dark Matter: no free slot in the machine")
		return "wait"
	end
	for _, uid in ipairs(chosen) do used[uid] = true end

	local dirPet = Dir.Pets[petId]
	local okR, rows = pcall(Library.RebornBalance.MachineRows, Library.Shared.DarkMatterMachineSettings, hc and true or nil)
	local row = okR and type(rows) == "table" and rows[math.min(#chosen, #rows)] or nil
	setStatus(string.format("Dark Matter: %s x%d%s", dirPet and dirPet.name or petId, #chosen,
		(row and row.waitTime) and (" (" .. DM.fmt(row.waitTime) .. ")") or ""))

	local before = DM.queueCount()
	local beforeSigs = {}
	for _, q in pairs(DM.queue()) do
		if type(q) == "table" then beforeSigs[DM.sig(q)] = true end
	end
	local res = DM.invoke("Convert To Dark Matter", "dmConvRemote", chosen)
	local okC = res[1] and res[2] and true or false
	-- сейв обновляется не сразу: смотрим, появился ли слот в очереди
	local t0 = os.clock()
	while DM.queueCount() <= before and os.clock() - t0 < 3 do task.wait(0.25) end
	if DM.queueCount() > before then
		for _, q in pairs(DM.queue()) do
			if type(q) == "table" and not beforeSigs[DM.sig(q)] then state.dmOurs[DM.sig(q)] = true end -- новый слот = наш
		end
		DM.convertFails = 0
		if DM.parkedId == petId then DM.parkedId = nil end
		logEvent(string.format("Dark Matter: %s x%d put into the machine%s", dirPet and dirPet.name or petId, #chosen,
			(row and row.waitTime) and (" (" .. DM.fmt(row.waitTime) .. ")") or ""))
		return "queued"
	end
	DM.convertFails = (DM.convertFails or 0) + 1
	DM.convertFailUntil = os.clock() + DM.FAIL_COOLDOWN
	if not okC and tostring(res[3] or ""):lower():find("slot", 1, true) then DM.fullUntil = os.clock() + 300 end
	warn("[IndexFarm] Dark Matter: машина отказала: " .. tostring(res[1] and res[3] or res[2]))
	return "refused"
end

-- забрать готовых петов. true = очередь уменьшилась.
-- ТВОИ петы (лежали в машине до запуска скрипта или положены руками) забираются, но в список на удаление НЕ попадают никогда.
-- Если среди готовых есть и твои, и наши - забираем по одному слоту (так точно видно, какой пет откуда пришёл).
function DM.collect()
	if not (state.active and state.running) then return false end
	local ready = DM.readySlots()
	if #ready == 0 then return false end

	local function fail(msg)
		DM.collectFails = (DM.collectFails or 0) + 1
		DM.collectFailUntil = os.clock() + DM.FAIL_COOLDOWN
		warn("[IndexFarm] Dark Matter: " .. msg)
		return false
	end

	local okM, errM = goToMachine("darkmatter")
	if not okM then return fail("не дошёл до машины: " .. tostring(errM)) end
	DM.ensureRemotes()

	-- готовые слоты: чьи они (подписи, а не номера слотов)
	local queue = DM.queue()
	local todo, ourIds, foreignIds, foreignN = {}, {}, {}, 0
	for _, slot in ipairs(ready) do
		local q = queue[slot]
		if type(q) == "table" then
			local mine, id = DM.mine(q), tostring(q.petId)
			todo[#todo + 1] = { sig = DM.sig(q), mine = mine, id = id }
			if mine then
				ourIds[id] = true
			else
				foreignIds[id] = true
				foreignN += 1
			end
		end
	end
	setStatus("Collecting Dark Matter pets: " .. #ready .. " ready" .. (foreignN > 0 and (" (" .. foreignN .. " yours - will be kept)") or ""))

	local before = DM.queueCount()
	local function shrunk(sec, from)
		local t0 = os.clock()
		while DM.queueCount() >= from and os.clock() - t0 < sec do task.wait(0.25) end
		return DM.queueCount() < from
	end
	local function newDM(snap)
		local save, list = Library.Save.Get(), {}
		if save then
			for _, pet in ipairs(save.Pets) do
				if pet.dm and not snap[pet.uid] then list[#list + 1] = pet end
			end
		end
		return list
	end

	if foreignN == 0 then
		-- всё готовое положил скрипт: Redeem All, новые Dark Matter петы потом пойдут в список на удаление
		local snap = snapshotPets()
		DM.invoke("Redeem All Dark Matter Pets", "dmRedeemAllRemote")
		local done = shrunk(3, before)
		if not done then
			for _, slot in ipairs(ready) do
				DM.invoke("Redeem Dark Matter Pet", "dmRedeemRemote", slot)
				task.wait(0.3)
			end
			done = shrunk(3, before)
		end
		if not done then return fail("сервер не отдал петов (возможно, ещё не готовы)") end
		DM.claims[#DM.claims + 1] = { snap = snap, at = os.clock() }
	else
		-- есть твои петы: по одному слоту, с точным учётом, откуда какой пет
		local okAny = false
		for _, item in ipairs(todo) do
			local slot
			for s2, q2 in pairs(DM.queue()) do
				if type(q2) == "table" and DM.sig(q2) == item.sig then slot = s2 break end
			end
			if slot ~= nil then
				local snap, nb = snapshotPets(), DM.queueCount()
				DM.invoke("Redeem Dark Matter Pet", "dmRedeemRemote", slot)
				if shrunk(3, nb) then
					okAny = true
					if item.mine then
						-- ждём, пока пет появится в инвентаре (сейв обновляется не сразу), и помечаем только его
						local list, t0 = {}, os.clock()
						repeat
							list = newDM(snap)
							if #list == 0 then task.wait(0.25) end
						until #list > 0 or os.clock() - t0 > 4
						if #list > 0 then
							for _, pet in ipairs(list) do farmed[pet.uid] = true end
						elseif not foreignIds[item.id] then
							DM.claims[#DM.claims + 1] = { snap = snap, ids = { [item.id] = true }, at = os.clock() }
						end
					end
				end
				task.wait(0.3)
			end
		end
		if not okAny then
			-- по одному не вышло: Redeem All, но в список на удаление идут только те, чей id НЕ совпадает ни с одним твоим готовым петом
			local snap = snapshotPets()
			DM.invoke("Redeem All Dark Matter Pets", "dmRedeemAllRemote")
			if not shrunk(3, before) then return fail("сервер не отдал петов (возможно, ещё не готовы)") end
			local ids = {}
			for id in pairs(ourIds) do
				if not foreignIds[id] then ids[id] = true end
			end
			DM.claims[#DM.claims + 1] = { snap = snap, ids = ids, at = os.clock() }
		end
	end
	DM.collectFails = 0
	logEvent("Dark Matter: collected " .. #todo .. " from the machine")
	task.wait(0.5)
	return true
end

-- ждём таймер машины, когда делать больше нечего. "collected" | "empty" | "failed" | "stopped"
function DM.waitAndCollect()
	DM.collectFails = 0
	while state.active and state.running do
		if isMoving() then stop("you moved the character") return "stopped" end
		if DM.queueCount() == 0 then return "empty" end
		local ready = #DM.readySlots() > 0
		if ready and (DM.collectFailUntil or 0) <= os.clock() then
			if DM.collect() then return "collected" end
			if (DM.collectFails or 0) >= 5 then
				setStatus("Dark Matter: could not collect the pets (see the console)")
				return "failed"
			end
		elseif ready then
			setStatus("Dark Matter: retrying to collect soon")
			task.wait(2)
		else
			setStatus("Waiting for Dark Matter: " .. DM.fmt(DM.nextLeft() or 0) .. " left")
			task.wait(1)
		end
	end
	return "stopped"
end

-- новые Dark Matter петы после Redeem -> в список "наших" (удалятся, когда будут засчитаны в индекс; см. DM.DELETE).
-- Каждая запись DM.claims смотрит 30 сек: какие новые dm петы (ещё не бывшие в снимке) считать нашими (ids = только эти id)
function DM.harvest()
	if #DM.claims == 0 then return end
	local save = Library.Save.Get()
	for i = #DM.claims, 1, -1 do
		local c = DM.claims[i]
		if save then
			for _, pet in ipairs(save.Pets) do
				if pet.dm and not c.snap[pet.uid] and (not c.ids or c.ids[tostring(pet.id)]) then farmed[pet.uid] = true end
			end
		end
		if os.clock() - c.at > 30 then table.remove(DM.claims, i) end
	end
end

-- строка статуса для GUI
state.dmInfo = function()
	local n = DM.queueCount()
	local save = Library.Save.Get()
	local slots = save and save.DarkMatterSlots
	local txt = "Dark Matter: queue " .. n .. ((type(slots) == "number" and slots > 0) and ("/" .. slots) or "")
	if n > 0 then
		local ready = #DM.readySlots()
		if ready > 0 then
			txt = txt .. ", " .. ready .. " ready"
		else
			txt = txt .. ", next in " .. DM.fmt(DM.nextLeft() or 0)
		end
	end
	return txt
end
-- список петов в машине для GUI: { name, left (сек), text (время строкой), mine (положил скрипт), ready }
state.dmList = function()
	local out, now = {}, DM.now()
	for _, q in pairs(DM.queue()) do
		if type(q) == "table" then
			local d = Dir.Pets[tostring(q.petId)]
			local left = (tonumber(q.readyTime) or now) - now
			out[#out + 1] = {
				name = d and d.name or tostring(q.petId), left = left, text = DM.fmt(left),
				mine = DM.mine(q), ready = left <= 1, hc = q.hardcore and true or false,
			}
		end
	end
	table.sort(out, function(a, b) return a.left < b.left end)
	return out
end
-- план для GUI: что делаем сейчас (с шагами), кого собираем дальше, последние события
state.plan = function()
	local out = { queue = state.planQueue or {}, log = {} }
	local t = state.curTarget
	if t and state.running then
		local cur = { name = t.name, variant = VARIANT_EN[t.variant] or "?", egg = t.egg, chance = t.chance, steps = {} }
		if t.variant == 4 then
			local own, RP, GP = not DM.USE_OWN, CRAFT.rainbow.n, CRAFT.golden.n
			local function cnt(kind)
				local okC, n = pcall(countOf, t.petId, kind, own)
				return okC and n or 0
			end
			local okN, rbN = pcall(DM.count, HC)
			if not okN then rbN = 0 end
			local rb, gd, nm = cnt("rainbow"), cnt("golden"), cnt("normal")
			cur.steps[#cur.steps + 1] = string.format("Rainbow %d/%d", math.min(rb, rbN), rbN)
			local rbMiss = math.max(0, rbN - rb)
			if rbMiss > 0 then
				local gNeed = rbMiss * RP
				cur.steps[#cur.steps + 1] = string.format("Golden %d/%d", math.min(gd, gNeed), gNeed)
				local gMiss = math.max(0, gNeed - gd)
				if gMiss > 0 and not t.direct then
					cur.steps[#cur.steps + 1] = string.format("Normal %d/%d", math.min(nm, gMiss * GP), gMiss * GP)
				end
			end
		else
			cur.steps[1] = "Need " .. tostring(t.need) .. " more"
		end
		out.current = cur
	end
	for i = math.max(1, #state.log - 9), #state.log do
		local e = state.log[i]
		out.log[#out.log + 1] = { text = e.text, count = e.count, at = e.at }
	end
	return out
end
pcall(function() state.dmMax = DM.maxPets(false) end) -- GUI берёт отсюда максимум для ползунка

local function pendingVariant(id, v, owned)
	return inList(VARIANTS, v) and collectableAll[id .. "-" .. v] and not owned[id .. "-" .. v]
end

-- сколько копий нужно держать для крафта (nil = пет для крафта не нужен)
local function capFor(id, kind, owned)
	local dmN = DM.wanted(id, owned) -- сколько rainbow нужно для Dark Matter этого пета (0 = не нужно)
	local GP, RP = CRAFT.golden.n, CRAFT.rainbow.n
	if kind == "normal" then
		if dmN > 0 then return RP * GP * dmN + KEEP_EXTRA_COPIES end
		if pendingVariant(id, 3, owned) then return RP * GP + KEEP_EXTRA_COPIES end
		if pendingVariant(id, 2, owned) then return GP + KEEP_EXTRA_COPIES end
	elseif kind == "golden" then
		if dmN > 0 then return RP * dmN + KEEP_EXTRA_COPIES end
		if pendingVariant(id, 3, owned) then return RP + KEEP_EXTRA_COPIES end
	elseif kind == "rainbow" then
		if dmN > 0 then return dmN + KEEP_EXTRA_COPIES end
	end
	return nil
end

-- nil = можно удалить; "need" = нужен для крафта (удаляем только излишек); иначе причина, почему оставляем
local function keepReason(pet, save, owned)
	local id = tostring(pet.id)
	local d = Dir.Pets[id]
	if not d then return "нет в Directory" end
	if pet.l then return "locked" end
	if d.huge or d.titanic then return "huge/titanic" end
	if d.isPremium or d.isGift or pet.merchData or d.rarity == "Event" or d.rarity == "Exclusive" then return "ценный" end
	if tostring(d.rarity or ""):lower():find("mythic", 1, true) then return "Mythic (всегда оставляем)" end
	if inList(KEEP_RARITIES, d.rarity) then return "редкость " .. tostring(d.rarity) end
	local petType = pet.dm and "Dark Matter" or pet.r and "Rainbow" or pet.g and "Golden" or "Normal"
	if X.keepTypes and X.keepTypes[petType] then return "тип " .. petType end
	if X.nameHit(X.keepNames, d.name) then return "в списке по имени" end
	if pet.dm and not (DM.DELETE and farmed[pet.uid]) then return "мутация" end
	if KEEP_SHINY and pet.sh then return "shiny" end
	local okEq, eq = pcall(Library.Shared.HasPetEquipped, save, pet)
	if okEq and eq then return "надет" end
	if inBooth(pet.uid) then return "trading booth" end

	if pet.dm then
		-- Dark Matter, который скрипт забрал из машины: можно удалять, когда он уже засчитан в индекс
		if owned[id .. "-4"] or not collectableAll[id .. "-4"] then return nil end
		return "ещё нет в индексе"
	end

	local kind = kindOf(pet)
	local variant
	if pet.r then
		variant = 3
	elseif kind == "golden" then
		variant = 2
	elseif kind == "normal" then
		variant = 1
	else
		return "мутация"
	end
	-- пет ещё не засчитан в индекс - оставляем; как только засчитан (и не нужен для крафта) - можно удалять
	if collectableAll[id .. "-" .. variant] and not owned[id .. "-" .. variant] then
		return "ещё нет в индексе"
	end
	local pk = DM.kind(pet) -- в том числе "rainbow": такие петы нужны для Dark Matter
	if pk and craftable(id) and capFor(id, pk, owned) then return "need" end
	return nil
end

-- сколько uid из chunk реально исчезло из инвентаря (ждём обновления сейва до 3 сек)
local function removedCount(chunk)
	local n = 0
	local t0 = os.clock()
	repeat
		task.wait(0.25)
		local save = Library.Save.Get()
		n = 0
		if save then
			local present = {}
			for _, pet in ipairs(save.Pets) do present[pet.uid] = true end
			for _, u in ipairs(chunk) do
				if not present[u] then n += 1 end
			end
		end
	until n == #chunk or os.clock() - t0 > 3
	return n
end

local function sendDelete(chunk)
	local res
	if remoteOk(state.deleteRemote) then
		res = X.timed(15, function() return state.deleteRemote:InvokeServer(chunk) end)
	else
		res = X.timed(15, Library.Network.Invoke, "Delete Several Pets", chunk)
	end
	local n = removedCount(chunk)
	return n
end

local function flushDeletes(force)
	if not force and os.clock() - lastFlushAt < FLUSH_INTERVAL then return end
	lastFlushAt = os.clock()
	harvestCrafts()
	DM.harvest()
	if not DELETE_JUNK then return end
	local save = Library.Save.Get()
	if not (save and next(farmed)) then return end

	-- Remote удаления не пойман и прямой вызов уже не сработал: ждём ручное удаление, фарм не блокируем
	if not remoteOk(state.deleteRemote) and state.deleteDirectFailed and not DRY_RUN then
		if os.clock() - state.deleteHintAt > 60 then
			state.deleteHintAt = os.clock()
			helpNotify("Auto-delete needs the delete remote: manually delete ONE unneeded pet (Inventory > Trash > select > Delete > confirm). The farm keeps running.", 10)
		end
		return
	end

	local owned = {}
	for _, k in ipairs(save.Collection) do owned[k] = true end

	local present, counts = {}, {}
	for _, pet in ipairs(save.Pets) do
		present[pet.uid] = true
		local k = DM.kind(pet)
		if k then
			local ck = tostring(pet.id) .. "|" .. k
			counts[ck] = (counts[ck] or 0) + 1
		end
	end
	for uid in pairs(farmed) do
		if not present[uid] then farmed[uid] = nil end
	end

	local del, needGroups = {}, {}
	for _, pet in ipairs(save.Pets) do
		if farmed[pet.uid] then
			local r = keepReason(pet, save, owned)
			if r == nil then
				del[#del + 1] = pet
			elseif r == "need" then
				local k = tostring(pet.id) .. "|" .. DM.kind(pet)
				needGroups[k] = needGroups[k] or {}
				table.insert(needGroups[k], pet)
			end
		end
	end
	-- излишек сверх нужного для крафта (из выбитых скриптом)
	for k, list in pairs(needGroups) do
		local id, kind = k:match("^(.-)|(.+)$")
		local cap = capFor(id, kind, owned)
		local excess = cap and ((counts[k] or 0) - cap) or 0
		local delN = math.max(0, math.min(excess, #list))
		for i = 1, delN do del[#del + 1] = list[i] end
	end

	if #del == 0 or (#del < DELETE_BATCH and not force) then return end

	-- защиты
	if #del > DELETE_MAX then
		for i = #del, DELETE_MAX + 1, -1 do del[i] = nil end
	end
	if #save.Pets - #del < MIN_PETS_LEFT then
		return
	end

	local uids = {}
	for i, pet in ipairs(del) do uids[i] = pet.uid end

	if DRY_RUN then
		for _, u in ipairs(uids) do farmed[u] = nil end
		return
	end

	local removedTotal = 0
	for i = 1, #uids, 25 do
		local chunk = table.move(uids, i, math.min(i + 24, #uids), 1, {})
		local n = sendDelete(chunk)

		if n == 0 and not remoteOk(state.deleteRemote) then
			-- прямой вызов не сработал: ждём ручное удаление (хук поймает Remote), uid остаются в списке
			state.deleteDirectFailed = true
			state.deleteHintAt = os.clock()
			helpNotify("Auto-delete needs the delete remote: manually delete ONE unneeded pet (Inventory > Trash > select > Delete > confirm). The farm keeps running.", 10)
			break
		end

		if n == 0 then
			-- Remote есть, но ничего не удалилось: не долбим его, пока не поймаем заново
			state.deleteRemote = nil
			state.deleteDirectFailed = true
			state.deleteHintAt = os.clock()
			helpNotify("The delete remote deleted nothing and was reset: manually delete ONE unneeded pet to learn it again.", 10)
			break
		end

		removedTotal += n
		for _, u in ipairs(chunk) do farmed[u] = nil end
		task.wait(0.3)
	end
	deletedTotal += removedTotal
end

-- ===== место в инвентаре =====
-- свободные слоты (nil = игра не отдала лимит, тогда не проверяем)
function X.freeSlots()
	local save = Library.Save.Get()
	local max = save and tonumber(save.MaxSlots)
	if not max then return nil end
	state.invText = #save.Pets .. "/" .. max
	return max - #save.Pets
end

-- хватает ли места под открытие; если нет - сначала удаляем ненужных (по обычным правилам удаления)
function X.hasRoom(mode)
	local need = mode + (X.minFree or 5)
	local free = X.freeSlots()
	if not free or free >= need then return true end
	setStatus("Inventory almost full (" .. state.invText .. "), cleaning up")
	for _ = 1, 5 do
		local before = free
		harvest()
		flushDeletes(true)
		free = X.freeSlots()
		if not free or free >= need then return true end
		if free <= before then break end -- удалять больше нечего
	end
	return free >= mode -- запаса нет, но само открытие ещё влезает только если мест >= mode
end

-- ===== поиск целей =====
local function buildCandidates(variant, wantBroke)
	local save = Library.Save.Get()
	if not (save and save.Collection) then return {} end
	-- Dark Matter цели: только если функция включена и в очереди машины есть свободный слот
	if variant == 4 and not (DM.ENABLED and DM.hasRoom()) then return {} end
	local dmQ = (variant == 4) and DM.queuedIds() or {}

	local owned = {}
	for _, k in ipairs(save.Collection) do owned[k] = true end

	local collectable = {}
	for _, p in ipairs(Library.Shared.GetAllCollectablePets()) do
		local v = p.isGolden and 2 or (p.isRainbow and 3 or (p.isDarkMatter and 4 or 1))
		if v == variant then collectable[tostring(p.petId)] = true end
	end

	local needCache = {}
	local function need(petId, direct)
		local k = petId .. (direct and "|d" or "|n")
		if needCache[k] == nil then needCache[k] = needFor(petId, variant, direct) end
		return needCache[k]
	end

	local best = {}
	for eggName, egg in pairs(Dir.Eggs) do
		local direct = egg.isGolden and true or false
		local route = (variant == 1 and not direct) or (variant >= 2 and (not direct or USE_GOLDEN_EGGS))
		local area = egg.area and Dir.Areas[egg.area]
		if route and area and not area.hidden
			and not isCooling("egg:" .. eggName)
			and Library.RebornLock.AreaOpen(egg.area)
			and Library.WorldCmds.HasAccess(area.world)
			and Library.WorldCmds.HasArea(egg.area)
			and Library.WorldCmds.HasTeleport(egg.area)
			and eggUnlocked(eggName, save) then

			local cost = eggCost(egg)
			local drops = resolveDrops(egg)
			local have = getCurrency(egg.currency)
			local afford = have >= cost
			-- фильтр "не покупать дорогие яйца": цена яйца не больше N % от монет этого мира
			local priceOk = X.MaxPricePct >= 100 or cost <= have * X.MaxPricePct / 100
			if drops then
				local total = 0
				for _, d in ipairs(drops) do total += d[2] end

				if total > 0 then
					for _, d in ipairs(drops) do
						local petId, weight = tostring(d[1]), d[2]
						local key = petId .. "-" .. variant
						if weight > 0 and not (d[3] and not HC)
							and collectable[petId] and not owned[key] and not isCooling(key) and not dmQ[petId]
							and not state.skippedKeys[key]
							and (variant ~= 4 or X.dmAllowed(petId))
							and (variant == 1 or (variant == 2 and direct) or craftable(petId)) then

							local n = need(petId, direct)
							local chance = weight / total
							local score = (n == 0) and 0 or (n / chance)
							local cur = best[petId]
							local pd = Dir.Pets[petId]
							local rarityOk = X.allowed == nil or (pd ~= nil and X.allowed[pd.rarity] == true)
							if rarityOk and not X.skipped(petId, egg.area) and (n == 0 or (priceOk and (afford or wantBroke))) and chance * 100 >= MIN_CHANCE and chance * 100 <= X.MaxChance
								and score <= (X.relax and math.max(MAX_EXPECTED_OPENS, X.RELAX_OPENS) or MAX_EXPECTED_OPENS)
								and (not cur or X.eggBetter(score, cost, cur.score, cur.cost, eggName, cur.egg)) then
								best[petId] = {
									petId = petId, key = key, variant = variant,
									name = Dir.Pets[petId] and Dir.Pets[petId].name or petId,
									egg = eggName, area = egg.area, direct = direct,
									chance = chance, cost = cost, currency = egg.currency,
									need = n, score = score, broke = (n > 0 and not afford) or nil,
								}
							end
						end
					end
				end
			end
		end
	end

	local list = {}
	for _, v in pairs(best) do list[#list + 1] = v end
	table.sort(list, function(a, b)
		if a.score ~= b.score then return a.score < b.score end
		if a.cost ~= b.cost then return a.cost < b.cost end
		return a.petId < b.petId
	end)
	return list
end

-- все варианты сразу: выбираем самую выгодную цель среди обычных / Golden / Rainbow
local function buildAllCandidates(wantBroke)
	local all = {}
	local vs = table.clone(VARIANTS)
	if DM.ENABLED then vs[#vs + 1] = 4 end
	for _, v in ipairs(vs) do
		for _, c in ipairs(buildCandidates(v, wantBroke)) do all[#all + 1] = c end
	end
	table.sort(all, function(a, b)
		if a.score ~= b.score then return a.score < b.score end
		if a.variant ~= b.variant then return a.variant > b.variant end -- при равенстве: сначала rainbow/golden
		if a.cost ~= b.cost then return a.cost < b.cost end
		return a.key < b.key
	end)
	return all
end

-- штраф за дорогу: цели рядом (то же яйцо / та же область / тот же мир) выгоднее, чтобы не телепортироваться часто
local function applyTravel(list)
	local curWorld = state.lastWorld
	if not curWorld then
		local ok, w = pcall(Library.WorldCmds.Get)
		curWorld = ok and w or nil
	end
	for _, c in ipairs(list) do
		local cost = 0
		if X.Priority ~= "order" and c.need > 0 and c.egg ~= state.lastEgg then
			local world = Dir.Areas[c.area] and Dir.Areas[c.area].world
			if state.lastArea and c.area == state.lastArea then
				cost = 2
			elseif curWorld and world == curWorld then
				cost = TRAVEL_COST_AREA
			else
				cost = TRAVEL_COST_WORLD
			end
		end
		c.rank = X.base(c) + cost
	end
	table.sort(list, function(a, b)
		if a.rank ~= b.rank then return a.rank < b.rank end
		if a.score ~= b.score then return a.score < b.score end
		if a.variant ~= b.variant then return a.variant > b.variant end
		if a.cost ~= b.cost then return a.cost < b.cost end
		return a.key < b.key
	end)
end

-- ===== телепорт к яйцу =====
local function goTo(t)
	state.atMachine = nil
	setStatus("Teleporting to " .. tostring(t.area) .. " (egg: " .. tostring(t.egg) .. ")")
	-- уже стоим в этой области (соседнее яйцо) - заново в область не телепортируемся, просто подходим к яйцу
	local sameSpot = state.lastArea == t.area and Library.WorldCmds.GetMap() ~= nil and player.Character ~= nil
	if not sameSpot then
		local okT, errT = safeTeleport(t.area)
		if not okT then return false, errT end
	end
	state.lastArea = t.area
	state.lastWorld = Dir.Areas[t.area] and Dir.Areas[t.area].world

	local char = player.Character or player.CharacterAdded:Wait()
	local root = char:WaitForChild("HumanoidRootPart")

	-- все яйца карты: у модели яйца атрибут ID, внутри Center (как в оригинальном Eggs.lua)
	local function scanEggs()
		local map = Library.WorldCmds.GetMap()
		local found = {}
		if not map then return found end
		local eggsFolder = map:FindFirstChild("Eggs") or map
		for _, d in ipairs(eggsFolder:GetDescendants()) do
			local id = d:GetAttribute("ID")
			if id and Dir.Eggs[id] then
				local c = d:FindFirstChild("Center")
				if c then found[id] = c end
			end
		end
		return found
	end

	local eggs, center = {}, nil
	local deadline = os.clock() + 12
	while not center and os.clock() < deadline and state.running do
		eggs = scanEggs()
		center = eggs[t.egg]
		if not center then task.wait(0.5) end
	end

	if not center then
		-- не открываем «с любой точки»: там стоит соседнее яйцо
		return false, "модель яйца «" .. t.egg .. "» не найдена на карте (возможно, не подгрузилась)"
	end

	-- встаём в 4 студах от нужного яйца, со стороны точки телепорта (соседние яйца близко, поэтому без больших смещений)
	local away = (root.Position - center.Position) * Vector3.new(1, 0, 1)
	away = away.Magnitude > 0.1 and away.Unit or Vector3.new(0, 0, 1)
	char:PivotTo(SafeTP.dest(CFrame.new(center.Position + away * 4 + Vector3.new(0, 3, 0))))
	task.wait(0.5)

	-- проверка: ближайшее яйцо должно быть нужным
	local nearestId, nearestDist = nil, math.huge
	for id, c in pairs(eggs) do
		local dist = (c.Position - SafeTP.real(root.Position)).Magnitude
		if dist < nearestDist then nearestId, nearestDist = id, dist end
	end
	if nearestId ~= t.egg then
		char:PivotTo(SafeTP.dest(CFrame.new(center.Position + Vector3.new(0, 3, 0))))
		task.wait(0.5)
	end
	return true
end

-- ===== открытие яйца =====
local openCount = 0
table.insert(state.connections, Library.Signal.Fired("Opening Egg"):Connect(function()
	openCount += 1
end))

-- ждать окончания анимации открытия (только если WAIT_EGG_ANIMATION = true)
local function waitEggAnim()
	if not WAIT_EGG_ANIMATION then return end
	local t0 = os.clock()
	while Library.Variables.OpeningEgg > 0 and state.running and os.clock() - t0 < 15 do task.wait(0.1) end
end

local function buy(eggName, mode)
	local triple, octuple = (mode == 3), (mode == 8)
	if state.eggRemote and remoteOk(state.eggRemote) then
		return X.timed(15, function()
			return state.eggRemote[state.eggMethod](state.eggRemote, eggName, triple, octuple)
		end)
	end
	state.eggRemote = nil
	return X.timed(15, Library.Network.Invoke, "Buy Egg", eggName, triple, octuple)
end

local function hasPet(key)
	local save = Library.Save.Get()
	return save and Library.Functions.SearchArray(save.Collection, key) or false
end

-- возвращает "owned" | "failed" | "stopped" | "replan"
local function farm(t)
	local opens, fails, craftFails, machineTries = 0, 0, 0, 0
	local limit = math.max(20, math.ceil((t.need * (t.variant == 4 and 3 or 1.5) + 7) / t.chance))

	while state.active and state.running do
		if isMoving() then stop("you moved the character") return "stopped" end
		waitEggAnim()
		if snapUids and WAIT_EGG_ANIMATION then task.wait(0.2) end
		harvest()
		flushDeletes(false)

		if hasPet(t.key) then return "owned" end
		-- фильтр поменяли на ходу: бросаем цель, которая теперь не нужна
		if X.skipped(t.petId, t.area) then return "replan" end
		if state.skipRequested then
			state.skipRequested = false
			return "skipped"
		end

		-- 1) крафт, если в инвентаре уже хватает петов
		local status, info = tryCraft(t)
		if status == "queued" then
			return "queued" -- пет положен в Dark Matter машину, ждём таймер, фармим дальше
		elseif status == "crafted" then
			craftFails = 0
			task.wait(CRAFT_DELAY)
			continue
		elseif status == "refused" then
			craftFails += 1
			if craftFails >= 3 then
				return "failed"
			end
			task.wait(CRAFT_DELAY)
			continue
		elseif status == "noremote" then
			local okM, errM = goToMachine(info.machine)
			if not okM then
				return "failed"
			end
			prompt("Do ONE " .. info.label .. " craft manually (OK + confirm) so I can catch the remote")
			local w0 = os.clock()
			while state.running and not remoteOk(state[info.remote]) and os.clock() - w0 < 180 do task.wait(0.5) end
			clearPrompt("Craft remote learned, continuing...")
			if not remoteOk(state[info.remote]) then stop(info.label .. " remote was not learned") return "stopped" end
			continue
		elseif status == "nomachine" then
			-- до машины не дошли: цель не бросаем и к другим петам не прыгаем, ждём и пробуем ещё (3 раза)
			machineTries += 1
			local err = tostring(state.machineErr or "?")
			setStatus(string.format("Machine unreachable (%d/3): %s", machineTries, err))
			logEvent(string.format("Machine unreachable (%d/3)", machineTries))
			if machineTries >= 3 then
				if t.variant == 4 and not info then
					DM.ENABLED = false
					pcall(X.refreshNeeds)
					notify("Dark Matter machine unreachable: " .. err .. ". Dark Matter is off for this run", 15)
				end
				return "failed"
			end
			local w0 = os.clock()
			while state.active and state.running and os.clock() - w0 < MACHINE_FAIL_COOLDOWN + 2 do task.wait(0.5) end
			continue
		end

		-- 2) дальше нужны яйца
		local need = needFor(t.petId, t.variant, t.direct)
		if need == 0 then
			-- Dark Matter: rainbow уже хватает, но машина занята/отказала - бросаем ненадолго, петов не трогаем
			if t.variant == 4 then
				DM.parkedId = t.petId -- его rainbow не удаляем, пока не положим в машину
				coolDown(t.key, 60)
				return "replan"
			end
			return "failed"
		end
		if not t.here then return "replan" end

		-- после крафта мы стоим у машины: возвращаемся к яйцу
		if state.lastEgg ~= t.egg then
			local okG, errG = goTo(t)
			if not okG then
				coolDown("egg:" .. t.egg, 60)
				return "replan"
			end
			state.lastEgg = t.egg
		end

		if opens >= limit then
			return "failed"
		end

		local mode = modeFor(t.cost, t.currency)
		if not mode then
			return CURRENCY_FARM.ENABLED and "broke" or "failed"
		end

		-- мало места: сначала уменьшаем пачку (8 -> 3 -> 1), останавливаемся только если не влезает даже одно яйцо
		while mode > 1 and not X.hasRoom(mode) do
			mode = (mode == 8) and 3 or 1
		end
		if not X.hasRoom(mode) then
			local msg = "inventory is full (" .. tostring(state.invText) .. "), free some slots"
			logEvent("Stopped: " .. msg)
			notify("Auto Index: " .. msg, 15)
			stop(msg)
			return "stopped"
		end

		local before = openCount
		-- снимок инвентаря до покупки (если прошлый снимок ещё не обработан и яйцо то же - оставляем его)
		if not snapUids or snapEgg ~= t.egg then
			snapUids, snapEgg, snapTries = snapshotPets(), t.egg, 0
		end
		local res = buy(t.egg, mode)
		local success = res[1] and res[2] and true or false

		local t0 = os.clock()
		while not success and openCount == before and os.clock() - t0 < 2 do task.wait(0.05) end
		success = success or openCount > before

		if success then
			opens += mode
			fails = 0
			setStatus(string.format("Hatching %s (%s) | %s | opened %d", t.name, VARIANT_EN[t.variant] or "?", t.egg, opens))
		else
			fails += 1
			if fails >= 3 then
				if state.eggRemote then
					return "failed"
				end
				prompt("Open any egg manually ONCE so I can catch the egg remote")
				local w0 = os.clock()
				while state.running and not state.eggRemote and os.clock() - w0 < 120 do task.wait(0.5) end
				clearPrompt("Egg remote learned, continuing...")
				if not state.eggRemote then stop("egg remote was not learned") return "stopped" end
				fails = 0
			end
		end

		task.wait(DELAY)
	end
	return "stopped"
end

local CF -- модуль фарма валюты объявлен ниже, перед главным циклом
-- ===== подготовка: поймать Remote-ы (яйца / удаление / Golden / Rainbow) =====
local function waitFor(getter, seconds)
	local t0 = os.clock()
	while state.running and not getter() and os.clock() - t0 < seconds do task.wait(0.5) end
	local ok = getter() and true or false
	clearPrompt(ok and "Remote learned, continuing..." or "Not learned (timeout), continuing...")
	return ok
end

local function worldOrderOf(areaName)
	local a = Dir.Areas[areaName]
	local w = a and Dir.Worlds[a.world]
	return w and w.worldOrder or math.huge
end

-- самое простое дешёвое яйцо (обычное или golden), которое сейчас доступно и по карману
local function cheapestEgg(golden)
	local save = Library.Save.Get()
	if not save then return nil end
	local best
	for eggName, egg in pairs(Dir.Eggs) do
		local isG = egg.isGolden and true or false
		local area = egg.area and Dir.Areas[egg.area]
		if isG == golden and area and not area.hidden
			and Library.RebornLock.AreaOpen(egg.area)
			and Library.WorldCmds.HasAccess(area.world)
			and Library.WorldCmds.HasArea(egg.area)
			and Library.WorldCmds.HasTeleport(egg.area)
			and eggUnlocked(eggName, save) then
			local cost = eggCost(egg)
			local drops = resolveDrops(egg)
			if drops and getCurrency(egg.currency) >= cost then
				local cand = {
					egg = eggName, area = egg.area, cost = cost, currency = egg.currency,
					wo = worldOrderOf(egg.area), mult = area.mult or math.huge,
				}
				if not best
					or cand.wo < best.wo
					or (cand.wo == best.wo and cand.mult < best.mult)
					or (cand.wo == best.wo and cand.mult == best.mult and cand.cost < best.cost) then
					best = cand
				end
			end
		end
	end
	return best
end

-- есть ли в инвентаре пет нужного вида для крафта (и ещё хотя бы один, чтобы один пет остался)
local function haveCraftable(kind)
	local save = Library.Save.Get()
	if not save or #save.Pets < 2 then return false end
	for _, pet in ipairs(save.Pets) do
		if kindOf(pet) == kind and craftable(tostring(pet.id)) and not inBooth(pet.uid) and (not HC or pet.hc) then
			return true
		end
	end
	return false
end

-- открывать по 1 яйцу, пока не выполнится cond()
local function openUntil(e, cond, limit)
	local opens, fails = 0, 0
	while state.running and not cond() and opens < limit do
		waitEggAnim()
		if not modeFor(e.cost, e.currency) then
			return false
		end
		local before = openCount
		snapUids, snapEgg, snapTries = snapshotPets(), e.egg, 0
		local res = buy(e.egg, 1)
		local success = res[1] and res[2] and true or false
		local t0 = os.clock()
		while not success and openCount == before and os.clock() - t0 < 2 do task.wait(0.05) end
		success = success or openCount > before
		if success then
			opens += 1
			fails = 0
		else
			fails += 1
			if fails >= 3 then
				return false
			end
		end
		waitEggAnim()
		task.wait(0.2)
		harvest()
		task.wait(DELAY)
	end
	return cond() and true or false
end

local function bootstrap()
	-- 0. Remote-ы монет (клик по монете + тест фарма)
	if CURRENCY_FARM.ENABLED and not CF.ready() and state.running then
		CF.learnCoins(nil)
	end

	-- A. Remote яиц
	if not remoteOk(state.eggRemote) and state.running then
		local e = cheapestEgg(false)
		if e then
			local ok, err = goTo(e)
			if ok then
				state.lastEgg = e.egg
				local before = openCount
				snapUids, snapEgg, snapTries = snapshotPets(), e.egg, 0
				local res = buy(e.egg, 1)
				local success = res[1] and res[2] and true or false
				local t0 = os.clock()
				while not success and openCount == before and os.clock() - t0 < 2 do task.wait(0.05) end
				success = success or openCount > before
				if not success then
					prompt("Open this egg manually ONCE (walk up and press E / buy) so I can catch the egg remote")
					waitFor(function() return remoteOk(state.eggRemote) end, BOOTSTRAP_WAIT)
				end
				waitEggAnim()
				task.wait(0.3)
				harvest()
			end
		end
	end

	-- B. Remote удаления
	if DELETE_JUNK and not DRY_RUN and not remoteOk(state.deleteRemote) and state.running then
		prompt("Delete ONE unneeded pet manually (Inventory > Trash > select > Delete > confirm) so I can catch the delete remote")
		waitFor(function() return remoteOk(state.deleteRemote) end, BOOTSTRAP_WAIT)
	end

	local needGold = inList(VARIANTS, 2) or inList(VARIANTS, 3)
	local needRainbow = inList(VARIANTS, 3)

	-- C. Remote Golden Machine
	if needGold and not remoteOk(state.goldRemote) and state.running then
		if not haveCraftable("normal") then
			local e = cheapestEgg(false)
			if e then
				local ok, err = goTo(e)
				if ok then
					state.lastEgg = e.egg
					openUntil(e, function() return haveCraftable("normal") end, 20)
				end
			end
		end
		local ok, err = goToMachine("golden")
		prompt("Golden Machine: pick ANY normal pet (one is enough), press OK and confirm so I can catch the remote")
		waitFor(function() return remoteOk(state.goldRemote) end, BOOTSTRAP_WAIT)
	end

	-- D. Remote Rainbow Machine
	if needRainbow and not remoteOk(state.rainbowRemote) and state.running then
		if not haveCraftable("golden") then
			local e = cheapestEgg(true)
			if e then
				local ok, err = goTo(e)
				if ok then
					state.lastEgg = e.egg
					openUntil(e, function() return haveCraftable("golden") end, 20)
				end
			end
		end
		if haveCraftable("golden") then
			local ok, err = goToMachine("rainbow")
			prompt("Rainbow Machine: pick ANY golden pet (one is enough), press OK and confirm so I can catch the remote")
			waitFor(function() return remoteOk(state.rainbowRemote) end, BOOTSTRAP_WAIT)
		end
	end

end

-- ===== пошаговая подготовка (GUIDED_SETUP) =====
-- Порядок: 1) ты открываешь обычное яйцо вручную (ловим Remote яиц)  2) скрипт сам открывает ещё одно - этого пета ты удалишь
-- 3) скрипт идёт к golden-версии яйца и выбивает golden пета для Rainbow  4) просит удалить пета (ловим Remote удаления)
-- 5) Golden Machine: крафтишь обычного пета  6) Rainbow Machine: крафтишь golden пета
local function header(n, total, text)
	setStatus(string.format("Setup %d/%d: %s", n, total, text))
end

local function petName(pet)
	local d = pet and Dir.Pets[tostring(pet.id)]
	return (pet and pet.g and "Golden " or "") .. (d and d.name or tostring(pet and pet.id))
end

local function petByUid(uid)
	local save = Library.Save.Get()
	if save then
		for _, p in ipairs(save.Pets) do
			if p.uid == uid then return p end
		end
	end
end

local function isNormal(pet) return kindOf(pet) == "normal" end
local function isGoldenPet(pet) return kindOf(pet) == "golden" end

-- первый пет, которого не было в снимке и который подходит под accept
local function newPetSince(snap, accept)
	local save = Library.Save.Get()
	if not save then return nil end
	for _, pet in ipairs(save.Pets) do
		if not snap[pet.uid] and accept(pet) then return pet end
	end
end

-- золотая версия этого же яйца (та же область), иначе самое дешёвое golden-яйцо
local function goldenCounterpart(e)
	local save = Library.Save.Get()
	if not save then return nil end
	local normalDrops = e and Dir.Eggs[e.egg] and resolveDrops(Dir.Eggs[e.egg])
	local best
	for eggName, egg in pairs(Dir.Eggs) do
		if egg.isGolden and e and egg.area == e.area then
			local area = Dir.Areas[egg.area]
			local drops = resolveDrops(egg)
			local cost = eggCost(egg)
			if area and not area.hidden and drops and eggUnlocked(eggName, save) and getCurrency(egg.currency) >= cost then
				local same = (egg.drops == e.egg) or (normalDrops ~= nil and drops == normalDrops)
				if not best or (same and not best.same) or (same == best.same and cost < best.cost) then
					best = { egg = eggName, area = egg.area, cost = cost, currency = egg.currency, same = same }
				end
			end
		end
	end
	return best or cheapestEgg(true)
end

-- открывать яйцо по 1, пока не выпадет пет, подходящий под accept (не удаляет и не трогает старых петов)
-- если напрямую открыть не вышло - просит открыть вручную
local function openForPet(e, accept, limit)
	local snap = snapshotPets()
	local opens, fails = 0, 0
	while state.running and opens < limit do
		local pet = newPetSince(snap, accept)
		if pet then return pet end
		if not modeFor(e.cost, e.currency) then
			return nil
		end
		local before = openCount
		local res = buy(e.egg, 1)
		local success = res[1] and res[2] and true or false
		local t0 = os.clock()
		while not success and openCount == before and os.clock() - t0 < 2 do task.wait(0.05) end
		success = success or openCount > before
		if success then
			opens += 1
			fails = 0
			local w0 = os.clock()
			while state.running and os.clock() - w0 < 2.5 do
				pet = newPetSince(snap, accept)
				if pet then return pet end
				task.wait(0.15)
			end
		else
			fails += 1
			if fails >= 3 then
				prompt("Auto-open failed. Please open egg [" .. e.egg .. "] manually once more")
				local w0 = os.clock()
				while state.running and os.clock() - w0 < BOOTSTRAP_WAIT do
					pet = newPetSince(snap, accept)
					if pet then clearPrompt("Egg opened, continuing...") return pet end
					task.wait(0.3)
				end
				clearPrompt("Timed out, continuing...")
				return nil
			end
			task.wait(0.4)
		end
		task.wait(DELAY)
	end
	return newPetSince(snap, accept)
end

local function standAt(e)
	if state.lastEgg == e.egg then return true end
	local ok, err = goTo(e)
	if ok then
		state.lastEgg = e.egg
		return true
	end
	return false
end

local function bootstrapGuided()
	local needEgg = not remoteOk(state.eggRemote)
	local needDelete = DELETE_JUNK and not DRY_RUN and not remoteOk(state.deleteRemote)
	local needGold = (inList(VARIANTS, 2) or inList(VARIANTS, 3)) and not remoteOk(state.goldRemote)
	local needRainbow = inList(VARIANTS, 3) and not remoteOk(state.rainbowRemote)
	local needCoin = CURRENCY_FARM.ENABLED and not CF.ready()

	if not (needEgg or needDelete or needGold or needRainbow or needCoin) then
		return
	end

	local e1 = (needEgg or needDelete or needGold) and cheapestEgg(false) or nil

	local total = 0
	for _, f in ipairs({ needCoin, needEgg and e1, needDelete and e1, needRainbow, needDelete, needGold, needRainbow }) do
		if f then total += 1 end
	end
	local n = 0
	local setup = {}

	-- Шаг: Remote-ы монет (кликаешь по монете сам, заодно тест фарма)
	if needCoin and state.running then
		n += 1
		header(n, total, "Learning coin remotes")
		CF.learnCoins(e1 and e1.currency or nil)
	end

	-- Шаг: Remote яиц (открываешь яйцо сам)
	if needEgg and e1 and state.running then
		n += 1
		header(n, total, "Learning egg remote")
		standAt(e1)
		local snap = snapshotPets()
		prompt("Open egg [" .. e1.egg .. "] manually ONCE so I can catch the remote")
		if waitFor(function() return remoteOk(state.eggRemote) end, BOOTSTRAP_WAIT) then
			-- пет из этого яйца пригодится для Golden-крафта
			waitFor(function()
				setup.manualPet = setup.manualPet or newPetSince(snap, isNormal)
				return setup.manualPet
			end, 8)
		end
	end

	-- Шаг: скрипт сам открывает яйцо - этого пета ты потом удалишь
	if needDelete and e1 and state.running then
		n += 1
		header(n, total, "Getting a pet to delete")
		if standAt(e1) then
			local manualUid = setup.manualPet and setup.manualPet.uid
			local pet = openForPet(e1, function(p) return isNormal(p) and p.uid ~= manualUid end, 25)
			if pet then
				setup.deletePet = pet
			end
		end
	end

	-- Шаг: golden-версия яйца -> golden пет для Rainbow-крафта
	if needRainbow and state.running then
		n += 1
		header(n, total, "Getting a golden pet for Rainbow")
		local eg = goldenCounterpart(e1)
		if eg then
			setup.goldEgg = eg
			if standAt(eg) then
				local pet = openForPet(eg, isGoldenPet, 80)
				if pet then
					setup.goldPet = pet
				end
			end
		end
	end

	-- Шаг: Remote удаления
	if needDelete and state.running then
		n += 1
		header(n, total, "Learning delete remote")
		local target = setup.deletePet and petByUid(setup.deletePet.uid)
		if target then
			prompt("Delete this pet manually: [" .. petName(target) .. "] (Inventory > Trash > select > Delete > confirm)")
		else
			prompt("Delete any unneeded pet manually (Inventory > Trash > select > Delete > confirm)")
		end
		waitFor(function() return remoteOk(state.deleteRemote) end, BOOTSTRAP_WAIT)
	end

	-- Шаг: Golden Machine (обычный -> golden)
	if needGold and state.running then
		n += 1
		header(n, total, "Learning Golden Machine")
		if not haveCraftable("normal") and e1 and standAt(e1) then
			openForPet(e1, isNormal, 20)
		end
		local ok, err = goToMachine("golden")
		local mp = setup.manualPet and petByUid(setup.manualPet.uid)
		prompt("Golden Machine: pick a normal pet" .. (mp and (" [" .. petName(mp) .. "]") or "") .. " (one is enough), press OK and confirm")
		waitFor(function() return remoteOk(state.goldRemote) end, BOOTSTRAP_WAIT)
	end

	-- Шаг: Rainbow Machine (golden -> rainbow)
	if needRainbow and state.running then
		n += 1
		header(n, total, "Learning Rainbow Machine")
		if not haveCraftable("golden") and setup.goldEgg and standAt(setup.goldEgg) then
			setup.goldPet = openForPet(setup.goldEgg, isGoldenPet, 80) or setup.goldPet
		end
		if haveCraftable("golden") then
			local ok, err = goToMachine("rainbow")
			local gp = setup.goldPet and petByUid(setup.goldPet.uid)
			prompt("Rainbow Machine: pick a golden pet" .. (gp and (" [" .. petName(gp) .. "]") or "") .. " (one is enough), press OK and confirm")
			waitFor(function() return remoteOk(state.rainbowRemote) end, BOOTSTRAP_WAIT)
		end
	end

	notify("Setup complete, starting the index farm", 6)
	setStatus("Setup complete, starting the farm")
end

-- ===== уведомления: пет добавился в индекс =====
local VARIANT_PREFIX = { [1] = "", [2] = "Golden ", [3] = "Rainbow ", [4] = "Dark Matter " }

local indexTotal = 0
for _ in pairs(collectableAll) do indexTotal += 1 end

local function indexKeyName(key)
	local id, v = tostring(key):match("^(.*)-(%d+)$")
	local d = id and Dir.Pets[id]
	return (VARIANT_PREFIX[tonumber(v)] or "") .. (d and d.name or tostring(id or key))
end

local function indexCount(save)
	local seen, n = {}, 0
	for _, k in ipairs(save.Collection) do
		if collectableAll[k] and not seen[k] then
			seen[k] = true
			n += 1
		end
	end
	return n
end

-- сколько петов уже в индексе (для GUI)
state.indexProgress = function()
	local save = Library.Save.Get()
	if save and save.Collection then
		-- #Collection = ровно то, что показывает нижняя панель игры; indexCount = сколько из этого реально фармится скриптом
		return #save.Collection, indexTotal, indexCount(save)
	end
end

-- раз в секунду сравниваем коллекцию: новые записи = пет засчитан в индекс (выбит, скрафчен, получен вручную - неважно)
local function startIndexWatcher()
	task.spawn(function()
		local known
		while state.active do
			local save = Library.Save.Get()
			if save and save.Collection then
				if not known then
					known = {}
					for _, k in ipairs(save.Collection) do known[k] = true end
				else
					local fresh = {}
					for _, k in ipairs(save.Collection) do
						if not known[k] then
							known[k] = true
							if collectableAll[k] then fresh[#fresh + 1] = k end
						end
					end
					if #fresh > 0 and state.running then
						local total = indexCount(save)
						local base = total - #fresh
						for i = 1, math.min(#fresh, 4) do
							local name = indexKeyName(fresh[i])
							notify(string.format("%s added to the Index! Index: %d/%d pets", name, base + i, indexTotal), 6)
							task.wait(0.4)
						end
						if #fresh > 4 then
							notify(string.format("+%d more pets added to the Index! Index: %d/%d pets", #fresh - 4, total, indexTotal), 6)
						end
					end
				end
			end
			task.wait(1)
		end
	end)
end

-- ===== ФАРМ ВАЛЮТЫ (когда на яйцо не хватает) =====
-- Логика: яйцо нужно, а валюты не хватает -> смотрим, в каком мире эта валюта падает, берём ЛУЧШУЮ доступную область
-- (как в окне Teleport: сначала порядок мира, потом множитель области), телепортируемся и бьём монеты петами (Remote-ы ловятся хуком).
-- Копим, пока не хватит на нужное число открытий (см. CURRENCY_FARM), и возвращаемся к яйцам.
-- Валюта читается как в Currency.lua: save[имя], а в хардкоре для HardcoreSeparate-валют - save.HardcoreCurrency[имя].
CF = { rejected = setmetatable({}, { __mode = "k" }), maxHp = setmetatable({}, { __mode = "k" }), assign = {}, lastTp = 0 }

function CF.fmt(n)
	local ok, s = pcall(Library.Functions.NumberShorten, n, false)
	if ok and type(s) == "string" then return s end
	return tostring(math.floor(n))
end

function CF.reset() CF.assign, CF.focus = {}, nil end

function CF.ready()
	return remoteOk(state.coinRF) and remoteOk(state.coinRE)
end

-- ----- выбор области -----
function CF.areaOk(name, a)
	if not a or a.hidden or a.isShop then return false end
	if isCooling("farmarea:" .. name) then return false end
	local ok, res = pcall(function()
		if name == "VIP" and not Library.Gamepasses.Owns(Dir.Gamepasses.VIP.ID) then return false end
		return Library.RebornLock.AreaOpen(name)
			and Library.WorldCmds.HasAccess(a.world)
			and Library.WorldCmds.HasArea(name)
			and Library.WorldCmds.HasTeleport(name)
	end)
	return (ok and res) and true or false
end

function CF.areaScore(a)
	local w = Dir.Worlds[a.world]
	return { (w and w.worldOrder) or 0, a.mult or 0, (a.gate and a.gate.cost) or 0 }
end

function CF.better(x, y)
	for i = 1, 3 do
		if x[i] ~= y[i] then return x[i] > y[i] end
	end
	return false
end

-- миры, где падает валюта: сначала те, где она основная, потом те, где она дополнительная
function CF.worldsFor(currency)
	local main, extra = {}, {}
	for wname, w in pairs(Dir.Worlds) do
		if w.mainCurrency == currency then
			main[wname] = true
		elseif type(w.additionalCurrencies) == "table" and table.find(w.additionalCurrencies, currency) then
			extra[wname] = true
		end
	end
	return main, extra
end

-- области от лучшей к худшей для данной валюты
function CF.rankAreas(currency)
	local restrict
	if currency ~= nil and not CURRENCY_FARM.ANY_WORLD[currency] then
		local main, extra = CF.worldsFor(currency)
		if next(main) then
			restrict = main
		elseif next(extra) then
			restrict = extra
		end
	end
	local out = {}
	for name, a in pairs(Dir.Areas) do
		if (not restrict or restrict[a.world]) and CF.areaOk(name, a) then
			out[#out + 1] = { name = name, s = CF.areaScore(a) }
		end
	end
	table.sort(out, function(x, y)
		if CF.better(x.s, y.s) then return true end
		if CF.better(y.s, x.s) then return false end
		return x.name < y.name
	end)
	return out
end

-- ----- монеты и петы (логика из Farm.lua) -----
function CF.folders()
	local things = workspace:FindFirstChild("__THINGS")
	if not things then return nil, nil end
	return things:FindFirstChild("Coins"), things:FindFirstChild("Pets")
end

function CF.coinPos(coin)
	local p = coin:FindFirstChild("POS") or coin:FindFirstChild("Coin")
	if p and p:IsA("BasePart") then return p.Position end
	return nil
end

function CF.rootPos()
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	return root and SafeTP.real(root.Position)
end

function CF.coinId(coin)
	return tostring(coin:GetAttribute("ID") or coin.Name)
end

function CF.coinCount()
	local coinsF = CF.folders()
	if not coinsF then return 0 end
	local n = 0
	for _, c in ipairs(coinsF:GetChildren()) do
		if CF.coinPos(c) then n += 1 end
	end
	return n
end

-- монету можно бить: приземлилась, не падает, жива, не в закрытой области (у закрытых на части Coin стоит PreventClick)
function CF.eligible(coin, now)
	local rej = CF.rejected[coin]
	if rej then
		if now < rej then return false end
		CF.rejected[coin] = nil
	end
	if coin:GetAttribute("HasLanded") == false or coin:GetAttribute("IsFalling") == true then return false end
	local hp = coin:GetAttribute("Health")
	if type(hp) ~= "number" or hp <= 0 then return false end
	local part = coin:FindFirstChild("Coin")
	if part and part:GetAttribute("PreventClick") then return false end
	return CF.coinPos(coin) ~= nil
end

function CF.coins(coinsF, origin)
	local now, list = os.clock(), {}
	for _, coin in ipairs(coinsF:GetChildren()) do
		if CF.eligible(coin, now) then
			local d = (CF.coinPos(coin) - origin).Magnitude
			if d <= CURRENCY_FARM.NEAR_RADIUS then list[#list + 1] = { coin = coin, dist = d } end
		end
	end
	table.sort(list, function(x, y) return x.dist < y.dist end)
	local out = table.create(#list)
	for i, item in ipairs(list) do out[i] = item.coin end
	return out
end

function CF.petIds(petsF)
	local ids = {}
	if not petsF then return ids end
	for _, pet in ipairs(petsF:GetChildren()) do
		if pet:GetAttribute("Owner") == player.Name then
			local id = pet:GetAttribute("ID")
			if id then ids[#ids + 1] = tostring(id) end
		end
	end
	return ids
end

function CF.chunk(list, size)
	local groups = {}
	for i = 1, #list, size do
		local g = {}
		for j = i, math.min(i + size - 1, #list) do g[#g + 1] = list[j] end
		groups[#groups + 1] = g
	end
	return groups
end

function CF.assignGroup(coin, a)
	if not coin.Parent or #a.pets == 0 or not CF.ready() then return false end
	local RF = state.coinRF
	task.spawn(function()
		local ok, res = pcall(function() return RF:InvokeServer(a.id, a.pets) end)
		local accepted = 0
		if ok and type(res) == "table" then
			for _, v in pairs(res) do
				if v == true then accepted += 1 end
			end
		end
		if (not ok or accepted == 0) and CF.assign[coin] == a then
			CF.assign[coin] = nil
			CF.rejected[coin] = os.clock() + CURRENCY_FARM.REJECT_COOLDOWN -- сервер не принял: пока не трогаем
		end
	end)
	return true
end

function CF.hitAll()
	if not remoteOk(state.coinRE) then return end
	local RE, sent = state.coinRE, 0
	for coin, a in pairs(CF.assign) do
		if coin.Parent then
			for _, petId in ipairs(a.pets) do
				if sent >= CURRENCY_FARM.MAX_HITS then return end
				RE:FireServer(a.id, petId)
				sent += 1
			end
		end
	end
end

-- снять «зависшие» назначения, замерить урон петов, вернуть занятых петов
function CF.review(now)
	local cfg, busy = CURRENCY_FARM, {}
	for coin, a in pairs(CF.assign) do
		local release, penalty = false, nil
		if not coin.Parent or not CF.coinPos(coin) then
			release = true
		else
			local hp = coin:GetAttribute("Health")
			if hp ~= nil then
				if hp ~= a.lastHealth then
					CF.damageSeen = true
					if not a.started then a.tFirst, a.hpFirst = now, hp end
					a.lastHealth, a.lastProgress, a.started = hp, now, true
				end
				local limit = a.started and cfg.STUCK_TIMEOUT or cfg.TRAVEL_GRACE
				if now - a.lastProgress > limit then
					release, penalty = true, cfg.REJECT_COOLDOWN
				elseif a.focus and now - a.assignedAt > cfg.MAX_COIN_TIME then
					release, penalty = true, cfg.TOUGH_COOLDOWN -- слишком крепкая: не трогаем надолго
				end
				-- замер урона: падение здоровья за окно >= 3 сек, в пересчёте на одного пета
				if not release and a.started and a.hpFirst and now - a.tFirst >= 3 then
					local dmg = a.hpFirst - hp
					if dmg > 0 and #a.pets > 0 then
						local dpp = dmg / (now - a.tFirst) / #a.pets
						local first = CF.dpsPerPet == nil
						CF.dpsPerPet = first and dpp or (CF.dpsPerPet * 0.7 + dpp * 0.3)
					end
					a.tFirst, a.hpFirst = now, hp
				end
			elseif now - a.assignedAt > cfg.MAX_ASSIGN_TIME then
				release, penalty = true, cfg.REJECT_COOLDOWN
			end
		end
		if release then
			CF.assign[coin] = nil
			if penalty then CF.rejected[coin] = now + penalty end
		else
			for _, id in ipairs(a.pets) do busy[id] = true end
		end
	end
	return busy
end

function CF.newAssign(coin, pets, now, focus)
	return {
		id = CF.coinId(coin), pets = pets, assignedAt = now, focus = focus,
		lastHealth = coin:GetAttribute("Health"), lastProgress = now, started = false,
	}
end

-- режим «разброс» (как в Farm.lua): по PETS_PER_COIN петов на ближайшие монеты. Нужен, пока не замерен урон петов
function CF.assignSpread(coinsF, origin, free, now)
	local cfg, targets = CURRENCY_FARM, {}
	for _, coin in ipairs(CF.coins(coinsF, origin)) do
		if not CF.assign[coin] then targets[#targets + 1] = coin end
	end
	for i, group in ipairs(CF.chunk(free, math.max(1, cfg.PETS_PER_COIN))) do
		local coin = targets[i]
		if not coin then break end
		local a = CF.newAssign(coin, group, now, false)
		CF.assign[coin] = a
		task.delay((i - 1) * cfg.SEND_DELAY, function()
			if CF.assign[coin] == a and not CF.assignGroup(coin, a) then CF.assign[coin] = nil end
		end)
	end
end

-- лучшая монета: самая «толстая» (по максимальному наблюдавшемуся Health), которую все петы сломают за MAX_BREAK_TIME сек.
-- Если таких нет - самая лёгкая. Берём монеты области фарма (атрибут Area), а если их нет - любые доступные.
function CF.pickBest(coinsF, origin, nPets)
	local cfg, now = CURRENCY_FARM, os.clock()
	local pool, inArea = {}, {}
	for _, coin in ipairs(coinsF:GetChildren()) do
		if CF.eligible(coin, now) then
			pool[#pool + 1] = coin
			if coin:GetAttribute("Area") == CF.area then inArea[#inArea + 1] = coin end
		end
	end
	if #inArea > 0 then pool = inArea end

	local rate = math.max(1e-9, (CF.dpsPerPet or 0) * math.max(1, nPets))
	local best, bestVal, bestDist, easiest, easiestHp
	for _, coin in ipairs(pool) do
		local hp = coin:GetAttribute("Health")
		local val = math.max(CF.maxHp[coin] or 0, hp)
		CF.maxHp[coin] = val
		local dist = (CF.coinPos(coin) - origin).Magnitude
		if hp / rate <= cfg.MAX_BREAK_TIME and (not best or val > bestVal or (val == bestVal and dist < bestDist)) then
			best, bestVal, bestDist = coin, val, dist
		end
		if not easiest or hp < easiestHp then easiest, easiestHp = coin, hp end
	end
	return best or easiest, rate
end

-- встать рядом с монетой (с учётом её размера), чтобы петы долетели, а сервер принял назначение
function CF.goNear(coin)
	local cfg = CURRENCY_FARM
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local pos = CF.coinPos(coin)
	if not (root and pos) then return false end
	local part = coin:FindFirstChild("Coin")
	local radius = (part and part:IsA("BasePart")) and math.max(part.Size.X, part.Size.Z) / 2 or 0
	local off = math.clamp(radius + cfg.TP_OFFSET, cfg.TP_OFFSET, 60)
	local curPos = SafeTP.real(root.Position)
	if (curPos - pos).Magnitude <= off + cfg.TP_TOLERANCE then return true end
	local away = (root.Position - pos) * Vector3.new(1, 0, 1)
	away = away.Magnitude > 0.1 and away.Unit or Vector3.new(0, 0, 1)
	char:PivotTo(SafeTP.dest(CFrame.new(pos + away * off + Vector3.new(0, 4, 0))))
	CF.lastTp = os.clock()
	return true
end

-- режим «лучшая монета»: все свободные петы на одну самую выгодную монету, игрок телепортируется к ней
function CF.assignBest(coinsF, origin, free, now)
	local cfg = CURRENCY_FARM
	if CF.focus and CF.assign[CF.focus] then return end -- уже бьём
	local coin, rate = CF.pickBest(coinsF, origin, #free)
	if not coin then return end
	if cfg.TP_TO_COIN then
		if now - CF.lastTp < cfg.TP_MIN_INTERVAL then return end
		CF.goNear(coin)
	end
	local a = CF.newAssign(coin, free, now, true)
	CF.assign[coin], CF.focus = a, coin
	local hp = coin:GetAttribute("Health")
	task.delay(cfg.TP_SETTLE, function()
		if CF.assign[coin] == a and not CF.assignGroup(coin, a) then
			CF.assign[coin] = nil
			CF.focus = nil
		end
	end)
end

function CF.distribute()
	local cfg = CURRENCY_FARM
	local coinsF, petsF = CF.folders()
	if not coinsF then return end
	local ids = CF.petIds(petsF)
	if #ids == 0 then
		return
	end
	local origin = CF.rootPos()
	if not origin then return end

	local now = os.clock()
	local busy = CF.review(now)
	local free = {}
	for _, id in ipairs(ids) do
		if not busy[id] then free[#free + 1] = id end
	end
	if #free == 0 then return end

	if cfg.BEST_COIN and CF.dpsPerPet then
		CF.assignBest(coinsF, origin, free, now)
	else
		CF.assignSpread(coinsF, origin, free, now)
	end
end

-- ----- подготовка Remote-ов -----
function CF.ensureRemotes()
	if CF.ready() then return true end
	prompt("Click any coin ONCE and wait until your pets start hitting it, so I can catch the coin remotes")
	local t0 = os.clock()
	while state.active and state.running and os.clock() - t0 < CURRENCY_FARM.LEARN_WAIT do
		if CF.ready() then
			clearPrompt("Coin remotes learned, continuing...")
			return true
		end
		task.wait(0.5)
	end
	clearPrompt("Coin remotes not learned (timeout), continuing...")
	return CF.ready()
end

-- ----- центр области -----
-- Монеты создаются на клиенте для всего мира (атрибут Area = область), поэтому центр считаем по ним:
-- центр масс монет области, а встаём у монеты, ближайшей к этому центру (чтобы оказаться на настоящей земле).
function CF.areaCenter(area)
	local coinsF = CF.folders()
	if not coinsF then return nil end
	local inArea, all = {}, {}
	for _, coin in ipairs(coinsF:GetChildren()) do
		local pos = CF.coinPos(coin)
		local part = coin:FindFirstChild("Coin")
		if pos and not (part and part:GetAttribute("PreventClick")) then
			all[#all + 1] = { coin = coin, pos = pos }
			if coin:GetAttribute("Area") == area then inArea[#inArea + 1] = all[#all] end
		end
	end
	local pts = #inArea > 0 and inArea or all
	if #pts == 0 then return nil end
	local sum = Vector3.zero
	for _, p in ipairs(pts) do sum += p.pos end
	local center = sum / #pts
	local flat = Vector3.new(1, 0, 1)
	local best, bestD = pts[1], math.huge
	for _, p in ipairs(pts) do
		local d = ((p.pos - center) * flat).Magnitude
		if d < bestD then best, bestD = p, d end
	end
	return best.coin, center, #pts
end

function CF.toCenter(area)
	local coin, _, n = CF.areaCenter(area)
	if not coin then return false end
	CF.goNear(coin)
	return true
end

-- монеты подгружаются клиентом постепенно (до ~10 сек после смены мира): ждём, пока их число перестанет расти
function CF.settleCoins(maxSec)
	local t0, last, stable = os.clock(), -1, 0
	while state.active and state.running and os.clock() - t0 < maxSec do
		local n = CF.coinCount()
		if n > 0 and n == last then
			stable += 0.5
			if stable >= 1.5 then break end
		else
			stable = 0
		end
		last = n
		task.wait(0.5)
	end
end

-- короткая проверка: петы реально бьют монеты (заодно замеряет урон для режима «лучшая монета»)
function CF.selfTest(sec)
	local cfg = CURRENCY_FARM
	CF.reset()
	CF.damageSeen = false
	local t0, nextA, nextH = os.clock(), 0, 0
	while state.active and state.running and os.clock() - t0 < (sec or 12) do
		local now = os.clock()
		if now >= nextA then
			nextA = now + cfg.ASSIGN_INTERVAL
			pcall(CF.distribute)
		end
		if now >= nextH then
			nextH = now + cfg.HIT_INTERVAL
			pcall(CF.hitAll)
		end
		if CF.damageSeen and CF.dpsPerPet then break end
		task.wait(0.1)
	end
	CF.reset()
	if CF.damageSeen then
		notify("Coin farm test passed: your pets are hitting coins", 6)
		return true
	end
	notify("Coin farm test failed: no damage seen. Click a coin again", 8)
	return false
end

-- подготовка: телепорт в лучшую область, встать в центр, попросить кликнуть по монете (ловим Remote-ы) и проверить фарм
function CF.learnCoins(currency)
	local cfg = CURRENCY_FARM
	if not cfg.ENABLED then return true end
	if not CF.ready() then
		local areas = CF.rankAreas(currency)
		local area = areas[1] and areas[1].name
		if area then
			local a = Dir.Areas[area]
			if not (state.lastArea == area and arrived(area)) then
				local okT, errT = safeTeleport(area)
				if not (state.active and state.running) then return false end
			end
			if arrived(area) then
				state.lastArea, state.lastWorld, state.lastEgg, state.atMachine = area, a.world, nil, nil
				local w0 = os.clock()
				while state.active and state.running and CF.coinCount() == 0 and os.clock() - w0 < cfg.COINS_WAIT do task.wait(0.5) end
				if cfg.CENTER_TP then
					CF.settleCoins(cfg.CENTER_SETTLE)
					CF.toCenter(area)
				end
			end
		end
		if not CF.ensureRemotes() then
			return false
		end
	end
	return CF.selfTest(12)
end

-- ----- сам фарм -----
-- возвращает "ok" | "failed" | "skip" | "stopped"
function CF.run(t)
	local cfg, cur = CURRENCY_FARM, t.currency
	local opens = math.min(cfg.MAX_OPENS, math.max(cfg.MIN_OPENS, math.ceil(t.score * cfg.BUFFER) + 8))
	local target = t.cost * opens
	local started = os.clock()

	while state.active and state.running do
		local areas = CF.rankAreas(cur)
		if #areas == 0 then
			return "failed"
		end
		local area = areas[1].name
		local a = Dir.Areas[area]

		if not (state.lastArea == area and arrived(area)) then
			local okT, errT = safeTeleport(area)
			if not (state.active and state.running) then return "stopped" end
			if not okT then
				coolDown("farmarea:" .. area, 120)
				continue
			end
		end
		state.lastArea, state.lastWorld, state.lastEgg, state.atMachine = area, a.world, nil, nil

		local w0 = os.clock()
		while state.active and state.running and CF.coinCount() == 0 and os.clock() - w0 < cfg.COINS_WAIT do task.wait(0.5) end
		if not (state.active and state.running) then return "stopped" end
		if CF.coinCount() == 0 then
			coolDown("farmarea:" .. area, cfg.AREA_BAD_COOLDOWN)
			continue
		end

		if cfg.CENTER_TP then
			CF.settleCoins(cfg.CENTER_SETTLE)
			if not (state.active and state.running) then return "stopped" end
			CF.toCenter(area)
		end

		if not CF.ensureRemotes() then
			if state.running then stop("coin remotes were not learned") end
			return "stopped"
		end

		CF.reset()
		CF.area = area
		local best, lastGrow = getCurrency(cur), os.clock()
		local nextAssign, nextHit = 0, 0

		while state.active and state.running do
			if isMoving() then stop("you moved the character") CF.reset() return "stopped" end
			if state.skipRequested then
				state.skipRequested = false
				CF.reset()
				return "skip"
			end

			local now = os.clock()
			local have = getCurrency(cur)
			if have > best then best, lastGrow = have, now end
			local elapsed = now - started

			if have >= target or (elapsed >= cfg.MAX_TIME and have >= t.cost) then
				CF.reset()
				state.lastEgg = nil
				return "ok"
			end
			if elapsed >= cfg.GIVE_UP_TIME then
				CF.reset()
				return "failed"
			end
			if now - lastGrow > cfg.STAGNATION then
				coolDown("farmarea:" .. area, cfg.AREA_BAD_COOLDOWN)
				break
			end
			if state.lastArea ~= area or not arrived(area) then
				break
			end

			if now >= nextAssign then
				nextAssign = now + cfg.ASSIGN_INTERVAL
				setStatus(string.format("Farming %s in %s: %s / %s", cur, area, CF.fmt(have), CF.fmt(target)))
				pcall(CF.distribute)
			end
			if now >= nextHit then
				nextHit = now + cfg.HIT_INTERVAL
				pcall(CF.hitAll)
			end
			task.wait(0.1)
		end
		CF.reset()
	end
	return "stopped"
end

function CF.runFor(t)
	local r = CF.run(t)
	if r == "failed" then
		coolDown(t.key, CURRENCY_FARM.AREA_BAD_COOLDOWN) -- недостижимую цель не крутим по кругу
	elseif r == "skip" then
		X.skipTarget(t)
	end
	return r
end

-- самая «дешёвая» недоступная цель: минимум валюты, которую надо потратить (цена яйца * ожидаемое число открытий)
function CF.pickBroke(variant)
	local all = (variant == 0) and buildAllCandidates(true) or buildCandidates(variant, true)
	local best, bestTotal, farmable = nil, nil, {}
	for _, c in ipairs(all) do
		if c.broke then
			local total = c.cost * c.score
			if not best or total < bestTotal then
				if farmable[c.currency] == nil then farmable[c.currency] = #CF.rankAreas(c.currency) > 0 end
				if farmable[c.currency] then best, bestTotal = c, total end
			end
		end
	end
	return best
end

-- ===== главный цикл =====
local function main()
	pcall(X.sync)
	state.running = true
	setStatus("Starting...")
	autoRemotes()
	-- Dark Matter: что уже лежит в машине до нас. Готовое заберёт главный цикл (без удаления), остальное ждёт своего таймера
	if DM.ENABLED then
		local total, foreign = 0, 0
		for _, q in pairs(DM.queue()) do
			if type(q) == "table" then
				total += 1
				if not DM.mine(q) then foreign += 1 end
			end
		end
		if total > 0 then
			print(string.format("[IndexFarm] Dark Matter: в машине уже %d (твоих: %d). Готовых заберу, удалять их не буду; остальные дождутся таймера", total, foreign))
		end
	end
	if CURRENCY_FARM.ENABLED and not BOOTSTRAP and not CF.ready() then
		prompt("Click any coin ONCE so I can catch the coin remotes for currency farming")
	end

	if BOOTSTRAP and not QUIET then
		local okB, errB = pcall(GUIDED_SETUP and bootstrapGuided or bootstrap)
		if not okB then setStatus("Setup error: " .. tostring(errB)) end
		if not (state.active and state.running) then return end
		state.lastEgg = nil
	end

	local finished = false
	local passes = MIXED_VARIANTS and { 0 } or table.clone(VARIANTS)
	if not MIXED_VARIANTS and DM.ENABLED then passes[#passes + 1] = 4 end
	for _, variant in ipairs(passes) do
		if finished or not (state.active and state.running) then break end

		while state.active and state.running do
			used = {}
			-- Dark Matter готова: забираем ТОЛЬКО если уже стоим у машины (специально в Tech не идём -
			-- готовых петов заберём, когда придём класть новых rainbow, или когда целей не останется)
			if DM.ENABLED and DM.ready() and state.atMachine == "darkmatter" then
				if DM.collect() then harvest() flushDeletes(true) end
			end
			local list = (variant == 0) and buildAllCandidates() or buildCandidates(variant)
			-- обычных целей нет: не ждём Dark Matter, а берём самых лёгких из тех, что отсеял лимит Max eggs per pet
			if #list == 0 and X.RELAX then
				X.relax = true
				local okR, resR = pcall(function() return (variant == 0) and buildAllCandidates() or buildCandidates(variant) end)
				X.relax = false
				if okR and type(resR) == "table" then list = resR end
			end
			applyTravel(list)
			do
				local q = {}
				for i = 1, math.min(#list, 6) do
					local c = list[i]
					q[i] = { name = c.name, variant = VARIANT_EN[c.variant] or "?", egg = c.egg, need = c.need, chance = c.chance }
				end
				state.planQueue = q
			end
			if #list == 0 then
				local bt = nil
				if CURRENCY_FARM.ENABLED then
					X.relax = X.RELAX
					local okB, resB = pcall(CF.pickBroke, variant)
					X.relax = false
					if okB then bt = resB end
				end
				if bt then
					local r = CF.runFor(bt)
					if r == "stopped" then
						finished = true
						break
					end
					task.wait(1)
					continue
				end
				-- целей больше нет, но в Dark Matter машине ещё варятся петы: ждём таймер, забираем, проверяем индекс заново
				if DM.ENABLED and DM.queueCount() > 0 then
					local r = DM.waitAndCollect()
					if r == "stopped" then
						finished = true
						break
					end
					if r == "collected" or r == "empty" then
						harvest() flushDeletes(true)
						continue
					end
				end
				break
			end

			local t = list[1]
			if state.pinned then
				local found
				for _, c in ipairs(list) do
					if c.key == state.pinned then found = c break end
				end
				if found then t = found else state.pinned = nil end
			end
			-- Dark Matter: берём ОДНОГО пета и ведём до конца (яйца -> golden -> rainbow -> машина), только потом следующего
			if t.variant == 4 then
				state.pinned = t.key
				DM.focusId = t.petId
			end

			state.curTarget = t
			if state.loggedKey ~= t.key then
				state.loggedKey = t.key
				logEvent(string.format("Target: %s (%s), egg %s", t.name, VARIANT_EN[t.variant] or "?", tostring(t.egg)))
			end
			setStatus(string.format("Target: %s (%s) from %s | chance %s%%", t.name, VARIANT_EN[t.variant] or "?", t.egg, string.format("%.4g", t.chance * 100)))

			-- к яйцу НЕ телепортируемся заранее: farm() сначала крафтит/кладёт в машину то, на что уже хватает петов,
			-- и идёт к яйцу только если яйца реально нужны (раньше было: яйцо -> машина -> яйцо -> машина)
			local proceed = true
			t.here = true

			if proceed then
				local result = farm(t)
				if result ~= "stopped" then harvest() flushDeletes(true) end
				if result == "owned" then
					logEvent(string.format("Done: %s (%s) is in the index", t.name, VARIANT_EN[t.variant] or "?"))
					if state.pinned == t.key then state.pinned = nil end
					if not CONTINUE_AFTER then finished = true break end
				elseif result == "failed" then
					logEvent(string.format("Skipped for now: %s (%s), will retry later", t.name, VARIANT_EN[t.variant] or "?"))
					if state.pinned == t.key then state.pinned = nil end
					coolDown(t.key)
				elseif result == "skipped" then
					X.skipTarget(t)
					local others = {}
					for _, c in ipairs(list) do
						if c.key ~= t.key and not state.skippedKeys[c.key] then others[#others + 1] = c end
					end
					if #others ~= 0 then
						local pick = others[math.random(#others)]
						state.pinned = pick.key
					end
				elseif result == "broke" then
					-- валюта кончилась прямо во время фарма яиц: докапливаем и возвращаемся к этой же цели
					local r = CF.runFor(t)
					if r == "stopped" then
						finished = true
						break
					end
				elseif result == "stopped" then
					finished = true
					break
				end
			end
			task.wait(1)
		end
	end

	-- если фарм дошёл до конца сам (никто не останавливал) - снимаем переменную
	local natural = state.running
	state.running = false
	if natural then
		_G.AutoIndexFarm = false
		setStatus("Finished: no more targets")
	end
end

-- ===== хук: запоминает Remote яиц, машин и удаления (они меняются при каждом входе) =====
-- Сам хук ставится один раз за сессию и просто вызывает env[HANDLER_KEY].
-- Обработчик перезаписывается при каждом запуске скрипта, поэтому обновлённая логика работает без перезахода.
env[HANDLER_KEY] = function(self, method, ...)
	local s = env[KEY]
	if not (s and s.active) then return end
	local first, second = ...

	if typeof(first) == "string" and Dir.Eggs[first] then
		s.eggRemote, s.eggMethod = self, method
		return
	end

	-- Remote-ы фарма монет: RF:InvokeServer("<id монеты>", { "id...", ... }) и RE:FireServer("<id монеты>", "id...")
	if typeof(self) == "Instance" and type(first) == "string" and tonumber(first) then
		if method == "InvokeServer" and type(second) == "table" and type(second[1]) == "string"
			and string.sub(second[1], 1, 2) == "id" then
			s.coinRF = self
			return
		elseif method == "FireServer" and select("#", ...) == 2 and type(second) == "string"
			and string.sub(second, 1, 2) == "id" then
			s.coinRE = self
			return
		end
	end

	if method ~= "InvokeServer" or type(first) ~= "table" or #first == 0 or type(first[1]) ~= "string" then
		return
	end

	-- машины Golden / Rainbow
	if Library.Variables.UsingMachine then
		local remote, uids = self, first
		task.defer(function()
			local uid = uids[1]
			local pet = uid and Library.PetCmds.Get(uid)
			if not pet or pet.r or pet.dm then return end
			local which = pet.g and "rainbowRemote" or "goldRemote"
			s[which] = remote
		end)
		return
	end

	-- возможное удаление петов (массив uid).
	-- 1) в инвентаре должен быть включён режим удаления (кнопка Delete/Cancel видна),
	-- 2) пет должен реально существовать до вызова,
	-- 3) все эти петы должны реально пропасть из инвентаря. Иначе Remote не запоминаем.
	local okV, vis = pcall(function() return Library.GUI.Inventory.Bottom.VerifyDelete.Visible end)
	if okV and vis ~= true then return end

	local remote, list = self, table.clone(first)
	if not Library.PetCmds.Get(list[1]) then return end
	task.spawn(function()
		local t0 = os.clock()
		while os.clock() - t0 < 6 do
			task.wait(0.25)
			local save = Library.Save.Get()
			if save then
				local present = {}
				for _, pet in ipairs(save.Pets) do present[pet.uid] = true end
				local allGone = true
				for _, u in ipairs(list) do
					if present[u] then allGone = false break end
				end
				if allGone then
					s.deleteRemote = remote
					s.deleteDirectFailed = false
					return
				end
			end
		end
	end)
end

if not env[HOOK_KEY] then
	env[HOOK_KEY] = true
	local old
	old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
		local method = getnamecallmethod()
		if (method == "InvokeServer" or method == "FireServer") and not checkcaller() then
			local h = env[HANDLER_KEY]
			if h then pcall(h, self, method, ...) end
		end
		return old(self, ...)
	end))
end

table.insert(state.connections, UIS.InputBegan:Connect(function(input, processed)
	if processed then return end
	if input.KeyCode == STOP_KEY then
		stop("stop key pressed (" .. STOP_KEY.Name .. ")")
	elseif input.KeyCode == SKIP_KEY and state.running then
		state.skipRequested = true
	end
end))

-- ===== управление переменной _G.AutoIndexFarm =====
-- Следит за переменной: true -> запускает основной цикл, false -> останавливает его.
-- Основной цикл можно включать и выключать сколько угодно раз.
local function resetRunState()
	state.lastEgg, state.lastArea, state.lastWorld, state.atMachine = nil, nil, nil, nil
	state.skipRequested, state.pinned = false, nil
	snapUids, snapTries = nil, 0
	pcall(CF.reset)
end

startIndexWatcher() -- один раз за запуск скрипта (раньше стартовал внутри main)

-- ===== сторож: нет реального прогресса слишком долго -> перезапуск основного цикла =====
X.STUCK_TIME = X.STUCK_TIME or 120 -- сек без открытий / изменения петов, индекса, валюты, очереди Dark Matter

function X.progressSig()
	local save = Library.Save.Get()
	local t = state.curTarget
	local okC, cur = pcall(getCurrency, t and t.currency)
	local okQ, q = pcall(DM.queueCount)
	local uids = 0
	for _, pet in ipairs(save and save.Pets or {}) do
		uids += string.byte(pet.uid, -1) or 1
	end
	return table.concat({ openCount, save and #save.Pets or 0, uids,
		save and #save.Collection or 0, tostring(okC and cur), tostring(okQ and q) }, "|")
end

function X.restart(reason)
	warn("[IndexFarm] перезапуск: " .. reason)
	logEvent("Auto-restart: " .. reason)
	if state.mainThread then pcall(task.cancel, state.mainThread) end
	state.running, state.mainActive, state.promptActive = false, false, false
	Library.Variables.UsingMachine = false
	Library.Variables.Teleporting = false
	table.clear(machineCache)
	table.clear(machineFail)
	DM.forceArea = nil
	pcall(harvest) -- не теряем учёт выбитых петов
end

function X.watch()
	local now = os.clock()
	local status = tostring(state.status)
	-- законное ожидание: таймер Dark Matter или твоё ручное действие
	local waiting = state.promptActive or status:find("Waiting for Dark Matter", 1, true)
		or status:find("retrying to collect", 1, true)
	local ok, sig = pcall(X.progressSig)
	if not state.running or waiting or (ok and sig ~= X.lastSig) then
		X.lastSig, X.lastProgress = ok and sig or nil, now
		return
	end
	if now - (X.lastProgress or now) < X.STUCK_TIME then return end
	X.lastProgress = now

	-- второй раз подряд завис на той же цели -> откладываем её
	local key = state.curTarget and state.curTarget.key
	if key and key == X.stuckKey then
		coolDown(key)
		X.stuckKey = nil
	else
		X.stuckKey = key
	end
	X.restart("нет прогресса " .. X.STUCK_TIME .. " сек (" .. status .. ")")
end

-- страховка: пока фарм идёт, персонаж не должен стоять на поверхности дольше ~1.5 сек
-- (игра иногда ставит его наверх сама: респавн, догрузка мира, свой телепорт)
function X.keepSunk()
	if not SafeTP.on() or state.tpBusy or Library.Variables.Teleporting then
		X.surfaceSince = nil
		return
	end
	local ch = player.Character
	local root = ch and ch:FindFirstChild("HumanoidRootPart")
	local hum = ch and ch:FindFirstChildOfClass("Humanoid")
	if not (root and hum and hum.Health > 0) or SafeTP.standing(root.Position) then
		X.surfaceSince = nil
		return
	end
	local now = os.clock()
	if not X.surfaceSince then
		X.surfaceSince = now
	elseif now - X.surfaceSince >= 1.5 then
		X.surfaceSince = nil
		pcall(SafeTP.sinkHere)
	end
end

-- Auto Index выключили: поднимаем игрока из-под карты наверх (на то место, где он сейчас, только на DEPTH выше),
-- снимаем ноуклип и отпускаем из коробки. Ждём, пока основной цикл реально остановится,
-- иначе он мог бы ещё раз телепортнуть и спрятать нас снова.
function X.liftUp()
	if X.lifting then return end
	X.lifting = true
	task.spawn(function()
		local t0 = os.clock()
		while (state.mainActive or state.tpBusy or Library.Variables.Teleporting) and os.clock() - t0 < 8 do
			task.wait(0.1)
		end
		X.lifting = false
		if _G.AutoIndexFarm then return end -- за это время включили снова
		local ch = player.Character
		local root = ch and ch:FindFirstChild("HumanoidRootPart")
		if not root or not SafeTP.standing(root.Position) then return end -- мы и так не под картой
		SafeTP.release()
		root.CFrame = root.CFrame + Vector3.new(0, SafeTP.DEPTH, 0)
		pcall(function()
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end)
	end)
end

state.mainActive = false
state.thread = task.spawn(function()
	while state.active do
		pcall(X.sync)
		local on = _G.AutoIndexFarm and true or false
		if state.wasOn and not on then pcall(X.liftUp) end
		-- Auto Index включили заново (было выключено) -> скипнутые цели снова доступны
		-- (авто-перезапуск сторожем сюда не попадает: переменная при нём не выключается)
		if on and not state.wasOn then table.clear(state.skippedKeys) end
		state.wasOn = on
		if on and state.running then pcall(X.keepSunk) end

		if on then
			local okW, errW = pcall(X.watch)
			if not okW then warn("[IndexFarm] сторож: " .. tostring(errW)) end
		end

		if on and not state.mainActive then
			X.lastProgress = os.clock()
			state.mainActive = true
			resetRunState()
			state.mainThread = task.spawn(function()
				local ok, err = pcall(main)
				if not ok then
					warn("[IndexFarm] ошибка: " .. tostring(err))
					logEvent("Error: " .. tostring(err))
					setStatus("Error: " .. tostring(err))
					state.running = false
					Library.Variables.UsingMachine = false
					Library.Variables.Teleporting = false
					-- до 5 перезапусков за 10 минут, потом выключаемся
					if os.clock() - (X.errSince or -1e9) > 600 then X.errSince, X.errCount = os.clock(), 0 end
					X.errCount += 1
					if X.errCount > 5 then
						_G.AutoIndexFarm = false
					else
						task.wait(3)
					end
				end
				state.mainActive = false
			end)
		elseif not on and state.running then
			state.running = false
			setStatus("Stopped (switched off)")
		end

		task.wait(0.2)
	end
end)
