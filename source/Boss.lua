--!nocheck
--[[
  Link Start Boss — one attempt at the floor boss that opens the next floor (floor 1: Illfang the Kobold Lord).
  It is LOCKED behind readiness gates and refuses to start while any gate fails.  Nothing here has been run against the real
  boss yet: the gates exist so that the first real attempt is made only when the numbers say the character is ready.

  What it does when every gate is green and the switch is on:
    walk to the boss door  ->  press E, read the room list the server sends  ->  BossRequest("Enter", id)
    ->  fight the boss with the farm engine (its parry / dodge), no retreat inside the sealed room
    ->  report: boss dead / character died / timed out.  One attempt per switch-on.
  Needs the farm engine (LinkStart/Auto.lua) loaded first.
]]

if getgenv().LSB_Stop then pcall(getgenv().LSB_Stop) end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local lp = Players.LocalPlayer
local Remotes = RS:WaitForChild("Remotes")
local Shared = RS:WaitForChild("Shared")
local FloorData = require(Shared:WaitForChild("FloorData"))
local MobData = require(Shared:WaitForChild("MobData"))
local Items = require(Shared:WaitForChild("ItemData")).Items
local MobState = require(lp.PlayerScripts:WaitForChild("MobState"))
local InventoryState = require(lp.PlayerScripts:WaitForChild("InventoryState"))
local QuestState = require(lp.PlayerScripts:WaitForChild("QuestState"))
local BossEvent = Remotes:WaitForChild("BossEvent")
local BossRequest = Remotes:WaitForChild("BossRequest")

local CFG = getgenv().LSB_CFG or {}
local DEFAULTS = {
	Enabled = false,         -- the switch: one attempt per switch-on
	IgnoreGates = false,     -- NEVER on by default: lets the attempt start even though a gate is red
	MinSamples = 30,         -- defences of each attack kind before it counts as "known"
	MaxHurt = 0.12,          -- share of those that may still hurt
	HitsToSurvive = 2.5,       -- max HP must stand this many of the boss's biggest hits
	TimeoutS = 900,
}
for k, v in pairs(DEFAULTS) do if CFG[k] == nil then CFG[k] = v end end
getgenv().LSB_CFG = CFG

local B = { status = "idle", gates = {}, attempts = 0, result = "-" }
getgenv().LSB = B
local running = true
local conns = {}
local function eng() return getgenv().LSA_M, getgenv().LSA_CFG, getgenv().LSA_API end
local function T(s)
	B.status = s
	local t = getgenv().LSB_Trace or {}
	t[#t + 1] = os.date("%H:%M:%S ") .. s
	if #t > 25 then table.remove(t, 1) end
	getgenv().LSB_Trace = t
end

local function floorNow()
	for _, f in ipairs(FloorData.Floors) do
		if f.place == game.PlaceId then return f.floor end
	end
	return 1
end

-- ids of the quests that complete when the floor boss dies (QuestData: TheFirstFloor = kill Illfang, ...)
local CLEAR_QUEST = { [1] = "TheFirstFloor", [2] = "TheSecondFloor", [3] = "TheThirdFloor" }
local function cleared(floor)
	local q = CLEAR_QUEST[floor] and QuestState.quests[CLEAR_QUEST[floor]]
	return q ~= nil and (q.state == "done" or q.state == "completed" or q.state == "finished")
end

local function bossBiggestHit(def)
	local best = 0
	for _, a in ipairs(def.attacks or {}) do best = math.max(best, tonumber(a.damage) or 0) end
	return best * 1.5 -- the game's damage scale for monsters
end

local function bossKinds(def)
	local kinds = {}
	for _, a in ipairs(def.attacks or {}) do kinds[tostring(a.kind or "melee")] = true end
	return kinds
end

-- ───────────────────────── the gates ─────────────────────────
function B.checkGates()
	local M = eng()
	local floor = floorNow()
	local fd = FloorData.get(floor)
	local def = fd and MobData[fd.boss or ""]
	local gates = {}
	local function gate(name, ok, have)
		gates[#gates + 1] = { name = name, ok = ok == true, have = have }
	end
	if not (M and def) then
		gate("farm engine loaded and the floor has a known boss", false, M and "no boss data" or "engine missing")
		B.gates = gates
		return false, gates
	end
	local level = tonumber(lp:GetAttribute("Level")) or 1
	local lives = tonumber(lp:GetAttribute("Lives")) or 0
	local hp = lp.Character and lp.Character:FindFirstChildOfClass("Humanoid")
	local maxHp = hp and hp.MaxHealth or 0
	local hit = bossBiggestHit(def)

	gate(("floor boss is not beaten yet (%s)"):format(def.name or fd.boss), not cleared(floor), cleared(floor) and "already cleared" or "open")
	gate(("level %d or more (boss is level %d)"):format(def.level or 1, def.level or 1), level >= (def.level or 1), "level " .. level)
	local crowd = getgenv().BRW and getgenv().BRW.inside or 0
	gate(("max HP stands %d of its biggest hits (%d each)"):format(CFG.HitsToSurvive, math.floor(hit)), maxHp >= CFG.HitsToSurvive * hit, ("%d HP"):format(maxHp))
	-- Reserve: all the HP we can bring (bar + crystals + potions the toxicity limit lets us drink) against the damage to expect:
	-- one attack every 3 s for as long as the boss lasts at our measured 14 damage a second, with our measured share of hits.
	local function count(id) local e = M.findItem(id) return e and (tonumber(e.count) or 1) or 0 end
	local avg, n = 0, 0
	for _, a in pairs(def.attacks or {}) do avg += (tonumber(a.damage) or 0) * 1.5 n += 1 end
	avg /= math.max(n, 1)
	local rate = 0
	local _, rows0 = M.readiness(CFG.MinSamples, CFG.MaxHurt)
	for _, r in ipairs(rows0) do if bossKinds(def)[r.kind] then rate = math.max(rate, r.rate) end end
	local secs = (def.maxHealth or 9000) / 14
	local expected = secs / 3 * rate * avg
	local reserve = maxHp * (1 + count("HealingCrystal")) + math.min(count("HealingPotion"), 8) * 45
	gate("HP reserve is at least 1.8 times the damage to expect, or 2+ stronger players with us", crowd >= 2 or reserve >= 1.8 * expected, ("%d HP for about %d damage in %d min"):format(reserve, expected, secs / 60))
	gate("the boss falls inside the time limit, or 2+ stronger players with us", crowd >= 2 or secs < CFG.TimeoutS * 0.85, ("about %d of %d s"):format(secs, CFG.TimeoutS))
	local dur, durMax = tonumber(lp:GetAttribute("WeaponDurability")), tonumber(lp:GetAttribute("WeaponMaxDurability"))
	if dur and durMax then gate("sword at least 60% whole", dur >= 0.6 * durMax, ("%d of %d"):format(dur, durMax)) end
	local worn = 0
	for _, slot in ipairs({ "Head", "Body", "Legs" }) do if InventoryState.equipment and InventoryState.equipment[slot] then worn += 1 end end
	gate("armor worn on head, body and legs", worn == 3, worn .. " of 3")
	gate("weapon better than the Broken Sword (power 1.15 or more)", M.weaponPower() >= 1.15, ("power %.2f"):format(M.weaponPower()))
	gate("all lives (3), or 2 with 2+ stronger players", lives >= 3 or lives >= 2 and crowd >= 2, "lives " .. lives)

	-- defence: every kind of attack this boss uses must have been defended enough times with few hits taken
	local _, rows = M.readiness(CFG.MinSamples, CFG.MaxHurt)
	local byKind = {}
	for _, r in ipairs(rows) do byKind[r.kind] = r end
	for kind in pairs(bossKinds(def)) do
		local r = byKind[kind]
		local have = r and ("%d defended, %d%% hurt"):format(r.n, math.floor(r.rate * 100 + 0.5)) or "never seen"
		gate(("defence of '%s' attacks: %d+ samples, %d%% hurt or less"):format(kind, CFG.MinSamples, CFG.MaxHurt * 100) .. ", or 2+ stronger players with us", crowd >= 2 or r ~= nil and r.pass, have)
	end
	-- first real attempt, level 12 alone: 200 of 9000 HP dealt, dead in 40 s; the damage estimate above was about 8 times too low
	gate("a person allowed it (lost a life in 40 s at level 12, alone)", getgenv().LSG_AllowBoss == true, getgenv().LSG_AllowBoss and "allowed" or "not allowed")
	local all = true
	for _, g in ipairs(gates) do all = all and g.ok end
	B.gates = gates
	return all, gates
end

-- ───────────────────────── the attempt ─────────────────────────
local function travelTo(pos, radius, timeout)
	local M, C = eng()
	C.AutoFarm = false
	M.parkUntil = nil
	M.travelGoal = { name = "boss door", pos = pos, radius = radius, deadline = os.clock() + timeout }
	local t0 = os.clock()
	while running and CFG.Enabled and M.travelGoal and os.clock() - t0 < timeout + 5 do task.wait(0.5) end
	local r = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
	return r ~= nil and Vector3.new(r.Position.X - pos.X, 0, r.Position.Z - pos.Z).Magnitude <= radius + 4
end

local saved
local function restoreEngine()
	local M, C = eng()
	if M then M.bossMode = nil end
	if C and saved then for k, v in pairs(saved) do C[k] = v end end
	if C then C.AutoFarm = false end
	saved = nil
end

-- in ANY of the boss rooms: they lie side by side (seen at (6000,0,0) and (6008,?,1802)); the BossFight attribute alone missed the
-- second one and we left a room we had just entered (2026-12-21 21:20)
local function insideRoom()
	local r = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
	return lp:GetAttribute("BossFight") ~= nil or lp:GetAttribute("BossRoom") ~= nil or r ~= nil and r.Position.X > 5000 and r.Position.X < 7500
end
B.insideRoom = insideRoom

function B.attempt()
	local M, C, A = eng()
	if not (M and C and A) then T("farm engine is not loaded") return end
	B.attempts += 1
	local ok, gates = B.checkGates()
	if not ok and not CFG.IgnoreGates then
		local red = {}
		for _, g in ipairs(gates) do if not g.ok then red[#red + 1] = g.name end end
		T("LOCKED - " .. #red .. " gate(s) red: " .. (red[1] or ""))
		B.result = "locked"
		return
	end
	local floor = floorNow()
	local def = MobData[FloorData.get(floor).boss]
	local doorName = floor == 1 and "Boss door (floor 1)" or nil
	local door
	for _, p in ipairs(M.places) do if p.name == doorName then door = p.pos() end end
	if not door then T("the boss door of floor " .. floor .. " is not mapped yet") B.result = "no door" return end

	T("walking to the boss door")
	if not travelTo(door, 5, 240) then T("could not reach the boss door") B.result = "no route" return end

	-- ask the door: E opens the room list; the server answers with BossEvent("Choose", list, position)
	local list
	local conn = BossEvent.OnClientEvent:Connect(function(kind, data)
		if kind == "Choose" and type(data) == "table" then list = data end
	end)
	for _ = 1, 3 do
		-- the door's own prompt (range 12); the E key alone goes to whatever is nearest
		local prompt
		for _, d in ipairs(workspace:GetDescendants()) do
			if d:IsA("ProximityPrompt") and d.Name == "EnterPrompt" and d.ObjectText == "Boss Room" and d.Enabled then prompt = d break end
		end
		if prompt then pcall(fireproximityprompt, prompt) else A.tap(Enum.KeyCode.E, 0.1) end
		local t0 = os.clock()
		repeat task.wait(0.25) until list or insideRoom() or os.clock() - t0 > 6
		if list or insideRoom() then break end
	end
	conn:Disconnect()
	-- floor 1: the prompt takes us straight in, no list (2026-12-21)
	local inside = insideRoom()
	if not list and not inside then T("the door did not answer") B.result = "door silent" return end
	local entry = inside and { title = def.name, open = true } or nil
	for _, v in ipairs(list or {}) do
		local words = (tostring(v.title) .. " " .. tostring(v.subtitle) .. " " .. tostring(v.id)):lower()
		if words:find((def.name or ""):match("^(%a+)"):lower(), 1, true) then entry = v end
	end
	if not entry then T("the room list has no entry for " .. tostring(def.name)) B.result = "no room" return end
	if not entry.open then T("the boss room is closed right now") B.result = "closed" return end

	-- fight with the engine: target only the boss, no retreat from a sealed room
	saved = {}
	for _, k in ipairs({ "FarmBosses", "RestBelow", "AbortHpFraction", "SurvivalHits", "MaxHostilesNear", "PackBudget", "BurstFraction", "AutoQuests", "QuestTalk", "AutoDaily", "AutoShop" }) do saved[k] = C[k] end
	C.FarmBosses, C.AbortHpFraction, C.SurvivalHits, C.MaxHostilesNear, C.PackBudget, C.BurstFraction = true, 0, 1, 9, 9, 9
	C.AutoQuests, C.QuestTalk, C.AutoDaily, C.AutoShop = false, false, false, false
	C.RestBelow = 0 -- nowhere to rest in there
	M.bossMode = { id = FloorData.get(floor).boss, boss = FloorData.get(floor).boss }
	local deaths0 = getgenv().LSA_Stats.deaths or 0

	T("entering " .. tostring(entry.title))
	B.seen, B.goneAt, B.lastHp = false, 0, nil
	if entry.id then BossRequest:FireServer("Enter", entry.id) end
	task.wait(3)
	-- are the others really in the same room?  Alone = leave again while the room still lets us
	local function together()
		local me, n = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart"), 0
		for _, p in ipairs(Players:GetPlayers()) do
			local r = p ~= lp and p.Character and p.Character:FindFirstChild("HumanoidRootPart")
			if me and r and (r.Position - me.Position).Magnitude < 700 then n += 1 end
		end
		return n
	end
	B.with = together()
	T("in the room with " .. B.with .. " others")
	-- Out through the "Leave" prompt behind the start.  The game keeps it switched off (Enabled = false), but it works when we stand beside it:
	-- waiting for Enabled kept one character alone with the boss (2026-12-22 13:55, out with 9 HP).
	local function leaveRoom(secs)
		local t1 = os.clock()
		C.AutoFarm, M.bossMode = false, nil
		while running and insideRoom() and os.clock() - t1 < secs do
			local r = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
			local h = lp.Character and lp.Character:FindFirstChildOfClass("Humanoid")
			if not (r and h) or h.Health <= 0 then break end
			if h.Health < 0.6 * h.MaxHealth then RS.Remotes.InventoryRequest:FireServer("QuickHeal") end
			local prompt, at
			for _, d in ipairs(workspace:GetDescendants()) do
				if d:IsA("ProximityPrompt") and d.ActionText == "Leave" and d.ObjectText == "Boss Room" and d.Parent then
					local p = d.Parent:IsA("Attachment") and d.Parent.WorldPosition or d.Parent.Position
					if (p - r.Position).Magnitude < 700 then prompt, at = d, p break end
				end
			end
			at = at or Vector3.new(6000, 6, r.Position.Z > 1000 and 1834 or 334)
			if prompt and (at - r.Position).Magnitude < prompt.MaxActivationDistance + 2 then
				pcall(fireproximityprompt, prompt)
				task.wait(0.8)
			else
				local t2 = os.clock()
				while running and os.clock() - t2 < 0.5 do A.walk(at) task.wait(0.07) end
			end
		end
		A.halt()
		return not insideRoom()
	end
	B.leaveRoom = leaveRoom
	if B.with < 1 and getgenv().LSG_Solo ~= true then
		T("alone in the room - out again")
		leaveRoom(60)
		B.result = insideRoom() and "died" or "left: nobody else in the room"
		T(B.result)
		restoreEngine()
		return
	end
	task.wait(2)
	C.AutoFarm = true
	local t0 = os.clock()
	-- With others in the room there is no need to die for the last blow: below 60 % we go to the far side, drink, and come back at 85 %.
	-- (2026-12-22 08:17: from 80 % to dead in 5 s, the boss had 581 of 10,000 HP left and four strong players were on him.)
	-- The places are relative to the way in; every one was walked in a real fight.
	local e0 = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
	local baseZ = e0 and e0.Position.Z > 1000 and 1500 or 0
	local FAR = { Vector3.new(5900, 3, -60), Vector3.new(6080, 3, -75), Vector3.new(5940, 3, -125), Vector3.new(6044, 3, 120), Vector3.new(5985, 3, 230) }
	B.away, B.awayN = false, 0
	-- With strong players around, the helpers are theirs: our blows must go to the boss, or he falls and we get nothing (no title, no Col).
	-- one character fought helpers in two won rooms (2026-12-22 12:20 and 13:18).  Alone the helpers come first, as before.
	if B.with >= 2 then M.bossMode.addRange = 0 end
	B.dealt, B.hits = 0, 0
	local hitCon = RS.Remotes.CombatEvent.OnClientEvent:Connect(function(kind, v)
		if kind ~= "Hit" or type(v) ~= "table" or v.attacker ~= lp.Character or v.result ~= "hit" then return end
		local t = v.target
		if typeof(t) == "Instance" and (t:GetAttribute("MobId") == FloorData.get(floor).boss or t.Name:find("Illfang")) then
			B.hits += 1
			B.dealt += tonumber(v.damage) or tonumber(v.amount) or 0
		end
	end)
	task.delay(CFG.TimeoutS + 5, function() hitCon:Disconnect() end)
	local nextDrink = 0
	local function stepBack(boss)
		local r = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
		local h = lp.Character and lp.Character:FindFirstChildOfClass("Humanoid")
		if not (r and h and boss) or h.Health <= 0 then return end
		local frac = h.Health / h.MaxHealth
		if not B.away and frac < 0.60 then B.away = true B.awayN += 1 T(("stepping back at %d%% HP"):format(frac * 100))
		elseif B.away and frac >= 0.85 then B.away = false C.AutoFarm = true return end
		if not B.away then return end
		C.AutoFarm = false
		if os.clock() > nextDrink then
			nextDrink = os.clock() + 9
			local c = frac < 0.5 and M.findItem("HealingCrystal")
			if c then RS.Remotes.InventoryRequest:FireServer("Use", c.uid) else RS.Remotes.InventoryRequest:FireServer("QuickHeal") end
		end
		local bp = MobState.cframeOf(boss).Position
		local goal, gd
		for _, p in ipairs(FAR) do
			local q = p + Vector3.new(0, 0, baseZ)
			local d = (q - bp).Magnitude - 0.35 * (q - r.Position).Magnitude
			if not gd or d > gd then goal, gd = q, d end
		end
		local t1 = os.clock()
		while running and os.clock() - t1 < 0.9 do
			r = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
			if not r then return end
			if (r.Position - goal).Magnitude < 9 then A.halt() break end
			A.walk(goal)
			task.wait(0.07)
		end
	end
	while running and CFG.Enabled and os.clock() - t0 < CFG.TimeoutS do
		task.wait(B.away and 0.1 or 1)
		if (getgenv().LSA_Stats.deaths or 0) > deaths0 then
			B.result = "died"
			T("the character died in the boss room - stopped, not retrying")
			restoreEngine()
			return
		end
		if getgenv().LSG_Solo ~= true and together() < 1 and (B.lastHp or 1e9) > 1200 then
			B.aloneAt = B.aloneAt or os.clock()
			if os.clock() - B.aloneAt > 4 then
				T("the others are gone - leaving the room")
				if leaveRoom(60) then B.result = "left: the others are gone" T(B.result) restoreEngine() return end
			end
		else
			B.aloneAt = nil
		end
		local alive, bossHp = false, nil
		for _, h in ipairs(MobState.handles()) do
			if h:GetAttribute("MobId") == M.bossMode.id and h:GetAttribute("Dead") ~= true then
				alive, bossHp = true, h:GetAttribute("Health")
				B.seen, B.lastHp = true, bossHp
				if B.with >= 2 then pcall(stepBack, h) end
			end
		end
		if not alive and B.away then B.away = false A.halt() end
		local hp = lp.Character and lp.Character:FindFirstChildOfClass("Humanoid")
		B.fight = ("boss %s, my HP %d%%"):format(alive and tostring(math.floor(bossHp or 0)) or "gone", hp and math.floor(hp.Health / hp.MaxHealth * 100) or 0)
		if not alive and not B.seen then -- "gone" only counts once we have really seen him
			if os.clock() - t0 > 90 then
				B.result = "boss never appeared"
				T("entered, but the boss did not appear in 90 s")
				restoreEngine()
				return
			end
		elseif not alive and os.clock() - t0 > 20 and (B.goneAt or 0) == 0 then
			B.goneAt = os.clock()
		elseif alive then
			B.goneAt = 0
		elseif B.goneAt and B.goneAt > 0 and os.clock() - B.goneAt > 5 then
			B.result = "boss gone"
			T("the boss is gone - leaving the room")
			restoreEngine()
			for _ = 1, 3 do -- the way out is a prompt behind the start (floor 1: 6000,6,334)
				local out
				for _, d in ipairs(workspace:GetDescendants()) do
					if d:IsA("ProximityPrompt") and d.ActionText == "Leave" and d.ObjectText == "Boss Room" and d.Enabled and d.Parent then out = d break end
				end
				if out then
					travelTo(out.Parent:IsA("Attachment") and out.Parent.WorldPosition or out.Parent.Position, 9, 45)
					pcall(fireproximityprompt, out)
					task.wait(4)
				end
				if not insideRoom() then break end
				task.wait(3)
			end
			return
		end
	end
	B.result = "timeout or switched off"
	T("attempt ended: " .. B.result)
	restoreEngine()
end

task.spawn(function()
	local busy = false
	while running do
		task.wait(1)
		if CFG.Enabled and not busy then
			busy = true
			local ok, err = pcall(B.attempt)
			if not ok then T("error: " .. tostring(err):sub(1, 90)) restoreEngine() end
			CFG.Enabled = false -- one attempt per switch-on
			busy = false
		end
	end
end)

getgenv().LSB_Stop = function()
	running = false
	CFG.Enabled = false
	pcall(restoreEngine)
	for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
	getgenv().LSB_Stop = nil
end
warn("[LSB] boss module ready (locked behind gates) - getgenv().LSB.checkGates() to read them")
