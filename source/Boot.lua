-- Link Start boot: on every join / rejoin it
--   1. waits for the game, 2. presses the title screen's "Play" for you (only when the character already exists),
--   3. opens the control panel once the character is in the world.
-- A BRAND-NEW account (no character yet) is different: it gets a character (random name, Jack of All Trades, the race it rolled,
-- never a Robux button) and the switch "Go to floor 2 and fish" goes on by itself.  LinkStart/autonew_off.txt turns that off.
-- For every other account nothing starts by itself: every switch (Auto Farm, Auto Farm Fishing, ...) is OFF until you turn it on.
if not game:IsLoaded() then game.Loaded:Wait() end
local lp = game:GetService("Players").LocalPlayer
local FLOORS = { [126607615038559] = true, [79696697291467] = true, [95274786237968] = true } -- Link Start floors 1, 2, 3
if not FLOORS[game.PlaceId] then return end
if getgenv().LS_BOOTED == game.JobId then return end -- autoexec and queue_on_teleport may both start it: once is enough
getgenv().LS_BOOTED = game.JobId
-- the next floor is another place: without an autoexec folder this brings the script along
pcall(function()
	local q = queue_on_teleport or queueonteleport or (syn and syn.queue_on_teleport)
	if q then q('if isfile and isfile("LinkStart/Boot.lua") then loadstring(readfile("LinkStart/Boot.lua"), "=LinkStartBoot")() end') end
end)
-- ───────── use as little of the computer as possible, from the title screen on ─────────
-- Graphics 1 and a frame cap on every account, every join.  Without a cap one client ran at 120 fps and took 12 % of the processor
-- instead of 5.  60 is the most anything here needs (roads and fights); 30 while fishing or in the menu.  The picture stays.
-- LinkStart/eco_off.txt turns this off.
if not (isfile and isfile("LinkStart/eco_off.txt")) then
	local id = {}
	getgenv().LS_ECO = id
	local function graphics()
		pcall(function() UserSettings():GetService("UserGameSettings").SavedQualityLevel = Enum.SavedQualitySetting.QualityLevel1 end)
		pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level01 end)
	end
	graphics()
	pcall(setfpscap, 30)
	task.spawn(function()
		while getgenv().LS_ECO == id do
			task.wait(10)
			local ok, cap = pcall(function() return getfpscap() end)
			if ok and type(cap) == "number" and (cap > 60 or cap <= 0) then pcall(setfpscap, 30) end
			local ok2, q = pcall(function() return settings().Rendering.QualityLevel end)
			if ok2 and q ~= Enum.QualityLevel.Level01 then graphics() end
		end
	end)
end
-- ───────── back into the game after a lost connection ─────────
-- Only for lost connections, server shutdowns and the 20-minute idle kick.  NOT for a kick by the game or a moderator (267) and not when the
-- same account was opened somewhere else (273): coming back by force would be wrong there.  The way in is always floor 1: the game itself
-- sends the character on to the floor it was on.  LinkStart/rejoin_off.txt turns this off; every return is written to rejoin_log.txt.
local LOST = { [17] = true, [260] = true, [261] = true, [266] = true, [274] = true, [275] = true, [276] = true, [277] = true, [278] = true, [279] = true, [282] = true, [285] = true, [286] = true, [288] = true, [291] = true,
	-- send / replicator / network errors, server out of memory, and the newer transport errors (1025 took all eight out at once, 2026-12-22)
	[262] = true, [289] = true, [290] = true, [296] = true, [297] = true, [298] = true, [1024] = true, [1025] = true, [1026] = true, [1027] = true, [1028] = true, [1029] = true, [1030] = true }
if not (isfile and isfile("LinkStart/rejoin_off.txt")) then
	local GuiService, busy = game:GetService("GuiService"), false
	local function note(text)
		pcall(function()
			local f, line = "LinkStart/rejoin_log.txt", ("%s %s %s\n"):format(os.date("%m-%d %H:%M:%S"), lp.Name, text)
			if isfile(f) then appendfile(f, line) else writefile(f, line) end
		end)
	end
	local function comeBack(why)
		if busy then return end
		busy = true
		note("connection lost (" .. tostring(why) .. ") - going back in")
		for try = 1, 30 do
			task.wait(try == 1 and 5 or math.min(20 + try * 10, 120)) -- the internet may be gone for a while
			local ok, e = pcall(function() game:GetService("TeleportService"):Teleport(126607615038559, lp) end)
			note(("try %d %s"):format(try, ok and "sent" or tostring(e)))
		end
		busy = false
	end
	getgenv().LS_COMEBACK = comeBack
	local function look()
		local ok, code = pcall(function() return GuiService:GetErrorCode().Value end)
		if ok and LOST[code] then task.spawn(comeBack, code) end
	end
	pcall(function() GuiService.ErrorMessageChanged:Connect(function() task.wait(1) look() end) end)
	task.spawn(function() while not busy do task.wait(10) look() end end)
end

-- run what a button is connected to (some executors hide the function: then its connection is fired)
local function runSignal(sig)
	local hit = false
	local ok, cs = pcall(function() return getconnections(sig) end)
	for _, c in ipairs(ok and type(cs) == "table" and cs or {}) do
		local f
		pcall(function() f = c.Function end)
		if type(f) == "function" then hit = pcall(f) or hit else hit = pcall(function() c:Fire() end) or hit end
	end
	if not hit and firesignal then hit = pcall(firesignal, sig) end
	return hit
end

-- the title screen's own Play button, pressed through its own click handler (no mouse is moved)
local function titleOpen()
	local g = lp:FindFirstChild("PlayerGui") and lp.PlayerGui:FindFirstChild("TitleMenu")
	return g ~= nil and g.Enabled
end
local function pressPlay()
	local g = lp.PlayerGui:FindFirstChild("TitleMenu")
	local corner = g and g:FindFirstChild("Corner")
	local panel = corner and corner:FindFirstChild("PlayPanel")
	local play = panel and panel:FindFirstChild("Play")
	if not (play and play:IsA("GuiButton")) then return false end
	return runSignal(play.Activated)
end

-- accounts named in LinkStart/keepers.txt only hold the Col: they stay at level 1 in the town (level 10+ players cannot hit them)
local KEEPER = false
pcall(function() for n in readfile("LinkStart/keepers.txt"):gmatch("[%w_]+") do if n == lp.Name then KEEPER = true end end end)

-- ───────── brand-new account ─────────
local function plain(t) return (t:gsub("[\226\128\134\194\160%s]+", " ")) end
local function labelOf(b)
	if b:IsA("TextButton") and b.Text ~= "" then return plain(b.Text) end
	for _, x in ipairs(b:GetDescendants()) do if x:IsA("TextLabel") and x.Text ~= "" then return plain(x.Text) end end
	return ""
end
local function press(gui, want)
	for _, b in ipairs(gui:GetDescendants()) do
		if b:IsA("GuiButton") and labelOf(b) == want then
			local hit = false
			for _, ev in ipairs({ "Activated", "MouseButton1Click" }) do
				hit = runSignal(b[ev]) or hit
			end
			return hit
		end
	end
	return false
end
local function createCharacter()
	pressPlay()
	local g = lp.PlayerGui:WaitForChild("CharacterCreation", 30)
	if not g then return false end
	task.wait(4)
	for _ = 1, 4 do
		press(g, "Random")
		task.wait(0.8)
		press(g, "Jack of All Trades")
		task.wait(0.8)
		press(g, "Begin")
		local t = os.clock()
		repeat task.wait(0.5) until lp:GetAttribute("Created") == true or os.clock() - t > 10
		if lp:GetAttribute("Created") == true then return true end
	end
	return false
end
do
	local t, since = os.clock(), nil
	repeat -- "Created" may read false for a moment while an old account's data loads: it has to stay false for 12 s
		task.wait(0.5)
		if lp:GetAttribute("Created") == false and titleOpen() then since = since or os.clock() else since = nil end
	until lp:GetAttribute("Created") == true or since and os.clock() - since > 12 or os.clock() - t > 120
	if since and (tonumber(lp:GetAttribute("Level")) or 1) <= 1 and not isfile("LinkStart/autonew_off.txt") then
		if createCharacter() and not KEEPER then pcall(writefile, "LinkStart/goal_" .. lp.UserId .. ".txt", "on") end
	end
end

local t0, lastPress, tries = os.clock(), 0, 0
repeat task.wait(1)
	if lp:GetAttribute("Created") == true and titleOpen() and tries < 4 and os.clock() - lastPress > 8 then
		tries += 1
		lastPress = os.clock()
		pressPlay()
	end
until (lp.Character ~= nil and lp.Character:FindFirstChildOfClass("Humanoid") ~= nil and not titleOpen()) or os.clock() - t0 > 180
task.wait(2)
if isfile("LinkStart/UI.lua") and not getgenv().LSA_UI then
	loadstring(readfile("LinkStart/UI.lua"), "=LinkStartUI")()
end
if KEEPER then
	task.wait(3)
	if getgenv().LSG then getgenv().LSG.set(false) end
	if getgenv().LSA_CFG then getgenv().LSA_CFG.AutoFarm = false end
	pcall(setfpscap, 20)
end
