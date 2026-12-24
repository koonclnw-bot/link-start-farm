--!nocheck
--[[
  Link Start — Auto Parry / Auto Dodge / Auto Farm (v1)
  Engine: Roblox (Luau) · Executor: needs require and getconnections; on a PC also VirtualInputManager (phones use the touch buttons)
  Game:   "Link Start" — floor places 126607615038559 / 79696697291467 / 95274786237968

  Built from the game's own client code (decompiled):
    * mobs announce attacks with  CombatEvent.OnClientEvent("Telegraph", mob, windup, _, extra, attackKey)
    * parry  = tap Block key (F)  -> client sends CombatRequest:FireServer("Block","parry")
    * dodge  = tap Dodge key (Q)  -> iFrames 0.3s, perfect window 0.15s
    * attack tells are "normal" (parryable), "unblockable" / "deathblow" (dodge only)
  Input goes through the game's own key handlers so the packets are the real ones.

  Kept clear of the game's TamperWatch / NamecallWatch / RenderWatch on purpose:
    no hookmetamethod / __namecall hooks, never touches the game's Player.Idled
    connection (adds its own), no noclip, no teleport — farming walks.

  Scope: reacts to MOB telegraphs only. It does not touch PvP/duel events.
]]

if getgenv().LSA_Stop then pcall(getgenv().LSA_Stop) end

local CFG = {
	AutoParry       = true,
	AutoDodge       = true,    -- unblockable / deathblow tells, and parry-on-cooldown fallback
	ParryBias       = 0.00,    -- seconds. + = press later, - = press earlier (tune from Stats)
	RangePad        = 3,       -- studs added to the attack's reach when deciding "is it for me"
	AntiAFK         = true,

	AutoFarm        = false,
	AutoPick        = true,    -- choose the best mob for your level by (Col + drops + XP) / HP, nearer is better
	PriorityMobs    = { RagoutRabbit = true }, -- always chased first when one is alive (600 Col meat)
	FarmBosses      = false,
	XpWeight        = 0.6,     -- how much XP counts next to Col while levelling
	MaxLevelAbove   = 2,       -- skip mobs above (your level + this)
	PassiveUntil    = 6,       -- below this level only fight mobs that don't aggro on sight (tested at 3: the character loses to level-3 aggressive mobs and died)
	SwingReach      = 4.0,     -- swing whenever the mob's edge is this close (the sword's strike box is 8 long)
	StandOff        = 2.0,     -- studs from the mob's edge; the sword's strike box is 8 long, so stand well inside it
	LockOn          = true,    -- use the game's own lock-on key when a target is close
	CamLock         = true,    -- camera behind us, toward the target (the game chooses its lock-on target by the camera) or the way we walk
	WolfFarm        = true,    -- floor 1: farm wolves (about 95 XP/min measured at Lv4) instead of boars, from level WolfFrom on
	WolfFrom        = 4,       -- below this level boars only
	OnlyMobs        = {},      -- MobId -> true. When non-empty the bot fights ONLY these (picked by name in the UI)
	AutoQuests      = true,    -- let the active quests choose which mobs to fight
	AutoWeapon      = true,    -- keep a weapon equipped and drawn (hotbar key + first swing)
	QuestTalk       = true,    -- also walk to NPCs to accept / hand in quests
	QuestKinds      = { kill = true }, -- objective kinds we are willing to take on (gather / craft / collect need tools or luck)
	MaxOpenQuests   = 3,       -- do not hoard more than this many accepted quests
	HealHpFraction  = 0.40,    -- tap QuickHeal below this (needs a potion in the bag)
	AbortHpFraction = 0.50,    -- RETREAT threshold: below this, get out of the fight and rest
	PackBudget      = 0.45,    -- one round of max hits from the target + every aggressive mob around it must stay under this share of your max HP
	BurstFraction   = 0.28,    -- losing this share of max HP within 3 s triggers an immediate retreat
	RestBelow       = 0.80,    -- out of a fight and below this: stand still and regenerate (calm regen is 3x faster)
	ResumeAt        = 0.95,    -- go back to hunting once healed to this
	SurvivalHits    = 3.5,       -- never fight a mob that could kill you in fewer hits than this (max hit x damage scale)
	MaxHostilesNear = 2,       -- skip targets with more than this many aggressive mobs around them
	GiveUpAfter     = 45,      -- seconds on one target without killing it, then blacklist it for a minute
	MinLives        = 2,       -- refuse to farm at or below this many lives
	HomePos         = nil,     -- retreat spot; default = the town SpawnLocation
	ClickEvery      = 0.32,

	UseSkills       = true,    -- press the hotbar skill each time it is off cooldown (1)
	ABSkills        = true,    -- alternate skills on/off every few kills and keep whichever kills faster
	AutoDaily       = true,    -- take kill-type daily tasks and claim finished ones (4)
	AutoShop        = true,    -- walk to the smith to sell materials and buy an Iron Sword (3)
	SellMaterials   = true,
	SellSpareWeapons = false,  -- sells duplicate weapons you are not holding (e.g. extra Haymakers)
	BuyIronSword    = true,
	SellThreshold   = 30,      -- only make a shop trip when the sellable stuff is worth at least this much Col
	CalibrateParry  = true,    -- search for a parry timing that really works, using the game's ParryXP as the signal (5)
	ClusterBonus    = 0.15,    -- prefer mobs that sit near other valid targets (6)

	GuardHold       = true,    -- charges and other blockable attacks with uncertain timing: hold the block, facing the mob
	SwingGuard      = true,    -- stop swinging while a parry/dodge is due ("test" = random half of the attacks, for measuring)
	RepairBelow     = 0.25,
	AutoRepair      = true,    -- below 25% durability: go to the smith (a broken weapon does 30% damage)
	AutoArmor       = true,    -- buy and wear the leather set when the Col is there (keeps ArmorReserve)
	ArmorReserve    = 120,
	QuestMinPct     = 0,       -- skip quests that pay less than this % of the XP your level needs (unless they pay Col); 0 = take every kill quest
	QuestMinCol     = 0,
	RadiusByLevel   = true,    -- the hunt radius grows with level: the set value below Lv10 (600 = where the boars and stags are), 900 after
	HuntRadius      = 600,     -- never pick a mob farther than this from home (0 = no limit): the road to far mobs crosses wolf land
	Sprint          = true,    -- the game's own run (x1.6 walking speed) while walking between places; off when fighting
	Glide           = true,    -- add GlideSpeed of physics velocity while walking (only when not sprinting); no teleporting
	GlideSpeed      = 24,      -- studs/s, hard-capped at 26 (the server's sprint ceiling)
	ParryLead       = 0.17,    -- seconds between our block starting on the server and the strike
	DodgeLeadMs     = 135,     -- same for the dodge (perfect window is 150 ms)
	PingComp        = 1.0,     -- how much of your round-trip ping is subtracted from the timing (live ping compensation)
	LevelMode       = false,   -- auto-level: weigh XP three times heavier when choosing mobs
	ESP             = false,   -- world ESP overlay
	ESPRange        = 160,
	DefendOnly      = false,   -- stand still: no farming, no walking, only parry / dodge (and walk back if a dodge moved you)
	HoldMs          = 550,     -- how long the Block key is held in the "hold" parry style

	Debug           = true,
}
getgenv().LSA_CFG = CFG

local Players  = game:GetService("Players")
local RS       = game:GetService("ReplicatedStorage")
local Stats    = game:GetService("Stats")
local VIM      = select(2, pcall(game.GetService, game, "VirtualInputManager")) -- only used with a keyboard and mouse
local VU       = game:GetService("VirtualUser")
local lp       = Players.LocalPlayer

local Shared   = RS:WaitForChild("Shared")
local Config   = require(Shared:WaitForChild("CombatConfig"))
local MobData  = require(Shared:WaitForChild("MobData"))
local MobState = require(lp:WaitForChild("PlayerScripts"):WaitForChild("MobState"))
local Remotes = RS:WaitForChild("Remotes")
local CombatEvent = Remotes:WaitForChild("CombatEvent")
local CombatRequest = Remotes:WaitForChild("CombatRequest")

local conns, stats = {}, { telegraphs = 0, parries = 0, dodges = 0, skipped = 0, parryStops = 0, kills = 0, deaths = 0, retreats = 0, giveups = 0, state = "idle",
	parryOk = 0, corrections = 0, evk = {}, skills = 0, dailyTaken = 0, dailyClaimed = 0, shopTrips = 0, sold = 0, bought = 0 }
local M = {} -- new modules live here (keeps the top-level local count under Luau's 200 limit)
getgenv().LSA_M = M
local running = true
getgenv().LSA_Stats = stats

local function log(...) if CFG.Debug then warn("[LSA]", ...) end end

-- ───────────────────────── input ─────────────────────────
-- Threads resumed from engine callbacks / task.delay can come back with lowered capabilities, and then
-- VirtualInputManager refuses ("lacking capability RobloxScript"). Re-raise before every input call —
-- including the key-up / mouse-up callbacks, otherwise keys would stay held down.
local function elevate()
	if setthreadidentity then pcall(setthreadidentity, 8) end
end

-- ───────── phones and tablets ─────────
-- There is no keyboard or mouse there, and not every phone executor may fake one.  The game has its own touch buttons (they exist on a PC
-- too, only hidden): we call what they are connected to.  On by itself on a touch device; getgenv().LS_TOUCH = true / false forces it.
M.touch = getgenv().LS_TOUCH
if M.touch == nil and isfile and isfile("LinkStart/touch_" .. game.Players.LocalPlayer.UserId .. ".txt") then M.touch = true end -- one account at a time (freeze test)
if M.touch == nil then
	local UIS = game:GetService("UserInputService")
	M.touch = UIS.TouchEnabled and not UIS.KeyboardEnabled
end
M.touchStat = { ok = 0, miss = 0 }
function M.fireSignal(sig)
	elevate()
	local hit = false
	local ok, cs = pcall(function() return getconnections(sig) end)
	for _, c in ipairs(ok and type(cs) == "table" and cs or {}) do
		local f
		pcall(function() f = c.Function end)
		if type(f) == "function" then
			task.spawn(f, 0, 0)
			hit = true
		elseif pcall(function() c:Fire(0, 0) end) then
			hit = true
		end
	end
	if not hit and firesignal then hit = pcall(firesignal, sig, 0, 0) end
	M.touchStat[hit and "ok" or "miss"] += 1
	return hit
end
local function touchButton(name)
	local hud = lp:FindFirstChild("PlayerGui") and lp.PlayerGui:FindFirstChild("HUD")
	local box = hud and hud:FindFirstChild("TouchButtons")
	return box and box:FindFirstChild(name)
end
local HotbarState
pcall(function() HotbarState = require(lp.PlayerScripts:FindFirstChild("HotbarState", true)) end)
-- true = done through the game's touch side; false = nothing there, the caller uses the keyboard
function M.touchKey(key, down)
	local K = Config.Keys
	if key == K.Dodge or key == K.LockOn or key == K.QuickHeal then
		local b = touchButton(key == K.Dodge and "DodgeButton" or key == K.LockOn and "LockButton" or "HealButton")
		if not b then return false end
		return not down or M.fireSignal(b.Activated)
	elseif key == K.Block then
		local b = touchButton("BlockButton")
		return b ~= nil and M.fireSignal(down and b.MouseButton1Down or b.MouseButton1Up)
	end
	for i, k in pairs(K.Hotbar) do
		if k == key and HotbarState and HotbarState.press then
			return (pcall(down and HotbarState.press or HotbarState.release, i))
		end
	end
	if key == Enum.KeyCode.E or key == K.Interact then -- talk, open the board, chop: the nearest prompt that is on
		if not down then return true end
		local r = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
		local best, bd
		for _, d in ipairs(r and workspace:GetDescendants() or {}) do
			if d:IsA("ProximityPrompt") and d.Enabled and d.Parent then
				local p = d.Parent:IsA("Attachment") and d.Parent.WorldPosition or d.Parent:IsA("PVInstance") and d.Parent:GetPivot().Position
				local dist = p and (p - r.Position).Magnitude
				if dist and dist <= d.MaxActivationDistance + 2 and (not bd or dist < bd) then best, bd = d, dist end
			end
		end
		if best and fireproximityprompt then return (pcall(fireproximityprompt, best)) end
	end
	return false
end
local function sendKey(down, key)
	if M.touch and M.touchKey(key, down) then return end
	elevate()
	VIM:SendKeyEvent(down, key, false, game)
end

local function tap(key, hold)
	if M.touch then
		sendKey(true, key)
		task.delay(hold or 0.04, sendKey, false, key)
		return
	end
	elevate()
	VIM:SendKeyEvent(true, key, false, game)
	task.delay(hold or 0.04, function() elevate() VIM:SendKeyEvent(false, key, false, game) end)
end

-- The attack is a left click anywhere on the game view.  The centre of the screen is also where this script's own panel
-- sits, and a click there flips its switches.  So: use the centre unless the panel (or a real game button) is under it,
-- otherwise the first free spot from the list.
M.clickAt, M.clickRect = 0, nil
-- centre first, then the sides and edges: a small game window (800x599) is mostly covered by the panel, so edge strips matter
local CLICK_SPOTS = { { 0.5, 0.5 }, { 0.12, 0.5 }, { 0.88, 0.5 }, { 0.5, 0.12 }, { 0.12, 0.3 }, { 0.88, 0.3 }, { 0.12, 0.7 },
	{ 0.05, 0.5 }, { 0.95, 0.5 }, { 0.5, 0.05 }, { 0.05, 0.25 }, { 0.95, 0.25 }, { 0.05, 0.75 }, { 0.95, 0.75 }, { 0.03, 0.4 }, { 0.97, 0.4 } }
local function clickPoint()
	local v = workspace.CurrentCamera.ViewportSize
	local now = os.clock()
	if now - M.clickAt > 0.5 then -- the panel's rectangle, refreshed twice a second
		M.clickAt, M.clickRect = now, {}
		pcall(function()
			local hui = gethui()
			local gui = hui:FindFirstChild("AsterUI")
			if gui and gui.Enabled then
				local w = M.clickWin
				if not (w and w.Parent) then w = gui:FindFirstChild("Window", true) M.clickWin = w end
				if w and w.Visible then
					local p, s = w.AbsolutePosition, w.AbsoluteSize
					M.clickRect[#M.clickRect + 1] = { p.X - 28, p.Y - 28, p.X + s.X + 28, p.Y + s.Y + 28 }
				end
			end
			local tg = hui:FindFirstChild("LSF_Table") -- the fishing table panel
			local tp = tg and tg.Enabled and tg:FindFirstChild("Panel")
			if tp and tp.Visible then
				local p, s = tp.AbsolutePosition, tp.AbsoluteSize
				M.clickRect[#M.clickRect + 1] = { p.X - 16, p.Y - 16, p.X + s.X + 16, p.Y + s.Y + 16 }
			end
		end)
	end
	for _, c in ipairs(CLICK_SPOTS) do
		local x, y = v.X * c[1], v.Y * c[2]
		local free = true
		for _, r in ipairs(M.clickRect or {}) do
			if x >= r[1] and x <= r[3] and y >= r[2] and y <= r[4] then free = false break end
		end
		if free then
			local ok, objs = pcall(lp.PlayerGui.GetGuiObjectsAtPosition, lp.PlayerGui, x, y)
			if ok then
				for _, o in ipairs(objs) do
					if o.Visible and (o:IsA("GuiButton") or o.Active) then free = false break end
				end
			end
		end
		if free then return x, y end
	end
	M.clickBlocked = (M.clickBlocked or 0) + 1 -- no free spot: the click would land on our own panel
	return nil
end

local function click(clash)
	if not clash and os.clock() < (M.clashUntil or 0) then return end -- during a clash only the timed clicks count: a stray one is a miss
	if M.touch then
		local b = touchButton("AttackButton")
		if b and M.fireSignal(b.MouseButton1Down) then
			task.delay(0.03, function() M.fireSignal(b.MouseButton1Up) end)
			return
		end
	end
	elevate()
	local x, y = clickPoint()
	if not x then return end
	VIM:SendMouseButtonEvent(x, y, 0, true, game, 0)
	task.delay(0.03, function() elevate() VIM:SendMouseButtonEvent(x, y, 0, false, game, 0) end)
end

-- Clash (blades locked): a needle runs round a ring and we must click while it is inside each mark, up to 5 marks, each narrower.
-- The server tells the exact server time of every mark in advance ({pass, half, width}).  Losing = 1 s stagger and then the
-- next blow for full damage (-87 at once from a bear): that was behind every "burst" retreat.
M.clashStat = { n = 0, won = 0, lost = 0, hit = 0, miss = 0 }
function M.onClash(kind, ...)
	local me = lp.Character
	if kind == "ClashStart" then
		local a, b, dur, _, deathblow, ring = ...
		if not me or (a ~= me and b ~= me) then return end
		M.clashStat.n += 1
		M.clashUntil = os.clock() + (tonumber(dur) or 3) + 0.2
		if not (CFG.AutoParry and type(ring) == "table" and type(ring.arcs) == "table") or deathblow == true then
			-- the older kind without a ring: plain fast clicking
			local token = {}
			M.clashToken = token
			task.spawn(function()
				while running and M.clashToken == token and os.clock() < M.clashUntil do click(true) task.wait(0.07) end
			end)
			return
		end
		local token = {}
		M.clashToken = token
		M.log(("clash: %d marks, lap %.2f"):format(#ring.arcs, tonumber(ring.lap) or 0))
		task.spawn(function()
			for i = (a == me and tonumber(ring.from) or 1), #ring.arcs do
				local arc = ring.arcs[i]
				local pass = type(arc) == "table" and tonumber(arc[1])
				if not pass then break end
				-- the key event is read on the next frame: send it about half a frame early
				while running and M.clashToken == token and workspace:GetServerTimeNow() < pass - 0.012 do game:GetService("RunService").Heartbeat:Wait() end
				if not running or M.clashToken ~= token then return end
				click(true)
			end
		end)
	elseif kind == "ClashMark" then
		local _, who, i, good = ...
		if who == me and M.clashToken then
			if good then M.clashStat.hit += 1 else M.clashStat.miss += 1  M.log(("clash mark %s missed"):format(tostring(i))) end
		end
	elseif kind == "ClashEnd" and M.clashToken then
		local a, others, winner = ...
		if a ~= me and not (type(others) == "table" and table.find(others, me)) then return end
		M.clashToken, M.clashUntil = nil, 0
		local won = (winner == "me" or winner == "attacker" or winner == "side") and a == me or (winner == "foe" and a ~= me)
		if won then M.clashStat.won += 1 elseif winner == "foe" then M.clashStat.lost += 1 end
		M.log(("clash over: %s (starter %s)"):format(tostring(winner), a == me and "me" or "mob"))
	end
end

local function rtt() -- seconds
	local ok, ms = pcall(function() return Stats.Network.ServerStatsItem["Data Ping"]:GetValue() end)
	return ok and ms / 1000 or 0.08
end

-- ───────────────────────── mob lookup ─────────────────────────
local function handleOf(ref)
	if typeof(ref) ~= "Instance" then return nil end
	if ref:IsA("CFrameValue") then return ref end
	return MobState.handleOf(ref)
end

local function attackOf(def, key)
	local list = def and def.attacks
	if not list then return nil end
	if list[key] then return list[key] end
	for _, a in pairs(list) do if a.id == key then return a end end
	-- a boss's last phase has its own moves (Illfang: BladeFlurry, LungeThrust, CrescentSweep, HelmSplitter, Skyfall, BladeRush)
	local last = def.boss and def.boss.finalPhase and def.boss.finalPhase.attacks
	for _, a in pairs(last or {}) do if a.id == key then return a end end
	return nil
end

local function myRoot()
	local c = lp.Character
	return c and c:FindFirstChild("HumanoidRootPart"), c and c:FindFirstChildOfClass("Humanoid")
end

-- ───────────────────────── auto parry / dodge ─────────────────────────
local nextParry, nextDodge, lastPress = 0, 0, 0

-- ───────────────────────── defence: parry + dodge, scored by what really happens ─────────────────────────
-- Facts from the game's own client code:
--   * Block input is ignored when the weapon is sheathed, so the weapon must be drawn first.
--   * Pressing the Block key sends ("Block", true); releasing quickly sends ("Block", "tap"); holding keeps a block up.
--   * Block.autoParry = 0.45 s, i.e. a block that STARTS shortly before a strike is treated as a parry, so holding
--     the key across the strike is far more forgiving than a 50 ms tap.
-- The success signal is the character's own LastHurtAt attribute: if it does not move around the strike, we were not hit.
-- Every (method, timing) profile is tried in rotation, scored by its hurt rate, and the best one is used from then on.
local CAL = { biases = { 0 }, methods = { "tap", "hold" }, presses = 0, best = nil, failed = false }
getgenv().LSA_Cal = CAL
M.out = {}
stats.out = M.out
M.PC = require(Shared:WaitForChild("ProgressionConfig"))
M.mobWin, M.mobFail, M.ttk = {}, {}, {} -- ttk: measured seconds to kill, per mob type (moving average)
M.mobWin_ = nil -- per mob type: kills vs give-ups this session; a type we keep failing on is worth less

-- ───────── per-attack learning, kept in files (each character writes its own, all are read at start) ─────────
-- key = "<mobId>/<attackId>"; for each: how many times we defended it and how often we were still hurt, split by the
-- profile used.  Every character on this machine adds to the same knowledge, so a new character starts informed.
local HttpService = game:GetService("HttpService")
local DEF_DIR = "LinkStart/defence"
local DEF_FILE = DEF_DIR .. "/" .. tostring(lp.UserId) .. ".json"
M.own = { atk = {}, kind = {} }     -- what THIS character observed (saved)
M.cal = {}                          -- per attack: seconds added to the press delay by the closed loop (saved)
M.shared = { atk = {}, kind = {} }  -- what the other characters observed (read once at start)
local function bump(t, n, hurt) t.n = (t.n or 0) + n t.hurt = (t.hurt or 0) + hurt end
local function mergeInto(dst, src)
	for key, a in pairs(src.atk or {}) do
		local d = dst.atk[key] or { n = 0, hurt = 0, prof = {} }
		dst.atk[key] = d
		d.kind = d.kind or a.kind
		bump(d, a.n or 0, a.hurt or 0)
		for pk, pr in pairs(a.prof or {}) do
			d.prof[pk] = d.prof[pk] or { n = 0, hurt = 0 }
			bump(d.prof[pk], pr.n or 0, pr.hurt or 0)
		end
	end
	for k, v in pairs(src.kind or {}) do
		dst.kind[k] = dst.kind[k] or { n = 0, hurt = 0 }
		bump(dst.kind[k], v.n or 0, v.hurt or 0)
	end
end
pcall(function()
	if not isfolder(DEF_DIR) then makefolder(DEF_DIR) end
	local others, mineKnown = 0, false
	for _, f in ipairs(listfiles(DEF_DIR)) do
		if f:sub(-5) == ".json" then
			local ok, t = pcall(function() return HttpService:JSONDecode(readfile(f)) end)
			if ok and type(t) == "table" then
				if f:find(tostring(lp.UserId), 1, true) then
					mineKnown = true
					mergeInto(M.own, t)
					if type(t.cal3) == "table" then for k, v in pairs(t.cal3) do M.cal[k] = v end end
				else
					others += 1
					mergeInto(M.shared, t)
				end
			end
		end
	end
	-- a computer where nobody has farmed yet knows nothing: it parried worse and the boss door stayed locked for ever, because the lock asks
	-- for practice (2026-12-22).  What many characters learned comes with the package.
	if isfile("LinkStart/defence_seed.json") then
		local ok, t = pcall(function() return HttpService:JSONDecode(readfile("LinkStart/defence_seed.json")) end)
		if ok and type(t) == "table" then
			if others == 0 then mergeInto(M.shared, t) end
			if not mineKnown and type(t.cal3) == "table" then for k, v in pairs(t.cal3) do M.cal[k] = M.cal[k] or v end end
		end
	end
end)
-- the session-wide record of each profile starts from everything already known (so no new 6-sample warm-up)
for _, src in ipairs({ M.own, M.shared }) do
	for _, a in pairs(src.atk) do
		for pk, pr in pairs(a.prof) do
			M.out[pk] = M.out[pk] or { n = 0, hurt = 0 }
			bump(M.out[pk], pr.n or 0, pr.hurt or 0)
		end
	end
end
M.defDirty = false
function M.saveDefence()
	if not M.defDirty then return end
	M.defDirty = false
	pcall(writefile, DEF_FILE, HttpService:JSONEncode({ atk = M.own.atk, kind = M.own.kind, cal3 = M.cal }))
end
local function atkCounts(key, pk) -- own + other characters
	local n, h = 0, 0
	for _, src in ipairs({ M.own, M.shared }) do
		local a = src.atk[key]
		if a then
			local t = pk and a.prof[pk] or (not pk and a) or nil
			if t then n += t.n or 0 h += t.hurt or 0 end
		end
	end
	return n, h
end
local function kindCounts(kind)
	local n, h = 0, 0
	for _, src in ipairs({ M.own, M.shared }) do
		local k = src.kind[kind]
		if k then n += k.n or 0 h += k.hurt or 0 end
	end
	return n, h
end
M.atkCounts, M.kindCounts = atkCounts, kindCounts
function M.record(atkKey, kind, profKey, hurt)
	local a = M.own.atk[atkKey]
	if not a then a = { n = 0, hurt = 0, prof = {}, kind = kind } M.own.atk[atkKey] = a end
	bump(a, 1, hurt and 1 or 0)
	a.prof[profKey] = a.prof[profKey] or { n = 0, hurt = 0 }
	bump(a.prof[profKey], 1, hurt and 1 or 0)
	local kk = kind or "?"
	M.own.kind[kk] = M.own.kind[kk] or { n = 0, hurt = 0 }
	bump(M.own.kind[kk], 1, hurt and 1 or 0)
	M.defDirty = true
end
task.spawn(function() while running do task.wait(30) M.saveDefence() end end)
-- readiness for the boss gate: every kind of attack that was seen must have enough samples and a low hurt rate
function M.kindStat(kind)
	local n, h = kindCounts(kind)
	return { n = n, hurt = h }
end
function M.readiness(minN, maxRate)
	local rows, ok = {}, true
	for kind in pairs(M.own.kind) do
		local n, h = kindCounts(kind)
		rows[#rows + 1] = { kind = kind, n = n, rate = n > 0 and h / n or 1 }
	end
	for kind, v in pairs(M.shared.kind) do
		if not M.own.kind[kind] then rows[#rows + 1] = { kind = kind, n = v.n or 0, rate = (v.n or 0) > 0 and v.hurt / v.n or 1 } end
	end
	for _, r in ipairs(rows) do
		r.pass = r.n >= (minN or 30) and r.rate <= (maxRate or 0.05)
		ok = ok and r.pass
	end
	return ok and #rows > 0, rows
end

-- first live data (FrenzyBoar/Gore, 0.6 s windup): pressing EARLY (bias -0.06 / -0.08) was hurt 3 of 4-5 times, pressing late
-- (+0.06 / +0.08) 0 of 4-5.  So the early profiles are gone and the later ones are searched more finely.
local PARRY_PROFILES = { -- the closed loop above centres the timing per attack; this only compares a tap with a held block
	{ method = "tap", bias = 0 }, { method = "hold", bias = 0 },
}
for _, p in ipairs(PARRY_PROFILES) do p.key = ("%s%+.2f"):format(p.method, p.bias) end
local DODGE_PROFILES = { { lead = 0.10, bias = 0 }, { lead = 0.135, bias = 0 }, { lead = 0.17, bias = 0 } }
for _, p in ipairs(DODGE_PROFILES) do p.key = ("dodge%.3f"):format(p.lead) end

local function hurtRate(key) -- smoothed share of defended attacks that still hurt (lower is better)
	local o = M.out[key]
	return o and (o.hurt + 1) / (o.n + 2) or 0.5
end

local function choose(list, fixed, atkKey)
	if not CFG.CalibrateParry then return fixed end
	local least, leastN
	for _, p in ipairs(list) do
		local n = (M.out[p.key] and M.out[p.key].n) or 0
		if n < 6 and (not leastN or n < leastN) then least, leastN = p, n end
	end
	if least then return least end -- every profile gets 6 samples first (only when nothing is known yet)
	local best, bestS
	for _, p in ipairs(list) do
		local g = hurtRate(p.key) -- the profile's overall record is the prior ...
		local n, h = 0, 0
		if atkKey then n, h = atkCounts(atkKey, p.key) end
		local sc = (h + 3 * g) / (n + 3) -- ... this attack's own record pulls it where the data says
		if not bestS or sc < bestS then best, bestS = p, sc end
	end
	if math.random() < 0.1 then return list[math.random(#list)] end -- keep exploring a little
	return best
end

function M.pickParry(atkKey) return choose(PARRY_PROFILES, { method = "tap", bias = CFG.ParryBias, key = "fixed" }, atkKey) end
function M.pickDodge(atkKey) return choose(DODGE_PROFILES, { lead = CFG.DodgeLeadMs / 1000, bias = 0, key = "fixed" }, atkKey) end

-- best profile so far, for the UI
function M.refreshBest()
	local best, bestS
	for _, list in ipairs({ PARRY_PROFILES }) do
		for _, p in ipairs(list) do
			local o = M.out[p.key]
			if o and o.n >= 6 then
				local s = hurtRate(p.key)
				if not bestS or s < bestS then best, bestS = p, s end
			end
		end
	end
	CAL.best = best and { key = best.key, rate = 1 - bestS } or nil
end

local function drawn()
	local ch = lp.Character
	return ch ~= nil and ch:GetAttribute("Sheathed") ~= true and typeof(lp:GetAttribute("WeaponId")) == "string"
end

local T -- defined below, used by the defence log
-- one held block, extended when another attack needs it for longer
function M.holdBlock(untilT)
	M.blockUntil = math.max(M.blockUntil or 0, untilT)
	if M.blocking then return end
	M.blocking = true
	lastPress = os.clock()
	nextParry = math.max(nextParry, lastPress + Config.Block.parryCooldown + 0.05) -- cleared again when a parry lands
	sendKey(true, Config.Keys.Block)
	task.spawn(function()
		while running and os.clock() < M.blockUntil do task.wait() end
		sendKey(false, Config.Keys.Block)
		M.blocking = false
	end)
end
function M.press(untilT)
	-- always hold until the strike has passed: a parry if it is ready, otherwise still a block (0 damage); a tap gave nothing then
	if not drawn() then stats.sheathMiss = (stats.sheathMiss or 0) + 1 return false, "sheathed" end
	if not M.blocking then
		stats.parries += 1
		CAL.presses += 1
	end
	M.holdBlock(untilT)
	return true
end

-- Was the character hurt around the strike?  Recorded per profile.
-- ───────── closed loop on the server's own verdict ─────────
-- The server sends CombatEvent("Hit", { attacker, target, result = "hit" | "parried" | "dodged" | ..., ... }) for every attack
-- that reaches us.  For each defended attack we remember when our key went out; the verdict arrives one strike + one trip later,
-- so we know how early or late the press really was and move that attack's timing toward the middle of the game's window
-- (parry window 0.2 s, dodge invulnerability 0.3 s).
M.pending, M.res = {}, {}
function M.recordOutcome(p, result)
	if p.done then return end
	p.done = true
	local hurt = result == "hit"
	M.res[result] = (M.res[result] or 0) + 1
	if p.press then
		M.ab = M.ab or {}
		local k = (p.guard and "guard" or "free") .. " " .. p.action .. " " .. result
		M.ab[k] = (M.ab[k] or 0) + 1
		M.abLog = M.abLog or {}
		M.abLog[#M.abLog + 1] = ("%s,%s,%s,%.2f"):format(p.akey, k:gsub(" ", ","), "", p.sinceClick or -1)
		pcall(function() -- one line per defence: LinkStart/defence_log.txt (kept under 400 kB)
			local f, r, dd = "LinkStart/defence_log.txt", myRoot(), p.dash
			local line = ("%s,%d,%s,%s,%s,w%.2f,early%.2f,click%.2f,skill%.2f,dash%s,taps%d,spd%d,block%s,anchored%s,dist%d,fps%d,ping%d,st[%s]\n"):format(os.date("%H:%M:%S"), lp.UserId, p.akey, p.action, result,
				p.windup or -1, p.press and p.strikeAt - p.press or -9, p.sinceClick or -1, p.press and p.press - (M.lastSkillAt or -99) or -1, dd and (dd.ok and ("%.2f"):format(dd.ok) or "NO") or "-", dd and dd.taps or 0,
				dd and dd.speed or 0, tostring(p.blockSeen), r and tostring(r.Anchored) or "-", p.dist or -1, math.floor(1 / math.max(M.frameDt or 0.016, 0.001)), math.floor(lp:GetNetworkPing() * 2000), (function()
					local a, now = {}, workspace:GetServerTimeNow()
					for k, v in pairs(lp.Character and lp.Character:GetAttributes() or {}) do
						if type(v) == "number" and v > 1e9 then v = ("%.1fs"):format(now - v) end
						if k ~= "GivenHairs" and k ~= "SpawnShownAt" and k ~= "SpawnedAt" and k ~= "KarmaRed" then a[#a + 1] = k .. "=" .. tostring(v):sub(1, 16) end
					end
					return table.concat(a, ";")
				end)())
			M.dlBytes = (M.dlBytes or 0) + #line
			if M.dlBytes < 400000 then if isfile(f) then appendfile(f, line) else writefile(f, line) end end
		end)
	end
	local o = M.out[p.key] or { n = 0, hurt = 0 }
	M.out[p.key] = o
	o.n += 1
	if hurt then o.hurt += 1 end
	M.record(p.akey, p.kind, p.key, hurt)
	M.refreshBest()
end

function M.watch(p, untilStrike) -- no verdict within the window = the attack never reached us
	task.delay(untilStrike + 0.9, function()
		if p.skip then p.done = true else M.recordOutcome(p, "none") end
		for i, q in ipairs(M.pending) do if q == p then table.remove(M.pending, i) break end end
	end)
end

function M.onHit(v)
	local ch = lp.Character
	if not ch or v.target ~= ch then return end
	local h = handleOf(v.attacker)
	if not h then return end
	local now = os.clock()
	local best, bd
	for _, p in ipairs(M.pending) do
		if p.h == h and not p.done then
			local dd = math.abs(now - p.strikeAt)
			if dd < 1.0 and (not bd or dd < bd) then best, bd = p, dd end
		end
	end
	if not best then return end
	local result = tostring(v.result)
	do -- self-check: predicted strike time against the real one
		M.timing = M.timing or {}
		local e, tm = now - best.strikeAt, M.timing[best.akey] or { n = 0, sum = 0, abs = 0 }
		tm.n += 1 tm.sum += e tm.abs = math.max(tm.abs, math.abs(e))
		M.timing[best.akey] = tm
	end
	if result == "parried" then nextParry = 0 end -- the game clears its own parry cooldown when one lands
	M.recordOutcome(best, result)
	if best.press and not best.noCal and (result == "hit" or result == "parried" or result == "dodged") then
		local d = now - best.press -- press -> verdict: the trip there and back is inside it
		local centre = best.action == "dodge" and 0.15 or CFG.ParryLead
		local err = d - (rtt() * CFG.PingComp + centre) -- positive: the press was too early
		local c = M.cal[best.akey] or { delta = 0, n = 0 }
		M.cal[best.akey] = c
		c.n += 1
		c.delta = math.clamp(c.delta + err * (result == "hit" and 0.6 or 0.2), -0.08, 0.08) -- the strike time is modelled now; only fine trim is left
		M.defDirty = true
		M.lastCal = ("%s %s d=%.3f err=%+.3f -> delta %+.3f"):format(best.akey, result, d, err, c.delta)
	end
end

-- a landed parry raises one of these attributes (XP rules cap this for low-level mobs, so it is only a hint)
local function onParryAttr() stats.parryOk += 1 end
table.insert(conns, lp:GetAttributeChangedSignal("ParryXP"):Connect(onParryAttr))
table.insert(conns, lp:GetAttributeChangedSignal("Parry"):Connect(onParryAttr))

local function doDodge(untilAt)
	local now = os.clock()
	if now < nextDodge then stats.skipped += 1 return false end
	-- the game drops the key while a swing or a skill still runs: look whether we really dash (57 studs/s) and press again until we do
	local d = { at = now, speed = 0, taps = 1 }
	M.dash = d
	tap(Config.Keys.Dodge, 0.03)
	task.spawn(function()
		local untilT = untilAt or now + 0.22
		while running and os.clock() < now + 0.32 do
			task.wait()
			local r = myRoot()
			if not r then return end
			local v = r.AssemblyLinearVelocity
			d.speed = math.max(d.speed, Vector3.new(v.X, 0, v.Z).Magnitude)
			if d.speed > 38 and not d.ok then d.ok = os.clock() - now end
			if not d.ok and os.clock() < untilT and os.clock() - d.at > 0.055 then
				d.at, d.taps = os.clock(), d.taps + 1
				task.spawn(tap, Config.Keys.Dodge, 0.02)
			end
		end
		if not d.ok then nextDodge = math.min(nextDodge, os.clock() + 0.05) end -- it never went off: not on cooldown
	end)
	nextDodge = now + Config.Dodge.cooldown + 0.05
	M.lastDodgeAt = now
	stats.dodges += 1
	return true
end

local trace = {}
getgenv().LSA_Trace = trace
M.log = function(s) return T(s) end
T = function(s)
	trace[#trace + 1] = ("%.1f %s"):format(os.clock() % 1000, s)
	if #trace > 40 then table.remove(trace, 1) end
end

-- Telegraph args (verified live): (ref, windupSeconds, tell, extraDelay, attackId | direction)
local function onTelegraph(ref, windup, tellArg, extra, atkKey)
	if not (CFG.AutoParry or CFG.AutoDodge) then return end
	stats.telegraphs += 1
	local h = handleOf(ref)
	if not h then return end -- player / NPC fighter attacks arrive with a Model ref, not for us to parry
	local id = h:GetAttribute("MobId")
	local def = MobData[id]
	local atk = attackOf(def, atkKey)
	if not atk then T(("noatk %s key=%s"):format(tostring(id), tostring(atkKey))) return end
	local akey, akind = tostring(id) .. "/" .. tostring(atk.id), tostring(atk.kind or "melee")

	local root = myRoot()
	if not root then return end
	local mobPos = MobState.cframeOf(h).Position
	local flat = Vector3.new(mobPos.X - root.Position.X, 0, mobPos.Z - root.Position.Z).Magnitude
	local reach = (atk.range or atk.maxRange or 8) + MobState.reachOf(h) + CFG.RangePad
	if atk.kind == nil or atk.kind == "melee" then -- it keeps walking at us through the windup (Wolf: 10 st/s for 0.9 s)
		reach += (tonumber(atk.walk) or 0) * ((typeof(windup) == "number" and windup or atk.telegraph or 0.6) + (typeof(extra) == "number" and math.clamp(extra, 0, 2) or 0)) * 0.8
	end
	if flat > reach then
		if flat < 120 then T(("far %s/%s d=%.0f reach=%.0f"):format(id, tostring(atk.id), flat, reach)) end
		return -- aimed at someone else / out of reach
	end

	local tell = (tellArg == "normal" or tellArg == "unblockable" or tellArg == "deathblow") and tellArg or Config.tellOf(atk)
	local w = (typeof(windup) == "number" and windup) or atk.telegraph or 0.6
	-- A feint never lands (0 hits in 26); the real blow is announced on its own 0.3-0.5 s later.  Parrying the feint left the parry on
	-- cooldown for the real one, so only stop swinging and keep the hands free.
	if atk.feint then
		M.noSwingUntil = math.max(M.noSwingUntil or 0, os.clock() + w + 0.25)
		M.feints = (M.feints or 0) + 1
		T(("feint %s/%s - waiting for the real one"):format(id, tostring(atk.id)))
		return
	end
	-- When does it really land?  Measured (telegraph -> server verdict): melee = windup + the 4th argument (0.60 + 0.21 -> 0.83 s,
	-- the NPCSwing event comes at the same moment); a charge starts moving after the windup and lands when it has covered the gap.
	if atk.kind == "charge" then
		w += math.max(flat - MobState.reachOf(h) - 2, 0) / math.max(tonumber(atk.speed) or 50, 10)
	else
		if typeof(extra) == "number" and extra > 0 and extra < 2 then w += extra end
		if atk.kind == "leap" then w += tonumber(atk.duration) or 0.5 end -- it hits on landing (Wolf Pounce: 0.55 + 0.19 + flight = 1.28 s)
	end
	local action
	if tell == "normal" and (atk.kind == nil or atk.kind == "melee") then
		action = CFG.AutoParry and "parry" or nil
	else
		action = CFG.AutoDodge and "dodge" or nil
	end
	if not action then T(("noaction %s/%s tell=%s"):format(id, tostring(atk.id), tell)) return end

	-- Blockable attacks whose moment of contact varies (charge, throw, ...): a dodge covers 0.3 s, the contact moved between
	-- 0.61 and 1.11 s.  A held block takes no HP damage at all (Block.damageMultiplier 0), so guard the whole span, facing the mob.
	if tell == "normal" and atk.kind ~= nil and atk.kind ~= "melee" and atk.parryable ~= false and not atk.unblockable
		and CFG.AutoParry and CFG.GuardHold then
		local base = (typeof(windup) == "number" and windup) or atk.telegraph or 0.6
		local from = math.max(base - 0.12 - rtt(), 0)
		local ext = typeof(extra) == "number" and math.clamp(extra, 0, 2) or 0
		local travel = atk.kind == "charge" and flat / math.max(tonumber(atk.speed) or 50, 10) or (tonumber(atk.duration) or 0.6)
		local to = base + ext + travel + 0.25
		local pend = { h = h, akey = akey, kind = akind, key = "guard", action = "guardhold", strikeAt = os.clock() + (from + to) / 2, noCal = true, guard = true }
		M.pending[#M.pending + 1] = pend
		M.watch(pend, to)
		M.noSwingUntil = math.max(M.noSwingUntil or 0, os.clock() + to)
		task.delay(from, function()
			if not running then return end
			if M.ensureWeapon and not drawn() then M.ensureWeapon(true, true) end
			local untilT = os.clock() + (to - from)
			M.faceMob, M.faceUntil = h, untilT
			M.holdBlock(untilT)
			pend.press, pend.sinceClick = os.clock(), os.clock() - (M.lastClick or 0)
			T(("guard %s/%s d=%.0f hold %.2f-%.2f"):format(id, tostring(atk.id), flat, from, to))
		end)
		return
	end

	-- the game's own cooldowns decide what is possible when attacks come in a row (parry every ~1.2 s, dodge every Dodge.cooldown):
	-- a follow-up that lands before the parry is ready is dodged instead; if neither is ready the hit is taken
	local pressAt = os.clock() + math.max(w - CFG.ParryLead - rtt() * CFG.PingComp, 0)
	local plain = action == "parry" and nextParry > pressAt
	if plain then
		T(("plain block %s/%s (parry on cooldown)"):format(id, tostring(atk.id)))
	elseif action == "dodge" and nextDodge > pressAt then
		if tell == "normal" and CFG.AutoParry and nextParry <= pressAt then action = "parry"
		else
			-- no dodge left: run out of the landing zone sideways while the mob is in the air / winding up
			T(("cooldowns: %s/%s - running clear"):format(id, tostring(atk.id)))
			local fly = atk.kind == "leap" and (tonumber(atk.duration) or 0.5) or 0.45
			local side = Vector3.new(mobPos.Z - root.Position.Z, 0, root.Position.X - mobPos.X)
			if side.Magnitude > 0.1 and M.evade then
				local dir = side.Unit
				local wall = M.obstacle(root, dir, 9)
				if wall then dir = -dir end
				task.delay(math.max(w - fly - rtt(), 0), function() M.evade(dir, fly + 0.1) end)
			end
			return
		end
	end

	-- the weapon must be drawn or the game ignores block input: draw it now, the windup leaves time for it
	if action == "parry" and not drawn() and M.ensureWeapon then M.ensureWeapon(true, true) end

	-- server strike ≈ receipt + windup - oneWay ; our key lands oneWay later  =>  press at windup - lead - RTT
	local prof = action == "parry" and M.pickParry(akey) or M.pickDodge(akey)
	local lead, delay
	if action == "parry" then
		lead = CFG.ParryLead -- 0-0.2 s before the strike = parry, 0.2-0.45 s = plain block (0 damage), later than the strike = hit
	else
		lead = prof.lead
	end
	delay = math.max(w - lead - rtt() * CFG.PingComp + (prof.bias or 0) + ((M.cal[akey] and M.cal[akey].delta) or 0), 0)
	if plain then delay = math.max(w - 0.35 - rtt() * CFG.PingComp, 0) end
	local pend = { h = h, akey = akey, kind = akind, key = prof.key, action = action, noCal = plain, strikeAt = os.clock() + w, dist = flat, windup = w }
	M.pending[#M.pending + 1] = pend
	M.watch(pend, w)
	-- The game ignores or queues Block while our own swing is in recovery, so no new swing while a defence is due.
	pend.guard = CFG.SwingGuard == true or (CFG.SwingGuard == "test" and math.random() < 0.5)
	if pend.guard then
		local function hold() M.noSwingUntil = math.max(M.noSwingUntil or 0, pend.strikeAt + 0.03) end
		if delay > 0.55 then task.delay(delay - 0.55, hold) else hold() end -- the longest swing takes 0.55 s
	end
	if action == "parry" then
		task.delay(math.max(delay - 0.15, 0), function() M.faceMob, M.faceUntil = h, math.max(M.faceUntil or 0, pend.strikeAt + 0.05) end)
	end
	task.delay(delay, function()
		if not running then return end
		local did
		local scored = true
		if action == "parry" then
			local ok, why = M.press(pend.strikeAt + 0.12)
			local more = ((tonumber(atk.hits) or 1) - 1) * (tonumber(atk.interval) or 0.3)
			if ok then task.delay(math.max(pend.strikeAt - os.clock() - 0.03, 0), function()
				local c, a = lp.Character, {}
				for k, v in pairs(c and c:GetAttributes() or {}) do if tostring(k):find("Block") or tostring(k):find("Parry") or tostring(k):find("Guard") then a[#a + 1] = k .. "=" .. tostring(v):sub(1, 14) end end
				pend.blockSeen = table.concat(a, ";")
			end) end
			if ok and more > 0 then -- several hits in one attack: a tap covers only the first, keep the block up to the last
				local untilT = pend.strikeAt + more + 0.15
				task.delay(0.07, function() M.holdBlock(untilT) end)
				M.faceUntil = math.max(M.faceUntil or 0, untilT)
				M.noSwingUntil = math.max(M.noSwingUntil or 0, untilT)
			end
			if ok then
				did = "parry"
			elseif why == "cd" and CFG.AutoDodge and os.clock() >= nextDodge then
				doDodge() did, scored = "dodge-fallback", false
			else
				did, scored = "parry-" .. tostring(why), false
			end
		else
			did = doDodge(pend.strikeAt + 0.06) and "dodge" or "dodge-cd"
			pend.dash = M.dash
			scored = did == "dodge"
		end
		if scored and prof.key ~= "fixed" then
			pend.press, pend.action = os.clock(), (did == "dodge" and "dodge" or "parry")
			pend.sinceClick = os.clock() - (M.lastClick or 0)
		else
			pend.skip = true
		end
		T(("%s %s/%s d=%.0f windup=%.2f [%s]"):format(did, id, tostring(atk.id), flat, w, tostring(prof.key)))
	end)
	log(("%s %s/%s tell=%s windup=%.2f in %.2fs"):format(action, h:GetAttribute("MobId"), tostring(atk.id), tell, w, delay))
end

M.afterPress = {}
table.insert(conns, CombatEvent.OnClientEvent:Connect(function(kind, ...)
	if type(kind) == "string" then
		stats.evk[kind] = (stats.evk[kind] or 0) + 1
		if os.clock() - lastPress < 0.9 and kind ~= "Telegraph" then M.afterPress[kind] = (M.afterPress[kind] or 0) + 1 end
	end
	if kind == "Telegraph" then
		local ref, windup, tell, extra, key = ...
		task.spawn(onTelegraph, ref, windup, tell, extra, key)
	elseif kind == "Hit" then
		local v = ...
		if type(v) == "table" then task.spawn(M.onHit, v) end
	elseif kind == "ClashStart" or kind == "ClashMark" or kind == "ClashEnd" then
		M.onClash(kind, ...)
	elseif kind == "ParryStop" and os.clock() - lastPress < 1.2 then
		stats.parryStops += 1 -- a mob got parried shortly after our press
	end
end))

-- ───────────────────────── anti-AFK (adds a connection, never cuts the game's) ─────────────────────────
table.insert(conns, lp.Idled:Connect(function()
	if not CFG.AntiAFK then return end
	VU:CaptureController()
	VU:ClickButton2(Vector2.new())
end))

-- ───────────────────────── auto farm ─────────────────────────
local Items = require(Shared:WaitForChild("ItemData")).Items
local evCache = {}
local function valueOf(id, def) -- Col + expected sell value of drops
	if evCache[id] then return evCache[id] end
	local ev = def.col or 0
	for _, d in ipairs(def.drops or {}) do
		local it = Items[d.item]
		if it and it.sell then ev += (d.chance or 0) * it.sell end
	end
	evCache[id] = ev
	return ev
end

local Progression = require(Shared:WaitForChild("ProgressionConfig"))
local DMG_SCALE = Progression.MonsterDamageScale or 1.5

local function maxHit(def)
	local m = 0
	for _, a in pairs(def.attacks or {}) do if (a.damage or 0) > m then m = a.damage end end
	return m
end

local function inFight()
	local ok, r = pcall(Progression.inFight, lp)
	return ok and r == true
end

local function homePos()
	if CFG.HomePos then return CFG.HomePos end
	local sp = workspace:FindFirstChildWhichIsA("SpawnLocation", true)
	if sp then M.homeSeen = sp.Position + Vector3.new(0, 3, 0) end
	-- the spawn is streamed out when we are far away: "no home" once let a retreat run 900 studs past the town
	return M.homeSeen or (M.npcPos and M.npcPos("Blacksmith")) or nil
end

local blacklist, current, currentSince = {}, nil, 0
local lastHit = nil

local function hostilesAround(p, except)
	local n, danger = 0, 0
	for _, o in ipairs(MobState.handles()) do
		if o ~= except and o:GetAttribute("Dead") ~= true then
			local d2 = MobData[o:GetAttribute("MobId")]
			if d2 and d2.aggressive and (MobState.cframeOf(o).Position - p).Magnitude < 30 then
				n += 1
				danger += maxHit(d2) * DMG_SCALE
			end
		end
	end
	return n, danger
end

-- Candidates are scored by value-per-HP, then vetted for survival: one-hit risk, crowding, blacklist.
-- OnlyMobs (picked by name in the UI) wins; otherwise the quest planner's list; nil = no restriction.
-- Wolf farming.  Wolves only spawn while a player is near their field, so with no target we walk there.
-- One death on wolves, and it goes back to boars for 30 minutes: lives are limited.
M.WOLVES, M.wolfField = { Wolf = true }, Vector3.new(540, 10, 50)
M.wolfDeaths, M.wolfOffUntil = tonumber(lp:GetAttribute("Deaths")) or 0, 0
-- ───────── farming stages (floor 1) ─────────
-- Repeatable kill quests pay 75 % every time, so quest mobs beat plain grinding by far.  Each stage = mobs + field.
-- prior = guess in XP/min until the stage was really measured; afterwards the measured rate decides.  Boars only below level 3.
M.STAGES = {
	{ id = "Nepent", minLv = 3, prior = 100, field = Vector3.new(-380, 8, -635), safe = Vector3.new(-384, 6, -430), mobs = { LittleNepent = true, LittleNepentFlowering = true, Mossback = true }, quests = { SecretMedicine = true } },
	{ id = "Wolf", minLv = 4, prior = 120, field = Vector3.new(540, 10, 50), mobs = { Wolf = true } },
	{ id = "Mole", minLv = 3, prior = 60, field = Vector3.new(440, 8, -320), mobs = { BurrowMole = true } },
	-- live = the field is where such a monster really stands right now (the game sends every monster's position, map-wide)
	{ id = "Forest", minLv = 6, prior = 600, live = true, safe = Vector3.new(-172, 8, -900), mobs = { ForestBear = true, BearCub = true, Mossback = true, MotherBear = true, GrizzlyBear = true, RuinKoboldTrooper = true, KoboldHound = true, ForestStag = true, MountainRam = true, DireWolf = true, CragLizard = true, RuinKoboldSentinel = true }, quests = { PeltsForTheCamp = true, VenisonForTheInn = true, WoolForTheWinter = true } },
	{ id = "Kobold", minLv = 5, prior = 180, field = Vector3.new(-560, 8, -60), mobs = { RuinKoboldTrooper = true, KoboldHound = true } },
	{ id = "OldForest", minLv = 10, prior = 150, live = true, safe = Vector3.new(-172, 8, -900), mobs = { ForestBear = true, GrizzlyBear = true, MotherBear = true, Mossback = true, ForestStag = true }, quests = { PeltsForTheCamp = true } },
	{ id = "Ram", minLv = 8, prior = 200, live = true, safe = Vector3.new(-172, 8, -960), mobs = { MountainRam = true, CragLizard = true }, quests = { WoolForTheWinter = true } },
}
M.xpSum = 0
-- kinds of monsters we leave alone for now: one that killed us (an hour), and hard chargers while charges still get through
M.typeOff = {}
function M.tooRisky(id, def, maxHp)
	if (M.typeOff[id] or 0) > os.clock() then return true end
	for _, a in ipairs(def.attacks or {}) do
		-- four such hits must fit in our HP (five kept us off stags and rams, 2600 and 3500 quest XP, though they are fought singly)
		if a.kind == "charge" and (a.damage or 0) * DMG_SCALE * 4 > maxHp then
			local k = M.kindStat and M.kindStat("charge")
			if not k or k.n < 30 or k.hurt / k.n > 0.1 then return true end
		end
	end
	return false
end
-- nearest living monster of a stage that the safety rules would let us fight
-- what one kill of this kind is worth in quest XP right now: the pay of every running quest it moves forward, shared over what is
-- left to do.  At level 6 a Nepent gives 5 XP and a bear 40, but a bear also counts for a 900 XP and a 1500 XP quest.
function M.questWorth(id)
	local c = M.qw or { at = -9 }
	M.qw = c
	if os.clock() - c.at > 3 then
		table.clear(c)
		c.at = os.clock()
	end
	if c[id] then return c[id] end
	local sum, def = 0, MobData[id]
	pcall(function()
		local QS = require(lp.PlayerScripts.QuestState)
		if M.stage and M.stage.id == "Forest" then -- Grizzlies are hard: only until their quest has opened the Mossback one
			local g = QS.quests.TheOldGrowth
			M.stage.mobs.GrizzlyBear = g ~= nil and (g.state == "active" or g.state == "available") and (g.completions or 0) == 0 or nil
		end
		local QD = require(Shared.QuestData)
		for qid, q in pairs(QS.quests) do
			local d = QD[qid]
			if q.state == "active" and d and not d.main then
				local okp, pay = pcall(M.PC.questPay, d, q.completions or 0, lp:GetAttribute("Level") or 1)
				local xp = okp and type(pay) == "table" and tonumber(pay.xp) or 0
				for i, o in ipairs(d.objectives) do
					if o.kind == "kill" and o.mob == id and (q.counts and q.counts[i] or 0) < o.count then
						sum += xp / math.max(1, o.count - (q.counts and q.counts[i] or 0)) -- shared over what is LEFT: 3 of 4 wolves done beats a new hunt
					elseif o.kind == "collect" then
						for _, dr in pairs(def and def.drops or {}) do
							if dr.item == o.item then sum += xp * (dr.chance or 0) / o.count end
						end
					end
				end
			end
		end
	end)
	c[id] = sum
	return sum
end
function M.liveField(st)
	local r, hum = myRoot(), lp.Character and lp.Character:FindFirstChildOfClass("Humanoid")
	if not (r and hum) then return nil end
	local lvl, best, bd = lp:GetAttribute("Level") or 1, nil, nil
	for _, h in ipairs(MobState.handles()) do
		local id = h:GetAttribute("MobId")
		local def = st.mobs[id] and MobData[id]
		if def and h:GetAttribute("Dead") ~= true and (blacklist[h] or 0) < os.clock()
			and (h:GetAttribute("Level") or def.level or 1) <= lvl + CFG.MaxLevelAbove
			and maxHit(def) * DMG_SCALE * CFG.SurvivalHits <= hum.MaxHealth and not M.tooRisky(id, def, hum.MaxHealth) then
			local p = MobState.cframeOf(h).Position
			local d = (p - r.Position).Magnitude
			if not bd or d < bd then best, bd = p, d end
		end
	end
	return best
end
-- running kill quests count for the place where their monsters live (about one kill a minute); a wolf field full of Dire Wolves is
-- no place below level 7: one kill in three minutes and a lost half of the HP, twice (2026-12-21, level 4)
function M.stageBonus(st, lvl)
	local sum = 0
	for id in pairs(st.mobs) do sum = math.max(sum, M.questWorth(id)) end
	if st.id == "Wolf" and lvl < 7 and st.field then
		local n = 0
		for _, h in ipairs(MobState.handles()) do
			if h:GetAttribute("MobId") == "DireWolf" and h:GetAttribute("Dead") ~= true and (MobState.cframeOf(h).Position - st.field).Magnitude < 150 then n += 1 end
		end
		if n >= 2 then return -60 end
	end
	return math.min(sum, 400)
end
function M.stagePick(why)
	local now, lvl, best, bs = os.clock(), lp:GetAttribute("Level") or 1, nil, nil
	local old = M.stage
	if old then
		local mins = (now - old.t0) / 60
		if mins > 2 and not why:find("^nothing") then
			local r = (M.xpSum - old.x0) / mins
			old.rate = old.rate and (old.rate + r) / 2 or r
			T(("stage %s: %.0f XP/min over %.1f min"):format(old.id, r, mins))
		end
	end
	for pass = 1, 2 do -- second pass: everything is paused, take the least bad one rather than nothing
		for _, st in ipairs(M.STAGES) do
			if st.live then st.field = M.liveField(st) end
			if st.field and lvl >= (st.id == "Wolf" and CFG.WolfFrom or st.minLv) and (pass == 2 or (st.off or 0) < now) then
				local v = (st.rate or st.prior) + M.stageBonus(st, lvl)
				if not best or v > bs then best, bs = st, v end
			end
		end
		if best then break end
	end
	M.stage, M.noWolfSince = best, nil
	if best then
		best.t0, best.x0 = now, M.xpSum
		M.stageFor = why:find("^nothing") and 160 or 480 -- a stopgap is left again soon
		M.WOLVES, M.wolfField = best.mobs, best.field
		if best ~= old then T(("stage -> %s (%s)"):format(best.id, why)) end
	end
	return best
end
function M.wolfOn()
	if M.bossMode then return false end -- no pulling, no stages, no fields inside the boss room
	if not CFG.WolfFarm or next(CFG.OnlyMobs) or game.PlaceId ~= 126607615038559 then return false end
	if (lp:GetAttribute("Level") or 1) < 3 or (M.wear()) <= 0 then return false end
	local d = tonumber(lp:GetAttribute("Deaths")) or 0
	if d > M.wolfDeaths then
		M.wolfDeaths = d
		if M.stage then
			M.stage.off = os.clock() + 1800
			stats.alert = "died at " .. M.stage.id .. " - other places for 30 minutes"
			T(stats.alert)
		end
		M.stagePick("died")
	end
	return (M.stage or M.stagePick("start")) ~= nil
end
task.spawn(function() -- XP earned in total, across level-ups
	local x0, l0, n0
	while running do
		local x, l, n = tonumber(lp:GetAttribute("XP")) or 0, lp:GetAttribute("Level") or 1, tonumber(lp:GetAttribute("XPToNext")) or 0
		if x0 then M.xpSum += l > l0 and math.max(n0 - x0, 0) + x or math.max(x - x0, 0) end
		x0, l0, n0 = x, l, n
		task.wait(1)
	end
end)
function M.passiveUntil() return M.wolfOn() and 0 or CFG.PassiveUntil end
local function wantedSet(ignoreQuest)
	if next(CFG.OnlyMobs) then return CFG.OnlyMobs end
	if M.wolfOn() then return M.WOLVES end
	if CFG.AutoQuests and not ignoreQuest then return getgenv().LSA_QuestMobs end
	return nil
end

-- the game pays mob XP x clamp(1 + 0.2 * (mobLevel - ourLevel), 0.2, 1.5): a low mob is worth little, a higher one more
local function xpFor(def, myLevel)
	return (def.xp or 0) * math.clamp(1 + 0.2 * ((def.level or myLevel) - myLevel), 0.2, 1.5)
end

-- the distance to the nearest living one of every kind.  A single Dire Wolf 1970 studs away was "easier" than the pack in front of us
-- and cost a two-minute walk: one that is much further than its nearest brother is not a choice.
-- Places we do not hunt at.  The Crag Lizards in the north-west (-440,-1705) live behind the Dire Wolf den: the way there woke
-- three wolves twice.  The ones in the east (440,-1125) cost almost no HP.
-- A lone Dire Wolf far in the east walks with an Alpha: only the den in the west counts.
function M.offLimits(id, p) return id == "CragLizard" and p.X < 0 or id == "DireWolf" and p.X > 0 end
function M.nearestOf(from)
	local n = {}
	for _, h in ipairs(MobState.handles()) do
		if h:GetAttribute("Dead") ~= true then
			local id, d = h:GetAttribute("MobId"), (MobState.cframeOf(h).Position - from).Magnitude
			if id and d < (n[id] or math.huge) and not M.offLimits(id, MobState.cframeOf(h).Position) then n[id] = d end
		end
	end
	return n
end
-- Boss room (and its drill): a helper that comes to us is killed before the boss is touched again.
function M.bossAdd(from)
	local best, bd
	for _, h in ipairs(MobState.handles()) do
		local id = h:GetAttribute("MobId")
		if id and id ~= M.bossMode.boss and MobData[id] and MobData[id].aggressive and h:GetAttribute("Dead") ~= true then
			local d = (MobState.cframeOf(h).Position - from).Magnitude
			if d < (M.bossMode.addRange or 24) and (not bd or d < bd) then best, bd = h, d end
		end
	end
	return best
end
-- Below half: break off, walk away from everything near and heal; back in at 75 %, or after 25 s once above 50 %.  True while backing off.
function M.bossBack(root, frac)
	local B, now = M.bossMode, os.clock()
	if not B.back then
		if frac >= 0.5 or now < (B.backAgain or 0) then return false end
		B.back = now
		B.backs = (B.backs or 0) + 1
		T(("boss mode: backing off at %d%% HP"):format(frac * 100))
	end
	if frac >= 0.75 or now - B.back > 25 and frac >= 0.5 or now - B.back > 60 then
		T(("boss mode: back in at %d%% HP"):format(frac * 100))
		B.back, B.backAgain, moveDir = nil, now + 3, nil
		return false
	end
	local sum, near = Vector3.zero, 1e9
	for _, h in ipairs(MobState.handles()) do
		local d2 = MobData[h:GetAttribute("MobId")]
		if d2 and d2.aggressive and h:GetAttribute("Dead") ~= true then
			local p = MobState.cframeOf(h).Position
			local v = Vector3.new(root.Position.X - p.X, 0, root.Position.Z - p.Z)
			if v.Magnitude < 70 and v.Magnitude > 0.1 then sum += v.Unit * (70 - v.Magnitude) near = math.min(near, v.Magnitude) end
		end
	end
	moveDir = near < 60 and sum.Magnitude > 0.1 and M.openDir(root, sum.Unit) or nil
	M.noSwingUntil = math.max(M.noSwingUntil or 0, now + 0.2)
	return true
end

local function pickTarget(from, myLevel, myMaxHp, ignoreQuest)
	local now, cands = os.clock(), {}
	if M.bossMode then -- a boss attempt: helpers next to us first, then the boss; the usual risk filters do not apply
		local add = M.bossAdd(from)
		if add then return add, MobState.cframeOf(add).Position end
		for _, h in ipairs(MobState.handles()) do
			if h:GetAttribute("MobId") == M.bossMode.boss and h:GetAttribute("Dead") ~= true then return h, MobState.cframeOf(h).Position end
		end
		return nil
	end
	local only = wantedSet(ignoreQuest)
	local radius = CFG.HuntRadius
	if radius > 0 and M.wolfOn() then radius = math.max(radius, M.stage.live and 1500 or 950) end
	if CFG.RadiusByLevel and radius > 0 then
		radius = myLevel < 10 and radius or math.max(radius, 900)
	end
	local homeP = radius > 0 and homePos() or nil
	local nearOf = M.nearestOf(from)
	for _, h in ipairs(MobState.handles()) do
		local id = h:GetAttribute("MobId")
		local def = MobData[id]
		if def and h:GetAttribute("Dead") ~= true and (blacklist[h] or 0) < now and (def.boss == nil or CFG.FarmBosses)
			and (not only or only[id] or CFG.PriorityMobs[id])
			and not (homeP and (MobState.cframeOf(h).Position - homeP).Magnitude > radius) then
			if maxHit(def) * DMG_SCALE * CFG.SurvivalHits <= myMaxHp and not (M.wolfOn() and M.tooRisky(id, def, myMaxHp)) then          -- can't be killed in < SurvivalHits hits
				local lvl = h:GetAttribute("Level") or def.level or 1
				local p = MobState.cframeOf(h).Position
				local d = (p - from).Magnitude
				local score
				if M.wolfOn() and (M.offLimits(id, p) or d > (nearOf[id] or d) * 2 + 250) then
					score = nil
				elseif CFG.PriorityMobs[id] then
					score = 1e9 - d
				elseif only and only[id] and not (def.aggressive and myLevel < M.passiveUntil()) then
					-- picked by name (or by a quest): the level / passivity rules are waived, survival checks above still apply
					local hp = math.max(h:GetAttribute("MaxHealth") or def.maxHealth or 100, 1)
					score = 1e6 + (valueOf(id, def) + (CFG.LevelMode and math.max(CFG.XpWeight, 3) or CFG.XpWeight) * xpFor(def, myLevel)) / ((d / 18) + (M.ttk[id] or hp / 10) + 2)
				elseif lvl <= myLevel + CFG.MaxLevelAbove and not (myLevel < M.passiveUntil() and def.aggressive) then
					local hp = math.max(h:GetAttribute("MaxHealth") or def.maxHealth or 100, 1)
					score = (valueOf(id, def) + (CFG.LevelMode and math.max(CFG.XpWeight, 3) or CFG.XpWeight) * xpFor(def, myLevel)) / ((d / 18) + (M.ttk[id] or hp / 10) + 2)
				end
				if score then -- a mob type we keep failing to kill is worth less: (wins + 1) / (wins + 2 fails + 1)
					local w, f = M.mobWin[id] or 0, M.mobFail[id] or 0
					cands[#cands + 1] = { h = h, p = p, s = score * (w + 1) / (w + 2 * f + 1) }
				end
			end
		end
	end
	if CFG.ClusterBonus > 0 and #cands > 1 then
		-- mobs that sit near other valid targets win: the next kill is a few steps away, not a long walk
		for _, c in ipairs(cands) do
			local n = 0
			for _, o in ipairs(cands) do
				if o ~= c and (o.p - c.p).Magnitude < 25 then n += 1 end
			end
			c.s = c.s * (1 + CFG.ClusterBonus * math.min(n, 4))
		end
	end
	table.sort(cands, function(a, b) return a.s > b.s end)
	for i = 1, math.min(#cands, 8) do
		local c = cands[i]
		local n, danger = hostilesAround(c.p, c.h)
		local own = maxHit(MobData[c.h:GetAttribute("MobId")]) * DMG_SCALE
		if n <= CFG.MaxHostilesNear and own + danger <= CFG.PackBudget * myMaxHp then return c.h, c.p end
	end
	return nil
end

-- navigation: real pathfinding, walking only (no teleport)
local PFS = game:GetService("PathfindingService")
local path = PFS:CreatePath({ AgentRadius = 2, AgentHeight = 5, AgentCanJump = true })
local wps, wpi, pathFor, pathAt = nil, 2, nil, 0
-- Humanoid:MoveTo gets overridden by the game's controller every frame, so steer with Humanoid:Move per frame
-- (exactly what the stock control module does with real input).
local moveDir = nil
local fleeUntil, lastTargetPos = 0, nil
-- A block only covers the front.  The game's lock-on turns the character to the LOCKED mob every frame (LockOn.lua, priority
-- Camera + 1), so with two mobs we showed our side to the other one.  This runs last in the frame and wins.
game:GetService("RunService"):BindToRenderStep("LSA_Face", Enum.RenderPriority.Last.Value + 1, function()
	if not running then game:GetService("RunService"):UnbindFromRenderStep("LSA_Face") return end
	if M.faceMob and os.clock() < (M.faceUntil or 0) and M.faceMob.Parent then
		local r = myRoot()
		if not r then return end
		local q = MobState.cframeOf(M.faceMob).Position
		local f = Vector3.new(q.X - r.Position.X, 0, q.Z - r.Position.Z)
		if f.Magnitude > 0.5 then r.CFrame = CFrame.lookAt(r.Position, r.Position + f) end
	end
end)
-- Camera: 13 studs behind, 7 up, looking at the target; behind the walking direction otherwise.  Hands off while the game's own
-- lock-on drives the camera (it is Scriptable then), while nothing is being fought or walked to, and when the switch is off.
game:GetService("RunService"):BindToRenderStep("LSA_Cam", Enum.RenderPriority.Camera.Value + 2, function(dt)
	if not running then game:GetService("RunService"):UnbindFromRenderStep("LSA_Cam") return end
	local cam = workspace.CurrentCamera
	if not CFG.CamLock or cam.CameraType ~= Enum.CameraType.Custom then return end
	local r = myRoot()
	if not r then return end
	local fwd, look, speed
	if M.camAt and os.clock() < (M.camUntil or 0) and M.camAt.Parent then
		local q = MobState.cframeOf(M.camAt).Position
		fwd, look, speed = Vector3.new(q.X - r.Position.X, 0, q.Z - r.Position.Z), q + Vector3.new(0, 1, 0), 10
	elseif moveDir and moveDir.Magnitude > 0.1 and (CFG.AutoFarm or os.clock() < fleeUntil) then
		fwd, speed = Vector3.new(moveDir.X, 0, moveDir.Z), 2.5
	end
	if not fwd or fwd.Magnitude < 0.5 then return end
	fwd = fwd.Unit
	look = look or r.Position + fwd * 12
	local head = r.Position + Vector3.new(0, 2.5, 0)
	local want = head - fwd * 13 + Vector3.new(0, 5, 0)
	local hit = M.wallParams and workspace:Raycast(head, want - head, M.wallParams)
	if hit then want = head + (hit.Position - head) * 0.88 end
	cam.CFrame = cam.CFrame:Lerp(CFrame.lookAt(want, look), math.clamp(dt * speed, 0, 1))
end)
local nudgeUntil, nudgeDir = 0, nil
table.insert(conns, game:GetService("RunService").RenderStepped:Connect(function()
	M.frameDt = (M.frameDt or 0.016) * 0.9 + (os.clock() - (M.frameAt or os.clock())) * 0.1
	M.frameAt = os.clock()
	if moveDir and M.follow then M.follow() end -- waypoints advance every frame: at 26 st/s a 10 Hz loop cut corners into walls
	if M.faceMob and os.clock() < (M.faceUntil or 0) then return end -- guarding: stand still, the facing is done below
	if M.evadeUntil and os.clock() < M.evadeUntil and not M.blocking then moveDir = M.evadeDir end
	local dir = moveDir
	if dir and (CFG.AutoFarm or os.clock() < fleeUntil) then
		local r, h = myRoot()
		if h then
			h:Move(dir, false)
			if CFG.Glide and r and h.Health > 0 and lp:GetAttribute("Sprinting") ~= true then
				local v, sp = r.AssemblyLinearVelocity, math.min(CFG.GlideSpeed, 26)
				r.AssemblyLinearVelocity = Vector3.new(dir.X * sp, v.Y, dir.Z * sp)
			end
		end
	end
end))
-- Sprint: the game's own run (CombatClient: double-tap W, or the HUD sprint button).  Its multiplier is 1.6 and the server's
-- ceiling for it is 26 st/s, so it is the legitimate fast way to travel.  We press the HUD button's own handler (a toggle),
-- and read the result from the player's "Sprinting" attribute.  Only while walking between places, never in a fight.
M.sprintNext = 0
function M.sprintSet(on)
	if (lp:GetAttribute("Sprinting") == true) == on or os.clock() < M.sprintNext then return end
	M.sprintNext = os.clock() + 0.5
	local hud = lp.PlayerGui:FindFirstChild("HUD")
	local tb = hud and hud:FindFirstChild("TouchButtons")
	local b = tb and tb:FindFirstChild("SprintButton")
	if not b then return end
	elevate()
	for _, c in ipairs(getconnections(b.Activated)) do -- c:Fire() does nothing in this executor; calling the handler works (tested)
		local f = c.Function
		if f then pcall(f) end
	end
end
local SPRINT_STATES = { travel = true, parking = true, retreat = true, shop = true, board = true, quest = true }
task.spawn(function()
	while running do
		task.wait(0.15)
		local r, h = myRoot()
		local want = false
		if CFG.Sprint and r and h and h.Health > 0 and moveDir and (CFG.AutoFarm or os.clock() < fleeUntil) then
			local st = stats.state
			if SPRINT_STATES[st] then
				want = true
			elseif st == "hunt" and not inFight() then
				want = current == nil or (current.Parent ~= nil and (MobState.cframeOf(current).Position - r.Position).Magnitude > 16)
			end
		end
		pcall(M.sprintSet, want)
	end
end)
local function steer(root, p)
	local v = Vector3.new(p.X - root.Position.X, 0, p.Z - root.Position.Z)
	moveDir = v.Magnitude > 0.1 and v.Unit or nil
end
-- Walking.  Rules learned the hard way (the character ran into the town wall for minutes):
--   * Roblox pathfinding believes the town wall can be jumped, so routes are computed WITHOUT jumping first (that finds the
--     gates); a jumping route is only used when there is no walking one.
--   * a route is kept until the goal moves or we get stuck; recomputing it all the time restarted it over and over.
--   * never push straight at a goal unless the line to it is clear.
--   * no progress for 1.5 s = stuck: name the obstacle, try another route; 4 times for one goal = stop and say so.
M.route, M.noRoute = nil, setmetatable({}, { __mode = "k" })
M.paths = {}
for i, c in ipairs({ { 4, false }, { 3, false }, { 2, false }, { 2, true } }) do
	M.paths[i] = PFS:CreatePath({ AgentRadius = c[1], AgentHeight = 5, AgentCanJump = c[2] })
end
M.wallParams = RaycastParams.new()
M.wallParams.FilterType = Enum.RaycastFilterType.Exclude
M.wallParams.RespectCanCollide = true
function M.obstacle(root, dir, dist)
	M.wallParams.FilterDescendantsInstances = { lp.Character, workspace:FindFirstChild("ClientVillagers") }
	return workspace:Spherecast(root.Position, 1, dir * dist, M.wallParams)
end
-- the open direction closest to the wanted one (never run into a tree or a corner)
function M.openDir(root, want)
	local best, bs = want, -math.huge
	for k = 0, 11 do
		local d = CFrame.Angles(0, k * math.pi / 6, 0):VectorToWorldSpace(want)
		local hit = M.obstacle(root, d, 14)
		local score = d:Dot(want) + (hit and (hit.Position - root.Position).Magnitude / 14 - 1.6 or 0)
		if score > bs then best, bs = d, score end
	end
	return best
end
-- Places where the game's path finder leads through something solid (a corner of a house).  Stuck twice at one place = bad spot,
-- kept in a file, and every later route goes around it.
M.badFile = "LinkStart/badspots_" .. game.PlaceId .. ".txt"
M.bad, M.badOnce = {}, {}
pcall(function()
	for x, y, z in readfile(M.badFile):gmatch("(%-?%d+),(%-?%d+),(%-?%d+)") do M.bad[#M.bad + 1] = Vector3.new(tonumber(x), tonumber(y), tonumber(z)) end
end)
function M.markBad(p)
	for _, b in ipairs(M.bad) do if (b - p).Magnitude < 5 then return end end
	local cook = M.npcPos and M.npcPos("Cook") -- a bad spot beside the counter closed the food shop for good
	if cook and (cook - p).Magnitude < 16 then return end
	for _, b in ipairs(M.badOnce) do
		if (b - p).Magnitude < 9 then
			if #M.bad >= 60 then table.remove(M.bad, 1) end
			M.bad[#M.bad + 1] = p
			local o = {}
			for _, q in ipairs(M.bad) do o[#o + 1] = ("%d,%d,%d"):format(q.X, q.Y, q.Z) end
			pcall(writefile, M.badFile, table.concat(o, "\n"))
			T(("bad spot saved: %d,%d"):format(p.X, p.Z))
			return
		end
	end
	M.badOnce[#M.badOnce + 1] = p
end
function M.isBody(inst)
	local m = inst:FindFirstAncestorOfClass("Model")
	return m ~= nil and (m:FindFirstChildOfClass("Humanoid") ~= nil or m:FindFirstChildOfClass("AnimationController") ~= nil)
end
function M.badOn(wps) -- the first bad spot this route touches
	for _, b in ipairs(M.bad) do
		for _, w in ipairs(wps) do
			if Vector3.new(w.Position.X - b.X, 0, w.Position.Z - b.Z).Magnitude < 6 and math.abs(w.Position.Y - b.Y) < 12 then return b end
		end
	end
	-- the path finder's map is coarser than the real walls: check the first 160 studs with a body-sized cast
	M.wallParams.FilterDescendantsInstances = { lp.Character, workspace:FindFirstChild("ClientVillagers") }
	local far, last = 0, wps[#wps] and wps[#wps].Position
	for k = 2, #wps do
		local a, b = wps[k - 1].Position, wps[k].Position
		local v = b - a
		far += v.Magnitude
		if far > 160 then break end
		if v.Magnitude > 0.5 and wps[k].Action ~= Enum.PathWaypointAction.Jump then
			local hit = workspace:Spherecast(a + Vector3.new(0, 3.2, 0), 1.2, v, M.wallParams)
			-- not the person or counter we are walking up to
			if hit and math.abs(hit.Normal.Y) < 0.5 and (hit.Position - last).Magnitude > 9
				and not M.isBody(hit.Instance) then return hit.Position end
		end
	end
	return nil
end
function M.compute(i, a, b)
	local pa = M.paths[i]
	if pcall(pa.ComputeAsync, pa, a, b) and pa.Status == Enum.PathStatus.Success then return pa:GetWaypoints() end
	return nil
end
function M.clean(a, b)
	for i = 1, 3 do
		local w = M.compute(i, a, b)
		if w and not M.badOn(w) then return w end
	end
	return nil
end
-- Own route over the real collision geometry: A* on a 3-stud grid, every step checked with a body-sized cast.
-- Used where Roblox's path finder leads through a corner of a house.  Returns waypoints or nil.
function M.grid(from, to, limit)
	local CELL, R = 3, 1.45
	local params = M.wallParams
	local skip = { lp.Character }
	for _, n in ipairs({ "ClientVillagers", "Fighters" }) do skip[#skip + 1] = workspace:FindFirstChild(n) end
	-- somebody standing right where we start or want to go (fishing spot, shop) is no wall; anybody else is walked around
	for _, p in ipairs(game:GetService("Players"):GetPlayers()) do
		local c = p ~= lp and p.Character
		if c then
			local q = c:GetPivot().Position
			if (q - from).Magnitude < 7 or (q - to).Magnitude < 7 then skip[#skip + 1] = c end
		end
	end
	params.FilterDescendantsInstances = skip
	local t0 = os.clock()
	local up, down = Vector3.new(0, 3.2, 0), Vector3.new(0, -14, 0)
	local function ground(x, y, z)
		local h = workspace:Raycast(Vector3.new(x, y + 4.5, z), down, params)
		return h and h.Normal.Y > 0.55 and h.Material ~= Enum.Material.Water and h.Position or nil
	end
	local function key(i, k) return i * 100003 + k end
	local start = ground(from.X, from.Y, from.Z) or from
	local nodes = { [key(0, 0)] = { i = 0, k = 0, p = start, g = 0 } }
	local heap, n = {}, 0 -- binary heap on f
	local function push(f, v)
		n += 1
		local c = n
		while c > 1 do
			local q = c // 2
			if heap[q][1] <= f then break end
			heap[c] = heap[q]
			c = q
		end
		heap[c] = { f, v }
	end
	local function pop()
		local top, last = heap[1], heap[n]
		heap[n] = nil
		n -= 1
		if n > 0 then
			local c = 1
			while true do
				local q = c * 2
				if q > n then break end
				if q < n and heap[q + 1][1] < heap[q][1] then q += 1 end
				if heap[q][1] >= last[1] then break end
				heap[c] = heap[q]
				c = q
			end
			heap[c] = last
		end
		return top[2]
	end
	local function dist(p) return Vector3.new(p.X - to.X, 0, p.Z - to.Z).Magnitude end
	push(dist(start), nodes[key(0, 0)])
	-- Is the way a -> b free for a body?  A sweep does not see a wall it already touches at its start.  Every spot is reached by such a
	-- sweep, so only the very first one can touch a wall: there a line and a thin body are swept back from the other end as well.
	-- (Until 2026-12-24 this asked GetPartBoundsInRadius = bounding boxes: open gateways and the ground beside houses counted as wall,
	-- the route failed and the game's own path finder led into the corner of the gate.)
	local function clear(a, b, first, wide)
		local p, v = a + up, b - a
		if workspace:Spherecast(p, R, v, params) then return false end
		if wide and workspace:Spherecast(p, R + wide, v, params) then return false end
		if first then
			if workspace:Raycast(p, v, params) or workspace:Raycast(p + v, -v, params) or workspace:Spherecast(p + v, 0.6, -v, params) then return false end
		end
		return true
	end
	local goal, tries, near = nil, 0, nil
	while n > 0 do
		local c = pop()
		if not c.done then
			c.done = true
			tries += 1
			local dc = dist(c.p)
			if dc <= 4 then goal = c break end
			if not near or dc < near.d then near = { d = dc, node = c } end
			-- a slow computer or phone gets more time (at least 4,000 spots), or it finds no way and walks into walls
			if tries % 60 == 0 then
				local t = os.clock() - t0
				if t > (limit or 1.5) and (tries >= 4000 or t > 1.5) then break end
			end
			for di = -1, 1 do
				for dk = -1, 1 do
					if di ~= 0 or dk ~= 0 then
						local i, k = c.i + di, c.k + dk
						local id = key(i, k)
						local o = nodes[id]
						if not (o and (o.done or o.bad)) then
							if not o then
								local p = ground(start.X + i * CELL, c.p.Y, start.Z + k * CELL)
								o = { i = i, k = k, p = p, g = math.huge, bad = p == nil }
								nodes[id] = o
							end
							if not o.bad and math.abs(o.p.Y - c.p.Y) <= 3 then
								local v = o.p - c.p
								local g = c.g + v.Magnitude
								if g < o.g and clear(c.p, o.p, c.from == nil) then
									o.g, o.from = g, c
									push(g + dist(o.p) * 1.1, o)
								end
							end
						end
					end
				end
			end
		end
	end
	local short = goal == nil and near and near.d or 0 -- behind a counter: as close as a body gets
	if not goal and near and near.d <= 12 then goal = near.node end
	if not goal then return nil, tries, os.clock() - t0, short end
	local pts = {}
	while goal do table.insert(pts, 1, goal.p) goal = goal.from end
	-- pull the string: keep a point only where the straight line would touch something
	local out, a = { pts[1] }, 1
	while a < #pts do
		local b = math.min(#pts, a + 12)
		while b > a + 1 do
			local v = pts[b] - pts[a]
			if math.abs(v.Y) < 4 and clear(pts[a], pts[b], a == 1, 0.35) then break end
			b -= 1
		end
		out[#out + 1] = pts[b]
		a = b
	end
	local w = {}
	for i, p in ipairs(out) do w[i] = { Position = p, Action = Enum.PathWaypointAction.Walk } end
	return w, tries, os.clock() - t0, short
end
-- People behind a counter (Cook, 11 studs) cannot be reached to within 5 studs: the closest standing place our own route finds
-- counts as "there".  talkReach = how near is near enough for this person.
M.closest = {}
function M.talkReach(np, base)
	local c = M.closest
	if c.to and os.clock() - c.at < 60 and Vector3.new(c.to.X - np.X, 0, c.to.Z - np.Z).Magnitude < 4 then return math.clamp(c.d + 1.5, base, 13.5) end
	return base
end
-- the end of a path-finder route must be open too (it likes to end inside the counter)
function M.openEnd(w)
	M.wallParams.FilterDescendantsInstances = { lp.Character, workspace:FindFirstChild("ClientVillagers"), workspace:FindFirstChild("Fighters") }
	local last = w[#w].Position
	for k = #w, 2, -1 do
		local a, b = w[k - 1].Position, w[k].Position
		if (b - last).Magnitude > 16 then break end
		local hit = (b - a).Magnitude > 0.3 and workspace:Spherecast(a + Vector3.new(0, 3.2, 0), 1.2, b - a, M.wallParams)
		if hit and math.abs(hit.Normal.Y) < 0.5 and not M.isBody(hit.Instance) then return false end
	end
	return true
end
function M.plan(from, to, order)
	local any, badAt
	local person = M.planKey == "npc" or M.planKey == "shop" or tostring(M.planKey):sub(1, 7) == "travel:"
	-- near enough to be loaded: our own route over the real walls (a few milliseconds)
	local flat = Vector3.new(to.X - from.X, 0, to.Z - from.Z).Magnitude
	local okg, gw, _, _, short
	if flat <= 1600 and flat > 8 then -- 800 studs take about 0.1 s
		okg, gw, _, _, short = pcall(M.grid, from, to, flat > 330 and 0.5 or 0.6)
		if okg and gw and #gw >= 2 and (short or 0) < 0.1 then
			-- our grid does not climb slopes the game's path finder walks: 821 studs round through the hornets for 132 studs of air
			local len = 0
			for k = 2, #gw do len += (gw[k].Position - gw[k - 1].Position).Magnitude end
			if len > 1.7 * flat + 60 then
				local tried = M.route and (M.route.stuck or 0) > 0
				for _, i in ipairs(order) do
					local w = M.compute(i, from, to)
					if w then
						local l2 = 0
						for k = 2, #w do l2 += (w[k].Position - w[k - 1].Position).Magnitude end
						-- a slope looks like a wall to the body-sized cast: with half the way saved, try it once
						if l2 < 0.75 * len and (not M.badOn(w) or l2 < 0.5 * len and not tried) then return w, true end
					end
				end
			end
			return gw, true
		end
		if not okg then T("grid error: " .. tostring(gw):sub(1, 70)) gw = nil end
		if gw and person and (short or 99) <= 12 then
			for _, i in ipairs(order) do
				local w = i ~= 4 and M.compute(i, from, to) -- never the jumping route (4): it ends against the wall of the shop
				if w and not M.badOn(w) and M.openEnd(w) then return w end
			end
			M.closest = { to = to, d = short, at = os.clock() }
			return gw, true
		end
	end
	for _, i in ipairs(order) do
		local w = M.compute(i, from, to)
		if w then
			local b = M.badOn(w)
			if not b then return w end
			any, badAt = any or w, badAt or b
		end
	end
	if not any then return gw, gw ~= nil end
	if gw and #gw >= 2 and flat < 60 then return gw, true end -- someone behind a counter: as close as a body gets
	-- a long route with a bad corner: walk round it with our own route and join the long one again behind it
	do
		local from1, join = false, nil
		for k, w in ipairs(any) do
			if (w.Position - badAt).Magnitude < 12 then from1 = true end
			if from1 and (w.Position - badAt).Magnitude > 35 then join = k break end
		end
		local ok2, w1, _, _, sh = pcall(M.grid, from, join and any[join].Position or to, 1)
		if ok2 and w1 and #w1 >= 2 and (sh or 0) < 0.1 then
			T("own route around a corner")
			if join then table.move(any, join + 1, #any, #w1 + 1, w1) end
			return w1, true
		end
	end
	local best, bl
	-- the search is slow (path finding for every try): two seconds at most, and not again soon for a spot without a way round
	M.noDetour = M.noDetour or {}
	local spot, t0 = ("%d,%d"):format(badAt.X // 8, badAt.Z // 8), os.clock()
	if (M.noDetour[spot] or 0) > t0 then return any end
	local v = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	local base = math.atan2(v.Z, v.X)
	for _, r in ipairs({ 30, 45, 70 }) do
		for _, turn in ipairs({ 2, -2, 1, -1, 3, -3, 0, 4 }) do -- sideways first: that is where the way round usually is
			if os.clock() - t0 > 2 then break end
			local k = base / (math.pi / 4) + turn
			local g = badAt + Vector3.new(math.cos(k * math.pi / 4) * r, 6, math.sin(k * math.pi / 4) * r)
			local hit = workspace:Raycast(g, Vector3.new(0, -40, 0), M.wallParams)
			local w1 = hit and M.clean(from, hit.Position)
			local w2 = w1 and M.clean(hit.Position, to)
			if w2 and (not bl or #w1 + #w2 < bl) then
				bl = #w1 + #w2
				best = table.move(w2, 2, #w2, #w1 + 1, w1)
			end
		end
		if best and bl <= 1.5 * #any + 12 then T("going around a bad spot") return best, true end -- never a big tour
	end
	M.noDetour[spot] = os.clock() + 120
	return any
end
function M.evade(dir, secs)
	M.evadeDir, M.evadeUntil = dir, os.clock() + secs
	fleeUntil = math.max(fleeUntil, M.evadeUntil)
end
function M.follow()
	local rt, root = M.route, myRoot()
	if not (rt and rt.wps and root) or os.clock() - rt.seen > 0.4 then return end -- someone else (fleeing, fighting) is steering
	local w = rt.wps[rt.i]
	while w do
		local dx, dz = w.Position.X - root.Position.X, w.Position.Z - root.Position.Z
		if dx * dx + dz * dz > 6.25 then break end
		rt.i += 1
		w = rt.wps[rt.i]
	end
	if w then
		if w.Action == Enum.PathWaypointAction.Jump then local _, h = myRoot() if h then h.Jump = true end end
		steer(root, w.Position)
	elseif rt.leg then
		rt.wps, moveDir = nil, nil -- end of this leg: walkTo plans the next one
	else
		steer(root, rt.pos)
	end
end
-- A far goal can have no route because the land in between is not loaded yet.  Walk a leg in its direction instead.
function M.legTowards(root, pos)
	local v = Vector3.new(pos.X - root.Position.X, 0, pos.Z - root.Position.Z)
	if v.Magnitude < 60 then return nil end
	M.wallParams.FilterDescendantsInstances = { lp.Character }
	local dirty, grids = nil, 0 -- the first leg with a bad corner in it (used only when no clean one exists)
	for _, dist in ipairs({ 450, 250, 120, 50 }) do
		if dist < v.Magnitude then
			for _, ang in ipairs({ 0, 40, -40, 75, -75 }) do
				local g = root.Position + CFrame.Angles(0, math.rad(ang), 0):VectorToWorldSpace(v.Unit) * dist
				local hit = workspace:Raycast(g + Vector3.new(0, 80, 0), Vector3.new(0, -200, 0), M.wallParams)
				if hit and grids < 4 and hit.Material ~= Enum.Material.Water then -- our own route over the real walls first
					grids += 1
					local okg, gw, _, _, sh = pcall(M.grid, root.Position, hit.Position, 0.35)
					M.wallParams.FilterDescendantsInstances = { lp.Character }
					if okg and gw and #gw >= 2 and (sh or 0) < 0.1 then return gw end
				end
				if hit then
					for _, i in ipairs({ 3, 4 }) do
						local pa = M.paths[i]
						if pcall(pa.ComputeAsync, pa, root.Position, hit.Position) and pa.Status == Enum.PathStatus.Success then
							local w = pa:GetWaypoints()
							if not M.badOn(w) then
								T(("walking a leg of %d studs (%+d deg)"):format(dist, ang))
								return w
							end
							dirty = dirty or w
							break
						end
					end
				end
			end
		end
	end
	return dirty
end
-- The main road on floor 1, from Garrick through the north gate to the camp of the front line: every point was walked for real.
-- A straight line from town to the camp ends in the thick forest west of the cottages (90 s against the trees at -450,-385).
M.ROAD = { Vector3.new(-438, 2, -51), Vector3.new(-347, 2, -74), Vector3.new(-237, 2, -118), Vector3.new(-132, 2, -166), Vector3.new(-21, 2, -204),
	Vector3.new(36, 2, -204), Vector3.new(67, 4, -300), Vector3.new(73, 4, -416), Vector3.new(73, 4, -534), Vector3.new(73, 4, -650),
	Vector3.new(48, 5, -763), Vector3.new(9, 6, -874), Vector3.new(-62, 8, -964), Vector3.new(-138, 10, -1048), Vector3.new(-186, 20, -1099) }
local function flat(a, b) return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude end
function M.takeRoad(root, pos, key)
	if #M.ROAD == 0 or (tonumber(lp:GetAttribute("Floor")) or 1) ~= 1 or flat(pos, root.Position) < 300 then return false end
	local a, b = 1, 1
	for i, p in ipairs(M.ROAD) do
		if flat(p, root.Position) < flat(M.ROAD[a], root.Position) then a = i end
		if flat(p, pos) < flat(M.ROAD[b], pos) then b = i end
	end
	if a == b or flat(M.ROAD[b], pos) > flat(root.Position, pos) then return false end
	M.onRoad = { key = key, i = a, to = b, step = a < b and 1 or -1, goal = pos }
	T(("taking the road: point %d to %d"):format(a, b))
	return true
end
local function walkTo(hum, root, pos, key)
	local now = os.clock()
	local rd = M.onRoad
	if rd and (rd.key ~= key or flat(rd.goal, pos) > 60) then rd, M.onRoad = nil, nil end
	if rd then
		if flat(M.ROAD[rd.i], root.Position) < 14 then
			if rd.i == rd.to then rd, M.onRoad = nil, nil else rd.i += rd.step end
		end
		if rd then pos = M.ROAD[rd.i] end
	end
	if (M.noRoute[key] or 0) > now then moveDir = nil return false end
	-- the game holds us in place while "return to town" counts down: that is not an obstacle
	if typeof(lp.Character and lp.Character:GetAttribute("UnstuckUntil")) == "number" then moveDir = nil if M.route then M.route.seen = 0 end return true end
	local rt = M.route
	if not rt or rt.key ~= key then
		rt = { key = key, stuck = 0, first = 1, at = 0, best = root.Position, bestAt = now, seen = now }
		M.route = rt
	end
	-- pauses in walking (standing in a fight) and being staggered are not "stuck"
	if now - rt.seen > 0.3 then rt.bestAt, rt.best = now, root.Position end
	local near = Vector3.new(pos.X - root.Position.X, 0, pos.Z - root.Position.Z).Magnitude < 14
	rt.seen = now
	if (root.Position - rt.best).Magnitude > 2.5 then rt.best, rt.bestAt = root.Position, now end
	if now - rt.bestAt > (near and 4 or 1.5) then
		rt.stuck += 1
		local hit = moveDir and M.obstacle(root, moveDir, 6)
		stats.unstuck = (stats.unstuck or 0) + 1
		T(("stuck %d/4 at %.0f,%.0f on %s"):format(rt.stuck, root.Position.X, root.Position.Z, hit and hit.Instance.Parent.Name .. "." .. hit.Instance.Name or "something unseen"))
		-- step back from the obstacle first (along its surface normal), a little further every time; the new route starts from there
		local stuckAt, stuckDir = root.Position, moveDir
		local away = hit and Vector3.new(hit.Normal.X, 0, hit.Normal.Z) or (moveDir and -moveDir) or Vector3.zero
		if away.Magnitude > 0.1 then
			away = away.Unit
			local t1 = os.clock() + 0.4 + 0.35 * rt.stuck
			while running and os.clock() < t1 do
				fleeUntil, moveDir = os.clock() + 0.3, away
				rt.seen = 0 -- keep the old route from steering meanwhile
				task.wait(0.05)
			end
		end
		now = os.clock()
		rt.seen = now
		if away.Magnitude > 0.1 and (root.Position - stuckAt).Magnitude < 0.6 and not hit then
			-- not even a step back was possible and nothing is in the way: the game is holding us (seen in the first seconds of a new character)
			rt.stuck -= 1
			rt.best, rt.bestAt, rt.wps, rt.at = root.Position, now + 1, nil, 0
			T("held in place by the game, waiting")
			return true
		end
		if not inFight() then M.markBad(stuckAt + (stuckDir and stuckDir.Magnitude > 0.1 and stuckDir.Unit * 3 or Vector3.zero)) end
		pcall(function()
			local f = "LinkStart/stuck_log.txt"
			local line = ("%s %d %s stuck%d at %d,%d,%d to %d,%d key %s on %s\n"):format(os.date("%H:%M:%S"), lp.UserId, tostring(lp:GetAttribute("Floor")), rt.stuck,
				stuckAt.X, stuckAt.Y, stuckAt.Z, pos.X, pos.Z, tostring(key):sub(1, 30), hit and hit.Instance:GetFullName():sub(-60) or "unseen")
			if isfile(f) then appendfile(f, line) else writefile(f, line) end
		end)
		rt.best, rt.bestAt, rt.wps, rt.at = root.Position, now, nil, 0
		rt.first = rt.first % 3 + 1 -- another clearance
		if rt.stuck == 2 and not M.onRoad and M.takeRoad(root, pos, key) then rt.stuck = 0 return true end
		if rt.stuck >= 4 then
			M.onRoad = nil
			-- first time: a short pause, then plan again from here (the surroundings are loaded now)
			M.gaveUp = M.gaveUp or {}
			M.gaveUp[key] = (M.gaveUp[key] or 0) + 1
			M.noRoute[key], M.route, moveDir = now + (M.gaveUp[key] % 3 == 0 and 60 or 3), nil, nil
			stats.blocked = "no way through: " .. (hit and hit.Instance.Parent.Name or "?")
			T("gave up walking there - " .. stats.blocked)
			return false
		end
	end
	local moved = rt.pos and (rt.pos - pos).Magnitude or math.huge
	local farGoal = (pos - root.Position).Magnitude > 60
	if rt.commit and rt.wps and rt.i and rt.i < #rt.wps and moved < 25 then moved = 0 farGoal = false end -- walk a chosen detour to its end
	if farGoal and moved < 25 then moved = math.min(moved, 6) end -- villagers wander: no new plan for a few studs while far away
	if farGoal and rt.wps and now > (rt.nextLook or 0) and now - rt.at > 2.5 and moved <= 6 then -- look ahead: plan again only if something solid turned up
		farGoal = M.badOn(table.move(rt.wps, math.max(rt.i, 1), #rt.wps, 1, {})) ~= nil
		if not farGoal then rt.at = now end
	else
		farGoal = false
	end
	if not rt.wps or (moved > 6 and now - rt.at > 1) or farGoal then
		local oldWps, oldI, oldLeg = rt.wps, rt.i, rt.leg
		rt.at, rt.pos = now, pos
		local order, got = { rt.first, rt.first % 3 + 1, (rt.first + 1) % 3 + 1, 4 }, nil
		local detour
		M.planKey = key
		got, detour = M.plan(root.Position, pos, order)
		-- a long plan takes seconds.  Its age counts from NOW, and a plan that still crosses a bad spot is the best there is: walk it for a
		-- while instead of planning the same thing for ever (2026-12-22: 26 minutes on one stair of the labyrinth, the game stuttering 7 s at a time)
		local took = os.clock() - now
		fleeUntil = math.max(fleeUntil, os.clock() + 0.5)
		rt.seen, rt.bestAt, rt.best = os.clock(), os.clock(), root.Position
		rt.nextLook = os.clock() + math.max(2.5, 6 * took, got and M.badOn(got) and 25 or 0)
		rt.commit = detour == true
		rt.leg = false
		if not got then got = M.legTowards(root, pos) rt.leg = got ~= nil end
		rt.at = os.clock()
		if M.route ~= rt then return false end
		if got and #got >= 2 then -- a route much longer than the straight line is written down (stuck_log.txt), to be looked at later
			local len = 0
			for k = 2, #got do len += (got[k].Position - got[k - 1].Position).Magnitude end
			local air = (got[#got].Position - got[1].Position).Magnitude
			if len > 1.7 * air + 60 then
				pcall(function()
					local f = "LinkStart/stuck_log.txt"
					local line = ("%s %d %s detour %d for %d studs from %d,%d to %d,%d key %s\n"):format(os.date("%H:%M:%S"), lp.UserId, tostring(lp:GetAttribute("Floor")), len, air,
						root.Position.X, root.Position.Z, pos.X, pos.Z, tostring(key):sub(1, 30))
					if isfile(f) then appendfile(f, line) else writefile(f, line) end
				end)
			end
		end
		if got then rt.wps, rt.i = got, 2
		else rt.wps, rt.i, rt.leg = oldWps, oldI, oldLeg end
	end
	if rt.wps then
		moveDir = moveDir or Vector3.new(0, 0, 0.001)
		M.follow()
		return true
	end
	-- no route: only go straight while the way ahead is open
	steer(root, pos)
	local gap = (Vector3.new(pos.X, root.Position.Y, pos.Z) - root.Position).Magnitude
	if moveDir and gap > 3 and M.obstacle(root, moveDir, math.min(gap - 2, 10)) then
		moveDir = nil
		M.noRoute[key], M.route = now + 30, nil
		stats.blocked = "no route"
		T("no route to " .. tostring(key) .. " and the straight line is blocked")
		return false
	end
	return true
end
-- ───────── pulling one wolf out of a pack ─────────
-- The wolf field has six spawn slots in a 30-stud patch; dire / blade wolves nobody kills stay in it, so a normal wolf is
-- never alone.  Mobs notice a player within MobData.aggroRange (Wolf 20, DireWolf 26): stand where only the wolf notices us,
-- then back off 45 studs and fight it there.
M.noPull, M.pulls = 0, 0
-- One at a time (his advice, and every big loss of health was two mobs at once): for each allowed mob look for a place at the
-- edge of ITS sight that no other mob sees.  A mob with nobody near it needs no pulling (alone = true).
-- how far a mob can join a fight from: its sight, or the run-up of its charge (two Grizzlies taking turns to charge: 8 minutes
-- of guarding, not one kill)
function M.sight(d)
	if not d.aggressive then return 0 end
	M.sightOf = M.sightOf or {}
	if not M.sightOf[d] then
		local r = tonumber(d.aggroRange) or 20
		local hunted = d == MobData.MountainRam -- four rams stand together, notice us at 14 studs, and one at a time costs no HP
		for _, a in pairs(d.attacks or {}) do if a.kind == "charge" then r = hunted and r + 9 or math.max(r, (tonumber(a.maxRange) or 28) + 6) end end
		M.sightOf[d] = r
	end
	return M.sightOf[d]
end
-- does the straight way from a to b pass through the sight of a mob that belongs to the same group as m (or through m itself)?
function M.wayWakes(a, b, m, mobs)
	local ab = Vector3.new(b.X - a.X, 0, b.Z - a.Z)
	local len2 = math.max(ab:Dot(ab), 0.01)
	for _, o in ipairs(mobs) do
		if not o.calm and (o.p - m.p).Magnitude < 70 then
			local ao = Vector3.new(o.p.X - a.X, 0, o.p.Z - a.Z)
			local t = math.clamp(ao:Dot(ab) / len2, 0, 1)
			local d = (ao - ab * t).Magnitude
			local r = o == m and math.max(m.a - 8, 6) or o.see
			-- already inside its sight = nothing left to wake
			if d < r and ao.Magnitude > r then return true end
		end
	end
	return false
end
function M.pullSpot(root, lvl, maxHp)
	local mobs, best, bs = {}, nil, 0
	for _, h in ipairs(MobState.handles()) do
		local id = h:GetAttribute("MobId")
		local d = MobData[id]
		if d and (d.aggressive or M.WOLVES[id]) and h:GetAttribute("Dead") ~= true then
			local q = MobState.cframeOf(h).Position
			if M.stage.live or (q - M.wolfField).Magnitude < 200 or (q - root.Position).Magnitude < 420 then
				mobs[#mobs + 1] = { h = h, id = id, d = d, p = q, calm = not d.aggressive, a = d.aggressive and (tonumber(d.aggroRange) or 20) or 0, see = M.sight(d),
					-- one we do not want to meet (a Grizzly charges in from far): keep well clear of it
					bad = d.aggressive and not M.WOLVES[id] and (maxHit(d) * DMG_SCALE * CFG.SurvivalHits > maxHp or M.tooRisky(id, d, maxHp)
						or (h:GetAttribute("Level") or d.level or 1) > lvl + CFG.MaxLevelAbove) and 25 or 0 }
			end
		end
	end
	local nearOf = M.nearestOf(root.Position)
	for _, m in ipairs(mobs) do
		if M.WOLVES[m.id] and not M.offLimits(m.id, m.p) and (m.p - root.Position).Magnitude <= (nearOf[m.id] or 1e9) * 2 + 250 and (m.h:GetAttribute("Level") or 3) <= lvl + CFG.MaxLevelAbove and (blacklist[m.h] or 0) < os.clock()
			and maxHit(m.d) * DMG_SCALE * CFG.SurvivalHits <= maxHp and not M.tooRisky(m.id, m.d, maxHp) then
			local near = 99
			-- lizards too: three at once killed us twice at level 11 (2026-12-21); one at a time is quicker than resting after each pack
			for _, o in ipairs(mobs) do if o ~= m and not o.calm then near = math.min(near, (o.p - m.p).Magnitude - o.see - o.bad) end end
			-- 16 sides, each from two distances: well inside its sight, and just inside it (that parts two standing only 3 studs from each other)
			for k = 0, (near > 30 or m.calm) and 0 or 31 do
				local dir = Vector3.new(math.cos(k * math.pi / 8), 0, math.sin(k * math.pi / 8))
				local spot = m.p + dir * math.max(m.a - (k < 16 and 4 or 1.5), 8)
				local room = near > 30 and 99 or 98 -- how far the spot is outside everyone else's sight
				if near <= 30 then
					for _, o in ipairs(mobs) do
						if o ~= m and not o.calm then room = math.min(room, Vector3.new(o.p.X - spot.X, 0, o.p.Z - spot.Z).Magnitude - o.see - o.bad) end
					end
				end
				local xp = (m.d.xp or 0) * math.clamp(1 + 0.2 * ((m.h:GetAttribute("Level") or 1) - lvl), 0.2, 1.5) + M.questWorth(m.id)
				local hp = m.h:GetAttribute("MaxHealth") or m.d.maxHealth or 100
				-- XP per second, the walk included; a little more for a spot well clear of the others
				if m.calm and near <= 8 then room = -1 end -- it does not come when it sees us, so it cannot be drawn away
				local score = xp / ((spot - root.Position).Magnitude / 18 + hp / 18 + 4) * (0.9 + math.clamp(room, 0, 20) / 200) * (k < 16 and 1 or 0.9)
				if M.pulling and M.pulling.h == m.h then score *= 2 end -- do not change our mind at every step
				-- nor the side we come from (it ran to and fro through the kobold camp for 80 s: the best side changed with every step)
				if M.pulling and M.pulling.h == m.h and M.pulling.spot and (M.pulling.spot - spot).Magnitude < 12 then score *= 1.6 end
				-- the way there counts too: a safe spot on the far side led straight through the den and woke three Dire Wolves
				if room > 1 and near <= 30 and (not best or score > bs) and M.wayWakes(root.Position, spot, m, mobs) then room = -1 end
				if room > 1 and (not best or score > bs) then best, bs = { h = m.h, spot = spot, dir = dir, a = m.a, alone = near > 30 or m.calm }, score end
			end
		end
	end
	return best
end
-- is this mob clear of every other aggressive one?
function M.standsAlone(h)
	local p = MobState.cframeOf(h).Position
	-- Dire Wolves move about while we fight: 14 studs out of the den the second and third joined half-way
	local spare = h:GetAttribute("MobId") == "DireWolf" and 30 or 4
	for _, o in ipairs(MobState.handles()) do
		local oid = o:GetAttribute("MobId")
		local d = o ~= h and o:GetAttribute("Dead") ~= true and MobData[oid]
		if d and d.aggressive and (MobState.cframeOf(o).Position - p).Magnitude - M.sight(d) < spare then return false end
	end
	return true
end
-- in a fight: the closest mob of the allowed kinds; second result = a mob we do not fight is on us
function M.pickNear(root, maxHp)
	local best, bd, bad = nil, math.huge, false
	for _, h in ipairs(MobState.handles()) do
		local id = h:GetAttribute("MobId")
		local def = MobData[id]
		if def and h:GetAttribute("Dead") ~= true then
			local d = (MobState.cframeOf(h).Position - root.Position).Magnitude
			local hurt = (h:GetAttribute("Health") or 0) < (h:GetAttribute("MaxHealth") or 0)
			-- whoever is on us goes first, whatever kind it is, as long as we can beat it.  An unhurt mob further off is left alone:
			-- starting a second bear with two wolves at our back cost 90 HP.
			local fair = maxHit(def) * DMG_SCALE * CFG.SurvivalHits <= maxHp and not M.tooRisky(id, def, maxHp)
				and (h:GetAttribute("Level") or def.level or 1) <= (lp:GetAttribute("Level") or 1) + CFG.MaxLevelAbove
			if fair and (hurt and d < 45 or def.aggressive and d < 20) then
				local hp = h:GetAttribute("Health") or 100
				local v = d + hp / 12 -- close and nearly dead first
				if v < bd then best, bd = h, v end
			elseif not fair and def.aggressive and d < 30 then
				bad = true
			end
		end
	end
	if best then blacklist[best] = nil end -- it is on us: "given up on" no longer counts
	return best, bad
end
-- the game's "in a fight" mark stays on for up to a minute after the last blow; for choosing targets only a mob that is
-- really near counts (it stood still 45 s "waiting for the fight to end")
function M.hot(root, maxHp)
	if not inFight() then return false end
	local h, bad = M.pickNear(root, maxHp)
	return h ~= nil or bad
end
-- Monsters appear only while somebody is near their place.  When a running quest pays 800 XP or more per kill and none of that
-- kind is alive, walk to where they live (2 Mossbacks = 3200 XP, but none in sight: it fought 6-XP kobolds instead).
M.HOMES = { Mossback = Vector3.new(-577, 8, -915), DireWolf = Vector3.new(-455, 27, -1545), CragLizard = Vector3.new(410, 40, -1150), RuinKoboldSentinel = Vector3.new(330, 26, -1590) }
function M.scout(root, now)
	if now < (M.scoutOff or 0) then return nil end
	-- as long as one well-paid kind is alive, that one comes first (it left two lizards standing to look at an empty wolf den)
	for _, h in ipairs(MobState.handles()) do
		local id = h:GetAttribute("MobId")
		if h:GetAttribute("Dead") ~= true and M.stage.mobs[id] and (blacklist[h] or 0) < now and not M.offLimits(id, MobState.cframeOf(h).Position) and M.questWorth(id) >= 350 then M.scoutAt = nil return nil end
	end
	for id, p in pairs(M.HOMES) do
		if M.stage.mobs[id] and (blacklist[id] or 0) < now and M.questWorth(id) >= 350 then
			for _, h in ipairs(MobState.handles()) do
				if h:GetAttribute("MobId") == id and h:GetAttribute("Dead") ~= true and not M.offLimits(id, MobState.cframeOf(h).Position) then M.scoutAt = nil return nil end
			end
			if Vector3.new(p.X - root.Position.X, 0, p.Z - root.Position.Z).Magnitude > 45 then M.scoutAt = nil return p end
			M.scoutAt = M.scoutAt or now
			if now - M.scoutAt < 60 then return root.Position end
			M.scoutAt, M.scoutOff = nil, now + 150
			T("none of them came: " .. id)
		end
	end
	return nil
end
function M.pullStep(root, hum, lvl)
	local now, P = os.clock(), M.pulling
	if P and now - (P.tick or now) > 3 then P, M.pulling = nil, nil end -- something else happened in between
	if P then P.tick = now end
	if P and (not P.h.Parent or P.h:GetAttribute("Dead") == true) then P, M.pulling = nil, nil end
	if P and P.phase == "back" then
		stats.state = "retreat" -- lets it sprint
		-- lead it, do not outrun it: more than 24 studs ahead we stop and let it come (kobolds gave up at 50 studs)
		local gap = (MobState.cframeOf(P.h).Position - root.Position).Magnitude
		if P.shake then -- running until they give up (we sprint 26, they run 14-21 and turn back 100-140 studs from home)
			if now < P.til and gap < 75 and (root.Position - P.back).Magnitude > 6 then walkTo(hum, root, P.back, "shake off") return "busy" end
			M.pulling, M.noPull, M.shaken = nil, now + 4, (M.shaken or 0) + 1
			T(("shook them off: %d studs"):format(gap))
			return "busy"
		end
		if now < P.til and (gap > 10 or not M.standsAlone(P.h)) and (root.Position - P.back).Magnitude > 5 then -- until it is really alone
			if gap > 24 then moveDir = nil else walkTo(hum, root, P.back, "pull back") end
			return "busy"
		end
		-- several strong ones came along: lead on once more, the others turn back at their leash
		if not P.again and gap < 60 and not M.standsAlone(P.h) then
			P.again, P.til = true, now + 7
			P.back = root.Position + M.openDir(root, P.dir) * 60
			return "busy"
		end
		-- still two: together they strike every 1.4 s and we only parry (30 s without one blow).  Drop them and take one again, twice at most
		if P.again and gap < 60 and not M.standsAlone(P.h) and now - (M.shookAt or -99) > 25 then
			M.shookAt = now
			P.shake, P.til = true, now + 9
			P.back = root.Position + M.openDir(root, P.dir) * 150
			return "busy"
		end
		M.pulling = nil
		local d = (MobState.cframeOf(P.h).Position - root.Position).Magnitude
		T(("pulled %s: %d studs away"):format(tostring(P.h:GetAttribute("MobId")), d))
		if d < 45 then M.pulls += 1 M.pulledAt = now return P.h end
		M.noPull = now + 5
		return nil
	end
	if now < M.noPull then return nil end
	if not P or now - P.at > 0.4 then
		local b = M.pullSpot(root, lvl, hum.MaxHealth)
		if b then M.pullOkAt, M.dryAt = now, nil else M.dryAt = M.dryAt or now end
		if b and b.alone then M.pulling = nil return b.h end
		if not b then
			if not P or now - P.seen > 4 then M.pulling, M.noPull = nil, now + (M.stage.id == "Wolf" and 15 or 6) return nil end
			moveDir = nil
			return "busy"
		end
		if not P then T("pulling one out: " .. tostring(b.h:GetAttribute("MobId"))) end
		P = { h = b.h, spot = b.spot, dir = b.dir, a = b.a, inAt = P and P.h == b.h and P.inAt or nil, tick = now, at = now, seen = now, since = P and P.since or now, phase = "go" }
		M.pulling = P
	end
	stats.target = "pulling one mob"
	local dw = (MobState.cframeOf(P.h).Position - root.Position).Magnitude
	-- go back only once it has really noticed us: it needs a moment, and walking off at once left it standing there
	if dw < P.a - 0.4 then P.inAt = P.inAt or now else P.inAt = nil end
	if dw < 5 or (P.inAt and now - P.inAt > 0.7) then
		local wolf = P.h:GetAttribute("MobId") == "DireWolf"
		P.phase, P.til = "back", now + (wolf and 10 or 7)
		P.back = root.Position + M.openDir(root, P.dir) * (wolf and 80 or 45)
		return "busy"
	end
	-- the walk there does not count; near it, 18 s are enough: then take it where it stands
	if dw > 45 then P.since = now end
	if now - P.since > 18 then M.pulling, M.noPull, M.dryAt = nil, now + 8, now - 99 T("could not pull it out") return nil end
	if (root.Position - P.spot).Magnitude > 3 then
		if walkTo(hum, root, P.spot, "pull") == false then M.pulling, M.noPull = nil, now + 20 return nil end
	else
		moveDir = nil
	end
	return "busy"
end

-- ───────────────────────── weapon ─────────────────────────
-- Equipped = the WeaponId attribute is a string.  Drawn = the character's "Sheathed" attribute is not true.
-- The hotbar attribute looks like "item:i1:BrokenSword,skill:Slant,,,": slot N is bound to hotbar key N.
local ItemsForWeapon = require(Shared:WaitForChild("ItemData")).Items
local function weaponSlot()
	local hb = lp:GetAttribute("Hotbar")
	if type(hb) ~= "string" then return nil end
	local i = 0
	for entry in (hb .. ","):gmatch("(.-),") do
		i += 1
		local kind, _, id = entry:match("^(%w+):([^:]*):?(.*)$")
		local it = kind == "item" and ItemsForWeapon[id]
		if it and it.kind == "Weapon" then return i end
	end
	return nil
end

local drawTries, nextWeaponCheck = 0, 0
local function ensureWeapon(force, noSwing)
	if not CFG.AutoWeapon then return true end
	local ch = lp.Character
	if not ch then return false end
	local equipped = typeof(lp:GetAttribute("WeaponId")) == "string"
	local drawn = equipped and ch:GetAttribute("Sheathed") ~= true
	if drawn then drawTries = 0 return true end
	if os.clock() < nextWeaponCheck and not force then return false end
	nextWeaponCheck = os.clock() + 1.2
	drawTries += 1
	local slot = weaponSlot()
	if not equipped then
		if slot and Config.Keys.Hotbar[slot] then
			T("equip weapon: hotbar slot " .. slot)
			tap(Config.Keys.Hotbar[slot], 0.06)
		end
	elseif drawTries % 2 == 1 and not noSwing then
		click() -- the first swing draws a sheathed weapon
	elseif slot and Config.Keys.Hotbar[slot] then
		T("draw weapon: hotbar slot " .. slot)
		tap(Config.Keys.Hotbar[slot], 0.06)
	end
	return false
end

M.ensureWeapon = ensureWeapon

-- ───────────────────────── lock-on ─────────────────────────
local LockOn
pcall(function() LockOn = require(lp.PlayerScripts:WaitForChild("CombatClient"):WaitForChild("LockOn")) end)
local nextLock = 0
M.lockFixed = 0
local function ensureLock(want)
	if not (CFG.LockOn and LockOn) or os.clock() < nextLock then return end
	local ok, cur = pcall(LockOn.getTarget)
	if not ok then return end
	if cur ~= nil and want then
		-- blows go where the LOCKED one stands: locked on its neighbour we cut the air beside our own target
		local a = cur:IsA("Model") and cur:GetPivot().Position or nil
		local b = MobState.cframeOf(want).Position
		if a and Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude > 5 then
			nextLock = os.clock() + 0.45 -- let go now, take the right one as soon as the camera has turned
			M.lockFixed += 1
			pcall(tap, Config.Keys.LockOn, 0.05)
			return
		end
	end
	if cur == nil then
		if want and CFG.CamLock then -- the camera decides whom the key takes: wait until it looks at our target
			local cam = workspace.CurrentCamera
			local v = MobState.cframeOf(want).Position - cam.CFrame.Position
			if cam.CFrame.LookVector:Dot(v.Unit) < 0.93 and os.clock() - (M.lockWait or 0) < 1.2 then return end
			M.lockWait = os.clock()
		end
		nextLock = os.clock() + 1
		pcall(tap, Config.Keys.LockOn, 0.05)
	end
end

-- ───────────────────────── NPCs / dialogue helpers ─────────────────────────
local function npcModel(id)
	local f = workspace:FindFirstChild("ClientVillagers")
	local m = f and f:FindFirstChild(id)
	if m then return m end
	f = workspace:FindFirstChild("Fighters") -- guards, hunters and elders who can fight live here, under their display name
	for _, x in ipairs(f and f:GetChildren() or {}) do
		if x:GetAttribute("NPCId") == id then return x end
	end
	return nil
end
-- NPC models exist only near the player (none at the wolf field), but the game keeps everyone's position in VillagerState.
pcall(function() M.villagers = require(lp.PlayerScripts:FindFirstChild("VillagerState", true)).positions end)
function M.npcPos(id)
	local m = id and npcModel(id)
	if m then return m:GetPivot().Position end
	local p = id and M.villagers and M.villagers[id]
	return typeof(p) == "CFrame" and p.Position or typeof(p) == "Vector3" and p or nil
end
M.NPCData = require(Shared:WaitForChild("NPCData"))
function M.nearestNpc(test)
	local root, best, bd, seen = myRoot(), nil, nil, {}
	local function try(id)
		local d = not seen[id] and not tostring(id):find("Outlaw") and M.NPCData[id] -- the outlaw camp in the far west is walled off
		seen[id] = true
		local p = d and test(d) and M.npcPos(id)
		if p then
			local dist = root and (p - root.Position).Magnitude or 0
			if not bd or dist < bd then best, bd = id, dist end
		end
	end
	local f = workspace:FindFirstChild("ClientVillagers")
	for _, m in ipairs(f and f:GetChildren() or {}) do try(m.Name) end
	for id in pairs(M.villagers or {}) do try(id) end
	return best
end

-- A GuiObject is really on screen only when every ancestor is visible (stale buttons from earlier dialogue nodes linger hidden).
local function shown(inst)
	local node = inst
	while node and not node:IsA("ScreenGui") do
		if node:IsA("GuiObject") and not node.Visible then return false end
		node = node.Parent
	end
	return node ~= nil and node.Enabled
end

local function dialogueTexts()
	local out = {}
	local g = lp.PlayerGui:FindFirstChild("Dialogue")
	if g then
		for _, d in ipairs(g:GetDescendants()) do
			if (d:IsA("TextLabel") or d:IsA("TextButton")) and shown(d) and d.Text ~= "" then
				out[#out + 1] = { text = d.Text, cls = d.ClassName, path = d:GetFullName():gsub("^.*Dialogue%.", "") }
			end
		end
	end
	return out
end

-- ───────────────────────── quest planner (read-only) ─────────────────────────
local QuestState = require(lp.PlayerScripts:WaitForChild("QuestState"))
local QuestData = require(Shared:WaitForChild("QuestData"))

-- Which mobs do the ACTIVE quests still need dead?  Publishes getgenv().LSA_QuestMobs and a readable summary.
local function planQuests()
	local kills, lines = {}, {}
	for id, st in pairs(QuestState.quests) do
		if st.state == "active" then
			local d = QuestData[id]
			for i, ob in ipairs(d and d.objectives or {}) do
				local have = (st.counts and st.counts[i]) or 0
				local need = ob.count or 1
				if have < need then
					lines[#lines + 1] = ("%s: %s %s %d/%d"):format(d.name or id, tostring(ob.kind), tostring(ob.mob or ob.item or ob.quest or ""), have, need)
					if ob.kind == "kill" and ob.mob then kills[ob.mob] = true end
				end
			end
		end
	end
	if M.dailyMobs then for id in pairs(M.dailyMobs()) do kills[id] = true end end
	getgenv().LSA_QuestMobs = next(kills) and kills or nil
	M.questReady = nil
	for id, st in pairs(QuestState.quests) do
		local d = QuestData[id]
		if st.state == "ready" and d and d.giver and M.npcPos(d.giver) then M.questReady = id end
	end
	getgenv().LSA_QuestInfo = #lines > 0 and table.concat(lines, "\n") or "no active quest needs work"
end
task.spawn(function()
	while running do
		if CFG.AutoQuests then pcall(planQuests) else getgenv().LSA_QuestMobs = nil end
		task.wait(2)
	end
end)

-- ───────────────────────── talking to NPCs ─────────────────────────
-- The dialogue window shows numbered buttons; the game binds the number keys, so we press those (same path as a player).
local NUMKEYS = { Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three, Enum.KeyCode.Four, Enum.KeyCode.Five,
	Enum.KeyCode.Six, Enum.KeyCode.Seven, Enum.KeyCode.Eight, Enum.KeyCode.Nine }
local function clean(t) return ((t:gsub("\226\128\134", ""):gsub("&apos;", "'"):gsub("&amp;", "&"))) end

local function dialogueOptions()
	local opts, g = {}, lp.PlayerGui:FindFirstChild("Dialogue")
	if not g then return opts end
	for _, b in ipairs(g:GetDescendants()) do
		if b:IsA("TextButton") and shown(b) then
			local label, num
			for _, c in ipairs(b:GetChildren()) do
				if c:IsA("TextLabel") then
					if c.Name == "Number" then num = tonumber(c.Text:match("%d+")) else label = c.Text end
				end
			end
			if label and num then opts[#opts + 1] = { label = clean(label), num = num, btn = b } end
		end
	end
	table.sort(opts, function(a, b) return a.num < b.num end)
	return opts
end

local GOOD = { "accept", "complete", "hand in", "turn in", "deliver", "claim", "continue", "ready", "yes", "sure", "ok" }
local BAD = { "not right now", "goodbye", "bye", "leave", "later", "cancel", "never", "no thanks", "open shop", "anything new" }
local function has(label, list)
	local l = label:lower()
	for _, w in ipairs(list) do if l:find(w, 1, true) then return true end end
	return false
end
local function pickOption(opts, prefer)
	if prefer then
		for _, o in ipairs(opts) do if has(o.label, prefer) then return o end end
	end
	for _, o in ipairs(opts) do if has(o.label, GOOD) then return o end end
	for _, o in ipairs(opts) do if not has(o.label, BAD) then return o end end
	for _, o in ipairs(opts) do if o.label:lower():find("bye", 1, true) then return o end end
	return opts[1] -- only "goodbye"-like choices left: take the first so the window closes
end

-- Assumes we are already standing next to the NPC.
local converse
function M.converse(...) return converse(...) end
function converse(npcId, prefer, stopWhen)
	local m = npcModel(npcId)
	local root = myRoot()
	if not (m and root) then return false end
	local p = m:GetPivot().Position
	root.CFrame = CFrame.lookAt(root.Position, Vector3.new(p.X, root.Position.Y, p.Z))
	task.wait(0.3)
	-- the talk key goes to whoever stands closest (Ada's son next to Ada): use this NPC's own prompt when it is there
	local prompt
	for _, d in ipairs(m:GetDescendants()) do if d:IsA("ProximityPrompt") and d.Enabled then prompt = d break end end
	if prompt and fireproximityprompt then pcall(fireproximityprompt, prompt) else tap(Config.Keys.Interact, 0.08) end
	local t0 = os.clock()
	repeat task.wait(0.2) until #dialogueOptions() > 0 or os.clock() - t0 > 3
	for _ = 1, 10 do
		local opts = dialogueOptions()
		if #opts == 0 then break end
		local o = pickOption(opts, prefer)
		T(("dialogue %s: [%d] %s"):format(npcId, o.num, o.label:sub(1, 40)))
		-- touch side: press the answer itself (the number keys are the hotbar there, so no shop ever opened)
		if M.touch and o.btn and (M.fireSignal(o.btn.Activated) or M.fireSignal(o.btn.MouseButton1Click)) then
			-- pressed
		elseif NUMKEYS[o.num] then
			elevate()
			VIM:SendKeyEvent(true, NUMKEYS[o.num], false, game)
			task.delay(0.06, function() elevate() VIM:SendKeyEvent(false, NUMKEYS[o.num], false, game) end)
		end
		task.wait(1.1)
		if stopWhen and stopWhen() then break end
	end
	return true
end

local lastTalk = {}
-- Starter quests without fighting: escort (Nell), talk, deliver an item the giver hands us, or items already in the bag.
M.stepTries = {}
function M.easyKind(ob, have)
	return ob.kind == "talk" or ob.kind == "carry" or (ob.kind == "deliver" and ob.given == true)
		or (ob.kind == "collect" and (have or 0) >= (ob.count or 1))
end
-- who to visit next for an ACTIVE easy quest (nil = nothing to do for it)
function M.easyStep(id, d, st)
	for i, ob in ipairs(d.objectives or {}) do
		if ((st.counts and st.counts[i]) or 0) < (ob.count or 1) then
			if ob.kind == "carry" then
				if lp:GetAttribute("Carrying") == nil then return ob.from, "pick up " .. tostring(ob.who) end
				return d.giver, "carry home " .. tostring(ob.who)
			elseif ob.kind == "talk" or (ob.kind == "deliver" and ob.given) then
				return ob.who, id .. ": " .. ob.kind
			end
			return nil
		end
	end
	return nil
end
-- is the walk worth it?  XP per minute of walking against what the current stage earns
function M.easyWorth(d, xp)
	local r = myRoot()
	local a, b = M.npcPos(d.giver), nil
	if not (r and a) then return false end
	local walk = (a - r.Position).Magnitude
	for _, ob in ipairs(d.objectives or {}) do
		local to = ob.kind == "carry" and ob.from or ob.who
		if to and ob.kind ~= "collect" then
			b = M.npcPos(to)
			if not b then return false end
			walk += 2 * (b - a).Magnitude
		end
	end
	local perMin = xp / ((walk / 20 + 15) / 60)
	return perMin >= 0.8 * (M.stage and (M.stage.rate or M.stage.prior) or 40)
end
-- a quest walk has to earn about what fighting does (150-300 XP/min)
function M.tripMin() return math.clamp((M.stage and (M.stage.rate or M.stage.prior) or 0) * 0.7, 150, 300) end
-- XP per minute of a walk to that giver (the way back into the field included), at what the game pays for this repeat
function M.tripRate(d, st, ways)
	local r, a = myRoot(), M.npcPos(d.giver)
	if not (r and a) then return 0 end
	local okp, pay = pcall(M.PC.questPay, d, st.completions or 0, lp:GetAttribute("Level") or 1)
	pay = okp and type(pay) == "table" and pay or d.reward or {}
	return (pay.xp or 0) / (((a - r.Position).Magnitude * 1.25 * ways / 20 + 10) / 60), pay
end
-- Which NPC should we visit?  1) hand in finished quests  2) accept the best available kill quest.
local function questErrand()
	if not (CFG.AutoQuests and CFG.QuestTalk) then return nil end
	local now, lvl = os.clock(), lp:GetAttribute("Level") or 1
	local open = 0
	local handId, handGiver, handRate = nil, nil, 0
	for id, st in pairs(QuestState.quests) do
		-- the game marks a finished quest "ready" (objectives met, reward waiting at the giver)
		if st.state == "ready" or st.state == "active" then
			local d = QuestData[id]
			if st.state == "active" then -- in stage mode only quests about this stage take a slot (old ones about other places do not)
				local mine = not M.wolfOn() or (M.stage.quests and M.stage.quests[id]) or false
				for _, ob in ipairs(d and d.objectives or {}) do if ob.kind == "kill" and M.WOLVES[ob.mob] then mine = true end end
				if mine then open += 1 end
			end
			local done = d ~= nil and st.state == "ready"
			if st.state == "active" and d then
				done = true
				for i, ob in ipairs(d.objectives or {}) do
					if ((st.counts and st.counts[i]) or 0) < (ob.count or 1) then done = false end
				end
			end
			if done and d.giver and M.npcPos(d.giver) and (lastTalk[d.giver] or 0) < now - 45 and not (M.stayGiver and d.giver ~= M.stayGiver and now < M.stayUntil) then
				-- the best-paying walk first; 150 XP for a two-minute walk waits until we are near (12 minutes at 240 XP/min went into those)
				local rate = M.tripRate(d, st, 2)
				if (not M.wolfOn() or rate >= M.tripMin() or d.main) and rate + 1 > handRate then handId, handGiver, handRate = id, d.giver, rate + 1 end
			end
			if not done and st.state == "active" and d and (M.stepTries[id] or 0) < 4 then
				local who, what = M.easyStep(id, d, st)
				if who and M.npcPos(who) and (lastTalk[who] or 0) < now - 20 then
					M.stepTries[id] = (M.stepTries[id] or 0) + 1
					return who, what
				end
			end
		end
	end
	if handId then return handGiver, "hand in " .. handId end
	if open >= CFG.MaxOpenQuests + (M.wolfOn() and 9 or 0) then return nil end -- room for the wolf quests next to old ones
	local best, bestScore, bestId
	for id, st in pairs(QuestState.quests) do
		local d = QuestData[id]
		if st.state == "available" and d and d.giver and M.npcPos(d.giver) and (d.minLevel or 1) <= lvl
			and (lastTalk[d.giver] or 0) < now - 120 then
			local ok = #(d.objectives or {}) > 0
			local easy = ok and (M.stepTries[id] or 0) < 4
			for i, ob in ipairs(d.objectives or {}) do
				if not M.easyKind(ob, st.counts and st.counts[i]) then easy = false end
			end
			for _, ob in ipairs(d.objectives or {}) do
				if not easy and not CFG.QuestKinds[ob.kind] and not (M.wolfOn() and M.stage.quests and M.stage.quests[id]) then ok = false end
				if ob.kind == "kill" then
					local md = MobData[ob.mob]
					if M.wolfOn() and not M.WOLVES[ob.mob] then ok = false end -- no long walks for quests about other mobs
					local hm = lp.Character and lp.Character:FindFirstChildOfClass("Humanoid")
					if md and M.wolfOn() and M.tooRisky(ob.mob, md, hm and hm.MaxHealth or 100) then ok = false end
					-- same rules as target picking: no aggressive mobs below PassiveUntil, nothing that can burst us down, nothing far above our level
					if not md or (md.aggressive and lvl < M.passiveUntil()) or (md.level or 1) > lvl + CFG.MaxLevelAbove
						or maxHit(md) * DMG_SCALE * CFG.SurvivalHits > (lp.Character and lp.Character:FindFirstChildOfClass("Humanoid") and lp.Character.Humanoid.MaxHealth or 100) then
						ok = false
					end
				end
			end
			if ok then
				-- what the game would really pay at OUR level (the numbers in the data are base values): skip the small ones
				local rate, pay = M.tripRate(d, st, 2)
				pay = pay or d.reward or {}
				if M.wolfOn() and not easy and rate < M.tripMin() then ok = false end
				local pct = (pay.xp or 0) / math.max(tonumber(lp:GetAttribute("XPToNext")) or 1, 1) * 100
				if pct < CFG.QuestMinPct and (pay.col or 0) < CFG.QuestMinCol then ok = false end
				local sc = ((pay.xp or 0) * 0.5 + (pay.col or 0))
				if easy and not M.easyWorth(d, pay.xp or 0) then ok = false end
				if not ok then sc = 0 end
				if ok and M.stayGiver == d.giver and now < M.stayUntil then sc += 1e6 end -- we are standing in front of this one
				if ok and (not bestScore or sc > bestScore) then best, bestScore, bestId = d.giver, sc, id end
			end
		end
	end
	if best then return best, "accept " .. bestId end
	return nil
end

-- ───────────────────────── skills (1) ─────────────────────────
local SkillData = require(Shared:WaitForChild("SkillData"))
M.skillNext = 0
M.kt = { skill = { s = 0, n = 0 }, plain = { s = 0, n = 0 } } -- seconds per 100 mob-HP, with / without skills
stats.kt = M.kt

M.skillReady = {}
function M.skillSlot()
	local hb = lp:GetAttribute("Hotbar")
	if type(hb) ~= "string" then return nil end
	local i, first, fid = 0, nil, nil
	for entry in (hb .. ","):gmatch("(.-),") do
		i += 1
		local kind, id = entry:match("^(%w+):(.+)$")
		if kind == "skill" and id and Config.Keys.Hotbar[i] then
			if not first then first, fid = i, id end
			if (M.skillReady[id] or 0) <= os.clock() then return i, id end -- a second skill (level 10) is used in turn
		end
	end
	return first, fid
end

function M.useSkill()
	if not CFG.UseSkills then return false end
	local now = os.clock()
	if now < M.skillNext then return false end
	local slot, id = M.skillSlot()
	if not (slot and Config.Keys.Hotbar[slot]) then return false end
	local def = SkillData[id]
	local cd = (def and def.cooldown) or 4
	local bonus = tonumber(lp:GetAttribute("CooldownBonus")) or 0
	tap(Config.Keys.Hotbar[slot], 0.06)
	M.lastSkillAt = now
	M.skillReady[id] = now + cd * (1 - bonus / 100) + 0.5
	local _, nid = M.skillSlot()
	M.skillNext = math.max(nid and M.skillReady[nid] or 0, now + 1.8) -- not both at once: plain swings and parries in between
	stats.skills += 1
	return true
end

-- record how long a kill took (from the first swing) and, in A/B mode, keep whichever style kills faster
function M.recordKill(maxHp)
	local t0 = M.engagedAt
	M.engagedAt = nil
	if not t0 then return end
	local hp = math.max(maxHp or 100, 1)
	local per100 = (os.clock() - t0) / (hp / 100)
	local b = CFG.UseSkills and M.kt.skill or M.kt.plain
	b.s += per100
	b.n += 1
	if CFG.ABSkills then
		if M.kt.skill.n >= 8 and M.kt.plain.n >= 8 then
			local sk, pl = M.kt.skill.s / M.kt.skill.n, M.kt.plain.s / M.kt.plain.n
			CFG.UseSkills = sk < pl
			CFG.ABSkills = false
			T(("skills A/B done: with %.1fs vs without %.1fs per 100HP -> skills %s"):format(sk, pl, CFG.UseSkills and "ON" or "OFF"))
		else
			CFG.UseSkills = ((M.kt.skill.n + M.kt.plain.n) // 4) % 2 == 0
		end
	end
end

-- ───────────────────────── daily tasks (4) ─────────────────────────
local DailyEvent = Remotes:WaitForChild("DailyEvent")
local DailyRequest = Remotes:WaitForChild("DailyRequest")
M.daily = nil
table.insert(conns, DailyEvent.OnClientEvent:Connect(function(kind, data)
	if type(data) == "table" and kind ~= "JoinGroup" then M.daily = data end
end))

-- MobIds that the taken-but-unfinished daily kill tasks ask for
function M.dailyMobs()
	local set = {}
	for _, o in ipairs(M.daily and M.daily.offers or {}) do
		if o.taken and not o.claimed and (o.have or 0) < (o.count or 1) then
			local lbl = (o.label or ""):lower()
			for id, def in pairs(MobData) do
				if def.name and not def.boss and lbl:find(def.name:lower(), 1, true) then set[id] = true end
			end
		end
	end
	return set
end

-- Tasks can only be TAKEN / CLAIMED at a quest board ("Take contracts at any quest board"), so this is an errand:
-- ask the server for the state (works from anywhere), and only walk to the board when there is something to do.
M.nextDaily, M.nextDailyCheck = 0, 0

function M.boardPos()
	local b = game:GetService("CollectionService"):GetTagged("DailyBoard")[1]
	if not b then return nil end
	return b:IsA("Model") and b:GetPivot().Position or (b:IsA("BasePart") and b.Position or nil)
end

function M.dailyPlan()
	DailyRequest:FireServer("State")
	task.wait(1.2)
	local st = M.daily
	if not st then return {}, {} end
	local claims, takes, order = {}, {}, {}
	for i, o in ipairs(st.offers or {}) do
		if o.taken and not o.claimed and (o.have or 0) >= (o.count or 1) then claims[#claims + 1] = i end
		local lbl = (o.label or ""):lower()
		if not o.taken and lbl:find("defeated", 1, true) then
			local pri = lbl:find("monsters defeated", 1, true) and 0 or (lbl:find("boar", 1, true) and 1 or 2)
			order[#order + 1] = { i = i, pri = pri, c = o.count or 99 }
		end
	end
	table.sort(order, function(a, b) if a.pri ~= b.pri then return a.pri < b.pri end return a.c < b.c end)
	local slots = (st.perDay or 3) - (st.taken or 0)
	for _, e in ipairs(order) do
		if #takes < slots then takes[#takes + 1] = e.i end
	end
	return claims, takes
end

function M.dailyErrand()
	if not CFG.AutoDaily or os.clock() < M.nextDaily or os.clock() < M.nextDailyCheck or not M.boardPos() then return nil end
	M.nextDailyCheck = os.clock() + 120
	local claims, takes = M.dailyPlan()
	if #claims == 0 and #takes == 0 then M.nextDaily = os.clock() + 600 return nil end
	return "board", ("daily: %d to claim, %d to take"):format(#claims, #takes)
end

-- Assumes we are standing at the board.
function M.dailyAtBoard()
	M.daily = nil
	tap(Config.Keys.Interact, 0.08)
	local t0 = os.clock()
	repeat task.wait(0.2) until M.daily or os.clock() - t0 > 3
	local claims, takes = M.dailyPlan()
	for _, i in ipairs(claims) do
		DailyRequest:FireServer("Claim", i)
		stats.dailyClaimed += 1
		task.wait(1)
	end
	for _, i in ipairs(takes) do
		DailyRequest:FireServer("Take", i)
		stats.dailyTaken += 1
		task.wait(1)
	end
	DailyRequest:FireServer("State")
	task.wait(1.2)
	T(("daily: now %s of %s taken"):format(tostring(M.daily and M.daily.taken), tostring(M.daily and M.daily.perDay)))
end

-- ───────────────────────── shop (3) ─────────────────────────
local InventoryRequest = Remotes:WaitForChild("InventoryRequest")
local InventoryEvent = Remotes:WaitForChild("InventoryEvent")
local InventoryState = require(lp.PlayerScripts:WaitForChild("InventoryState"))
-- wear the strongest weapon of our kind that the level allows (quests hand out better swords than the shop sells)
function M.wearBest()
	local worn = Items[lp:GetAttribute("WeaponId")]
	if not (CFG.AutoWeapon and worn) or os.clock() < (M.nextBest or 0) then return end
	M.nextBest = os.clock() + 20
	local lvl, best, bp = lp:GetAttribute("Level") or 1, nil, worn.power or 0
	for _, e in ipairs(InventoryState.items) do
		local it = Items[e.id]
		if it and it.kind == "Weapon" and it.weaponType == worn.weaponType and (it.level or 1) <= lvl and (it.power or 0) > bp
			and (e.durability == nil or e.durability > 40) then best, bp = e, it.power end
	end
	if best then
		InventoryRequest:FireServer("Equip", best.uid)
		task.wait(1.2)
		T("better weapon: " .. best.id .. " -> wearing " .. tostring(lp:GetAttribute("WeaponId")))
	end
end
local NPCData = require(Shared:WaitForChild("NPCData"))
M.shopOpen, M.nextShop = nil, 0
table.insert(conns, InventoryEvent.OnClientEvent:Connect(function(kind, v)
	if kind == "OpenShop" and type(v) == "string" then
		M.shopOpen = v
		T("shop opened: " .. v)
	end
end))

function M.heldUids()
	local held = {}
	for _, uid in pairs(InventoryState.equipment or {}) do held[uid] = true end
	local hb = lp:GetAttribute("Hotbar")
	if type(hb) == "string" then
		for entry in (hb .. ","):gmatch("(.-),") do
			local _, uid = entry:match("^(%w+):([^:]*)")
			if uid and uid ~= "" then held[uid] = true end
		end
	end
	-- the game puts fish on free hotbar slots by itself: 99 Mudskippers were never sold because of that
	for _, e in ipairs(InventoryState.items) do
		if e.uid and held[e.uid] and Items[e.id] and Items[e.id].kind == "Material" then held[e.uid] = nil end
	end
	return held
end

-- items some open quest still asks for (never sell those)
function M.neededItems()
	local need = {}
	for id, st in pairs(QuestState.quests) do
		if st.state == "active" or st.state == "available" or st.state == "ready" then
			for _, ob in ipairs(QuestData[id] and QuestData[id].objectives or {}) do
				if ob.item then need[ob.item] = true end
			end
		end
	end
	return need
end

-- Healing Crystal: 375 HP at once (more than our whole bar), 450 Col.  Same request as "Use" in the bag.  Against the boss below
-- 45 % (its biggest hit is 90), elsewhere only when death is close.
M.crystalsUsed = 0
function M.crystal(frac)
	if frac <= 0 or frac >= (M.bossMode and 0.45 or 0.2) or os.clock() < (M.crystalAt or 0) then return false end
	if lp:GetAttribute("AntiCrystalSince") ~= nil then return false end
	local e = M.findItem("HealingCrystal")
	if not e then return false end
	M.crystalAt = os.clock() + 3 -- seven requests in 8 s right after a good one did nothing: it is no way to outlast a beating
	M.crystalsUsed += 1
	T(("healing crystal at %d%% HP"):format(frac * 100))
	game:GetService("ReplicatedStorage").Remotes.InventoryRequest:FireServer("Use", e.uid)
	return false
end
function M.findItem(id)
	for _, e in ipairs(InventoryState.items) do if e.id == id then return e end end
	return nil
end

-- What the bot is willing to sell: plain materials (never "Memory*" items, never quest items), and spare weapons if asked.
function M.sellList()
	local out, held, need, keptWeapon = {}, M.heldUids(), M.neededItems(), {}
	for _, e in ipairs(InventoryState.items) do
		local it = Items[e.id]
		if it and e.uid and (it.sell or 0) > 0 and not held[e.uid] and not need[e.id] then
			if it.kind == "Material" and CFG.SellMaterials and e.id:sub(1, 6) ~= "Memory" then
				out[#out + 1] = e
			elseif it.kind == "Weapon" and CFG.SellSpareWeapons then
				if keptWeapon[e.id] then out[#out + 1] = e else keptWeapon[e.id] = true end -- keep one of each
			end
		end
	end
	return out
end

function M.sellValue()
	local v = 0
	for _, e in ipairs(M.sellList()) do v += (Items[e.id].sell or 0) * (e.count or 1) end
	return v
end

function M.weaponPower()
	local it = Items[lp:GetAttribute("WeaponId")]
	return it and it.power or 0
end

function M.shopNpc(shopId)
	return M.nearestNpc(function(d) return d.shop == shopId end)
end

-- armor: the leather set (Head / Body / Legs) from the tailor, worn as soon as it is owned
M.ARMOR = { "LeatherCap", "LeatherCoat", "LeatherPants" }
function M.armorStatus()
	local out, col = { equip = {}, buy = {} }, lp:GetAttribute("Col") or 0
	for _, id in ipairs(M.ARMOR) do
		local it = Items[id]
		if it and it.slot then
			local worn = InventoryState.equipment and InventoryState.equipment[it.slot]
			if not worn then
				local own = M.findItem(id)
				if own then
					out.equip[#out.equip + 1] = own
				elseif col - (it.price or 0) >= CFG.ArmorReserve then
					out.buy[#out.buy + 1] = { id = id, price = it.price }
					col -= it.price
				end
			end
		end
	end
	return out
end

M.nextEquip = 0
function M.equipOwnedArmor() -- no shop needed for pieces we already own
	if not CFG.AutoArmor or os.clock() < M.nextEquip then return end
	M.nextEquip = os.clock() + 20
	for _, e in ipairs(M.armorStatus().equip) do
		InventoryRequest:FireServer("Equip", e.uid)
		T("equip armor: " .. tostring(e.id))
		task.wait(1)
	end
end

-- ───────── weapon upkeep ─────────
-- A weapon at 0 durability does 30% damage (SmithConfig.BrokenPower) and only a smith mends it: ceil(missing / 2) Col.
M.nextRepair = 0
function M.wear()
	local d, m = tonumber(lp:GetAttribute("WeaponDurability")), tonumber(lp:GetAttribute("WeaponMaxDurability"))
	if not (d and m and m > 0) then return 1, 0 end
	return d / m, math.max(1, math.ceil((m - d) * 0.5))
end
function M.smithNpc()
	return M.nearestNpc(function(d) return d.smith end)
end
-- standing next to the smith: open the window, mend the worn weapon, check that the durability really went up
function M.repairTrip(npc)
	local uid = InventoryState.equipment and InventoryState.equipment.Weapon
	if not uid then T("repair: no weapon worn") return false end
	local opened, result
	local con = Remotes.SmithEvent.OnClientEvent:Connect(function(k, v)
		if k == "Open" then opened = true elseif k == "Result" then result = v end
	end)
	local t0
	for _ = 1, 3 do -- a waiting quest comes first and ends the conversation: talk again until the smith's window opens
		converse(npc, { "repair", "mend" }, function() return opened end)
		t0 = os.clock()
		repeat task.wait(0.2) until opened or os.clock() - t0 > 2
		if opened then break end
	end
	local d0, c0 = lp:GetAttribute("WeaponDurability") or 0, lp:GetAttribute("Col") or 0
	if opened then
		Remotes.SmithRequest:FireServer("Repair", uid)
		t0 = os.clock()
		repeat task.wait(0.2) until (lp:GetAttribute("WeaponDurability") or 0) > d0 or os.clock() - t0 > 4
	end
	con:Disconnect()
	local d1 = lp:GetAttribute("WeaponDurability") or 0
	T(("repair: window %s, durability %d -> %d, Col %d -> %d %s"):format(opened and "opened" or "did NOT open", d0, d1, c0, lp:GetAttribute("Col") or 0, result and tostring(result.text) or ""))
	if d1 > d0 then stats.repairs = (stats.repairs or 0) + 1 end
	return d1 > d0
end
-- broken and no Col for the smith: a whole weak weapon beats a broken good one
function M.spareWeapon()
	local best, bp
	for _, e in ipairs(InventoryState.items) do
		local it = Items[e.id]
		if it and it.kind == "Weapon" and (e.durability or 1) > 0 and (not bp or (it.power or 0) > bp) then best, bp = e, it.power or 0 end
	end
	if best then InventoryRequest:FireServer("Equip", best.uid) T("weapon broken, no Col to mend it: using " .. best.id) end
	return best ~= nil
end

function M.shopErrand()
	if CFG.AutoRepair and os.clock() >= M.nextRepair then
		local left, cost = M.wear()
		if left < CFG.RepairBelow then
			M.nextRepair = os.clock() + 180
			local smith = M.smithNpc()
			if smith and (lp:GetAttribute("Col") or 0) >= cost then
				M.repairDue = true
				return smith, ("repair: weapon at %d%%, %d Col"):format(left * 100, cost)
			elseif left <= 0 then
				M.spareWeapon()
			end
		end
	end
	if not CFG.AutoShop then return nil end
	pcall(M.equipOwnedArmor)
	if os.clock() < M.nextShop then return nil end
	local sell, col = M.sellValue(), lp:GetAttribute("Col") or 0
	if CFG.AutoArmor and not (CFG.BuyIronSword and not M.findItem("IronSword") and M.weaponPower() < 1.15 and col + sell >= 400) then
		local st = M.armorStatus()
		local tailor = #st.buy > 0 and M.shopNpc("Tailor")
		if tailor then return tailor, ("armor: %d piece(s) to buy"):format(#st.buy) end
	end
	local wantSword = CFG.BuyIronSword and not M.findItem("IronSword") and M.weaponPower() < 1.15 and col + sell >= 400
	local r = myRoot()
	local hp0 = homePos()
	local awayFromTown = M.wolfOn() or r and hp0 and (r.Position - hp0).Magnitude > 300
	if sell < (awayFromTown and math.max(CFG.SellThreshold, 200) or CFG.SellThreshold) and not wantSword then return nil end -- not a long walk for a few Col
	local npc = M.shopNpc("Weapons")
	if not npc then return nil end
	return npc, ("shop: %d Col of goods%s"):format(sell, wantSword and " + sword" or "")
end

local SHOPWORDS = { "ware", "shop", "trade", "browse", "buy", "goods", "look at", "see what" }
-- Assumes we are standing next to the shopkeeper.  Sells first (verifying the first sale really paid out), then buys.
M.inFight = inFight
-- buy one item from a shopkeeper we are standing next to; true when it is in the bag
function M.buyItem(npcId, id)
	M.shopOpen = nil
	converse(npcId, SHOPWORDS, function() return M.shopOpen ~= nil end)
	local t0 = os.clock()
	repeat task.wait(0.2) until M.shopOpen or os.clock() - t0 > 2.5
	if not M.shopOpen then T("shop: window did not open") return false end
	for _ = 1, 2 do
		InventoryRequest:FireServer("Buy", M.shopOpen, id)
		task.wait(1.6)
		if M.findItem(id) then T("shop: bought " .. id) return true end
	end
	return false
end
function M.runShop(npcId)
	M.shopOpen = nil
	converse(npcId, SHOPWORDS, function() return M.shopOpen ~= nil end)
	local t0 = os.clock()
	repeat task.wait(0.2) until M.shopOpen or os.clock() - t0 > 2.5
	local shop = M.shopOpen
	if not shop then T("shop: window did not open") return false end
	stats.shopTrips += 1

	-- buy the Iron Sword (verified by the item appearing), then put it in the weapon slot
	local function tryBuy()
		if not (CFG.BuyIronSword and not M.findItem("IronSword") and M.weaponPower() < 1.15) then return end
		if (lp:GetAttribute("Col") or 0) < 400 then return end
		for _ = 1, 2 do
			InventoryRequest:FireServer("Buy", shop, "IronSword")
			task.wait(1.6)
			local it = M.findItem("IronSword")
			if it then
				stats.bought += 1
				T("shop: bought Iron Sword")
				InventoryRequest:FireServer("Equip", it.uid)
				task.wait(1.5)
				T("weapon is now " .. tostring(lp:GetAttribute("WeaponId")))
				return
			end
		end
		T("shop: the purchase did not go through")
	end

	local function tryArmor()
		if not CFG.AutoArmor then return end
		local st = M.armorStatus()
		local ok, SD = pcall(function() return require(Shared:WaitForChild("ShopData")) end)
		local stock = ok and SD[shop] and SD[shop].stock or {}
		for _, w in ipairs(st.buy) do
			if table.find(stock, w.id) then
				for _ = 1, 2 do
					InventoryRequest:FireServer("Buy", shop, w.id)
					task.wait(1.6)
					local it = M.findItem(w.id)
					if it then stats.bought += 1 T("shop: bought " .. w.id) st.equip[#st.equip + 1] = it break end
				end
			end
		end
		for _, e in ipairs(st.equip) do
			InventoryRequest:FireServer("Equip", e.uid)
			task.wait(1.2)
			T("equipped " .. tostring(e.id))
		end
	end

	tryBuy() -- already affordable: buy first
	tryArmor()
	local col0 = lp:GetAttribute("Col") or 0
	local list = M.sellList()
	for i, e in ipairs(list) do
		if (e.count or 1) > 1 then
			InventoryRequest:FireServer("Sell", shop, e.uid, "All")
		else
			InventoryRequest:FireServer("Sell", shop, e.uid)
		end
		stats.sold += 1
		task.wait(0.4)
		if i == 1 then -- verify the first sale: Col must rise or nothing else is sent blindly
			local t1 = os.clock()
			repeat task.wait(0.2) until (lp:GetAttribute("Col") or 0) > col0 or os.clock() - t1 > 2
			if (lp:GetAttribute("Col") or 0) <= col0 then
				T("shop: first sale did not pay out - stopping so nothing is sent blindly")
				break
			end
		end
	end
	task.wait(0.8)
	T(("shop: Col %d -> %d"):format(col0, lp:GetAttribute("Col") or 0))
	tryBuy() -- the sales may have made it affordable
	tryArmor()
	return true
end

-- ───────────────────────── glide, travel, ESP (the video's "safe travel" and "world ESP") ─────────────────────────
-- Glide: the movement hook above adds a horizontal velocity of GlideSpeed to normal walking.  It is physics, not a
-- teleport, and stays under the server's own sprint ceiling (~26 st/s). If the server ever pulls us back (ServerMove) 3 times
-- in 20 s, glide switches itself off.
table.insert(conns, Remotes:WaitForChild("ServerMove").OnClientEvent:Connect(function()
	stats.corrections += 1
	M.corr = M.corr or {}
	local now = os.clock()
	M.corr[#M.corr + 1] = now
	while #M.corr > 0 and now - M.corr[1] > 20 do table.remove(M.corr, 1) end
	if CFG.Glide and #M.corr >= 3 then
		CFG.Glide = false
		T("glide switched off: the server corrected our movement")
		warn("[LSA] Glide switched OFF - server corrected movement 3 times")
	end
end))

M.places = {
	{ name = "Home (town spawn)", pos = function() return homePos() end },
	{ name = "Quest board", pos = function() return M.boardPos() end },
	{ name = "Blacksmith", pos = function() local m = npcModel("Blacksmith") return m and m:GetPivot().Position end },
	{ name = "North gate (Odo)", pos = function() return Vector3.new(-12, 3, -215) end },
	{ name = "Campfire 1", pos = function() return Vector3.new(-15, 3, -150) end },
	{ name = "Campfire 2", pos = function() return Vector3.new(447, 3, -575) end },
	{ name = "Labyrinth entrance", pos = function() return Vector3.new(0, 60, -1880) end },
	{ name = "Boss door (floor 1)", pos = function() return Vector3.new(0, 49, -2157) end },
}

function M.goTo(name)
	for _, p in ipairs(M.places) do
		if p.name == name then
			local pos = p.pos()
			if not pos then T("travel: no position for " .. name) return false end
			CFG.AutoFarm = false -- travelling is its own job
			M.parkUntil = nil
			M.travelGoal = { name = name, pos = pos, radius = 10, deadline = os.clock() + 400 }
			T("travel: gliding to " .. name)
			return true
		end
	end
	return false
end

-- World ESP: name, level, distance and a health bar over every mob in range (a plain overlay, nothing is sent anywhere)
M.esp = { items = {}, gui = nil }
function M.espBuild()
	if M.esp.gui then return end
	local parent = (gethui and gethui()) or game:GetService("CoreGui")
	local gui = Instance.new("ScreenGui")
	gui.Name = "LSA_ESP"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 40
	gui.Parent = parent
	M.esp.gui = gui
	for i = 1, 40 do
		local f = Instance.new("Frame")
		f.BackgroundTransparency = 1
		f.Size = UDim2.fromOffset(140, 34)
		f.AnchorPoint = Vector2.new(0.5, 1)
		f.Visible = false
		f.Parent = gui
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Size = UDim2.new(1, 0, 0, 18)
		label.Font = Enum.Font.GothamSemibold
		label.TextSize = 13
		label.TextStrokeTransparency = 0.4
		label.Text = ""
		label.Parent = f
		local bg = Instance.new("Frame")
		bg.Position = UDim2.fromOffset(20, 21)
		bg.Size = UDim2.fromOffset(100, 6)
		bg.BackgroundColor3 = Color3.fromRGB(20, 20, 24)
		bg.BorderSizePixel = 0
		bg.Parent = f
		local fill = Instance.new("Frame")
		fill.Size = UDim2.fromScale(1, 1)
		fill.BorderSizePixel = 0
		fill.Parent = bg
		M.esp.items[i] = { frame = f, label = label, fill = fill }
	end
end

table.insert(conns, game:GetService("RunService").RenderStepped:Connect(function()
	local E = M.esp
	if not CFG.ESP then
		if E.gui and E.gui.Enabled then E.gui.Enabled = false end
		return
	end
	if not E.gui then M.espBuild() end
	E.gui.Enabled = true
	local cam = workspace.CurrentCamera
	local root = myRoot()
	if not (cam and root) then return end
	local list = {}
	for _, h in ipairs(MobState.handles()) do
		local p = MobState.cframeOf(h).Position
		local d = (p - root.Position).Magnitude
		if d <= CFG.ESPRange then list[#list + 1] = { h = h, p = p, d = d } end
	end
	table.sort(list, function(a, b) return a.d < b.d end)
	for i, it in ipairs(E.items) do
		local e = list[i]
		if not e then
			it.frame.Visible = false
		else
			local def = MobData[e.h:GetAttribute("MobId")]
			local _, size = MobState.bodyOf(e.h)
			local top = e.p + Vector3.new(0, ((size and size.Y) or 4) / 2 + 1, 0)
			local sp, on = cam:WorldToViewportPoint(top)
			if on and sp.Z > 0 then
				local hp, mx = e.h:GetAttribute("Health") or 1, math.max(e.h:GetAttribute("MaxHealth") or 1, 1)
				local color = (def and def.boss) and Color3.fromRGB(190, 110, 255) or ((def and def.aggressive) and Color3.fromRGB(255, 90, 80) or Color3.fromRGB(120, 230, 140))
				it.label.TextColor3 = color
				it.label.Text = ("%s  Lv%s  %dm"):format(tostring(e.h:GetAttribute("DisplayName") or e.h:GetAttribute("MobId")), tostring(e.h:GetAttribute("Level") or "?"), e.d)
				it.fill.Size = UDim2.fromScale(math.clamp(hp / mx, 0, 1), 1)
				it.fill.BackgroundColor3 = color
				it.frame.Position = UDim2.fromOffset(sp.X, sp.Y)
				it.frame.Visible = true
			else
				it.frame.Visible = false
			end
		end
	end
end))

local state = "hunt"
local nextErrandCheck, errandNpc, errandSince = 0, nil, 0
local function setState(st, why)
	if state ~= st then
		state = st
		stats.state = st
		T(("state -> %s (%s)"):format(st, why or ""))
	end
end

-- Only the engine calls this (death, lives floor).  It tells the UI to repaint its switch; the UI never pushes
-- state back on its own, so it can never fight a click.
local function farmOff(why)
	CFG.AutoFarm = false
	moveDir, current = nil, nil
	getgenv().LSA_FarmDirty = true
	T("farm off: " .. tostring(why))
	warn("[LSA] Auto Farm switched OFF - " .. tostring(why))
end

-- The game's reset button starts a 30 s "Back to town" countdown (UnstuckRequest "Start"). It costs nothing, so it is the
-- reliable way home when the route is long or blocked.
M.lastToTown = 0
function M.toTown()
	local ch = lp.Character
	if ch and typeof(ch:GetAttribute("UnstuckUntil")) == "number" then return end -- already counting down
	if os.clock() - M.lastToTown < 40 then return end                          -- one request per attempt, never a stream of them
	M.lastToTown = os.clock()
	Remotes:WaitForChild("UnstuckRequest"):FireServer("Start")
	T("unstuck: back to town in ~30s")
end

-- Heading home when nothing is attacking us: the game's countdown when it is a long way, walking otherwise.
-- If the countdown does not start within 4 s (the server can refuse it), remember that and walk instead.
function M.homeward(root, hum, home, far)
	local counting = lp.Character and typeof(lp.Character:GetAttribute("UnstuckUntil")) == "number"
	if counting then moveDir = nil return end
	local blocked = M.townFailed and os.clock() < M.townFailed
	if far > 140 and not blocked and os.clock() - M.lastToTown > 45 then
		moveDir = nil
		M.toTown()
		task.delay(4, function()
			if not (lp.Character and typeof(lp.Character:GetAttribute("UnstuckUntil")) == "number") then
				M.townFailed = os.clock() + 300
				T("unstuck did not start - walking home instead")
			end
		end)
		return
	end
	walkTo(hum, root, home, "home")
end

local function hookDeath(char)
	local h = char:WaitForChild("Humanoid", 5)
	if not h then return end
	table.insert(conns, h.Died:Connect(function()
		stats.deaths += 1
		local kid = lastHit and lastHit:GetAttribute("MobId") or M.curId
		if kid then M.typeOff[kid] = os.clock() + 3600 T("killed by " .. kid .. ": leaving that kind alone for an hour") end
		farmOff("character died")
	end))
end
if lp.Character then task.spawn(hookDeath, lp.Character) end
table.insert(conns, lp.CharacterAdded:Connect(hookDeath))

M.wasOn = CFG.AutoFarm -- so that merely loading the script is not mistaken for 'farming just stopped'
local function farmLoop()
	local nextHeal, nextClick = 0, 0
	while running do
		task.wait(0.1)
		stats.ticks = (stats.ticks or 0) + 1
		stats.id = getthreadidentity and getthreadidentity() or "n/a"
		-- transition detection: farming just switched off while away from home -> park safely
		if CFG.AutoFarm ~= M.wasOn then
			M.wasOn = CFG.AutoFarm
			if not CFG.AutoFarm then
				local r0 = myRoot()
				local h0 = homePos()
				if r0 and h0 and not M.travelGoal and (r0.Position - h0).Magnitude > 25 then M.parkUntil = os.clock() + 180 T("parking: farming stopped away from home") end
			else
				M.parkUntil = nil
			end
		end
		if not CFG.AutoFarm and CFG.DefendOnly and not M.travelGoal then
			local rd, hd = myRoot()
			if rd and hd and hd.Health > 0 then
				stats.state = "defend"
				M.anchor = M.anchor or rd.Position
				ensureWeapon(false, true) -- keep the weapon drawn without swinging it
				local quiet = os.clock() - math.max(lastPress, M.lastDodgeAt or 0) > 1.5 and not inFight()
				if quiet and (rd.Position - M.anchor).Magnitude > 5 then
					fleeUntil = os.clock() + 0.5 -- a dodge moved us: walk back to the spot we were told to hold
					walkTo(hd, rd, M.anchor, "anchor")
				elseif quiet then
					moveDir = nil
				end
				continue
			end
		elseif not CFG.DefendOnly then
			M.anchor = nil
		end
		if not CFG.AutoFarm and M.travelGoal then
			local r2, h2 = myRoot()
			if r2 and h2 and h2.Health > 0 then
				stats.state = "travel"
				local g = M.travelGoal
				local flat = Vector3.new(r2.Position.X - g.pos.X, 0, r2.Position.Z - g.pos.Z).Magnitude
				local reach = g.npc and M.talkReach(g.pos, g.radius) or g.radius
				if flat <= reach or os.clock() > g.deadline then
					M.travelOk = flat <= reach
					T((M.travelOk and "travel: arrived at " or "travel: TIMED OUT on the way to ") .. g.name)
					M.travelGoal, moveDir = nil, nil
				elseif h2.Health / h2.MaxHealth < 0.5 then
					T("travel: hurt on the way, cancelled")
					M.travelGoal, moveDir = nil, nil
					M.parkUntil = os.clock() + 180
				else
					fleeUntil = os.clock() + 0.5
					if g.npc then local m = npcModel(g.npc) if m then g.pos = m:GetPivot().Position end end -- villagers wander
					local tkey = "travel:" .. g.name
					if walkTo(h2, r2, g.pos, tkey) == false and (M.noRoute[tkey] or 0) > os.clock() then
						M.noRoute[tkey], M.travelOk, M.travelGoal, moveDir = nil, false, nil, nil
					end
				end
				continue
			end
		end
		if not CFG.AutoFarm then
			local r1, h1 = myRoot()
			if M.parkUntil and os.clock() < M.parkUntil and r1 and h1 and h1.Health > 0 then
				stats.state = "parking"
				local home = homePos()
				local far = home and (r1.Position - home).Magnitude or 0
				if far <= 15 then
					M.parkUntil = nil
					moveDir = nil
					T("parked at home")
				else
					fleeUntil = os.clock() + 0.5 -- lets the movement hook run while farming is off
					if inFight() then
						-- being attacked: run away from the nearest hostile
						local nearest, nd = nil, 1e9
						for _, o in ipairs(MobState.handles()) do
							if o:GetAttribute("Dead") ~= true then
								local d2 = MobData[o:GetAttribute("MobId")]
								if d2 and d2.aggressive or o == current then
									local dd = (MobState.cframeOf(o).Position - r1.Position).Magnitude
									if dd < nd then nearest, nd = o, dd end
								end
							end
						end
						local threat = nearest and MobState.cframeOf(nearest).Position
						if threat and nd < 60 then
							local away = Vector3.new(r1.Position.X - threat.X, 0, r1.Position.Z - threat.Z)
							if away.Magnitude > 0.1 then moveDir = away.Unit end
						end
					else
						M.homeward(r1, h1, home, far)
					end
				end
				continue
			end
			if os.clock() >= fleeUntil then moveDir = nil end
			state, current = "hunt", nil
			stats.state = "idle"
			continue
		end
		local root, hum = myRoot()
		if not (root and hum) or hum.Health <= 0 then moveDir = nil continue end
		if (tonumber(lp:GetAttribute("Lives")) or 3) <= CFG.MinLives then
			farmOff("lives are at the safety floor")
			continue
		end

		local frac = hum.Health / hum.MaxHealth
		-- survival tools are not optional while the bot is running
		if not CFG.AutoDodge or not CFG.AutoParry then
			farmOff("Auto Dodge / Auto Parry are off - farming needs them")
			continue
		end
		-- burst detector: losing a big slice of HP in 3 s means the fight is lost, whatever the percentage says
		local nowC = os.clock()
		M.hpHist = M.hpHist or {}
		M.hpHist[#M.hpHist + 1] = { t = nowC, hp = hum.Health }
		while #M.hpHist > 0 and nowC - M.hpHist[1].t > 3 do table.remove(M.hpHist, 1) end
		local peak = 0
		for _, e in ipairs(M.hpHist) do if e.hp > peak then peak = e.hp end end
		local cornered = os.clock() < (M.cornerUntil or 0) and frac > 0.12 -- nowhere to run from a single attacker: hitting back is safer than only parrying
		if not cornered and state ~= "retreat" and state ~= "rest" and (peak - hum.Health) >= CFG.BurstFraction * hum.MaxHealth then
			stats.retreats += 1
			if M.curId and current then M.mobFail[M.curId] = (M.mobFail[M.curId] or 0) + 1 end -- a fight we had to run from counts against that mob type
			current = nil
			setState("retreat", ("burst: -%d HP in 3s"):format(peak - hum.Health))
			M.hpHist = {}
			continue
		end
		if not inFight() then M.wearBest() end
		if state == "hunt" then ensureWeapon() end
		if M.crystal(frac) then continue end
		-- (without a potion in the bag the quick-heal key could take a crystal: those are for emergencies only)
		if frac < (M.bossMode and 0.72 or CFG.HealHpFraction) and os.clock() >= nextHeal and M.findItem("HealingPotion") then
			tap(Config.Keys.QuickHeal, 0.05)
			nextHeal = os.clock() + (M.bossMode and 9 or 3)
		end

		if M.bossMode and state ~= "hunt" then setState("hunt", "boss mode") end
		if M.bossMode then
			if M.bossBack(root, frac) then stats.state, stats.target, current = "retreat", "backing off", nil continue end
			if current and current:GetAttribute("MobId") == M.bossMode.boss and M.bossAdd(root.Position) then current = nil end
		end
		if state == "hunt" then
			stats.state = "hunt"
			-- the game's fight mark outlives the last blow by 15 s and more; the walk to an NPC takes that long anyway, so with nothing
			-- near us we leave at once (it stood still 12-16 s after every kill)
			-- hurt is no reason to stay: HP comes back on the way (Mossbacks done at 65 % HP, and it went off to fight kobolds)
			if (frac >= CFG.RestBelow or frac >= 0.52 and not current and not M.pulling and not M.hot(root, hum.MaxHealth)) and (not inFight() or M.stayGiver and os.clock() < M.stayUntil or not current and not M.pulling and not M.hot(root, hum.MaxHealth)) and os.clock() >= nextErrandCheck then
				nextErrandCheck = os.clock() + 5
				local npc, why = questErrand()
				if npc then errandNpc, errandSince = npc, os.clock() M.errandId = why:match("(%w+)$") setState("quest", why) current = nil continue end
				local snpc, swhy = M.shopErrand()
				if snpc then errandNpc, errandSince = snpc, os.clock() setState("shop", swhy) current = nil continue end
				local dnpc, dwhy = M.dailyErrand()
				if dnpc then errandSince = os.clock() setState("board", dwhy) current = nil continue end
			end
			if frac < CFG.AbortHpFraction and not cornered then
				stats.retreats += 1
				if M.curId and current then M.mobFail[M.curId] = (M.mobFail[M.curId] or 0) + 1 end
				setState("retreat", ("hp %d%%"):format(frac * 100))
				current = nil
				continue
			end
			if frac < CFG.RestBelow and (not inFight() or not current and not M.pulling and not M.hot(root, hum.MaxHealth)) then setState("rest", ("hp %d%%"):format(frac * 100)) continue end

			local now = os.clock()
			local killsNow = tonumber(lp:GetAttribute("Kills")) or 0
			if M.lastKills and killsNow > M.lastKills then
				stats.kills += killsNow - M.lastKills
				if M.curId then
					M.mobWin[M.curId] = (M.mobWin[M.curId] or 0) + 1
					local took = os.clock() - (M.engagedAt or currentSince) -- from the first swing to the kill
					if took > 1 and took < 240 then M.ttk[M.curId] = M.ttk[M.curId] and (0.7 * M.ttk[M.curId] + 0.3 * took) or took end
				end
				M.recordKill(M.curHp or 100)
				current = nil
				M.lastKills = killsNow
				nextErrandCheck = 0 -- hand in / accept before the next mob is chosen
				continue
			end
			M.lastKills = killsNow
			if current and current.Parent and current:GetAttribute("Dead") == true then current = nil end
			if current and (not current.Parent or (blacklist[current] or 0) > now) then current = nil end
			if not current then
				local lvl = lp:GetAttribute("Level") or 1
				if M.wolfOn() and now - M.stage.t0 > (M.stageFor or 480) then M.stagePick("8 minutes measured") end
				if M.wolfOn() and M.stage.live and not M.pulling and not M.hot(root, hum.MaxHealth) then
					local go = M.scout(root, now)
					if go then
						stats.target = "going to where they live"
						if walkTo(hum, root, go, "scout") == false then M.scoutOff = now + 120 end
						continue
					end
				end
				local pulled
				if M.wolfOn() and M.stage.id ~= "Wolf" and (M.pulling or not M.hot(root, hum.MaxHealth)) then
					pulled = M.pullStep(root, hum, lvl)
					if pulled == "busy" then continue end
				end
				if M.wolfOn() and M.stage.id ~= "Wolf" and not pulled then
					if M.hot(root, hum.MaxHealth) then
						local bad
						current, bad = M.pickNear(root, hum.MaxHealth)
						if not current and bad then M.fleeUntil = now + 12 setState("retreat", "attacked by something we do not fight") continue end
						if not current then stats.target = "waiting for the fight to end" moveDir = nil continue end
					elseif M.dryAt and now - M.dryAt > (M.stage.live and 40 or 15) then
						current = pickTarget(root.Position, lvl, hum.MaxHealth) -- no single one to be had for 15 s
					end
				else
					current = pulled or pickTarget(root.Position, lvl, hum.MaxHealth)
				end
				if not current and wantedSet() and not next(CFG.OnlyMobs) and not M.wolfOn() then
					current = pickTarget(root.Position, lvl, hum.MaxHealth, true) -- quest mobs not around: fight something useful
				end
				-- wolves are there but none is safe to take (dire wolves in the pack), or none spawned: boars meanwhile.
				-- Every new pick asks for a wolf first, so it returns to them as soon as one stands apart.
				if not current and M.wolfOn() and M.stage.id == "Wolf" then
					local got = M.pullStep(root, hum, lvl)
					if got == "busy" then continue end
					current = got or nil
				end
				if M.wolfOn() and M.stage.live then
					M.wolfField = current and MobState.cframeOf(current).Position or M.liveField(M.stage) or M.wolfField
				end
				if not current and M.wolfOn() then
					local f = M.wolfField
					-- nothing to fight here for 20 s: go to the next best place instead of standing around (or hitting boars)
					if Vector3.new(f.X - root.Position.X, 0, f.Z - root.Position.Z).Magnitude <= 70 then
						M.noWolfSince = M.noWolfSince or now
						if now - M.noWolfSince > (M.stage.live and 45 or 20) then
							M.stage.off = now + 150
							M.stagePick("nothing to fight at " .. M.stage.id)
						end
					end
				elseif current then
					M.noWolfSince = nil
				end
				currentSince = now
				M.engagedAt = nil
				M.curHp = current and (current:GetAttribute("MaxHealth") or 100) or nil
				M.curId = current and current:GetAttribute("MobId") or nil
				M.curDist0 = current and (MobState.cframeOf(current).Position - root.Position).Magnitude or 0
				if current then T(("target %s d=%.0f"):format(tostring(current:GetAttribute("MobId")), (MobState.cframeOf(current).Position - root.Position).Magnitude)) end
			end
			if not current then
				stats.target = "none"
				local f = M.wolfField
				if M.wolfOn() and Vector3.new(f.X - root.Position.X, 0, f.Z - root.Position.Z).Magnitude > 25 then
					stats.target = "walking to " .. M.stage.id .. " field"
					walkTo(hum, root, f, "field " .. M.stage.id)
				else
					moveDir = nil
				end
				continue
			end
			-- the clock counts the fight, not the walk: the longer the way to the target, the more time it gets
			if not M.bossMode and now - currentSince > CFG.GiveUpAfter + (M.curDist0 or 0) / 12 then -- a boss takes ten minutes
				blacklist[current] = now + 60
				stats.giveups += 1
				if M.curId then M.mobFail[M.curId] = (M.mobFail[M.curId] or 0) + 1 end
				T("gave up on " .. tostring(current:GetAttribute("MobId")))
				current, moveDir = nil, nil
				continue
			end

			local pos = MobState.cframeOf(current).Position
			lastTargetPos = pos
			local flat = Vector3.new(pos.X - root.Position.X, 0, pos.Z - root.Position.Z)
			stats.target = ("%s d=%.1f need<=%.1f md=%s"):format(tostring(current:GetAttribute("MobId")), flat.Magnitude, MobState.reachOf(current) + CFG.StandOff, tostring(moveDir))
			if M.wolfOn() and M.stage.id ~= "Wolf" and flat.Magnitude > 22 and now - (M.pulledAt or 0) > 6 and (current:GetAttribute("Health") or 0) >= (current:GetAttribute("MaxHealth") or 0) and now - (M.aloneAt or 0) > 0.7 then
				M.aloneAt = now
				if now - (M.pullOkAt or 0) < 15 and not M.standsAlone(current) then
					T("no longer alone: " .. tostring(current:GetAttribute("MobId")))
					current, moveDir, M.noPull = nil, nil, 0
					continue
				end
			end
			-- mobs move while we walk: look again before getting close, and leave if stronger ones joined the target
			if M.curId == "Wolf" and flat.Magnitude > 22 and flat.Magnitude < 90 then
				local n, danger = hostilesAround(pos, current)
				if n > CFG.MaxHostilesNear or maxHit(MobData.Wolf) * DMG_SCALE + danger > CFG.PackBudget * hum.MaxHealth then
					T(("left the wolf: %d hostile mobs joined it"):format(n))
					blacklist[current] = now + 20
					current, moveDir = nil, nil
					continue
				end
			end
			local edge = flat.Magnitude - MobState.reachOf(current)
			if edge < 30 then M.camAt, M.camUntil = current, os.clock() + 0.6 end
			-- standing on a ledge right above it (a lizard 9 studs below: 20 s of blows into the air): walk round to its level first
			if not M.bossMode and math.abs(pos.Y - root.Position.Y) > 6.5 and edge <= CFG.SwingReach then edge = CFG.SwingReach + 1 end
			if edge > CFG.StandOff and edge <= CFG.SwingReach then -- close enough to cut, still closing in
				moveDir = flat.Unit
			elseif edge > CFG.StandOff then
				if walkTo(hum, root, pos, current) == false then
					blacklist[current] = now + 120
					T("cannot reach " .. tostring(current:GetAttribute("MobId")) .. " - trying another")
					current, moveDir = nil, nil
				end
			else
				moveDir = nil
			end
			if current and edge <= CFG.SwingReach then
				if os.clock() >= (M.faceUntil or 0) then root.CFrame = CFrame.lookAt(root.Position, root.Position + flat) end -- face it, unless guarding against another
				ensureLock(current)
				if ensureWeapon() then
					M.engagedAt = M.engagedAt or os.clock()
					local held = os.clock() < (M.noSwingUntil or 0)
					if not held and M.useSkill() then nextClick = os.clock() + 0.9 M.lastClick = os.clock() end
					if not held and os.clock() >= nextClick then
						M.lastClick = os.clock()
						click()
						nextClick = os.clock() + CFG.ClickEvery
					end
				end
			end

		elseif state == "quest" then
			stats.state = "quest"
			if frac < CFG.AbortHpFraction then
				stats.retreats += 1
				setState("retreat", "hurt on the way to an NPC")
				continue
			end
			local np = errandNpc and M.npcPos(errandNpc)
			if not np or os.clock() - errandSince > 150 then
				lastTalk[errandNpc or "?"] = os.clock()
				setState("hunt", "errand abandoned")
				continue
			end
			local flatD = Vector3.new(root.Position.X - np.X, 0, root.Position.Z - np.Z).Magnitude
			if flatD > M.talkReach(np, 5) then
				walkTo(hum, root, np, "npc")
				M.npcSince = nil
			elseif inFight() and os.clock() - (M.npcSince or os.clock()) < 25 then
				M.npcSince = M.npcSince or os.clock() -- NPCs do not talk while the fight mark is on: wait for it here
				moveDir = nil
			else
				moveDir, M.npcSince = nil, nil
				lastTalk[errandNpc] = os.clock()
				-- an NPC can have several quests: choose the one we came for by its name
				local qd = QuestData[M.errandId or ""]
				local words = { "hand in", "climb", "accept" }
				if qd and qd.name then words[#words + 1] = qd.name:lower() end
				local st0 = QuestState.quests[M.errandId or ""]
				st0 = st0 and st0.state
				converse(errandNpc, words)
				pcall(planQuests)
				local st1
				for _ = 1, 12 do -- the server's answer can take a second or two
					task.wait(0.2)
					st1 = QuestState.quests[M.errandId or ""]
					if (st1 and st1.state) ~= st0 then break end
				end
				-- it worked: the same person may have another quest for us, ask right away
				if qd and (st1 and st1.state) ~= st0 then lastTalk[errandNpc] = os.clock() - 130 nextErrandCheck = 0 M.stayGiver, M.stayUntil = errandNpc, os.clock() + 4 end
				setState("hunt", "errand done")
			end

		elseif state == "shop" then
			stats.state = "shop"
			if frac < CFG.AbortHpFraction then
				stats.retreats += 1
				setState("retreat", "hurt on the way to the shop")
				continue
			end
			local np = errandNpc and M.npcPos(errandNpc)
			if not np or os.clock() - errandSince > 120 then
				M.nextShop = os.clock() + 300
				setState("hunt", "shop trip abandoned")
				continue
			end
			local flatD = Vector3.new(root.Position.X - np.X, 0, root.Position.Z - np.Z).Magnitude
			-- some shopkeepers stand behind a counter and cannot be reached to within 5 studs: after 40 s, 12 studs is close enough to talk
			if flatD > M.talkReach(np, 5) and not (os.clock() - errandSince > 40 and flatD < 12) then
				walkTo(hum, root, np, "shop")
			else
				moveDir = nil
				M.nextShop = os.clock() + 300
				if M.repairDue then
					M.repairDue = nil
					pcall(M.repairTrip, errandNpc)
				else
					pcall(M.runShop, errandNpc)
				end
				setState("hunt", "shop trip done")
			end

		elseif state == "board" then
			stats.state = "board"
			if frac < CFG.AbortHpFraction then
				stats.retreats += 1
				setState("retreat", "hurt on the way to the board")
				continue
			end
			local bp = M.boardPos()
			if not bp or os.clock() - errandSince > 120 then
				M.nextDaily = os.clock() + 600
				setState("hunt", "daily trip abandoned")
				continue
			end
			if Vector3.new(root.Position.X - bp.X, 0, root.Position.Z - bp.Z).Magnitude > 9 then
				walkTo(hum, root, bp, "board")
			else
				moveDir = nil
				M.nextDaily = os.clock() + 300
				pcall(M.dailyAtBoard)
				setState("hunt", "daily done")
			end

		elseif state == "retreat" then
			stats.state = "retreat"
			if frac >= CFG.ResumeAt and (os.clock() > (M.fleeUntil or 0) or not select(2, M.pickNear(root, hum.MaxHealth))) then -- healed while running (the fight flag can stay on long after the last blow)
				M.ret = nil
				setState("hunt", "healed on the run")
				continue
			end
			local home = homePos()
			local far = home and (root.Position - home).Magnitude
			if not inFight() then
				M.ret = nil
				-- near the farming field: rest right here (the way back from town costs a minute); back to town only when lost
				local nearField = M.wolfOn() and (root.Position - M.wolfField).Magnitude < 350
				if far and far > 140 and not nearField then
					moveDir = nil
					M.toTown() -- out of the fight and a long way from town: the game's own return-to-town
				end
				setState("rest", "out of the fight")
				continue
			end
			-- still being attacked: put distance between us and the nearest hostile, heal if we can; never stand still
			local nearest, nd = nil, 1e9
			for _, o in ipairs(MobState.handles()) do
				if o:GetAttribute("Dead") ~= true then
					local d2 = MobData[o:GetAttribute("MobId")]
					if d2 and (d2.aggressive or o == current or o == lastHit) then
						local dd = (MobState.cframeOf(o).Position - root.Position).Magnitude
						if dd < nd then nearest, nd = o, dd end
					end
				end
			end
			local threat = nearest and MobState.cframeOf(nearest).Position or lastTargetPos
			if threat and nd < 60 then
				local away = Vector3.new(root.Position.X - threat.X, 0, root.Position.Z - threat.Z)
				if away.Magnitude > 0.1 then
					local dir = away.Unit
					local safe = M.wolfOn() and M.stage.safe
					if safe and (root.Position - M.wolfField).Magnitude < 350 then
						local h = Vector3.new(safe.X - root.Position.X, 0, safe.Z - root.Position.Z)
						if h.Magnitude > 5 and h.Unit:Dot(dir) > -0.3 then dir = (dir + h.Unit).Unit end
					elseif home and far > 60 then -- flee towards town where possible, not into the unknown
						local h = Vector3.new(home.X - root.Position.X, 0, home.Z - root.Position.Z).Unit
						if h:Dot(dir) > -0.3 then dir = (dir + h).Unit end
					end
					moveDir = M.openDir(root, dir)
					-- Running only helps while we really get away.  Wedged between trees, or an attacker as fast as we are:
					-- after a few seconds of that, one lone attacker is fought instead (a stag killed us in a corner while we only parried).
					local nowR = os.clock()
					if not M.ret or nowR - M.ret.seen > 1 then M.ret = { t0 = nowR, at = root.Position, atT = nowR } end
					M.ret.seen = nowR
					if (root.Position - M.ret.at).Magnitude > 8 then M.ret.at, M.ret.atT = root.Position, nowR end
					if nd < 20 and (nowR - M.ret.atT > 2.5 or nowR - M.ret.t0 > 9) then
						local near = 0
						for _, o in ipairs(MobState.handles()) do
							local d2 = MobData[o:GetAttribute("MobId")]
							if d2 and o:GetAttribute("Dead") ~= true and (d2.aggressive or o == nearest) and (MobState.cframeOf(o).Position - root.Position).Magnitude < 25 then near += 1 end
						end
						if near <= 1 then
							M.ret, M.cornerUntil = nil, nowR + 40
							setState("hunt", "cannot get away: fighting back")
							current, currentSince = nearest, nowR
							M.curId, M.curHp, M.curDist0 = nearest:GetAttribute("MobId"), nearest:GetAttribute("MaxHealth") or 100, nd
							blacklist[nearest] = nil
						end
					end
				end
			elseif M.wolfOn() and (root.Position - M.wolfField).Magnitude < 350 then
				moveDir = nil -- nobody close any more: the fight flag runs out by itself
				if frac >= 0.52 then setState("hunt", "got away") nextErrandCheck = 0 end -- quest walks while HP comes back; no errand = rest
			elseif home and far > 12 then
				walkTo(hum, root, home, "home")
			end
			if frac < 0.7 and os.clock() >= nextHeal and M.findItem("HealingPotion") then tap(Config.Keys.QuickHeal, 0.05) nextHeal = os.clock() + 9 end -- a potion works for 8 s; they cost 80 Col

		elseif state == "rest" then
			stats.state = "rest"
			moveDir = nil
			if M.hot(root, hum.MaxHealth) then
				setState(frac < CFG.AbortHpFraction and "retreat" or "hunt", "attacked while resting")
			elseif frac >= CFG.ResumeAt then
				setState("hunt", "healed")
			end
		end
	end
end
-- Watchdog: hunting without a single kill means something is broken.  Say what, try once to recover, then stop.
task.spawn(function()
	local idle, lastKills, lastTick = 0, tonumber(lp:GetAttribute("Kills")) or 0, os.clock()
	while running do
		task.wait(1)
		local now, k = os.clock(), tonumber(lp:GetAttribute("Kills")) or 0
		if k ~= lastKills or not CFG.AutoFarm or M.bossMode then idle, lastKills = 0, k end
		-- a long fight that is being won is progress too: the target keeps losing health
		local tg = current
		local th = tg and tg.Parent and tg:GetAttribute("Health")
		if tg ~= M.wdMob then M.wdMob, M.wdHp = tg, th end
		if th and M.wdHp and th < M.wdHp - 15 then M.wdHp = th idle = math.min(idle, 60) end
		if CFG.AutoFarm and (stats.state == "hunt" or stats.state == "rest" or stats.state == "retreat") then idle += now - lastTick end
		lastTick = now
		if idle > 150 then
			local left = M.wear()
			local ch = lp.Character
			local why = left <= 0 and "the weapon is broken"
				or (ch and ch:GetAttribute("Sheathed") == true) and "the weapon stays sheathed"
				or (M.clickBlocked or 0) > 5 and "the panel covers every click point"
				or stats.blocked and ("walking: " .. stats.blocked)
				or stats.target == "none" and "no suitable mob nearby"
				or "fights are being lost (retreats " .. stats.retreats .. ")"
			stats.alert = "no kill for " .. math.floor(idle) .. " s: " .. why
			if idle > 330 then
				farmOff(stats.alert)
				idle = 0
			elseif not M.warned or now - M.warned > 200 then
				M.warned = now
				M.route, M.nextRepair = nil, 0
				if current then blacklist[current] = now + 180 current = nil end
				T("WATCHDOG " .. stats.alert)
			end
		end
	end
end)
task.spawn(function() -- supervisor: an error in one tick must not silently kill farming
	while running do
		local ok, err = pcall(farmLoop)
		if not ok then
			moveDir = nil
			T("loop error: " .. tostring(err):sub(1, 90))
			task.wait(1)
		end
	end
end)

getgenv().LSA_API = {
	npc = npcModel,
	texts = dialogueTexts,
	tap = tap,
	plan = planQuests,
	weapon = ensureWeapon,
	slot = weaponSlot,
	options = dialogueOptions,
	converse = converse,
	errand = questErrand,
	dailyPlan = function() return M.dailyPlan() end,
	board = function() return M.dailyAtBoard() end,
	boardPos = function() return M.boardPos() end,
	shop = function(npc) return M.runShop(npc) end,
	shopErrand = function() return M.shopErrand() end,
	sellList = function() return M.sellList() end,
	skill = function() return M.useSkill() end,
	toTown = function() return M.toTown() end,
	goTo = function(n) return M.goTo(n) end,
	places = function() local t = {} for _, p in ipairs(M.places) do t[#t + 1] = p.name end return t end,
	walk = function(pos) -- test helper: one routing + steering step toward pos (the render hook is told to apply it)
		local r, h = myRoot()
		if r then fleeUntil = os.clock() + 0.4 walkTo(h, r, pos, "api") end
	end,
	halt = function() moveDir = nil fleeUntil = 0 end,
}

getgenv().LSA_Stop = function()
	running = false
	pcall(M.saveDefence)
	pcall(function() M.sprintNext = 0 M.sprintSet(false) end)
	for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
	getgenv().LSA_Stop = nil
	warn("[LSA] stopped")
end

warn(("[LSA] ready — parry=%s dodge=%s farm=%s | getgenv().LSA_CFG to tune, getgenv().LSA_Stats to read, getgenv().LSA_Stop() to quit")
	:format(tostring(CFG.AutoParry), tostring(CFG.AutoDodge), tostring(CFG.AutoFarm)))
