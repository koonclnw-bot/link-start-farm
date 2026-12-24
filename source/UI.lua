--!nocheck
--[[
  Link Start Auto — control panel
  UI: Aster UI (MIT, podivichdev) — local, audited copy with the remote icon loader and telemetry disabled.
  Files expected in the executor workspace:
      LinkStart/Aster.lua   (patched UI library)
      LinkStart/Auto.lua    (LinkStartAuto.luau — the farm / parry engine)
  Run this file (LinkStart/UI.lua) to open the panel.  RightControl or the floating button shows/hides it.
]]

local DIR = "LinkStart/"
local function need(name)
	assert(isfile(DIR .. name), "missing " .. DIR .. name)
	return readfile(DIR .. name)
end

if getgenv().LSA_UI then pcall(function() getgenv().LSA_UI:Destroy() end) getgenv().LSA_UI = nil end
if not getgenv().LSA_Stop then loadstring(need("Auto.lua"), "=LinkStartAuto")() end
if not getgenv().LSF_Stop then loadstring(need("Fish.lua"), "=LinkStartFish")() end
if not getgenv().LSB_Stop then loadstring(need("Boss.lua"), "=LinkStartBoss")() end
if not getgenv().LSG_Stop then loadstring(need("Goal.lua"), "=LinkStartGoal")() end
local function FC() return getgenv().LSF_CFG end

local CFG, stats = getgenv().LSA_CFG, getgenv().LSA_Stats
-- callbacks always write to the LIVE config table, so they keep working even if the engine is reloaded
local function C() return getgenv().LSA_CFG end
local lp = game:GetService("Players").LocalPlayer
local RS = game:GetService("ReplicatedStorage")
local Aster = loadstring(need("Aster.lua"), "=Aster")()

-- deep blue slate with a soft aqua: no pure white, nothing glowing; small text stays readable (contrast above 4.5)
local function c3(r, g, b) return Color3.fromRGB(r, g, b) end
Aster.ThemePresets.Soft = {
	Background = c3(21, 28, 37), Surface = c3(27, 36, 47), Surface2 = c3(34, 45, 58), Surface3 = c3(48, 63, 80),
	Stroke = c3(44, 58, 74), StrokeHover = c3(92, 134, 146), Accent = c3(127, 203, 191), AccentDark = c3(15, 34, 36),
	Text = c3(228, 235, 240), Muted = c3(160, 176, 190),
}
-- icons: the game's own one-colour set (already loaded by the game), tinted with our accent
pcall(function()
	local I = require(RS:WaitForChild("Shared"):WaitForChild("UIAssets")).Icons
	Aster.IconSet = {}
	for mine, theirs in pairs({ home = "status", hook = "fishing", sword = "weaponOneHandedSword", settings = "gear", chart = "stats", crown = "skull", pack = "inventory", compass = "map", sliders = "extra", fish = "fish", clock = "log", robot = "repeatable", shield = "shield", target = "fang", person = "person", flag = "ok", coin = "col", eye = "eye", list = "items", heart = "itemHeart", cart = "store", bandage = "herb", ruler = "scale", rocket = "dialogueMainQuest", wind = "dodged", rabbit = "itemPaw", scroll = "quest", chat = "dialogueTalk", up = "skills", pin = "map", star = "skills", cal = "dialogueContract", recycle = "repeatable", potion = "potion", run = "boots", moon = "cloak", play = "ok", people = "people", stop = "close", seed = "flower", warn = "skull", cancel = "close", wifi = "messages", scale = "scale", pick = "mining", coat = "itemCoat", speed = "boots", pulse = "status", leaf = "flower", lock = "lock", boot = "boots", page = "log" }) do Aster.IconSet[mine] = I[theirs] end
end)
local Window = Aster:CreateWindow({
	Title = "[[hook]] Link Start",
	Subtitle = "ผู้ช่วยฟาร์มอัตโนมัติ",
	LoadingTitle = "Link Start Auto",
	LoadingSubtitle = "starting",
	ToggleUIKeybind = "RightControl",
	Icon = "None",
	Theme = "Soft",
	Weather = "None",
	Backdrop = false,
	AutoTranslate = false,
	UnlockMouseWhileOpen = true,
	ShowCustomCursor = false, -- the normal cursor is used; nothing here moves or hides your mouse
	AdaptiveSize = true,
	-- never wider than 62% of the game window: a panel that covers the whole view also covers every click the engine makes
	-- (a phone needs no free spot for clicks: there the panel may use most of the small screen)
	Size = (function()
		local v = workspace.CurrentCamera.ViewportSize
		if (getgenv().LSA_M or {}).touch then return UDim2.fromOffset(math.min(600, math.floor(v.X * 0.74)), math.min(420, math.floor(v.Y * 0.84))) end
		return UDim2.fromOffset(math.min(640, math.floor(v.X * 0.62)), math.min(460, math.floor(v.Y * 0.62)))
	end)(),
	ToggleButton = { Platform = "Both" },
	Home = false,
	Telemetry = false, -- stays off: nothing leaves the machine
})
getgenv().LSA_UI = Window
getgenv().LSA_ASTER = Aster
getgenv().LSA_UI_FarmFlag = nil -- filled in once the farm switch exists

-- ───────────────────────── Fish table (its own small window) ─────────────────────────
-- One row per fish that can bite here: chance, how many are in the bag RIGHT NOW (sold, listed and lost ones are not counted),
-- and what the shop pays.  Below them everything else worth something that was fished up.  Read from the bag once a second.
local TABLE_ROWS = 12
local EXTRA_ROWS = 4 -- finds that are no fish (ore, crystals ...)
local BagItems = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("ItemData")).Items
local BagState = require(game:GetService("Players").LocalPlayer:WaitForChild("PlayerScripts"):WaitForChild("InventoryState"))
local TABLE_WANTED = true -- the "Show the fish table window" option; the window itself follows the fishing switch
local function buildFishTable()
	local hui = gethui and gethui() or game:GetService("CoreGui")
	local old = hui:FindFirstChild("LSF_Table")
	if old then old:Destroy() end
	local UIS = game:GetService("UserInputService")
	local conns = {}
	local gui = Instance.new("ScreenGui")
	gui.Name = "LSF_Table"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 35
	gui.Enabled = false -- appears when Auto Farm Fishing is switched on
	gui.Parent = hui

	local W, ROW, TOP = 520, 24, 56
	local BG, ALT = Color3.fromRGB(21, 28, 37), Color3.fromRGB(34, 45, 58)
	local TEXT, DIM = Color3.fromRGB(228, 235, 240), Color3.fromRGB(150, 167, 182)
	local BLUE, GRAY, RED, GREEN = Color3.fromRGB(64, 120, 122), Color3.fromRGB(84, 98, 112), Color3.fromRGB(224, 142, 136), Color3.fromRGB(127, 203, 191)

	local function mk(class, props, parent)
		local o = Instance.new(class)
		for k, v in pairs(props) do o[k] = v end
		o.Parent = parent
		return o
	end
	local function label(parent, x, y, w, h, text, size, color, align, bold)
		return mk("TextLabel", {
			BackgroundTransparency = 1, Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h),
			Text = text, TextSize = size, TextColor3 = color, Font = bold and Enum.Font.GothamBold or Enum.Font.Gotham,
			TextXAlignment = align or Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
		}, parent)
	end

	local panel = mk("Frame", { Name = "Panel", Size = UDim2.fromOffset(W, 400), Position = UDim2.fromOffset(24, 90),
		BackgroundColor3 = BG, BorderSizePixel = 0, Active = true }, gui)
	mk("UICorner", { CornerRadius = UDim.new(0, 8) }, panel)
	mk("UIStroke", { Color = Color3.fromRGB(56, 74, 92), Thickness = 1 }, panel)

	-- small screens: shrink the table so that it never takes more than half the width and most of the height
	local fit = mk("UIScale", { Scale = 1 }, panel)
	local function refit()
		local v = workspace.CurrentCamera.ViewportSize
		fit.Scale = math.clamp(math.min(v.X * 0.5 / W, v.Y * 0.8 / math.max(panel.Size.Y.Offset, 300)), 0.4, 1)
	end
	refit()
	table.insert(conns, workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(refit))
	table.insert(conns, panel:GetPropertyChangedSignal("Size"):Connect(refit))

	local bar = mk("Frame", { Name = "Title", Size = UDim2.fromOffset(W, 28), BackgroundColor3 = ALT, BorderSizePixel = 0, Active = true }, panel)
	mk("UICorner", { CornerRadius = UDim.new(0, 8) }, bar)
	label(bar, 12, 0, W - 60, 28, "ของในกระเป๋าตอนนี้", 14, TEXT, nil, true)
	local close = mk("TextButton", { Position = UDim2.fromOffset(W - 30, 2), Size = UDim2.fromOffset(24, 24), BackgroundTransparency = 1,
		Text = "x", TextSize = 16, TextColor3 = DIM, Font = Enum.Font.GothamBold }, bar)
	close.Activated:Connect(function() gui.Enabled = false end)

	label(panel, 12, 32, 170, 20, "ชื่อ", 12, DIM, nil, true)
	label(panel, 190, 32, 170, 20, "โอกาสตกได้", 12, DIM, nil, true)
	label(panel, 366, 32, 70, 20, "มีอยู่", 12, DIM, Enum.TextXAlignment.Right, true)
	label(panel, 440, 32, 70, 20, "ขายได้", 12, DIM, Enum.TextXAlignment.Right, true)

	local rows = {}
	for i = 1, TABLE_ROWS + 1 + EXTRA_ROWS do -- fish, the Cardinal Heart, other finds
		local y = TOP + (i - 1) * ROW
		local r = {}
		r.bg = mk("Frame", { Position = UDim2.fromOffset(6, y), Size = UDim2.fromOffset(W - 12, ROW - 2), BackgroundColor3 = ALT,
			BackgroundTransparency = i % 2 == 0 and 0.35 or 1, BorderSizePixel = 0, Visible = false }, panel)
		r.ico = mk("ImageLabel", { Position = UDim2.fromOffset(6, 3), Size = UDim2.fromOffset(16, 16), BackgroundTransparency = 1, ImageColor3 = GREEN }, r.bg)
		r.name = label(r.bg, 28, 0, 154, ROW - 2, "", 13, TEXT)
		r.back = mk("Frame", { Position = UDim2.fromOffset(184, 4), Size = UDim2.fromOffset(170, ROW - 10), BackgroundColor3 = Color3.fromRGB(38, 50, 64), BorderSizePixel = 0 }, r.bg)
		mk("UICorner", { CornerRadius = UDim.new(0, 4) }, r.back)
		r.fill = mk("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = BLUE, BorderSizePixel = 0 }, r.back)
		mk("UICorner", { CornerRadius = UDim.new(0, 4) }, r.fill)
		r.pct = label(r.back, 0, 0, 170, ROW - 10, "", 12, TEXT, Enum.TextXAlignment.Center, true)
		r.caught = label(r.bg, 360, 0, 70, ROW - 2, "", 13, TEXT, Enum.TextXAlignment.Right)
		r.sell = label(r.bg, 434, 0, 70, ROW - 2, "", 13, TEXT, Enum.TextXAlignment.Right)
		rows[i] = r
	end
	local foot = {}
	for i = 1, 3 do foot[i] = label(panel, 12, 0, W - 24, 18, "", 12, DIM) end

	local function refresh()
		local F = getgenv().LSF
		local ok, o = pcall(function() return F and F.odds() end)
		if not (ok and o) then return end
		local bag, worth = {}, 0
		for _, e in ipairs(BagState.items) do bag[e.id] = (bag[e.id] or 0) + (tonumber(e.count) or 1) end
		local list = {}
		for _, r in ipairs(o.rows) do list[#list + 1] = { id = r.id, name = r.name, pct = r.pct, sell = r.sell, junk = r.junk } end
		for _, r in ipairs(o.next) do list[#list + 1] = { id = r.id, name = r.name, need = r.need, sell = r.sell } end
		while #list > TABLE_ROWS do table.remove(list) end
		local hh = o.heart
		list[#list + 1] = { heart = true, id = hh.id, name = hh.name, sell = hh.sell, chance = hh.chance, active = hh.active, from = hh.from }
		local shown = {}
		for _, d in ipairs(list) do shown[d.id] = true if not d.heart then worth += (bag[d.id] or 0) * (tonumber(d.sell) or 0) end end
		local extra = {}
		for id, n in pairs(bag) do
			local it = BagItems[id]
			if not shown[id] and it and it.kind == "Material" and (it.sell or 0) > 0 and id:sub(1, 6) ~= "Memory" then
				extra[#extra + 1] = { extra = true, id = id, name = it.name or id, sell = it.sell }
				worth += n * it.sell
			end
		end
		table.sort(extra, function(a, b) return a.sell * bag[a.id] > b.sell * bag[b.id] end)
		for i = 1, math.min(#extra, EXTRA_ROWS) do list[#list + 1] = extra[i] end
		for i = 1, TABLE_ROWS + 1 + EXTRA_ROWS do
			local r, d = rows[i], list[i]
			r.bg.Visible = d ~= nil
			if d and d.extra then
				r.name.Text, r.caught.Text, r.sell.Text = d.name, tostring(bag[d.id]), tostring(d.sell)
				r.name.TextColor3, r.sell.TextColor3 = TEXT, TEXT
				r.fill.Size = UDim2.fromScale(0, 1)
				r.pct.Text, r.pct.TextColor3 = "ของที่เจอ", DIM
			elseif d and d.heart then
				r.name.Text = d.name
				r.caught.Text = tostring(bag[d.id] or 0)
				r.sell.Text = tostring(d.sell)
				r.fill.Size = UDim2.fromScale(0, 1)
				if d.active then
					r.name.TextColor3, r.caught.TextColor3, r.sell.TextColor3 = GREEN, TEXT, TEXT
					r.pct.Text = ("%.2f%% ต่อปลา 1 ตัว"):format(d.chance * 100)
					r.pct.TextColor3 = GREEN
				else
					r.name.TextColor3, r.caught.TextColor3, r.sell.TextColor3 = DIM, DIM, DIM
					r.pct.Text = ("ต้องชั้น %d ขึ้นไป  %.2f%%"):format(d.from, d.chance * 100)
					r.pct.TextColor3 = DIM
				end
			elseif d then
				r.name.Text = d.name
				r.caught.Text = tostring(bag[d.id] or 0)
				r.sell.Text = tostring(d.sell)
				if d.need then
					r.name.TextColor3, r.caught.TextColor3, r.sell.TextColor3 = DIM, DIM, DIM
					r.fill.Size = UDim2.fromScale(0, 1)
					r.pct.Text = "ต้องมีสกิล " .. d.need
					r.pct.TextColor3 = DIM
				else
					r.name.TextColor3 = d.junk and DIM or TEXT
					r.caught.TextColor3, r.sell.TextColor3 = TEXT, TEXT
					r.fill.BackgroundColor3 = d.junk and GRAY or BLUE
					r.fill.Size = UDim2.fromScale(math.clamp(d.pct / 100, 0, 1), 1)
					r.pct.Text = ("%.1f%%"):format(d.pct)
					r.pct.TextColor3 = TEXT
				end
			end
			if d then
				local ic = Aster._iconFor(d.extra and "pick" or d.heart and "heart" or d.junk and "boot" or "fish")
				if ic and r.icId ~= ic then
					r.icId = ic
					if type(ic) == "table" then r.ico.Image, r.ico.ImageRectOffset, r.ico.ImageRectSize = ic[1], ic[2] or Vector2.zero, ic[3] or Vector2.zero else r.ico.Image = ic end
				end
				r.ico.ImageColor3 = (bag[d.id] or 0) > 0 and GREEN or DIM
			end
			if d then r.caught.TextColor3 = (bag[d.id] or 0) > 0 and GREEN or DIM end -- what we have stands out
		end
		local n = math.min(#list, TABLE_ROWS + 1 + EXTRA_ROWS)
		local fy = TOP + n * ROW + 8
		for i = 1, 3 do foot[i].Position = UDim2.fromOffset(12, fy + (i - 1) * 18) end
		panel.Size = UDim2.fromOffset(W, fy + 60)
		foot[1].Text = ("ชั้น %d   %s   สกิลตกปลา %d%s"):format(o.floor or 1, tostring(o.water), o.skill, o.rod and "" or "   (ยังไม่มีเบ็ด)")
		local used = o.bag and o.bag.weight or 0
		local lim = o.bag and o.bag.limit or 0
		local pctBag = lim > 0 and math.floor(used / lim * 100 + 0.5) or 0
		foot[2].Text = ("เงิน %s Col   ของในกระเป๋าขายได้ %d Col   กระเป๋า %d%%%s"):format(tostring(lp:GetAttribute("Col")), worth, pctBag, pctBag >= 90 and " ใกล้เต็ม" or "")
		foot[2].TextColor3 = pctBag >= 90 and RED or GREEN
		local h = o.heart
		foot[3].Text = ("เฉลี่ยราว %.1f Col ต่อครั้งที่ตก"):format(o.perCatch or 0)
	end

	-- drag by the title bar
	local dragging, dragStart, startPos = false, nil, nil
	bar.InputBegan:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
			dragging, dragStart, startPos = true, i.Position, panel.Position
		end
	end)
	table.insert(conns, UIS.InputChanged:Connect(function(i)
		if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
			local d = i.Position - dragStart
			panel.Position = UDim2.fromOffset(startPos.X.Offset + d.X, startPos.Y.Offset + d.Y)
		end
	end))
	table.insert(conns, UIS.InputEnded:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then dragging = false end
	end))

	task.spawn(function()
		local wasOn = false
		while getgenv().LSA_UI == Window and gui.Parent do
			local on = (getgenv().LSF_CFG or {}).Enabled == true
			if on ~= wasOn then -- shown when the player starts farming, hidden when they stop
				wasOn = on
				gui.Enabled = on and TABLE_WANTED
			end
			if gui.Enabled then pcall(refresh) end
			task.wait(1)
		end
		for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
		gui:Destroy()
	end)
	return gui
end
local FishTable = buildFishTable()


-- ───────────────────────── First page: only what is needed every day ─────────────────────────
local HOME_STATE = { -- the engine's words -> plain Thai, first match wins
	{ "^fishing", "กำลังตกปลา" }, { "^selling", "กำลังขายปลา" }, { "Bazaar", "กำลังไปลงขายในตลาด" }, { "^walking: my bag", "กลับไปเก็บถุงของที่ตก" },
	{ "^walking", "กำลังเดิน" }, { "^running away", "กำลังหนีมอน" }, { "^fighting", "กำลังสู้กับมอน" }, { "^healing", "กำลังฟื้นเลือด" }, { "^retreat", "กำลังถอยไปพัก" },
	{ "^changing the server", "กำลังย้ายเซิร์ฟเวอร์" }, { "^buying", "กำลังซื้อของ" }, { "^taking the rod", "กำลังหยิบเบ็ด" }, { "^waiting", "กำลังรอ" }, { "^need a", "เงินไม่พอซื้อเบ็ด" },
	{ "^leveling (%d+) %-> (%d+)", "กำลังเก็บเลเวล %1 ไป %2" }, { "boss door", "รออยู่หน้าห้องบอส" }, { "boss", "ช่วงบอส" }, { "pine", "กำลังทำเควสตัดไม้" }, { "potion", "กำลังซื้อยา" },
	{ "^STOPPED", "หยุดเพราะตายหลายครั้ง" }, { "floor 2", "อยู่ชั้น 2" }, { "^off", "ปิดอยู่" }, { "^idle", "ว่าง" },
}
local function plainThai(t)
	t = tostring(t or "")
	for _, p in ipairs(HOME_STATE) do
		if t:find(p[1]) then
			local a, b = t:match(p[1])
			return (p[2]:gsub("%%1", tostring(a)):gsub("%%2", tostring(b)))
		end
	end
	return t
end
getgenv().LS_PLAIN = plainThai -- the farm screen uses the same words
local Main = Window:Tab({ Name = "[[home]] หน้าหลัก", Icon = "None" })
local HR = Main:AddLeftGroupbox({ Name = "[[pulse]] ตอนนี้", Icon = "None" }) -- first: it is what one looks at
local HL = Main:AddRightGroupbox({ Name = "[[sliders]] ปุ่มหลัก", Icon = "None" })
local function commas(n) local t = tostring(math.floor(tonumber(n) or 0)):reverse():gsub("(%d%d%d)", "%1,"):reverse() return (t:gsub("^,", "")) end
HL:Toggle({
	Name = "[[rocket]] ทำเองทั้งหมด",
	Desc = "เก็บเลเวล 12 → บอส → ชั้น 2 → ตกปลา",
	Flag = "HOME.Goal",
	Default = getgenv().LSG ~= nil and getgenv().LSG.on == true,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() if getgenv().LSG and getgenv().LSG.on ~= on then getgenv().LSG.set(on) end end,
})
HL:Toggle({
	Name = "[[hook]] ตกปลา",
	Desc = "ตกปลาและขายเอง",
	Flag = "HOME.Fish",
	Default = FC().Enabled == true,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() if FC().Enabled ~= on then FC().Enabled = on if on then C().AutoFarm = false end end end,
})
HL:Toggle({
	Name = "[[heart]] ขายหัวใจในตลาด",
	Desc = "ใช้กับทุกตัวที่เปิดใหม่ด้วย",
	Flag = "HOME.Hearts",
	Default = FC().SellHearts == true,
	Callback = function(on)
		getgenv().LSA_UIClickAt = os.clock()
		FC().SellHearts = on
		pcall(writefile, "LinkStart/sell_hearts.txt", on and "on" or "off")
	end,
})
HL:Toggle({
	Name = "[[leaf]] หน้าจอฟาร์ม (ประหยัดเครื่อง)",
	Desc = "ตัวใหญ่ เห็นเงินกับของทุกตัว ไม่วาดภาพเกม",
	Flag = "HOME.Light",
	Default = getgenv().LSG ~= nil and getgenv().LSG.lightOn == true,
	Callback = function(on)
		getgenv().LSA_UIClickAt = os.clock()
		local G, f = getgenv().LSG, "LinkStart/light_off_" .. lp.UserId .. ".txt"
		pcall(function() -- remembered for this account only
			local y = "LinkStart/light_on_" .. lp.UserId .. ".txt"
			if on then writefile(y, "on") if isfile(f) then delfile(f) end else if isfile(y) then delfile(y) end end
		end)
		if G and G.light and (G.lightOn == true) ~= on then G.light(on) end
	end,
})
HL:Button({
	Name = "[[stop]] หยุดทุกอย่าง",
	Style = "Primary",
	Callback = function()
		if getgenv().LSG then getgenv().LSG.set(false) end
		FC().Enabled, C().AutoFarm = false, false
		Window:Notify({ Title = "[[stop]] หยุดแล้ว", Content = "ปิดทุกระบบแล้ว", Type = "Warning", Duration = 3 })
	end,
})
HR:Label({
	Text = "…",
	UpdateRate = 1,
	Update = function()
		local hum = lp.Character and lp.Character:FindFirstChildOfClass("Humanoid")
		local bag, fish = {}, 0
		for _, e in ipairs(BagState.items) do bag[e.id] = (bag[e.id] or 0) + (tonumber(e.count) or 1) end
		for id in pairs((getgenv().LSF_Stats or {}).totals or {}) do if id ~= "LifeCrystal" then fish += bag[id] or 0 end end
		local G, F = getgenv().LSG, getgenv().LSF_Stats or {}
		local doing = FC().Enabled and plainThai(F.state) or G and G.on and plainThai(G.status) or C().AutoFarm and "กำลังฟาร์มมอน" or "หยุดอยู่"
		local function v(color, t) return ('<font color="#%s"><b>%s</b></font>'):format(color, t) end
		local hp, mx = hum and hum.Health or 0, hum and hum.MaxHealth or 1
		return table.concat({
			v("7FCBBF", doing), "",
			"เงิน   " .. v("E6C88C", commas(lp:GetAttribute("Col")) .. " Col"),
			"เลเวล   " .. v("E4EBF0", tostring(lp:GetAttribute("Level"))) .. "      ชีวิต   " .. v("E4EBF0", tostring(lp:GetAttribute("Lives"))),
			"เลือด   " .. v(hp / mx > 0.5 and "8FD0A6" or "E08E88", ("%d / %d"):format(hp, mx)),
			"หัวใจในกระเป๋า   " .. v((bag.LifeCrystal or 0) > 0 and "E08E88" or "E4EBF0", tostring(bag.LifeCrystal or 0)),
			"ปลาในกระเป๋า   " .. v("E4EBF0", tostring(fish)) .. "      คริสตัลฟื้นเลือด   " .. v("E4EBF0", tostring(bag.HealingCrystal or 0)),
		}, "\n")
	end,
})
task.spawn(function() -- the four switches always show the truth (a click wins for 1.5 s)
	while getgenv().LSA_UI == Window do
		local f = Aster.Flags
		if f and os.clock() - (getgenv().LSA_UIClickAt or 0) > 1.5 then
			local now = { ["HOME.Goal"] = getgenv().LSG and getgenv().LSG.on == true or false, ["HOME.Fish"] = FC().Enabled == true,
				["HOME.Hearts"] = FC().SellHearts == true, ["HOME.Light"] = getgenv().LSG and getgenv().LSG.lightOn == true or false, ["LSG.On"] = getgenv().LSG and getgenv().LSG.on == true or false }
			for k, v in pairs(now) do if f[k] and f[k].Value ~= v then f[k]:Set(v, true) end end
		end
		task.wait(1)
	end
end)

-- ───────────────────────── Fishing ─────────────────────────
-- One switch does everything for any character, new or not: gets a rod (farms the Col and buys it if needed), walks to
-- the water, casts, hooks, plays the reel game, sells the catch.  Switching it off stops at once.
local Fishing = Window:Tab({ Name = "[[hook]] ตกปลา", Icon = "None" })
local FL = Fishing:AddLeftGroupbox({ Name = "[[hook]] ตกปลาอัตโนมัติ", Icon = "None" })
local FO = Fishing:AddLeftGroupbox({ Name = "[[sliders]] ตัวเลือก", Icon = "None" })
local FR = Fishing:AddRightGroupbox({ Name = "[[fish]] ปลาที่ตกได้ตอนนี้", Icon = "None" })
local FE = Fishing:AddRightGroupbox({ Name = "[[clock]] เหตุการณ์ล่าสุด", Icon = "None" })

FL:Toggle({
	Name = "[[hook]] ตกปลาอัตโนมัติ",
	Desc = "เปิดแล้วทำเองหมด: หาเบ็ด เดินไปที่น้ำ ตกปลา และขาย ปิด = หยุด",
	Flag = "LSF.Enabled",
	Default = false,
	Callback = function(on)
		getgenv().LSA_UIClickAt = os.clock()
		FC().Enabled = on
		if on then C().AutoFarm = false end -- the fishing module drives the farm engine itself when it needs Col
	end,
})
FL:Label({
	Text = "…",
	UpdateRate = 1,
	Update = function()
		local s = getgenv().LSF_Stats or {}
		local fish = {}
		for id, n in pairs(s.fish or {}) do fish[#fish + 1] = id .. " x" .. n end
		table.sort(fish)
		return string.format("%s\nrod %s   Col %s   spot %s\ncasts %d   bites %d   caught %d   lost %d\nselling trips %d   Col from sales %d   hearts listed %d, used %d\n%s",
			tostring(s.state), tostring(s.rod), tostring(lp:GetAttribute("Col")), tostring(s.spot),
			s.casts or 0, s.bites or 0, s.caught or 0, s.lost or 0, s.trips or 0, s.sold or 0, s.heartsListed or 0, s.heartsUsed or 0,
			#fish > 0 and table.concat(fish, ", ") or "no catch yet")
	end,
})

FO:Toggle({
	Name = "[[list]] แสดงตารางของในกระเป๋า",
	Desc = "ตารางเล็ก บอกว่าตอนนี้มีอะไรอยู่บ้าง",
	Default = true,
	Callback = function(on)
		TABLE_WANTED = on
		if FishTable and FishTable.Parent then FishTable.Enabled = on and (getgenv().LSF_CFG or {}).Enabled == true end
	end,
})
FO:Toggle({
	Name = "[[heart]] ขายหัวใจในตลาด",
	Desc = "ได้หัวใจแล้วเอาไปลงขายตามราคาตลาดเอง",
	Default = FC().SellHearts,
	Callback = function(on) FC().SellHearts = on pcall(writefile, "LinkStart/sell_hearts.txt", on and "on" or "off") end,
})
FO:Slider({
	Name = "[[heart]] ราคาหัวใจต่ำสุด",
	Min = 10000, Max = 60000, Step = 2500, Suffix = " Col", Default = FC().HeartMinPrice,
	Callback = function(v) FC().HeartMinPrice = v end,
})
FO:Toggle({
	Name = "[[cart]] ซื้อเบ็ดเองเมื่อเงินพอ",
	Desc = "ราคา 150 Col",
	Default = FC().BuyRod,
	Callback = function(on) FC().BuyRod = on end,
})
FO:Toggle({
	Name = "[[coin]] ไม่มีเบ็ด ให้หาเงินก่อน",
	Desc = "ทำเควสจนเงินพอซื้อเบ็ด",
	Default = FC().EarnCol,
	Callback = function(on) FC().EarnCol = on end,
})
FO:Toggle({
	Name = "[[coin]] ขายปลาให้ NPC",
	Desc = "ขายปลาและแร่ ไม่ขายของเควส",
	Default = FC().SellFish,
	Callback = function(on) FC().SellFish = on end,
})
FO:Slider({
	Name = "[[pack]] ขายเมื่อมีปลาครบ",
	Min = 10, Max = 200, Step = 5, Suffix = " fish", Default = FC().SellAt,
	Callback = function(v) FC().SellAt = v end,
})
FO:Slider({
	Name = "[[bandage]] กลับไปพักเมื่อเลือดต่ำกว่า",
	Min = 25, Max = 80, Step = 5, Suffix = "%", Default = math.floor(FC().RetreatHp * 100),
	Callback = function(v) FC().RetreatHp = v / 100 end,
})
FO:Slider({
	Name = "[[ruler]] ระยะเหวี่ยงเบ็ดไกลสุด",
	Desc = "เกมให้ได้ไกลสุด 30",
	Min = 12, Max = 28, Step = 1, Suffix = " st", Default = FC().CastMax,
	Callback = function(v) FC().CastMax = v end,
})
FO:Button({
	Name = "[[home]] หยุดแล้วกลับบ้าน",
	Callback = function()
		FC().Enabled = false
		local fl = Aster.Flags and Aster.Flags["LSF.Enabled"]
		if fl then fl:Set(false, true) end
		if getgenv().LSA_API then getgenv().LSA_API.goTo("Home (town spawn)") end
		Window:Notify({ Title = "[[hook]] ตกปลา", Content = "หยุดแล้ว กำลังเดินกลับบ้าน", Type = "Warning", Duration = 3 })
	end,
})

-- the table the server rolls on, turned into percentages (LifeSkillData.fishWeights, same call the game's data uses)
FR:Label({
	Text = "…",
	UpdateRate = 1,
	Update = function()
		local F = getgenv().LSF
		local ok, o = pcall(function() return F and F.odds() end)
		if not (ok and o) then return "loading…" end
		if not o.water then return "No water found near you." end
		local lines = { ("Floor %d   water: %s   fishing skill %d   rod luck +%d%s"):format(o.floor or 1, o.water, o.skill, o.luck, o.rod and "" or "  (no rod yet)") }
		for _, r in ipairs(o.rows) do
			local bar = string.rep("#", math.floor(r.pct / 100 * 24 + 0.5))
			lines[#lines + 1] = ("%5.1f%%  %-24s %s  (%d Col)"):format(r.pct, bar, r.name, r.sell)
		end
		lines[#lines + 1] = ("fish alone: about %.1f Col per catch"):format(o.avgCol)
		lines[#lines + 1] = ("bonus find %.0f%% of catches (ore / crystal / Col pouch): +%.1f Col"):format(o.findsChance * 100, o.findsChance * o.findsEV)
		if o.heart.active then
			lines[#lines + 1] = ("%s: %.2f%% per catch (sells %d Col): +%.1f Col"):format(o.heart.name, o.heart.chance * 100, o.heart.sell, o.heart.chance * o.heart.sell)
		else
			lines[#lines + 1] = ("%s: not on this floor (floor %d and up, %.2f%%)"):format(o.heart.name, o.heart.from, o.heart.chance * 100)
		end
		lines[#lines + 1] = ("TOTAL about %.1f Col per catch"):format(o.perCatch or o.avgCol)
		if #o.next > 0 then
			local nx = {}
			for i = 1, math.min(3, #o.next) do nx[#nx + 1] = ("%s at skill %d"):format(o.next[i].name, o.next[i].need) end
			lines[#lines + 1] = "unlocks next: " .. table.concat(nx, ", ")
		end
		return table.concat(lines, "\n")
	end,
})
FE:Label({
	Text = "…",
	UpdateRate = 1,
	Update = function()
		local t = getgenv().LSF_Trace or {}
		local out = {}
		for i = math.max(1, #t - 6), #t do out[#out + 1] = t[i] end
		return #out > 0 and table.concat(out, "\n") or "no events yet"
	end,
})
task.spawn(function() -- the switch always shows the module's truth (a click wins for 1.5 s)
	while getgenv().LSA_UI == Window do
		local fl = Aster.Flags and Aster.Flags["LSF.Enabled"]
		if fl and fl.Value ~= FC().Enabled and os.clock() - (getgenv().LSA_UIClickAt or 0) > 1.5 then fl:Set(FC().Enabled, true) end
		task.wait(1)
	end
end)

-- ───────────────────────── Control ─────────────────────────
local Control = Window:Tab({ Name = "[[sword]] ฟาร์มและต่อสู้", Icon = "None" })
local Auto = Control:AddLeftGroupbox({ Name = "[[robot]] ระบบอัตโนมัติ", Icon = "None" })
local Safe = Control:AddRightGroupbox({ Name = "[[shield]] ความปลอดภัย", Icon = "None" })

Auto:Toggle({
	Name = "[[rocket]] ทำเองทั้งหมดจนได้ตกปลาชั้น 2",
	Desc = "เลเวล 12 → บอส → ชั้น 2 → ตกปลา จำไว้แม้เข้าเกมใหม่",
	Flag = "LSG.On",
	Default = getgenv().LSG ~= nil and getgenv().LSG.on == true,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() if getgenv().LSG and getgenv().LSG.on ~= on then getgenv().LSG.set(on) end end,
})
Auto:Label({
	Text = "Goal: off",
	UpdateRate = 1,
	Update = function() return "Goal: " .. tostring(getgenv().LSG and getgenv().LSG.status) end,
})
Auto:Toggle({
	Name = "[[sword]] ฟาร์มมอนอัตโนมัติ",
	Desc = "เลือกมอนที่คุ้มกับเลเวลแล้วไปตีเอง",
	Flag = "LSA.AutoFarm", -- no config saving is enabled, so this can never switch itself on at load
	Flag = "LSA.AutoFarm",
	Default = CFG.AutoFarm,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() getgenv().LSA_UIClickAt = os.clock() C().AutoFarm = on end,
})
Auto:Toggle({
	Name = "[[shield]] ปัดป้องอัตโนมัติ",
	Desc = "ปัดการโจมตีธรรมดาให้เอง",
	Flag = "LSA.AutoParry",
	Default = CFG.AutoParry,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().AutoParry = on end,
})
Auto:Toggle({
	Name = "[[wind]] หลบอัตโนมัติ",
	Desc = "หลบท่าที่ปัดไม่ได้ ถ้าปิดจะหยุดฟาร์ม",
	Flag = "LSA.AutoDodge",
	Default = CFG.AutoDodge,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().AutoDodge = on end,
})
Auto:Toggle({
	Name = "[[rabbit]] ไล่กระต่ายหายากก่อน",
	Desc = "เนื้อขายได้ 600 Col",
	Default = CFG.PriorityMobs.RagoutRabbit == true,
	Callback = function(on) C().PriorityMobs.RagoutRabbit = on or nil end,
})
Auto:Toggle({
	Name = "[[clock]] กันหลุดเพราะอยู่เฉย",
	Flag = "LSA.AntiAFK",
	Default = CFG.AntiAFK,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().AntiAFK = on end,
})

Auto:Toggle({
	Name = "[[sword]] ถืออาวุธเอง",
	Flag = "LSA.AutoWeapon",
	Default = CFG.AutoWeapon,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().AutoWeapon = on end,
})
Auto:Toggle({
	Name = "[[scroll]] ตีมอนตามเควส",
	Flag = "LSA.AutoQuests",
	Default = CFG.AutoQuests,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().AutoQuests = on end,
})
Auto:Toggle({
	Name = "[[chat]] รับและส่งเควสเอง",
	Flag = "LSA.QuestTalk",
	Default = CFG.QuestTalk,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().QuestTalk = on end,
})

Auto:Toggle({
	Name = "[[shield]] ยืนป้องกันอย่างเดียว",
	Desc = "ปิดฟาร์มก่อน แล้วยืนปัดกับหลบอยู่กับที่",
	Flag = "LSA.DefendOnly",
	Default = CFG.DefendOnly,
	Callback = function(on)
		getgenv().LSA_UIClickAt = os.clock()
		C().DefendOnly = on
		if on then C().AutoFarm = false end
	end,
})
Auto:Toggle({
	Name = "[[up]] เน้นเก็บเลเวล",
	Desc = "เลือกมอนที่ให้ XP เยอะก่อน",
	Flag = "LSA.LevelMode",
	Default = CFG.LevelMode,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().LevelMode = on end,
})
Auto:Toggle({
	Name = "[[pin]] ไปที่ฟาร์มที่เหมาะกับเลเวล",
	Flag = "LSA.WolfFarm",
	Default = CFG.WolfFarm,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().WolfFarm = on end,
})
Auto:Toggle({
	Name = "[[star]] ใช้สกิลเอง",
	Flag = "LSA.UseSkills",
	Default = CFG.UseSkills,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().UseSkills = on C().ABSkills = false end,
})
Auto:Toggle({
	Name = "[[cal]] ทำเควสรายวัน",
	Flag = "LSA.AutoDaily",
	Default = CFG.AutoDaily,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().AutoDaily = on end,
})
Auto:Toggle({
	Name = "[[cart]] ไปร้านค้าเอง",
	Desc = "ขายวัตถุดิบและซื้อดาบเมื่อเงินพอ",
	Flag = "LSA.AutoShop",
	Default = CFG.AutoShop,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().AutoShop = on end,
})
Auto:Toggle({
	Name = "[[recycle]] ขายอาวุธที่ซ้ำ",
	Desc = "เก็บไว้อย่างละ 1 ชิ้น",
	Flag = "LSA.SellSpareWeapons",
	Default = CFG.SellSpareWeapons,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().SellSpareWeapons = on end,
})
Auto:Toggle({
	Name = "[[sliders]] ปรับจังหวะปัดเอง",
	Flag = "LSA.CalibrateParry",
	Default = CFG.CalibrateParry,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().CalibrateParry = on end,
})

-- mob picker: fight only the mobs you tick, by name (empty = automatic)
local MobData = require(RS.Shared.MobData)
local mobNames, byLabel = {}, {}
do
	local rows = {}
	for id, d in pairs(MobData) do
		if not d.boss then rows[#rows + 1] = { id = id, lv = d.level or 0, name = d.name or id } end
	end
	table.sort(rows, function(a, b) if a.lv ~= b.lv then return a.lv < b.lv end return a.name < b.name end)
	for _, r in ipairs(rows) do
		local label = ("Lv%d  %s"):format(r.lv, r.name)
		mobNames[#mobNames + 1] = label
		byLabel[label] = r.id
	end
end
Auto:Dropdown({
	Name = "[[target]] ตีเฉพาะมอนที่เลือก",
	Desc = "เว้นว่าง = ให้เลือกเอง",
	Options = mobNames,
	Multi = true,
	Default = {},
	MaxRows = 8,
	Callback = function(selected)
		local set = {}
		for _, label in ipairs(selected or {}) do
			if byLabel[label] then set[byLabel[label]] = true end
		end
		C().OnlyMobs = set
	end,
})

Safe:Slider({
	Name = "[[potion]] ใช้ยาเมื่อเลือดต่ำกว่า",
	Min = 20, Max = 90, Step = 5, Suffix = "%", Default = math.floor(CFG.HealHpFraction * 100),
	Callback = function(v) C().HealHpFraction = v / 100 end,
})
Safe:Slider({
	Name = "[[run]] ถอยเมื่อเลือดต่ำกว่า",
	Min = 25, Max = 80, Step = 5, Suffix = "%", Default = math.floor(CFG.AbortHpFraction * 100),
	Callback = function(v) C().AbortHpFraction = v / 100 end,
})
Safe:Slider({
	Name = "[[moon]] พักเมื่อเลือดต่ำกว่า",
	Desc = "ใช้ตอนที่ไม่ได้สู้อยู่",
	Min = 50, Max = 100, Step = 5, Suffix = "%", Default = math.floor(CFG.RestBelow * 100),
	Callback = function(v) C().RestBelow = v / 100 end,
})
Safe:Slider({
	Name = "[[play]] กลับไปสู้เมื่อเลือดถึง",
	Min = 60, Max = 100, Step = 5, Suffix = "%", Default = math.floor(CFG.ResumeAt * 100),
	Callback = function(v) C().ResumeAt = v / 100 end,
})
Safe:Slider({
	Name = "[[heart]] ต้องทนได้กี่ที",
	Desc = "ไม่ตีมอนที่ฆ่าเราได้เร็วกว่านี้",
	Min = 2, Max = 6, Step = 0.5, Default = CFG.SurvivalHits,
	Callback = function(v) C().SurvivalHits = v end,
})
Safe:Slider({
	Name = "[[people]] มอนรอบเป้าหมายได้ไม่เกิน",
	Min = 0, Max = 5, Step = 1, Default = CFG.MaxHostilesNear,
	Callback = function(v) C().MaxHostilesNear = v end,
})
Safe:Slider({
	Name = "[[clock]] เลิกตีเมื่อนานเกิน",
	Min = 15, Max = 120, Step = 5, Suffix = " s", Default = CFG.GiveUpAfter,
	Callback = function(v) C().GiveUpAfter = v end,
})
Safe:Slider({
	Name = "[[stop]] หยุดเมื่อเหลือชีวิต",
	Min = 1, Max = 3, Step = 1, Default = CFG.MinLives,
	Callback = function(v) C().MinLives = v end,
})
Safe:Button({
	Name = "[[home]] ตั้งจุดพักตรงนี้",
	Desc = "จุดที่วิ่งกลับมาพัก ควรเป็นที่ที่มอนมาไม่ถึง",
	Callback = function()
		local c = lp.Character
		local r = c and c:FindFirstChild("HumanoidRootPart")
		if r then
			C().HomePos = r.Position
			Window:Notify({ Title = "[[home]] ตั้งจุดพักแล้ว", Content = "บันทึกตำแหน่งนี้แล้ว", Type = "Success", Duration = 3 })
		end
	end,
})
Safe:Slider({
	Name = "[[scroll]] ข้ามเควสที่ได้น้อยกว่า",
	Desc = "คิดเป็น % ของ XP ที่เลเวลนี้ต้องใช้",
	Min = 0, Max = 30, Step = 1, Suffix = " %", Default = CFG.QuestMinPct,
	Callback = function(v) C().QuestMinPct = v end,
})
Safe:Slider({
	Name = "[[ruler]] ออกล่าไกลสุด",
	Desc = "0 = ไม่จำกัด",
	Min = 0, Max = 1200, Step = 50, Suffix = " st", Default = CFG.HuntRadius,
	Callback = function(v) C().HuntRadius = v end,
})
Safe:Slider({
	Name = "[[up]] มอนเลเวลสูงกว่าเราได้ไม่เกิน",
	Min = 0, Max = 8, Step = 1, Default = CFG.MaxLevelAbove,
	Callback = function(v) C().MaxLevelAbove = v end,
})
Safe:Slider({
	Name = "[[seed]] ตีเฉพาะมอนใจดีจนถึงเลเวล",
	Min = 1, Max = 30, Step = 1, Default = CFG.PassiveUntil,
	Callback = function(v) C().PassiveUntil = v end,
})
Safe:Toggle({
	Name = "[[warn]] สู้กับบอส",
	Desc = "ปิดไว้ปลอดภัยกว่า มีแค่ 3 ชีวิต",
	Tone = "Risky",
	Flag = "LSA.FarmBosses",
	Default = CFG.FarmBosses,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().FarmBosses = on end,
})
Safe:Button({
	Name = "[[stop]] หยุดฉุกเฉิน",
	Style = "Primary",
	Callback = function()
		C().AutoFarm = false
		if Aster.Flags and Aster.Flags["LSA.AutoFarm"] then Aster.Flags["LSA.AutoFarm"]:Set(false, true) end
		Window:Notify({ Title = "[[stop]] หยุดแล้ว", Content = "ปิดฟาร์มแล้ว", Type = "Warning", Duration = 3 })
	end,
})

Safe:Button({
	Name = "[[cancel]] ปิดระบบทั้งหมด",
	Desc = "หยุดทุกอย่างและปิดหน้าต่างนี้",
	Callback = function()
		C().AutoFarm = false
		task.defer(function()
			if getgenv().LSB_Stop then getgenv().LSB_Stop() end
			if getgenv().LSF_Stop then getgenv().LSF_Stop() end
			if getgenv().LSA_Stop then getgenv().LSA_Stop() end
			Window:Destroy()
			getgenv().LSA_UI = nil
		end)
	end,
})

-- ───────────────────────── Tuning ─────────────────────────
local Tune = Window:Tab({ Name = "[[settings]] ปรับละเอียด", Icon = "None" })
local TL = Tune:AddLeftGroupbox({ Name = "[[clock]] จังหวะเวลา", Icon = "None" })
local TR = Tune:AddRightGroupbox({ Name = "[[target]] การเลือกเป้าหมาย", Icon = "None" })

TL:Slider({
	Name = "[[shield]] กดป้องกันค้างนาน",
	Min = 250, Max = 900, Step = 25, Suffix = " ms", Default = CFG.HoldMs,
	Callback = function(v) C().HoldMs = v end,
})
TL:Slider({
	Name = "[[shield]] กดปัดล่วงหน้า",
	Min = 0, Max = 200, Step = 5, Suffix = " ms", Default = math.floor((CFG.ParryLead or 0.17) * 1000 + 0.5),
	Callback = function(v) C().ParryLead = v / 1000 end,
})
TL:Slider({
	Name = "[[wind]] กดหลบล่วงหน้า",
	Min = 0, Max = 250, Step = 5, Suffix = " ms", Default = CFG.DodgeLeadMs,
	Callback = function(v) C().DodgeLeadMs = v end,
})
TL:Slider({
	Name = "[[wifi]] ชดเชยความหน่วงเน็ต",
	Desc = "1.0 = ชดเชยเต็ม",
	Min = 0, Max = 1.5, Step = 0.05, Default = CFG.PingComp,
	Callback = function(v) C().PingComp = v end,
})
TL:Slider({
	Name = "[[clock]] เลื่อนจังหวะปัด",
	Desc = "บวก = ช้าลง ลบ = เร็วขึ้น",
	Min = -120, Max = 120, Step = 5, Suffix = " ms", Default = math.floor(CFG.ParryBias * 1000),
	Callback = function(v) C().ParryBias = v / 1000 end,
})
TL:Slider({
	Name = "[[ruler]] เผื่อระยะโจมตีของมอน",
	Min = 0, Max = 10, Step = 0.5, Suffix = " st", Default = CFG.RangePad,
	Callback = function(v) C().RangePad = v end,
})
TR:Slider({
	Name = "[[scale]] ให้ความสำคัญกับ XP",
	Desc = "เทียบกับเงิน",
	Min = 0, Max = 2, Step = 0.1, Default = CFG.XpWeight,
	Callback = function(v) C().XpWeight = v end,
})
TR:Slider({
	Name = "[[ruler]] ระยะยืนห่างจากมอน",
	Min = 1, Max = 6, Step = 0.5, Suffix = " st", Default = CFG.StandOff,
	Callback = function(v) C().StandOff = v end,
})

-- ───────────────────────── Status ─────────────────────────
local Status = Window:Tab({ Name = "[[chart]] สถานะ", Icon = "None" })
local SL = Status:AddLeftGroupbox({ Name = "[[person]] ตัวละคร", Icon = "None" })
local SR = Status:AddRightGroupbox({ Name = "[[sword]] การต่อสู้", Icon = "None" })

local function A(name) return lp:GetAttribute(name) end

SL:Label({
	Text = "…",
	UpdateRate = 1,
	Update = function()
		local hum = lp.Character and lp.Character:FindFirstChildOfClass("Humanoid")
		return string.format("Lv %s   Col %s\nHP %d / %d   Lives %s\nKills %s   Deaths %s\nWeapon durability %s / %s\n%s",
			tostring(A("Level")), tostring(A("Col")),
			hum and hum.Health or 0, hum and hum.MaxHealth or 0,
			tostring(A("Lives")), tostring(A("Kills")), tostring(A("Deaths")),
			tostring(A("WeaponDurability")), tostring(A("WeaponMaxDurability")), stats.alert and ("! " .. stats.alert) or "")
	end,
})
SL:Progress({ Name = "[[pick]] เงินค่าเครื่องมือ (550 Col)", Flag = "LSA.Goal.Sword", Default = 0 })
SL:Progress({ Name = "[[coat]] เงินค่าชุดหนัง (580 Col)", Flag = "LSA.Goal.Leather", Default = 0 })

SR:Label({
	Text = "…",
	UpdateRate = 1,
	Update = function()
		return string.format("state            %s\nkills %d   deaths %d   retreats %d   gave up %d\ntelegraphs seen  %d\nparries sent     %d   (mob parried %d)\ndodges sent      %d   skipped %d",
			tostring(stats.state), stats.kills, stats.deaths, stats.retreats, stats.giveups,
			stats.telegraphs, stats.parries, stats.parryStops, stats.dodges, stats.skipped)
	end,
})
SR:Label({
	Text = "…",
	UpdateRate = 1,
	Update = function()
		local cal = getgenv().LSA_Cal or {}
		local kt = stats.kt or { skill = { s = 0, n = 0 }, plain = { s = 0, n = 0 } }
		local function avg(b) return b.n > 0 and ("%.1fs (%d)"):format(b.s / b.n, b.n) or "-" end
		return string.format("Parry landed  %d of %d presses\nCalibration   %s\nSkills        %d cast   per 100 HP: with %s / without %s\nDaily         taken %d, claimed %d\nShop          trips %d, sold %d, bought %d",
			stats.parryOk or 0, stats.parries or 0,
			cal.best and ("best " .. cal.best.key) or (cal.failed and "no profile scored" or "searching"),
			stats.skills or 0, avg(kt.skill), avg(kt.plain),
			stats.dailyTaken or 0, stats.dailyClaimed or 0, stats.shopTrips or 0, stats.sold or 0, stats.bought or 0)
	end,
})
SR:Label({
	Text = "…",
	UpdateRate = 2,
	Update = function()
		local rows = {}
		for k, o in pairs(stats.out or {}) do rows[#rows + 1] = { k = k, n = o.n, h = o.hurt } end
		table.sort(rows, function(a, b) return a.k < b.k end)
		local out = {}
		for _, r in ipairs(rows) do out[#out + 1] = ("%-10s %2d defended, %2d still hurt (%d%%)"):format(r.k, r.n, r.h, r.n > 0 and math.floor(r.h / r.n * 100 + 0.5) or 0) end
		return "Defence results (hurt = still took damage)\n" .. (#out > 0 and table.concat(out, "\n") or "no data yet") .. "\nweapon sheathed when a parry was due: " .. tostring(stats.sheathMiss or 0)
	end,
})
SR:Label({
	Text = "…",
	UpdateRate = 2,
	Update = function()
		local M = getgenv().LSA_M or {}
		if not M.own then return "defence data loading" end
		local seen, rows = {}, {}
		for key in pairs(M.own.atk) do seen[key] = true end
		for key in pairs(M.shared.atk) do seen[key] = true end
		for key in pairs(seen) do
			local n, h = M.atkCounts(key)
			rows[#rows + 1] = { key = key, n = n, h = h }
		end
		table.sort(rows, function(a, b) return a.n > b.n end)
		local out = {}
		for i = 1, math.min(6, #rows) do
			local r = rows[i]
			out[#out + 1] = ("%-28s %3d defended, %2d%% hurt"):format(r.key:sub(1, 28), r.n, r.n > 0 and math.floor(r.h / r.n * 100 + 0.5) or 0)
		end
		local ready, kinds = M.readiness(30, 0.05)
		local kl = {}
		for _, k in ipairs(kinds) do kl[#kl + 1] = ("%s %d x, %d%% hurt"):format(k.kind, k.n, math.floor(k.rate * 100 + 0.5)) end
		return "Defence by attack (saved in files)\n" .. (#out > 0 and table.concat(out, "\n") or "no data yet")
			.. "\nServer verdicts: " .. (function() local t = {} for k, v in pairs(M.res or {}) do t[#t + 1] = k .. " " .. v end table.sort(t) return #t > 0 and table.concat(t, ", ") or "-" end)()
			.. "\nLast timing fix: " .. tostring(M.lastCal or "-")
			.. "\nBy kind: " .. (#kl > 0 and table.concat(kl, "; ") or "-")
			.. "\nBoss-ready: " .. (ready and "YES" or "not yet (every kind needs 30+ samples and 5% hurt or less)")
	end,
})
SR:Label({
	Text = "…",
	UpdateRate = 2,
	Update = function()
		local function top(tbl, n)
			local rows = {}
			for k, v in pairs(tbl or {}) do rows[#rows + 1] = { k = k, v = v } end
			table.sort(rows, function(a, b) return a.v > b.v end)
			local out = {}
			for i = 1, math.min(n, #rows) do out[#out + 1] = rows[i].k .. " " .. rows[i].v end
			return #out > 0 and table.concat(out, ", ") or "-"
		end
		local M = getgenv().LSA_M or {}
		return "Combat events: " .. top(stats.evk, 6) .. "\nSeen right after a parry press: " .. top(M.afterPress, 5) .. "\nServer movement corrections: " .. tostring(stats.corrections or 0)
	end,
})
SR:Label({
	Text = "…",
	UpdateRate = 1,
	Update = function()
		local q = getgenv().LSA_QuestInfo or "…"
		local weapon = lp.Character and lp.Character:GetAttribute("Sheathed") ~= true and "drawn" or "sheathed"
		return "Target  " .. tostring(stats.target or "none"):sub(1, 44) .. "\nWeapon  " .. tostring(lp:GetAttribute("WeaponId")) .. " (" .. weapon .. ")\nQuests\n" .. q
	end,
})
SR:Label({
	Text = "…",
	UpdateRate = 1,
	Update = function()
		local t = getgenv().LSA_Trace or {}
		local out = {}
		for i = math.max(1, #t - 4), #t do out[#out + 1] = t[i] end
		return #out > 0 and table.concat(out, "\n") or "no decisions yet"
	end,
})

local MIRROR_KEYS = { "CamLock", "Sprint", "DefendOnly", "AntiAFK", "AutoDaily", "AutoDodge", "AutoParry", "AutoQuests", "AutoShop", "AutoWeapon", "CalibrateParry", "ESP", "FarmBosses", "Glide", "LevelMode", "QuestTalk", "SellSpareWeapons", "UseSkills" }
task.spawn(function()
	while getgenv().LSA_UI == Window do
		local col = tonumber(A("Col")) or 0
		local f = Aster.Flags
		if f["LSA.Goal.Sword"] then f["LSA.Goal.Sword"]:Set(math.min(col / 550 * 100, 100), true) end
		if f["LSA.Goal.Leather"] then f["LSA.Goal.Leather"]:Set(math.min(col / 580 * 100, 100), true) end
		-- the engine can switch farming off by itself (low HP); keep the switch honest
		-- mirror the engine: whoever changed AutoFarm (a click, the engine's own safety stop, another script), the switch
		-- shows the truth. A click always wins: nothing is repainted for 1.5 s after the last click.
		if f["LSA.AutoFarm"] and f["LSA.AutoFarm"].Value ~= C().AutoFarm and os.clock() - (getgenv().LSA_UIClickAt or 0) > 1.5 then
			f["LSA.AutoFarm"]:Set(C().AutoFarm, true)
		end
		getgenv().LSA_FarmDirty = nil
		-- every other switch mirrors the engine too (a click always wins for 1.5 s)
		if os.clock() - (getgenv().LSA_UIClickAt or 0) > 1.5 then
			for _, k in ipairs(MIRROR_KEYS) do
				local fl = f["LSA." .. k]
				if fl and fl.Value ~= C()[k] and C()[k] ~= nil then fl:Set(C()[k], true) end
			end
		end
		task.wait(1)
	end
end)

-- ───────────────────────── Boss ─────────────────────────
local BossTab = Window:Tab({ Name = "[[crown]] บอส", Icon = "None" })
local BL = BossTab:AddLeftGroupbox({ Name = "[[crown]] บอสประจำชั้น", Icon = "None" })
local BR = BossTab:AddRightGroupbox({ Name = "[[flag]] เงื่อนไขก่อนสู้บอส", Icon = "None" })
BL:Label({
	Text = "…",
	UpdateRate = 1,
	Update = function()
		local B = getgenv().LSB
		if not B then return "boss module missing" end
		return ("Status: %s\nLast result: %s\n%s"):format(tostring(B.status), tostring(B.result), tostring(B.fight or ""))
	end,
})
BL:Toggle({
	Name = "[[crown]] ไปสู้บอส (ลอง 1 ครั้ง)",
	Desc = "จะล็อกไว้จนกว่าเงื่อนไขด้านขวาครบ",
	Flag = "LSB.Enabled",
	Default = false,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() if getgenv().LSB_CFG then getgenv().LSB_CFG.Enabled = on end end,
})
BL:Toggle({
	Name = "[[warn]] ไม่สนเงื่อนไข (อันตราย)",
	Desc = "บอสฆ่าตัวเลเวลต่ำได้ใน 2-3 ที",
	Tone = "Risky",
	Default = false,
	Callback = function(on) if getgenv().LSB_CFG then getgenv().LSB_CFG.IgnoreGates = on end end,
})
BR:Label({
	Text = "…",
	UpdateRate = 2,
	Update = function()
		local B = getgenv().LSB
		if not B then return "boss module missing" end
		local ok, all, gates = pcall(B.checkGates)
		if not ok then return "gates unreadable: " .. tostring(all):sub(1, 60) end
		local lines = {}
		for _, g in ipairs(gates) do lines[#lines + 1] = ("%s  %s  (%s)"):format(g.ok and "[OK]" or "[ -- ]", g.name, tostring(g.have)) end
		return table.concat(lines, "\n") .. "\n\n" .. (all and "READY" or "LOCKED")
	end,
})
task.spawn(function()
	while getgenv().LSA_UI == Window do
		local fl = Aster.Flags and Aster.Flags["LSB.Enabled"]
		local cfg = getgenv().LSB_CFG
		if fl and cfg and fl.Value ~= cfg.Enabled and os.clock() - (getgenv().LSA_UIClickAt or 0) > 1.5 then fl:Set(cfg.Enabled, true) end
		task.wait(1)
	end
end)

-- ───────────────────────── Gear plan ─────────────────────────
local Gear = Window:Tab({ Name = "[[pack]] อุปกรณ์", Icon = "None" })
local G = Gear:AddLeftGroupbox({ Name = "[[coin]] ลำดับการซื้อของ", Icon = "None" })
G:Paragraph({
	Name = "[[list]] ลำดับ",
	Content = "1) Iron Sword  400 Col  ตีแรงขึ้น 15%\n2) ชุดหนัง  หมวก 120  กางเกง 200  เสื้อ 260\n3) Healing Potion  ขวดละ 80 Col",
})
G:Paragraph({
	Name = "[[star]] หาเงินเร็วขึ้นทีหลัง",
	Content = "ชั้น 2 ขึ้นไป ตกปลาแล้วมีโอกาสได้ Cardinal Heart  ขายได้ราว 30,000 Col ต่อดวง",
})

-- ───────────────────────── Travel & visuals ─────────────────────────
local Trav = Window:Tab({ Name = "[[compass]] เดินทาง", Icon = "None" })
local TG = Trav:AddLeftGroupbox({ Name = "[[compass]] เดินไปที่", Icon = "None" })
local TV = Trav:AddRightGroupbox({ Name = "[[eye]] การมองเห็นและความเร็ว", Icon = "None" })

for _, name in ipairs(getgenv().LSA_API.places()) do
	local risky = name:find("Boss") or name:find("Labyrinth")
	TG:Button({
		Name = name,
		Desc = risky and "ไกลมากและผ่านถิ่นมอน ไม่มีใครสู้ให้ระหว่างทาง" or nil,
		Style = "Primary",
		Callback = function()
			if getgenv().LSA_API.goTo(name) then
				if getgenv().LSA_UI_FarmFlag then getgenv().LSA_UI_FarmFlag:Set(false, true) end
				Window:Notify({ Title = "[[compass]] เดินทาง", Content = "กำลังไป " .. name, Type = "Success", Duration = 3 })
			end
		end,
	})
end
TG:Button({
	Name = "[[cancel]] ยกเลิกการเดิน",
	Callback = function() getgenv().LSA_M.travelGoal = nil Window:Notify({ Title = "[[compass]] เดินทาง", Content = "ยกเลิกแล้ว", Type = "Warning", Duration = 2 }) end,
})
TV:Toggle({
	Name = "[[target]] ล็อกกล้องไปที่เป้าหมาย",
	Desc = "กล้องอยู่หลังตัวละคร ฟันไม่ผิดตัว ปิดถ้าอยากหมุนเอง",
	Flag = "LSA.CamLock",
	Default = CFG.CamLock,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().CamLock = on end,
})
TV:Toggle({
	Name = "[[run]] วิ่งตอนเดินทาง",
	Flag = "LSA.Sprint",
	Default = CFG.Sprint,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().Sprint = on end,
})
TV:Toggle({
	Name = "[[speed]] เคลื่อนที่เร็วขึ้น",
	Desc = "ถ้าเกมดึงกลับ 3 ครั้งจะปิดเอง",
	Flag = "LSA.Glide",
	Default = CFG.Glide,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().Glide = on end,
})
TV:Slider({
	Name = "[[speed]] ความเร็ว",
	Min = 16, Max = 26, Step = 1, Suffix = " st/s", Default = CFG.GlideSpeed,
	Callback = function(v) C().GlideSpeed = v end,
})
TV:Toggle({
	Name = "[[eye]] แสดงชื่อและเลือดมอน",
	Flag = "LSA.ESP",
	Default = CFG.ESP,
	Callback = function(on) getgenv().LSA_UIClickAt = os.clock() C().ESP = on end,
})
TV:Slider({
	Name = "[[eye]] มองเห็นไกล",
	Min = 40, Max = 400, Step = 10, Suffix = " st", Default = CFG.ESPRange,
	Callback = function(v) C().ESPRange = v end,
})

Window:Notify({
	Title = "Link Start Auto",
	Content = (getgenv().LSA_M or {}).touch and "แตะปุ่มลอย เพื่อเปิด/ปิดหน้าต่างนี้" or "กด Ctrl ขวา หรือปุ่มลอย เพื่อเปิด/ปิดหน้าต่างนี้",
	Type = "Success",
	Duration = 6,
})

-- the farm screen: optional, and an error in it never stops the panel or the farm
if isfile(DIR .. "Screen.lua") then
	local ok, e = pcall(function() loadstring(readfile(DIR .. "Screen.lua"), "=LinkStartScreen")() end)
	if not ok then warn("farm screen: " .. tostring(e)) end
end
