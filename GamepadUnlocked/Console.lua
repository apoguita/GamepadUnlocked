local _, ns = ...
local CK = ns.Chat
local K = CK.ConfigKit
local KC = K.C

-- Gamepad Unlocked's settings window: its own frame, worked with the controller, the keyboard or the
-- mouse. 820 x 580: a header, tabs across the top (LB / RB), and in each tab a rail of sections, the
-- section's list of settings and a detail panel that explains the one with the focus (or, in its
-- place, a picker: a list to choose from); a help bar at the bottom says what each button does
-- there, and a click on a hint presses it.
--
--   D-pad, left stick   move the focus; Left and Right change a value, or go to the rail
--   A                   change, open, choose
--   B                   back: from the list to the rail, from the rail out
--   X, Y                a row's own extras, when the help bar names them
--   LB / RB             the tab before / after
--
-- Ported from Easy Controller - Forever by moust4ki (MIT; Chat/LICENSE-EasyController.txt): its
-- ConfigWindow.lua, the window of its configuration panel and its pages made of sections, and the
-- parts of its ConfigKit.lua in Chat/Kit.lua. What is Gamepad Unlocked's own: the tabs, the drawn
-- controller of the bars' tabs (ConsolePad.lua), the settings of the others (ConsolePages.lua),
-- and the way it takes the controller: like the quick phrases window (Chat/Phrases.lua),
-- hidden buttons bound with priority, out of combat only, with the bar letting go of its own
-- buttons for that long (Bindings:Suspend) and taking them back when it closes. A fight closes it.
local C = {}
ns.Console = C

local W, H = 1100, 640
C.TABS = {}  -- { key, label }, in order (ConsolePages.lua)
C.pages = {} -- [key] = the tab's page

local function state()
	return ns.db.console
end

function C:IsOpen()
	return (self.frame and self.frame:IsShown()) or false
end

function C:Page()
	return self.pages[self.tab]
end

-- A tab of sections: def = { key, label, sections = { { key, label, tip, rows = function(b, page) } } }
function C:AddTab(def)
	self.TABS[#self.TABS + 1] = def
	self.pages[def.key] = C.NewRailPage(def)
end

-- A tab of another kind (ConsolePad.lua: the drawn controller): def = { key, label }, and a page
-- with Build(parent), Show, Hide, Render, Press(name) -> handled, Help, Crumb
function C:AddPage(def, page)
	self.TABS[#self.TABS + 1] = def
	self.pages[def.key] = page
end

-- Opens the window on a button of a bar (a click on it on the bar)
function C:OpenButton(set, index)
	local key = "mappings"
	local page = self.pages[key]
	if not page then return self:Open() end
	if page.Select then page:Select(set or 0) end
	if page.FocusButton then page:FocusButton(index) end
	if self:IsOpen() then self:SetTab(key) else self:Open(key) end
end

---------------------------------------------------------------------------
-- Transient states, shared by every page: a destructive button armed (a second A does it; B, a
-- move or 4 s let it go), a short message in the help bar's crumb (cyan, 1.8 s)
---------------------------------------------------------------------------
function C:Arm(id)
	self.armed = id
	self.armToken = (self.armToken or 0) + 1
	local token = self.armToken
	C_Timer.After(4, function()
		if self.armToken == token and self.armed == id then
			self.armed = nil
			if self:IsOpen() then self:Render() end
		end
	end)
end

function C:IsArmed(id)
	return self.armed ~= nil and self.armed == id
end

function C:Disarm()
	self.armed = nil
end

function C:Toast(text, warn)
	self.toast = { text = text, color = warn and KC.warn or KC.info }
	self.toastToken = (self.toastToken or 0) + 1
	local token = self.toastToken
	C_Timer.After(2.5, function()
		if self.toastToken == token then
			self.toast = nil
			if self:IsOpen() then self:Render() end
		end
	end)
	if self:IsOpen() then self:Render() end
end

---------------------------------------------------------------------------
-- The pages made of sections: a rail of sections (190), the section's list (520), a detail panel
-- (330) or the picker in its place. Wide enough that a job's name is read whole.
---------------------------------------------------------------------------
local RailPage = {}
RailPage.__index = RailPage
C.RailPage = RailPage

local RAIL_W, LIST_W, DETAIL_W, GAP, BODY_H = 190, 520, 330, 12, 484
local BUDGET = BODY_H - 4
local HEIGHT = { header = 32, check = 36, choice = 36, slider = 36, value = 36, button = 42 }
local FOCUSABLE = { check = true, choice = true, slider = true, value = true, button = true }

function C.NewRailPage(def)
	return setmetatable({ def = def, zone = "list", section = 1, focusId = {}, focusIndex = {}, focusNext = {},
		focusPrev = {}, start = {} }, RailPage)
end

-- The rows of a section: b.header(text), b.info(text), and b.check, b.choice, b.slider, b.button,
-- b.value, each given a table:
--   check   { label, tip, get, set }
--   choice  { label, tip, text, step(delta) }       < value >, Left / Right step it, A steps on
--   slider  { label, tip, get, set, min, max, stepSize, fmt }
--   button  { label, tip, func, danger (asks again), verb }
--   value   { label, tip, text, onA, verb }          a value in a chip, A does something with it
-- and on any of them: id (keeps the focus when the list changes), disabled, indent, title (the
-- detail's), extra (its cyan line), onX / xVerb, onY / yVerb.
local function builder()
	local rows, b = {}, {}
	local function add(row)
		rows[#rows + 1] = row
		return row
	end
	function b.header(label) return add({ kind = "header", label = label }) end
	function b.info(text) return add({ kind = "info", label = text }) end
	for _, kind in ipairs({ "check", "choice", "slider", "button", "value" }) do
		b[kind] = function(o)
			o.kind = kind
			return add(o)
		end
	end
	return rows, b
end
C.builder = builder

local function resolve(v)
	if type(v) == "function" then return v() end
	return v
end

local function focusable(row)
	return row and FOCUSABLE[row.kind] and not resolve(row.disabled) or false
end

function RailPage:Section()
	return self.def.sections[self.section] or self.def.sections[1]
end

function RailPage:Rebuild()
	local rows, b = builder()
	local sec = self:Section()
	if sec and sec.rows then sec.rows(b, self) end
	self.rows = rows
end

-- The row with the focus: the one last focused in this section (by its id), else, gone, the row
-- after it or the one before it, else near its place, else the first
function RailPage:FocusIndex()
	local rows, key = self.rows, self:Section().key
	local at = self.focusIndex[key]
	if self.focusId[key] == nil and at and rows[at] and rows[at].id == nil and focusable(rows[at]) then return at end
	local ids = { self.focusId[key], self.focusNext[key], self.focusPrev[key] }
	for n = 1, 3 do
		local id = ids[n]
		if id then
			for i, row in ipairs(rows) do
				if row.id == id and focusable(row) then return i end
			end
		end
	end
	local near = self.focusIndex[key]
	if near then
		for i = math.min(near, #rows), 1, -1 do
			if focusable(rows[i]) then return i end
		end
	end
	for i, row in ipairs(rows) do
		if focusable(row) then return i end
	end
end

function RailPage:SetFocus(i)
	local rows = self.rows
	local row = rows[i]
	if not row then return end
	local key = self:Section().key
	self.focusId[key], self.focusIndex[key] = row.id, i
	local function neighbour(step)
		local j = i + step
		while rows[j] and not focusable(rows[j]) do j = j + step end
		return rows[j] and rows[j].id
	end
	self.focusNext[key], self.focusPrev[key] = neighbour(1), neighbour(-1)
end

function RailPage:RowHeight(row)
	if row.kind == "info" then return row.height or 44 end
	return HEIGHT[row.kind] or 36
end

-- The row with the focus, or nil
function RailPage:FocusedRow()
	return self.rows and self.rows[self:FocusIndex() or 0]
end

---------------------------------------------------------------------------
-- Building the page
---------------------------------------------------------------------------
local function arrow(parent, text, page, row, delta)
	local a = CK.NewFrame("Button", nil, parent)
	a:SetSize(22, 22)
	a.box = K.Box(a, 4, 1, "ARTWORK")
	a.box:SetPoints(a)
	a.text = K.Text(a, 13, KC.dimGold)
	a.text:SetPoint("CENTER", 0, 0)
	a.text:SetJustifyH("CENTER")
	a.text:SetText(text)
	a:SetScript("OnClick", function() page:ClickRow(row, delta) end)
	return a
end

local function newRow(page, n)
	local r = CK.NewFrame("Button", nil, page.list)
	r:SetWidth(LIST_W)
	r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	r.sel = CK.UIKit.nineSlice(r, "ck_select", 128, 32, 10, 10, "ARTWORK")
	-- A section's title
	r.head = K.Text(r, 15, KC.title)
	r.head:SetPoint("BOTTOMLEFT", 2, 7)
	r.headLine = K.Solid(r, KC.line2, 1, "BORDER")
	r.headLine:SetHeight(1)
	r.headLine:SetPoint("BOTTOMLEFT", 0, 2)
	r.headLine:SetPoint("BOTTOMRIGHT", 0, 2)
	-- An explanation
	r.info = K.ChatText(r, 14, KC.help)
	r.info:SetPoint("TOPLEFT", 10, -8)
	r.info:SetWidth(LIST_W - 20)
	r.info:SetWordWrap(true)
	r.info:SetSpacing(6)
	-- A setting: its label, its control on the right
	r.indentLine = K.Solid(r, KC.line1, 1, "BORDER")
	r.indentLine:SetWidth(1)
	r.indentLine:SetPoint("TOPLEFT", 18, 0)
	r.indentLine:SetPoint("BOTTOMLEFT", 18, 0)
	r.label = K.Text(r, 16, KC.cream)
	-- A value in a chip
	r.chip = CK.NewFrame("Frame", nil, r)
	r.chip:SetHeight(24)
	r.chip.box = K.Box(r.chip, 4, 1, "ARTWORK")
	r.chip.box:SetPoints(r.chip)
	r.chip.box:SetColors(KC.controlBg, 1, KC.control, 1)
	r.chip.icon = K.RoundIcon(r.chip, 18, "OVERLAY")
	r.chip.icon:SetPoint("LEFT", 4, 0)
	r.chip.text = K.Text(r.chip, 15, KC.cream)
	r.chip.text:SetPoint("CENTER", 0, 0)
	-- < value >
	r.choice = CK.NewFrame("Frame", nil, r)
	r.choice:SetHeight(22)
	r.left = arrow(r.choice, "<", page, r, -1)
	r.left:SetPoint("LEFT")
	r.right = arrow(r.choice, ">", page, r, 1)
	r.right:SetPoint("RIGHT")
	r.value = K.Text(r.choice, 15, KC.cream)
	r.value:SetPoint("LEFT", r.left, "RIGHT", 4, 0)
	r.value:SetPoint("RIGHT", r.right, "LEFT", -4, 0)
	r.value:SetJustifyH("CENTER")
	-- The box, always on the right
	r.box = CK.NewFrame("Button", nil, r)
	r.box:SetSize(24, 24)
	r.box.frame = K.Box(r.box, 3, 2, "ARTWORK")
	r.box.frame:SetPoints(r.box)
	r.box.tick = r.box:CreateTexture(nil, "OVERLAY")
	r.box.tick:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
	r.box.tick:SetPoint("CENTER", 0, 0)
	r.box.tick:SetSize(26, 26)
	r.box.tick:SetVertexColor(KC.focus[1], KC.focus[2], KC.focus[3])
	r.box:SetScript("OnClick", function() page:ClickRow(r) end)
	-- A slider: its track, the filled part, the handle, the value
	r.slider = CK.NewFrame("Button", nil, r)
	r.slider:SetHeight(16)
	r.slider.value = K.Text(r.slider, 15, KC.cream)
	r.slider.value:SetPoint("RIGHT")
	r.slider.value:SetWidth(48)
	r.slider.value:SetJustifyH("RIGHT")
	r.slider.track = CK.NewFrame("Frame", nil, r.slider)
	r.slider.track:SetPoint("LEFT")
	r.slider.track:SetPoint("RIGHT", -56, 0)
	r.slider.track:SetHeight(8)
	r.slider.trackBox = K.Box(r.slider.track, 4, 1, "ARTWORK")
	r.slider.trackBox:SetPoints(r.slider.track)
	r.slider.fill = K.Solid(r.slider.track, KC.fill, 1, "ARTWORK", 3)
	r.slider.fill:SetPoint("TOPLEFT", 1, -1)
	r.slider.fill:SetPoint("BOTTOMLEFT", 1, 1)
	r.slider.handle = K.Solid(r.slider.track, KC.dimGold, 1, "OVERLAY")
	r.slider.handle:SetSize(14, 16)
	r.slider:SetScript("OnMouseDown", function(self)
		local x = GetCursorPosition() / self:GetEffectiveScale()
		local left, width = self.track:GetLeft(), self.track:GetWidth()
		if left and width and width > 0 then page:SlideRow(r, (x - left) / width) end
	end)
	-- A button row's button
	r.btn = K.Button(r, 15)
	r.btn:SetScript("OnClick", function() page:ClickRow(r) end)
	r:SetScript("OnClick", function(self, button)
		page:ClickRow(self, button == "RightButton" and -1 or nil)
	end)
	page.rowsUI[n] = r
	return r
end

function RailPage:Build(parent)
	local f = CK.NewFrame("Frame", nil, parent)
	f:SetAllPoints()
	f:Hide()
	self.frame = f
	local page = self

	-- The rail of sections
	local rail = CK.NewFrame("Frame", nil, f)
	rail:SetPoint("TOPLEFT")
	rail:SetSize(RAIL_W, BODY_H)
	local line = K.Solid(rail, KC.line3, 1, "BORDER")
	line:SetPoint("TOPRIGHT")
	line:SetPoint("BOTTOMRIGHT")
	line:SetWidth(1)
	self.railEntries = {}
	for i in ipairs(self.def.sections) do
		local e = CK.NewFrame("Button", nil, rail)
		e:SetSize(RAIL_W - 11, 38)
		e:SetPoint("TOPLEFT", 0, -2 - (i - 1) * 42)
		e.sel = CK.UIKit.nineSlice(e, "ck_select", 128, 32, 10, 10, "ARTWORK")
		e.diamond = e:CreateTexture(nil, "OVERLAY")
		e.diamond:SetTexture(K.TEX .. "ck_diamond")
		e.diamond:SetSize(7, 7)
		e.diamond:SetPoint("LEFT", 10, 0)
		e.diamond:SetVertexColor(KC.title[1], KC.title[2], KC.title[3])
		e.label = K.Text(e, 16, KC.rail)
		e.label:SetPoint("LEFT", 25, 0)
		e.label:SetWidth(RAIL_W - 11 - 29)
		e:SetScript("OnClick", function() page:SetSection(i, "rail") end)
		self.railEntries[i] = e
	end

	-- The section's list
	local list = CK.NewFrame("Frame", nil, f)
	list:SetPoint("TOPLEFT", RAIL_W + GAP, 0)
	list:SetSize(LIST_W, BODY_H)
	list:EnableMouseWheel(true)
	list:SetScript("OnMouseWheel", function(_, delta)
		page.zone = "list"
		page:MoveFocus(delta > 0 and -1 or 1, 3)
	end)
	self.list = list
	self.rowsUI = {}
	self.moreUp = list:CreateTexture(nil, "OVERLAY")
	self.moreUp:SetTexture(K.TEX .. "ck_tri")
	self.moreUp:SetTexCoord(0, 1, 1, 0)
	self.moreUp:SetSize(11, 11)
	self.moreUp:SetPoint("TOPRIGHT", list, "TOPRIGHT", -4, 10)
	self.moreDown = list:CreateTexture(nil, "OVERLAY")
	self.moreDown:SetTexture(K.TEX .. "ck_tri")
	self.moreDown:SetSize(11, 11)
	self.moreDown:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", -4, -8)
	for _, t in ipairs({ self.moreUp, self.moreDown }) do t:SetVertexColor(KC.dimGold[1], KC.dimGold[2], KC.dimGold[3]) end
	-- In the gap beside the list: how much of it is in view, and where
	self.listBar = K.ScrollBar(f)
	self.listBar:SetPoint("TOPLEFT", list, "TOPRIGHT", 4, 0)
	self.listBar:SetHeight(BODY_H)

	-- The detail panel, the picker in its place
	self.detail = K.Detail(f, DETAIL_W)
	self.detail:SetPoint("TOPRIGHT")
	self.detail:SetHeight(BODY_H)
	self.picker = K.Picker(f, DETAIL_W, C)
	self.picker:SetPoint("TOPRIGHT")
	self.picker:SetHeight(BODY_H)
end

-- Back on the section last used, in its list
function RailPage:Show()
	local saved = state().section
	local i = saved and saved[self.def.key]
	if i and self.def.sections[i] then self.section = i end
	self.zone = "list"
	self.frame:Show()
end

function RailPage:Hide()
	self.picker:Close()
	self.frame:Hide()
end

function RailPage:SetSection(i, zone)
	if not self.def.sections[i] then return end
	if i ~= self.section then C:Disarm() end
	self.section = i
	if zone then self.zone = zone end
	state().section = state().section or {}
	state().section[self.def.key] = i
	self.picker:Close()
	C:Render()
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
local function setShown(r, parts)
	r.head:SetShown(parts.head or false)
	r.headLine:SetShown(parts.head or false)
	r.info:SetShown(parts.info or false)
	r.indentLine:SetShown(parts.indent or false)
	r.label:SetShown(parts.label or false)
	r.chip:SetShown(parts.chip or false)
	r.choice:SetShown(parts.choice or false)
	r.box:SetShown(parts.box or false)
	r.slider:SetShown(parts.slider or false)
	r.btn:SetShown(parts.btn or false)
end

local CHOICE_W, CHIP_MAX = 220, 340

function RailPage:LayoutRow(r, row, focused)
	r.row = row
	r.sel:SetShown(false)
	local kind = row.kind
	if kind == "header" then
		setShown(r, { head = true })
		r.head:SetText(resolve(row.label))
		return
	end
	if kind == "info" then
		setShown(r, { info = true })
		r.info:SetText(resolve(row.label))
		return
	end
	local disabled = resolve(row.disabled)
	local indent = row.indent and true or false
	if kind == "button" then
		setShown(r, { btn = true })
		local pad = indent and 24 or 0
		r.btn:ClearAllPoints()
		r.btn:SetPoint("TOPLEFT", pad, -5)
		r.btn:SetPoint("BOTTOMRIGHT", 0, 5)
		local armed = C:IsArmed(row.id)
		r.btn.label:SetText(armed and (row.armedLabel or "Press A again") or resolve(row.label))
		r.btn:SetState({ focus = focused, armed = armed, disabled = disabled })
		return
	end

	-- A setting's row
	r.sel:SetShown(focused)
	local right = LIST_W - 8
	local controlLeft = right
	local parts = { label = true, indent = indent }
	if kind == "check" then
		parts.box = true
		r.box:ClearAllPoints()
		r.box:SetPoint("RIGHT", r, "LEFT", right, 0)
		local on = resolve(row.get)
		r.box.frame:SetColors(KC.boxBg, 1, disabled and KC.boxOff or (on and KC.slot or KC.boxEdge), 1)
		r.box.tick:SetShown(on and true or false)
		controlLeft = right - 24
	elseif kind == "choice" then
		parts.choice = true
		r.choice:SetWidth(CHOICE_W)
		r.choice:ClearAllPoints()
		r.choice:SetPoint("RIGHT", r, "LEFT", right, 0)
		local arrowColor = disabled and KC.arrowOff or (focused and KC.focus or KC.dimGold)
		for _, a in ipairs({ r.left, r.right }) do
			a.text:SetTextColor(unpack(arrowColor))
			a.box:SetColors(a.pressed and KC.pressed or KC.controlBg, 1, KC.control, 1)
		end
		r.value:SetText(resolve(row.text) or "")
		r.value:SetTextColor(unpack(disabled and KC.disabled or KC.cream))
		controlLeft = right - CHOICE_W
	elseif kind == "slider" then
		parts.slider = true
		r.slider:SetWidth(CHOICE_W)
		r.slider:ClearAllPoints()
		r.slider:SetPoint("RIGHT", r, "LEFT", right, 0)
		local v, lo, hi = resolve(row.get), row.min, row.max
		local frac = hi > lo and math.max(0, math.min(1, (v - lo) / (hi - lo))) or 0
		local trackW = CHOICE_W - 56
		r.slider.fill:SetWidth(math.max(0.01, (trackW - 2) * frac))
		r.slider.handle:ClearAllPoints()
		r.slider.handle:SetPoint("CENTER", r.slider.track, "LEFT", (trackW - 14) * frac + 7, 0)
		r.slider.trackBox:SetColors(KC.controlBg, 1, focused and KC.slot or KC.control, 1)
		local hc = focused and KC.focus or KC.dimGold
		r.slider.handle:SetColorTexture(hc[1], hc[2], hc[3], 1)
		r.slider.value:SetText(row.fmt and row.fmt(v) or tostring(v))
		r.slider:SetAlpha(disabled and 0.4 or 1)
		controlLeft = right - CHOICE_W
	elseif kind == "value" then
		parts.chip = true
		local icon = resolve(row.icon)
		r.chip.icon:SetShown(icon ~= nil)
		if icon then r.chip.icon:SetTexture(icon) end
		local pad = icon and 26 or 10
		r.chip.text:ClearAllPoints()
		r.chip.text:SetPoint("LEFT", pad, 0)
		r.chip.text:SetWidth(0)
		r.chip.text:SetText(resolve(row.text) or "")
		local w = math.min(CHIP_MAX, r.chip.text:GetStringWidth() + pad + 10)
		r.chip.text:SetWidth(w - pad - 8)
		r.chip.text:SetTextColor(unpack(disabled and KC.disabled or (focused and KC.focusText or KC.cream)))
		r.chip:SetWidth(w)
		r.chip.box:SetColors(KC.controlBg, 1, focused and KC.slot or KC.control, 1)
		r.chip:ClearAllPoints()
		r.chip:SetPoint("RIGHT", r, "LEFT", right, 0)
		controlLeft = right - w
	end
	setShown(r, parts)
	local x = indent and 47 or 14
	r.label:ClearAllPoints()
	r.label:SetPoint("LEFT", r, "LEFT", x, 0)
	r.label:SetWidth(math.max(20, controlLeft - 10 - x))
	r.label:SetText(resolve(row.label))
	r.label:SetTextColor(unpack(disabled and KC.disabled or (focused and KC.focusText or (indent and KC.cream2 or KC.cream))))
end

function RailPage:Render()
	local sec = self:Section()
	-- The rail
	for i, e in ipairs(self.railEntries) do
		local active = i == self.section
		e.label:SetText(resolve(self.def.sections[i].label))
		e.label:SetTextColor(unpack(active and KC.focus or KC.rail))
		e.diamond:SetShown(active)
		e.sel:SetShown(active and self.zone == "rail")
	end
	-- The list, windowed on the focus (the section title above it kept)
	self:Rebuild()
	local rows = self.rows
	for _, row in ipairs(rows) do
		if row.kind == "info" then
			local probe = self.rowsUI[1] or newRow(self, 1)
			probe.info:SetText(resolve(row.label))
			row.height = math.floor((probe.info:GetStringHeight() or 14) + 16 + 0.5)
		end
	end
	local fi = self:FocusIndex()
	if fi then self:SetFocus(fi) end
	local start = math.max(1, math.min(self.start[sec.key] or 1, #rows))
	local function sum(a, b)
		local t = 0
		for j = a, b do t = t + self:RowHeight(rows[j]) end
		return t
	end
	if sum(1, #rows) <= BUDGET then start = 1 end
	if fi then
		if fi < start then start = (fi > 1 and rows[fi - 1].kind == "header") and fi - 1 or fi end
		while start < fi and sum(start, fi) > BUDGET do start = start + 1 end
		local last = true
		for j = fi + 1, #rows do
			if focusable(rows[j]) then last = false break end
		end
		if last then
			while start < fi and sum(start, #rows) > BUDGET do start = start + 1 end
		end
	end
	while start > 1 and sum(start - 1, #rows) <= BUDGET do start = start - 1 end
	self.start[sec.key] = start
	local used, n, moreBelow = 0, 0, false
	for j = start, #rows do
		local h = self:RowHeight(rows[j])
		if used + h > BUDGET + 2 then
			moreBelow = true
			break
		end
		n = n + 1
		local r = self.rowsUI[n] or newRow(self, n)
		r:ClearAllPoints()
		r:SetPoint("TOPLEFT", self.list, "TOPLEFT", 0, -used)
		r:SetHeight(h)
		r.index = j
		self:LayoutRow(r, rows[j], self.zone == "list" and j == fi)
		r:Show()
		used = used + h
	end
	for j = n + 1, #self.rowsUI do self.rowsUI[j]:Hide() end
	self.moreUp:SetShown(start > 1)
	self.moreDown:SetShown(moreBelow)
	self.listBar:Update(sum(1, #rows), BUDGET, sum(1, start - 1))
	self:RenderSide()
end

-- The detail panel, or the picker
function RailPage:RenderSide()
	if self.picker:IsOpen() then
		self.detail:Hide()
		self.picker:Render()
	else
		self.detail:Show()
		self.detail:Set(self:Detail())
	end
end

function RailPage:Detail()
	local sec = self:Section()
	if self.zone == "rail" then return { title = resolve(sec.label), body = resolve(sec.tip) } end
	local row = self:FocusedRow()
	if not row then return { title = resolve(sec.label), body = resolve(sec.tip) } end
	return { title = resolve(row.title) or resolve(row.label), body = resolve(row.tip), tag = resolve(row.tag),
		tagColor = row.tagColor, extra = resolve(row.extra) }
end

function RailPage:Crumb()
	return self.def.label .. " › " .. (resolve(self:Section().label) or "")
end

---------------------------------------------------------------------------
-- The pad, the mouse
---------------------------------------------------------------------------
function RailPage:MoveFocus(delta, count)
	local rows, i = self.rows, self:FocusIndex()
	if not i then return C:Render() end
	local from = i
	for _ = 1, count or 1 do
		local j = i + delta
		while rows[j] and not focusable(rows[j]) do j = j + delta end
		if rows[j] then i = j end
	end
	if i ~= from then C:Disarm() end
	self:SetFocus(i)
	C:Render()
end

-- A row's action: A (or a click), or its value moved (delta)
function RailPage:Act(row, delta)
	if not row or resolve(row.disabled) then return end
	local kind = row.kind
	if delta then
		if kind == "choice" then
			if row.step then row.step(delta) end
		elseif kind == "slider" then
			local v = resolve(row.get) + delta * (row.stepSize or 1)
			row.set(math.max(row.min, math.min(row.max, v)))
		end
		return C:Render()
	end
	if kind == "check" then
		row.set(not resolve(row.get))
	elseif kind == "choice" then
		if row.onA then row.onA() elseif row.step then row.step(1) end
	elseif kind == "button" then
		if row.danger then
			if C:IsArmed(row.id) then
				C:Disarm()
				row.func()
			else
				C:Arm(row.id)
			end
		else
			row.func()
		end
	elseif kind == "value" then
		if row.onA then row.onA() end
	end
	C:Render()
end

function RailPage:ClickRow(r, delta)
	if not (r and r.index) then return end
	local row = self.rows[r.index]
	if not focusable(row) then return end
	if C.armed and C.armed ~= row.id then C:Disarm() end
	self.zone = "list"
	self:SetFocus(r.index)
	if delta and not (row.kind == "choice" or row.kind == "slider") then delta = nil end
	if delta and row.kind == "choice" and r.left then
		local a = delta < 0 and r.left or r.right
		a.pressed = true
		C_Timer.After(0.1, function()
			a.pressed = nil
			if C:IsOpen() then C:Render() end
		end)
	end
	self:Act(row, delta)
end

function RailPage:SlideRow(r, frac)
	local row = r.index and self.rows[r.index]
	if not (row and row.kind == "slider") or resolve(row.disabled) then return end
	self.zone = "list"
	self:SetFocus(r.index)
	local step = row.stepSize or 1
	local v = row.min + math.floor((row.max - row.min) * math.max(0, math.min(1, frac)) / step + 0.5) * step
	row.set(v)
	C:Render()
end

function RailPage:OpenPicker(def)
	def.onBack = def.onBack or function()
		self.picker:Close()
		C:Render()
	end
	self.picker:Open(def)
	C:Render()
end

function RailPage:ClosePicker()
	self.picker:Close()
	C:Render()
end

function RailPage:Press(name)
	if self.picker:IsOpen() then
		self.picker:Press(name)
		C:Render()
		return true
	end
	local sections = self.def.sections
	if self.zone == "rail" then
		if name == "UP" or name == "DOWN" then
			local i = math.max(1, math.min(#sections, self.section + (name == "UP" and -1 or 1)))
			self:SetSection(i)
		elseif name == "A" or name == "RIGHT" then
			self.zone = "list"
			C.repeatName = nil
			C:Render()
		elseif name == "B" then
			return false
		else
			return name ~= "LB" and name ~= "RB"
		end
		return true
	end
	local row = self:FocusedRow()
	if name == "UP" or name == "DOWN" then
		self:MoveFocus(name == "UP" and -1 or 1)
	elseif name == "LEFT" then
		if row and (row.kind == "choice" or row.kind == "slider") and not resolve(row.disabled) then
			self:Act(row, -1)
		else
			self.zone = "rail"
			C:Render()
		end
	elseif name == "RIGHT" then
		if row and (row.kind == "choice" or row.kind == "slider") then self:Act(row, 1) end
	elseif name == "A" then
		if row then self:Act(row) end
	elseif name == "X" then
		if row and row.onX and not resolve(row.disabled) then
			row.onX()
			C:Render()
		end
	elseif name == "Y" then
		if row and row.onY and not resolve(row.disabled) then
			row.onY()
			C:Render()
		end
	elseif name == "B" then
		self.zone = "rail"
		C:Render()
	else
		return false
	end
	return true
end

function RailPage:Help()
	local H = K.H
	local tab = H({ "LB", "RB" }, "Tab", "RB")
	if self.picker:IsOpen() then return self.picker:Hints() end
	if self.zone == "rail" then
		return { H({ "DPAD" }, "Move"), H({ "A" }, "Open", "A"), tab, H({ "B" }, "Close", "B") }
	end
	local row = self:FocusedRow()
	if not row then return { tab, H({ "B" }, "Back", "B") } end
	local hints = {}
	local kind = row.kind
	if not resolve(row.disabled) then
		if kind == "check" then
			hints[#hints + 1] = H({ "A" }, resolve(row.get) and "Turn off" or "Turn on", "A")
		elseif kind == "choice" or kind == "slider" then
			hints[#hints + 1] = H({ "DPAD_LR" }, "Change", "RIGHT")
			if kind == "choice" and row.onA then hints[#hints + 1] = H({ "A" }, row.verb or "List", "A") end
		elseif kind == "button" then
			hints[#hints + 1] = H({ "A" }, row.verb or (row.danger and "Reset" or "Select"), "A")
		elseif kind == "value" and row.onA then
			hints[#hints + 1] = H({ "A" }, row.verb or "Change", "A")
		end
		if row.onX then hints[#hints + 1] = H({ "X" }, row.xVerb, "X") end
		if row.onY then hints[#hints + 1] = H({ "Y" }, row.yVerb, "Y") end
	end
	hints[#hints + 1] = tab
	hints[#hints + 1] = H({ "B" }, "Back", "B")
	return hints
end

---------------------------------------------------------------------------
-- Window (1100 x 640): header (40), tabs (44), body (484), help bar (44)
---------------------------------------------------------------------------
function C:Build()
	if self.frame then return end
	local f = CK.NewFrame("Frame", "GamepadUnlockedConsole", UIParent)
	f:SetSize(W, H)
	f:SetFrameStrata("DIALOG")
	f:EnableMouse(true)
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self) self:StartMoving() end)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, _, x, y = self:GetPoint(1)
		state().pos = { point = point, x = math.floor(x + 0.5), y = math.floor(y + 0.5) }
	end)
	local pos = state().pos
	if type(pos) == "table" and type(pos.point) == "string" then
		f:SetPoint(pos.point, UIParent, pos.point, pos.x or 0, pos.y or 0)
	else
		f:SetPoint("CENTER", 0, 30)
	end
	f:Hide()
	K.Panel(f)
	self.frame = f

	-- Header: the emblem, the title, the close button
	local logo = f:CreateTexture(nil, "ARTWORK")
	logo:SetTexture(ns.ART .. "Logo")
	logo:SetSize(28, 28)
	logo:SetPoint("LEFT", f, "TOPLEFT", 16, -22)
	local title = K.Text(f, 20, KC.title)
	title:SetPoint("LEFT", logo, "RIGHT", 8, 0)
	title:SetText("Gamepad Unlocked")
	local close = K.Button(f, 14)
	close:SetSize(30, 26)
	close:SetPoint("TOPRIGHT", -14, -9)
	close.label:SetText("X")
	close.label:SetTextColor(unpack(KC.cream))
	close:SetScript("OnClick", function() C:Close() end)

	-- Tabs, centered: LB, the tabs (as wide as the window lets them), RB
	local count = #C.TABS
	local tabW = math.min(170, math.floor((W - 2 * (34 + 6) - 40 - (count - 1) * 6) / count))
	local tabsW = 34 + 6 + count * tabW + (count - 1) * 6 + 6 + 34
	local x = math.floor((W - tabsW) / 2)
	f.lbGlyph = K.Glyph(f, 34)
	f.lbGlyph:SetPoint("TOPLEFT", x, -47)
	f.tabs = {}
	for i, def in ipairs(C.TABS) do
		local t = K.Button(f, 16)
		t:SetSize(tabW, 32)
		t:SetPoint("TOPLEFT", x + 40 + (i - 1) * (tabW + 6), -48)
		t.key = def.key
		t.label:SetText(def.label)
		t:SetScript("OnClick", function() C:SetTab(def.key) end)
		f.tabs[i] = t
	end
	f.rbGlyph = K.Glyph(f, 34)
	f.rbGlyph:SetPoint("TOPLEFT", x + 40 + count * (tabW + 6), -47)

	-- Body: the three columns, inside its margins
	f.body = CK.NewFrame("Frame", nil, f)
	f.body:SetPoint("TOPLEFT", 18, -98)
	f.body:SetSize(RAIL_W + LIST_W + DETAIL_W + 2 * GAP, BODY_H)
	for _, def in ipairs(C.TABS) do
		self.pages[def.key]:Build(f.body)
	end

	-- Help bar: the crumb on the left, the hints on the right
	local bar = CK.NewFrame("Frame", nil, f)
	bar:SetPoint("TOPLEFT", 2, -(98 + BODY_H + 12))
	bar:SetSize(W - 4, 44)
	local line = K.Solid(bar, KC.line3, 1, "BORDER")
	line:SetPoint("TOPLEFT")
	line:SetPoint("TOPRIGHT")
	line:SetHeight(1)
	f.bar = bar
	f.crumb = K.ChatText(bar, 13, KC.grey)
	f.crumb:SetPoint("LEFT", 18, 0)
	f.crumb:SetWordWrap(false)
	f.hints = {}

	-- The left stick moves the focus as the D-pad does; neither stick moves the character or the
	-- camera while the window is up
	if f.EnableGamePadStick then
		f:SetScript("OnGamePadStick", function(_, stick, sx, sy)
			if stick == "Left" or stick == "Movement" then C:OnStick(sx or 0, sy or 0) end
		end)
	end

	f:SetScript("OnUpdate", function(_, elapsed) C:OnUpdate(elapsed) end)
	self:CreateInput()
end

function C:SetTab(key, section)
	if not self.pages[key] then return end
	if key == self.tab and not section and self:IsOpen() then
		local page = self:Page()
		if page.zone == "rail" then page.zone = "list" end
		return self:Render()
	end
	self:Disarm()
	local old = self:Page()
	if old and self.tab ~= key then old:Hide() end
	self.tab = key
	state().tab = key
	local page = self:Page()
	page:Show()
	if section then page:SetSection(section, "list") end
	self:Render()
end

function C:StepTab(delta)
	local index = 1
	for i, def in ipairs(C.TABS) do
		if def.key == self.tab then index = i end
	end
	self:SetTab(C.TABS[(index - 1 + delta) % #C.TABS + 1].key)
end

function C:Render()
	local f = self.frame
	if not (f and f:IsShown()) then return end
	f.lbGlyph:Set("LB")
	f.rbGlyph:Set("RB")
	for _, t in ipairs(f.tabs) do
		t:SetState({ active = t.key == self.tab })
	end
	local page = self:Page()
	page:Render()
	self:RenderHelp(page)
end

function C:RenderHelp(page)
	local f = self.frame
	local hints = page:Help() or {}
	if self.armed then hints = { K.H({ "A" }, "Confirm", "A"), K.H({ "B" }, "Cancel", "B") } end
	local crumb, color = page:Crumb(), KC.grey
	if self.toast then crumb, color = self.toast.text, self.toast.color end
	f.crumb:SetText(crumb)
	f.crumb:SetTextColor(unpack(color))
	local x = W - 4 - 18
	for i = #hints, 1, -1 do
		local h = f.hints[i]
		if not h then
			h = K.Hint(f.bar, C)
			f.hints[i] = h
		end
		h:Set(hints[i])
		h:ClearAllPoints()
		h:SetPoint("RIGHT", f.bar, "LEFT", x, 0)
		x = x - h:GetWidth() - 18
	end
	for i = #hints + 1, #f.hints do f.hints[i]:Hide() end
	f.crumb:SetWidth(math.max(10, x - 18))
end

---------------------------------------------------------------------------
-- Pad input while open: hidden buttons bound with priority, like the quick phrases window's.
-- Escape is B, and the keyboard's arrows and Enter work the window as well.
---------------------------------------------------------------------------
local NAV = {
	PADDUP = "UP", PADDDOWN = "DOWN", PADDLEFT = "LEFT", PADDRIGHT = "RIGHT",
	PAD1 = "A", PAD2 = "B", PAD3 = "X", PAD4 = "Y",
	PADLSHOULDER = "LB", PADRSHOULDER = "RB", ESCAPE = "B",
	UP = "UP", DOWN = "DOWN", LEFT = "LEFT", RIGHT = "RIGHT", ENTER = "A",
}
C.NAV = NAV
-- A button held as a modifier (one standing in for Ctrl, say) adds it to the keys
local PREFIXES = { "", "SHIFT-", "CTRL-", "ALT-", "CTRL-SHIFT-", "ALT-SHIFT-", "ALT-CTRL-", "ALT-CTRL-SHIFT-" }
local REPEAT = { UP = true, DOWN = true, LEFT = true, RIGHT = true }
local KEYBOARD = { ESCAPE = true, UP = true, DOWN = true, LEFT = true, RIGHT = true, ENTER = true }

local function padButton(key) return "GamepadUnlockedConsolePad" .. key end

-- A hint of the help bar clicked: its button pressed
function C:Press(name)
	if self.capture then return end
	if self.ask and self.ask.def then
		if name == "A" then self:FinishAsk(self.ask.edit:GetText()) end
		if name == "B" then self:FinishAsk(nil) end
		return
	end
	-- A destructive button armed: A does it, B cancels, a move lets it go
	if self.armed then
		if name == "B" then
			self:Disarm()
			return self:Render()
		end
		if name == "LB" or name == "RB" then return end
		if name ~= "A" then self:Disarm() end
	end
	local page = self:Page()
	if page:Press(name) then return end
	if name == "LB" or name == "RB" then
		self:StepTab(name == "LB" and -1 or 1)
	elseif name == "B" then
		self:Close()
	end
end

function C:CreateInput()
	for key, name in pairs(NAV) do
		local b = CK.NewFrame("Button", padButton(key))
		b:SetSize(1, 1)
		b:RegisterForClicks("AnyDown", "AnyUp")
		b:SetScript("OnClick", function(_, _, down)
			-- B acts on release: closing the window on the press would leave the release to the
			-- game alone
			if name == "B" then
				if down == false then ns.Try(C.Press, C, name) end
				return
			end
			if down == false then
				if C.repeatName == name then C.repeatName = nil end
				return
			end
			if REPEAT[name] then
				C.repeatName, C.repeatKey, C.repeatAt = name, key, GetTime() + 0.35
			end
			ns.Try(C.Press, C, name)
		end)
	end
end

local function bindKey(f, key)
	if KEYBOARD[key] then
		SetOverrideBindingClick(f, true, key, padButton(key))
	else
		for _, prefix in ipairs(PREFIXES) do SetOverrideBindingClick(f, true, prefix .. key, padButton(key)) end
	end
end

-- A button still held (the one that opened the window) is taken only once released: its release
-- belongs to whatever saw it pressed
function C:BindPad()
	if InCombatLockdown() or not self.frame or CK.prompt then return end
	local f = self.frame
	ClearOverrideBindings(f)
	self.heldKeys = {}
	for key in pairs(NAV) do
		if IsKeyDown and IsKeyDown(key) then
			self.heldKeys[key] = true
		else
			bindKey(f, key)
		end
	end
	self.bound = true
	if f.EnableGamePadStick then f:EnableGamePadStick(true) end
	CK:SyncInput()
end

function C:BindReleasedKeys()
	if not self.heldKeys or not next(self.heldKeys) or InCombatLockdown() then return end
	for key in pairs(self.heldKeys) do
		if not IsKeyDown(key) then
			self.heldKeys[key] = nil
			bindKey(self.frame, key)
		end
	end
end

function C:UnbindPad()
	self.heldKeys = nil
	self.repeatName = nil
	self.stickHeld = nil
	if not self.frame or InCombatLockdown() then return end
	ClearOverrideBindings(self.frame)
	if self.frame.EnableGamePadStick then self.frame:EnableGamePadStick(false) end
	self.bound = false
	CK:SyncInput()
end

-- A button the window is using right now: not to be held as a modifier meanwhile (CVars.lua)
function C:HoldsKey(button)
	return self.bound == true and NAV[button] ~= nil and not KEYBOARD[button]
end

-- True while the window has the controller (Chat/Input.lua: the bar lets go of its buttons)
function C:HasController()
	return self.bound == true
end

local STICK_PRESS = { "UP", "RIGHT", "DOWN", "LEFT" }

function C:OnStick(x, y)
	local direction = CK.StickDirection(x, y, self.stickHeld)
	if direction == self.stickHeld then return end
	self.stickHeld = direction
	if self.repeatKey == "LEFTSTICK" then self.repeatName = nil end
	if direction then
		local name = STICK_PRESS[direction]
		self.repeatName, self.repeatKey, self.repeatAt = name, "LEFTSTICK", GetTime() + 0.35
		ns.Try(self.Press, self, name)
	end
end

function C:OnUpdate()
	self:BindReleasedKeys()
	-- Its release went elsewhere: over
	if self.repeatName and self.repeatKey ~= "LEFTSTICK" and IsKeyDown and self.repeatKey and not IsKeyDown(self.repeatKey) then
		self.repeatName = nil
	end
	if self.repeatName and GetTime() >= self.repeatAt then
		self.repeatAt = GetTime() + 0.08
		ns.Try(self.Press, self, self.repeatName)
	end
end

---------------------------------------------------------------------------
-- Open / close: back on the last tab and section
---------------------------------------------------------------------------
local function Blocked()
	if not InCombatLockdown() then return false end
	local text = "Gamepad Unlocked's settings can't be opened in combat."
	if UIErrorsFrame then UIErrorsFrame:AddMessage(text, 1, 0.1, 0.1, 1) end
	ns.Print(text .. " Try again when the fight is over.")
	return true
end

function C:Open(tab, section)
	if not ns.db or Blocked() then return end
	self:Build()
	if self:IsOpen() then
		if tab and self.pages[tab] then self:SetTab(tab, section) end
		return
	end
	local key = tab
	if not (key and self.pages[key]) then key = state().tab end
	if not self.pages[key or ""] then key = C.TABS[1].key end
	-- The chat keyboard or the quick phrases open: they give the controller up
	if CK.Phrases and CK.Phrases:IsOpen() then CK.Phrases:Close("console") end
	if CK:IsOpen() and not CK.prompt then CK:Close("console") end
	CK:TakeSticks()
	self.tab = key
	state().tab = key
	self:Disarm()
	self.frame:Show()
	self.frame:Raise()
	local page = self:Page()
	page:Show()
	if section then page:SetSection(section, "list") end
	self:BindPad()
	self:Render()
end

function C:Close()
	if not self:IsOpen() then return end
	self:StopCapture()
	if self.ask and self.ask.def then self:FinishAsk(nil) end
	self:Disarm()
	local page = self:Page()
	if page then page:Hide() end
	self:UnbindPad()
	self.frame:Hide()
	self.repeatName = nil
	if ns.Options and ns.Options.Sync then ns.Options:Sync() end
end

function C:Toggle(tab)
	if self:IsOpen() then self:Close() else self:Open(tab) end
end

ns.On("PLAYER_REGEN_DISABLED", function()
	-- The last moment the game lets bindings change: the window gives the controller back
	if C:IsOpen() then C:Close() end
end)

-- Anything in the settings changed (a slash command, the game's Key Bindings screen): the window
-- shows it. Called by Options:Sync.
function C:Refresh()
	if self:IsOpen() and not self.capture then self:Render() end
end

---------------------------------------------------------------------------
-- A name typed (a wheel's): a box over the window, with a field a physical keyboard types in, and
-- the chat keyboard on the controller (A confirms, B cancels). def = { kicker, title, text, help,
-- maxLetters, onDone(text) }
---------------------------------------------------------------------------
function C:BuildAsk()
	if self.ask then return self.ask end
	local veil = CK.NewFrame("Frame", nil, self.frame)
	veil:SetAllPoints()
	veil:SetFrameLevel(self.frame:GetFrameLevel() + 40)
	veil:EnableMouse(true)
	K.Solid(veil, { 0.04, 0.03, 0.02 }, 0.72, "BACKGROUND"):SetAllPoints()
	veil:Hide()
	local box = CK.NewFrame("Frame", nil, veil)
	box:SetSize(380, 140)
	box:SetPoint("CENTER", 0, 40)
	box.bg = K.Box(box, 4, 2, "BACKGROUND")
	box.bg:SetPoints(box)
	box.bg:SetColors(KC.panel, 1, KC.focus, 1)
	veil.kicker = K.ChatText(box, 12, KC.grey)
	veil.kicker:SetPoint("TOPLEFT", 14, -14)
	local field = CK.NewFrame("Frame", nil, box)
	field:SetPoint("TOPLEFT", veil.kicker, "BOTTOMLEFT", 0, -8)
	field:SetSize(380 - 28, 36)
	field.box = K.Box(field, 3, 2, "ARTWORK")
	field.box:SetPoints(field)
	field.box:SetColors(KC.boxBg, 1, KC.control, 1)
	local edit = CK.NewFrame("EditBox", nil, field)
	edit:SetAllPoints()
	edit:SetFont(CK:GetFontPath(), 18, "")
	edit:SetTextColor(KC.focusText[1], KC.focusText[2], KC.focusText[3])
	edit:SetTextInsets(10, 10, 0, 0)
	edit:SetAutoFocus(false)
	edit:SetScript("OnEnterPressed", function(e) C:FinishAsk(e:GetText()) end)
	edit:SetScript("OnEscapePressed", function() C:FinishAsk(nil) end)
	-- Typed on a physical keyboard: the chat keyboard follows
	edit:SetScript("OnTextChanged", function(e, userInput)
		if userInput and CK.prompt and CK.prompt.box == e then
			CK.buffer = e:GetText()
			CK:Refresh()
		end
	end)
	veil.edit = edit
	veil.help = K.ChatText(box, 13, KC.help)
	veil.help:SetPoint("TOPLEFT", field, "BOTTOMLEFT", 0, -8)
	veil.help:SetWidth(380 - 28)
	veil.help:SetWordWrap(true)
	self.ask = veil
	return veil
end

function C:AskText(def)
	if not self.frame or Blocked() then return end
	-- The game's chat being typed in: our field would take its focus, closing it from addon code
	local chat = CK.ActiveChatWindow and CK.ActiveChatWindow()
	if chat and chat:HasFocus() then
		self:Toast("Close the chat first.", true)
		return
	end
	local ask = self:BuildAsk()
	ask.def = def
	ask.kicker:SetText(K.Upper(def.kicker or ""))
	ask.help:SetText(def.help or "Enter or A keeps it, Escape or B cancels.")
	ask.edit:SetMaxLetters(def.maxLetters or 40)
	ask.edit:SetText(def.text or "")
	ask:Show()
	ask.edit:SetFocus()
	ask.edit:HighlightText()
	-- The chat keyboard takes the pad (the window lets it go meanwhile)
	if CK.db and CK.db.settings.modules.keyboard then
		self:UnbindPad()
		if not CK:OpenPrompt(def.title or def.kicker or "", def.text or "", function(text) C:FinishAsk(text) end, ask.edit) then
			self:BindPad()
		end
	end
	self:Render()
end

function C:FinishAsk(text)
	local ask = self.ask
	local def = ask and ask.def
	if not def then return end
	ask.def = nil
	ask.edit:ClearFocus()
	ask:Hide()
	if CK.prompt then CK:FinishPrompt(false) end
	if text and def.onDone then def.onDone(text) end
	if self:IsOpen() then
		self:BindPad()
		self:Render()
	end
end

---------------------------------------------------------------------------
-- A button pressed to be added to the drawn controller: the window lets go of the pad, a veil
-- asks for the press, and the next button or key is handed to onKey. B or Escape cancels, and so
-- does waiting ten seconds.
---------------------------------------------------------------------------
local IGNORED_KEYS = { LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true, LALT = true, RALT = true, LMETA = true, RMETA = true, UNKNOWN = true }

function C:BuildCapture()
	if self.catcher then return self.catcher end
	local veil = CK.NewFrame("Frame", nil, self.frame)
	veil:SetAllPoints()
	veil:SetFrameLevel(self.frame:GetFrameLevel() + 40)
	veil:EnableMouse(true)
	K.Solid(veil, { 0.04, 0.03, 0.02 }, 0.85, "BACKGROUND"):SetAllPoints()
	veil.text = K.Text(veil, 18, KC.cream)
	veil.text:SetPoint("CENTER", 0, 20)
	veil.text:SetJustifyH("CENTER")
	veil.text:SetWordWrap(true)
	veil.text:SetWidth(560)
	veil.text:SetSpacing(8)
	veil:Hide()
	local function Caught(_, key)
		if IGNORED_KEYS[key] or ns.CVars:IsStandInNow(key) then return end
		if key == "ESCAPE" or key == "PAD2" then
			C:StopCapture()
			return
		end
		local onKey = C.capture
		C:StopCapture(key)
		if onKey then ns.Try(onKey, key) end
	end
	veil:SetScript("OnKeyDown", Caught)
	if veil.EnableGamePadButton then veil:SetScript("OnGamePadButtonDown", Caught) end
	veil:SetScript("OnMouseDown", function() C:StopCapture() end)
	self.catcher = veil
	return veil
end

function C:CaptureKey(text, onKey)
	if Blocked() then return end
	local veil = self:BuildCapture()
	self:UnbindPad()
	self.capture = onKey
	veil.text:SetText(text .. "\n\n|cff9d917aB or Escape cancels.|r")
	veil:EnableKeyboard(true)
	if veil.EnableGamePadButton then veil:EnableGamePadButton(true) end
	veil:Show()
	self.captureToken = (self.captureToken or 0) + 1
	local token = self.captureToken
	C_Timer.After(10, function()
		if self.captureToken == token and self.capture then self:StopCapture() end
	end)
end

-- key: the button caught, still held: its release is not a press of the window's
function C:StopCapture(key)
	local veil = self.catcher
	if not (veil and veil:IsShown()) then
		self.capture = nil
		return
	end
	self.capture = nil
	veil:Hide()
	if not InCombatLockdown() then
		veil:EnableKeyboard(false)
		if veil.EnableGamePadButton then veil:EnableGamePadButton(false) end
	end
	if self:IsOpen() then
		self:BindPad()
		self:Render()
	end
end

function C:IsCapturing()
	return self.capture ~= nil
end
