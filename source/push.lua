-- one quest monster left and the careful way keeps running away: fight it with the boss rules (stay in, back off below half, potions)
local mob, quest, HOME, secs = ...
local lp = game.Players.LocalPlayer
local M, C, G = getgenv().LSA_M, getgenv().LSA_CFG, getgenv().LSG
local QS = require(lp.PlayerScripts.QuestState)
local P = { state = "waiting for health", low = 1 }
getgenv().PUSH = P
task.spawn(function()
	local function hum() return lp.Character and lp.Character:FindFirstChildOfClass("Humanoid") end
	local t = os.clock()
	repeat task.wait(0.3) until hum() and hum().Health > 0.93 * hum().MaxHealth and not M.inFight() or os.clock() - t > 100
	G.on, C.AutoFarm = false, false
	M.bossMode, M.parkUntil = nil, nil
	P.state = "walking"
	M.travelGoal = { name = mob, pos = HOME, radius = 45, deadline = os.clock() + 90 }
	while M.travelGoal do task.wait(0.2) if M.inFight() then M.travelGoal = nil end end
	local saved = {}
	for _, k in ipairs({ "RestBelow", "AbortHpFraction", "SurvivalHits", "MaxHostilesNear", "PackBudget", "BurstFraction", "AutoQuests", "QuestTalk", "AutoDaily", "AutoShop" }) do saved[k] = C[k] end
	C.RestBelow, C.AbortHpFraction, C.SurvivalHits, C.MaxHostilesNear, C.PackBudget, C.BurstFraction = 0, 0, 1, 9, 9, 9
	C.AutoQuests, C.QuestTalk, C.AutoDaily, C.AutoShop = false, false, false, false
	M.bossMode = { id = mob, boss = mob, addRange = 30 }
	C.AutoFarm = true
	P.state = "fighting"
	t = os.clock()
	while os.clock() - t < (secs or 150) do
		task.wait(0.2)
		local h = hum()
		if not h or h.Health <= 0 then P.result = "died" break end
		P.low = math.min(P.low, h.Health / h.MaxHealth)
		if QS.quests[quest].state ~= "active" then P.result = "quest done" break end
		if h.Health / h.MaxHealth < 0.22 then P.result = "called off at 22%" break end
	end
	P.secs = os.clock() - t
	P.result = P.result or "time up"
	C.AutoFarm, M.bossMode = false, nil
	for k, v in pairs(saved) do C[k] = v end
	P.state = "done"
	G.on = true
end)
return "push armed"
