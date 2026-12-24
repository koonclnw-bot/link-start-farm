--!nocheck
--[[
  Link Start Goal - the whole way with one switch:
    floor 1: quests and quest mobs up to level 12  ->  floor boss (only when the boss gates are green)  ->  floor 2: auto fishing.
  The switch is remembered per account (LinkStart/goal_<UserId>.txt), so it goes on after a rejoin or a floor change.
  It drives the other modules: Auto.lua (farm), Boss.lua (one attempt at a time), Fish.lua (fishing).
]]
if getgenv().LSG_Stop then pcall(getgenv().LSG_Stop) end

local RS = game:GetService("ReplicatedStorage")
local lp = game:GetService("Players").LocalPlayer
local Remotes = RS:WaitForChild("Remotes")
local QuestState = require(lp.PlayerScripts:WaitForChild("QuestState"))
local FLOOR1, FLOOR2 = 126607615038559, 79696697291467

local FILE = "LinkStart/goal_" .. lp.UserId .. ".txt"
local G = { on = false, status = "off", targetLevel = 12, pineTries = 0, bossTries = 0, nextPine = 0, nextBoss = 0 }
pcall(function() G.on = isfile(FILE) and readfile(FILE) == "on" end)
getgenv().LSG = G
G.lightOn = getgenv().LS_LIGHT == true -- the scripts can be reloaded while the light mode is on
local running = true
local function M() return getgenv().LSA_M end
local function C() return getgenv().LSA_CFG end
local function say(s)
	if G.status == s then return end
	G.status = s
	local t = getgenv().LSA_Trace
	if t then t[#t + 1] = ("%.1f goal: %s"):format(os.clock() % 1000, s) end
end
-- ───────── how long everything takes: LinkStart/timeline_<UserId>.txt (survives rejoins and floor changes) ─────────
local TL = "LinkStart/timeline_" .. lp.UserId .. ".txt"
local tl = {}
pcall(function()
	for at, what in readfile(TL):gmatch("(%d+) ([^\n]+)") do tl[what:match("^(%S+)")] = tonumber(at) end
end)
G.times = tl
function G.mark(what, note)
	if tl[what] then return end
	tl[what] = os.time()
	local mins = tl.start and (tl[what] - tl.start) / 60 or 0
	local line = ("%d %s %s after %.1f min%s\n"):format(tl[what], what, os.date("%H:%M:%S"), mins, note and " (" .. note .. ")" or "")
	pcall(function() if isfile(TL) then appendfile(TL, line) else writefile(TL, line) end end)
end
-- small notes that must survive a server change: one line per key
local NOTES = "LinkStart/notes_" .. lp.UserId .. ".json"
local HS = game:GetService("HttpService")
local notes = {}
pcall(function() notes = HS:JSONDecode(readfile(NOTES)) end)
local function note(k, v) notes[k] = v pcall(writefile, NOTES, HS:JSONEncode(notes)) end
G.notes, G.note = notes, note
-- light mode: no 3D picture and 20 frames a second while fishing (CPU 19 % -> 2.5 %).  LinkStart/light_off.txt switches it off.
function G.light(on)
	if on and (isfile("LinkStart/light_off.txt") or isfile("LinkStart/light_off_" .. lp.UserId .. ".txt")) then return end
	pcall(setfpscap, 60) -- steady: with 20 the cap changed at every walk, and four windows froze for good while walking (2026-12-23, cause not proven)
	pcall(function() game:GetService("RunService"):Set3dRenderingEnabled(not on) end)
	-- without the 3D picture the window is glaring white: a calm dark sheet behind our own windows instead (the game's HUD is hidden with it)
	pcall(function()
		local hui = gethui and gethui() or game:GetService("CoreGui")
		local old = hui:FindFirstChild("LS_Night")
		if old then old:Destroy() end
		if on then
			local sg = Instance.new("ScreenGui")
			sg.Name, sg.IgnoreGuiInset, sg.ResetOnSpawn, sg.DisplayOrder = "LS_Night", true, false, -1000
			local f = Instance.new("Frame")
			f.Size, f.BackgroundColor3, f.BorderSizePixel = UDim2.fromScale(1, 1), Color3.fromRGB(20, 23, 27), 0
			f.Parent = sg
			sg.Parent = hui
		end
	end)
	G.lightOn = on
	getgenv().LS_LIGHT = on
	pcall(function() getgenv().LSS.show(on) end) -- the farm screen (Screen.lua) lies over the dark sheet
end

function G.set(on)
	G.on = on == true
	pcall(writefile, FILE, G.on and "on" or "off")
	if not G.on then
		say("off")
		if C() then C().AutoFarm = false end
		if getgenv().LSB_CFG then getgenv().LSB_CFG.Enabled = false end
		if getgenv().LSF_CFG then getgenv().LSF_CFG.Enabled = false end
	end
end
local function root()
	local h = lp.Character and lp.Character:FindFirstChildOfClass("Humanoid")
	return h and h.Health > 0 and lp.Character:FindFirstChild("HumanoidRootPart") or nil
end
local function quest(id) return QuestState.quests[id] end

-- walk somewhere with the farm switched off; true when it arrived
local function travel(name, pos, radius, limit, npc)
	local m = M()
	C().AutoFarm = false
	m.parkUntil, m.travelOk = nil, nil
	m.travelGoal = { name = name, npc = npc, pos = pos, radius = radius, deadline = os.clock() + limit }
	while running and G.on and m.travelGoal do task.wait(0.3) end
	return m.travelOk == true
end

-- ───────── five pine logs for Lumberjack Rolf: opens the bear and the stag quests, the best ones for level 5 to 7 ─────────
local LifeSkillState
pcall(function() LifeSkillState = require(lp.PlayerScripts:FindFirstChild("LifeSkillState", true)) end)
local function logs()
	local q = quest("FivePines")
	return q and q.counts and q.counts[1] or 0
end
local function chop(tree)
	local key = LifeSkillState and LifeSkillState.Key or Enum.KeyCode.E
	local A = getgenv().LSA_API
	local state, last = "wait", os.clock()
	local con = Remotes.LifeSkillEvent.OnClientEvent:Connect(function(kind, who, _, at)
		if kind == "GatherRefused" then state = "refused" return end
		if who ~= lp.Character then return end
		last = os.clock()
		if kind == "GatherStart" then state = "work"
		elseif kind == "Beat" and typeof(at) == "number" then -- strike when the ring closes
			task.spawn(function()
				local d = at - workspace:GetServerTimeNow()
				if d > 0 then task.wait(d) end
				A.tap(key, 0.05)
			end)
		elseif kind == "Gathered" or kind == "GatherStop" then state = "done" end
	end)
	A.tap(key, 0.08)
	local t0 = os.clock()
	while running and G.on and os.clock() - t0 < 45 do
		task.wait(0.1)
		if state == "done" or state == "refused" then break end
		if os.clock() - last > (state == "wait" and 3 or 8) then break end
	end
	con:Disconnect()
	task.wait(0.6)
	return state
end
local function pines()
	local m = M()
	if quest("FivePines").state == "available" then
		say("asking Rolf for the pine quest")
		if not travel("Rolf", m.npcPos("LumberjackRolf"), 5, 120, "LumberjackRolf") then return false, "no way to Rolf" end
		m.converse("LumberjackRolf", { "five pines", "accept" })
		task.wait(1)
		if quest("FivePines").state ~= "active" then return false, "Rolf did not give the quest" end
	end
	if not m.findItem("WoodcutterAxe") then return false, "no axe in the bag (Rolf gives one with the quest)" end
	local used, t0 = {}, os.clock()
	while running and G.on and logs() < 5 and quest("FivePines").state == "active" and os.clock() - t0 < 420 do
		say(("cutting pines %d/5"):format(logs()))
		local r = root()
		if not r then return false, "died" end
		local best, bd
		local sc = workspace:FindFirstChild("Floor1Parts") and workspace.Floor1Parts:FindFirstChild("Scatter")
		for _, d in ipairs(sc and sc:GetDescendants() or {}) do
			if d:IsA("Model") and d:GetAttribute("Node") == "Pine" and d:GetAttribute("Depleted") ~= true and (used[d] or 0) < 2 then
				local dd = (d:GetPivot().Position - r.Position).Magnitude
				if not bd or dd < bd then best, bd = d, dd end
			end
		end
		if not best then return false, "no pine tree loaded" end
		used[best] = (used[best] or 0) + 1
		local p = best:GetPivot().Position
		if (Vector3.new(p.X, r.Position.Y, p.Z) - r.Position).Magnitude > 6.5 then travel("pine", p, 6, 60) end
		local before = logs()
		G.lastChop = chop(best)
		if logs() > before then used[best] = 0 end
	end
	return logs() >= 5 or quest("FivePines").state ~= "active", "logs " .. logs()
end

-- healing potions for emergencies: the quick-heal key does nothing with an empty bag
local function potions()
	local it = M().findItem("HealingPotion")
	return it and (tonumber(it.count) or 1) or 0
end
local stockUp
local function nearShop()
	local m = M()
	local r, best, bd = root(), nil, nil
	for _, shop in ipairs({ "CampSupplies", "ItemShop", "Food", "Potions" }) do
		local npc = m.shopNpc(shop)
		local p = npc and m.npcPos(npc)
		if p and r and not (G.badShop or {})[npc] then
			local d = (p - r.Position).Magnitude
			if not bd or d < bd then best, bd = npc, d end
		end
	end
	return best, bd or math.huge
end
local function buyPotions(want)
	local m, best = M(), nearShop()
	if not best then return false, "no potion shop" end
	say("buying healing potions")
	if not travel("potion shop", m.npcPos(best), 7, 120, best) then
		G.badShop = G.badShop or {}
		G.badShop[best] = true -- next time another shop
		G.nextPotion = os.clock() + 240
		return false, "no way to " .. best
	end
	m.converse(best, { "ware", "shop", "trade", "browse", "buy", "goods", "look at", "see what" }, function() return m.shopOpen ~= nil end)
	local t0 = os.clock()
	repeat task.wait(0.2) until m.shopOpen or os.clock() - t0 > 2.5
	if not m.shopOpen then
		G.badShop = G.badShop or {}
		G.badShop[best] = true
		G.nextPotion = os.clock() + 240
		return false, best .. " did not open a shop"
	end
	for _ = 1, want do
		if potions() >= want or (tonumber(lp:GetAttribute("Col")) or 0) < 80 then break end
		Remotes.InventoryRequest:FireServer("Buy", m.shopOpen, "HealingPotion")
		task.wait(0.8)
	end
	return potions() > 0, "potions " .. potions()
end

-- everything for the boss: 6 potions or more, then as many healing crystals (450 Col, a full bar each) as the Col allows
function stockUp()
	local m = M()
	local npc = m.shopNpc("CampSupplies")
	if not npc then return false, "camp shop not found" end
	-- the sword first (the only smith is in town): ten minutes of blows wear off about a third
	local left, cost = m.wear()
	if left < 0.85 and (tonumber(lp:GetAttribute("Col")) or 0) >= (cost or 0) then
		say("mending the sword for the boss")
		local smith = m.smithNpc()
		if smith and travel("smith", m.npcPos(smith), 6, 260, smith) then
			local okR, r = pcall(m.repairTrip, smith)
			G.repairResult = tostring(okR and r)
		else
			G.repairResult = "no way to the smith"
		end
	end
	-- the quest for killing him: 6000 XP, 1200 Col, 3 crystals
	if quest("TheKoboldLord") and quest("TheKoboldLord").state == "available" and m.npcPos("Aldric") then
		say("asking Aldric for the Kobold Lord quest")
		if travel("Aldric", m.npcPos("Aldric"), 5, 260, "Aldric") then
			m.converse("Aldric", { "kobold lord", "accept" })
			task.wait(1)
		end
		G.lordQuest = quest("TheKoboldLord").state
	end
	local have = m.findItem("HealingCrystal")
	if have and (tonumber(have.count) or 0) >= 8 and potions() >= 6 or (tonumber(lp:GetAttribute("Col")) or 0) < 80 then
		return true, ("ready: potions %d, crystals %d"):format(potions(), have and tonumber(have.count) or 0)
	end
	say("stocking up for the boss")
	if not travel("camp shop", m.npcPos(npc), 7, 240, npc) then return false, "no way to the camp shop" end
	m.converse(npc, { "ware", "shop", "trade", "browse", "buy", "goods", "look at", "see what" }, function() return m.shopOpen ~= nil end)
	local t0 = os.clock()
	repeat task.wait(0.2) until m.shopOpen or os.clock() - t0 > 2.5
	if not m.shopOpen then return false, "the camp shop did not open" end
	local function col() return tonumber(lp:GetAttribute("Col")) or 0 end
	for _ = 1, 6 do
		if potions() >= 6 or col() < 80 then break end
		Remotes.InventoryRequest:FireServer("Buy", m.shopOpen, "HealingPotion")
		task.wait(0.8)
	end
	for _ = 1, 10 do
		if col() < 750 then break end -- 200 or more stay in the purse: the Fishing Rod costs 150
		Remotes.InventoryRequest:FireServer("Buy", m.shopOpen, "HealingCrystal")
		task.wait(0.8)
	end
	local cr = m.findItem("HealingCrystal")
	return true, ("potions %d, crystals %d"):format(potions(), cr and tonumber(cr.count) or 0)
end

-- Wait at the boss door until two or more stronger players go in, then follow them, once.  Kills whatever attacks us while waiting.
-- Needs getgenv().LSG_AllowBoss == true and a passed rehearsal (getgenv().DRILL_OK).
-- somebody who attacks players: an orange or red name close by, or a player's blow in the last seconds
local function attacker()
	local ch, r = lp.Character, root()
	if not (ch and r) then return nil end
	local id, at = tonumber(ch:GetAttribute("LastAttackerId")) or 0, tonumber(ch:GetAttribute("LastHurtAt")) or 0
	if id > 0 and workspace:GetServerTimeNow() - at < 5 then return "hit by a player" end
	for _, p in ipairs(game:GetService("Players"):GetPlayers()) do
		local k = tostring(p:GetAttribute("Karma")):lower()
		local q = p ~= lp and (k == "orange" or k == "red") and p.Character and p.Character:FindFirstChild("HumanoidRootPart")
		if q and (q.Position - r.Position).Magnitude < 220 then return k .. " player close by" end
	end
	return nil
end
function G.doorWait()
	local m, c = M(), C()
	local DOOR = Vector3.new(0, 49, -2157)
	G.doorResult = nil
	if not (getgenv().LSG_AllowBoss == true and getgenv().DRILL_OK == true) then G.doorResult = "not allowed or rehearsal not passed" return end
	local W = getgenv().BRW
	if not (W and W.on) then G.doorResult = "watcher not running" return end
	local saved = {}
	for _, k in ipairs({ "RestBelow", "AbortHpFraction", "SurvivalHits", "MaxHostilesNear", "PackBudget", "BurstFraction", "AutoQuests", "QuestTalk", "AutoDaily", "AutoShop" }) do saved[k] = c[k] end
	local function restore()
		m.bossMode = nil
		for k, v in pairs(saved) do c[k] = v end
	end
	local t0, before = os.clock(), W.inside
	local quietFrom
	while running and G.on and os.clock() - t0 < (G.doorFor or 2700) do
		local r = root()
		if not r then G.doorResult = "died at the door" break end
		if (r.Position - DOOR).Magnitude > 40 then
			restore()
			-- hurt: the walk is given up below half health, and four of those looked like "no way to the door" (2026-12-22 16:09)
			local hr, t2 = lp.Character:FindFirstChildOfClass("Humanoid"), os.clock()
			while running and G.on and hr and hr.Parent and hr.Health > 0 and hr.Health < 0.8 * hr.MaxHealth and os.clock() - t2 < 240 do
				say(("resting before the door: %d%% HP"):format(hr.Health / hr.MaxHealth * 100))
				if m.inFight() then c.AutoFarm = true else c.AutoFarm = false Remotes.InventoryRequest:FireServer("QuickHeal") end
				task.wait(m.inFight() and 1 or 5)
			end
			c.AutoFarm = false
			if G.innerRoad then G.innerRoad() end
			if not travel("boss door", DOOR, 5, 240) then G.doorTries = (G.doorTries or 0) + 1 if G.doorTries > 3 then G.doorResult = "no way to the door" break end end
			before = W.inside
		end
		say("waiting at the boss door for others")
		local bad = attacker()
		if bad then -- a level-10 player killed one of ours at the door (2026-12-22 14:35): do not stand and wait for it
			restore()
			c.AutoFarm = false
			G.doorResult = "unsafe door: " .. bad
			return
		end
		if not m.bossMode then
			c.RestBelow, c.AbortHpFraction, c.SurvivalHits, c.MaxHostilesNear, c.PackBudget, c.BurstFraction = 0, 0, 1, 9, 9, 9
			c.AutoQuests, c.QuestTalk, c.AutoDaily, c.AutoShop = false, false, false, false
			m.bossMode = { id = "door", boss = "none", addRange = 26 }
			c.AutoFarm = true
		end
		local h = lp.Character:FindFirstChildOfClass("Humanoid")
		-- 2 or 3 others: with six (boss 15,700 HP) he died and we lived, but got no title and no Col - too small a part of the damage, it seems
		-- (one character, 2026-12-22 12:20); the wins were with 2 or 3 others
		if W.inside >= 2 and W.inside <= 3 and before < 2 and h and h.Health > 0.85 * h.MaxHealth and G.bossTries < 1 then
			G.bossTries += 1
			restore()
			c.AutoFarm = false
			say("following the others in")
			getgenv().LSB_CFG.Enabled = true
			task.wait(2)
			while running and G.on and getgenv().LSB_CFG.Enabled do task.wait(1) end
			getgenv().LSG_AllowBoss = nil -- one attempt, as agreed
			G.doorResult = "boss attempt: " .. tostring(getgenv().LSB.result)
			return
		end
		if W.inside < 2 then before = W.inside end
		-- nobody even near the door for 7 minutes: another server (one character stood 18 minutes at a door nobody came to, 2026-12-22 17:54)
		if not quietFrom or W.crowd > 0 then quietFrom = os.clock() end
		if os.clock() - quietFrom > 420 then G.doorResult = "nobody came" break end
		task.wait(0.5)
	end
	restore()
	G.doorResult = G.doorResult or "nobody came"
end

-- ───────── the boss, as it was won on 2026-12-21: full server -> stock up -> wait at the door -> follow 2+ stronger players in ─────────
-- Alone it is lost in 40 s, so this never goes in alone.  One attempt per account; a lost one stops here and waits for a person.
local function hop()
	if not (running and G.on) then return false, "switched off" end
	local ok, body = pcall(function()
		return game:HttpGet("https://games.roblox.com/v1/games/" .. game.PlaceId .. "/servers/Public?sortOrder=Desc&limit=100&excludeFullGames=true")
	end)
	local ok2, d = pcall(function() return HS:JSONDecode(body) end)
	if not (ok and ok2 and type(d.data) == "table") then return false, "no server list" end
	local c, seen = {}, type(notes.seen) == "table" and notes.seen or {}
	if not table.find(seen, game.JobId) then seen[#seen + 1] = game.JobId end
	while #seen > 8 do table.remove(seen, 1) end
	note("seen", seen) -- not back to a server that was quiet
	for _, x in ipairs(d.data) do
		if not table.find(seen, x.id) and x.playing >= 16 and x.playing <= (x.maxPlayers or 24) - 2 and (x.fps or 60) > 45 then c[#c + 1] = x end
	end
	if #c == 0 then return false, "no fuller server" end
	local x = c[math.random(1, math.min(#c, 8))]
	note("hops", (notes.hops or 0) + 1)
	note("hopAt", os.time())
	say(("moving to a server with %d players"):format(x.playing))
	task.wait(1)
	pcall(function() game:GetService("TeleportService"):TeleportToPlaceInstance(game.PlaceId, x.id, lp) end)
	task.wait(40)
	return false, "the server change did not happen"
end
local function strongHere()
	local n = 0
	for _, p in ipairs(game:GetService("Players"):GetPlayers()) do
		if p ~= lp and (tonumber(p:GetAttribute("Level")) or 0) >= 14 then n += 1 end
	end
	return n
end
local function bossPhase()
	local m, c = M(), C()
	-- a loss that cost no life (3 left) is only some Col: try again, but not without money for potions; a lost life waits for a person
	local tries, lives = notes.bossTries or 0, tonumber(lp:GetAttribute("Lives")) or 0
	-- the potions of this try can be used up without a try (thrown out of a room, fights on the way): shop again instead of going in with none
	-- notes.noPotions (set for one character by its owner): straight to the door; in the room it hits, steps back below 60 % HP and waits
	if notes.noPotions then
		if notes.stockedTry ~= tries then G.bossTries = 0 note("stockedTry", tries) end
		G.stocked = true
	elseif tries >= 1 and notes.stockedTry == tries and potions() < 2 and os.time() - (notes.stockedAt or 0) > 600 then note("stockedTry", -1) end
	if tries >= 1 and tries < 5 and lives >= 3 then
		if (tonumber(lp:GetAttribute("Col")) or 0) < 1200 and potions() < 5 and notes.stockedTry ~= tries then
			G.nextBoss = os.clock() + 120 -- the farm goes on meanwhile
			say("boss: earning Col for potions before try " .. tries + 1)
			c.AutoFarm = true
			return
		end
		if notes.stockedTry ~= tries then -- kept in the file: a server change must not send us shopping again
			G.stocked, G.bossTries = false, 0
			note("stockedTry", tries)
			note("stockedAt", 0)
		end
	elseif tries >= 1 then
		say("boss attempt lost - waiting for your decision (Boss tab)")
		G.nextBoss = os.clock() + 300
		return
	end
	if m.inFight() or getgenv().LSA_Stats.state == "quest" then G.nextBoss = 0 c.AutoFarm = true return end -- fight back, then go on
	G.mark("level12")
	-- five changes in a row are enough, but not for ever: one character would have waited at one empty door all day (2026-12-22)
	if (notes.hops or 0) >= 5 and os.time() - (notes.hopAt or 0) > 1200 then note("hops", 2) end
	c.AutoFarm = false
	if strongHere() < 2 and (notes.hops or 0) < 5 then
		local _, why = hop()
		say("server change: " .. tostring(why))
	end
	if not G.stocked and os.time() - (notes.stockedAt or 0) > 1500 then
		G.stocked = true
		note("stockedAt", os.time())
		m.shopOpen = nil
		local ok, done, why = pcall(stockUp)
		G.stockResult = tostring(ok and why or done)
		say(G.stockResult)
		m.travelGoal = nil
		G.mark("stocked")
	end
	if not (getgenv().BRW and getgenv().BRW.on) then pcall(function() loadstring(readfile("LinkStart/watch.lua"), "=watch")() end) end
	getgenv().DRILL_OK, getgenv().LSG_AllowBoss = true, true
	G.doorFor, G.doorTries = 900, 0
	local ok, err = pcall(G.doorWait)
	if not (running and G.on) then return end -- switched off or replaced by a new version: that is not "nobody came" (it left good servers, 2026-12-22 18:03)
	G.doorResult = ok and G.doorResult or tostring(err)
	say("door: " .. tostring(G.doorResult))
	if tostring(G.doorResult):find("^unsafe door") then
		G.bossTries = 0
		note("hops", math.min(notes.hops or 0, 3)) -- leaving a killer does not use up the server changes
		hop()
		G.nextBoss = os.clock() + 5
		return
	end
	if G.doorResult == "no way to the door" and G.offTheHill and G.offTheHill() then
		G.bossTries, G.nextBoss = 0, os.clock() + 2
		return
	end
	if G.doorResult == "no way to the door" and G.backToTown then -- up on the hills over the labyrinth: start again from the town
		pcall(G.backToTown)
		local r = root()
		if r and Vector3.new(r.Position.X, 0, r.Position.Z).Magnitude > 420 and not m.inFight() then -- the button would not: another server begins in the town
			note("hops", math.min(notes.hops or 0, 3))
			hop()
		end
		G.bossTries, G.nextBoss = 0, os.clock() + 2
		return
	end
	local res = tostring(getgenv().LSB.result)
	if res == "boss gone" then -- out of the room without a win looks the same (from the town there is no boss to be seen): the title proves it
		local t0 = os.clock()
		repeat task.wait(0.5) until tostring(lp:GetAttribute("Titles")):find("IllfangSlayer") or os.clock() - t0 > 10
		if not tostring(lp:GetAttribute("Titles")):find("IllfangSlayer") then
			getgenv().LSB.result = "died"
			local h = lp.Character and lp.Character:FindFirstChildOfClass("Humanoid")
			if h and root() and root().Position.Z < -1900 then -- put out at the door, alive: the fight was won by the others
				say("the boss fell but we got no credit - again")
				G.bossTries, G.nextBoss = 0, os.clock() + 10
				return
			end
			res = "died"
			say("out of the boss room without the win")
		end
	end
	if res == "boss gone" then
		G.mark("boss")
		note("bossWon", true)
	elseif res == "died" or tostring(G.doorResult):find("boss attempt", 1, true) and res ~= "locked" and res ~= "no route" and res ~= "door silent" and not res:find("^left") then
		note("bossTries", (notes.bossTries or 0) + 1)
	else
		G.bossTries = 0 -- we never got in: that was no attempt
		-- never change the server out of a boss room: that throws the attempt away
		if G.doorResult == "nobody came" then note("hops", math.min(notes.hops or 0, 3)) end -- the wait itself paces these changes
		if (notes.hops or 0) < 5 and not (getgenv().LSB.insideRoom and getgenv().LSB.insideRoom()) then hop() end
	end
	G.nextBoss = os.clock() + 10
end
-- after the boss: the game's own "back to town" (30 s) instead of walking out of the maze, where the straight way sticks on a statue
local function backToTown()
	local r = root()
	if not r or Vector3.new(r.Position.X, 0, r.Position.Z).Magnitude < 420 or lp:GetAttribute("BossRoom") ~= nil or r.Position.X > 5000 then return end
	say("back to town")
	-- the server refuses it for about a minute after the last hit ("You can't do that in a fight."): pressed right after the boss it
	-- did nothing, and the walk out stuck on a wall (2026-12-21 21:53).  So: wait until the fight marker has run out, then press.
	local t0 = os.clock()
	local function far() r = root() return r and Vector3.new(r.Position.X, 0, r.Position.Z).Magnitude >= 420 end
	local function counting() return lp.Character and typeof(lp.Character:GetAttribute("UnstuckUntil")) == "number" end
	-- the button has a pause of several minutes ("You can do that again in 8 minutes."): pressing on was nine minutes of standing still
	local paused = false
	local con = Remotes.InventoryEvent.OnClientEvent:Connect(function(kind, text)
		if kind == "Notice" and tostring(text):find("again in") then paused = true end
	end)
	while running and G.on and far() and not paused and os.clock() - t0 < 300 do
		local left = (tonumber(lp:GetAttribute("EnemyCombatUntil")) or 0) - workspace:GetServerTimeNow()
		local left2 = (tonumber(lp:GetAttribute("PlayerCombatUntil")) or 0) - workspace:GetServerTimeNow()
		left = math.max(left, left2)
		if left > 0 then
			say(("back to town: the fight marker runs %d s more"):format(left))
			C().AutoFarm = M().inFight() == true -- somebody is on us: fight back; otherwise stand still
			task.wait(0.5)
		elseif counting() then
			say("back to town: counting down")
			C().AutoFarm = false
			task.wait(0.5)
		else
			C().AutoFarm = false
			task.wait(0.5)
			M().lastToTown = 0
			M().toTown()
			local t1 = os.clock()
			repeat task.wait(0.25) until counting() or not far() or os.clock() - t1 > 4
		end
	end
	con:Disconnect()
	C().AutoFarm = false
	task.wait(2)
end

G.backToTown = backToTown

-- Up on the hill behind the labyrinth the path finder finds nothing: the land below is not loaded yet.  A new server puts us back on the very
-- same spot, and the town button has a pause of 20 minutes, so one character stood there for half an hour (2026-12-22).  Down in short legs,
-- each inside the loaded land; every leg was walked for real.
local WAYS = {
	{ Vector3.new(-301, 124, -2031), Vector3.new(-374, 135, -1908), Vector3.new(-379, 119, -1863), Vector3.new(-414, 59, -1759), Vector3.new(-484, 46, -1623),
		-- and on to the front of the labyrinth: from the wolves the planner went straight up the hill again (2026-12-22 16:20)
		Vector3.new(-366, 20, -1557), Vector3.new(-339, 20, -1371), Vector3.new(-254, 20, -1476), Vector3.new(-183, 20, -1517), Vector3.new(-31, 46, -1517) },
	{ Vector3.new(318, 52, -2017), Vector3.new(352, 52, -1869), Vector3.new(333, 50, -1801) },
}
function G.offTheHill()
	local r = root()
	if not r then return false end
	local way, from, best
	for _, w in ipairs(WAYS) do
		for i, p in ipairs(w) do
			local d = (p - r.Position).Magnitude
			if d < 110 and (not best or d < best) then way, from, best = w, i, d end
		end
	end
	if not way or from == #way and best < 15 then return false end
	say("walking down from the hill")
	for i = math.min(from + (best < 25 and 1 or 0), #way), #way do
		local ok = false
		for _ = 1, 3 do
			local p = way[i]
			local rp = RaycastParams.new()
			rp.FilterDescendantsInstances = { lp.Character }
			local f = workspace:Raycast(p + Vector3.new(0, 60, 0), Vector3.new(0, -200, 0), rp)
			ok = travel("down the hill", f and f.Position + Vector3.new(0, 3, 0) or p, 12, 25)
			if ok then break end
			task.wait(2) -- the land ahead is still loading
		end
		if not ok then return false end
	end
	return true
end

-- The road inside the labyrinth, from its mouth to the boss door: the game's own path (645 studs), read at the door on 2026-12-22 16:29.
-- Without it the planner, which cannot see the far end yet, took legs of 250 studs out of the hall and up the hill behind it.
local INNER = {
	Vector3.new(9, 50, -1558), Vector3.new(10, 50, -1612), Vector3.new(18, 50, -1672), Vector3.new(47, 50, -1723), Vector3.new(65, 50, -1783),
	Vector3.new(69, 50, -1841), Vector3.new(60, 50, -1896), Vector3.new(69, 50, -1955), Vector3.new(67, 50, -2012), Vector3.new(43, 50, -2063),
	Vector3.new(17, 50, -2117),
}
function G.innerRoad()
	local r = root()
	if not r or r.Position.Y > 75 then return false end -- up on the hill: offTheHill() first
	local from, best = 1, math.huge
	for i, p in ipairs(INNER) do
		local d = (p - r.Position).Magnitude
		if d < best then from, best = i, d end
	end
	if r.Position.Z > -1540 or best > 90 then from = 1 end
	for i = from, #INNER do
		if not travel("labyrinth road", INNER[i], 10, i == 1 and 240 or 45) then return false end
	end
	return true
end

-- the teleport gate in the town square: true, "open"/"closed" for a floor; go = true also presses its Teleport button
local function gate(floor, go)
	say("teleport gate")
	if not travel("teleport gate", Vector3.new(0, 4, 0), 9, 180) then return false, "no way to the gate" end
	local prompt
	for _, d in ipairs(workspace:GetDescendants()) do
		if d:IsA("ProximityPrompt") and d.Name == "Teleport" and d.Parent and d.Parent.Name == "GatePrompt" then prompt = d break end
	end
	if not prompt then return false, "gate prompt not found" end
	local list
	local con = Remotes.GateEvent.OnClientEvent:Connect(function(kind, data) if kind == "Open" then list = data end end)
	pcall(fireproximityprompt, prompt)
	local t0 = os.clock()
	repeat task.wait(0.2) until list or os.clock() - t0 > 4
	con:Disconnect()
	if type(list) ~= "table" then return false, "the gate did not answer" end
	local found
	local function look(t, depth)
		for _, v in pairs(t) do
			if type(v) == "table" then
				if v.floor == floor and v.open ~= nil then found = v elseif depth < 3 then look(v, depth + 1) end
			end
		end
	end
	look(list, 0)
	if not found then return false, "floor " .. floor .. " is not in the gate's list" end
	if found.open ~= true then return true, "closed" end
	if go then Remotes.GateRequest:FireServer("Travel", floor) task.wait(20) end
	return true, "open"
end
G.gate = gate

local function spendStats()
	local n = tonumber(lp:GetAttribute("StatPoints")) or 0
	if n > 0 and os.clock() - (G.statAt or 0) > 20 then
		G.statAt = os.clock()
		Remotes.ProfileRequest:FireServer("Stats", { Prowess = n }) -- same request as the Confirm button on the stats page
	end
end

local function step()
	local m, c = M(), C()
	if not (m and c and root()) then return end
	G.mark("start")
	if not G.capped and not (getgenv().LSA_M and getgenv().LSA_M.travelGoal) then G.capped = true pcall(setfpscap, G.lightOn and 60 or game.PlaceId == FLOOR1 and 45 or 30) end -- fights need 60, more only heats the computer
	spendStats()
	-- a beginner with 3 lives loses only some Col by dying: finish the fight instead of running off at half health while the monster heals
	-- (level 11: 8 kills in 20 minutes, 8 retreats).  From 10,000 Col on, or without that protection, careful again.
	do
		local bold = game.PlaceId == FLOOR1 and lp:GetAttribute("Beginner") == true and (tonumber(lp:GetAttribute("Lives")) or 0) >= 3
			and (tonumber(lp:GetAttribute("Col")) or 0) < 10000 and not m.bossMode and os.clock() > (G.carefulUntil or 0)
		if bold ~= G.bold and not m.bossMode then
			G.bold = bold
			local v = bold and { 0.20, 0.75, 0.55, 0.80, 0.50 } or { 0.50, 0.28, 0.80, 0.95, 0.40 }
			c.AbortHpFraction, c.BurstFraction, c.RestBelow, c.ResumeAt, c.HealHpFraction = v[1], v[2], v[3], v[4], v[5]
		end
	end
	if (tonumber(lp:GetAttribute("Lives")) or 3) <= 1 then
		c.AutoFarm = false
		say("STOPPED: only one life left")
		return
	end
	local died = (getgenv().LSA_Stats.deaths or 0)
	if died > (G.deaths or 0) then
		G.deathLog = G.deathLog or {}
		for _ = 1, math.min(died - (G.deaths or 0), 5) do table.insert(G.deathLog, os.clock()) end
		G.deaths = died
		G.deathAt = os.clock()
	end
	-- deaths of the last hour count, not all of a night: a beginner with 3 lives pays about 10 % of a small purse and keeps all XP, and one
	-- with 5 deaths in 2 h 20 min was levelling faster than any before it when the old rule switched it off (2026-12-22 07:06)
	local recent = 0
	for _, at in ipairs(G.deathLog or {}) do if os.clock() - at < 3600 then recent += 1 end end
	local safe = lp:GetAttribute("Beginner") == true and (tonumber(lp:GetAttribute("Lives")) or 0) >= 3
	if recent >= 3 and safe and os.clock() > (G.carefulUntil or 0) and os.clock() - G.deathAt < 60 then G.carefulUntil = os.clock() + 1800 end
	-- our bag lies somewhere on floor 1: fetch it before anything else (floor 2: Fish.lua does it)
	-- a beginner loses about 10 % of the Col and no life: a bag with 270 Col is not worth walking back into two Crag Lizards (2026-12-21)
	if game.PlaceId == FLOOR1 and recent < 3 and (tonumber(lp:GetAttribute("Col")) or 0) >= 10000 and not m.inFight() then
		for _, k in ipairs(RS:FindFirstChild("DeathBagMarks") and RS.DeathBagMarks:GetChildren() or {}) do
			G.bagTries = G.bagTries or {}
			if k:IsA("Vector3Value") and k:GetAttribute("OwnerId") == lp.UserId and (G.bagTries[k] or 0) < 2 then
				local h = lp.Character:FindFirstChildOfClass("Humanoid")
				if h.Health < 0.8 * h.MaxHealth then return end
				G.bagTries[k] = (G.bagTries[k] or 0) + 1
				say("fetching my bag")
				if travel("my bag", k.Value, 4, 240) then
					for _, p in ipairs(workspace.DeathBags:GetDescendants()) do if p:IsA("ProximityPrompt") then pcall(fireproximityprompt, p) end end
					task.wait(1)
					for _, t in ipairs(game:GetService("CollectionService"):GetTagged("DeathBag")) do
						if t:GetAttribute("BagId") then Remotes.DeathBagRequest:FireServer("TakeAll", t:GetAttribute("BagId")) task.wait(0.8) end
					end
				end
				m.travelGoal = nil
				return
			end
		end
	end
	if recent >= (safe and (game.PlaceId == FLOOR1 and 10 or 5) or 2) then -- something is wrong with the plan, not bad luck: wait for a person
		G.set(false)
		say("STOPPED: died " .. recent .. " times within an hour")
		return
	end
	if game.PlaceId == FLOOR2 then
		c.AutoFarm = c.AutoFarm and getgenv().LSF_CFG.Enabled -- the fishing module borrows the farm engine when it needs Col
		getgenv().LSF_CFG.Enabled = true
		say("floor 2: fishing")
		G.mark("floor2")
		local F = getgenv().LSF_Stats
		-- the light mode is his choice (panel switch): by itself it hid the whole game (2026-12-21).  Once chosen it comes on right after
		-- every join; the low frame rate waits for the first fish, because buying a rod or earning for it needs the full one.
		if isfile("LinkStart/light_on_" .. lp.UserId .. ".txt") and not G.lightOn then
			G.light(true)
			if G.lightOn and (F and F.caught or 0) < 1 then G.lightWarm = true pcall(setfpscap, 60) end
		end
		if F and (F.caught or 0) >= 1 then
			G.mark("firstfish")
			G.lightWarm = nil
		end
		return
	elseif game.PlaceId ~= FLOOR1 then
		return
	end
	if G.testGate then -- only looks at the gate's list, does not travel
		G.testGate = nil
		local _, a, b = pcall(gate, 2, false)
		G.gateResult = tostring(a) .. " / " .. tostring(b)
	end
	if notes.bossWon and not tostring(lp:GetAttribute("Titles")):find("IllfangSlayer") then -- written down by mistake (2026-12-22 09:44)
		note("bossWon", nil)
		note("bossTries", math.max(notes.bossTries or 0, 1))
		if getgenv().LSB.result == "boss gone" then getgenv().LSB.result = "died" end
	end
	local first = quest("TheFirstFloor")
	if (first and (first.state == "done" or first.state == "ready") or getgenv().LSB.result == "boss gone" or notes.bossWon) and os.clock() > (G.nextGate or 0) then
		G.nextGate = os.clock() + 60
		pcall(backToTown)
		local ok, done, why = pcall(gate, 2, true)
		say("gate to floor 2: " .. tostring(ok and why or done))
		if ok and why == "open" then return end
	end
	local lvl = tonumber(lp:GetAttribute("Level")) or 1
	if G.order and (G.order == "door" or not m.inFight() and getgenv().LSA_Stats.state ~= "quest") then
		local what = G.order
		G.order = nil
		m.shopOpen = nil
		if what == "stock" then
			local ok, done, why = pcall(stockUp)
			G.stockResult = tostring(ok and why or done)
			say(G.stockResult)
		elseif what == "door" then
			local ok, why = pcall(G.doorWait)
			say("door: " .. tostring(ok and G.doorResult or why))
		end
		m.travelGoal = nil
		return
	end
	G.mark("lv" .. lvl)
	if lvl >= G.targetLevel and os.clock() > G.nextBoss and not notes.bossWon and not (first and (first.state == "done" or first.state == "ready")) then
		bossPhase()
		return
	end
	local q = quest("FivePines")
	if lvl >= 4 and lvl < 9 and q and (q.state == "available" or q.state == "active" and logs() < 5) and G.pineTries < 3 and os.clock() > G.nextPine
		and not m.inFight()
		and getgenv().LSA_Stats.state ~= "quest" then
		G.pineTries += 1
		G.nextPine = os.clock() + 600
		local ok, done, why = pcall(pines)
		say(ok and done and "pine logs ready" or ("pines: " .. tostring(ok and why or done):sub(1, 80)))
		G.pineResult = G.status
		m.travelGoal = nil
	end
	if potions() <= 1 and (tonumber(lp:GetAttribute("Col")) or 0) >= 700 and os.clock() > (G.nextPotion or 0) and not m.inFight()
		and getgenv().LSA_Stats.state ~= "quest" and select(2, nearShop()) < 450 then -- only when we pass one: a walk across the map cost two minutes
		G.nextPotion = os.clock() + 300
		m.shopOpen = nil
		local ok, done, why = pcall(buyPotions, math.clamp(math.floor(((tonumber(lp:GetAttribute("Col")) or 0) - 300) / 80), 5, 14)) -- one long walk, a full bag
		G.potionResult = tostring(ok and why or done)
		say(G.potionResult)
		m.travelGoal = nil
	end
	-- four minutes without a kill while one monster is all that is missing for a well paid quest: go in with the boss rules, once in 10 min
	local kills = getgenv().LSA_Stats.kills or 0
	if kills ~= G.killsSeen then G.killsSeen, G.killAt = kills, os.clock() end
	if lvl < G.targetLevel and os.clock() - (G.killAt or os.clock()) > 240 and os.clock() > (G.nextPush or 0) and isfile("LinkStart/push.lua") and m.HOMES then
		G.nextPush = os.clock() + 600
		local QD, best, bx, bq = require(RS.Shared.QuestData), nil, 0, nil
		for id, q in pairs(QuestState.quests) do
			local d = QD[id]
			for i, o in ipairs(q.state == "active" and d and d.objectives or {}) do
				local xp = d.reward and tonumber(d.reward.xp) or 0
				if o.kind == "kill" and m.HOMES[o.mob] and o.count - (q.counts and q.counts[i] or 0) == 1 and xp >= 1200 and xp > bx then best, bx, bq = o.mob, xp, id end
			end
		end
		if best then
			say("last " .. best .. " for " .. bq .. ": going in")
			loadstring(readfile("LinkStart/push.lua"), "=push")(best, bq, m.HOMES[best], 150)
			return
		end
	end
	if not c.AutoFarm then c.AutoFarm = true end
	if lvl < G.targetLevel then say(("leveling %d -> %d"):format(lvl, G.targetLevel)) end
end

task.spawn(function()
	while running do
		task.wait(2)
		if G.on then
			local ok, err = pcall(step)
			if not ok then say("error: " .. tostring(err):sub(1, 90)) end
		end
	end
end)
getgenv().LSG_Stop = function() running = false getgenv().LSG_Stop = nil end
