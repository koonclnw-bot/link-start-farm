--!nocheck
--[[
  Link Start — the farm screen: one calm, almost still page with big letters, shown while the light mode is on (no 3D picture).
  Top: this character (Roblox picture, name, what it does, Col, hearts, things in the bag).  Below: every character that farms on
  this computer, read from the small status files each of them writes (LinkStart/status_<UserId>.json), and the sum of all.
  It only READS the farm: nothing here moves, clicks or changes a setting, and an error here can never stop the farm.
  Optional: LinkStart/names.json  { "<UserId>": "Farm 1" }  gives the characters short names.
]]
local Players, HS = game:GetService("Players"), game:GetService("HttpService")
local lp = Players.LocalPlayer
if getgenv().LSS and getgenv().LSS.stop then pcall(getgenv().LSS.stop) end
local S = { on = false, menu = false, errors = 0 }
getgenv().LSS = S
local alive = true
local hui = gethui and gethui() or game:GetService("CoreGui")
local DIR = "LinkStart/"

local BG, CARD, LINE = Color3.fromRGB(18, 24, 32), Color3.fromRGB(28, 37, 48), Color3.fromRGB(48, 63, 80)
local TEXT, DIM = Color3.fromRGB(232, 238, 243), Color3.fromRGB(160, 176, 190)
local GOLD, RED, GREEN, AMBER = Color3.fromRGB(240, 208, 140), Color3.fromRGB(238, 140, 134), Color3.fromRGB(127, 203, 191), Color3.fromRGB(232, 184, 110)
local CELLS, CHIPS = 12, 6

local Icons, Items, Bag = {}, {}, nil
pcall(function() Icons = require(game:GetService("ReplicatedStorage").Shared.UIAssets).Icons end)
pcall(function() Items = require(game:GetService("ReplicatedStorage").Shared.ItemData).Items end)
pcall(function() Bag = require(lp:WaitForChild("PlayerScripts", 10):WaitForChild("InventoryState", 10)) end)
local names = {}
pcall(function() names = HS:JSONDecode(readfile(DIR .. "names.json")) end)

local function commas(n)
	local t = tostring(math.floor(tonumber(n) or 0)):reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (t:gsub("^,", ""))
end
local function doing()
	local G, F, f = getgenv().LSG, getgenv().LSF_Stats or {}, getgenv().LSF_CFG
	local raw = f and f.Enabled and F.state or G and G.on and G.status or getgenv().LSA_CFG and getgenv().LSA_CFG.AutoFarm and "กำลังฟาร์มมอน" or "หยุดอยู่"
	return getgenv().LS_PLAIN and getgenv().LS_PLAIN(raw) or tostring(raw)
end

-- ───────── what this character has, written down for the other windows and for the Discord report ─────────
local function mine()
	local h = lp.Character and lp.Character:FindFirstChildOfClass("Humanoid")
	local d = { uid = lp.UserId, name = lp.Name, t = os.time(), place = game.PlaceId, lv = lp:GetAttribute("Level"), col = lp:GetAttribute("Col"),
		lives = lp:GetAttribute("Lives"), hp = h and math.floor(h.Health) or nil, mx = h and math.floor(h.MaxHealth) or nil, hearts = 0, doing = doing(), things = {} }
	local count = {}
	for _, e in ipairs(Bag and Bag.items or {}) do count[e.id] = (count[e.id] or 0) + (tonumber(e.count) or 1) end
	d.hearts = count.LifeCrystal or 0
	count.LifeCrystal = nil
	for id, n in pairs(count) do
		local it = Items[id]
		if it and (it.kind == "Material" or it.kind == "Consumable") and id:sub(1, 6) ~= "Memory" then
			d.things[#d.things + 1] = { id = id, name = tostring(it.name or id):gsub(" Lv%. %d+$", ""), n = n, w = (tonumber(it.sell) or 0) * n }
		end
	end
	table.sort(d.things, function(a, b) if a.w ~= b.w then return a.w > b.w end return a.id < b.id end)
	return d
end
local function write(d)
	if type(d.col) ~= "number" then return end -- not in the world yet: the last known numbers stay
	writefile(DIR .. "status_" .. lp.UserId .. ".json", HS:JSONEncode(d))
end

-- ───────── everybody on this computer ─────────
local files, filesAt = {}, -1e9
local function everybody()
	if os.clock() - filesAt > 30 then
		filesAt = os.clock()
		local found = {}
		local ok, l = pcall(listfiles, "LinkStart")
		for _, p in ipairs(ok and type(l) == "table" and l or {}) do
			local uid = tostring(p):match("status_(%d+)%.json$")
			if uid then found[uid] = true end
		end
		for uid in pairs(names) do found[uid] = true end
		files = {}
		for uid in pairs(found) do files[#files + 1] = uid end
	end
	local list = {}
	for _, uid in ipairs(files) do
		local ok, d = pcall(function() return HS:JSONDecode(readfile(DIR .. "status_" .. uid .. ".json")) end)
		if ok and type(d) == "table" and d.uid then list[#list + 1] = d end -- a file caught half written is simply read again next time
	end
	local function key(d) return tostring(names[tostring(d.uid)] or "~" .. tostring(d.name)) end
	table.sort(list, function(a, b) return key(a) < key(b) end)
	return list
end

-- ───────── the page (drawn once, only texts change) ─────────
local gui, back, ui = nil, nil, {}
local function mk(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do o[k] = v end
	o.Parent = parent
	return o
end
local function label(parent, x, y, w, h, size, color, right, bold)
	return mk("TextLabel", { BackgroundTransparency = 1, Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), Text = "", TextSize = size, TextColor3 = color,
		Font = bold and Enum.Font.GothamBold or Enum.Font.GothamMedium, TextXAlignment = right and Enum.TextXAlignment.Right or Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd }, parent)
end
local function round(o, r) mk("UICorner", { CornerRadius = UDim.new(0, r) }, o) end
local function card(parent, x, y, w, h)
	local f = mk("Frame", { Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), BackgroundColor3 = CARD, BorderSizePixel = 0 }, parent)
	round(f, 10)
	return f
end
local function setIcon(img, ic)
	if type(ic) == "table" then img.Image, img.ImageRectOffset, img.ImageRectSize = ic[1] or "", ic[2] or Vector2.zero, ic[3] or Vector2.zero else img.Image = tostring(ic or "") end
end
local function icon(parent, x, y, s, ic, color)
	local i = mk("ImageLabel", { Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(s, s), BackgroundTransparency = 1, ImageColor3 = color }, parent)
	setIcon(i, ic)
	return i
end
local function face(parent, x, y, s)
	local i = mk("ImageLabel", { Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(s, s), BackgroundColor3 = LINE, BorderSizePixel = 0 }, parent)
	round(i, s)
	return i
end
local function picture(uid) return ("rbxthumb://type=AvatarHeadShot&id=%s&w=150&h=150"):format(tostring(uid)) end
local base = setmetatable({}, { __mode = "k" }) -- Roblox draws Thai letters a good deal smaller than Latin ones of the same size: they get a bigger one
local function set(o, k, v)
	if o[k] == v then return end -- an unchanged text costs nothing
	o[k] = v
	if k == "Text" then
		base[o] = base[o] or o.TextSize
		o.TextSize = v:find("\224[\184\185]") and math.floor(base[o] * 1.3) or base[o]
	end
end

local function button(parent, x, y, w, text, fn)
	local b = mk("TextButton", { Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, 40), BackgroundColor3 = LINE, BorderSizePixel = 0, AutoButtonColor = true,
		Text = text, TextSize = 25, TextColor3 = TEXT, Font = Enum.Font.GothamBold }, parent)
	round(b, 8)
	b.Activated:Connect(function() pcall(fn) end)
	return b
end

local function build()
	for _, n in ipairs({ "LS_Screen", "LS_ScreenBack" }) do local old = hui:FindFirstChild(n) if old then old:Destroy() end end
	gui = mk("ScreenGui", { Name = "LS_Screen", IgnoreGuiInset = true, ResetOnSpawn = false, DisplayOrder = 1500, Enabled = false }, hui)
	local sheet = mk("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = BG, BorderSizePixel = 0, Active = false }, gui)
	local page = mk("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(800, 600), BackgroundTransparency = 1 }, sheet)
	local fit = mk("UIScale", {}, page)
	local function refit()
		local v = gui and gui.AbsoluteSize or Vector2.new(800, 600)
		if v.X > 50 and v.Y > 50 then fit.Scale = math.min(v.X / 800, v.Y / 600) end
	end
	refit()
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(refit)

	ui.face = face(page, 20, 16, 96)
	ui.face.Image = picture(lp.UserId)
	ui.name = label(page, 132, 14, 300, 38, 32, TEXT, false, true)
	ui.doing = label(page, 132, 52, 300, 30, 23, GREEN)
	ui.life = label(page, 132, 84, 300, 28, 20, DIM)
	icon(page, 446, 24, 44, Icons.col, GOLD)
	ui.col = label(page, 498, 14, 282, 64, 54, GOLD, true, true)
	icon(page, 446, 80, 32, Icons.itemHeart, RED)
	ui.hearts = label(page, 498, 76, 282, 40, 32, RED, true, true)

	ui.chips = {}
	for i = 1, CHIPS do
		local c = card(page, 20 + (i - 1) % 3 * 256, 126 + math.floor((i - 1) / 3) * 48, 248, 42)
		ui.chips[i] = { box = c, icon = icon(c, 10, 8, 26, "", GREEN), name = label(c, 44, 0, 136, 42, 19, TEXT), n = label(c, 180, 0, 58, 42, 24, TEXT, true, true) }
	end
	ui.cells = {}
	for i = 1, CELLS do
		local c = card(page, 20 + (i - 1) % 2 * 384, 230 + math.floor((i - 1) / 2) * 52, 376, 48)
		ui.cells[i] = { box = c, face = face(c, 6, 4, 40), name = label(c, 56, 1, 160, 25, 22, TEXT, false, true), doing = label(c, 56, 24, 170, 22, 16, DIM),
			col = label(c, 200, 0, 116, 48, 27, GOLD, true, true), heart = icon(c, 322, 14, 20, Icons.itemHeart, RED), n = label(c, 340, 0, 28, 48, 22, RED, true, true) }
	end
	ui.sumText = label(page, 20, 548, 150, 44, 23, TEXT, false, true)
	icon(page, 172, 554, 32, Icons.col, GOLD)
	ui.sum = label(page, 210, 546, 200, 48, 36, GOLD, false, true)
	icon(page, 416, 556, 28, Icons.itemHeart, RED)
	ui.sumHearts = label(page, 450, 546, 70, 48, 32, RED, false, true)
	button(page, 532, 550, 100, "เมนู", function() S.openMenu(true) end)
	button(page, 640, 550, 140, "ดูภาพเกม", function()
		pcall(function() local y = DIR .. "light_on_" .. lp.UserId .. ".txt" if isfile(y) then delfile(y) end end)
		getgenv().LSG.light(false)
	end)
	back = mk("ScreenGui", { Name = "LS_ScreenBack", IgnoreGuiInset = true, ResetOnSpawn = false, DisplayOrder = 1500, Enabled = false }, hui)
	button(back, 0, 0, 220, "กลับหน้าจอฟาร์ม", function() S.openMenu(false) end).Position = UDim2.new(1, -236, 1, -56)
end

local function others(visible) -- our own panel and fish table: not drawn while the page covers them
	local a, t = hui:FindFirstChild("AsterUI", true), hui:FindFirstChild("LSF_Table")
	if a and a:IsA("ScreenGui") then set(a, "Enabled", visible) end
	if t and t:IsA("ScreenGui") then
		if not visible then set(t, "Enabled", false) elseif S.tableOff then t.Enabled = (getgenv().LSF_CFG or {}).Enabled == true end
	end
	S.tableOff = not visible
end

local function draw(me)
	set(ui.name, "Text", tostring(names[tostring(lp.UserId)] or lp.Name))
	local code = 0
	pcall(function() code = game:GetService("GuiService"):GetErrorCode().Value end)
	set(ui.doing, "Text", code ~= 0 and "เน็ตหลุด กำลังกลับเข้าเกม" or me.doing)
	set(ui.doing, "TextColor3", code ~= 0 and RED or GREEN)
	set(ui.life, "Text", ("เลือด %d/%d   ชีวิต %s   เลเวล %s"):format(me.hp or 0, me.mx or 0, tostring(me.lives or "-"), tostring(me.lv or "-")))
	set(ui.life, "TextColor3", (me.hp or 0) < (me.mx or 0) * 0.5 and RED or DIM)
	set(ui.col, "Text", commas(me.col))
	set(ui.hearts, "Text", tostring(me.hearts))
	for i, c in ipairs(ui.chips) do
		local th = me.things[i]
		set(c.box, "Visible", th ~= nil)
		if th then
			if i == CHIPS and #me.things > CHIPS then
				local rest = 0
				for k = CHIPS, #me.things do rest += me.things[k].n end
				th = { id = "", name = "อย่างอื่นรวม", n = rest }
			end
			set(c.name, "Text", th.name)
			set(c.n, "Text", tostring(th.n))
			if c.id ~= th.id then
				c.id = th.id
				local it = Items[th.id]
				setIcon(c.icon, it and (it.listIcon and Icons[it.listIcon] or it.icon and Icons[it.icon]) or Icons.inventory)
			end
		end
	end
	local list = everybody()
	local sum, hearts, now = 0, 0, os.time()
	for _, d in ipairs(list) do
		if d.uid == lp.UserId then d.col, d.hearts, d.doing, d.t = me.col, me.hearts, me.doing, me.t end
		sum += tonumber(d.col) or 0
		hearts += tonumber(d.hearts) or 0
	end
	for i, c in ipairs(ui.cells) do
		local d = list[i]
		set(c.box, "Visible", d ~= nil)
		if d then
			if c.uid ~= d.uid then c.uid = d.uid c.face.Image = picture(d.uid) end
			local age = now - (tonumber(d.t) or 0)
			local st, color = tostring(d.doing), GREEN
			if age > 240 then st, color = "ปิดอยู่", DIM elseif age > 45 then st, color = "กำลังเข้าเกม", AMBER end
			if st:find("หยุด") then color = AMBER end
			set(c.name, "Text", tostring(names[tostring(d.uid)] or d.name))
			set(c.name, "TextColor3", d.uid == lp.UserId and GREEN or age > 240 and DIM or TEXT)
			set(c.doing, "Text", st)
			set(c.doing, "TextColor3", color)
			set(c.col, "Text", commas(d.col))
			set(c.heart, "Visible", (tonumber(d.hearts) or 0) > 0)
			set(c.n, "Text", (tonumber(d.hearts) or 0) > 0 and tostring(d.hearts) or "")
		end
	end
	set(ui.sumText, "Text", ("รวม %d ตัว"):format(#list))
	set(ui.sum, "Text", commas(sum))
	set(ui.sumHearts, "Text", tostring(hearts))
end

function S.show(on)
	S.on, S.menu = on == true, false
	if S.on and not (gui and gui.Parent) then build() end
	if gui then gui.Enabled = S.on end
	if back then back.Enabled = false end
	others(not S.on)
	if S.on then S.now = true end
end
function S.openMenu(open)
	if not S.on then return end
	S.menu = open == true
	gui.Enabled, back.Enabled = not S.menu, S.menu
	others(S.menu)
	local W = getgenv().LSA_UI
	if S.menu and W and W.Open == false then pcall(function() W:Toggle() end) end
	S.now = true
end
function S.stop()
	alive = false
	S.on = false
	pcall(others, true)
	for _, n in ipairs({ "LS_Screen", "LS_ScreenBack" }) do local old = hui:FindFirstChild(n) if old then old:Destroy() end end
end
local key = game:GetService("UserInputService").InputBegan:Connect(function(i)
	if alive and S.on and i.KeyCode == Enum.KeyCode.RightControl then task.defer(function() pcall(S.openMenu, not S.menu) end) end
end)

task.spawn(function()
	local drawn, saved = -1e9, -1e9
	while alive and getgenv().LSS == S do
		if S.now or os.clock() - drawn >= 2 then
			S.now = nil
			drawn = os.clock()
			local ok, e = pcall(function()
				local me = mine()
				if os.clock() - saved >= 10 then saved = os.clock() write(me) end
				if S.on and not S.menu then others(false) draw(me) end
			end)
			if not ok then S.errors += 1 S.lastError = tostring(e) end
		end
		task.wait(0.25)
	end
	key:Disconnect()
end)
if getgenv().LSG and getgenv().LSG.lightOn then S.show(true) end
