--!nocheck
--[[
  Link Start Fish — "Auto Farm Fishing"
  Needs the farm engine (LinkStart/Auto.lua) to be loaded first: it supplies walking, dialogue and the shop.
  Everything here follows the game's own fishing flow (FishingClient):
      rod in hand -> Cast(point on water) -> Nibble -> Bite -> Hook -> Hooked(reel data) -> hold the reel bar on the fish -> Land
  Nothing is hooked or patched.  The reel mini-game is played by holding / releasing the game's own "held" input set,
  exactly what a mouse button does.  The cast point is picked with the game's own water geometry, 9-21 studs out.
]]

if getgenv().LSF_Stop then pcall(getgenv().LSF_Stop) end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local CS = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local lp = Players.LocalPlayer
local Remotes = RS:WaitForChild("Remotes")
local Shared = RS:WaitForChild("Shared")
local LifeSkillData = require(Shared:WaitForChild("LifeSkillData"))
local Items = require(Shared:WaitForChild("ItemData")).Items
local FloorData = require(Shared:WaitForChild("FloorData"))
local ShopData = require(Shared:WaitForChild("ShopData"))
local NPCData = require(Shared:WaitForChild("NPCData"))
local InventoryState = require(lp.PlayerScripts:WaitForChild("InventoryState"))
local LifeSkillRequest = Remotes:WaitForChild("LifeSkillRequest")
local LifeSkillEvent = Remotes:WaitForChild("LifeSkillEvent")
local InventoryRequest = Remotes:WaitForChild("InventoryRequest")
local CombatRequest = Remotes:WaitForChild("CombatRequest")

-- ───────────────────────── settings & stats ─────────────────────────
local DEFAULTS = {
	Enabled = false,
	BuyRod = true,       -- buy the Fishing Rod as soon as the Col is there
	EarnCol = true,      -- no rod and no Col: let the farm engine earn it first
	SellFish = true,     -- walk to the smith and sell the catch
	SellAt = 100,        -- ... once this many fish are in the bag (bag holds 500; a trip costs ~30 s of fishing)
	RetreatHp = 0.5,     -- below this HP fraction: stop and walk home
	ReactMin = 0.18,     -- seconds between a bite and the hook (random between the two)
	ReactMax = 0.42,
	SellHearts = true,   -- list hearts on the Bazaar by itself; the switch in the panel turns it off (remembered as "off" in the file)
	UseHearts = false,   -- same: do not spend a heart on a missing life by itself
	HeartKeep = 0,       -- hearts to keep in the bag
	HeartMinPrice = 22000, -- never list below this (30,000 on 2026-12-21 evening, 35,000 at noon)
	MaxSpotDist = 350,   -- only fish at water this close to home: far lakes lie across wolf land
	CastMin = 9,         -- cast distance in studs (the game allows 5-30)
	CastMax = 21,
}
local CFG = getgenv().LSF_CFG or {}
for k, v in pairs(DEFAULTS) do if CFG[k] == nil then CFG[k] = v end end
getgenv().LSF_CFG = CFG
-- On unless somebody switched it off.  It used to be on only while a file existed: one click on any window deleted the file and every
-- character that joined later kept its hearts without a word (2026-12-22, two hearts lay in a bag).
pcall(function() CFG.SellHearts = not (isfile("LinkStart/sell_hearts.txt") and readfile("LinkStart/sell_hearts.txt"):find("off") ~= nil) end)

local S = { state = "off", msg = "", casts = 0, bites = 0, hooked = 0, caught = 0, lost = 0, refused = 0, sold = 0, trips = 0,
	fish = {}, rod = "none", spot = "-", last = "", at = os.clock(), reel = "" }
getgenv().LSF_Stats = S
-- lifetime catch counts per fish, kept in a small file per character (so a night's catch survives a rejoin)
local HttpService = game:GetService("HttpService")
local COUNTS_FILE = "LinkStart/fishcounts_" .. tostring(lp.UserId) .. ".json"
local totals, totalsDirty = {}, false
pcall(function()
	if isfile(COUNTS_FILE) then totals = HttpService:JSONDecode(readfile(COUNTS_FILE)) end
end)
S.totals = totals
local function saveTotals()
	if totalsDirty then
		totalsDirty = false
		pcall(writefile, COUNTS_FILE, HttpService:JSONEncode(totals))
	end
end
local running = true
local conns = {}
local refuseUntil, streak, spotRefusals = 0, 0, 0 -- the server said no: wait longer after every consecutive refusal

local function T(s)
	S.msg = s
	local t = getgenv().LSF_Trace or {}
	t[#t + 1] = os.date("%H:%M:%S ") .. s
	if #t > 30 then table.remove(t, 1) end
	getgenv().LSF_Trace = t
end

local function eng() return getgenv().LSA_M, getgenv().LSA_CFG, getgenv().LSA_API end
local function col() return tonumber(lp:GetAttribute("Col")) or 0 end
local function myRoot()
	local c = lp.Character
	local h = c and c:FindFirstChildOfClass("Humanoid")
	local r = c and c:FindFirstChild("HumanoidRootPart")
	if r and h and h.Health > 0 then return r, h, c end
	return nil
end
local function flat(a, b) return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude end

local ROD_PRICE = 150
do
	local it = Items.FishingRod
	local p = it and (tonumber(it.price) or tonumber(it.buy) or tonumber(it.cost))
	if p and p > 0 then ROD_PRICE = p end
end
-- floors are separate places: the floor is whichever FloorData entry owns this PlaceId
local function floorNow()
	for _, f in ipairs(FloorData.Floors) do
		if f.place == game.PlaceId then return f.floor end
	end
	return 1
end
local FISH = {}
for _, f in ipairs(LifeSkillData.Fish) do FISH[f.item] = true end

-- ───────────────────────── water geometry (the game's own maths) ─────────────────────────
local water, waterId = {}, 0
local function addWater(p)
	if p:IsA("BasePart") then
		waterId += 1
		water[p] = { id = waterId, cframe = p.CFrame, half = p.Size / 2, cylinder = p:IsA("Part") and p.Shape == Enum.PartType.Cylinder, center = p.Position, part = p }
	end
end
for _, p in ipairs(CS:GetTagged("Water")) do addWater(p) end
table.insert(conns, CS:GetInstanceAddedSignal("Water"):Connect(addWater))
table.insert(conns, CS:GetInstanceRemovedSignal("Water"):Connect(function(p) water[p] = nil end))

-- top surface of the water at (x, z) if that spot is inside a water volume and not above y
local function surfaceAt(x, z, y, list, margin)
	margin = margin or 0
	local best
	for _, v in ipairs(list) do
		local lp3 = v.cframe:PointToObjectSpace(Vector3.new(x, y, z))
		local half, inside, top = v.half, false, nil
		if v.cylinder then
			top = v.cframe:PointToWorldSpace(Vector3.new(half.X, lp3.Y, lp3.Z))
			inside = Vector2.new(lp3.Y, lp3.Z).Magnitude <= half.Y - margin
		else
			inside = math.abs(lp3.X) <= half.X - margin and math.abs(lp3.Z) <= half.Z - margin
			top = v.cframe:PointToWorldSpace(Vector3.new(lp3.X, half.Y, lp3.Z))
		end
		if inside and top.Y <= y and (best == nil or top.Y > best.Y) then best = top end
	end
	return best
end

local function waterInRange(pos, range)
	local out = {}
	for _, v in pairs(water) do
		local spread = v.cylinder and v.half.Y or Vector2.new(v.half.X, v.half.Z).Magnitude
		if flat(pos, v.center) <= range + spread + 4 then out[#out + 1] = v end
	end
	return out
end

-- closest point of a water surface to `pos`
local function nearestOnWater(v, pos, margin)
	margin = margin or 0
	local l = v.cframe:PointToObjectSpace(pos)
	if v.cylinder then
		local vec = Vector2.new(l.Y, l.Z)
		if vec.Magnitude > v.half.Y - margin then vec = vec.Unit * math.max(v.half.Y - margin, 0) end
		return v.cframe:PointToWorldSpace(Vector3.new(v.half.X, vec.X, vec.Y))
	end
	return v.cframe:PointToWorldSpace(Vector3.new(math.clamp(l.X, -math.max(v.half.X - margin, 0), math.max(v.half.X - margin, 0)), v.half.Y, math.clamp(l.Z, -math.max(v.half.Z - margin, 0), math.max(v.half.Z - margin, 0))))
end

-- ───────────────────────── reaching the game's own fishing state ─────────────────────────
local STATES = { idle = true, charging = true, casting = true, wait = true, bite = true, hooked = true, landing = true, breaking = true }
local G = {} -- fn (frame loop of FishingClient), si (index of its state string), u97 (reel state), held (input set)
local function scanFishing()
	for _, sig in ipairs({ RunService.RenderStepped, RunService.Heartbeat }) do
		local ok, cs = pcall(getconnections, sig)
		if ok then
			for _, c in ipairs(cs) do
				local f = c.Function
				local okS, src = pcall(debug.info, f, "s")
				if f and okS and type(src) == "string" and src:find("FishingClient", 1, true) then
					local si, step
					for i, v in pairs(getupvalues(f)) do
						if type(v) == "string" and STATES[v] then si = si or i
						elseif type(v) == "function" and debug.info(v, "n") == "stepReel" then step = v end
					end
					if si and step then
						local u97, held
						local tbls = {}
						for i, v in pairs(getupvalues(step)) do if type(v) == "table" then tbls[#tbls + 1] = { i = i, t = v } end end
						table.sort(tbls, function(a, b) return a.i < b.i end)
						for n, e in ipairs(tbls) do
							if rawget(e.t, "creakAt") ~= nil then
								u97 = e.t
								local prev = tbls[n - 1]
								if prev and rawget(prev.t, "Reel") == nil then held = prev.t end
							end
						end
						if u97 and held then
							G.fn, G.si, G.u97, G.held = f, si, u97, held
							return true
						end
					end
				end
			end
		end
	end
	return false
end

local nextScan = 0
local function gameState()
	if G.fn then
		local ok, v = pcall(getupvalue, G.fn, G.si)
		if ok and type(v) == "string" and STATES[v] then return v end
		G.fn = nil
	end
	if os.clock() >= nextScan then
		nextScan = os.clock() + 3
		scanFishing()
		if G.fn then
			local ok, v = pcall(getupvalue, G.fn, G.si)
			if ok then return v end
		end
	end
	return nil
end

-- ───────────────────────── the reel mini-game ─────────────────────────
-- The bar accelerates +accel while held and -accel while released (top speed clamp).  Holding means "go right".
-- If we let go now the bar would coast to rest at p = at + v|v| / (2 accel); hold whenever p is still left of the fish.
-- While the fish is "running" tension rises while we hold: back off above 0.72 until it eases under 0.3.
local backOff = false
local function control()
	local u, h = G.u97, G.held
	if not (u and h) then return end
	local accel = LifeSkillData.Reel.accel
	local tension = tonumber(u.tension) or 0
	if tension >= 0.72 then backOff = true elseif tension <= 0.3 then backOff = false end
	local want
	if backOff then
		want = false
	else
		local at, v = tonumber(u.at) or 0.5, tonumber(u.speed) or 0
		local rest = at + v * math.abs(v) / (2 * accel)
		want = rest < (tonumber(u.fish) or 0.5)
	end
	h.lsf = want or nil
	S.reel = ("bar %.2f fish %.2f width %.2f progress %d%% tension %d%%"):format(u.at or 0, u.fish or 0, u.width or 0, math.floor((u.progress or 0) * 100), math.floor((tension) * 100))
end
table.insert(conns, RunService.RenderStepped:Connect(function()
	if not CFG.Enabled then
		if G.held then G.held.lsf = nil end
		return
	end
	local st = gameState()
	if st == "hooked" then
		local ok = pcall(control)
		if not ok then G.fn = nil end
	elseif G.held and G.held.lsf then
		G.held.lsf = nil
		backOff = false
	end
end))

-- ───────────────────────── server events ─────────────────────────
local function mine(model) return model == lp.Character end
table.insert(conns, LifeSkillEvent.OnClientEvent:Connect(function(kind, a, b, c)
	if kind == "Refused" then
		S.refused += 1
		streak += 1
		refuseUntil = os.clock() + math.min(2 * streak, 12)
		S.last = "refused: " .. tostring(a)
		if streak <= 3 or streak % 10 == 0 then T("server refused: " .. tostring(a)) end
		if tostring(a):lower():find("cast from", 1, true) then spotRefusals += 1 end
		return
	end
	if typeof(a) ~= "Instance" or not mine(a) then return end
	if kind == "Cast" then
		streak, spotRefusals = 0, 0
	elseif kind == "Bite" then
		S.bites += 1
		if CFG.Enabled then
			local wait_ = CFG.ReactMin + math.random() * math.max(CFG.ReactMax - CFG.ReactMin, 0)
			task.delay(wait_, function()
				if running and CFG.Enabled and gameState() == "bite" then
					LifeSkillRequest:FireServer("Hook")
				end
			end)
		end
	elseif kind == "Hooked" then
		S.hooked += 1
		backOff = false
		S.reel = "reeling"
	elseif kind == "Caught" and type(b) == "string" then
		S.caught += 1
		S.fish[b] = (S.fish[b] or 0) + 1
		totals[b] = (totals[b] or 0) + 1
		totalsDirty = true
		S.last = "caught " .. b .. ((type(c) == "table" and c.perfect) and " (perfect)" or "")
		T(S.last)
	elseif kind == "Stop" then
		if b == "escaped" or b == "threw" then S.lost += 1 S.last = "lost: " .. tostring(b) end
	end
end))

-- ───────────────────────── inventory helpers ─────────────────────────
local function findRod()
	for _, r in ipairs(LifeSkillData.Rods) do -- best rod first
		for _, e in ipairs(InventoryState.items) do
			if e.id == r.item and e.uid then return e end
		end
	end
	return nil
end

-- Fish the shop would really take: not held, and not wanted by an open quest (the engine protects those on purpose;
-- counting them made the first version walk to the smith forever and sell nothing).
local function fishCount()
	local M = eng()
	local held = M and M.heldUids and M.heldUids() or {}
	local need = M and M.neededItems and M.neededItems() or {}
	local n = 0
	for _, e in ipairs(InventoryState.items) do
		if FISH[e.id] and e.uid and not held[e.uid] and not need[e.id] and (Items[e.id] and (Items[e.id].sell or 0) > 0) then
			n += e.count or 1
		end
	end
	return n
end
local sellBlockUntil = 0
local heartBlockUntil = 0
local function countItem(id)
	local n = 0
	for _, e in ipairs(InventoryState.items) do
		if e.id == id then n += e.count or 1 end
	end
	return n
end
local HEART_ID = LifeSkillData.FishHeart.item
local lastHeart = countItem(HEART_ID)

local holdTries = 0
local function holdRod(rod)
	local ch = lp.Character
	if ch and ch:GetAttribute("HeldItem") == rod.id then holdTries = 0 return true end
	holdTries += 1
	S.state = "taking the rod in hand"
	if holdTries > 5 then
		T("could not take the rod in hand - check the bag")
		task.wait(5)
		holdTries = 0
		return false
	end
	InventoryRequest:FireServer("Hold", rod.uid)
	task.wait(1.2)
	return ch ~= nil and ch:GetAttribute("HeldItem") == rod.id
end

-- ───────────────────────── travel (uses the engine's walking) ─────────────────────────
local spot, bad, badSpot = nil, {}, {}
local function hurtNow()
	local r, h, c = myRoot()
	if not r then return false end
	if h.Health / h.MaxHealth < CFG.RetreatHp then return true end
	local lh = c:GetAttribute("LastHurtAt")
	return type(lh) == "number" and workspace:GetServerTimeNow() - lh < 2
end

local function walkLeg(pos, radius, timeout, label)
	local M, C = eng()
	if not M then T("farm engine is not loaded") return false end
	C.AutoFarm = false
	M.parkUntil = nil
	M.travelGoal = { name = label, pos = pos, radius = radius, deadline = os.clock() + timeout }
	S.state = "walking: " .. label
	local t0, fights = os.clock(), 0
	local cap = getfpscap and getfpscap() or 0
	if cap > 0 and cap < 60 then pcall(setfpscap, 60) end -- light mode's 20 frames are too coarse to dodge on the road
	while running and CFG.Enabled and M.travelGoal and os.clock() - t0 < timeout + 5 do
		task.wait(0.25)
		if not myRoot() then break end
		if S.strongNear and S.strongNear() then M.travelGoal = nil break end -- stop walking: the main loop changes the server at once
		if label:find("^the water") and spot and flat(myRoot().Position, spot.pos) < 300 and S.dangerAt and S.dangerAt(spot.pos, 85) then M.travelGoal = nil break end
		local lh = lp.Character:GetAttribute("LastHurtAt")
		if S.defend and fights < 3 and type(lh) == "number" and workspace:GetServerTimeNow() - lh < 1.5 then
			fights += 1
			M.travelGoal = nil
			local t1 = os.clock()
			S.defend()
			C.AutoFarm, M.parkUntil = false, nil
			t0 += os.clock() - t1
			S.state = "walking: " .. label
			M.travelGoal = { name = label, pos = pos, radius = radius, deadline = os.clock() + timeout }
		end
	end
	if cap > 0 and cap < 60 then pcall(setfpscap, cap) end
	local r = myRoot()
	return r ~= nil and flat(r.Position, pos) <= radius + 3
end

-- Floor 2, town <-> stream: the straight line crosses the BullbousBow (0,620) and the hornets (-80,820).  These points pass
-- between the zones with 60+ studs to spare on each side.
local VIA2 = { Vector3.new(-124, 3, 355), Vector3.new(-195, 3, 557), Vector3.new(-247, 3, 717), Vector3.new(-314, 3, 845), Vector3.new(-338, 3, 874), Vector3.new(-323, 3, 920), Vector3.new(-292, 3, 952), Vector3.new(-254, 3, 980) } -- every point was walked for real; away from the hornets (-80,820) and the Bow's den (0,620)
-- the points were written down with Y 3, but the ground there is 35-62 studs up: from some places the game found no way to a point inside
-- the hill and one character stood still for 25 minutes (2026-12-22).  Take the height of the ground itself.
local function onGround(v)
	local g = workspace:FindFirstChild("Floor2Parts") and workspace.Floor2Parts:FindFirstChild("Ground")
	if not g then return v end
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Include
	rp.FilterDescendantsInstances = { g }
	local hit = workspace:Raycast(Vector3.new(v.X, 260, v.Z), Vector3.new(0, -400, 0), rp)
	return hit and Vector3.new(v.X, hit.Position.Y + 3, v.Z) or v
end
local function travelTo(pos, radius, timeout, label)
	local r = myRoot()
	if r and floorNow() == 2 and math.abs(pos.Z - r.Position.Z) > 150 then
		local z0, z1 = r.Position.Z, pos.Z
		local a, b, step = 1, #VIA2, 1
		if z0 > z1 then a, b, step = #VIA2, 1, -1 end
		for i = a, b, step do
			local v = VIA2[i]
			if (v.Z - z0) * step > 30 and (z1 - v.Z) * step > 30 then
				local t1 = os.clock()
				if not walkLeg(onGround(v), 14, 60, label .. " (safe way " .. i .. ")") then
					-- refused at once = no way to this one point: go on to the next; anything else (hurt, too slow) ends the trip as before
					if os.clock() - t1 > 4 or not myRoot() or (S.strongNear and S.strongNear()) then return false end
					T("no way to road point " .. i .. " - on to the next")
				end
			end
		end
	end
	return walkLeg(pos, radius, timeout, label)
end

local function goHomeAndHeal()
	local M, C = eng()
	if spot and tostring(S.state):find("walking") then badSpot[spot.key] = true spot = nil T("hurt on the way to the water - that spot is marked unsafe") end
	S.state = "retreat: walking home"
	T("hurt - going home to heal")
	if M then
		local home = M.places and M.places[1] and M.places[1].pos()
		if home then travelTo(home, 12, 60, "home") end
	end
	local t0 = os.clock()
	while running and CFG.Enabled and os.clock() - t0 < 120 do
		local r, h = myRoot()
		if not r then return end
		S.state = ("healing %d%%"):format(math.floor(h.Health / h.MaxHealth * 100))
		if h.Health / h.MaxHealth >= 0.9 then return end
		task.wait(1)
	end
end

-- ───────────────────────── rod: buy it, or earn the Col for it ─────────────────────────
-- Every villager whose shop stocks the rod (floor 1: the Blacksmith "Weapons" and the Merchant "ItemShop"), the one that
-- worked last time first, then the nearest.  A shop that will not open, will not sell the rod, or will not buy fish is
-- remembered as bad for that purpose and the next one is tried (the Merchant did not take fish, the Blacksmith did).
local shopMemory = { buy = nil, sell = nil, bad = { buy = {}, sell = {} } }
local function rodShopNpcs(purpose)
	local list = {}
	local folder = workspace:FindFirstChild("ClientVillagers")
	if not folder then return list end
	local r = myRoot()
	for _, m in ipairs(folder:GetChildren()) do
		local d = NPCData[m.Name]
		local shop = d and d.shop and ShopData[d.shop]
		if shop and type(shop.stock) == "table" and table.find(shop.stock, LifeSkillData.Rod) and not shopMemory.bad[purpose][m.Name] then
			list[#list + 1] = { name = m.Name, dist = r and (m:GetPivot().Position - r.Position).Magnitude or 0 }
		end
	end
	table.sort(list, function(x, y)
		local xg, yg = x.name == shopMemory[purpose], y.name == shopMemory[purpose]
		if xg ~= yg then return xg end
		return x.dist < y.dist
	end)
	return list
end

local SHOPWORDS = { "ware", "shop", "trade", "browse", "buy", "goods", "look at", "see what" }
local function openShop(npc)
	local M, C, A = eng()
	if not (M and A) then return nil end
	local model = A.npc(npc)
	if not model then return nil end
	if not travelTo(model:GetPivot().Position, 6, 150, npc) then return nil end
	M.shopOpen = nil
	pcall(A.converse, npc, SHOPWORDS, function() return M.shopOpen ~= nil end)
	local t0 = os.clock()
	repeat task.wait(0.2) until M.shopOpen or os.clock() - t0 > 3
	return M.shopOpen
end

local function buyRod()
	S.state = "buying the rod"
	local cands = rodShopNpcs("buy")
	if #cands == 0 then
		table.clear(shopMemory.bad.buy)
		T("no shop that sells the rod was found - looking again in a minute")
		task.wait(60)
		return
	end
	for _, cd in ipairs(cands) do
		if not (running and CFG.Enabled) then return end
		local shop = openShop(cd.name)
		if shop then
			for _ = 1, 3 do
				InventoryRequest:FireServer("Buy", shop, LifeSkillData.Rod)
				task.wait(1.6)
				if findRod() then shopMemory.buy = cd.name T("bought the Fishing Rod at " .. cd.name) return end
			end
		end
		shopMemory.bad.buy[cd.name] = true
		T(cd.name .. " did not sell the rod - trying the next shop")
	end
	task.wait(5)
end

local earning = { on = false, saved = nil, retryAt = 0 }
local EARN_FLAGS = { "AutoQuests", "QuestTalk", "AutoDaily", "AutoShop", "AutoWeapon", "AutoParry", "AutoDodge" }
local function stopEarning()
	local M, C = eng()
	if earning.on and C then
		C.AutoFarm = false
		for k, v in pairs(earning.saved or {}) do C[k] = v end
	end
	earning.on, earning.saved = false, nil
end

local function earnCol()
	local M, C = eng()
	if not M then S.state = "need the farm engine to earn Col" task.wait(2) return end
	local lives = tonumber(lp:GetAttribute("Lives")) or 3
	local r, h = myRoot()
	if not earning.on then
		earning.on, earning.saved = true, {}
		for _, k in ipairs(EARN_FLAGS) do earning.saved[k] = C[k] C[k] = true end
		T(("no rod, %d Col: farming for the %d Col it costs"):format(col(), ROD_PRICE))
	end
	S.state = ("earning Col for the rod: %d / %d"):format(col(), ROD_PRICE)
	if not C.AutoFarm and os.clock() >= earning.retryAt and h and h.Health / h.MaxHealth >= 0.9 and lives > (C.MinLives or 2) - 1 then
		C.AutoFarm = true
		earning.retryAt = os.clock() + 20
	end
end

-- ───────────────────────── fishing spot ─────────────────────────
-- A water volume offers several standing places (the nearest shore point, and the four sides).  The server refuses a cast
-- from some places ("You can't cast from there." - tested: a spot behind something was refused while all four sides of the
-- same pond were fine), so every refused place is remembered and skipped, and a cast is only aimed along a clear line.
-- (spot, bad, badSpot are declared above hurtNow so the retreat code can mark a spot unsafe)
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
local STANDOFF = 8

local function standCandidates(v, from)
	local out = {}
	local n = nearestOnWater(v, from, 0)
	local away = Vector3.new(from.X - n.X, 0, from.Z - n.Z)
	away = away.Magnitude > 1 and away.Unit or Vector3.new(0, 0, 1)
	local p = n + away * STANDOFF
	out[#out + 1] = { key = ("%d|near|%d,%d"):format(v.id, math.floor(p.X / 6), math.floor(p.Z / 6)), pos = p }
	local h = v.half
	for k = 0, 3 do
		local lp3
		if v.cylinder then
			local a = k * math.pi / 2
			lp3 = Vector3.new(h.X, math.cos(a) * (h.Y + STANDOFF), math.sin(a) * (h.Y + STANDOFF))
		else
			lp3 = (k == 0 and Vector3.new(h.X + STANDOFF, h.Y, 0)) or (k == 1 and Vector3.new(-h.X - STANDOFF, h.Y, 0))
				or (k == 2 and Vector3.new(0, h.Y, h.Z + STANDOFF)) or Vector3.new(0, h.Y, -h.Z - STANDOFF)
		end
		out[#out + 1] = { key = ("%d|side|%d"):format(v.id, k), pos = v.cframe:PointToWorldSpace(lp3) }
	end
	return out
end

-- Expected Col per catch for a kind of water at the current skill / rod / floor (the game's own weights).  Water kind
-- barely matters once the skill is high, but at low skill some waters hold fewer unlocked fish, so the best water wins.
local function skillNow() return tonumber(lp:GetAttribute("FishingSkill")) or 0 end
local function luckNow()
	local rod = findRod()
	local def = rod and LifeSkillData.rod(rod.id)
	return def and def.luck or 0
end
local function evFor(kind)
	local w, total, ev = LifeSkillData.fishWeights(kind, skillNow(), luckNow(), floorNow(), false), 0, 0
	for _, x in pairs(w) do total += x end
	if total <= 0 then return 0 end
	for f, x in pairs(w) do ev += x / total * ((Items[f.item] and Items[f.item].sell) or 0) end
	return ev
end

-- Floor 2 (Urbus): no water in town; the pond at 300,300 has oxen (Lv 13-15) on its shore, the stream south of town is quiet.
-- A spot counts as safe when no aggressive monster stands within 150 studs and it is 150 studs clear of every spawn zone
-- (a wasp follows for 140 studs and every sting cancels the line).
-- 230 studs first (beyond every wasp's and hornet's 140-160 stud chase: the water south of Taran), 150 only if nothing is left.
local zones
local clearance = 230
local function safeSpot(p)
	local ok, MS = pcall(function() return require(lp.PlayerScripts.MobState) end)
	local ok2, MD = pcall(function() return require(game:GetService("ReplicatedStorage").Shared.MobData) end)
	if not (ok and ok2) then return true end
	if not zones then
		zones = {}
		for _, d in ipairs(workspace:GetDescendants()) do
			local id = d:IsA("BasePart") and d:GetAttribute("Mob")
			if id and MD[id] and MD[id].aggressive then zones[#zones + 1] = { p = d.Position, r = math.max(d.Size.X, d.Size.Z) / 2 } end
		end
	end
	for _, z in ipairs(zones) do if flat(z.p, p) < z.r + clearance then return false end end
	for _, h in ipairs(MS.handles()) do
		local d = MD[h:GetAttribute("MobId")]
		if d and d.aggressive and h:GetAttribute("Dead") ~= true and flat(MS.cframeOf(h).Position, p) < clearance then return false end
	end
	return true
end

local resolveSpot
function resolveSpot(again)
	local r, _, c = myRoot()
	if not r then return nil end
	local cands, any = {}, false
	local evCache, maxEv = {}, 0
	local M0 = eng()
	local home = M0 and M0.places and M0.places[1] and M0.places[1].pos()
	for p, v in pairs(water) do
		if not bad[p] and p.Parent then
			evCache[p.Name] = evCache[p.Name] or evFor(p.Name)
			for _, cd in ipairs(standCandidates(v, r.Position)) do
				any = true
				if not badSpot[cd.key] and (not home or flat(cd.pos, home) <= (floorNow() == 2 and math.max(CFG.MaxSpotDist, 1250) or CFG.MaxSpotDist)) and (floorNow() ~= 2 or safeSpot(cd.pos)) then
					local d = flat(cd.pos, r.Position)
					cands[#cands + 1] = { v = v, cd = cd, d = d, ev = evCache[p.Name] }
					if d <= 500 and evCache[p.Name] > maxEv then maxEv = evCache[p.Name] end
				end
			end
		end
	end
	-- the nearest spot among those within 3% of the best expected pay (and within 500 studs)
	local best, bestD, bestC
	for _, k in ipairs(cands) do
		if k.d <= 500 and k.ev >= maxEv * 0.97 and (not bestD or k.d < bestD) then best, bestD, bestC = k.v, k.d, k.cd end
	end
	if not best then
		for _, k in ipairs(cands) do
			if not bestD or k.d < bestD then best, bestD, bestC = k.v, k.d, k.cd end
		end
	end
	if not best and floorNow() == 2 and clearance > 150 then
		clearance = 150
		local found = resolveSpot(again)
		clearance = 230
		return found
	end
	if not best then
		if any and not again then
			table.clear(badSpot)
			T("every spot was refused once - trying them again")
			return resolveSpot(true)
		end
		return nil
	end
	rayParams.FilterDescendantsInstances = { c, workspace:FindFirstChild("ClientFX") }
	local p = bestC.pos
	local hit = workspace:Raycast(Vector3.new(p.X, p.Y + 40, p.Z), Vector3.new(0, -120, 0), rayParams)
	local y = hit and hit.Position.Y + 3 or p.Y + 3
	local stand = Vector3.new(p.X, y, p.Z)
	spot = { pos = stand, water = best, key = bestC.key, shore = nearestOnWater(best, stand, 4) }
	S.spot = ("%s @ %d,%d"):format(best.part.Name, math.floor(stand.X), math.floor(stand.Z))
	T("fishing spot: " .. S.spot)
	return spot
end

-- ───────────────────────── casting ─────────────────────────
local losParams = RaycastParams.new()
losParams.FilterType = Enum.RaycastFilterType.Exclude
local function clearLine(from, to, c)
	local list = { c, workspace:FindFirstChild("ClientFX") }
	for part in pairs(water) do list[#list + 1] = part end
	losParams.FilterDescendantsInstances = list
	local a = from + Vector3.new(0, 1.5, 0)
	local hit = workspace:Raycast(a, (to + Vector3.new(0, 0.5, 0)) - a, losParams)
	return hit == nil
end

local function pickCast(root, c)
	local list = waterInRange(root.Position, 31)
	if #list == 0 then return nil end
	local aim = spot and spot.shore or nil
	local base = aim and Vector3.new(aim.X - root.Position.X, 0, aim.Z - root.Position.Z) or Vector3.new(0, 0, -1)
	base = base.Magnitude > 0.5 and base.Unit or Vector3.new(0, 0, -1)
	for _ = 1, 20 do
		local ang = (math.random() - 0.5) * math.rad(36)
		local cs, sn = math.cos(ang), math.sin(ang)
		local dir = Vector3.new(base.X * cs - base.Z * sn, 0, base.X * sn + base.Z * cs)
		local d = CFG.CastMin + math.random() * (CFG.CastMax - CFG.CastMin)
		local p = root.Position + dir * d
		local s = surfaceAt(p.X, p.Z, root.Position.Y + 2, list, 3) -- 3 studs in from the water's edge
		if s and root.Position.Y - s.Y < 25 and flat(s, root.Position) >= 6 and flat(s, root.Position) <= 28
			and (not c or clearLine(root.Position, s, c)) then
			return s
		end
	end
	return nil
end

-- The server refuses a cast while a sword is drawn ("Sheathe your sword first.").  The game's own sheathe request:
-- CombatRequest("Sheathe", true)  (GatherClient sends the same before mining).
local function ensureSheathed()
	local ch = lp.Character
	if not ch then return false end
	local armed = type(lp:GetAttribute("WeaponId")) == "string"
	if not armed or ch:GetAttribute("Sheathed") == true then return true end
	CombatRequest:FireServer("Sheathe", true)
	local t0 = os.clock()
	repeat task.wait(0.15) until ch:GetAttribute("Sheathed") == true or os.clock() - t0 > 2
	return ch:GetAttribute("Sheathed") == true
end

local nextCast, stateSince, lastState = 0, os.clock(), nil
local castFails = 0
local function fishStep()
	local r, _, ch = myRoot()
	if not r then return end
	local st = gameState()
	if st ~= lastState then lastState, stateSince = st, os.clock() end
	local age = os.clock() - stateSince
	if not st then S.state = "waiting for the fishing script" return end
	S.state = "fishing: " .. st
	if st == "idle" then
		-- after a change of server at the water the arrival shield stays until the character moves, and every cast is refused
		-- ("You can't do that while shielded", 2 minutes lost on 2026-12-23): jump, step towards the village and back
		if ch:GetAttribute("SpawnShield") then
			local h, p, _, C2 = ch:FindFirstChildOfClass("Humanoid"), r.Position, eng()
			local dir = C2 and C2.HomePos and (C2.HomePos - p) * Vector3.new(1, 0, 1) or -r.CFrame.LookVector
			S.state = "stepping out of the arrival shield"
			T(S.state)
			h.Jump = true
			h:MoveTo(p + (dir.Magnitude > 1 and dir.Unit or Vector3.zAxis) * 8)
			task.wait(1.5)
			h:MoveTo(p)
			task.wait(1.5)
			if not ch:GetAttribute("SpawnShield") then refuseUntil, spotRefusals = 0, 0 end
			return
		end
		if os.clock() < math.max(nextCast, refuseUntil) then return end
		if not ensureSheathed() then T("could not sheathe the sword") nextCast = os.clock() + 3 return end
		if spotRefusals >= 2 and spot then
			badSpot[spot.key] = true
			T("the server refuses casts from this spot - moving to another")
			spot, spotRefusals = nil, 0
			return
		end
		local s = pickCast(r, ch)
		if not s then
			castFails += 1
			if castFails >= 3 and spot then
				badSpot[spot.key] = true
				spot = nil
				castFails = 0
				T("no clear line to the water here, trying another spot")
			end
			nextCast = os.clock() + 1
			return
		end
		castFails = 0
		r.CFrame = CFrame.lookAt(r.Position, Vector3.new(s.X, r.Position.Y, s.Z)) -- turn on the spot, like the game's own cast
		LifeSkillRequest:FireServer("Cast", s)
		S.casts += 1
		nextCast = os.clock() + 1.8 + math.random() * 1.4
	elseif st == "wait" and age > 40 then
		LifeSkillRequest:FireServer("Stop")
		T("nothing bit for 40 s - reeling in")
	elseif st == "bite" and age > 2.5 then
		LifeSkillRequest:FireServer("Hook") -- the reaction above missed it; try once more
		stateSince = os.clock()
	end
end

-- ───────────────────────── selling the catch ─────────────────────────
local function sellTrip()
	local M, C, A = eng()
	if not (M and A) then T("farm engine is not loaded") task.wait(2) return end
	S.state = "selling fish"
	local saved = { C.BuyIronSword, C.SellMaterials, C.SellSpareWeapons }
	C.BuyIronSword, C.SellMaterials, C.SellSpareWeapons = false, true, false -- only sell: no sword purchase, no spare weapons
	local done = false
	-- every shop buys fish, not only the ones with rods: nearest first (Taran, 120 studs from the stream, sells no rods)
	local cands, me = {}, myRoot()
	for name, d in pairs(NPCData) do
		if type(d) == "table" and d.shop and ShopData[d.shop] and not tostring(name):find("Outlaw") and not shopMemory.bad.sell[name] then
			local p = M.npcPos(name)
			if p and me and flat(p, me.Position) < 1500 then
				cands[#cands + 1] = { name = name, pos = p, dist = (name == shopMemory.sell and 0 or flat(p, me.Position)) }
			end
		end
	end
	table.sort(cands, function(x, y) return x.dist < y.dist end)
	for _, cd in ipairs(cands) do
		if not (running and CFG.Enabled) then break end
		if travelTo(cd.pos, 6, 200, cd.name) then
			local c0 = col()
			pcall(M.runShop, cd.name)
			S.trips += 1
			if col() > c0 then
				S.sold += col() - c0
				shopMemory.sell = cd.name
				T(("sold fish at %s: Col %d -> %d"):format(cd.name, c0, col()))
				done = true
				break
			end
		end
		shopMemory.bad.sell[cd.name] = true
		T(cd.name .. " took nothing - trying the next shop")
	end
	if not done and running then
		table.clear(shopMemory.bad.sell)
		sellBlockUntil = os.clock() + 300 -- no shop took anything: do not walk around again for 5 minutes
		T("no shop took the fish - not trying again for 5 minutes")
	end
	C.BuyIronSword, C.SellMaterials, C.SellSpareWeapons = saved[1], saved[2], saved[3]
	task.wait(1)
end

-- ───────────────────────── hearts ─────────────────────────
-- A Cardinal Heart restores a life, so one is used when a life is missing; the rest are listed on the Bazaar (the price was
-- ~40,000 each; the market took them within hours).  Listing needs the broker NPC: "Talk to the broker in the Bazaar."
local BazaarRequest = Remotes:WaitForChild("BazaarRequest")
local BazaarEvent = Remotes:WaitForChild("BazaarEvent")
local bazaarOpen = false
table.insert(conns, BazaarEvent.OnClientEvent:Connect(function(kind) if kind == "Open" then bazaarOpen = true end end))
S.heartsListed, S.heartsUsed = 0, 0

local function heartStacks()
	local out = {}
	for _, e in ipairs(InventoryState.items) do
		if e.id == HEART_ID and e.uid then out[#out + 1] = e end
	end
	return out
end

local function useHeartIfNeeded()
	local lives = tonumber(lp:GetAttribute("Lives")) or 3
	if lives >= 3 then return false end
	local st = heartStacks()[1]
	if not st then return false end
	InventoryRequest:FireServer("Use", st.uid)
	task.wait(1.5)
	local now = tonumber(lp:GetAttribute("Lives")) or lives
	T(("used a Cardinal Heart: lives %d -> %d"):format(lives, now))
	if now > lives then S.heartsUsed += 1 end
	return now > lives
end

-- By title, not by name: Taran's "Broker" is an information broker.  Villagers far away are not loaded, so the engine's list
-- of their places is used (floor 2: UrbusBroker in town, ~1100 studs from the stream).
local function brokerNpc()
	local M = eng()
	return M and M.nearestNpc(function(d) return d.title == "Bazaar Broker" end)
end

local function listHearts()
	local M, C, A = eng()
	if not (M and A) then return end
	local npc = brokerNpc()
	local at = npc and M.npcPos(npc)
	if not at then T("no Bazaar broker on this floor") heartBlockUntil = os.clock() + 600 return end
	S.state = "listing hearts on the Bazaar"
	if not travelTo(at, 6, 240, npc) then heartBlockUntil = os.clock() + 300 return end
	bazaarOpen = false
	pcall(A.converse, npc, { "bazaar", "market", "trade", "browse", "sell" }, function() return bazaarOpen end)
	local t0 = os.clock()
	repeat task.wait(0.2) until bazaarOpen or os.clock() - t0 > 3
	if not bazaarOpen then T("the broker did not open the Bazaar") heartBlockUntil = os.clock() + 300 return end
	-- price: match the cheapest listing, never below the floor price
	local ok, res = pcall(function() return BazaarRequest:InvokeServer("Offers", HEART_ID) end)
	local cheapest
	for _, o in ipairs(ok and type(res) == "table" and res.offers or {}) do
		if o.s ~= lp.UserId and tonumber(o.p) then cheapest = math.min(cheapest or math.huge, o.p) end
	end
	if not cheapest then T("no heart prices to compare with - not listing") heartBlockUntil = os.clock() + 600 return end
	if cheapest - 1 < CFG.HeartMinPrice then T("hearts are below " .. CFG.HeartMinPrice .. " now - keeping them for an hour") heartBlockUntil = os.clock() + 3600 return end
	local price = cheapest - 1
	local keep = CFG.HeartKeep
	-- all ten places taken: take the oldest fish listing down (the fish come back), a heart is worth far more
	pcall(function()
		local r = BazaarRequest:InvokeServer("Mine")
		local list, old = r.listings or {}, nil
		if #list < 10 then return end
		for _, l in ipairs(list) do if l.i ~= HEART_ID and FISH[l.i] and (not old or l.t < old.t) then old = l end end
		if old then
			local c = BazaarRequest:InvokeServer("Cancel", old.id)
			T("made room for a heart: took down " .. old.n .. " " .. old.i .. " - " .. tostring(c and (c.ok or c.message)))
			task.wait(1)
		end
	end)
	for _, st in ipairs(heartStacks()) do
		local have = countItem(HEART_ID)
		local qty = math.min(st.count or 1, have - keep)
		if qty <= 0 then break end
		local ok2, r2 = pcall(function() return BazaarRequest:InvokeServer("List", st.uid, qty, price) end)
		if ok2 and type(r2) == "table" and r2.ok then
			S.heartsListed += qty
			T(("listed %d Cardinal Heart(s) at %d each"):format(qty, price))
			pcall(function()
				local f, line = "LinkStart/market_log.txt", ("%s %d Heart x%d at %d\n"):format(os.date("%m-%d %H:%M:%S"), lp.UserId, qty, price)
				if isfile(f) then appendfile(f, line) else writefile(f, line) end
			end)
			S.last = ("listed %d heart(s) at %d"):format(qty, price)
		else
			T("listing refused: " .. tostring(ok2 and type(r2) == "table" and r2.message or r2))
			heartBlockUntil = os.clock() + 600
			break
		end
		task.wait(1)
	end
	task.wait(1)
end

-- ───────────────────────── one fish listing on the Bazaar ─────────────────────────
-- CFG.MarketTrial = { id = "RiverTrout", qty = 10, price = 300 }: keep that fish out of the shops until qty are in the bag, walk
-- to the broker once and list exactly qty.  Hearts are never touched here.  The trial ends (nil) after one listing or refusal.
do
	local M = eng()
	if M and M.neededItems then
		M.neededOrig = M.neededOrig or M.neededItems
		M.neededItems = function()
			local need = M.neededOrig()
			local mt = running and CFG.MarketTrial
			if mt and need[mt.id] == nil then need[mt.id] = mt.qty end
			return need
		end
	end
end
local marketBlockUntil = 0
-- The market order survives a rejoin: LinkStart/market_<UserId>.json = { id, qty, min, auto = true, again = true }.
-- auto: just under the cheapest offer of anybody else, never below min (then the shops get the fish again); again: keep going.
local MARKET_FILE = "LinkStart/market_" .. tostring(lp.UserId) .. ".json"
if not CFG.MarketTrial then
	pcall(function() CFG.MarketTrial = HttpService:JSONDecode(readfile(isfile(MARKET_FILE) and MARKET_FILE or "LinkStart/market_default.json")) end)
end
-- a seller has 10 places; ten unsold trout listings left no place for a heart (30,000 Col) on 2026-12-22
local function myListings()
	local ok, r = pcall(function() return BazaarRequest:InvokeServer("Mine") end)
	return ok and type(r) == "table" and type(r.listings) == "table" and r.listings or nil
end
local function marketPrice(mt)
	if not mt.auto then return mt.price end
	local ok, r = pcall(function() return BazaarRequest:InvokeServer("Offers", mt.id) end)
	if not (ok and type(r) == "table" and type(r.offers) == "table") then return nil end
	local low
	for _, o in ipairs(r.offers) do
		if o.s ~= lp.UserId and tonumber(o.p) then low = math.min(low or math.huge, o.p) end
	end
	local p = low and math.max(300, math.floor(low * 0.97)) or mt.start or 3000 -- 300 is the lowest the game allows
	return p >= mt.min and p or nil, low
end
local function marketTrip(mt)
	local M, C, A = eng()
	if not (M and A) or mt.id == HEART_ID or not FISH[mt.id] then CFG.MarketTrial = nil return end
	local mine, same = myListings(), 0
	for _, l in ipairs(mine or {}) do if l.i == mt.id then same += 1 end end
	if mine and (same >= (mt.slots or 3) or #mine >= 8) then
		T(("%d %s listings are still unsold - selling to the shops for an hour"):format(same, mt.id))
		S.marketNote = "waiting for buyers"
		CFG.MarketTrial, marketBlockUntil = nil, os.clock() + 3600
		task.delay(3600, function() if running and not CFG.MarketTrial then CFG.MarketTrial = mt end end)
		return
	end
	if mt.auto and not marketPrice(mt) then -- too cheap now: no walk; what is in the bag goes to the shops
		T(mt.id .. " is too cheap on the Bazaar now - selling to the shops for an hour")
		S.marketNote = "price below " .. mt.min
		CFG.MarketTrial, marketBlockUntil = nil, os.clock() + 3600
		task.delay(3600, function() if running and not CFG.MarketTrial then CFG.MarketTrial = mt end end)
		return
	end
	local npc = brokerNpc()
	local at = npc and M.npcPos(npc)
	if not at then T("no Bazaar broker on this floor") marketBlockUntil = os.clock() + 600 return end
	S.state = "taking fish to the Bazaar"
	T("taking " .. mt.qty .. " " .. mt.id .. " to the Bazaar")
	if not travelTo(at, 6, 300, npc) then T("could not reach the broker") marketBlockUntil = os.clock() + 300 return end
	bazaarOpen = false
	pcall(A.converse, npc, { "bazaar", "market", "trade", "browse", "sell" }, function() return bazaarOpen end)
	local t0 = os.clock()
	repeat task.wait(0.2) until bazaarOpen or os.clock() - t0 > 3
	if not bazaarOpen then T("the broker did not open the Bazaar") marketBlockUntil = os.clock() + 120 return end
	for _, e in ipairs(InventoryState.items) do
		if e.id == mt.id and e.uid and (e.count or 1) >= mt.qty then
			local c0 = col()
			local price = marketPrice(mt)
			if not price then marketBlockUntil = os.clock() + 300 return end
			local n = mt.again and math.min(e.count or 1, 99) or mt.qty
			local ok, r = pcall(function() return BazaarRequest:InvokeServer("List", e.uid, n, price) end)
			task.wait(1)
			if ok and type(r) == "table" and r.ok then
				S.marketNote = ("listed %d %s at %d each, Col %d -> %d"):format(n, mt.id, price, c0, col())
				S.listed = (S.listed or 0) + n
				if mt.again then pcall(function()
					local f = "LinkStart/market_log.txt"
					local line = ("%s %d %s x%d at %d\n"):format(os.date("%m-%d %H:%M:%S"), lp.UserId, mt.id, n, price)
					if isfile(f) then appendfile(f, line) else writefile(f, line) end
				end) end
			else
				S.marketNote = "listing refused: " .. tostring(ok and type(r) == "table" and r.message or r)
			end
			T(S.marketNote)
			if mt.again then
				if not (ok and type(r) == "table" and r.ok) then marketBlockUntil = os.clock() + 900 end -- e.g. ten listings already
			else
				CFG.MarketTrial = nil
			end
			return
		end
	end
	T("no single stack of that size") marketBlockUntil = os.clock() + 300
end

-- ───────────────────────── main loop ─────────────────────────
local active = false
local function cleanup()
	local M, C = eng()
	stopEarning()
	if G.held then G.held.lsf = nil end
	if gameState() == "wait" then LifeSkillRequest:FireServer("Stop") end
	if M and M.travelGoal and M.travelGoal.name ~= "home" then M.travelGoal = nil end
	active = false
	S.state = "off"
end

-- A monster that reached us cancels every cast (the sword comes out to parry), so it is killed first: the farm engine's boss
-- mode with no boss fights only what is next to us, backs off below half health, and ignores everything further away.
local function attacker(range)
	local r = myRoot()
	if not r then return nil end
	local ok, MS = pcall(function() return require(lp.PlayerScripts.MobState) end)
	local ok2, MD = pcall(function() return require(game:GetService("ReplicatedStorage").Shared.MobData) end)
	if not (ok and ok2) then return nil end
	for _, h in ipairs(MS.handles()) do
		local id = h:GetAttribute("MobId")
		if MD[id] and MD[id].aggressive and h:GetAttribute("Dead") ~= true and (MS.cframeOf(h).Position - r.Position).Magnitude < range then return id end
	end
	return nil
end
function S.dangerAt(p, range)
	local ok, id = pcall(function()
		local MS, MD = require(lp.PlayerScripts.MobState), require(game:GetService("ReplicatedStorage").Shared.MobData)
		for _, h in ipairs(MS.handles()) do
			local d = MD[h:GetAttribute("MobId")]
			if d and d.aggressive and h:GetAttribute("Dead") ~= true and flat(MS.cframeOf(h).Position, p) < range then return h:GetAttribute("MobId") end
		end
	end)
	return ok and id or nil
end
local function crowd(range)
	local r, n = myRoot(), 0
	if not r then return 0 end
	pcall(function()
		local MS, MD = require(lp.PlayerScripts.MobState), require(game:GetService("ReplicatedStorage").Shared.MobData)
		for _, h in ipairs(MS.handles()) do
			local d = MD[h:GetAttribute("MobId")]
			if d and d.aggressive and h:GetAttribute("Dead") ~= true and (MS.cframeOf(h).Position - r.Position).Magnitude < range then n += 1 end
		end
	end)
	return n
end
-- Two or more at once, or badly hurt: run.  We sprint more than twice as fast as anything on this floor walks.  The engine's own
-- "travel" gives up below half health, which left us standing among them; this one does not.
-- (2026-12-22: the road points are written down with Y 3, inside the hill.  "Running away" found no way to them and stood still for
-- 75 seconds, twice, parrying two hornets.  Now the height is the ground's own, and whoever does not get anywhere tries another way.)
local function runAway(why, test)
	local M, C, A = eng()
	if not (M and A and A.walk) then return false end
	M.bossMode, M.travelGoal, M.parkUntil, C.AutoFarm = nil, nil, nil, false
	S.state = "running away"
	S.runs = (S.runs or 0) + 1
	T("running away: " .. why)
	local cap = getfpscap and getfpscap() or 0
	if cap > 0 and cap < 60 then pcall(setfpscap, 60) end
	-- one long straight flight up the road to town: they turn back after about 90 studs.  Short hops between near places went in
	-- circles with two beetles behind us (2026-12-21, 255 -> 112 HP).
	local r0 = myRoot()
	local goals = {}
	if floorNow() == 2 then
		for k = #VIA2, 1, -1 do if r0 and VIA2[k].Z < r0.Position.Z - 30 then goals[#goals + 1] = VIA2[k] end end
		goals[#goals + 1] = M.places and M.places[1] and M.places[1].pos() or Vector3.new(0, 5, 20)
	elseif C.HomePos then
		goals[1] = C.HomePos
	end
	local t0, i, calm = os.clock(), 1, nil
	local from, fromAt, blocked, ran = r0 and r0.Position, os.clock(), 0, 0
	local function fresh() -- the walker remembers "no way there" for up to a minute: forget it, this is another place
		if M.noRoute then M.noRoute["api"] = nil end
		M.route, M.onRoad = nil, nil
	end
	fresh()
	while running and CFG.Enabled and goals[i] and os.clock() - t0 < (test or 75) do
		local r = myRoot()
		if not r then break end
		if crowd(95) == 0 and not test then calm = calm or os.clock() if os.clock() - calm > 1.2 then break end else calm = nil end
		local goal = floorNow() == 2 and i < #goals and onGround(goals[i]) or goals[i]
		if flat(r.Position, goal) < 12 then
			i += 1
			fresh()
			if not goals[i] then break end
		else
			if flat(r.Position, from) > 9 then
				ran += flat(r.Position, from)
				from, fromAt = r.Position, os.clock()
			elseif os.clock() - fromAt > 2 then -- not getting anywhere: the next point, and after three of them straight away from the monsters
				blocked += 1
				T(("running: no way to point %d of %d"):format(i, #goals))
				if blocked == 3 or not goals[i + 1] then
					local away = Vector3.zero
					pcall(function()
						local MS, MD = require(lp.PlayerScripts.MobState), require(game:GetService("ReplicatedStorage").Shared.MobData)
						for _, h in ipairs(MS.handles()) do
							local d = MD[h:GetAttribute("MobId")]
							local v = r.Position - MS.cframeOf(h).Position
							v = Vector3.new(v.X, 0, v.Z)
							if d and d.aggressive and h:GetAttribute("Dead") ~= true and v.Magnitude < 60 and v.Magnitude > 0.5 then away += v.Unit / v.Magnitude end
						end
					end)
					if away.Magnitude < 0.001 then away = Vector3.new(0, 0, -1) end
					for k, turn in ipairs({ 0, 45, -45 }) do -- in front of the points that are left
						table.insert(goals, i + k, onGround(r.Position + CFrame.Angles(0, math.rad(turn), 0) * away.Unit * 70))
					end
				end
				if blocked > 7 then break end
				i += 1
				from, fromAt = r.Position, os.clock()
				fresh()
			end
			if goals[i] then A.walk(floorNow() == 2 and i < #goals and onGround(goals[i]) or goals[i]) end
		end
		task.wait(0.07)
	end
	fresh()
	S.lastRun = ("%s: %d studs in %.1f s, %d blocked"):format(why, ran, os.clock() - t0, blocked)
	T("ran " .. S.lastRun)
	if ran < 25 and crowd(45) > 0 and not test then S.corneredUntil = os.clock() + 40 end -- no way out: fighting back beats standing still
	S.runAt = S.runAt or {}
	if spot then -- driven off one place twice: look for another
		S.runAt[spot.key] = (S.runAt[spot.key] or 0) + 1
		if S.runAt[spot.key] >= 2 then badSpot[spot.key] = true end
	end
	pcall(A.halt)
	t0 = os.clock()
	while running and CFG.Enabled and os.clock() - t0 < 60 do -- heal where nobody follows
		local r, h = myRoot()
		if not r or h.Health / h.MaxHealth > 0.9 or crowd(40) > 0 then break end
		S.state = ("healing %d%%"):format(math.floor(h.Health / h.MaxHealth * 100))
		task.wait(0.5)
	end
	if cap > 0 and cap < 60 then pcall(setfpscap, cap) end
	spot = nil -- choose the water again: the old place may still be full of them
	return true
end
local function defend()
	-- hornets hit from 30 studs and more: seen only within 24 studs they made us walk home unarmed, dead in seconds, twice
	-- (2026-12-21, 25,000 Col lost).  A fresh hit widens the search.
	local lh = lp.Character and lp.Character:GetAttribute("LastHurtAt")
	local hit = type(lh) == "number" and workspace:GetServerTimeNow() - lh < 4
	local id = attacker(hit and 45 or 28)
	local M, C = eng()
	local okD, MD = pcall(function() return require(game:GetService("ReplicatedStorage").Shared.MobData) end)
	if id and okD and (MD[id].boss or (MD[id].maxHealth or 0) > 700) then return false end -- e.g. BullbousBow, 2625 HP: took 180 HP in 15 s; walk away instead
	if not (id and M and C) or earning.on or M.bossMode or (tonumber(lp:GetAttribute("Lives")) or 3) <= (C.MinLives or 2) then return false end
	if gameState() ~= "idle" then LifeSkillRequest:FireServer("Stop") end
	do
		local _, h = myRoot()
		local n = crowd(34)
		if (n >= 2 or h and h.Health / h.MaxHealth < 0.4) and os.clock() > (S.corneredUntil or 0) then return runAway(n .. " around us") end
	end
	S.state = "fighting off " .. id
	T("fighting off " .. id)
	local t0, clear = os.clock(), nil
	local cap = getfpscap and getfpscap() or 0
	if cap > 0 and cap < 60 then pcall(setfpscap, 60) end -- light mode runs at 20 fps: too coarse for dodging
	M.bossMode = { id = "defend", boss = "-", addRange = hit and 45 or 34 }
	C.AutoFarm = true
	while running and CFG.Enabled and os.clock() - t0 < 100 do
		task.wait(0.4)
		local _, h2 = myRoot()
		if not h2 then break end
		if os.clock() > (S.corneredUntil or 0) and (h2.Health / h2.MaxHealth < 0.4 or crowd(30) >= 2 and h2.Health / h2.MaxHealth < 0.75) then
			if cap > 0 and cap < 60 then pcall(setfpscap, cap) end
			return runAway(("%d%% HP, %d around us"):format(h2.Health / h2.MaxHealth * 100, crowd(30)))
		end
		if attacker(34) then clear = nil else clear = clear or os.clock() end
		if clear and os.clock() - clear > 1.5 then break end
	end
	C.AutoFarm, M.bossMode, M.parkUntil = false, nil, nil
	if cap > 0 and cap < 60 then pcall(setfpscap, cap) end
	S.fights = (S.fights or 0) + 1
	T(("fight over after %d s"):format(os.clock() - t0))
	return true
end

S.defend = defend
S.runAway = runAway

-- ───────── other players: from level 10 on they can kill us outside the towns (SafeArea / CombatConfig.PvP) ─────────
-- Two deaths on 2026-12-21 looked like one: 250 HP gone in four seconds, no monster near, the bag taken at once.
-- our own characters (LinkStart/names.json, by UserId) are never strangers: 7 of 17 changes of server in one night were a farm fleeing
-- from another farm of ours whose karma was orange (2026-12-24)
local OURS = {}
pcall(function() for id in pairs(game:GetService("HttpService"):JSONDecode(readfile("LinkStart/names.json"))) do OURS[tostring(id)] = true end end)
local function strangers(range, level)
	local r, out = myRoot(), {}
	if not r then return out end
	for _, p in ipairs(game:GetService("Players"):GetPlayers()) do
		local c = p ~= lp and not OURS[tostring(p.UserId)] and p.Character and p.Character:FindFirstChild("HumanoidRootPart")
		if c then
			local d, l, k = (c.Position - r.Position).Magnitude, tonumber(p:GetAttribute("Level")) or 1, p:GetAttribute("Karma")
			if d < range and (l >= level or k == "red" or k == "orange") then out[#out + 1] = ("%s L%d %dst%s"):format(p.Name, l, d, k and k ~= "green" and " " .. tostring(k) or "") end
		end
	end
	return out
end
-- every loss of health is written down with everything near: LinkStart/hits_<UserId>.txt
task.spawn(function()
	local last, lastWrite = nil, 0
	while running do
		task.wait(0.1)
		local r, h = myRoot()
		local hp = r and h.Health or nil
		if hp and last and hp < last - 4 and os.clock() - lastWrite > 0.3 then
			lastWrite = os.clock()
			pcall(function()
				local MS, near = require(lp.PlayerScripts.MobState), {}
				for _, m in ipairs(MS.handles()) do
					local d = (MS.cframeOf(m).Position - r.Position).Magnitude
					if d < 70 and m:GetAttribute("Dead") ~= true then near[#near + 1] = ("%s L%s %dst"):format(m:GetAttribute("MobId"), tostring(m:GetAttribute("Level")), d) end
				end
				local f = "LinkStart/hits_" .. lp.UserId .. ".txt"
				local line = ("%s hp %d->%d at %d,%d [%s] mobs: %s | players: %s\n"):format(os.date("%m-%d %H:%M:%S"), last, hp, r.Position.X, r.Position.Z, tostring(S.state), table.concat(near, ", "), table.concat(strangers(200, 1), ", "))
				if isfile(f) then appendfile(f, line) else writefile(f, line) end
			end)
		end
		last = hp
	end
end)
-- a quiet server: the emptiest of those with 1 to 5 players
local hopAt = 0
local function hop(why)
	if os.clock() < hopAt then return false end
	hopAt = os.clock() + 60
	local r, _, c = myRoot()
	local lh = c and c:GetAttribute("LastHurtAt")
	if type(lh) == "number" and workspace:GetServerTimeNow() - lh < 15 then hopAt = os.clock() + 4 return false end -- leaving a fight costs a life
	-- the game's own server list (menu "Servers"); a plain teleport into floor 2 is refused ("without a valid teleport token")
	local ok, d = pcall(function() return Remotes.ServerListRequest:InvokeServer("List", {}) end)
	local list, far = {}, {}
	for _, x in ipairs(ok and type(d) == "table" and d.servers or {}) do
		if not x.here and not x.full and (x.players or 9) >= 1 and x.players <= 5 then
			local t = tostring(x.region):find("USA", 1, true) and list or far
			t[#t + 1] = x
		end
	end
	if #list == 0 then list = far end
	if #list == 0 then T("no quiet server found") return false end
	-- the emptiest ones first; one of the best three, so that several characters leaving at once do not all land on the same server
	table.sort(list, function(a, b) return a.players < b.players end)
	local x = list[math.random(1, math.min(3, #list))]
	T(("leaving: %s - to %s with %d players"):format(why, tostring(x.name), x.players))
	pcall(function()
		local f = "LinkStart/hits_" .. lp.UserId .. ".txt"
		local line = os.date("%m-%d %H:%M:%S") .. " HOP " .. why .. "\n"
		if isfile(f) then appendfile(f, line) else writefile(f, line) end
	end)
	if gameState() ~= "idle" then LifeSkillRequest:FireServer("Stop") task.wait(0.5) end
	saveTotals()
	S.state = "changing the server"
	pcall(function() game:GetService("RunService"):Set3dRenderingEnabled(true) end)
	task.spawn(pcall, function() Remotes.ServerListRequest:InvokeServer("Join", x.id) end)
	local t0 = os.clock()
	while running and os.clock() - t0 < 30 do -- the change takes a while: whoever is being hit meanwhile runs instead of standing there (2026-12-22, a red level 40)
		task.wait(0.25)
		local _, _, c2 = myRoot()
		local l2 = c2 and c2:GetAttribute("LastHurtAt")
		if type(l2) == "number" and workspace:GetServerTimeNow() - l2 < 2 and CFG.Enabled then
			runAway("hit while changing the server", math.max(3, 30 - (os.clock() - t0)))
			S.state = "changing the server"
		end
	end
	return true
end
S.hop = hop
local strangerSince
-- the same question while walking (2026-12-23: two farms were killed on the road by levels 22 and 24, because only the main loop asked).
-- false while a change of server is not possible anyway (just tried, or hit in the last 15 s), so that a walk is never cut for nothing
S.strongNear = function()
	if os.clock() < hopAt or floorNow() ~= 2 then return false end
	local r, _, c = myRoot()
	if not r or Vector3.new(r.Position.X, 0, r.Position.Z).Magnitude < 200 then return false end
	local lh = c and c:GetAttribute("LastHurtAt")
	if type(lh) == "number" and workspace:GetServerTimeNow() - lh < 15 then return false end
	if #strangers(190, 16) == 0 then strangerSince = nil return false end
	strangerSince = strangerSince or os.clock()
	return os.clock() - strangerSince >= 1.5
end
local function mindPlayers()
	if floorNow() ~= 2 then return false end
	local r = myRoot()
	if r and Vector3.new(r.Position.X, 0, r.Position.Z).Magnitude < 200 then return false end -- inside the town wall
	local close = strangers(190, 16)
	if #close == 0 then strangerSince = nil return false end
	strangerSince = strangerSince or os.clock()
	if os.clock() - strangerSince < 1.5 then return false end
	return hop("a strong player is near: " .. table.concat(close, ", "))
end

-- ───────── not losing the purse: a crystal in time, a stock of them, and the bag fetched at once ─────────
local crystalAt = 0
task.spawn(function()
	while running do
		task.wait(0.15)
		local r, h, c = myRoot()
		if CFG.Enabled and r and h.Health > 0 and h.Health / h.MaxHealth < 0.5 and os.clock() - crystalAt > 4 then
			local lh = c:GetAttribute("LastHurtAt")
			if type(lh) == "number" and workspace:GetServerTimeNow() - lh < 4 and lp:GetAttribute("AntiCrystalSince") == nil then
				for _, e in ipairs(InventoryState.items) do
					if e.id == "HealingCrystal" and e.uid then
						crystalAt = os.clock()
						InventoryRequest:FireServer("Use", e.uid)
						S.crystals = (S.crystals or 0) + 1
						T(("healing crystal at %d%% HP"):format(h.Health / h.MaxHealth * 100))
						break
					end
				end
			end
		end
	end
end)
local crystalShopAt = 0
local function stockCrystals()
	if floorNow() ~= 2 or countItem("HealingCrystal") >= 3 or col() < 5000 or os.clock() < crystalShopAt then return false end
	crystalShopAt = os.clock() + 900
	S.state = "buying healing crystals"
	local M = eng()
	local at = M and M.npcPos("TaranQuartermaster")
	if not at or not travelTo(at, 8, 200, "TaranQuartermaster") then T("no way to the crystal shop") return true end
	local shop = openShop("TaranQuartermaster")
	if not shop then T("the crystal shop did not open") return true end
	for _ = 1, 8 do
		if countItem("HealingCrystal") >= 6 or not (running and CFG.Enabled) then break end
		InventoryRequest:FireServer("Buy", shop, "HealingCrystal")
		task.wait(0.9)
	end
	T("healing crystals in the bag: " .. countItem("HealingCrystal"))
	return true
end
-- a death leaves a bag with about 10 % of the Col and half the things where it happened; it is gone ten minutes later
local bagTries = {}
local function fetchBag()
	local marks = game:GetService("ReplicatedStorage"):FindFirstChild("DeathBagMarks")
	for _, m in ipairs(marks and marks:GetChildren() or {}) do
		if m:IsA("Vector3Value") and m:GetAttribute("OwnerId") == lp.UserId and (bagTries[m] or 0) < 3 then
			local r, h = myRoot()
			if not r then return true end
			if h.Health / h.MaxHealth < 0.8 then S.state = "healing before fetching the bag" task.wait(1) return true end
			bagTries[m] = (bagTries[m] or 0) + 1
			local c0 = col()
			T(("fetching my bag at %d,%d"):format(m.Value.X, m.Value.Z))
			if travelTo(m.Value, 4, 240, "my bag") then
				for _, b in ipairs(workspace.DeathBags:GetDescendants()) do
					if b:IsA("ProximityPrompt") then pcall(fireproximityprompt, b) end
				end
				task.wait(1)
				for _, b in ipairs(game:GetService("CollectionService"):GetTagged("DeathBag")) do
					local id = b:GetAttribute("BagId")
					if id then Remotes.DeathBagRequest:FireServer("TakeAll", id) task.wait(0.8) end
				end
				task.wait(1)
				S.bagNote = ("bag: Col %d -> %d, %s"):format(c0, col(), m.Parent and "still there" or "taken")
				T(S.bagNote)
			else
				T("could not reach the bag, trying again")
			end
			return true
		end
	end
	return false
end

local function tick()
	local hc = countItem(HEART_ID) -- a heart that turns up in the bag while fishing is counted (and announced)
	if hc > lastHeart and CFG.Enabled then
		totals[HEART_ID] = (totals[HEART_ID] or 0) + (hc - lastHeart)
		totalsDirty = true
		S.last = "CARDINAL HEART!"
		T("caught a Cardinal Heart!")
	end
	lastHeart = hc
	if not CFG.Enabled then
		if active then cleanup() end
		S.state = "off"
		return
	end
	active = true
	-- floor 2: rest in Taran, the village beside the stream, not in Urbus 1100 studs away behind the wasp nests
	if floorNow() == 2 then
		local M2, C2 = eng()
		local p = M2 and C2 and not C2.HomePos and M2.npcPos and M2.npcPos("TaranInnkeeper")
		if p then C2.HomePos = p T("home on this floor: Taran") end
	end
	local r = myRoot()
	if not r then S.state = "waiting for the character" task.wait(1) return end
	if S.fleeTest then local t = S.fleeTest S.fleeTest = nil runAway("test", t) return end -- practice run, seconds
	if defend() then return end
	if fetchBag() then return end
	if mindPlayers() then return end
	if hurtNow() and not (earning.on) then
		if gameState() == "wait" then LifeSkillRequest:FireServer("Stop") end
		goHomeAndHeal()
		return
	end

	-- 0. called to the town (deposit trips): the same guarded walk as to the market, then wait there.  A bare walk without fighting
	-- back died 30 studs before the town wall on 2026-12-22.  CFG.GoTown = nil ends it.
	if CFG.GoTown then
		if gameState() == "wait" then LifeSkillRequest:FireServer("Stop") task.wait(0.5) end
		if r.Position.X ^ 2 + r.Position.Z ^ 2 > 60 ^ 2 then
			S.inTown = nil
			travelTo(Vector3.new(0, 4, 20), 12, 300, "the town")
		else
			S.inTown, S.state = true, "waiting in the town"
			task.wait(0.5)
		end
		return
	end
	S.inTown = nil

	-- 1. a rod
	local rod = findRod()
	S.rod = rod and rod.id or "none"
	if not rod then
		local _, C = eng()
		if CFG.BuyRod and col() >= ROD_PRICE then
			stopEarning()
			buyRod()
		elseif CFG.EarnCol then
			earnCol()
		else
			S.state = ("need a Fishing Rod (%d Col)"):format(ROD_PRICE)
			task.wait(2)
		end
		return
	end
	stopEarning()

	-- 2. sell: when enough fish are in the bag, or the bag is nearly full
	local bagFull = (InventoryState.limit or 0) > 0 and (InventoryState.weight or 0) >= 0.9 * InventoryState.limit
	if CFG.SellFish and os.clock() >= sellBlockUntil and (fishCount() >= CFG.SellAt or (bagFull and fishCount() > 0)) and gameState() == "idle" then
		sellTrip()
		return
	end
	if bagFull and (InventoryState.weight or 0) >= 0.98 * InventoryState.limit and (fishCount() == 0 or os.clock() < sellBlockUntil) and gameState() == "idle" then
		T("the bag is full and nothing in it can be sold - fishing stopped so nothing is wasted")
		CFG.Enabled = false
		return
	end

	if gameState() == "idle" and stockCrystals() then return end
	-- 2b. hearts: use one when a life is missing, list the rest
	if gameState() == "idle" and countItem(HEART_ID) > 0 then
		if CFG.UseHearts and useHeartIfNeeded() then return end
		if CFG.SellHearts and os.clock() >= heartBlockUntil and countItem(HEART_ID) > CFG.HeartKeep then
			listHearts()
			local mt = CFG.MarketTrial
			if mt and mt.again and countItem(mt.id) >= 2 and os.clock() >= marketBlockUntil then -- same walk: the fish go up too
				local q = mt.qty
				mt.qty = 2
				pcall(marketTrip, mt)
				mt.qty = q
			end
			return
		end
	end

	-- 2c. the one fish listing, when enough of that fish are in the bag
	local mt = CFG.MarketTrial
	if mt and gameState() == "idle" and os.clock() >= marketBlockUntil and countItem(mt.id) >= mt.qty then
		marketTrip(mt)
		return
	end

	-- 3. rod in hand (only while no line is out)
	local st = gameState()
	if st == "idle" or st == nil then
		if not holdRod(rod) then return end
	end

	-- 4. at the water
	if not spot or not spot.water.part.Parent or badSpot[spot.key] then
		if not resolveSpot() then S.state = "no water found" task.wait(3) return end
	end
	-- monsters far away are not known when the water is chosen: look again when it is near (two L17 beetles moved in beside it)
	if st ~= "bite" and st ~= "hooked" and flat(r.Position, spot.pos) < 330 and os.clock() - (S.lookAt or 0) > 2 then
		S.lookAt = os.clock()
		local near = S.dangerAt(spot.pos, 85)
		if near then
			T(near .. " is beside that water - choosing another")
			if st == "wait" then LifeSkillRequest:FireServer("Stop") end
			badSpot[spot.key] = true
			local key = spot.key
			task.delay(900, function() badSpot[key] = nil end)
			spot = nil
			return
		end
	end
	if flat(r.Position, spot.pos) > 6 and (st == "idle" or st == nil) then
		if not travelTo(spot.pos, 3, 150, "the water") then
			if myRoot() and spot and not S.dangerAt(spot.pos, 85) then badSpot[spot.key] = true spot = nil T("could not reach that spot, picking another") end
		end
		return
	end

	-- 5. fish
	fishStep()
end

task.spawn(function()
	while running do
		task.wait(10)
		saveTotals()
	end
end)

task.spawn(function()
	while running do
		local ok, err = pcall(tick)
		if not ok then
			T("error: " .. tostring(err):sub(1, 90))
			task.wait(1.5)
		end
		task.wait(0.25)
	end
end)

-- ───────────────────────── what can bite right now (the game's own odds) ─────────────────────────
-- LifeSkillData.fishWeights(water, skill, luck%, floor, cave) is the table the server rolls on: weight per fish, so the
-- chance of each is weight / sum.  Skill = the player's FishingSkill attribute; luck = the rod's luck.
local function waterKindNow()
	if spot then return spot.water.part.Name end
	local r = myRoot()
	if not r then return nil end
	local best, bd
	for p, v in pairs(water) do
		local d = (nearestOnWater(v, r.Position, 0) - r.Position).Magnitude
		if not bd or d < bd then best, bd = p, d end
	end
	return best and best.Name or nil
end

local function odds()
	local kind = waterKindNow()
	local rod = findRod()
	local def = rod and LifeSkillData.rod(rod.id) or nil
	local skill = tonumber(lp:GetAttribute("FishingSkill")) or 0
	local luck = def and def.luck or 0
	local floor = floorNow()
	local heart = LifeSkillData.FishHeart
	local hit = Items[heart.item]
	local res = { water = kind, skill = skill, luck = luck, floor = floor, rows = {}, next = {}, avgCol = 0, rod = rod and rod.id or nil,
		heart = { id = heart.item, name = hit and hit.name or heart.item, chance = heart.chance, sell = hit and hit.sell or 0, from = heart.fromFloor, active = floor >= heart.fromFloor },
		findsChance = LifeSkillData.FishFinds.chance, findsEV = 0 }
	local finds = LifeSkillData.fishFinds(floor)
	if finds then
		local tw, ev = 0, 0
		for _, f in ipairs(finds) do tw += f.weight ev += f.weight * ((Items[f.item] and Items[f.item].sell) or 0) end
		res.findsEV = tw > 0 and ev / tw or 0
	end
	if not kind then return res end
	local w, total = LifeSkillData.fishWeights(kind, skill, luck, floor, false), 0
	for _, x in pairs(w) do total += x end
	for f, x in pairs(w) do
		local it = Items[f.item]
		local pct = total > 0 and x / total * 100 or 0
		res.rows[#res.rows + 1] = { id = f.item, name = it and it.name or f.item, pct = pct, sell = it and it.sell or 0, junk = f.junk == true }
		res.avgCol += pct / 100 * (it and it.sell or 0)
	end
	table.sort(res.rows, function(a, b) return a.pct > b.pct end)
	for _, f in ipairs(LifeSkillData.Fish) do -- what a higher skill adds on this water
		if f.proficiency > skill and (f.waters == nil or f.waters[kind]) and not (f.floor ~= nil and f.floor ~= floor) and not f.cave then
			local it = Items[f.item]
			res.next[#res.next + 1] = { id = f.item, name = it and it.name or f.item, need = f.proficiency, sell = it and it.sell or 0 }
		end
	end
	table.sort(res.next, function(a, b) return a.need < b.need end)
	res.bag = { weight = InventoryState.weight or 0, limit = InventoryState.limit or 0 }
	res.sellable = fishCount()
	res.perCatch = res.avgCol + res.findsChance * res.findsEV + (res.heart.active and res.heart.chance * res.heart.sell or 0)
	return res
end

getgenv().LSF = {
	state = gameState,
	odds = odds,
	scan = scanFishing,
	spot = function() return spot end,
	cast = function() return pickCast(myRoot()) end,
	rod = findRod,
	fishCount = fishCount,
	water = function() local n = 0 for _ in pairs(water) do n += 1 end return n end,
	resolve = resolveSpot,
	hold = function() local r = findRod() return r and holdRod(r) end,
}

getgenv().LSF_Stop = function()
	running = false
	CFG.Enabled = false
	cleanup()
	saveTotals()
	for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
	getgenv().LSF_Stop = nil
	warn("[LSF] stopped")
end

warn("[LSF] fishing module ready — getgenv().LSF_CFG.Enabled = true starts it, getgenv().LSF_Stats to read, getgenv().LSF_Stop() to quit")
