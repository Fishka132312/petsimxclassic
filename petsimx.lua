local CheatName = "Evade"

-- ===== SCRIPT CACHE =====
-- Downloaded code is kept on disk for CACHE_TTL sec, so rejoins and server hops skip HTTP.da
-- After updating GitHub call _G.ClearScriptCache() (or set _G.NoScriptCache = true before running).
local CACHE_TTL = 600
local cacheDir = CheatName .. "/Cache"
local cacheHits, cacheFiles = 0, {}

local function fetch(url)
	local file = cacheDir .. "/" .. url:match("[^/]+$")
	cacheFiles[file] = true
	local saved, savedAt
	pcall(function()
		local text = readfile(file)
		local at, body = text:match("^%-%-cached:(%d+)\n(.*)$")
		saved, savedAt = body, tonumber(at)
	end)
	if saved and not _G.NoScriptCache and os.time() - savedAt < CACHE_TTL then
		cacheHits += 1
		return saved
	end
	local ok, code = pcall(function() return game:HttpGet(url) end)
	if ok and type(code) == "string" and loadstring(code) then
		pcall(function()
			if not isfolder(CheatName) then makefolder(CheatName) end
			if not isfolder(cacheDir) then makefolder(cacheDir) end
			writefile(file, "--cached:" .. os.time() .. "\n" .. code)
		end)
		return code
	end
	-- GitHub did not answer: an old copy is better than nothing
	if saved then return saved end
	error("download failed: " .. url)
end

_G.ClearScriptCache = function()
	for file in pairs(cacheFiles) do
		pcall(delfile, file)
	end
end

local Library = loadstring(fetch("https://raw.githubusercontent.com/Fishka132312/MeowlGui/refs/heads/main/source/library.lua"))()

-- ===== RUN TOKEN =====
-- Without it, re-running the GUI left old while-true loops alive
-- OLD flags: they restarted the farm with old locations and fought the new GUI.
-- Now every run gets a number, and loops live only while it is current.
local genv0 = (getgenv and getgenv()) or _G
genv0.__PetsGuiGen = (genv0.__PetsGuiGen or 0) + 1
local GUI_GEN = genv0.__PetsGuiGen

-- ===== GUI CLOSE SIGNAL =====
-- GitHub scripts (loaded below) subscribe to it and stop themselves when the GUI is closed.
-- Usage inside a GitHub script:
--   local Sig = (getgenv and getgenv() or _G).PetsSignal
--   if Sig then
--       Sig.OnClose(function() --[[ stop loops, disconnect, remove GUI ]] end)
--   end
--   -- and in loops: while not (Sig and Sig.Closed) do ... end
-- The signal is created BEFORE the scripts load, so it already exists when they start.
do
	-- GUI re-run: stop the scripts of the previous run
	local prev = genv0.PetsSignal
	if prev and not prev.Closed and prev.Fire then
		pcall(prev.Fire)
	end

	local listeners = {}
	local Sig = { Closed = false, Gen = GUI_GEN }

	-- fn is called once when the GUI closes (immediately if already closed).
	-- Returns an object with :Disconnect().
	function Sig.OnClose(fn)
		if type(fn) ~= "function" then return { Disconnect = function() end } end
		if Sig.Closed then
			task.spawn(fn)
			return { Disconnect = function() end }
		end
		local entry = { fn = fn }
		listeners[#listeners + 1] = entry
		return {
			Disconnect = function()
				entry.fn = nil
			end
		}
	end

	-- blocks the thread until the GUI is closed
	function Sig.Wait()
		while not Sig.Closed do task.wait(0.1) end
	end

	function Sig.Fire()
		if Sig.Closed then return end
		Sig.Closed = true
		for _, entry in ipairs(listeners) do
			local fn = entry.fn
			entry.fn = nil
			if fn then
				task.spawn(function()
					pcall(fn)
				end)
			end
		end
		listeners = {}
	end

	genv0.PetsSignal = Sig
end

local function alive()
	return genv0.__PetsGuiGen == GUI_GEN and not Library.Unloaded and not (genv0.PetsSignal and genv0.PetsSignal.Closed)
end

local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer


local scripts = {
  'AutoFarm/AutoCollectOrbsLootBags.lua',
  'AutoFarm/AutoFarm.lua',
  'AutoFarm/FarmStats.lua',
  'Eggs/EggsOpen.lua',
  'Eggs/JustAutoOpen.lua',
  'Auto/AutoCrafting.lua',
  'Auto/AutoIndex.lua',
  'Auto/AutoEnchant.lua',
  'Auto/AutoRankRewards.lua',
  'Misc/AntiLag.lua',
  'Custom/Teams.lua',
  'Custom/PetChanger.lua',
}

local baseUrl = 'https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/'
local failedScripts = {}

-- scripts switched off in Misc -> Script Loader. Kept in an own file because it is needed
-- before the window (and therefore the GUI config) exists
local Loader = { File = CheatName .. "/DisabledScripts.json", Names = {}, Disabled = {} }
do
	for _, path in ipairs(scripts) do
		Loader.Names[#Loader.Names + 1] = path:match("([^/]+)%.lua$")
	end
	pcall(function()
		for _, name in ipairs(game:GetService("HttpService"):JSONDecode(readfile(Loader.File))) do
			if table.find(Loader.Names, name) then Loader.Disabled[#Loader.Disabled + 1] = name end
		end
	end)
	for i = #scripts, 1, -1 do
		if table.find(Loader.Disabled, scripts[i]:match("([^/]+)%.lua$")) then
			table.remove(scripts, i)
		end
	end
end
function Loader.Off(name)
	return table.find(Loader.Disabled, name) ~= nil
end

-- ===== SCRIPT LOADING =====
-- Downloads run in parallel, then the scripts start in list order without pauses.
-- load timings in seconds, shown by _G.LoadTest()
local loadStart = os.clock()
_G.LoadStats = { Scripts = 0, Preload = 0, Total = 0, PerScript = {} }

do
	local codes, pending = {}, #scripts
	for i, scriptName in ipairs(scripts) do
		task.spawn(function()
			local ok, code = pcall(fetch, baseUrl .. scriptName)
			codes[i] = ok and code or false
			pending -= 1
		end)
	end
	local t0 = os.clock()
	while pending > 0 and os.clock() - t0 < 30 do
		task.wait()
	end

	local running = #scripts
	for i, scriptName in ipairs(scripts) do
		task.spawn(function()
			local started = os.clock()
			local ok = pcall(function()
				loadstring(codes[i])()
			end)
			if not ok then
				table.insert(failedScripts, scriptName)
			end
			_G.LoadStats.PerScript[scriptName] = os.clock() - started
			running -= 1
		end)
	end
	t0 = os.clock()
	while running > 0 and os.clock() - t0 < 30 do
		task.wait()
	end
end
_G.LoadStats.Scripts = os.clock() - loadStart

-- ===== PRELOAD: all waits happen BEFORE the window is created =====
-- The window appears complete and with the right colors instead of building up on screen.
do
	local function waitUntil(cond, max)
		local t = 0
		while not cond() and t < max do
			task.wait(0.1)
			t += 0.1
		end
	end

	local checks = 0
	local function parallel(fn)
		checks += 1
		task.spawn(function()
			pcall(fn)
			checks -= 1
		end)
	end

	-- no waiting for scripts that are switched off
	if not Loader.Off("AutoFarm") then
		waitUntil(function() return _G.PetTools end, 4)

		-- locations and coin types: present and unchanged for 1 sec (20 sec max)
		local function snapshot()
			local T = _G.PetTools
			local cm = T and T.CoinManager
			if not cm then return 0, "" end
			local loc = cm.GetLocationNames()
			local types = cm.GetCoinTypes and cm.GetCoinTypes() or {}
			return #loc, table.concat(loc, "|") .. "##" .. table.concat(types, "|")
		end
		parallel(function()
			local waited, stable, last = 0, 0, ""
			while waited < 20 do
				local n, sig = snapshot()
				if n > 0 and sig == last then
					stable += 0.25
					if stable >= 1 then break end
				else
					stable, last = 0, sig
				end
				task.wait(0.25)
				waited += 0.25
			end
		end)

		-- equipped pets: present and unchanged for 1 sec (10 sec max)
		-- (waiting only for n > 0 built the window with part of the pets loaded, so the slider got a lower max)
		parallel(function()
			local waited, stable, last = 0, 0, -1
			while waited < 10 do
				local T = _G.PetTools
				local n = 0
				if T and T.GetPetCount then
					local ok, v = pcall(T.GetPetCount)
					if ok and type(v) == "number" then n = v end
				end
				if n > 0 and n == last then
					stable += 0.25
					if stable >= 1 then break end
				else
					stable, last = 0, n
				end
				task.wait(0.25)
				waited += 0.25
			end
		end)
	end

	if not Loader.Off("EggsOpen") then parallel(function()
		waitUntil(function() return _G.EggTools end, 4)

		-- eggs on the map (up to 10 sec)
		waitUntil(function()
			local E = _G.EggTools
			return E and #E.GetEggNames() > 0
		end, 10)
	end) end

	while checks > 0 do
		task.wait(0.05)
	end
end
_G.LoadStats.Total = os.clock() - loadStart
_G.LoadStats.Preload = _G.LoadStats.Total - _G.LoadStats.Scripts

Library.Folders = {
    Directory = CheatName,
    Configs = CheatName .. "/Configs",
    Assets = CheatName .. "/Assets",
}

-- ===== THEME =====
-- Set THEME to: "Neon" | "Ocean" | "Toxic" | "Sunset" | "Rose"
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
-- ===== FIX 1: do not show the GUI until the saved preset is applied =====
-- The ScreenGui is hidden BEFORE the window is created so it never flashes.
local Holder = Library.Holder and Library.Holder.Instance
local Window
local guiRevealed = false
local hasPreset = false

pcall(function()
	local name = Library:GetAutoLoadConfig()
	hasPreset = name ~= nil and isfile(Library.Folders.Configs .. "/" .. name)
end)

local function revealGui()
	if guiRevealed then return end
	guiRevealed = true
	if Holder then Holder.Enabled = true end
	if Window and not Window.IsOpen and not Library.StartHidden then
		pcall(Window.RawSetOpen, Window, true)
	end
end

if hasPreset and Holder then
	Holder.Enabled = false
	task.delay(25, revealGui) -- fallback: if the script fails, the GUI is still shown
end

Window = Library:Window({
    Name = "Pet Sim X",
    SubName = "Meowl Sploit",
    Logo = "https://i.postimg.cc/R09KZw72/Bez-imeni-1.png"
})

-- ===== FIX 2: loading a preset no longer closes the window =====
-- Reason: the config holds the menu keybind (MenuBind). On load it calls its callback,
-- which toggles (Toggle) or closes (Hold) the window: it got hidden and only Z could open it.
-- Window:SetOpen is blocked while LoadConfig runs.
local loadingPreset = 0
do
	local origLoad = Library.LoadConfig
	Library.LoadConfig = function(self, ...)
		loadingPreset += 1
		local ok, a, b = pcall(origLoad, self, ...)
		task.delay(0.5, function() loadingPreset -= 1 end)
		if not ok then error(a, 0) end
		return a, b
	end

	local origSetOpen = Window.SetOpen
	Window.RawSetOpen = origSetOpen
	Window.SetOpen = function(self, Bool)
		if loadingPreset > 0 then return end
		return origSetOpen(self, Bool)
	end
end



-- on GUI close turn off all enabled toggles (their callbacks stop the modules) and module windows
do
	local origUnload = Library.Unload
	Library.Unload = function(self, ...)
		local enabled = {}
		for flag, value in pairs(self.Flags) do
			if value == true and self.SetFlags[flag] then
				table.insert(enabled, self.SetFlags[flag])
			end
		end
		for _, set in ipairs(enabled) do
			pcall(set, false)
		end

		-- windows opened by buttons (not toggles)
		if _G.AutoEnchantGui then _G.AutoEnchantGui = false end
		if _G.PetsChancesGui then _G.PetsChancesGui = false end

		-- signal to all GitHub scripts: the GUI is closed, finish your work
		local sig = genv0.PetsSignal
		if sig and sig.Fire then pcall(sig.Fire) end

		return origUnload(self, ...)
	end
end

-- The window was created hidden. If the ScreenGui was disabled and centering failed
-- (size 0), center again with the GUI enabled for a moment.
if hasPreset and Holder then
	local main = Window.Items and Window.Items["MainFrame"] and Window.Items["MainFrame"].Instance
	if main and main.AbsoluteSize.X == 0 then
		Holder.Enabled = true
		main.AnchorPoint = Vector2.new(0.5, 0.5)
		main.Position = UDim2.new(0.5, 0, 0.5, 0)
		task.wait()
		pcall(function() Window:SetCenter() end)
		Holder.Enabled = false
	end
end

-------------------------Helpers-----------------------

-- Converts a dropdown value to a list of strings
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

local function sameList(a, b)
	if #a ~= #b then return false end
	for i = 1, #a do
		if a[i] ~= b[i] then return false end
	end
	return true
end

-- "Growing" list: names are only added, never removed.
-- Locations come from live coins on the map, so the list flickered (a location without coins vanished),
-- and every flicker called Refresh, which in this library CLEARS the selection and the flag.
local function newStableList(fetch)
	local known, list = {}, {}
	local self = {}
	function self.add(names)
		local changed = false
		for _, n in ipairs(names or {}) do
			if type(n) == "string" and n ~= "" and not known[n] then
				known[n] = true
				list[#list + 1] = n
				changed = true
			end
		end
		return changed
	end
	-- forget everything collected (world change: old world locations are no longer needed)
	function self.reset()
		known, list = {}, {}
	end
	function self.items()
		local out, seen = {}, {}
		for _, n in ipairs(fetch()) do
			if known[n] and not seen[n] then seen[n] = true; out[#out + 1] = n end
		end
		for _, n in ipairs(list) do
			if not seen[n] then seen[n] = true; out[#out + 1] = n end
		end
		return out
	end
	return self
end

-- Refreshes the dropdown ONLY when new names appear, then restores the selection.
-- Selected names (including those from a saved preset) are always in the list.
local function startListSync(dropdown, stable, getSelected, fetch, getWorld, onPrune)
	local dirty = false
	-- World change: the location list starts over (new world only), the old selection is cleared.
	-- Wait until the new world coins load and their set stops changing (20 sec max).
	local lastWorld, settling, settleSince, oldSig, lastSig = nil, false, 0, nil, nil
	task.spawn(function()
		while alive() do
			task.wait(settling and 1 or 3)
			pcall(function()
				if getWorld then
					local w = getWorld()
					if w ~= nil then
						if lastWorld ~= nil and w ~= lastWorld then
							settling, settleSince, lastSig = true, os.clock(), nil
							oldSig = table.concat(fetch(), "|")
						end
						lastWorld = w
					end
				end

				if settling then
					local cur = fetch()
					local sig = table.concat(cur, "|")
					local timeout = os.clock() - settleSince > 20
					local settled = #cur > 0 and sig ~= oldSig and sig == lastSig
					lastSig = sig
					if settled or timeout then
						settling = false
						if #cur > 0 and sig ~= oldSig then
							stable.reset()
							stable.add(cur)
							local inList, keep = {}, {}
							for _, n in ipairs(stable.items()) do inList[n] = true end
							for _, n in ipairs(getSelected()) do
								if inList[n] then keep[#keep + 1] = n end
							end
							if onPrune then onPrune(keep) end
							dirty = true
						end
					else
						return -- the world is still loading: touch nothing yet
					end
				end

				if stable.add(fetch()) then dirty = true end
				if stable.add(getSelected()) then dirty = true end
				if dirty and not dropdown.IsOpen then
					dirty = false
					dropdown:Refresh(stable.items(), table.clone(getSelected()))
				end
			end)
		end
	end)
end

-- Update the dropdown list (pick the method the library has)
local function pushItems(dropdown, items)
	for _, method in ipairs({ "Refresh", "SetItems", "SetOptions", "SetValues" }) do
		if type(dropdown[method]) == "function" then
			if pcall(dropdown[method], dropdown, items) then
				return true
			end
		end
	end
	return false
end

-- After any farm setting change restart it softly (like toggling the checkbox off/on).
-- Debounce: while a slider is moving the restart is delayed and fires once after a pause.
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

local EventCat = Window:Category("Event")
local MainCat = Window:Category("Main")

-- created first, so it is open on launch
local EventPage = Window:Page({
		Name = "Auto Farm",
		Icon = "https://files.catbox.moe/45tmdr.png",
		Category = MainCat
})

local NoEventPage = Window:Page({
	Name = "Event",
	Icon = "https://files.catbox.moe/omancx.png",
	Category = EventCat
})

do
	local section = NoEventPage:Section({ Name = "Gingerbread Chest", Side = 1, Icon = "https://files.catbox.moe/omancx.png" })
	local info = section:Paragraph({
		Name = "Gingerbread Chest",
		Text = "Legit teleport to the chest, pets break it, then you go back."
	})
	-- teleport mode from the General tab, read by AutoFarm.lua when a trip starts
	_G.GingerMode = function()
		if Library.Flags["LegitTeleport"] then return "legit" end
		if Library.Flags["SafeTeleport"] then return "safe" end
		return "plain"
	end

	_G.GingerHopOn = function()
		return Library.Flags["GingerHop"] and true or false
	end
	_G.GingerBrokenHere = nil
	_G.GingerInstantCheck = function()
		return Library.Flags["GingerInstant"] and true or false
	end
	_G.GingerLocationCheck = function()
		return Library.Flags["GingerLocations"] and true or false
	end
	-- AutoFarm.lua waits for this: teleport mode flags are applied later than GingerFarm
	_G.GingerConfigReady = false

	-- speed pause: saved to a file so it survives rejoins and server hops (expires after 1 hour)
	local pauseDir = Library.Folders.Directory .. "/Gingerbread"
	local pauseFile = pauseDir .. "/pause_" .. LocalPlayer.UserId .. ".json"
	local PauseHttp = game:GetService("HttpService")
	_G.GingerPaused, _G.GingerSpeed = false, nil
	pcall(function()
		local d = PauseHttp:JSONDecode(readfile(pauseFile))
		_G.GingerPaused = d.Paused == true and os.time() - d.At < 3600
		_G.GingerPausedLimit = tonumber(d.Limit)
	end)

	local gingerToggle = section:Toggle({
		Name = "Gingerbread Farm",
		Tooltip = "Goes to every spawned Gingerbread Chest and back. General tab: Legit Teleport = walk and send pets like a player; Safe Teleport = hide under the chest; both off = teleport straight to it",
		Flag = "GingerFarm",
		Default = false,
		Callback = function(Value)
			local af = _G.PetTools and _G.PetTools.AutoFarm
			if not (af and af.SetGinger) then
				if Value then
					Library:Notification({ Title = "Gingerbread", Description = "AutoFarm.lua is not loaded or outdated", Duration = 5 })
				end
				return
			end
			af.SetGinger(Value and not (_G.GingerPaused and Library.Flags["GingerPauseLimit"] ~= 0))
		end
	})
	section:Slider({
		Name = "Pause when faster by",
		Tooltip = "If you farm this much faster than everyone in the top 100: stops chests and server hop, does what is checked below (eggs or AutoFarm). Resumes when your speed drops to the fastest player. 0 = never pause",
		Flag = "GingerPauseLimit",
		Min = 0,
		Max = 50,
		Default = 10,
		Decimals = 1,
		Suffix = "%"
	})

	-- what to do while paused: only one of the two can be checked
	local pauseEggsToggle, pauseFarmToggle
	pauseEggsToggle = section:Toggle({
		Name = "While paused: open eggs",
		Tooltip = "Teleports to the egg selected in the Eggs tab and turns on Auto Open Eggs by itself",
		Flag = "GingerPauseEggs",
		Default = true,
		Callback = function(Value)
			if Value and pauseFarmToggle and Library.Flags["GingerPauseFarm"] then
				pcall(function() pauseFarmToggle:Set(false) end)
			end
		end
	})
	pauseFarmToggle = section:Toggle({
		Name = "While paused: AutoFarm",
		Tooltip = "Teleports to the location and turns on AutoFarm with the settings from the Auto Farm tab (locations, coin types)",
		Flag = "GingerPauseFarm",
		Default = false,
		Callback = function(Value)
			if Value and Library.Flags["GingerPauseEggs"] then
				pcall(function() pauseEggsToggle:Set(false) end)
			end
		end
	})

	-- ===== SERVER HOP: no chest -> another server =====
	local hopToggle = section:Toggle({
		Name = "Server Hop (no chest)",
		Tooltip = "Checks every world for a Gingerbread Chest, then joins a small server if there is none. Needs AutoExecute and an autoload config",
		Flag = "GingerHop",
		Default = false,
		Callback = function(Value)
			if Value and not Library.Flags["GingerFarm"] then
				pcall(function() gingerToggle:Set(true) end)
			end
		end
	})

	local locationsToggle, instantToggle
	locationsToggle = section:Toggle({
		Name = "Legit Location Check",
		Tooltip = "Server Hop: uses the teleporter to visit every location of every world. A spawned chest interrupts the check",
		Flag = "GingerLocations",
		Default = false,
		Callback = function(Value)
			if Value and instantToggle and Library.Flags["GingerInstant"] then
				pcall(function() instantToggle:Set(false) end)
			end
			if Value and not Library.Flags["GingerHop"] then
				pcall(function() hopToggle:Set(true) end)
			end
		end
	})
	instantToggle = section:Toggle({
		Name = "Instant Coin Check",
		Tooltip = "Server Hop: asks the server for the coin list right after entering a world. No chest = next world at once",
		Flag = "GingerInstant",
		Default = false,
		Callback = function(Value)
			if Value and Library.Flags["GingerLocations"] then
				pcall(function() locationsToggle:Set(false) end)
			end
			if Value and not Library.Flags["GingerHop"] then
				pcall(function() hopToggle:Set(true) end)
			end
		end
	})

	do
		local Http = game:GetService("HttpService")
		local TS = game:GetService("TeleportService")
		local REJOIN_BLOCK = 15 * 60 -- do not rejoin the same server for this many seconds
		local dir = Library.Folders.Directory .. "/Gingerbread"
		local file = dir .. "/visited.json"

		local function wanted()
			if not (alive() and Library.Flags["GingerHop"] and Library.Flags["GingerFarm"]) or _G.GingerPaused then return false end
			local af = _G.PetTools and _G.PetTools.AutoFarm
			if af ~= nil and _G.GingerBrokenHere then return true end
			return af ~= nil and af.GingerState ~= nil and af.GingerState() ~= "chest" and not _G.RankTripBusy
		end

		local function note(text)
			Library:Notification({ Title = "Server Hop", Description = text, Duration = 4 })
		end

		local function loadVisited()
			local list = {}
			pcall(function()
				for id, at in pairs(Http:JSONDecode(readfile(file))) do
					if os.time() - at < REJOIN_BLOCK then list[id] = at end
				end
			end)
			list[game.JobId] = os.time()
			pcall(function()
				if not isfolder(Library.Folders.Directory) then makefolder(Library.Folders.Directory) end
				if not isfolder(dir) then makefolder(dir) end
				writefile(file, Http:JSONEncode(list))
			end)
			return list
		end

		local function getServers(cursor)
			local url = ("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&excludeFullGames=true&limit=100"):format(game.PlaceId)
			if cursor then url ..= "&cursor=" .. Http:UrlEncode(cursor) end
			local ok, data = pcall(function() return Http:JSONDecode(game:HttpGet(url)) end)
			if ok and type(data) == "table" and data.data then return data end
		end

		-- the first page of servers is loaded in advance so the hop does not wait for HTTP
		local cached, cachedAt, fetching = nil, 0, false
		local function prefetch()
			if fetching or os.clock() - cachedAt < 45 then return end
			fetching = true
			task.spawn(function()
				local data = getServers()
				if data then cached = data end
				cachedAt = os.clock()
				fetching = false
			end)
		end

		-- test: age and size of the preloaded server list
		_G.ServerCacheTest = function()
			local text = cached and string.format("%d servers, %.0f s old", #cached.data, os.clock() - cachedAt) or "no server list yet"
			note(text)
			return text
		end

		local function hop()
			local visited = loadVisited()
			local failed = false
			local conn = TS.TeleportInitFailed:Connect(function(player, result, msg)
				if player == LocalPlayer then
					failed = true
				end
			end)
			pcall(function()
				local cursor
				for _ = 1, 3 do
					if not wanted() then return end
					local list
					if not cursor and cached and os.clock() - cachedAt < 60 then
						list, cached, cachedAt = cached, nil, 0
					else
						list = getServers(cursor)
					end
					if not list then return end
					local servers = {}
					for _, s in ipairs(list.data) do
						if not visited[s.id] and s.playing and s.playing < s.maxPlayers - 1 then
							table.insert(servers, s)
						end
					end
					table.sort(servers, function(x, y) return x.playing < y.playing end)
					for _, s in ipairs(servers) do
						if not wanted() then return end -- a chest appeared or the checkbox was turned off
						failed = false
						if _G.GingerBrokenAt then
							note(string.format("Hop %.2f s after the chest", os.clock() - _G.GingerBrokenAt))
							_G.GingerBrokenAt = nil
						end
						local ok, err = pcall(function()
							TS:TeleportToPlaceInstance(game.PlaceId, s.id, LocalPlayer)
						end)
						if not ok then failed = true end
						local t = os.clock()
						while not failed and os.clock() - t < 10 do task.wait(0.1) end
						local quick = _G.GingerNoDelay ~= false
						task.wait(quick and 0.1 or 1)
					end
					cursor = list.nextPageCursor
					if not cursor then return end
					task.wait(2)
				end
			end)
			conn:Disconnect()
		end

		-- test: checks all worlds without hopping (Gingerbread Farm must be on)
		_G.GingerSweepTest = function()
			local af = _G.PetTools and _G.PetTools.AutoFarm
			local result = af and af.GingerSweep and af.GingerSweep() or "AutoFarm.lua is outdated"
			note("Sweep result: " .. result .. " | Worlds: " .. table.concat(_G.GingerSweepWorlds or {}, ", "))
			return result
		end

		task.spawn(function()
			if not game:IsLoaded() then game.Loaded:Wait() end
			local loadingSince
			while alive() do
				task.wait(0.1)
				local ok, err = pcall(function()
					if Library.Flags["GingerHop"] and Library.Flags["GingerFarm"] then prefetch() end
					if not wanted() then loadingSince = nil return end
					if _G.GingerBrokenHere then
						note("Chest broken, hopping")
						hop()
						loadingSince = nil
						if wanted() then task.wait(10) end -- no server found: pause and retry
						return
					end
					if _G.PetTools.AutoFarm.GingerState() == "loading" then
						loadingSince = loadingSince or os.clock()
						if os.clock() - loadingSince < 60 then return end
					else
						loadingSince = nil
					end
					local af = _G.PetTools.AutoFarm
					if not af.GingerSweep then
						note("AutoFarm.lua is outdated, update it on GitHub")
						task.wait(20)
						return
					end
					local result = af.GingerSweep(function()
						return alive() and Library.Flags["GingerHop"] and Library.Flags["GingerFarm"] and not _G.GingerPaused
					end)
					if result ~= "empty" then return end
					note("No chest in any world, hopping")
					hop()
					if wanted() then task.wait(20) end -- no server found: pause and retry
				end)
				if not ok then end
			end
		end)
	end

	task.spawn(function()
		while alive() do
			task.wait(1)
			local af = _G.PetTools and _G.PetTools.AutoFarm
			if af and af.GetGingerStatus then
				pcall(function()
					info:SetText(_G.GingerPaused and "Paused: you farm too fast" or af.GetGingerStatus())
				end)
			end
		end
	end)

	do
		local gameLibrary
		local savedAt, atEggWorld, retryAt, warnedEgg = 0, nil, 0, false

		local function note(text)
			Library:Notification({ Title = "Speed Pause", Description = text, Duration = 8 })
		end

		local function save()
			savedAt = os.time()
			pcall(function()
				if not isfolder(Library.Folders.Directory) then makefolder(Library.Folders.Directory) end
				if not isfolder(pauseDir) then makefolder(pauseDir) end
				writefile(pauseFile, PauseHttp:JSONEncode({ Paused = _G.GingerPaused, At = savedAt, Limit = _G.GingerPausedLimit }))
			end)
		end

		local function lib()
			if not gameLibrary then
				local fw = game:GetService("ReplicatedStorage"):FindFirstChild("Framework")
				local m = fw and fw:FindFirstChild("Library")
				if m then gameLibrary = require(m) end
			end
			return gameLibrary
		end

		-- eggsOwned: the pause turned Auto Open Eggs on; farmWasOn: the pause turned AutoFarm off
		local eggsOwned, farmWasOn, eggsRetryAt = false, false, 0

		local function openEggs()
			if Library.Flags["AutoOpenEggs"] or os.clock() < eggsRetryAt or not _G.SetAutoOpenEggs then return end
			eggsRetryAt = os.clock() + 15
			_G.SetAutoOpenEggs(true)
			eggsOwned = Library.Flags["AutoOpenEggs"] and true or false
		end

		local function stopPauseEggs()
			eggsRetryAt = 0
			if eggsOwned and _G.SetAutoOpenEggs then
				eggsOwned = false
				_G.SetAutoOpenEggs(false)
			end
			if farmWasOn and _G.SetPetsAutoFarm then
				farmWasOn = false
				_G.SetPetsAutoFarm(true)
			end
		end

		-- teleports to the world of the selected egg (pad or cannon) and stands next to it
		local function goToEgg(af)
			local eggs, L = _G.EggTools, lib()
			if not (eggs and eggs.TeleportToEgg and L and L.Directory and af.LegitTeleport) then return end
			local egg = normalize(Library.Flags["EggSelected"])[1] or eggs.GetLearnedEgg()
			local def = egg and L.Directory.Eggs[egg]
			local area = def and def.area and L.Directory.Areas[def.area]
			if not area then
				if not warnedEgg then
					warnedEgg = true
					note("Select an egg in the Eggs tab")
				end
				return
			end
			-- AutoFarm would pull the player back to the farm location
			if Library.Flags["PetsAutoFarm"] and _G.SetPetsAutoFarm then
				farmWasOn = true
				_G.SetPetsAutoFarm(false)
			end
			-- already there with the same egg
			if atEggWorld == egg and L.WorldCmds.Get() == area.world then
				openEggs()
				return
			end
			if os.clock() < retryAt or _G.GingerBusy or _G.RankTripBusy then return end
			retryAt = os.clock() + 15

			_G.GingerBusy, _G.RankTripBusy = true, true
			pcall(function()
				pcall(af.SafeStop)
				af.NewCommand()
				local function still()
					return alive() and _G.GingerPaused
				end
				if not af.LegitTeleport(def.area, still) then return end
				local t0 = os.clock()
				while still() and os.clock() - t0 < 12 do
					task.wait(1)
					if eggs.TeleportToEgg(egg) then
						atEggWorld = egg
						break
					end
				end
			end)
			_G.GingerBusy, _G.RankTripBusy = false, false

			if atEggWorld == egg and _G.GingerPaused then openEggs() end
		end

		local farmReady, farmOwned, warnedFarm = false, false, false

		-- turns AutoFarm off only if the pause turned it on
		local function stopPauseFarm()
			farmReady = false
			if farmOwned and _G.SetPetsAutoFarm then
				farmOwned = false
				_G.SetPetsAutoFarm(false)
			end
		end

		-- teleports to the world of the first selected location, then turns AutoFarm on
		local function goToFarm(af)
			local L = lib()
			if not (L and L.Directory and af.LegitTeleport and _G.SetPetsAutoFarm) then return end
			if farmReady and Library.Flags["PetsAutoFarm"] then return end
			if os.clock() < retryAt or _G.GingerBusy or _G.RankTripBusy then return end
			local area = normalize(Library.Flags["FarmLocations"])[1]
			if not area then
				if not warnedFarm then
					warnedFarm = true
					note("Select a location in the Auto Farm tab")
				end
				return
			end
			retryAt = os.clock() + 15

			local arrived = true
			if L.Directory.Areas[area] then
				_G.GingerBusy, _G.RankTripBusy = true, true
				local ok, res = pcall(function()
					pcall(af.SafeStop)
					af.NewCommand()
					return af.LegitTeleport(area, function()
						return alive() and _G.GingerPaused
					end)
				end)
				_G.GingerBusy, _G.RankTripBusy = false, false
				arrived = ok and res == true
			end
			if not (arrived and _G.GingerPaused) then return end

			farmReady = true
			if not Library.Flags["PetsAutoFarm"] then
				farmOwned = true
				_G.SetPetsAutoFarm(true)
			end
		end

		task.spawn(function()
			while alive() do
				task.wait(2)
				pcall(function()
					local af = _G.PetTools and _G.PetTools.AutoFarm
					if not (af and af.SetGinger) then return end
					local mode = (Library.Flags["GingerPauseFarm"] and "farm") or (Library.Flags["GingerPauseEggs"] and "eggs") or nil
					if not (_G.GingerPaused and mode == "farm") then stopPauseFarm() end
					if not (_G.GingerPaused and mode == "eggs") then stopPauseEggs() end
					if mode ~= "eggs" then atEggWorld = nil end
					local farmOn = Library.Flags["GingerFarm"]
					local limit = tonumber(Library.Flags["GingerPauseLimit"]) or 10
					if not (farmOn and limit > 0) then
						-- config is applied late: keep the saved pause while the checkboxes are still off
						if _G.GingerPaused and farmOn then
							_G.GingerPaused, atEggWorld = false, nil
							save()
							af.SetGinger(true)
						end
						return
					end

					local speed = _G.GingerSpeed
					if speed and os.time() - speed.At < 180 then
						if not _G.GingerPaused and speed.Mine > speed.Fastest * (1 + limit / 100) then
							_G.GingerPaused, atEggWorld, retryAt = true, nil, 0
							_G.GingerPausedLimit = limit
							save()
							note("You farm " .. limit .. "% faster than everyone, farm paused")
						elseif _G.GingerPaused and (speed.Mine <= speed.Fastest
							-- the slider was raised during the pause and the speed fits the new limit
							or (limit > (_G.GingerPausedLimit or limit) and speed.Mine <= speed.Fastest * (1 + limit / 100))) then
							_G.GingerPaused, atEggWorld = false, nil
							save()
							note("Speed is normal again, farm resumed")
							af.SetGinger(true)
						end
					end

					if _G.GingerPaused then
						if os.time() - savedAt >= 60 then save() end
						af.SetGinger(false)
						if mode == "farm" then
							goToFarm(af)
						elseif mode == "eggs" then
							goToEgg(af)
						end
					else
						af.SetGinger(true)
					end
				end)
			end
		end)
	end
end

-- ===== LOCAL GINGERBREAD COUNTER =====
-- Counts balance gains on the client and compares them with the leaderboard score. Survives server hops.
do
	local section = NoEventPage:Section({ Name = "Gingerbread Counter", Side = 1, Icon = "https://files.catbox.moe/omancx.png" })
	local text = section:Paragraph({ Name = "Local count", Text = "Waiting for balance..." })
	local Http = game:GetService("HttpService")
	local dir = Library.Folders.Directory .. "/Gingerbread"
	local file = dir .. "/counter_" .. LocalPlayer.UserId .. ".json"
	local RESET_AFTER = 3600 -- a counter older than this starts from zero
	_G.GingerBoardScore = nil

	local data
	local function fresh()
		return { Gained = 0, Chests = 0, LastChest = 0, Balance = nil, BoardStart = nil, At = os.time() }
	end
	pcall(function()
		local d = Http:JSONDecode(readfile(file))
		if os.time() - d.At < RESET_AFTER then data = d end
	end)
	data = data or fresh()

	local function save()
		data.At = os.time()
		pcall(function()
			if not isfolder(Library.Folders.Directory) then makefolder(Library.Folders.Directory) end
			if not isfolder(dir) then makefolder(dir) end
			writefile(file, Http:JSONEncode(data))
		end)
	end

	local gameLibrary, currency
	local function balance()
		local ok, value = pcall(function()
			if not gameLibrary then
				gameLibrary = require(game:GetService("ReplicatedStorage").Framework.Library)
			end
			local L = gameLibrary
			if not currency then
				for name in pairs(L.Directory.Currency) do
					if name:lower():find("ginger", 1, true) then currency = name end
				end
			end
			local stats = L.Save.Get()
			local def = L.Directory.Currency[currency]
			if L.Shared.IsHardcore and def.HardcoreSeparate then
				return stats.HardcoreCurrency[currency] or 0
			end
			return stats[currency] or 0
		end)
		return ok and tonumber(value) or nil
	end

	local function sample()
		local now = balance()
		if not now then return false end
		-- only gains are counted, spending does not lower the total
		if data.Balance and now > data.Balance then
			data.Gained += now - data.Balance
			data.LastChest += now - data.Balance
		end
		local changed = now ~= data.Balance
		data.Balance = now
		return changed
	end

	-- called by AutoFarm.lua when a chest is broken
	_G.GingerOnBroken = function()
		sample()
		data.Chests += 1
		data.LastChest = 0
		save()
	end

	local function num(n)
		return (tostring(math.floor(n)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^(%-?),", "%1"))
	end

	section:Button({
		Name = "Reset counter",
		Callback = function()
			data = fresh()
			sample()
			data.BoardStart = _G.GingerBoardScore
			save()
		end
	})

	task.spawn(function()
		local savedAt = 0
		while alive() do
			task.wait(0.25)
			pcall(function()
				if sample() or os.time() - savedAt >= 30 then
					savedAt = os.time()
					save()
				end
				local board = _G.GingerBoardScore
				if board and not data.BoardStart then
					data.BoardStart = board
					save()
				end
				local lines = {
					"Balance: " .. (data.Balance and num(data.Balance) or "not found"),
					"Gained: +" .. num(data.Gained),
					"Chests broken: " .. data.Chests .. "  |  since last: +" .. num(data.LastChest),
				}
				if board and data.BoardStart then
					local counted = board - data.BoardStart
					lines[#lines + 1] = "Leaderboard: +" .. num(counted)
					lines[#lines + 1] = "Difference: " .. num(data.Gained - counted)
				else
					lines[#lines + 1] = "Leaderboard: collecting data..."
				end
				text:SetText(table.concat(lines, "\n"))
			end)
		end
	end)
end

-- ===== GINGERBREAD LEADERBOARD =====
-- BIG Games public API: GET /v1/leaderboards/:id?page&pageSize (max 100) and /:id/players/:userId, cached for 60s.
do
local LB = { Board = "PSXRebornGingerbread", Base = "https://ps99.biggamesapi.io/v1/leaderboards/", Rows = 50, Interval = 20, Ids = {}, Scores = {} }
local LBHttp = game:GetService("HttpService")

-- history of my own score: saved to <config folder>/Leaderboard/Gingerbread_<UserId>.json (name, rank, score), drawn by the Chart below
local LBStore = { Dir = Library.Folders.Directory .. "/Leaderboard", Every = 300, Keep = 30 * 86400, Points = {} }   -- point = { unixTime, score, rank }
LBStore.File = LBStore.Dir .. "/Gingerbread_" .. LocalPlayer.UserId .. ".json"
local lbFiles = writefile and readfile and isfile and makefolder and isfolder

if lbFiles then
	pcall(function()
		if not isfile(LBStore.File) then return end
		local d = LBHttp:JSONDecode(readfile(LBStore.File))
		if type(d) ~= "table" or type(d.Points) ~= "table" then return end
		for _, p in ipairs(d.Points) do
			if type(p) == "table" and tonumber(p[1]) and tonumber(p[2]) then
				LBStore.Points[#LBStore.Points + 1] = { tonumber(p[1]), tonumber(p[2]), tonumber(p[3]) }
			end
		end
	end)
end

local function lbSave()
	if not lbFiles then return end
	pcall(function()
		if not isfolder(Library.Folders.Directory) then makefolder(Library.Folders.Directory) end
		if not isfolder(LBStore.Dir) then makefolder(LBStore.Dir) end
		writefile(LBStore.File, LBHttp:JSONEncode({
			Name = LocalPlayer.Name, DisplayName = LocalPlayer.DisplayName, UserId = LocalPlayer.UserId,
			Board = LB.Board, Points = LBStore.Points
		}))
	end)
end

local LBSection = NoEventPage:Section({ Name = "Gingerbread Leaderboard", Side = 2, Icon = "https://files.catbox.moe/61a2kb.png" })
local LBMe = LBSection:Paragraph({ Name = LocalPlayer.Name .. " (you)", Text = "-" })
local LBProgress = LBSection:Paragraph({ Name = "Progress", Text = "-" })
-- needs the Chart element in library.lua; without it the history is still saved to the file
local LBChart = LBSection.Chart and LBSection:Chart({
	Name = LocalPlayer.Name .. " - score",
	Flag = "GingerLbChartRange",
	Height = 120,
	Default = "24H",
	MaxStored = 10000,
	Points = LBStore.Points
}) or nil
local LBTop = LBSection:Paragraph({ Name = "Top " .. LB.Rows, Text = "-" })

local function lbGet(path)
	local ok, body = pcall(function() return game:HttpGet(LB.Base .. path) end)
	if not ok then return nil end
	local okJ, json = pcall(LBHttp.JSONDecode, LBHttp, body)
	if not okJ or type(json) ~= "table" or json.status ~= "ok" then return nil end
	return json.data
end

local function lbNum(n)
	local s = tostring(math.floor(tonumber(n) or 0))
	local r = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (r:gsub("^,", ""))
end

local function lbSet(paragraph, text)
	pcall(function() paragraph:SetText(text) end)
end

-- farm speed: score samples { unixTime, score } per UserId for the last hour, saved so they survive server hops
LB.Hist, LB.HistFile, LB.HistSaved = {}, LBStore.Dir .. "/Rates.json", 0
if lbFiles then
	pcall(function()
		if not isfile(LB.HistFile) then return end
		local d = LBHttp:JSONDecode(readfile(LB.HistFile))
		if type(d) == "table" then LB.Hist = d end
	end)
end

function LB.Sample(userId, value)
	value = tonumber(value)
	if not value then return end
	local key, now = tostring(userId), os.time()
	local list = LB.Hist[key] or {}
	LB.Hist[key] = list
	while list[1] and now - list[1][1] > 3600 do table.remove(list, 1) end
	local n = #list
	-- keep one point per minute, the newest point always holds the latest score
	if n >= 2 and now - list[n - 1][1] < 60 then
		list[n] = { now, value }
	else
		list[n + 1] = { now, value }
	end
end

-- points per hour, nil if the samples cover less than minSpan seconds or are outdated
function LB.PerHour(userId, minSpan)
	local list = LB.Hist[tostring(userId)]
	if not list or #list < 2 then return nil end
	local first, last = list[1], list[#list]
	local span = last[1] - first[1]
	if span < (minSpan or 180) or os.time() - last[1] > 300 then return nil end
	return math.max(last[2] - first[2], 0) / span * 3600
end

function LB.Rate(userId)
	local perHour = LB.PerHour(userId)
	if not perHour then return "" end
	return "  [" .. lbNum(perHour) .. "/h, " .. lbNum(perHour / 60) .. "/min]"
end

function LB.SaveRates()
	local now = os.time()
	if not lbFiles or now - LB.HistSaved < 60 then return end
	LB.HistSaved = now
	for key, list in pairs(LB.Hist) do
		if not list[#list] or now - list[#list][1] > 3600 then LB.Hist[key] = nil end
	end
	pcall(function()
		if not isfolder(Library.Folders.Directory) then makefolder(Library.Folders.Directory) end
		if not isfolder(LBStore.Dir) then makefolder(LBStore.Dir) end
		writefile(LB.HistFile, LBHttp:JSONEncode(LB.Hist))
	end)
end

-- "#rank - score" for a UserID; withGap adds how much is needed to pass the player above
local function lbPlayerText(userId, withGap)
	local data = lbGet(LB.Board .. "/players/" .. userId)
	local entry = data and data.entry
	if not entry then return "Not in the top 10,000 (or request failed)" end
	LB.Sample(userId, entry.Value)
	local text = "#" .. entry.Rank .. "  -  " .. lbNum(entry.Value) .. LB.Rate(userId)
	if withGap and entry.Rank > 1 then
		-- pageSize 1 + page = rank-1 gives exactly the row above
		local above = lbGet(LB.Board .. "?page=" .. (entry.Rank - 1) .. "&pageSize=1")
		local row = above and above.entries and above.entries[1]
		if row then text = text .. "\nTo pass #" .. row.Rank .. ": " .. lbNum(row.Value - entry.Value + 1) end
	end
	return text, entry
end

-- progress over a period: baseline = last saved point at or before (now - secs); if tracking is younger, the first saved point
local function lbBaseline(secs)
	local pts = LBStore.Points
	if #pts == 0 then return nil end
	local cut = os.time() - secs
	for i = #pts, 1, -1 do
		if pts[i][1] <= cut then return pts[i], false end
	end
	return pts[1], true
end

local function lbSpan(s)
	if s < 3600 then return math.floor(s / 60) .. " min" end
	if s < 172800 then return string.format("%.1f h", s / 3600) end
	return string.format("%.1f d", s / 86400)
end

local function lbSigned(n)
	return (n > 0 and "+" or n < 0 and "-" or "") .. lbNum(math.abs(n))
end

local function lbProgressText(rank, value)
	local lines = {}
	for _, p in ipairs({ { "24h", 86400 }, { "7d", 604800 } }) do
		local base, partial = lbBaseline(p[2])
		local age = base and os.time() - base[1] or 0
		if base and age >= 60 then
			local moved = (base[3] or rank) - rank
			local note = (partial or age > p[2] * 1.25) and ("  (" .. lbSpan(age) .. " of data)") or ""
			lines[#lines + 1] = string.format("%s: %s pts  |  rank %s%s", p[1], lbSigned(value - base[2]),
				moved > 0 and ("up " .. moved) or moved < 0 and ("down " .. -moved) or "same", note)
		else
			lines[#lines + 1] = p[1] .. ": collecting data..."
		end
	end
	return table.concat(lines, "\n")
end

-- one saved point per LBStore.Every sec (rank + score), old points (> LBStore.Keep) are dropped
local function lbRecord(rank, value)
	local now = os.time()
	local last = LBStore.Points[#LBStore.Points]
	if last and now - last[1] < LBStore.Every then return end
	LBStore.Points[#LBStore.Points + 1] = { now, value, rank }
	local cut = now - LBStore.Keep
	while LBStore.Points[1] and LBStore.Points[1][1] < cut do table.remove(LBStore.Points, 1) end
	lbSave()
	if LBChart then pcall(function() LBChart:AddPoint(value, now) end) end
end

local function lbTrack(entry)
	local value, rank = tonumber(entry.Value), tonumber(entry.Rank)
	if not (value and rank) then return end
	_G.GingerBoardScore = value -- read by the local counter
	lbRecord(rank, value)
	lbSet(LBProgress, lbProgressText(rank, value))
end

local function lbUserIdByName(name)
	local key = name:lower()
	if LB.Ids[key] then return LB.Ids[key] end
	local ok, id = pcall(function() return Players:GetUserIdFromNameAsync(name) end)
	if ok and id then
		LB.Ids[key] = id
		return id
	end
	return nil
end

local function lbUpdateTop()
	local top = lbGet(LB.Board .. "?page=1&pageSize=" .. LB.Rows)
	if not (top and type(top.entries) == "table") then
		lbSet(LBTop, "Request failed")
		return
	end
	local lines = {}
	for _, e in ipairs(top.entries) do
		local nm = e.DisplayName or e.Name or tostring(e.UserID)
		local idle = LB.IdleMark and LB.IdleMark(e.UserID) or ""
		LB.Sample(e.UserID, e.Value)
		lines[#lines + 1] = string.format("#%d  %s  -  %s%s%s%s", e.Rank, nm, lbNum(e.Value), LB.Rate(e.UserID), idle, e.UserID == LocalPlayer.UserId and "  <" or "")
	end
	lbSet(LBTop, table.concat(lines, "\n"))
end

local function lbUpdateMe()
	local text, entry = lbPlayerText(LocalPlayer.UserId, true)
	lbSet(LBMe, text)
	if entry then lbTrack(entry) end
end

LBSection:Divider()

LBSection:Textbox({
	Flag = "GingerLbNick",
	Placeholder = "Search nickname",
	Finished = true,
	Callback = function() task.spawn(function() if LB.UpdateFound then LB.UpdateFound() end end) end
})
local LBFound = LBSection:Paragraph({ Name = "Searched player", Text = "-" })

function LB.UpdateFound()
	local name = tostring(Library.Flags["GingerLbNick"] or ""):gsub("%s", "")
	if name == "" then
		lbSet(LBFound, "-")
		return
	end
	local id = lbUserIdByName(name)
	lbSet(LBFound, id and (name .. ": " .. lbPlayerText(id, false)) or "Player not found")
end

LBSection:Divider()

local LBPlayers = LBSection:Paragraph({ Name = "Players on server", Text = "-" })
LB.Scores = {}

local function lbPlayerNames()
	local names = {}
	for _, p in ipairs(Players:GetPlayers()) do names[#names + 1] = p.Name end
	table.sort(names)
	return names
end

-- refetch = true asks the API for everyone, false only for players without cached score
local function lbUpdatePlayers(refetch)
	local list = Players:GetPlayers()
	for _, p in ipairs(list) do
		if not alive() then return end
		if refetch or LB.Scores[p.UserId] == nil then
			local data = lbGet(LB.Board .. "/players/" .. p.UserId)
			local e = data and data.entry
			local rank, value = e and tonumber(e.Rank), e and tonumber(e.Value)
			if value then LB.Sample(p.UserId, value) end
			if data or LB.Scores[p.UserId] == nil then
				LB.Scores[p.UserId] = (rank and value) and { Rank = rank, Value = value } or false
			end
			task.wait(0.1)
		end
	end

	local rows = {}
	for _, p in ipairs(Players:GetPlayers()) do
		rows[#rows + 1] = { Player = p, Score = LB.Scores[p.UserId] or nil }
	end
	table.sort(rows, function(a, b)
		if a.Score and b.Score then return a.Score.Rank < b.Score.Rank end
		if (a.Score ~= nil) ~= (b.Score ~= nil) then return a.Score ~= nil end
		return a.Player.Name:lower() < b.Player.Name:lower()
	end)

	local lines = {}
	for _, r in ipairs(rows) do
		local mark = r.Player == LocalPlayer and "  <" or ""
		if r.Score then
			lines[#lines + 1] = string.format("#%d  %s  -  %s%s%s", r.Score.Rank, r.Player.Name, lbNum(r.Score.Value), LB.Rate(r.Player.UserId), mark)
		else
			lines[#lines + 1] = r.Player.Name .. "  -  not in the top 10,000" .. mark
		end
	end
	lbSet(LBPlayers, #lines > 0 and table.concat(lines, "\n") or "-")
end

-- scores: refresh every LB.Interval sec
task.spawn(function()
	local since = LB.Interval
	while alive() do
		if since >= LB.Interval then
			since = 0
			pcall(lbUpdateTop)
			pcall(lbUpdateMe)
			pcall(LB.UpdateFound)
			pcall(LB.SaveRates)
		end
		task.wait(1)
		since += 1
	end
end)

-- players on server: full refresh every LB.Interval sec, only new players when someone joins or leaves
task.spawn(function()
	local since = LB.Interval
	local lastSig = ""
	while alive() do
		local sig = table.concat(lbPlayerNames(), "|")
		local full = since >= LB.Interval
		if full or sig ~= lastSig then
			lastSig = sig
			if full then since = 0 end
			pcall(lbUpdatePlayers, full)
		end
		task.wait(1)
		since += 1
	end
end)

-- test: shows the number of top rows the API sends, my entry and saved chart points
_G.GingerLBTest = function()
	local top = lbGet(LB.Board .. "?page=1&pageSize=" .. LB.Rows)
	local rows = top and top.entries and #top.entries
	local text = lbPlayerText(LocalPlayer.UserId, false)
	Library:Notification({ Title = "Leaderboard test", Description = (rows and ("Rows: " .. rows) or "Request failed") .. " | Me: " .. text .. " | Chart points: " .. #LBStore.Points, Duration = 8 })
	return rows, text
end

-- ===== GINGERBREAD BAN WATCH =====
-- A watched top player who is missing from the top 100 while their score was above the 100th place is treated as removed
-- (possibly banned). State is saved to a file so it survives rejoins and server hops.
do
local BW = { Keep = 6 * 3600, Recent = 3600, Interval = 60, Miss = {} }
-- stall detection: a top player who was gaining points and then stays frozen (possibly banned but left on the board)
BW.StallTime, BW.StallChecks, BW.WaveWindow, BW.WaveSize, BW.MaxGap = 600, 5, 600, 3, 300
BW.ShowAfter = 3600 -- show a stopped player only after this many seconds without score changes
BW.File = LBStore.Dir .. "/BanWatch_" .. LocalPlayer.UserId .. ".json"

local state = { SavedAt = 0, StartedAt = os.time(), Watch = {}, Removed = {} }
if lbFiles then
	pcall(function()
		if not isfile(BW.File) then return end
		local d = LBHttp:JSONDecode(readfile(BW.File))
		if type(d) == "table" and type(d.Watch) == "table" and type(d.Removed) == "table"
			and os.time() - (tonumber(d.SavedAt) or 0) < BW.Keep then
			state = d
		end
	end)
end

-- after a long pause nothing is known about the players, so unconfirmed idle timers start over
local bwGap = os.time() - (tonumber(state.SavedAt) or 0) > BW.MaxGap
state.Activity = type(state.Activity) == "table" and state.Activity or {}
if bwGap then
	for _, a in pairs(state.Activity) do
		if not a.Stalled then a.Since, a.Idle = os.time(), 0 end
	end
end

LB.IdleMark = function(userId)
	local a = state.Activity[tostring(userId)]
	if not (a and a.Stalled and os.time() - a.Since >= BW.ShowAfter) then return "" end
	return "  [STOPPED " .. lbSpan(os.time() - a.Since) .. "]"
end

local function bwSave()
	state.SavedAt = os.time()
	if not lbFiles then return end
	pcall(function()
		if not isfolder(Library.Folders.Directory) then makefolder(Library.Folders.Directory) end
		if not isfolder(LBStore.Dir) then makefolder(LBStore.Dir) end
		writefile(BW.File, LBHttp:JSONEncode(state))
	end)
end

local section = NoEventPage:Section({ Name = "Gingerbread Ban Watch", Side = 1, Icon = "https://files.catbox.moe/61a2kb.png" })
local statusText = section:Paragraph({ Name = "Status", Text = "Loading top..." })
local meText = section:Paragraph({ Name = "Your place", Text = "-" })
local stalledText = section:Paragraph({ Name = "Stopped farming", Text = "-" })
local removedText = section:Paragraph({ Name = "Removed from top", Text = "-" })

-- returns the stalled players (newest first) and the biggest group that stopped at about the same time
local function bwStalled()
	local now, list = os.time(), {}
	for _, a in pairs(state.Activity) do
		if a.Stalled then list[#list + 1] = a end
	end
	table.sort(list, function(a, b) return a.Since > b.Since end)

	local wave = 0
	for i, first in ipairs(list) do
		if now - first.Since > BW.Recent then break end
		local n = 0
		for j = i, #list do
			if first.Since - list[j].Since <= BW.WaveWindow then n = n + 1 end
		end
		wave = math.max(wave, n)
	end
	return list, wave
end

local function bwRender(requestOk)
	local now = os.time()
	while state.Removed[1] and now - state.Removed[1].At > BW.Keep do table.remove(state.Removed, 1) end

	local recent, lines = 0, {}
	for i = #state.Removed, 1, -1 do
		local r = state.Removed[i]
		if now - r.At < BW.Recent then recent = recent + 1 end
		if #lines < 10 then
			lines[#lines + 1] = string.format("#%d  %s  -  %s  (%s ago)", r.Rank, r.Name, lbNum(r.Value), lbSpan(now - r.At))
		end
	end

	local stalled, wave = bwStalled()
	local stalledLines = {}
	local longStopped = 0
	for _, p in ipairs(stalled) do
		if now - p.Since >= BW.ShowAfter then
			longStopped = longStopped + 1
			if #stalledLines < 15 then
				stalledLines[#stalledLines + 1] = string.format("#%d  %s  -  %s  (frozen %s)", p.Rank, p.Name, lbNum(p.Value), lbSpan(now - p.Since))
			end
		end
	end

	local text
	if recent > 0 then
		text = "DANGER: " .. recent .. " removed in the last hour. Better not to farm now"
	elseif wave >= BW.WaveSize then
		text = "DANGER: " .. wave .. " players stopped at about the same time. Possible ban wave"
	elseif longStopped > 0 then
		text = "CAUTION: " .. longStopped .. " stopped farming (could also be just offline)"
	else
		text = "OK: no removals or stops detected (watching " .. lbSpan(math.min(now - state.StartedAt, BW.Recent)) .. ")"
	end
	if not requestOk then text = text .. "\n(last request failed, data may be old)" end

	lbSet(statusText, text)
	lbSet(stalledText, #stalledLines > 0 and table.concat(stalledLines, "\n") or "Nobody")
	lbSet(removedText, #lines > 0 and table.concat(lines, "\n") or "Nobody")
end

local function bwUpdateMe()
	local data = lbGet(LB.Board .. "/players/" .. LocalPlayer.UserId)
	local entry = data and data.entry
	if not entry then return end
	state.StartRank = state.StartRank or entry.Rank
	lbSet(meText, "At start: #" .. state.StartRank .. "\nNow: #" .. entry.Rank .. "  -  " .. lbNum(entry.Value))
end

local function bwRemoved(w)
	state.Removed[#state.Removed + 1] = { Name = w.Name, Rank = w.Rank, Value = w.Value, At = os.time() }
	pcall(function()
		Library:Notification({
			Title = "Ban Watch",
			Description = w.Name .. " disappeared from #" .. w.Rank .. " (probably banned)",
			Duration = 15
		})
	end)
end

local function bwTrackActivity(entries)
	local now = os.time()

	-- if nobody's score changed, the API page is cached or frozen: do not count this check
	local boardMoved = false
	for _, e in ipairs(entries) do
		local a = state.Activity[tostring(e.UserID)]
		if a and a.Value ~= tonumber(e.Value) then
			boardMoved = true
			break
		end
	end

	local present = {}
	for _, e in ipairs(entries) do
		local id, value = tostring(e.UserID), tonumber(e.Value) or 0
		present[id] = true
		local a = state.Activity[id]
		if not a then
			a = { Value = value, Since = now, Idle = 0, Active = false }
			state.Activity[id] = a
		elseif value ~= a.Value then
			a.Active = value > a.Value or a.Active
			a.Value, a.Since, a.Idle, a.Stalled, a.Told = value, now, 0, false, false
		elseif boardMoved then
			a.Idle = a.Idle + 1
		end
		a.Name, a.Rank = e.DisplayName or e.Name or id, e.Rank

		if not a.Stalled and a.Active and e.UserID ~= LocalPlayer.UserId
			and a.Idle >= BW.StallChecks and now - a.Since >= BW.StallTime then
			a.Stalled = true
		end
		if a.Stalled and not a.Told and now - a.Since >= BW.ShowAfter then
			a.Told = true
			pcall(function()
				Library:Notification({
					Title = "Ban Watch",
					Description = a.Name .. " (#" .. a.Rank .. ") stopped farming",
					Duration = 10
				})
			end)
		end
	end

	-- players outside the top are kept only while marked as stopped
	for id, a in pairs(state.Activity) do
		if not present[id] and (not a.Stalled or now - a.Since > BW.Keep) then
			state.Activity[id] = nil
		end
	end
end

-- idle 3h+ list and my farm speed check
do
	local IDLE_AFTER, FORGET, MIN_SPAN = 3 * 3600, 86400, 600
	local file = LBStore.Dir .. "/Idle.json"
	local seen = {} -- [userId] = { V = score, T = time of the last score change, At = last check, Told = notified }
	if lbFiles then
		pcall(function()
			if not isfile(file) then return end
			local d = LBHttp:JSONDecode(readfile(file))
			if type(d) == "table" then seen = d end
		end)
	end

	local idleText = section:Paragraph({ Name = "Not farming 3h+ (top 100)", Text = "Collecting data..." })
	local speedSection = NoEventPage:Section({ Name = "Gingerbread Farm Speed", Side = 1, Icon = "https://files.catbox.moe/61a2kb.png" })
	local speedText = speedSection:Paragraph({ Name = "Verdict", Text = "Collecting data (10 min)..." })
	local lastLevel

	local function updateIdle(entries)
		local now, list, fresh = os.time(), {}, 0
		for _, e in ipairs(entries) do
			local id, value = tostring(e.UserID), tonumber(e.Value) or 0
			LB.Sample(e.UserID, value)
			local r = seen[id]
			-- the score only grows, so the same score after a pause means no farming during the whole pause
			if not r or r.V ~= value then
				r = { V = value, T = now }
				seen[id] = r
			end
			r.At = now
			if e.UserID ~= LocalPlayer.UserId and now - r.T >= IDLE_AFTER then
				list[#list + 1] = { Rank = e.Rank, Name = e.DisplayName or e.Name or id, Value = value, Idle = now - r.T }
				if not r.Told then r.Told, fresh = true, fresh + 1 end
			end
		end
		for id, r in pairs(seen) do
			if now - r.At > FORGET then seen[id] = nil end
		end

		local lines = {}
		for i, p in ipairs(list) do
			lines[i] = string.format("#%d  %s  -  %s  (idle %s)", p.Rank, p.Name, lbNum(p.Value), lbSpan(p.Idle))
		end
		lbSet(idleText, #lines > 0 and (#lines .. " players:\n" .. table.concat(lines, "\n")) or "Nobody")
		if fresh > 0 then
			Library:Notification({ Title = "Ban Watch", Description = fresh .. " top 100 player(s) not farming for 3h+", Duration = 10 })
		end

		if lbFiles then
			pcall(function()
				if not isfolder(Library.Folders.Directory) then makefolder(Library.Folders.Directory) end
				if not isfolder(LBStore.Dir) then makefolder(LBStore.Dir) end
				writefile(file, LBHttp:JSONEncode(seen))
			end)
		end
	end

	local function updateSpeed(entries)
		local rates, topRate = {}, nil
		for _, e in ipairs(entries) do
			local r = e.UserID ~= LocalPlayer.UserId and LB.PerHour(e.UserID, MIN_SPAN)
			if r then
				if e.Rank == 1 then topRate = r end
				if r > 0 then rates[#rates + 1] = r end
			end
		end
		table.sort(rates)

		local removed = 0
		for _, r in ipairs(state.Removed) do
			if os.time() - r.At < BW.Recent then removed = removed + 1 end
		end

		local limit = tonumber(Library.Flags["GingerPauseLimit"]) or 10
		local mine = LB.PerHour(LocalPlayer.UserId, MIN_SPAN)
		if mine and #rates >= 5 then
			_G.GingerSpeed = { Mine = mine, Fastest = rates[#rates], At = os.time() }
		end
		local level, text = "wait", "Collecting data (10 min)..."
		if removed > 0 then
			level, text = "stop", "STOP: " .. removed .. " player(s) removed from the top in the last hour"
		elseif mine and #rates >= 5 then
			local median = rates[math.ceil(#rates * 0.5)]
			local high = rates[math.ceil(#rates * 0.9)]
			local fastest = rates[#rates]
			if mine == 0 then
				level, text = "ok", "You are not farming right now"
			elseif limit > 0 and mine > fastest * (1 + limit / 100) then
				level, text = "stop", "STOP: you farm " .. limit .. "% faster than everyone in the top 100"
			elseif mine >= high then
				level, text = "caution", "SLOW DOWN: you are among the fastest 10%"
			else
				level, text = "ok", "OK: you can keep farming"
			end
			text = text .. "\nYou: " .. lbNum(mine) .. "/h"
				.. "\nTop 1: " .. (topRate and (lbNum(topRate) .. "/h") or "-")
				.. "\nFastest: " .. lbNum(fastest) .. "/h"
				.. "\nTypical (median): " .. lbNum(median) .. "/h"
		end
		lbSet(speedText, text)
		if level == "stop" and lastLevel ~= "stop" then
			Library:Notification({ Title = "Farm Speed", Description = text:match("^[^\n]+"), Duration = 15 })
		end
		lastLevel = level
	end

	function BW.Extra(entries)
		pcall(updateIdle, entries)
		pcall(updateSpeed, entries)
	end
end

local function bwCheck()
	local top = lbGet(LB.Board .. "?page=1&pageSize=100")
	local entries = top and top.entries
	if type(entries) ~= "table" or #entries < LB.Rows then return false end

	local floor = #entries >= 100 and tonumber(entries[#entries].Value) or 0
	local present = {}
	for _, e in ipairs(entries) do
		local id = tostring(e.UserID)
		present[id] = true
		BW.Miss[id] = nil
		if state.Watch[id] or e.Rank <= LB.Rows then
			state.Watch[id] = { Name = e.DisplayName or e.Name or id, Rank = e.Rank, Value = tonumber(e.Value) or 0 }
		end
	end

	local missing = {}
	for id, w in pairs(state.Watch) do
		if not present[id] then missing[#missing + 1] = { id, w } end
	end

	for _, m in ipairs(missing) do
		if not alive() then return false end
		local id, w = m[1], m[2]
		if w.Value <= floor then
			state.Watch[id] = nil -- could have been simply pushed out of the top 100
		else
			BW.Miss[id] = (BW.Miss[id] or 0) + 1
			if BW.Miss[id] >= 2 then -- two checks in a row, so one cached or broken page does not count
				local data = lbGet(LB.Board .. "/players/" .. id)
				if not (data and data.entry) then
					bwRemoved(w)
					state.Activity[id] = nil
				end
				state.Watch[id] = nil
				BW.Miss[id] = nil
			end
		end
	end
	bwTrackActivity(entries)
	BW.Extra(entries)
	return true
end

task.spawn(function()
	while alive() do
		local ok, result = pcall(bwCheck)
		pcall(bwUpdateMe)
		pcall(bwRender, ok and result)
		bwSave()
		task.wait(BW.Interval)
	end
end)
end
end

--AutoFarm--
local AutoFarmSection = EventPage:Section({Name = "Auto Farm", Side = 1, Icon = "https://files.catbox.moe/asd5ld.png"})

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

-- ===== PET FARM CONTROL =====
-- Logic is in AutoFarm/AutoFarm.lua (it creates _G.PetTools on load)
local selectedLocations = {}

local function getLocationItems()
	local tools = _G.PetTools
	return tools and tools.CoinManager.GetLocationNames() or {}
end

-- current game world (Library.WorldCmds.Get): the location list shows only the current world
local gameLib
local function getWorld()
	if not gameLib then
		local fw = game:GetService("ReplicatedStorage"):FindFirstChild("Framework")
		local m = fw and fw:FindFirstChild("Library")
		if not m then return nil end
		local ok, lib = pcall(require, m)
		if not ok then return nil end
		gameLib = lib
	end
	local ok, w = pcall(function() return gameLib.WorldCmds.Get() end)
	return ok and w or nil
end

local function getTypeItems()
	local tools = _G.PetTools
	if tools and tools.CoinManager and tools.CoinManager.GetCoinTypes then
		return tools.CoinManager.GetCoinTypes()
	end
	return {}
end


local LocationDropdown = AutoFarmSection:Dropdown({
	Name = "Farm Locations",
	Tooltip = "Choose locations for pets farming",
	Flag = "FarmLocations",
	Items = getLocationItems(),
	Multi = true,
	Callback = function(Value)
		local list = normalize(Value)
		if sameList(list, selectedLocations) then return end -- same selection (e.g. restored after a list refresh)
		selectedLocations = list

		local tools = _G.PetTools
		if tools and tools.AutoFarm.Enabled then -- an empty selection is applied too, otherwise the farm would keep the old locations
			tools.AutoFarm.Location = selectedLocations
			applyFarm()
		end
	end
})

local locStable = newStableList(getLocationItems)
locStable.add(getLocationItems())

-- ===== COIN TYPE SELECTION =====
-- Coin groups: Coins, Chests, Safes, Vaults + ones found on the map (Diamonds, Presents, ...).
-- Locations are a separate list above: farm = selected groups in selected locations.
-- Nothing selected = break all groups.
do
	local tools = _G.PetTools
	if not Loader.Off("AutoFarm") and not (tools and tools.CoinManager and tools.CoinManager.GetCoinTypes) then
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
		if sameList(list, selectedTypes) then return end
		selectedTypes = list
		local tools = _G.PetTools
		if tools and tools.AutoFarm and tools.AutoFarm.SetCoinTypes then
			tools.AutoFarm.SetCoinTypes(list)
			applyFarm()
		end
	end
})

local typeStable = newStableList(getTypeItems)
typeStable.add(getTypeItems())

startListSync(CoinTypeDropdown, typeStable, function() return selectedTypes end, getTypeItems)

local farmGuiReady = false -- true after GUI and config are loaded (no notifications before that)
local PetsFarmToggle, AfkTpToggle
local eggOwned = false -- true while Open Eggs While Farm controls the player
local appliedKind = nil
local plainTpSig = nil

-- teleport mode comes from the General tab: Legit Teleport > Safe Teleport > plain teleport
local function getTpMode()
	if Library.Flags["LegitTeleport"] then return "legit" end
	if Library.Flags["SafeTeleport"] then return "safe" end
	return "plain"
end

local function eggsWanted()
	return Library.Flags["FarmAfkTp"] and not Library.Flags["AutoOpenEggs"] and true or false
end

-- legit = game teleporter + legit farm, safe = hidden under the zone, fast = plain fast farm
-- (safe + Open Eggs While Farm: the egg script hides the player itself, so the farm runs as fast)
local function getFarmKind()
	local mode = getTpMode()
	if mode == "legit" then return "legit" end
	if mode == "safe" and not eggsWanted() then return "safe" end
	return "fast"
end

local function startFarm(kind)
	local tools = _G.PetTools
	local af = tools and tools.AutoFarm
	if not af then return false end
	if _G.GingerBusy then return true end -- started again by the farm guard after the chest
	local locs = normalize(Library.Flags["FarmLocations"])
	if #locs == 0 then locs = selectedLocations end
	if #locs == 0 then return false end
	selectedLocations = locs
	local types = normalize(Library.Flags["FarmCoinTypes"])
	if #types == 0 then types = selectedTypes end
	selectedTypes = types
	if af.IsSafe and af.IsSafe() then pcall(af.SafeStop) end
	af.Stop()
	if af.SetCoinTypes then af.SetCoinTypes(types) end
	if af.SetLegit then af.SetLegit(kind == "legit") end
	appliedKind = kind
	if kind == "safe" and af.SafeStart then
		af.SafeStart(locs)
	else
		af.Start(locs)
	end
	return true
end

local function tpToFarmZone()
	local tools = _G.PetTools
	local af = tools and tools.AutoFarm
	if not (af and af.GetAnchor) then return false end
	local locs = af.Location
	if not locs or #locs == 0 then locs = selectedLocations end
	if #locs == 0 then return false end
	local anchor = af.GetAnchor(locs)
	local char = LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not (anchor and root) then return false end
	root.CFrame = CFrame.new(anchor) * root.CFrame.Rotation
	pcall(function()
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end)
	return true
end

PetsFarmToggle = AutoFarmSection:Toggle({
	Name = "AutoFarm",
	Tooltip = "Farms the selected coin types in the selected locations. The mode depends on the General tab: no teleport mode = fast farm and you are teleported to the location; Safe Teleport = you are hidden under the location; Legit Teleport = legit farm (pets are sent like a player, the game teleporter is used)",
	Flag = "PetsAutoFarm",
	Default = false,
	Callback = function(Value)
		local tools = _G.PetTools
		if not (tools and tools.AutoFarm) then
			Library:Notification({
				Title = "Pets Farm",
				Description = "AutoFarm.lua not loaded. Check console (F9)",
				Duration = 4
			})
			return
		end
		local af = tools.AutoFarm

		if Value then
			if getTpMode() == "legit" and not af.SetLegit then
				if farmGuiReady then
					Library:Notification({
						Title = "Pets Farm",
						Description = "AutoFarm.lua is outdated (no Legit Farm). Update it on GitHub",
						Duration = 5
					})
				end
				return
			end
			if not startFarm(getFarmKind()) and farmGuiReady then
				Library:Notification({
					Title = "Pets Farm",
					Description = "Select at least one location",
					Duration = 3
				})
			end
		else
			appliedKind = nil
			plainTpSig = nil
			if af.IsSafe and af.IsSafe() then
				pcall(af.SafeStop)
			else
				af.Stop()
			end
		end
	end
})

-- the speed pause (Gingerbread section) switches AutoFarm on and off
_G.SetPetsAutoFarm = function(on) PetsFarmToggle:Set(on and true or false) end

-- ===== OPEN EGGS WHILE FARM =====
-- Egg and amount come from the Eggs tab. Plain mode: teleports to the farm location, then to the egg, and back, in a loop.
-- Safe Teleport: the same, but hidden under the location and under the egg. Legit Teleport: legit farm egg trips (AutoFarm.lua).
-- Plain "Auto Open Eggs" (Eggs tab) has priority: while it is on, this does nothing.
AfkTpToggle = AutoFarmSection:Toggle({
	Name = "Open Eggs While Farm",
	Tooltip = "Opens the egg selected in the Eggs tab and stays on until you turn it off. No teleport mode = you teleport to the farm location, then to the egg, in a loop. Safe Teleport = the same, hidden under the location and the egg. Legit Teleport = every set time the game teleporter takes you to the egg, you walk to it, open it, and go back to farming (needs AutoFarm on). Not used if Auto Open Eggs (Eggs tab) is on",
	Flag = "FarmAfkTp",
	Default = false,
	Callback = function(Value)
		-- legit egg trips are part of the legit farm: start AutoFarm too
		if Value and farmGuiReady and getTpMode() == "legit" and PetsFarmToggle and not Library.Flags["PetsAutoFarm"] then
			pcall(function() PetsFarmToggle:Set(true) end)
		end
	end
})

do
	local owned = false

	local function releaseEggs()
		local et = _G.EggTools
		local auto = et and et.AutoOpen
		task.spawn(function()
			local t = os.clock()
			while auto and (auto.Busy or 0) > 0 and os.clock() - t < 6 do task.wait(0.1) end
			task.wait(0.3)
			if owned then return end
			if auto and not auto.Enabled then auto.Afk = false end
			if et and et.SetHomeCF then pcall(et.SetHomeCF, nil) end
			_G.SafeTeleport = Library.Flags["SafeTeleport"] and true or false
			if not _G.SafeTeleport and et and et.SafeTP and et.SafeTP.clear then pcall(et.SafeTP.clear) end
		end)
	end

	local lastNote = {}
	local function note(key, text)
		if os.clock() - (lastNote[key] or -1e9) < 30 then return end
		lastNote[key] = os.clock()
		Library:Notification({ Title = "Eggs", Description = "Open Eggs While Farm: " .. text, Duration = 4 })
	end

	local function currentLocations(af)
		local locs = af.Enabled and af.Location or nil
		if not locs or #locs == 0 then locs = selectedLocations end
		return locs
	end

	task.spawn(function()
		while alive() do
			task.wait(0.25)
			local okLoop, err = pcall(function()
				local wanted = Library.Flags["FarmAfkTp"]
				local mode = getTpMode()
				local et, tools = _G.EggTools, _G.PetTools
				if not (et and et.AutoOpen and et.SetHomeCF and tools and tools.AutoFarm) then
					if wanted then note("tools", "EggsOpen.lua / AutoFarm.lua not loaded or outdated") end
					return
				end
				local auto, af = et.AutoOpen, tools.AutoFarm
				local want = wanted and mode ~= "legit" and not Library.Flags["AutoOpenEggs"] and not _G.GingerBusy

				if wanted and not owned then
					if mode == "legit" then
						-- legit trips switch Auto Open Eggs on by themselves, so no "turn it off" warning here
						if not Library.Flags["PetsAutoFarm"] then
							note("legit", "turn on AutoFarm, legit trips run together with the farm")
						end
					elseif Library.Flags["AutoOpenEggs"] then
						note("plain", "turn off Auto Open Eggs (Eggs tab), it has priority")
					end
				end

				if owned then
					if not auto.Enabled or not auto.Afk then -- stopped elsewhere or taken over by plain auto-open
						owned, eggOwned = false, false
						releaseEggs()
					elseif not want then
						auto.Stop()
						owned, eggOwned = false, false
						releaseEggs()
					else
						local safe = mode == "safe"
						if _G.SafeTeleport ~= safe then
							_G.SafeTeleport = safe
							if not safe and et.SafeTP and et.SafeTP.clear then pcall(et.SafeTP.clear) end
						end
						local locs = currentLocations(af)
						if #locs > 0 and af.GetAnchor then
							local anchor = af.GetAnchor(locs)
							if anchor then et.SetHomeCF(CFrame.new(anchor)) end -- follows a changed farm location
						end
					end
					return
				end

				if not want or auto.Enabled then return end
				local egg = normalize(Library.Flags["EggSelected"])[1] or (et.GetLearnedEgg and et.GetLearnedEgg())
				if not egg then
					note("egg", "select an egg in the Eggs tab first")
					return
				end
				local locs = currentLocations(af)
				local anchor = nil
				if #locs > 0 and af.GetAnchor then anchor = af.GetAnchor(locs) end
				if af.Enabled and not anchor then
					note("anchor", "no coins of the selected location are loaded yet")
					return
				end
				if mode == "safe" and af.IsSafe and af.IsSafe() then
					pcall(af.SafeStop) -- the egg script hides the player itself; the farm guard restarts the farm as fast
				end
				local amount = tonumber(normalize(Library.Flags["EggAmount"])[1]) or 1
				_G.SafeTeleport = mode == "safe"
				-- Home = spot above the farm location; without selected locations Home = where the player stands now
				et.SetHomeCF(anchor and CFrame.new(anchor) or nil)
				auto.Amount = amount
				auto.Afk = true
				auto.Start(egg, amount)
				owned = auto.Enabled
				eggOwned = owned
				if not owned then
					auto.Afk = false
					note("start", "could not start (egg not learned yet: open one egg by hand once)")
				end
			end)
			if not okLoop then note("err", tostring(err)) end
		end
	end)
end

-- Legit egg trips: AutoFarm.SetLegitEgg (AutoFarm.lua section 6) runs the cycle farm -> teleport -> walk -> open -> teleport back.
-- The egg and amount come from the Eggs tab flags; syncLegitEgg (defined in Farm Settings (Legit)) pushes the state every second.
local syncLegitEgg

-- Farm guard: AutoFarm is on but the farm is not running, or the teleport mode changed (config applied late,
-- locations loaded late, General tab toggles). The farm is turned off ONLY by the AutoFarm toggle itself.
task.spawn(function()
	while alive() do
		task.wait(0.25)
		pcall(function()
			if not Library.Flags["PetsAutoFarm"] or _G.GingerBusy then return end
			local tools = _G.PetTools
			local af = tools and tools.AutoFarm
			if not af then return end
			local kind = getFarmKind()
			if not af.Enabled or appliedKind ~= kind then
				if not startFarm(kind) then return end -- locations not loaded yet: retry on the next tick
				plainTpSig = nil
			end
			if getTpMode() == "plain" and not eggOwned then
				local sig = table.concat(selectedLocations, "|")
				if sig ~= plainTpSig and tpToFarmZone() then plainTpSig = sig end
			end
		end)
	end
end)

-- no world argument: the list has every world, so the selection is kept when the world changes
startListSync(LocationDropdown, locStable, function() return selectedLocations end, getLocationItems)

local CollectSection = EventPage:Section({ Name = "Collect & Stats", Side = 2, Icon = "https://files.catbox.moe/qtltd4.png" })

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

-- ===== PET FARM SETTINGS =====
-- Written directly into _G.PetTools.Config (read by AutoFarm.lua), so it works while farming too.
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

-- how many pets are equipped now
local function getPetCount()
	local tools = _G.PetTools
	if tools and tools.GetPetCount then
		local ok, n = pcall(tools.GetPetCount)
		if ok and type(n) == "number" then return n end
	end
	return 0
end

-- slider max = pet count at start, but not below the already selected value
-- (pets may not be loaded yet during a world change)
local PetCountAtStart = math.max(getPetCount(), math.floor(tonumber(cfgDefault("PetsPerCoin", 1)) or 1), 2)

local FarmSettings = EventPage:Section({
	Name = "Farm Settings (Fast)",
	Description = "Pets count and speed (applies instantly)",
	Side = 2,
	Icon = "https://files.catbox.moe/3giadu.png"
})

local PetsInfo = FarmSettings:Paragraph({
	Name = "Your pets",
	Text = "Equipped pets: " .. getPetCount()
})

task.spawn(function()
	local last = ""
	while alive() do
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

-- Pet count
local PetsPerCoinSlider
PetsPerCoinSlider = FarmSettings:Slider({
	Name = "Pets per coin",
	Tooltip = "How many pets go to each coin at first (max = your equipped pets). 1 = every pet takes its own coin. In Hop: 1 = N pets rotate over N coins",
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

-- The slider max only GROWS with equipped pets. The selected value is never cut:
-- the pet count drops temporarily on world change, and AutoFarm itself takes math.min(#pets, PetsPerCoin).
-- The GUI library may name the method differently, so several variants are tried.
local function setSliderMax(slider, max)
	if not slider then return false end
	for _, method in ipairs({ "SetMax", "UpdateMax", "SetMaximum", "SetMaxValue" }) do
		local fn = slider[method]
		if type(fn) == "function" then
			if pcall(fn, slider, max) then return true end
		end
	end
	for _, method in ipairs({ "SetRange", "UpdateRange" }) do
		local fn = slider[method]
		if type(fn) == "function" then
			if pcall(fn, slider, 1, max) then return true end
		end
	end
	if type(slider) == "table" then
		local ok = pcall(function() slider.Max = max end)
		return ok
	end
	return false
end

local appliedPetMax = PetCountAtStart
local sliderMaxWarned = false
task.spawn(function()
	while alive() do
		task.wait(1)
		local n = math.max(getPetCount(), 2)
		if n > appliedPetMax then
			if setSliderMax(PetsPerCoinSlider, n) then
				appliedPetMax = n
			elseif not sliderMaxWarned then
				sliderMaxWarned = true
			end
		end
	end
end)

FarmSettings:Divider()

-- Speed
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
		-- move the sliders to the preset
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
	Tooltip = "Nearest = closest coins. Biggest/Smallest first = by coin health. Hop = ALL pets jump together to the next coin every Hop time (pool = equipped pets / Pets per coin coins)",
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
	Tooltip = "Hop mode: seconds between jumps. Every pet moves to the next coin at the same moment (Assign interval is not used in Hop)",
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

-- ===== FARM SETTINGS (LEGIT) =====
-- Written into _G.PetTools.Config (Legit* keys), read by AutoFarm.lua only while Legit Auto Farm is on.
local LegitSettings = EventPage:Section({
	Name = "Farm Settings (Legit)",
	Description = "Settings for Legit Auto Farm (applies instantly)",
	Side = 2,
	Icon = "https://files.catbox.moe/3giadu.png"
})

local LegitPetsSlider
LegitPetsSlider = LegitSettings:Slider({
	Name = "Pets per coin",
	Tooltip = "How many pets are sent to each coin request",
	Flag = "FarmLegitPetsPerCoin",
	Min = 1,
	Max = PetCountAtStart,
	Default = math.clamp(cfgDefault("LegitPetsPerCoin", 1), 1, PetCountAtStart),
	Decimals = 1,
	Callback = function(Value)
		setCfg("LegitPetsPerCoin", math.floor(Value))
	end
})

LegitSettings:Toggle({
	Name = "Send extra pets",
	Tooltip = "Idle pets (when coins are fewer than pets) join already taken coins",
	Flag = "FarmLegitJoinExtra",
	Default = cfgDefault("LegitJoinExtra", true) and true or false,
	Callback = function(Value)
		setCfg("LegitJoinExtra", Value and true or false)
	end
})

LegitSettings:Slider({
	Name = "Click delay",
	Tooltip = "Pause between two coin requests (randomized by about 20%). Higher = looks more manual, slower farm",
	Flag = "FarmLegitClickDelay",
	Min = 0.1,
	Max = 2,
	Default = math.clamp(cfgDefault("LegitClickDelay", 0.4), 0.1, 2),
	Decimals = 0.05,
	Suffix = " s",
	Callback = function(Value)
		setCfg("LegitClickDelay", Value)
	end
})

local LEGIT_MODES = {
	["Nearest"] = "Nearest",
	["Biggest first"] = "Biggest",
	["Smallest first"] = "Smallest",
}

LegitSettings:Dropdown({
	Name = "Farm mode",
	Tooltip = "Nearest = closest coins. Biggest/Smallest first = by coin health",
	Flag = "FarmLegitMode",
	Items = { "Nearest", "Biggest first", "Smallest first" },
	Default = "Nearest",
	Multi = false,
	Callback = function(Value)
		local mode = LEGIT_MODES[normalize(Value)[1] or ""]
		if mode then setCfg("LegitMode", mode) end
	end
})

LegitSettings:Slider({
	Name = "Hit fallback",
	Tooltip = "If a coin's health has not dropped for this many seconds, pets get hit requests too. 0 = never send hit requests",
	Flag = "FarmLegitFallback",
	Min = 0,
	Max = 10,
	Default = math.clamp(cfgDefault("LegitFallback", 3), 0, 10),
	Decimals = 0.5,
	Suffix = " s",
	Callback = function(Value)
		setCfg("LegitFallback", Value)
	end
})

LegitSettings:Divider()

local LegitEggInfo = LegitSettings:Paragraph({
	Name = "Trip status",
	Text = "Off"
})

-- sliders are in minutes, CONFIG keeps seconds
local function minutesDefault(key, maxMinutes)
	return math.clamp(math.floor(cfgDefault(key, 300) / 30 + 0.5) / 2, 1, maxMinutes)
end

LegitSettings:Slider({
	Name = "Trip: farm time",
	Tooltip = "How long to farm coins in the first selected location between trips (1 to 60 minutes)",
	Flag = "LegitEggFarmMin",
	Min = 1,
	Max = 60,
	Default = minutesDefault("LegitEggFarmTime", 60),
	Decimals = 0.5,
	Suffix = " min",
	Callback = function(Value)
		setCfg("LegitEggFarmTime", Value * 60)
	end
})

LegitSettings:Slider({
	Name = "Trip: open time",
	Tooltip = "How long to open eggs per trip (1 minute to 10 hours). The trip ends earlier if the coins run out",
	Flag = "LegitEggOpenMin",
	Min = 1,
	Max = 600,
	Default = minutesDefault("LegitEggOpenTime", 600),
	Decimals = 0.5,
	Suffix = " min",
	Callback = function(Value)
		setCfg("LegitEggOpenTime", Value * 60)
	end
})

LegitSettings:Toggle({
	Name = "Open until coins run out",
	Tooltip = "Ignore the open time: stay at the egg until there are not enough coins, then farm for the farm time and come back",
	Flag = "LegitEggUntilBroke",
	Default = false,
	Callback = function(Value)
		setCfg("LegitEggUntilBroke", Value)
	end
})

-- Potions: the logic (use on cooldown) is in AutoFarm.lua, works only in Legit Auto Farm
do
	LegitSettings:Divider()

	-- Game modules (Library.Save.Get) lower the identity of the calling thread, after that it cannot create GUI
	-- ("lacking capability Plugin"). So they are only called from a separate thread.
	local function isolated(fn, fallback)
		local result = fallback
		task.spawn(function()
			local ok, value = pcall(fn)
			if ok and value ~= nil then result = value end
		end)
		return result
	end

	local function boostDropdown(name, tooltip, flag, items)
		local selected = {}
		LegitSettings:Dropdown({
			Name = name,
			Tooltip = tooltip,
			Flag = flag,
			Items = items,
			Multi = true,
			Callback = function(Value)
				-- a saved config may still hold potions that are no longer offered here
				local list = {}
				for _, potion in ipairs(normalize(Value)) do
					if table.find(items, potion) then list[#list + 1] = potion end
				end
				selected = list
			end
		})
		return function() return selected end
	end

	local getFarmBoosts = boostDropdown("Farm potions", "Used on cooldown while farming coins", "LegitFarmBoosts", { "Triple Coins", "Triple Damage" })
	local getEggBoosts = boostDropdown("Egg potions", "Used on cooldown while opening eggs on a trip", "LegitEggBoosts", { "Super Lucky", "Ultra Lucky" })

	local info = LegitSettings:Paragraph({
		Name = "Potions",
		Text = "Nothing selected"
	})

	task.spawn(function()
		local last = ""
		while alive() do
			task.wait(1)
			pcall(function()
				local tools = _G.PetTools
				local af = tools and tools.AutoFarm
				local text = "AutoFarm.lua is outdated (no potions)"
				if af and af.SetBoosts then
					af.SetBoosts(getFarmBoosts(), getEggBoosts())
					text = isolated(af.GetBoostStatus, "")
					if text == "" then text = "Nothing selected" end
				end
				if text ~= last then
					last = text
					info:SetText(text)
				end
			end)
		end
	end)
end

syncLegitEgg = function()
	local tools = _G.PetTools
	local af = tools and tools.AutoFarm
	if not (af and af.SetLegitEgg) then return end
	local legit = Library.Flags["PetsAutoFarm"] and Library.Flags["LegitTeleport"] and true or false
	local eggsOn = legit and Library.Flags["FarmAfkTp"] and true or false
	local et = _G.EggTools
	local egg = normalize(Library.Flags["EggSelected"])[1] or (et and et.GetLearnedEgg and et.GetLearnedEgg())
	-- legit farm only: the manager still teleports to the farm location first, egg trips are pushed out of reach
	if legit and not eggsOn and not egg and et and et.GetEggNames then egg = et.GetEggNames()[1] end
	local amount = tonumber(normalize(Library.Flags["EggAmount"])[1]) or 1
	local cfg = tools.Config
	if cfg then
		if legit and not eggsOn then
			cfg.LegitEggFarmTime = 1e9
		else
			cfg.LegitEggFarmTime = (tonumber(Library.Flags["LegitEggFarmMin"]) or 5) * 60
		end
	end
	af.SetLegitEgg(legit, egg, amount)
end

task.spawn(function()
	local last = ""
	while alive() do
		task.wait(1)
		pcall(syncLegitEgg)
		local tools = _G.PetTools
		local af = tools and tools.AutoFarm
		if af and af.GetLegitEggStatus then
			local status = af.GetLegitEggStatus()
			if not Library.Flags["FarmAfkTp"] and string.find(tostring(status), "Farming, ", 1, true) then
				status = "Farming (trips off)"
			end
			local text = tostring(status)
			if text ~= last then
				last = text
				pcall(function() LegitEggInfo:SetText(text) end)
			end
		end
	end
end)

local legitAppliedMax = PetCountAtStart
task.spawn(function()
	while alive() do
		task.wait(1)
		local n = math.max(getPetCount(), 2)
		if n > legitAppliedMax and setSliderMax(LegitPetsSlider, n) then
			legitAppliedMax = n
		end
	end
end)

-------------------------Main-----------------------

local MainPage = Window:Page({
	Name = "General",
	Icon = "https://files.catbox.moe/ibf7ki.png",
	Category = MainCat
})

local TeleportSection = MainPage:Section({ Name = "Teleport", Side = 2, Icon = "https://files.catbox.moe/ibf7ki.png" })

local tpSwitching = false
local LegitTeleportToggle
-- Safe Teleport: the logic (invisible box + noclip) is in Eggs/EggsOpen.lua and Auto/AutoIndex.lua, only the flag is here
local SafeTeleportToggle = TeleportSection:Toggle({
	Name = "Safe Teleport",
	Tooltip = "Teleports of the scripts (eggs, machines) put you inside an invisible closed box with noclip: you do not touch the game parts and cannot fall out of the box",
	Flag = "SafeTeleport",
	Default = false,
	Callback = function(Value)
		_G.SafeTeleport = Value and true or false
		-- lift the player up before any safe box is removed, otherwise he falls under the map
		if not Value then
			local et, tools = _G.EggTools, _G.PetTools
			local char = LocalPlayer.Character
			local root = char and char:FindFirstChild("HumanoidRootPart")
			if root and et and et.SafeTP and et.SafeTP.standing and et.SafeTP.standing(root.Position) then
				root.CFrame = root.CFrame + Vector3.new(0, et.SafeTP.DEPTH, 0)
				root.AssemblyLinearVelocity = Vector3.zero
				if et.SafeTP.clear then pcall(et.SafeTP.clear) end
			end
			if tools and tools.AutoFarm and tools.AutoFarm.SafeLift then pcall(tools.AutoFarm.SafeLift) end
		end
		if Value and not tpSwitching and LegitTeleportToggle and Library.Flags["LegitTeleport"] then
			tpSwitching = true
			pcall(function() LegitTeleportToggle:Set(false) end)
			tpSwitching = false
		end
	end
})

-- Legit Teleport: the scripts do not teleport you, the character only walks by hand (Legit Rank Reward trips, egg trips of Legit Farm).
-- Safe Teleport and Legit Teleport exclude each other: turning one on turns the other off.
LegitTeleportToggle = TeleportSection:Toggle({
	Name = "Legit Teleport",
	Tooltip = "Rank Reward trips, AutoFarm and Open Eggs While Farm work in legit mode: game teleporter, then the character walks. Turns Safe Teleport off",
	Flag = "LegitTeleport",
	Default = false,
	Callback = function(Value)
		_G.LegitTeleport = Value and true or false
		if Value and not tpSwitching and Library.Flags["SafeTeleport"] then
			tpSwitching = true
			pcall(function() SafeTeleportToggle:Set(false) end)
			tpSwitching = false
		end
	end
})

-------------------------Eggs-----------------------
-- Logic is in Eggs/EggsOpen.lua (it creates _G.EggTools on load)
local EggsCat = Window:Category("Eggs")
local EggsPage = Window:Page({
	Name = "Eggs",
	Icon = "https://files.catbox.moe/5ew30s.png",
	Category = EggsCat
})

local selectedEgg = nil
local selectedAmount = 1

local function getEggItems()
	local tools = _G.EggTools
	return tools and tools.GetEggNames() or {}
end


local EggSection = EggsPage:Section({ Name = "Egg Opener", Side = 1, Icon = "https://files.catbox.moe/5ew30s.png" })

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
			auto.Afk = false -- AFK + TP lives in the Auto Farm tab
			auto.Start(egg, selectedAmount)
		else
			auto.Stop()
		end
	end
})

-- AutoFarm.lua (Legit: farm + go to egg) switches this toggle when it reaches the egg
_G.SetAutoOpenEggs = function(on) AutoEggToggle:Set(on and true or false) end

EggSection:Button({
	Name = "Teleport to egg",
	Tooltip = "Teleports you next to the selected egg (once). Follows Safe Teleport",
	Callback = function()
		local tools = _G.EggTools
		local egg = selectedEgg or (tools and tools.GetLearnedEgg and tools.GetLearnedEgg())
		if not tools or not egg then
			Library:Notification({
				Title = "Eggs",
				Description = "Select an egg first",
				Duration = 3
			})
			return
		end
		if not tools.TeleportToEgg then
			Library:Notification({
				Title = "Eggs",
				Description = "EggsOpen.lua is outdated (no TeleportToEgg). Update it on GitHub",
				Duration = 4
			})
			return
		end
		task.spawn(function()
			local ok, why = tools.TeleportToEgg(egg)
			Library:Notification({
				Title = "Eggs",
				Description = ok and ("Teleported next to: " .. egg) or ("Failed: " .. tostring(why)),
				Duration = 3
			})
		end)
	end
})

-- Status and egg list auto refresh
task.spawn(function()
	local last = table.concat(getEggItems(), "|")
	local ticks = 0
	while alive() do
		task.wait(1)
		ticks += 1
		local tools = _G.EggTools
		if tools then
			local text = (tools.IsLearned and tools.IsLearned())
				and ""
				or "Remote not found yet (searching automatically...)"
			local ao = tools.AutoOpen
			if ao.Enabled then
				local what = tostring(ao.Egg or "?") .. " x" .. tostring(ao.Amount or 1)
				local line
				if ao.WaitingMoney then
					line = "Waiting for coins: " .. what
				elseif ao.Paused or (_G.EggPlainPause and not ao.Afk) then
					line = "Paused (away from the egg): " .. what
				else
					line = "Opening: " .. what
				end
				text = text .. (text ~= "" and "\n" or "") .. line .. "\nOpened: " .. tostring(ao.Opened)
			end
			if text == "" then text = "-" end
			pcall(function() EggInfo:SetText(text) end)

			-- if auto open stopped by itself (errors), turn the toggle off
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

local QuickSection = EggsPage:Section({ Name = "Quick Open", Side = 2, Icon = "https://files.catbox.moe/61a2kb.png" })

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

-- Sync Quick Open checkboxes with variables.
-- 1) If the config checked a box on launch but Callback did not fire, the variable stayed false
--    and had to be re-toggled. Now any flag change is copied to the variable at once.
-- 2) If the script turned the variable off itself (errors, no money, X key), the box is unchecked too.
task.spawn(function()
	local lastFlag, lastAnimFlag = false, false
	local lastG = _G.AutoOpenLastEgg and true or false

	while alive() do
		task.wait(0.5)

		local f = Library.Flags["AutoOpenLastEgg"] and true or false
		if f ~= lastFlag then
			lastFlag = f
			_G.AutoOpenLastEgg = f
			lastG = f
		end

		local g = _G.AutoOpenLastEgg and true or false
		if g ~= lastG then
			lastG = g
			if g ~= f then
				pcall(function() AutoOpenToggle:Set(g) end)
			end
		end

		local a = Library.Flags["NoEggAnimation"] and true or false
		if a ~= lastAnimFlag then
			lastAnimFlag = a
			_G.NoEggAnimation = a
		end
	end
end)

-- Pet Webhook: sends a Discord message when a hatched pet matches the chosen rarities.
-- Logic is in EggsOpen.lua (EggTools.Webhook); settings are shared through _G.PetWebhookCfg.
local WebhookCfg = _G.PetWebhookCfg
if type(WebhookCfg) ~= "table" then
	WebhookCfg = { Enabled = false, Url = "", Rarities = {}, OnlyHatched = true }
	_G.PetWebhookCfg = WebhookCfg
end

local WEBHOOK_FALLBACK_RARITIES = { "Basic", "Rare", "Epic", "Legendary", "Mythical", "Secret", "Exclusive", "Event", "Huge", "Titanic" }

local function webhookRarityItems()
	local tools = _G.EggTools
	local ok, list = pcall(function() return tools.Webhook.GetRarities() end)
	if ok and type(list) == "table" and #list > 0 then return list end
	return WEBHOOK_FALLBACK_RARITIES
end

local WebhookSection = EggsPage:Section({ Name = "Pet Webhook", Side = 2, Icon = "https://files.catbox.moe/61a2kb.png" })

WebhookSection:Paragraph({
	Name = "Pet Webhook",
	Text = "Paste the Discord webhook URL (or id/token), press Enter, choose rarities and turn it on."
})

WebhookSection:Divider()

WebhookSection:Textbox({
	Flag = "PetWebhookUrl",
	Placeholder = "Discord webhook URL",
	Finished = true,
	Callback = function(Value)
		WebhookCfg.Url = tostring(Value or "")
	end
})

local WebhookRarityDropdown = WebhookSection:Dropdown({
	Name = "Rarities",
	Tooltip = "A message is sent for every new pet of these rarities. Huge and Titanic are matched by the pet class",
	Flag = "PetWebhookRarities",
	Items = webhookRarityItems(),
	Multi = true,
	Callback = function(Value)
		WebhookCfg.Rarities = normalize(Value)
	end
})

WebhookSection:Toggle({
	Name = "Only egg hatches",
	Tooltip = "On: only pets that appear while eggs are opening. Off: any new pet (crafts, trades, gifts too)",
	Flag = "PetWebhookHatched",
	Default = true,
	Callback = function(Value)
		WebhookCfg.OnlyHatched = Value and true or false
	end
})

WebhookSection:Toggle({
	Name = "Pet Webhook",
	Tooltip = "Sends a Discord message for new pets of the selected rarities",
	Flag = "PetWebhookOn",
	Default = false,
	Callback = function(Value)
		WebhookCfg.Enabled = Value and true or false
	end
})

-- Flags are copied to the config too: a saved config may be applied without firing Callback
task.spawn(function()
	local listPushed = webhookRarityItems() ~= WEBHOOK_FALLBACK_RARITIES
	while alive() do
		local url = Library.Flags["PetWebhookUrl"]
		if type(url) == "string" then WebhookCfg.Url = url end
		local r = Library.Flags["PetWebhookRarities"]
		if r ~= nil then WebhookCfg.Rarities = normalize(r) end
		WebhookCfg.OnlyHatched = Library.Flags["PetWebhookHatched"] ~= false
		WebhookCfg.Enabled = Library.Flags["PetWebhookOn"] and true or false

		if not listPushed and not WebhookRarityDropdown.IsOpen then
			local items = webhookRarityItems()
			if items ~= WEBHOOK_FALLBACK_RARITIES then
				listPushed = true
				pushItems(WebhookRarityDropdown, items)
			end
		end
		task.wait(0.5)
	end
end)

-------------------------Home Things-----------------------

local AutoCat = Window:Category("Auto")
-- Auto Machines: separate tab (Crafting + Enchant)
local MachinesPage = Window:Page({
	Name = "Auto Machines",
	Icon = "https://files.catbox.moe/0rhbrh.png",
	Category = AutoCat
})

local CraftSection = MachinesPage:Section({ Name = "Crafting", Side = 1, Icon = "https://files.catbox.moe/slyp4u.png" })

-- Golden and Rainbow can both be on: each crafts only while you are near its machine (TP buttons lead there)
local AutoGoldenToggle, AutoRainbowToggle

-- Teleport to Enchant / Fuse machine (Auto/AutoCrafting.lua, env.__MachineTP: finds the world and stands next to it)
local function userCommand(fn)
	local af = _G.PetTools and _G.PetTools.AutoFarm
	if af and af.NewCommand then af.NewCommand() end
	local epoch = af and af.WalkEpoch and af.WalkEpoch()
	local t0 = os.clock()
	while _G.RankTripBusy and os.clock() - t0 < 20 do task.wait(0.2) end
	while true do
		if epoch and af.WalkEpoch() ~= epoch then return false, "cancelled" end
		local ok, why = fn()
		local busy = why == "busy" or why == "already teleporting" or why == "another teleport is already running"
		if ok or not busy or os.clock() - t0 > 20 then return ok, why end
		task.wait(0.3)
	end
end

local function tpMachine(kind, title)
	local genv = (getgenv and getgenv()) or _G
	local tp = genv.__MachineTP
	if not tp then
		Library:Notification({ Title = title, Description = "AutoCrafting.lua is not loaded", Duration = 3 })
		return
	end
	Library:Notification({ Title = title, Description = "Teleporting...", Duration = 2 })
	task.spawn(function()
		local ok, why = userCommand(function() return tp.go(kind) end)
		Library:Notification({
			Title = title,
			Description = ok and "Teleported next to the machine" or ("Failed: " .. tostring(why)),
			Duration = 5
		})
	end)
end

-- Teleport to a machine by button (crafting runs only while you are near it)
local function tpToMachine(stateKey, title)
	local genv = (getgenv and getgenv()) or _G
	local st = genv[stateKey]
	if not (st and st.goToMachine) then
		Library:Notification({ Title = title, Description = "Script is not loaded yet", Duration = 3 })
		return
	end
	task.spawn(function()
		local ok, why = userCommand(st.goToMachine)
		Library:Notification({
			Title = title,
			Description = ok and "Teleported next to the machine" or ("Failed: " .. tostring(why)),
			Duration = 4
		})
	end)
end

AutoGoldenToggle = CraftSection:Toggle({
	Name = "Auto Golden",
	Tooltip = "Crafts golden pets while you stand near the Golden Machine (5-6 same pets). Use the TP button to get there",
	Flag = "AutoGoldenCraft",
	Default = false,
	Callback = function(Value)
		_G.AutoGoldenCraft = Value
	end
})

AutoRainbowToggle = CraftSection:Toggle({
	Name = "Auto Rainbow",
	Tooltip = "Crafts rainbow pets while you stand near the Rainbow Machine (6 same golden pets). Use the TP button to get there",
	Flag = "AutoRainbowCraft",
	Default = false,
	Callback = function(Value)
		_G.AutoRainbowCraft = Value
	end
})

local AutoDarkMatterToggle = CraftSection:Toggle({
	Name = "Auto Dark Matter",
	Tooltip = "Collects ready Dark Matter pets and returns you to the place you were. Waits while Auto Index or Auto Open Eggs is running",
	Flag = "AutoDarkMatter",
	Default = false,
	Callback = function(Value)
		_G.AutoDarkMatter = Value and true or false
	end
})

_G.AutoFusePets = _G.AutoFusePets or 3

CraftSection:Toggle({
	Name = "Auto Fuse",
	Tooltip = "Fuses identical pets (same pet, same version, any power) into one, in groups of the size set on the slider below. If you have fewer identical pets than that, nothing is fused. Fuse DESTROYS the pets you put in. With Auto Craft on, it runs right after Golden (and leaves the pets Rainbow / Dark Matter still need)",
	Flag = "AutoFuse",
	Default = false,
	Callback = function(Value)
		_G.AutoFuse = Value and true or false
	end
})

CraftSection:Button({
	Name = "TP to Golden Machine",
	Tooltip = "Teleports you next to the Golden Machine (to its world first if needed). Crafting works only while you are near it",
	Callback = function() tpToMachine("__AutoGolden", "Golden Machine") end
})

CraftSection:Button({
	Name = "TP to Rainbow Machine",
	Tooltip = "Teleports you next to the Rainbow Machine (to its world first if needed). Crafting works only while you are near it",
	Callback = function() tpToMachine("__AutoRainbow", "Rainbow Machine") end
})

CraftSection:Button({
	Name = "TP to Fuse Machine",
	Tooltip = "Teleports you next to the Fuse Pets machine (finds its world automatically)",
	Callback = function() tpMachine("fuse", "Fuse Machine") end
})

CraftSection:Button({
	Name = "TP to Dark Matter Machine",
	Tooltip = "Teleports you to the world with the Dark Matter machine, then next to it (no return)",
	Callback = function()
		local genv = (getgenv and getgenv()) or _G
		local st = genv.__AutoDarkMatter
		if not (st and st.goToMachine) then
			Library:Notification({ Title = "Dark Matter", Description = "AutoDarkMatter.lua not loaded. Check console (F9)", Duration = 4 })
			return
		end
		Library:Notification({ Title = "Dark Matter", Description = "Teleporting...", Duration = 2 })
		task.spawn(function()
			local ok, why = userCommand(st.goToMachine)
			Library:Notification({
				Title = "Dark Matter",
				Description = ok and "Teleported next to the Dark Matter Machine" or ("Failed: " .. tostring(why)),
				Duration = 5
			})
		end)
	end
})

_G.AutoGoldenPets = _G.AutoGoldenPets or 6
_G.AutoRainbowPets = _G.AutoRainbowPets or 6
_G.AutoDarkMatterPets = _G.AutoDarkMatterPets or 6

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

CraftSection:Slider({
	Name = "Dark Matter pets per craft",
	Tooltip = "How many identical Rainbow pets to put into one Dark Matter craft (1-6). Groups with fewer pets are skipped",
	Flag = "AutoDarkMatterPets",
	Min = 1,
	Max = 6,
	Default = 6,
	Decimals = 1,
	Callback = function(Value)
		_G.AutoDarkMatterPets = Value
	end
})

CraftSection:Slider({
	Name = "Pets per Fuse",
	Tooltip = "How many identical pets to put into one Fuse (the game allows 3 to 12). Groups with fewer pets are skipped",
	Flag = "AutoFusePets",
	Min = 3,
	Max = 12,
	Default = 3,
	Decimals = 1,
	Callback = function(Value)
		_G.AutoFusePets = Value
	end
})

-- Sync toggles with variables
-- (variables can be changed by Z / X keys inside the craft scripts)
-- Change a toggle ONLY if the script changed the variable, not by comparing with Library.Flags
task.spawn(function()
	local lastG = _G.AutoGoldenCraft and true or false
	local lastR = _G.AutoRainbowCraft and true or false

	while alive() do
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

-- Auto Craft by inventory pet count (logic in Auto/AutoMachines.lua)
CraftSection:Divider()

_G.AutoCraftByInventory = _G.AutoCraftByInventory or false
_G.AutoCraftPetCount = _G.AutoCraftPetCount or 500

local AutoCraftByInvToggle = CraftSection:Toggle({
	Name = "Auto Craft at selected pet count",
	Tooltip = "As soon as you have the number of pets set on the slider below, you are teleported to every machine switched on above (Golden -> Fuse -> Rainbow -> Dark Matter, switched-off ones are skipped), it crafts there, and then you are teleported back to the same world and spot. Does not wait for Safe Teleport. With Legit Teleport on, the game teleporter is used (nearest area to each machine), you walk to the machine by hand, one craft every 3 seconds, then teleporter back and walk to the same spot. No need to press the TP buttons. While this is on, the toggles above only choose which machines to use",
	Flag = "AutoCraftByInventory",
	Default = false,
	Callback = function(Value)
		_G.AutoCraftByInventory = Value and true or false
	end
})

CraftSection:Slider({
	Name = "Pets needed to start crafting",
	Tooltip = "Auto Craft starts when you have exactly this many pets or more",
	Flag = "AutoCraftPetCount",
	Min = 100,
	Max = 1000,
	Default = 500,
	Decimals = 10,
	Callback = function(Value)
		_G.AutoCraftPetCount = Value
	end
})

local AutoCraftInfo = CraftSection:Paragraph({
	Name = "Auto Craft status",
	Text = "-"
})

local DarkMatterInfo = CraftSection:Paragraph({
	Name = "Auto Dark Matter",
	Text = "When a pet in the Dark Matter machine is ready: remembers where you stand, teleports to the machine, collects, goes back to your world and puts you on the same spot."
})

-- machine status in GUI + toggle sync with the variable (_G.AutoDarkMatter can be changed from console)
task.spawn(function()
	local genv = (getgenv and getgenv()) or _G
	local lastOn = _G.AutoDarkMatter and true or false
	local lastText, lastCraftText
	while alive() do
		task.wait(1)
		local st = genv.__AutoDarkMatter
		if st and st.GetStatus then
			local text = tostring(st.GetStatus())
			if text ~= lastText then
				lastText = text
				pcall(function() DarkMatterInfo:SetText(text) end)
			end
		end
		if st and st.GetAutoCraftStatus then
			local ct = tostring(st.GetAutoCraftStatus())
			if ct ~= lastCraftText then
				lastCraftText = ct
				pcall(function() AutoCraftInfo:SetText(ct) end)
			end
		end

		local on = _G.AutoDarkMatter and true or false
		if on ~= lastOn then
			lastOn = on
			pcall(function() AutoDarkMatterToggle:Set(on) end)
		end
	end
end)

-- Auto Index: separate tab
local IndexPage = Window:Page({
	Name = "Auto Index",
	Icon = "https://files.catbox.moe/qzxx7p.png",
	Category = AutoCat
})

local IndexSection = IndexPage:Section({ Name = "Index", Side = 1, Icon = "https://files.catbox.moe/k9woxe.png" })

local IndexInfo = IndexSection:Paragraph({
	Name = "Status",
	Text = "-"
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

-- AutoIndex.lua functions touch game modules, after which the thread may lose GUI access
-- ("lacking capability Plugin"). So they are called in a separate thread and only the result is taken.
local function isolated(fn)
	local res
	task.spawn(function()
		res = table.pack(pcall(fn))
	end)
	while not res do task.wait() end
	return table.unpack(res, 1, res.n)
end

-- Dark Matter machine (left, under the button): pets now in the machine and minutes left for each
do
local IdxDM = IndexPage:Section({ Name = "Dark Matter machine", Side = 1, Icon = "https://files.catbox.moe/5u8pwe.png" })
local dmInfo = IdxDM:Paragraph({ Name = "Pets in the machine", Text = "-" })

-- Plan (top right): what the script is doing, what it collects next and recent actions
local IdxPlan = IndexPage:Section({ Name = "Plan", Side = 2, Icon = "https://files.catbox.moe/8rtovs.png" })
local planNow = IdxPlan:Paragraph({ Name = "Doing now", Text = "-" })
local planNext = IdxPlan:Paragraph({ Name = "Next up", Text = "-" })
local planLog = IdxPlan:Paragraph({ Name = "Recent actions", Text = "-" })

task.spawn(function()
	local genv = (getgenv and getgenv()) or _G
	while alive() do
		task.wait(1)
		local okU, errU = pcall(function()
		local s = genv.__IndexFarm2

		-- machine list
		local text
		if not s then
			text = "AutoIndex.lua not loaded. Check console (F9)"
		elseif type(s.dmList) ~= "function" then
			text = "AutoIndex.lua is outdated (no Dark Matter list). Update it on GitHub"
		else
			local ok, list = isolated(s.dmList)
			if not ok or type(list) ~= "table" then
				text = "Could not read the machine queue: " .. tostring(list)
			elseif #list == 0 then
				text = "The machine is empty"
			else
				local ready = 0
				for _, p in ipairs(list) do
					if p.ready then ready += 1 end
				end
				local lines = { "In the machine: " .. #list .. (ready > 0 and (", ready: " .. ready) or "") }
				for i, p in ipairs(list) do
					if i > 20 then
						lines[#lines + 1] = "... +" .. (#list - 20) .. " more"
						break
					end
					local who = p.mine and "script" or "yours"
					if p.ready then
						lines[#lines + 1] = string.format("%d. %s - READY (%s)", i, p.name, who)
					else
						lines[#lines + 1] = string.format("%d. %s - %d min (%s) (%s)", i, p.name, math.ceil(p.left / 60), p.text, who)
					end
				end
				text = table.concat(lines, "\n")
			end
		end
		pcall(function() dmInfo:SetText(text) end)

		-- plan
		local nowT, nextT, logT = "-", "-", "-"
		if s and type(s.plan) ~= "function" then
			nowT = "AutoIndex.lua is outdated (no plan). Update it on GitHub"
		elseif s then
			local ok, plan = isolated(s.plan)
			if ok and type(plan) == "table" then
				local cur = plan.current
				if cur then
					local l = {
						string.format("%s (%s)", tostring(cur.name), tostring(cur.variant)),
					}
					if cur.egg then
						l[#l + 1] = string.format("Egg: %s, chance %s%%", tostring(cur.egg), string.format("%.4g", (tonumber(cur.chance) or 0) * 100))
					end
					if cur.steps and #cur.steps > 0 then
						local parts = {}
						for i = #cur.steps, 1, -1 do parts[#parts + 1] = cur.steps[i] end
						l[#l + 1] = table.concat(parts, "  >  ")
					end
					if s.status then l[#l + 1] = "Now: " .. tostring(s.status) end
					nowT = table.concat(l, "\n")
				else
					nowT = s.status and tostring(s.status) or "Idle (Auto Index is not running)"
				end

				if plan.queue and #plan.queue > 0 then
					local l = {}
					for i, q in ipairs(plan.queue) do
						local need = (tonumber(q.need) or 0) > 0 and ("need " .. q.need) or "ready to craft"
						l[#l + 1] = string.format("%d. %s (%s), %s", i, tostring(q.name), tostring(q.variant), need)
					end
					nextT = table.concat(l, "\n")
				end

				if plan.log and #plan.log > 0 then
					local l = {}
					for i = #plan.log, 1, -1 do
						local e = plan.log[i]
						l[#l + 1] = string.format("[%s] %s%s", tostring(e.at), tostring(e.text), (e.count or 1) > 1 and (" (x" .. e.count .. ")") or "")
					end
					logT = table.concat(l, "\n")
				end
			else
				nowT = "Plan error: " .. tostring(plan)
				if s.status then nowT = nowT .. "\n" .. tostring(s.status) end
			end
		end
		pcall(function() planNow:SetText(nowT) end)
		pcall(function() planNext:SetText(nextT) end)
		pcall(function() planLog:SetText(logT) end)
		end)
		if not okU then
			pcall(function() dmInfo:SetText("GUI error: " .. tostring(errU)) end)
			pcall(function() planNow:SetText("GUI error: " .. tostring(errU)) end)
		end
	end
end)
end

-- Auto Index status: which Remotes must be learned (learn) + what the script is doing.
-- Data comes from the AutoIndex.lua state (getgenv().__IndexFarm2)
local function remoteLearned(r)
	return typeof(r) == "Instance" and r.Parent ~= nil
end

task.spawn(function()
	local genv = (getgenv and getgenv()) or _G
	local lastOn = _G.AutoIndexFarm and true or false

	while alive() do
		task.wait(1)

		local lines = {}
		local okS, errS = pcall(function()
		local s = genv.__IndexFarm2

		if not s then
			lines[1] = "AutoIndex.lua not loaded. Check console (F9)"
		else
			lines[#lines + 1] = "Now: " .. tostring(s.status or "Idle")

			if type(s.indexProgress) == "function" then
				local ok, cur, total = isolated(s.indexProgress)
				if ok and cur and total then
					lines[#lines + 1] = "Index: " .. cur .. "/" .. total .. " pets"
				end
			end

			if s.invText then lines[#lines + 1] = "Inventory: " .. s.invText end

			local needs = s.needs or {}
			local function row(label, learned, hint)
				if learned then return end
				lines[#lines + 1] = label .. ": NOT learned - " .. hint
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
			if needs.darkmatter and type(s.dmInfo) == "function" then
				local okD, info = isolated(s.dmInfo)
				if okD and info then lines[#lines + 1] = info end
			end
		end

		end)
		if not okS then
			lines[#lines + 1] = "GUI error: " .. tostring(errS)
		end
		pcall(function() IndexInfo:SetText(table.concat(lines, "\n")) end)

		-- if the farm stopped by itself (X key, movement, no targets left), turn the toggle off
		local on = _G.AutoIndexFarm and true or false
		if on ~= lastOn then
			lastOn = on
			pcall(function() AutoIndexToggle:Set(on) end)
		end
	end
end)

-------------------------Index settings-----------------------
-- Everything goes into _G.IndexCfg: AutoIndex.lua picks up changes live (no restart needed).
_G.IndexCfg = _G.IndexCfg or {}
local IndexCfg = _G.IndexCfg
IndexCfg.Variants = IndexCfg.Variants or { true, true, true }

local function idxBump()
	IndexCfg._v = (IndexCfg._v or 0) + 1
end

local function idxSet(key, value)
	IndexCfg[key] = value
	idxBump()
end

local function idxVariant(i, value)
	IndexCfg.Variants[i] = value and true or false
	idxBump()
end

-- Egg choice controls both the egg picked for a pet and the target order:
--   Best chance  = egg with the best chance for the pet, easiest pets first
--   Cheapest egg = cheapest egg, targets with cheap eggs first
--   Any          = pets in random order
local IDX_EGG_CHOICE = {
	["Best chance"]  = { priority = "easy",   egg = "chance" },
	["Cheapest egg"] = { priority = "cheap",  egg = "cheap"  },
	["Any"]          = { priority = "random", egg = "chance" },
	["World by world"] = { priority = "order", egg = "order" },
}

local function idxApplyEggChoice(label)
	local c = IDX_EGG_CHOICE[label]
	if not c then return false end
	IndexCfg.Priority = c.priority
	IndexCfg.EggMode = c.egg
	idxBump()
	return true
end

-- rarities come from the game (collected by AutoIndex.lua), otherwise the default set
local function idxRarities()
	local genv = (getgenv and getgenv()) or _G
	local s = genv.__IndexFarm2
	if s and type(s.rarities) == "table" and #s.rarities > 0 then
		return s.rarities
	end
	return { "Basic", "Rare", "Epic", "Legendary", "Mythical", "Secret" }
end

-- reset old rarity settings (previous GUI version): these lists no longer exist
IndexCfg.OnlyRarities = {}
IndexCfg.SkipRarities = {}
-- old settings no longer present in the GUI
IndexCfg.DeleteDarkMatter, IndexCfg.GoldenPets, IndexCfg.RainbowPets = true, 6, 6
idxBump()

do
	local genv = (getgenv and getgenv()) or _G
	local s = genv.__IndexFarm2
	if s and not s.hasCfg then
		pcall(function()
			Library:Notification({
				Title = "Auto Index",
				Description = "AutoIndex.lua is outdated (no settings support). Update it on GitHub",
				Duration = 6
			})
		end)
	end
end

local IDX_ICON = "https://raw.githubusercontent.com/Fishka132312/petsimxclassic/refs/heads/main/Things/Icons/index.png"

-- GUI elements are stored here so presets can move sliders and toggles
local ctl = {}

-- ===== PRESETS =====
local PRESET_ORDER = { "Balanced", "Budget", "Rare Hunter", "Normals Only", "Golden & Rainbow", "AFK Saver" }

local PRESETS = {
	["Balanced"] = {
		desc = "Default. Easiest pets first, best-chance eggs, any price, everything on.",
		egg = "Best chance", price = 100, minC = 0, maxC = 100, maxEggs = 3000,
		normal = true, golden = true, rainbow = true, farm = true, stop = true,
	},
	["Budget"] = {
		desc = "Cheapest eggs only, and only eggs up to 10% of your coins. Gentle on your balance, no coin farming.",
		egg = "Cheapest egg", price = 10, minC = 0, maxC = 100, maxEggs = 3000,
		normal = true, golden = true, rainbow = true, farm = false, stop = true,
	},
	["Rare Hunter"] = {
		desc = "Only drops with 1% chance or lower and no limit on eggs per pet. Slow, but goes for the hard ones.",
		egg = "Best chance", price = 100, minC = 0, maxC = 1, maxEggs = 100000,
		normal = true, golden = true, rainbow = true, farm = true, stop = true,
	},
	["Normals Only"] = {
		desc = "Hatches normal pets only. No Golden or Rainbow crafting. Simple and fast.",
		egg = "Best chance", price = 100, minC = 0, maxC = 100, maxEggs = 1500,
		normal = true, golden = false, rainbow = false, farm = true, stop = true,
	},
	["Golden & Rainbow"] = {
		desc = "Focus on Golden and Rainbow pets. Normal pets are hatched only as craft material.",
		egg = "Best chance", price = 100, minC = 0, maxC = 100, maxEggs = 3000,
		normal = false, golden = true, rainbow = true, farm = true, stop = true,
	},
	["AFK Saver"] = {
		desc = "For leaving it running: random order, eggs up to 25% of your coins, keeps going if the character moves.",
		egg = "Any", price = 25, minC = 0, maxC = 100, maxEggs = 3000,
		normal = true, golden = true, rainbow = true, farm = true, stop = false,
	},
}

local function applyPreset(name)
	local p = PRESETS[name]
	if not p then return end

	-- 1) values for the script
	idxApplyEggChoice(p.egg)
	IndexCfg.MaxPricePct = p.price
	IndexCfg.MinChance = p.minC
	IndexCfg.MaxChance = p.maxC
	IndexCfg.MaxExpectedOpens = p.maxEggs
	IndexCfg.Variants[1], IndexCfg.Variants[2], IndexCfg.Variants[3] = p.normal, p.golden, p.rainbow
	IndexCfg.CurrencyFarm = p.farm
	IndexCfg.StopOnMove = p.stop
	idxBump()

	-- 2) move GUI elements to the preset
	local function setUi(el, value)
		if el then pcall(function() el:Set(value) end) end
	end
	setUi(ctl.egg, p.egg)
	setUi(ctl.price, p.price)
	setUi(ctl.minC, p.minC)
	setUi(ctl.maxC, p.maxC)
	setUi(ctl.maxEggs, p.maxEggs)
	setUi(ctl.normal, p.normal)
	setUi(ctl.golden, p.golden)
	setUi(ctl.rainbow, p.rainbow)
	setUi(ctl.farm, p.farm)
	setUi(ctl.stop, p.stop)

	-- 3) if Set() fired callbacks they may have written the same, write once more to be safe
	idxApplyEggChoice(p.egg)
	IndexCfg.MaxPricePct = p.price
	IndexCfg.MinChance = p.minC
	IndexCfg.MaxChance = p.maxC
	IndexCfg.MaxExpectedOpens = p.maxEggs
	IndexCfg.Variants[1], IndexCfg.Variants[2], IndexCfg.Variants[3] = p.normal, p.golden, p.rainbow
	IndexCfg.CurrencyFarm = p.farm
	IndexCfg.StopOnMove = p.stop
	idxBump()
end

local IdxPresets = IndexPage:Section({ Name = "Presets", Side = 1, Icon = IDX_ICON, Icon = "https://files.catbox.moe/f2cc2b.png" })

local PresetInfo = IdxPresets:Paragraph({
	Name = "Quick setups",
	Text = "Pick a preset to set Eggs and Targets in one tap. You can still change every setting afterwards."
})

IdxPresets:Divider()

IdxPresets:Dropdown({
	Name = "Preset",
	Tooltip = "Balanced, Budget, Rare Hunter, Normals Only, Golden & Rainbow, AFK Saver. Does not touch the Delete pets settings",
	Flag = "IdxPreset",
	Items = PRESET_ORDER,
	Multi = false,
	Callback = function(Value)
		local name = normalize(Value)[1]
		if not (name and PRESETS[name]) then return end
		applyPreset(name)
		pcall(function() PresetInfo:SetText(name .. ": " .. PRESETS[name].desc) end)
	end
})

-- Eggs (left column)
local IdxEggs = IndexPage:Section({ Name = "Eggs", Side = 1, Icon = IDX_ICON })

IdxEggs:Paragraph({
	Name = "Which eggs to open",
	Text = "Changes apply instantly, even while Auto Index is running. Eggs are always opened in the biggest batch your account can."
})

IdxEggs:Divider()

ctl.egg = IdxEggs:Dropdown({
	Name = "Egg choice",
	Tooltip = "Best chance = the egg with the best drop chance for each pet, easiest pets first. Cheapest egg = the cheapest egg, cheap targets first. Any = missing pets in random order. World by world = from the first egg of the first world upwards",
	Flag = "IdxEggChoice",
	Items = { "Best chance", "Cheapest egg", "World by world", "Any" },
	Default = "Best chance",
	Multi = false,
	Callback = function(Value)
		idxApplyEggChoice(normalize(Value)[1] or "")
	end
})

IdxEggs:Dropdown({
	Name = "Don't hatch rarities",
	Tooltip = "Pets of the selected rarities are not targeted. They can still drop by chance. Nothing selected = hatch all",
	Flag = "IdxHatchSkip",
	Items = idxRarities(),
	Multi = true,
	Callback = function(Value) idxSet("HatchSkipRarities", normalize(Value)) end
})

do
	local s = ((getgenv and getgenv()) or _G).__IndexFarm2
	if s and type(s.worlds) == "table" then
		IdxEggs:Dropdown({
			Name = "Skip worlds",
			Tooltip = "Don't hatch eggs from the selected worlds. Nothing selected = all worlds",
			Flag = "IdxSkipWorlds",
			Items = s.worlds,
			Multi = true,
			Callback = function(Value) idxSet("SkipWorlds", normalize(Value)) end
		})
	end
end

IdxEggs:Button({
	Name = "Skip current target",
	Tooltip = "Drop the current pet for good (same as the C key). It won't be picked again until you turn Auto Index off and on",
	Callback = function()
		local s = ((getgenv and getgenv()) or _G).__IndexFarm2
		if s and s.running then s.skipRequested = true end
	end
})

IdxEggs:Slider({
	Name = "Restart if stuck for",
	Tooltip = "If nothing happens for this long, Auto Index restarts itself",
	Flag = "IdxStuckTime",
	Min = 90,
	Max = 600,
	Default = 120,
	Suffix = " s",
	Decimals = 10,
	Callback = function(Value) idxSet("StuckTime", Value) end
})

ctl.price = IdxEggs:Slider({
	Name = "Max egg price",
	Tooltip = "Don't buy eggs that cost more than this share of your coins of that world. 100 = any egg you can afford. 10 = only eggs costing up to a tenth of your balance. Below 100 it also won't farm coins for pricey eggs",
	Flag = "IdxMaxPrice",
	Min = 1,
	Max = 100,
	Default = 100,
	Suffix = " %",
	Decimals = 1,
	Callback = function(Value) idxSet("MaxPricePct", Value) end
})

ctl.minC = IdxEggs:Slider({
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

ctl.maxC = IdxEggs:Slider({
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

ctl.maxEggs = IdxEggs:Slider({
	Name = "Max eggs per pet",
	Tooltip = "Skip pets that need more eggs than this on average. Far right = no limit (for the rarest pets)",
	Flag = "IdxMaxOpens",
	Min = 100,
	Max = 100000,
	Default = 3000,
	Suffix = " eggs",
	Decimals = 100,
	Callback = function(Value) idxSet("MaxExpectedOpens", Value) end
})

ctl.farm = IdxEggs:Toggle({
	Name = "Farm currency when broke",
	Tooltip = "When you can't afford the egg, go to the best area and break coins with your pets",
	Flag = "IdxCurrencyFarm",
	Default = true,
	Callback = function(Value) idxSet("CurrencyFarm", Value) end
})

ctl.stop = IdxEggs:Toggle({
	Name = "Stop when I move",
	Tooltip = "Turn Auto Index off if you walk the character yourself",
	Flag = "IdxStopOnMove",
	Default = true,
	Callback = function(Value) idxSet("StopOnMove", Value) end
})

-- Targets (right column)
local IdxTargets = IndexPage:Section({ Name = "Targets", Side = 2, Icon = IDX_ICON })

IdxTargets:Paragraph({
	Name = "What to collect",
	Text = "Choose which pet types go into your index."
})

IdxTargets:Divider()

ctl.normal = IdxTargets:Toggle({
	Name = "Hatch Normal pets",
	Tooltip = "Hatch normal pets for the index",
	Flag = "IdxVarNormal",
	Default = true,
	Callback = function(Value) idxVariant(1, Value) end
})

ctl.golden = IdxTargets:Toggle({
	Name = "Craft/Hatch Golden pets",
	Tooltip = "Get Golden pets: craft them in the Golden Machine or hatch them from golden eggs",
	Flag = "IdxVarGolden",
	Default = true,
	Callback = function(Value) idxVariant(2, Value) end
})

ctl.rainbow = IdxTargets:Toggle({
	Name = "Craft/Hatch Rainbow pets",
	Tooltip = "Get Rainbow pets: craft them in the Rainbow Machine. Needs a lot of pets",
	Flag = "IdxVarRainbow",
	Default = true,
	Callback = function(Value) idxVariant(3, Value) end
})

-- Dark Matter: rainbow pets -> Dark Matter machine -> Dark Matter pet into index (other settings below the sliders)
do
	ctl.dm = IdxTargets:Toggle({
		Name = "Craft Dark Matter pets",
		Tooltip = "Collects the Dark Matter pets for the index: hatches, crafts Golden -> Rainbow, puts the Rainbow pets into the Dark Matter machine in the Tech world, keeps farming while they cook and collects the ready ones the next time it comes to put new pets in (no extra trips to Tech)",
		Flag = "IdxDarkMatter",
		Default = false,
		Callback = function(Value) idxSet("DarkMatter", Value) end
	})
end

-- Dark Matter: rainbow pets -> Dark Matter machine (Tech world) -> Dark Matter pet into index
do
	ctl.dmFirst = IdxTargets:Toggle({
		Name = "Dark Matter first (cheapest pets)",
		Tooltip = "Dark Matter targets go before everything else, the easiest (cheapest) pets first. The machine cooks in the background while the other targets are farmed. Off = Dark Matter is ranked like any other target",
		Flag = "IdxDarkMatterFirst",
		Default = true,
		Callback = function(Value) idxSet("DarkMatterFirst", Value) end
	})

	ctl.useOwn = IdxTargets:Toggle({
		Name = "Use my existing pets",
		Tooltip = "On: Golden, Rainbow and Dark Matter crafts also use pets already in your inventory. Off: only pets hatched or crafted during this run. Locked and equipped pets are never used",
		Flag = "IdxUseOwnPets",
		Default = true,
		Callback = function(Value) idxSet("UseOwnPets", Value) end
	})

	IdxTargets:Dropdown({
		Name = "Dark Matter: only rarities",
		Tooltip = "Only pets of these rarities are made Dark Matter. Nothing selected = any rarity",
		Flag = "IdxDMRarities",
		Items = idxRarities(),
		Multi = true,
		Callback = function(Value) idxSet("DarkMatterRarities", normalize(Value)) end
	})

end

-- Delete (right column)
local IdxDelete = IndexPage:Section({ Name = "Delete pets", Side = 2, Icon = IDX_ICON, Icon = "https://files.catbox.moe/avb2iy.png" })

IdxDelete:Paragraph({
	Name = "Clean up the inventory",
	Text = "Deletes the pets that dropped from eggs during this run. Pets still needed for the index or crafts, locked, equipped, huge/titanic, Mythic, Event and Exclusive pets are never deleted."
})

IdxDelete:Divider()

IdxDelete:Toggle({
	Name = "Delete dropped pets",
	Tooltip = "Delete every pet that dropped, except the rarities chosen below. Off = nothing is deleted",
	Flag = "IdxDeleteJunk",
	Default = true,
	Callback = function(Value) idxSet("DeleteJunk", Value) end
})

IdxDelete:Dropdown({
	Name = "Keep rarities",
	Tooltip = "Pets of these rarities are never deleted. Until you touch this list, Mythical, Secret, Event and Exclusive are kept. Nothing selected = delete all dropped pets",
	Flag = "IdxKeepRarities",
	Items = idxRarities(),
	Multi = true,
	Callback = function(Value)
		idxSet("KeepRarities", normalize(Value))
	end
})

IdxDelete:Toggle({
	Name = "Keep shiny pets",
	Tooltip = "Never delete shiny pets",
	Flag = "IdxKeepShiny",
	Default = true,
	Callback = function(Value) idxSet("KeepShiny", Value) end
})

IdxDelete:Dropdown({
	Name = "Keep types",
	Tooltip = "These pet types are never deleted (they can still be used for crafting). Select Dark Matter to keep the pets collected from the machine",
	Flag = "IdxKeepTypes",
	Items = { "Normal", "Golden", "Rainbow", "Dark Matter" },
	Multi = true,
	Callback = function(Value) idxSet("KeepTypes", normalize(Value)) end
})

IdxDelete:Textbox({
	Flag = "IdxKeepNames",
	Placeholder = "Keep by name: cat, dragon",
	Finished = true,
	Callback = function(Value) idxSet("KeepNames", Value) end
})

IdxDelete:Slider({
	Name = "Spare craft copies",
	Tooltip = "Extra copies kept on top of what a craft needs",
	Flag = "IdxKeepExtra",
	Min = 0,
	Max = 20,
	Default = 4,
	Decimals = 1,
	Callback = function(Value) idxSet("KeepExtra", Value) end
})

IdxDelete:Slider({
	Name = "Free slots to keep",
	Tooltip = "When free space drops below this (plus one egg batch), junk is deleted. Auto Index stops if even one batch no longer fits",
	Flag = "IdxMinFreeSlots",
	Min = 0,
	Max = 100,
	Default = 5,
	Decimals = 1,
	Callback = function(Value) idxSet("MinFreeSlots", Value) end
})

IdxDelete:Slider({
	Name = "Min pets in inventory",
	Tooltip = "Nothing is deleted if fewer pets than this would remain",
	Flag = "IdxMinPetsLeft",
	Min = 0,
	Max = 200,
	Default = 20,
	Decimals = 1,
	Callback = function(Value) idxSet("MinPetsLeft", Value) end
})

local RewardsSection = MainPage:Section({ Name = "Rewards", Side = 1, Icon = "https://files.catbox.moe/omancx.png" })

RewardsSection:Paragraph({
	Name = "Rewards",
	Text = "Collects Rank and VIP rewards automatically as soon as they are ready."
})

RewardsSection:Divider()

local AutoRankToggle = RewardsSection:Toggle({
	Name = "Auto Rank Reward",
	Tooltip = "Collects the Rank reward every time its cooldown ends. Legit Teleport (General tab) on = game teleporter and walking by hand, otherwise it follows Safe Teleport",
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

RewardsSection:Button({
	Name = "Test Rank Trip",
	Tooltip = "Test: goes to the Rank Reward spot (follows Safe Teleport) and back, timings are printed to the console",
	Callback = function()
		local f = _G.TestRankTrip
		if f then
			task.spawn(userCommand, f)
		else
			Library:Notification({ Title = "Rewards", Description = "AutoRankRewards is not loaded", Duration = 3 })
		end
	end
})

-- Sync: if the variable was changed from console, the toggle switches too
task.spawn(function()
	local lastRank = _G.AutoRankReward and true or false
	local lastVip = _G.AutoVipReward and true or false

	while alive() do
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

local EnchantSection = MachinesPage:Section({ Name = "Enchant", Side = 2, Icon = "https://files.catbox.moe/7s7rnw.png" })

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

EnchantSection:Button({
	Name = "TP to Enchant Machine",
	Tooltip = "Teleports you next to the Enchant Machine (finds its world automatically)",
	Callback = function() tpMachine("enchant", "Enchant Machine") end
})

-- Sync: when the window is closed by the X or the variable, the toggle turns off too
task.spawn(function()
	local last = _G.AutoEnchantGui and true or false

	while alive() do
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
	Icon = "https://files.catbox.moe/91samw.png",
	Category = GameCat
})

--Performance--
local OptToggles = {}
local PerfSection = MiscPage:Section({ Name = "Performance", Side = 1, Icon = "https://files.catbox.moe/vrzgdu.png" })

PerfSection:Paragraph({
	Name = "Boost FPS",
	Text = "Turn on only the optimizer parts you need (Coins, Pets, Lighting, World sections) and cap your FPS."
})

PerfSection:Divider()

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

PerfSection:Button({
	Name = "Turn all optimizer parts off",
	Tooltip = "Switches off every optimizer checkbox below and restores everything",
	Callback = function()
		if _G.Optimizer then _G.Optimizer.SetAll(false) end
		for _, t in pairs(OptToggles) do
			pcall(function() t:Set(false) end)
		end
	end
})

--Optimizer: Coins / Pets / Lighting / World--
local PerfIcon = "https://files.catbox.moe/vrzgdu.png"

local function OptToggle(section, name, key, tip)
	OptToggles[key] = section:Toggle({
		Name = name,
		Tooltip = tip,
		Flag = "Opt_" .. key,
		Default = false,
		Callback = function(Value)
			if _G.Optimizer then
				if key == "CoinsFar" then _G.Optimizer.Cfg.CoinDistance = Library.Flags["OptCoinDistance"] or 30 end
				_G.Optimizer.Set(key, Value)
			end
		end
	})
end

local OptCoins = MiscPage:Section({ Name = "Optimizer: Coins", Side = 1, Icon = PerfIcon })

OptToggle(OptCoins, "Remove far coins (Dont use with auto farm)", "CoinsFar", "Coins farther than the distance below are taken out of the world and come back when you get close")

OptCoins:Slider({
	Name = "Coin distance",
	Tooltip = "Coins farther than this many studs are removed",
	Flag = "OptCoinDistance",
	Min = 30,
	Max = 999,
	Default = 30,
	Decimals = 1,
	Suffix = " studs",
	Callback = function(Value)
		if _G.Optimizer then _G.Optimizer.Cfg.CoinDistance = Value end
	end
})

OptToggle(OptCoins, "Coin effects off", "CoinFX", "Removes particles and lights on coins and hit/explosion particles")
OptToggle(OptCoins, "Coin sounds off", "CoinSounds", "Mutes coin hit, chest and destroy sounds")

local OptPets = MiscPage:Section({ Name = "Optimizer: Pets", Side = 1, Icon = PerfIcon })

OptToggle(OptPets, "Hide pets", "HidePets", "Pets become invisible only for you, farming keeps working")
OptToggle(OptPets, "Hide coin selection FX", "PetSelectionFX", "Hides the circle and dotted line that show which coin a pet targets")
OptToggle(OptPets, "Disable pet effects", "PetEffects", "More FPS, but it touches an internal game module. Turn it off if something breaks")

local OptLight = MiscPage:Section({ Name = "Optimizer: Lighting", Side = 2, Icon = PerfIcon })

OptToggle(OptLight, "Simple lighting", "Lighting", "No shadows, fog, Atmosphere, Clouds and post effects")
OptToggle(OptLight, "Simple water & terrain", "Water", "No waves, reflections or terrain decoration")
OptToggle(OptLight, "Lowest graphics quality", "Quality", "Sets render quality to the minimum")

local OptWorld = MiscPage:Section({ Name = "Optimizer: World", Side = 2, Icon = PerfIcon })

OptToggle(OptWorld, "Clean map", "MapClean", "Removes map decorations and hides service folders (cannons, gates, teleports)")
OptToggle(OptWorld, "Hide other players", "HideOthers", "Removes other players' characters")
OptToggle(OptWorld, "Simple materials & textures", "Materials", "SmoothPlastic everywhere, no textures, decals hidden")
OptToggle(OptWorld, "Particles & lights off", "WorldFX", "Disables particles, trails, beams, fire, smoke and lights in the world")
OptToggle(OptWorld, "World GUI off", "WorldGui", "Hides billboards and surface GUIs in the world")
OptToggle(OptWorld, "World sounds off", "WorldSounds", "Mutes all sounds in the world")

--Utility--
local UtilSection = MiscPage:Section({ Name = "Utility", Side = 2, Icon = "https://files.catbox.moe/f8remu.png" })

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

--Script Loader--
do
	local section = MiscPage:Section({ Name = "Script Loader", Side = 1, Icon = "https://files.catbox.moe/f8remu.png" })
	section:Paragraph({
		Name = "Disabled scripts",
		Text = "Selected scripts are not loaded at the next start. Their GUI functions will not work."
	})
	local dropdown = section:Dropdown({
		Name = "Do not load",
		Flag = "DisabledScripts",
		Items = Loader.Names,
		Multi = true,
		Callback = function(Value)
			-- an old value from the GUI config must not overwrite the file
			if Library.LoadingConfig then return end
			local list = {}
			for _, name in ipairs(type(Value) == "table" and Value or {}) do list[#list + 1] = name end
			Loader.Disabled = list
			pcall(function()
				if not isfolder(CheatName) then makefolder(CheatName) end
				writefile(Loader.File, game:GetService("HttpService"):JSONEncode(list))
			end)
		end
	})
	local saved = table.clone(Loader.Disabled)
	-- runs after the config is applied: show what is really stored in the file
	task.defer(function()
		task.wait(0.3)
		pcall(function() dropdown:Set(saved) end)
	end)
end

-------------------------Custom-----------------------

local CustomCat = Window:Category("Custom")
local CustomPage = Window:Page({
	Name = "Custom",
	Icon = "https://files.catbox.moe/3a0ty0.png",
	Category = CustomCat
})

local CustomSection = CustomPage:Section({ Name = "Teams", Side = 1, Icon = "https://files.catbox.moe/ucuo9v.png" })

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

-- Sync: if the variable was changed from console, the toggle switches too
task.spawn(function()
	local genv = (getgenv and getgenv()) or _G
	local last = genv.TeamsEnabled == true
	while alive() do
		task.wait(1)
		local t = genv.TeamsEnabled == true
		if t ~= last then
			last = t
			pcall(function() TeamsToggle:Set(t) end)
		end
	end
end)

local CustomPetsSection = CustomPage:Section({ Name = "Pets & Unlocks", Side = 2, Icon = "https://files.catbox.moe/g8eagk.png" })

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

-- config is already applied (CreateSettingsPage): let the window finish drawing and show it
task.defer(function()
	_G.GingerConfigReady = true
	task.wait(0.3)
	revealGui()
	task.wait(2)
	farmGuiReady = true
end)

-- test: shows total load time and the slowest script
_G.LoadTest = function()
	local stats = _G.LoadStats
	local slowName, slowTime = "-", 0
	for name, t in pairs(stats.PerScript) do
		if t > slowTime then slowName, slowTime = name, t end
	end
	Library:Notification({
		Title = "Load test",
		Description = string.format("Total %.1f s | scripts %.1f s | waiting %.1f s | from cache %d | slowest %s %.1f s", stats.Total, stats.Scripts, stats.Preload, cacheHits, slowName, slowTime),
		Duration = 10
	})
	return stats
end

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
