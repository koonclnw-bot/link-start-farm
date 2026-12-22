-- records (never enters): higher-level players in a boss room or at the boss door
if getgenv().BRW then getgenv().BRW.on = false end
local P, lp = game:GetService("Players"), game:GetService("Players").LocalPlayer
local W = { on = true, log = {}, t0 = os.time(), crowd = 0, inside = 0 }
getgenv().BRW = W
local DOOR = Vector3.new(0, 49, -2157)
task.spawn(function()
	local was = {}
	while W.on do
		local n, inside = 0, 0
		for _, p in ipairs(P:GetPlayers()) do
			if p ~= lp then
				local c = p.Character
				local r = c and (c:FindFirstChild("HumanoidRootPart") or c.PrimaryPart)
				local pos = r and r.Position or nil
				local where = (p:GetAttribute("BossFight") or p:GetAttribute("BossRoom")) and "room(attr)"
					or pos and pos.X > 5000 and pos.X < 7500 and "room(pos)"
					or pos and (pos - DOOR).Magnitude < 90 and "door" or nil
				if where and (p:GetAttribute("Level") or 0) > (lp:GetAttribute("Level") or 0) then n += 1 if where:sub(1, 4) == "room" then inside += 1 end end
				if where ~= was[p.UserId] then
					was[p.UserId] = where
					W.log[#W.log + 1] = os.time() - W.t0 .. "s L" .. tostring(p:GetAttribute("Level")) .. " " .. tostring(where)
				end
			end
		end
		W.crowd, W.inside = n, inside
		task.wait(1)
	end
end)
