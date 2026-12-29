local _, ns = ...
local Layout = ns.Layout
local C = ns.Console
local CK = ns.Chat
local K = CK.ConfigKit
local KC = K.C

-- The bars' tabs of the settings window: the controller drawn, with what each of its buttons does.
-- One tab per bar (Main, LT, RT, RT + LT). The bar's eight buttons are on the D-pad and the face
-- buttons; the buttons outside the grid are in their places around them (triggers, bumpers, stick
-- clicks, the middle buttons, paddles, and keys the player added), each with its scope. A line at
-- the top names what is being edited: the profile, the page, the stance (for a class that has
-- stances) and which buttons are shown. A on any of these opens a short list in the panel on the
-- right; with nothing open, that panel explains what is pointed at.
--
--   D-pad, left stick   go to the nearest button in that direction
--   A                   choose a job, open a list
--   X                   a bar's button: back to an action slot; outside the grid: per page on / off
--   Y                   outside the grid: per stance on / off (classes with stances)
--   B                   close a list; the window

local O -- Options.internal

local BODY_W, BODY_H, PANEL_W = 1052, 484, 330
local TOP_H = 40
-- A button is a small square: its icon, or the button's own symbol when it has none. Its name and
-- job are in the panel beside it, for the button selected or under the mouse.
local SPOT_W, SPOT_H = 40, 40
-- The controller picture (tools/make_art.py: controller): its size and where it sits under the
-- line at the top, and the outline's scale and margin inside it, so the squares land on it
local PAD_W, PAD_H, PAD_X, PAD_Y = 704, 352, 3, 48
local SHAPE_SCALE, SHAPE_W, SHAPE_H = 1.04, 494, 330
local SHAPE_X = PAD_X + (PAD_W - SHAPE_W * SHAPE_SCALE) / 2
local SHAPE_Y = PAD_Y + (PAD_H - SHAPE_H * SHAPE_SCALE) / 2

-- A point of the outline (tools/art/controller-shape.png, in its pixels) as a point of the page
-- The sub-tabs' size
local SUB_W, SUB_H = 84, 34
local SUB_NAME = { [0] = "Main", "LT", "RT", "RT + LT" }
-- The forms' sub-tabs, under the bars': a little lower
local FORM_H = 28

local function OnShape(x, y)
	return SHAPE_X + x * SHAPE_SCALE, SHAPE_Y + y * SHAPE_SCALE
end

-- The colour of each kind of button, a small diamond on its spot
local KIND_COLOR = {
	action = KC.slot, job = KC.yours, pass = { 0.55, 0.85, 0.45 }, none = KC.disabled, empty = KC.boxOff,
}
local KIND_NAME = {
	action = "Action slot", job = "Job", pass = "Game key binding", none = "Nothing", empty = "Left to the game",
}

local function KindOf(role)
	if role == nil then return "empty" end
	if role == "action" then return "action" end
	if role == "pass" then return "pass" end
	if role == "none" then return "none" end
	return "job"
end

local function Art(command)
	local _, art = Layout.GetCommandInfo(command)
	return art and ns.ART .. art or nil
end

local function IconFor(value)
	if type(value) ~= "string" then return nil end
	local command = value:match("^cmd:(.+)$")
	if command then return Art(command) end
	return nil
end

-- Where a spot is drawn on the controller: its centre, from the top left of the drawing. The
-- D-pad's and the face buttons' four sit round the middle of each, far enough apart for the squares.
local CLUSTER = 44
local function Around(x, y)
	local cx, cy = OnShape(x, y)
	return { { cx - CLUSTER, cy }, { cx, cy - CLUSTER }, { cx + CLUSTER, cy }, { cx, cy + CLUSTER } }
end
local GRID_PLACE = {}
for i, place in ipairs(Around(98, 103)) do GRID_PLACE[i] = place end      -- D-pad left, up, right, down
for i, place in ipairs(Around(396, 103)) do GRID_PLACE[4 + i] = place end -- face left, top, right, bottom
local function At(x, y) return { OnShape(x, y) } end
local EXTRA_PLACE = {
	PADLSHOULDER = At(103, 10), PADRSHOULDER = At(391, 10),
	PADLTRIGGER = { (OnShape(103, 0)), 20 }, PADRTRIGGER = { (OnShape(391, 0)), 20 },
	PADSOCIAL = At(247, 52), PADSYSTEM = At(247, 163), PADBACK = At(211, 113), PADFORWARD = At(283, 113),
	PADLSTICK = At(170, 178), PADRSTICK = At(324, 178),
}
local GRID_GLYPH = { "DPAD_LEFT", "DPAD_UP", "DPAD_RIGHT", "DPAD_DOWN", "X", "Y", "B", "A" }
local KEY_GLYPH = {
	PADLTRIGGER = "LT", PADRTRIGGER = "RT", PADLSHOULDER = "LB", PADRSHOULDER = "RB", PADLSTICK = "LS", PADRSTICK = "RS",
}

local function NotInCombat(what)
	if InCombatLockdown() then
		C:Toast(what .. " cannot be changed in combat.", true)
		return false
	end
	return true
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------
local PadPage = {}
PadPage.__index = PadPage

-- The stance looked at, shared by the four tabs: nil for the bar itself.
local viewSpell

local function NewPadPage(set)
	return setmetatable({ set = set, focus = "grid1", spots = {}, zone = "list" }, PadPage)
end

local function Profile() return ns.profile end

-- The stance looked at, if this character still has it
local function ViewSpell()
	if not viewSpell then return nil end
	for _, form in ipairs(Layout.GetForms()) do
		if form.spell == viewSpell then return viewSpell end
	end
	viewSpell = nil
	return nil
end

local function FormName(spell)
	if not spell then return "Normal" end
	for _, form in ipairs(Layout.GetForms()) do
		if form.spell == spell then return form.name end
	end
	return C_Spell.GetSpellName(spell) or ("Stance " .. spell)
end

-- A form's name on its sub-tab: "Dire Bear" for Dire Bear Form
local function FormLabel(spell)
	if not spell then return "Normal" end
	return (FormName(spell):gsub(" Form$", ""))
end

-- Where a bar's own buttons show: "in Cat Form", or for a Warlock's demon "with your Imp"
local function InForm(spell)
	return (Layout.HasDemons() and "with your " or "in ") .. FormName(spell)
end

-- Why a bar shows nothing of its own in a form
local function SameText(set, spell)
	local demons = Layout.HasDemons()
	return ("On this page, %s is the same %s as %s. To give it its own buttons %s, tick it under Profile, Pages."):format(Layout.GetSetName(set),
		InForm(spell), demons and "without it" or "out of it", demons and "for your demons" or "in your forms")
end

-- What a spot of the grid shows: the slot it uses and its job
function PadPage:GridState(index)
	local page, spell = Layout.GetPage(), ViewSpell()
	local version = spell and Layout.GetVersion(page, self.set, spell)
	local slot = version and Layout.GetVersionSlot(version, index) or Layout.GetSlot(self.set, index, page)
	local role = Layout.GetRole(self.set, index, page, spell)
	return role, slot, version
end

local function SlotText(slot)
	if not (slot and GetActionInfo) then return nil, nil end
	local kind, id, subKind = GetActionInfo(slot)
	if ns.IsSealed(kind) or ns.IsSealed(id) then return nil, nil end
	local texture = GetActionTexture and GetActionTexture(slot)
	if kind == "spell" and type(id) == "number" then
		return C_Spell.GetSpellName(id), texture
	elseif kind == "item" and type(id) == "number" then
		return C_Item.GetItemNameByID(id) or ("Item " .. id), texture
	elseif kind == "macro" then
		local name = C_ActionBar.GetActionText and C_ActionBar.GetActionText(slot)
		return (type(name) == "string" and not ns.IsSealed(name) and name ~= "") and name or "Macro", texture
	elseif kind then
		local mount = not ns.IsSealed(subKind) and ns.Mounts.GetActionSpell(kind, id, subKind)
		return mount and C_Spell.GetSpellName(mount) or tostring(kind), texture
	end
	return nil, nil
end

---------------------------------------------------------------------------
-- The spots: the top line's chips, the grid, the buttons outside it
---------------------------------------------------------------------------
-- Each: { id, x, y (centre, from the body's top left), w, h, kind = "chip" | "grid" | "extra", ... }
function PadPage:Spots()
	local spots = {}
	local chips = { { id = "page" }, { id = "shown" } }
	for _, chip in ipairs(chips) do
		chip.kind = "chip"
		spots[#spots + 1] = chip
	end
	-- The Mappings tab's sub-tabs, one per bar, in a column left of the controller
	local y = TOP_H + 30
	for _, set in ipairs(Layout.SETS) do
		spots[#spots + 1] = { id = "sub" .. set, kind = "subtab", set = set, x = SUB_W / 2 + 2, y = y, h = SUB_H }
		y = y + SUB_H + 8
	end
	-- Then the forms (stances, Stealth) of a class that has them, Normal first: the bar as it is
	-- in each
	if Layout.HasStances() and #Layout.GetForms() > 0 then
		y = y + 10 - (SUB_H - FORM_H) / 2
		local forms = { 0 }
		for _, form in ipairs(Layout.GetForms()) do forms[#forms + 1] = form.spell end
		for _, spell in ipairs(forms) do
			spots[#spots + 1] = { id = "form" .. spell, kind = "subtab", form = spell, x = SUB_W / 2 + 2, y = y, h = FORM_H }
			y = y + FORM_H + 6
		end
	end
	local barOn = Layout.IsBarOn(self.set)
	local spell = ViewSpell()
	-- In a form the bar has no buttons of its own in, it is the bar itself: shown dimmed
	local same = barOn and spell and not Layout.GetVersion(Layout.GetPage(), self.set, spell) or false
	for index = 1, 8 do
		local place = GRID_PLACE[index]
		spots[#spots + 1] = { id = "grid" .. index, kind = "grid", index = index, x = place[1], y = TOP_H + place[2], off = not barOn or same, same = same }
	end
	local flow = 0
	for _, key in ipairs(Layout.GetExtraKeys()) do
		local place = EXTRA_PLACE[key]
		local x, y
		if place then
			x, y = place[1], TOP_H + place[2]
		else
			-- Paddles and added keys: in a row under the controller
			local column, row = flow % 12, math.floor(flow / 12)
			x, y = SHAPE_X + 20 + column * 48, TOP_H + 424 + row * 46
			flow = flow + 1
		end
		spots[#spots + 1] = { id = "key-" .. key, kind = "extra", key = key, x = x, y = y }
	end
	return spots
end

local function NewSpot(parent)
	local s = CK.NewFrame("Button", nil, parent)
	s:SetSize(SPOT_W, SPOT_H)
	s.box = K.Box(s, 4, 1, "BACKGROUND", 1)
	s.box:SetPoints(s)
	s.icon = K.RoundIcon(s, 30, "ARTWORK")
	s.icon:SetPoint("CENTER")
	s.glyph = K.Glyph(s, 22)
	s.glyph:SetPoint("CENTER")
	s.mark = s:CreateTexture(nil, "OVERLAY")
	s.mark:SetTexture(K.TEX .. "ck_diamond")
	s.mark:SetSize(8, 8)
	s.mark:SetPoint("TOPRIGHT", -2, -2)
	s:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	return s
end

function PadPage:Build(parent)
	local f = CK.NewFrame("Frame", nil, parent)
	f:SetAllPoints()
	f:Hide()
	self.frame = f
	self.spotUI = {}
	self.chipUI = {}
	-- The controller, drawn behind the spots (tools/make_art.py: controller)
	local pad = f:CreateTexture(nil, "BACKGROUND", nil, -2)
	pad:SetTexture(ns.ART .. "Controller")
	pad:SetSize(PAD_W, PAD_H)
	pad:SetPoint("TOPLEFT", PAD_X, -(TOP_H + PAD_Y))
	self.pad = pad
	-- The line at the top
	local line = K.Solid(f, KC.line3, 1, "BORDER")
	line:SetPoint("TOPLEFT", 0, -TOP_H + 4)
	line:SetSize(BODY_W - PANEL_W - 12, 1)
	self.detail = K.Detail(f, PANEL_W)
	self.detail:SetPoint("TOPRIGHT")
	self.detail:SetHeight(BODY_H)
	self.picker = K.Picker(f, PANEL_W, C)
	self.picker:SetPoint("TOPRIGHT")
	self.picker:SetHeight(BODY_H)
end

function PadPage:Show()
	self.zone = "list"
	self.frame:Show()
end

function PadPage:Hide()
	self.picker:Close()
	self.frame:Hide()
end

function PadPage:OpenPicker(def)
	def.onBack = def.onBack or function()
		self.picker:Close()
		C:Render()
	end
	self.picker:Open(def)
	C:Render()
end

function PadPage:ClosePicker()
	self.picker:Close()
	C:Render()
end

local function ChipText(id)
	if id == "page" then
		return ("<   %s (%d of %d)   >"):format(Layout.GetPageName(), Layout.GetPage(), Layout.GetPageCount())
	elseif id == "shown" then
		return "Buttons shown..."
	end
end

function PadPage:Render()
	local spots = self:Spots()
	self.spots = spots
	local found = false
	for _, spot in ipairs(spots) do found = found or spot.id == self.focus end
	if not found then self.focus = "grid1" end
	local picking = self.picker:IsOpen()

	-- The top line: chips side by side
	local x, chipIndex = 0, 0
	for _, spot in ipairs(spots) do
		if spot.kind == "chip" then
			chipIndex = chipIndex + 1
			local chip = self.chipUI[chipIndex]
			if not chip then
				chip = K.Button(self.frame, 15)
				chip:SetHeight(30)
				local page = self
				chip:SetScript("OnClick", function(b)
					if b.spotId then
						page.focus = b.spotId
						page:Activate("A")
						C:Render()
					end
				end)
				self.chipUI[chipIndex] = chip
			end
			chip.spotId = spot.id
			chip.label:SetText(ChipText(spot.id))
			local w = math.max(110, chip.label:GetStringWidth() + 28)
			chip:SetWidth(w)
			chip:ClearAllPoints()
			chip:SetPoint("TOPLEFT", self.frame, "TOPLEFT", x, -2)
			-- The page: its < and > for the mouse, on its two ends
			if spot.id == "page" then
				if not self.pageArrows then
					self.pageArrows = {}
					for i, delta in ipairs({ -1, 1 }) do
						local arrow = CreateFrame("Button", nil, self.frame)
						arrow:SetSize(30, 30)
						arrow:SetScript("OnClick", function()
							self.focus = "page"
							self:StepPage(delta)
							C:Render()
						end)
						self.pageArrows[i] = arrow
					end
				end
				local left, right = self.pageArrows[1], self.pageArrows[2]
				left:ClearAllPoints()
				left:SetPoint("LEFT", chip, "LEFT", 0, 0)
				right:ClearAllPoints()
				right:SetPoint("RIGHT", chip, "RIGHT", 0, 0)
				left:SetFrameLevel(chip:GetFrameLevel() + 2)
				right:SetFrameLevel(chip:GetFrameLevel() + 2)
			end
			chip:SetState({ active = spot.id == self.focus and not picking })
			chip:Show()
			spot.x, spot.y, spot.w = x + w / 2, 17, w
			x = x + w + 10
		end
	end
	for i = chipIndex + 1, #self.chipUI do self.chipUI[i]:Hide() end

	-- The sub-tabs: the bar and the form shown are marked; the one with the focus lit
	self.subUI = self.subUI or {}
	local used = {}
	for _, spot in ipairs(spots) do
		if spot.kind == "subtab" then
			local b = self.subUI[spot.id]
			if not b then
				b = K.Button(self.frame, spot.form and 13 or 14)
				b.mark = K.Solid(b, KC.focus, 1, "OVERLAY")
				b.mark:SetPoint("LEFT", 2, 0)
				local page, id = self, spot.id
				b:SetScript("OnClick", function()
					page.focus = id
					page:Activate("A")
					C:Render()
				end)
				self.subUI[spot.id] = b
			end
			used[spot.id] = true
			b:SetSize(SUB_W, spot.h)
			b.mark:SetSize(3, spot.h - 10)
			b.label:SetText(spot.form and FormLabel(spot.form ~= 0 and spot.form or nil) or SUB_NAME[spot.set])
			b:ClearAllPoints()
			b:SetPoint("CENTER", self.frame, "TOPLEFT", spot.x, -spot.y)
			b:SetState({ active = spot.id == self.focus and not picking })
			if spot.form then
				b.mark:SetShown((ViewSpell() or 0) == spot.form)
			else
				b.mark:SetShown(spot.set == self.set)
			end
			b:Show()
		end
	end
	for id, b in pairs(self.subUI) do
		if not used[id] then b:Hide() end
	end

	-- The controller
	local n = 0
	for _, spot in ipairs(spots) do
		if spot.kind ~= "chip" and spot.kind ~= "subtab" then
			n = n + 1
			local s = self.spotUI[n]
			if not s then
				s = NewSpot(self.frame)
				local page = self
				s:SetScript("OnClick", function(b, button)
					if b.spotId then
						page.focus = b.spotId
						page:Activate(button == "RightButton" and "X" or "A")
						C:Render()
					end
				end)
				-- The mouse over a square selects it, so the panel names it
				s:SetScript("OnEnter", function(b)
					if b.spotId and b.spotId ~= page.focus and not page.picker:IsOpen() then
						page.focus = b.spotId
						C:Render()
					end
				end)
				self.spotUI[n] = s
			end
			s.spotId = spot.id
			s:ClearAllPoints()
			s:SetPoint("CENTER", self.frame, "TOPLEFT", spot.x, -spot.y)
			self:DrawSpot(s, spot, spot.id == self.focus and not picking)
			s:Show()
		end
	end
	for i = n + 1, #self.spotUI do self.spotUI[i]:Hide() end

	if picking then
		self.detail:Hide()
		self.picker:Render()
	else
		self.picker:Hide()
		self.detail:Show()
		self.detail:Set(self:Detail())
	end
end

function PadPage:DrawSpot(s, spot, focused)
	local role, icon, kind, glyph
	if spot.kind == "grid" then
		local slot
		role, slot = self:GridState(spot.index)
		kind = KindOf(role)
		glyph = GRID_GLYPH[spot.index]
		if kind == "action" then
			icon = select(2, SlotText(slot))
		else
			icon = IconFor(role)
		end
		if spot.off then icon, kind = nil, "none" end
	else
		role = Layout.GetExtraRole(spot.key, nil, ViewSpell() or 0)
		kind = KindOf(role)
		glyph = KEY_GLYPH[spot.key] or Layout.GetKeyName(spot.key)
		icon = IconFor(role)
	end
	-- Its icon, or the button's own symbol
	s.icon:SetShown(icon ~= nil)
	if icon then s.icon:SetTexture(icon) end
	s.glyph:Set(glyph)
	s.glyph:SetShown(icon == nil)
	local color = KIND_COLOR[kind] or KC.grey
	s.mark:SetVertexColor(color[1], color[2], color[3])
	s.box:SetColors(focused and KC.pressed or KC.boxBg, 1, focused and KC.focus or KC.line1, 1)
	s:SetAlpha(spot.off and 0.6 or 1)
end

function PadPage:FocusedSpot()
	for _, spot in ipairs(self.spots or {}) do
		if spot.id == self.focus then return spot end
	end
end

---------------------------------------------------------------------------
-- What the panel says
---------------------------------------------------------------------------
function PadPage:Detail()
	local spot = self:FocusedSpot()
	if not spot then return { title = Layout.GetSetName(self.set) } end
	if spot.kind == "subtab" and spot.form then
		local spell = spot.form ~= 0 and spot.form or nil
		local name = Layout.GetSetName(self.set)
		local body
		if not spell then
			body = ("%s as it is %s. A shows it."):format(name, Layout.HasDemons() and "with no demon out" or "out of any form")
		elseif Layout.GetVersion(Layout.GetPage(), self.set, spell) then
			body = ("%s has its own buttons %s on this page, shown while %s. A shows them."):format(name, InForm(spell),
				Layout.HasDemons() and "it is out" or "you are in it")
		else
			body = SameText(self.set, spell)
		end
		return { title = FormName(spell), body = body }
	elseif spot.kind == "subtab" then
		return { title = Layout.GetSetName(spot.set), body = spot.set == self.set and "The bar shown: its eight buttons are on the D-pad and the face buttons of the controller."
			or "A shows this bar's eight buttons on the controller." }
	elseif spot.id == "page" then
		local off = {}
		for _, set in ipairs(Layout.SETS) do
			if not Layout.IsBarOn(set) then off[#off + 1] = Layout.BAR_NAMES[set] end
		end
		local used, blocks = Layout.GetBudget()
		return { kicker = ("Page %d of %d"):format(Layout.GetPage(), Layout.GetPageCount()), title = Layout.GetPageName(),
			body = "The page being edited, which is also the page the bar shows. Left and Right go through your active pages; A turns this page's bars on or off. Pages are made active, named and copied on the Profile tab, under Pages.",
			extra = #off > 0 and ("Off on this page: %s."):format(table.concat(off, ", ")) or nil }
	elseif spot.id == "shown" then
		return { title = "Buttons shown", body = "Which buttons your controller has. A button that is not shown here is not used at all, so a controller without paddles has none in the way. You can also add a button by pressing it: a keyboard key, or what your controller's own software sends for a button the game has no name for.",
			extra = "The same for every profile and every character." }
	elseif spot.kind == "grid" then
		local role, slot, version = self:GridState(spot.index)
		local kind = KindOf(role)
		-- What the button does is the title; the button itself is the line above it
		local title, icon, body
		if spot.same then
			title = "The bar itself"
			body = SameText(self.set, ViewSpell())
		elseif spot.off then
			title = "Bar off"
			body = "This bar is off on this page: its buttons are hidden and do nothing. Turn it on with A on the page at the top."
		elseif kind == "action" then
			local name, texture = SlotText(slot)
			title, icon = name or "Empty slot", texture
			body = "Drop a spell, an item or a macro on the button on the bar to change it. A gives the button a job instead; its slot keeps what is in it."
		else
			title, icon = Layout.DescribeRole(role), IconFor(role)
			body = "A chooses another job, X makes it an action slot again (what was in its slot comes back)."
		end
		local where = Layout.GetPageName()
		if ViewSpell() then
			where = where .. ", " .. FormName(ViewSpell())
		end
		return { kicker = Layout.GetButtonName(self.set, spot.index), icon = icon, title = title,
			tag = KIND_NAME[kind], tagColor = KIND_COLOR[kind], body = body, extra = where }
	else
		local role = Layout.GetExtraRole(spot.key, nil, ViewSpell() or 0)
		local kind = KindOf(role)
		local perPage, perStance = Layout.GetExtraScope(spot.key)
		local demons = Layout.HasDemons()
		local each = demons and "with each demon" or "in each stance"
		local scope = (perPage and perStance) and ("Its own on each page, %s."):format(each)
			or perPage and "Its own on each page." or perStance and ("Its own %s."):format(each)
			or ("The same on every page and %s."):format(demons and "with every demon" or "in every stance")
		local hints = " X: per page " .. (perPage and "off" or "on") .. "."
		if Layout.HasStances() then hints = hints .. (demons and " Y: per demon " or " Y: per stance ") .. (perStance and "off" or "on") .. "." end
		return { kicker = Layout.GetKeyName(spot.key), icon = IconFor(role),
			title = role and Layout.DescribeRole(role) or "Game key binding",
			tag = KIND_NAME[kind], tagColor = KIND_COLOR[kind],
			body = (role and "" or "Nothing of Gamepad Unlocked's: the game's key binding of this button runs. ") .. "A chooses a job: any job, one of the two bar modifiers or turning the page included.",
			extra = scope .. hints }
	end
end

function PadPage:Crumb()
	return ("%s › %s › %s%s"):format(Profile().name, Layout.GetPageName(), Layout.GetSetName(self.set),
		ViewSpell() and (" › " .. FormName(ViewSpell())) or "")
end

---------------------------------------------------------------------------
-- The lists
---------------------------------------------------------------------------
local function Done(ok, why)
	if why then C:Toast(why, not ok) end
	ns.Options:Sync()
end

function PadPage:OpenRolePicker(spot)
	local extra = spot.kind == "extra"
	local current
	if extra then
		current = Layout.GetExtraRole(spot.key, nil, ViewSpell() or 0) or "action"
	else
		current = (self:GridState(spot.index))
	end
	local entries = O.RoleEntries(extra)
	for _, entry in ipairs(entries) do
		if entry.action then entry.icon = IconFor(entry.action) end
	end
	self:OpenPicker({
		kicker = extra and "A button outside the bars" or (Layout.GetSetName(self.set) .. (ViewSpell() and (", " .. FormName(ViewSpell())) or "")),
		title = extra and Layout.GetKeyName(spot.key) or Layout.GetButtonName(self.set, spot.index),
		lists = { { label = "Jobs", entries = function() return entries end } },
		current = current,
		onChoose = function(entry)
			if not NotInCombat("Buttons") then return end
			if extra then
				O.SetExtraRole(spot.key, entry.action, ViewSpell() or 0)
			else
				O.SetRole(self.set, spot.index, entry.action, ViewSpell())
			end
			self:ClosePicker()
		end,
	})
end

-- This page's bars, on or off
function PadPage:OpenBars()
	self:OpenPicker({
		kicker = Layout.GetPageName(), title = "Bars on this page",
		lists = {
			{ label = "Bars", current = false, entries = function()
				local list = {}
				for _, set in ipairs(Layout.SETS) do
					list[#list + 1] = { action = set, name = Layout.GetSetName(set) .. (Layout.IsBarOn(set) and ": on" or ": off") }
				end
				return list
			end },
		},
		onChoose = function(entry)
			local ok, why = ns.Profiles:SetBarOn(Layout.GetPage(), entry.action, not Layout.IsBarOn(entry.action))
			self.picker:LoadList()
			return Done(ok, why)
		end,
	})
end

-- The page shown, among the active ones: Left and Right on the page at the top
function PadPage:StepPage(delta)
	local count = Layout.GetPageCount()
	if count < 2 then
		return C:Toast("This profile has one active page. Make more active on the Profile tab, under Pages.", true)
	end
	Profile().page = (Layout.GetPage() - 1 + delta) % count + 1
	ns.RequestRefresh()
	Done(true)
end

function PadPage:OpenShown()
	self:OpenPicker({
		kicker = "Your controller", title = "Buttons shown",
		lists = { { label = "Buttons", entries = function()
			-- Adding comes first: it is the one entry that brings a new button, and at the end
			-- of the list it was out of view, under the fourteen the game knows
			local list = { { action = "add", name = "Add a button by pressing it..." }, { header = "Buttons" } }
			for _, key in ipairs(Layout.GetExtraKeys(true)) do
				list[#list + 1] = { action = key, name = Layout.GetKeyName(key) .. (Layout.IsKeyShown(key) and ": shown" or ": hidden") }
			end
			return list
		end } },
		onChoose = function(entry)
			if entry.action == "add" then
				if not NotInCombat("Buttons") then return end
				C:CaptureKey("Press the button or key you want to add.", function(key)
					local added = ns.account.added
					for _, known in ipairs(added) do
						if known == key then return end
					end
					for _, own in ipairs(ns.db.keys) do
						if own == key then
							C:Toast(Layout.GetKeyName(key) .. " is already a button of the bars.", true)
							return
						end
					end
					added[#added + 1] = key
					ns.account.shown[key] = true
					self.picker:LoadList()
					Done(true, Layout.GetKeyName(key) .. " is added: give it a job on the controller.")
					ns.RequestRefresh()
				end)
				return
			end
			if not NotInCombat("Buttons") then return end
			ns.account.shown[entry.action] = not Layout.IsKeyShown(entry.action)
			self.picker:LoadList()
			ns.RequestRefresh()
			Done(true)
		end,
	})
end

---------------------------------------------------------------------------
-- The pad
---------------------------------------------------------------------------
-- The nearest spot in a direction from the one pointed at
local DIRECTION = { UP = { 0, -1 }, DOWN = { 0, 1 }, LEFT = { -1, 0 }, RIGHT = { 1, 0 } }

function PadPage:Move(name)
	local from = self:FocusedSpot()
	if not from then return end
	local d = DIRECTION[name]
	local best, bestScore
	for _, spot in ipairs(self.spots) do
		if spot ~= from then
			local dx, dy = spot.x - from.x, spot.y - from.y
			local along = dx * d[1] + dy * d[2]
			if along > 4 then
				local across = math.abs(dx * d[2] + dy * d[1])
				local score = along + across * 2.5
				if not bestScore or score < bestScore then best, bestScore = spot, score end
			end
		end
	end
	if best then
		self.focus = best.id
		C:Disarm()
	end
end

function PadPage:Activate(name)
	local spot = self:FocusedSpot()
	if not spot then return end
	if name == "A" then
		if spot.id == "page" then return self:OpenBars() end
		if spot.id == "shown" then return self:OpenShown() end
		if spot.kind == "subtab" and spot.form then
			viewSpell = spot.form ~= 0 and spot.form or nil
			return
		end
		if spot.kind == "subtab" then
			if self.onSub then self.onSub(spot.set) end
			return
		end
		if spot.same then
			return C:Toast(("%s is the same in %s as out of it, on this page: tick it under Profile, Pages, to give it its own buttons."):format(Layout.GetSetName(self.set), FormName(ViewSpell())), true)
		elseif spot.off then
			return C:Toast(Layout.GetSetName(self.set) .. " is off on this page: turn it on with A on the page at the top.", true)
		end
		return self:OpenRolePicker(spot)
	elseif name == "X" then
		if spot.kind == "grid" and not spot.off then
			if not NotInCombat("Buttons") then return end
			O.SetRole(self.set, spot.index, "action", ViewSpell())
		elseif spot.kind == "extra" then
			if not NotInCombat("Buttons") then return end
			local perPage, perStance = Layout.GetExtraScope(spot.key)
			Layout.SetExtraScope(spot.key, not perPage, perStance)
			ns.RequestRefresh()
		end
	elseif name == "Y" then
		if spot.kind == "extra" and Layout.HasStances() then
			if not NotInCombat("Buttons") then return end
			local perPage, perStance = Layout.GetExtraScope(spot.key)
			Layout.SetExtraScope(spot.key, perPage, not perStance)
			ns.RequestRefresh()
		end
	end
end

function PadPage:Press(name)
	if self.picker:IsOpen() then
		self.picker:Press(name)
		C:Render()
		return true
	end
	local spot = self:FocusedSpot()
	if spot and spot.id == "page" and (name == "LEFT" or name == "RIGHT") then
		self:StepPage(name == "LEFT" and -1 or 1)
	elseif DIRECTION[name] then
		self:Move(name)
	elseif name == "A" or name == "X" or name == "Y" then
		self:Activate(name)
	else
		return false
	end
	C:Render()
	return true
end

function PadPage:Help()
	local H = K.H
	if self.picker:IsOpen() then return self.picker:Hints() end
	local hints = { H({ "DPAD" }, "Move") }
	local spot = self:FocusedSpot()
	if spot then
		if spot.kind == "subtab" then
			hints[#hints + 1] = H({ "A" }, "Show", "A")
		elseif spot.id == "page" then
			hints[#hints + 1] = H({ "A" }, "Bars", "A")
		elseif spot.kind == "chip" then
			hints[#hints + 1] = H({ "A" }, "Open", "A")
		elseif spot.kind == "grid" and not spot.off then
			hints[#hints + 1] = H({ "A" }, "Job", "A")
			if KindOf((self:GridState(spot.index))) ~= "action" then hints[#hints + 1] = H({ "X" }, "Action slot", "X") end
		elseif spot.kind == "extra" then
			local perPage, perStance = Layout.GetExtraScope(spot.key)
			hints[#hints + 1] = H({ "A" }, "Job", "A")
			hints[#hints + 1] = H({ "X" }, perPage and "Same on all pages" or "Per page", "X")
			if Layout.HasDemons() then
				hints[#hints + 1] = H({ "Y" }, perStance and "Same with all demons" or "Per demon", "Y")
			elseif Layout.HasStances() then
				hints[#hints + 1] = H({ "Y" }, perStance and "Same in all stances" or "Per stance", "Y")
			end
		end
	end
	hints[#hints + 1] = H({ "LB", "RB" }, "Tab", "RB")
	hints[#hints + 1] = H({ "B" }, "Close", "B")
	return hints
end

-- Points at a button of the grid (a click on a button of the bar, Options:OpenRoleMenu)
function PadPage:FocusButton(index)
	self.focus = "grid" .. index
end

---------------------------------------------------------------------------
-- The Mappings tab: the four bars, each a sub-tab, one shown at a time
---------------------------------------------------------------------------
local Mappings = { set = 0, subs = {} }
for _, set in ipairs(Layout.SETS) do
	local sub = NewPadPage(set)
	sub.onSub = function(to) Mappings:Select(to, true) end
	Mappings.subs[set] = sub
end

function Mappings:Current() return self.subs[self.set] end

-- Shows bar `set`; the focus stays on its sub-tab when it was moved there from one
function Mappings:Select(set, fromSubTab)
	if not self.subs[set] or set == self.set then return end
	local old = self:Current()
	local shown = self.frameShown
	if shown then old:Hide() end
	self.set = set
	local new = self:Current()
	if fromSubTab then new.focus = "sub" .. set end
	if shown then new:Show() end
	C:Render()
end

function Mappings:Build(parent)
	for _, sub in pairs(self.subs) do sub:Build(parent) end
end
function Mappings:Show()
	self.frameShown = true
	self:Current():Show()
end
function Mappings:Hide()
	self.frameShown = false
	self:Current():Hide()
end
function Mappings:Render() return self:Current():Render() end
function Mappings:Press(name) return self:Current():Press(name) end
function Mappings:Help() return self:Current():Help() end
function Mappings:Crumb() return self:Current():Crumb() end
function Mappings:FocusButton(index) return self:Current():FocusButton(index) end

C:AddPage({ key = "mappings", label = "Mappings" }, Mappings)

O = ns.Options.internal
