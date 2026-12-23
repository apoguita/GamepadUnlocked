local _, ns = ...
local Layout = ns.Layout

-- The wheels: rings of eight slots, each brought up by a button of its own. A stick picks a slot
-- by the way it is tilted, and the slot is used when the button is let go, or, if the player
-- prefers, at the button's next press. A profile has as many as the player made, each a job
-- ("Wheel 1", "Wheel 2", ...) that any button can be given: one for the party, one for loot rolls
-- and grouping up, one for a class's cooldowns...
--
-- A slot holds a spell, an item or a macro (dropped on it), or one of the jobs that can be done
-- from a wheel in a fight: Gamepad Unlocked's own (the party, grouping up, loot rolls, the page) and
-- the game's targeting commands that have a macro line of their own. Interact, Jump and the like
-- are key bindings and nothing else: no addon can run one from a button, so they are not offered.
-- Nothing a wheel holds takes an action slot: a spell is cast by its name, an item used by its
-- number and a macro run by its name, so there can be as many wheels as there are buttons.
--
-- How it works in a fight. Each wheel's button (GamepadUnlockedWheel1, 2, ...) is a secure action
-- button, bound like any other job of Gamepad Unlocked's. A snippet the bar's header wraps round its
-- click reads where the stick is with GetGamePadState, which the game lets secure code ask in a
-- fight (Blizzard_RestrictedAddOnEnvironment/RestrictedEnvironment.lua), works out the slot from
-- the angle, and gives the button that slot's macro just before the click is acted on. What
-- every slot does is handed to its button beforehand, out of combat, as two attributes:
--   fc-kind-<i>   "macrotext" (a line to run) or "macro" (a macro of the player's, by name)
--   fc-value-<i>  the line, or the macro's name
-- Gamepad Unlocked's own jobs are lines that click their buttons as a key press would: /click with the
-- press flag (Blizzard_ChatFrameBase/Shared/SlashCommands.lua), which their snippets act on.
--
-- One wheel is up at a time: bringing one up puts away any other. The ring on screen is ordinary
-- code: shown and hidden through CallMethod, it follows the stick by itself (OnGamePadStick) and
-- takes the sticks while it is up, so that neither moves the character or the camera meanwhile,
-- as the quick phrases window does. Showing and hiding a frame that is not protected is allowed in
-- a fight.
local Wheel = {}
ns.Wheel = Wheel

-- A wheel has as many slots as the player wants, from 1 to MAX_SLOTS: the circle is cut into that
-- many equal parts, the first at the top.
Wheel.MAX_SLOTS = 12
Wheel.DEFAULT_SLOTS = 8
Wheel.DEAD_ZONE = 0.5 -- how far the stick has to be tilted to pick a slot; less is no slot at all
Wheel.STICKS = { { "right", "Right stick" }, { "left", "Left stick" } }
Wheel.FIRE_MODES = {
	{ "release", "When I let go of the button" },
	{ "press", "When I press the button again" },
}
-- The eight directions, clockwise from the top: a slot is named by the nearest.
Wheel.DIRECTIONS = { "Up", "Up-right", "Right", "Down-right", "Down", "Down-left", "Left", "Up-left" }

-- The game's commands a slot can take: the macro line that does the same. Only these: the rest of
-- the game's commands have no macro line, and a button can only run a macro.
Wheel.MACROS = {
	TARGETNEARESTENEMY = "/targetenemy",
	TARGETPREVIOUSENEMY = "/targetenemy 1",
	TARGETNEARESTFRIEND = "/targetfriend",
	TARGETSELF = "/target player",
	STARTATTACK = "/startattack",
	ASSISTTARGET = "/assist",
	DISMOUNT = "/dismount",
}

-- The first two wheels the first time: the two the bar's jobs ask for most, the party and the
-- loot and group jobs. They are the player's to change from then on.
Wheel.STARTERS = {
	{ name = "Party", slots = {
		"cmd:TARGETSELF", "cmd:TARGETPARTYMEMBER1", "cmd:TARGETPARTYMEMBER2", "cmd:TARGETPARTYMEMBER3",
		"cmd:TARGETPARTYMEMBER4", "cmd:GAMEPADUNLOCKED_TARGETMENU", "cmd:GAMEPADUNLOCKED_PARTYPREV", "cmd:GAMEPADUNLOCKED_PARTYNEXT",
	} },
	{ name = "Loot and group", slots = {
		"cmd:GAMEPADUNLOCKED_ROLLNEED", "cmd:GAMEPADUNLOCKED_ACCEPTGROUP", "cmd:GAMEPADUNLOCKED_ROLLGREED", "cmd:GAMEPADUNLOCKED_LEAVEPARTY",
		"cmd:GAMEPADUNLOCKED_ROLLPASS", "cmd:GAMEPADUNLOCKED_INVITE", "cmd:GAMEPADUNLOCKED_INVITEORREQUEST", "cmd:GAMEPADUNLOCKED_TARGETMENU",
	} },
}

-- Which stick the game reports where: the stick's place in GetGamePadState().sticks. The game
-- names them (C_GamePad.StickIndexToConfigName); the usual order is the fallback.
local STICK_NAMES = { left = { Left = true, Movement = true }, right = { Right = true, Camera = true } }

-- Restricted snippet, self = a wheel's button, control = the bar's header. The first press
-- brings the ring up (putting away any other wheel's) and does nothing else. Then, at the release
-- (or at the next press, with fc-wheel-fire "press"), the slot the stick points at is given to
-- the button, and the button's own click, which follows this, runs it. With the stick at rest, or
-- on an empty slot, the button has nothing to do and the ring just goes away: that is how a wheel
-- is put away unused.
--   on the header:  fc-wheel-fire ("release" or "press"), fc-wheel-stick (the stick's place in
--                   GetGamePadState().sticks), fc-wheel-dead-zone, fc-wheel-open (the wheel that
--                   is up), and a frame ref fc-wheel-<n> to each wheel's button
--   on the button:  fc-wheel (its number), fc-slots (how many), fc-open (set while it is up),
--                   fc-kind-<i>, fc-value-<i>
local WHEEL_ONCLICK = [=[
	local press = control:GetAttribute("fc-wheel-fire") == "press"
	if press and not down then
		return
	end
	local wheel = self:GetAttribute("fc-wheel")
	if not self:GetAttribute("fc-open") then
		if down then
			local other = control:GetAttribute("fc-wheel-open")
			local was = other and control:GetFrameRef("fc-wheel-" .. other)
			if was then
				was:SetAttribute("fc-open", nil)
			end
			control:SetAttribute("fc-wheel-open", wheel)
			self:SetAttribute("type", nil)
			self:SetAttribute("fc-open", true)
			self:CallMethod("GamepadUnlocked_Open", wheel)
		end
		return
	end
	if down and not press then
		return
	end
	local index
	local state = GetGamePadState and GetGamePadState()
	local sticks = state and state.sticks
	local stick = sticks and sticks[control:GetAttribute("fc-wheel-stick") or 2]
	if stick and stick.len and stick.len >= (control:GetAttribute("fc-wheel-dead-zone") or 0.5) then
		local sector = 360 / (self:GetAttribute("fc-slots") or 8)
		index = floor(((math.deg(math.atan2(stick.x, stick.y)) + sector / 2) % 360) / sector) + 1
	end
	local kind = index and self:GetAttribute("fc-kind-" .. index)
	if kind == "macrotext" then
		self:SetAttribute("type", "macro")
		self:SetAttribute("macro", nil)
		self:SetAttribute("macrotext", self:GetAttribute("fc-value-" .. index))
	elseif kind == "macro" then
		self:SetAttribute("type", "macro")
		self:SetAttribute("macrotext", nil)
		self:SetAttribute("macro", self:GetAttribute("fc-value-" .. index))
	else
		self:SetAttribute("type", nil)
		index = nil
	end
	self:SetAttribute("fc-open", nil)
	control:SetAttribute("fc-wheel-open", nil)
	self:CallMethod("GamepadUnlocked_Close", wheel, index)
]=]

---------------------------------------------------------------------------
-- The wheels and their slots
---------------------------------------------------------------------------
-- A wheel's saved record: { name, size, slots }, made when it is first asked for. Asking for a
-- wheel past the last makes the profile have that many.
function Wheel:Get(wheel)
	local wheels = ns.db.wheels
	wheels[wheel] = wheels[wheel] or { slots = {} }
	if wheel > self:GetCount() then ns.db.wheelCount = wheel end
	return wheels[wheel]
end

-- How many wheels the profile has
function Wheel:GetCount()
	return ns.db and ns.db.wheelCount or 0
end

-- How many slots a wheel has
function Wheel:GetSize(wheel)
	local record = ns.db.wheels[wheel]
	return record and record.size or self.DEFAULT_SLOTS
end

-- Out of combat. A slot past the new size keeps what it holds, unused, in case it comes back.
function Wheel:SetSize(wheel, size)
	size = math.max(1, math.min(self.MAX_SLOTS, size))
	self:Get(wheel).size = size ~= self.DEFAULT_SLOTS and size or nil
	ns.RequestRefresh()
end

-- A new wheel after the last, empty. Returns its number, or nil when there are as many as can be.
function Wheel:Add()
	local count = self:GetCount()
	if count >= Layout.MAX_WHEELS then return nil end
	ns.db.wheelCount = count + 1
	ns.db.wheels[count + 1] = { slots = {} }
	ns.RequestRefresh()
	return count + 1
end

-- Removes a wheel. The ones after it move up, and every button of the profile that brought one
-- of them up still does: its job is renumbered. A button that brought this one up has no job
-- any more (an action slot on a bar; the game's binding on another button). Out of combat.
function Wheel:Remove(wheel)
	local count = self:GetCount()
	if wheel < 1 or wheel > count then return false end
	local wheels = ns.db.wheels
	for other = wheel, count do
		wheels[other] = wheels[other + 1]
	end
	ns.db.wheelCount = count - 1
	local function Renumber(t)
		for k, v in pairs(t) do
			if type(v) == "table" then
				Renumber(v)
			elseif type(v) == "string" then
				local n = tonumber(v:match("^cmd:GAMEPADUNLOCKED_WHEEL(%d+)$"))
				if n == wheel then
					t[k] = nil
				elseif n and n > wheel then
					t[k] = "cmd:GAMEPADUNLOCKED_WHEEL" .. (n - 1)
				end
			end
		end
	end
	Renumber(ns.profile.pages)
	Renumber(ns.profile.extra)
	ns.RequestRefresh()
	return true
end

-- What the player called it, or "Wheel <n>".
function Wheel:GetName(wheel)
	return ns.db.wheels[wheel] and ns.db.wheels[wheel].name or ("Wheel " .. wheel)
end

-- The label of the job that brings it up.
function Wheel:GetLabel(wheel)
	local name = ns.db and ns.db.wheels[wheel] and ns.db.wheels[wheel].name
	return name and ("Wheel %d: %s"):format(wheel, name) or ("Wheel " .. wheel)
end

function Wheel:SetName(wheel, name)
	name = type(name) == "string" and name:match("^%s*(.-)%s*$") or ""
	self:Get(wheel).name = name ~= "" and name or nil
	ns.RequestRefresh()
end

-- A slot's saved content: "none", "cmd:<NAME>", "spell:<id>", "item:<id>" or "macro:<name>".
function Wheel:GetRole(wheel, index)
	local record = ns.db.wheels[wheel]
	return record and record.slots[index] or "none"
end

-- Out of combat (RequestRefresh waits for the fight to end).
function Wheel:SetRole(wheel, index, role)
	self:Get(wheel).slots[index] = role ~= "none" and role or nil
	ns.RequestRefresh()
end

-- The first two wheels, filled once.
local function MakeStarters()
	local db = ns.db
	if db.wheelsMade then
		return
	end
	db.wheelsMade = true
	for wheel, starter in ipairs(Wheel.STARTERS) do
		if not (db.wheels[wheel] and next(db.wheels[wheel].slots)) then
			db.wheels[wheel] = { name = starter.name, slots = CopyTable(starter.slots) }
		end
	end
end

-- How a job is done from a wheel: the line to run, or nil for a job a wheel cannot do. Out of
-- combat (it asks the bar's buttons for their names).
local function LineFor(command)
	if Wheel.MACROS[command] then
		return Wheel.MACROS[command]
	end
	if Layout.GetCommandWheel(command) or command == Layout.CURSOR_COMMAND or Layout.GetHeldPage(command) then
		return nil -- a wheel, the pointer, which wants the stick the wheel has, and a page held: a slot is no button to hold
	end
	local how, target = ns.Bindings:GetRoleBinding("cmd:" .. command)
	if how == "click" then
		return ("/click %s LeftButton true"):format(target)
	end
	return nil
end

function Wheel:CanHold(command)
	return LineFor(command) ~= nil
end

-- Splits a slot's content into its kind and what it names.
local function Parse(role)
	local kind, value = role:match("^(%a+):(.+)$")
	return kind or role, value
end

-- What a wheel's button is given for a slot: "macrotext" and the line, "macro" and the macro's
-- name, or nothing. A spell is cast by its name, which the game takes for its highest rank, and
-- an item used by its number. Out of combat.
function Wheel:GetFire(wheel, index)
	local kind, value = Parse(self:GetRole(wheel, index))
	if kind == "cmd" then
		local line = LineFor(value)
		if line then
			return "macrotext", line
		end
	elseif kind == "spell" then
		local name = C_Spell.GetSpellName(tonumber(value))
		if name then
			return "macrotext", "/cast " .. name
		end
	elseif kind == "item" then
		return "macrotext", "/use item:" .. value
	elseif kind == "macro" then
		return "macro", value
	end
	return nil
end

-- What a slot shows: its picture, or nil for an empty one.
function Wheel:GetPicture(wheel, index)
	local kind, value = Parse(self:GetRole(wheel, index))
	if kind == "cmd" then
		local _, art = Layout.GetCommandInfo(value)
		return ns.ART .. art
	elseif kind == "spell" then
		return C_Spell.GetSpellTexture(tonumber(value))
	elseif kind == "item" then
		return C_Item.GetItemIconByID(tonumber(value))
	elseif kind == "macro" then
		local _, icon = GetMacroInfo(value)
		return icon
	end
	return nil
end

-- What a slot is called.
function Wheel:GetSlotLabel(wheel, index)
	local kind, value = Parse(self:GetRole(wheel, index))
	if kind == "cmd" then
		return (Layout.GetCommandInfo(value))
	elseif kind == "spell" then
		return C_Spell.GetSpellName(tonumber(value)) or ("Spell " .. value)
	elseif kind == "item" then
		return C_Item.GetItemNameByID(tonumber(value)) or ("Item " .. value)
	elseif kind == "macro" then
		return "Macro: " .. value
	end
	return "Empty"
end

-- What a slot can be given, for the menus: { the content, label }. A spell, item or macro is
-- given by dropping it on the slot; the one a slot holds is in the list, so it shows as chosen.
function Wheel:Choices(wheel, index)
	local choices = { { "none", "Empty" } }
	local current = wheel and self:GetRole(wheel, index)
	if current and Parse(current) ~= "cmd" and current ~= "none" then
		choices[#choices + 1] = { current, self:GetSlotLabel(wheel, index) }
	end
	local seen = {}
	local function Add(command, label)
		if not seen[command] and self:CanHold(command) then
			seen[command] = true
			choices[#choices + 1] = { "cmd:" .. command, label }
		end
	end
	for _, command in ipairs(Layout.COMMANDS) do
		Add(command[1], command[2])
	end
	for _, job in ipairs(Layout.MORE_JOBS) do
		Add(job[1], job[2])
	end
	for _, page in ipairs(Layout.PAGE_ROLES) do
		Add(page[1], page[2])
	end
	Add(Layout.RELEASE_ROLE_COMMAND, "Return to main layer")
	return choices
end

-- Where slot `index` of a ring of `size` points: its angle, clockwise from the top
local function SlotAngle(index, size)
	return (index - 1) * 360 / size
end

-- The direction slot `index` of a wheel points to, by the nearest of the eight names
function Wheel:GetDirection(wheel, index)
	local angle = SlotAngle(index, self:GetSize(wheel))
	return self.DIRECTIONS[math.floor(((angle + 22.5) % 360) / 45) + 1]
end

-- The name of slot `index` of a wheel, by its direction.
function Wheel:GetSlotName(wheel, index)
	return ("Slot %d (%s)"):format(index, self:GetDirection(wheel, index))
end

-- The slot a stick tilted to x, y points at on a ring of `size`; nil within the dead zone.
-- Clockwise from the top, the same sum the snippet does.
function Wheel.IndexFor(x, y, size)
	if math.sqrt(x * x + y * y) < Wheel.DEAD_ZONE then
		return nil
	end
	local sector = 360 / (size or Wheel.DEFAULT_SLOTS)
	return math.floor(((math.deg(math.atan2(x, y)) + sector / 2) % 360) / sector) + 1
end

-- What the cursor carries, as a slot's content: a spell, an item, a macro or a mount (as the spell
-- that summons it); nil for anything else.
local function CursorRole()
	local kind, a, _, d = GetCursorInfo()
	if kind == "spell" then
		local spell = tonumber(d) or tonumber(a)
		return spell and ("spell:%d"):format(spell)
	elseif kind == "item" and tonumber(a) then
		return ("item:%d"):format(a)
	elseif kind == "macro" and a then
		local name = GetMacroInfo(a)
		return name and ("macro:" .. name)
	elseif kind == "mount" then
		local spell = ns.Mounts.GetSpell(a)
		return spell and ("spell:%d"):format(spell)
	end
	return nil
end

---------------------------------------------------------------------------
-- The ring on screen
---------------------------------------------------------------------------
local ART = ns.ART
local RADIUS = 92
local SLOT_SIZE = 44
local RING_SIZE = 2 * RADIUS + SLOT_SIZE + 24

function Wheel:Redraw()
	local ring, wheel = self.ring, self.current
	if not (ring and wheel) then
		return
	end
	ring.title:SetText(self:GetName(wheel))
	local size = self:GetSize(wheel)
	for index, widget in ipairs(ring.slots) do
		if index <= size then
			local angle = math.rad(SlotAngle(index, size))
			widget:ClearAllPoints()
			widget:SetPoint("CENTER", ring, "CENTER", RADIUS * math.sin(angle), RADIUS * math.cos(angle))
			local picture = self:GetPicture(wheel, index)
			widget.icon:SetTexture(picture)
			widget.icon:SetAlpha(picture and 1 or 0)
			widget.glyph:SetAlpha(picture and 0 or 0.5)
			widget:Show()
		else
			widget:Hide()
		end
	end
	self:Highlight(self.focus)
end

-- Lights up slot `index` (nil: none) and says in the middle what it is.
function Wheel:Highlight(index)
	self.focus = index
	local ring = self.ring
	if not (ring and self.current) then
		return
	end
	for other, widget in ipairs(ring.slots) do
		widget.lit:SetAlpha(other == index and 1 or 0)
	end
	if index then
		ring.label:SetText(self:GetSlotLabel(self.current, index))
	elseif self.editing then
		ring.label:SetText("Drop a spell, item, macro or mount on a slot, or click one to give it a job")
	else
		ring.label:SetText("")
	end
end

local function SlotTooltip(widget)
	local wheel = Wheel.current
	GameTooltip:SetOwner(widget, "ANCHOR_RIGHT")
	GameTooltip:SetText(Wheel:GetSlotLabel(wheel, widget.index), 1, 1, 1)
	GameTooltip:AddLine(Wheel:GetSlotName(wheel, widget.index), 0.37, 0.84, 1)
	GameTooltip:AddLine("Drop a spell, item, macro or mount here, drag it off to take it away, or click to give the slot a job.", 0.6, 0.6, 0.6, true)
	GameTooltip:Show()
end

-- A spell, item or macro dropped on a slot (setting a wheel up, out of combat). Whatever the slot
-- held goes onto the cursor in its place, as on an action bar.
local function Drop(widget)
	if InCombatLockdown() or not GetCursorInfo() then
		return
	end
	local role = CursorRole()
	if not role then
		ns.Print("A wheel's slot takes a spell, an item, a macro or a mount.")
		return
	end
	ClearCursor()
	Wheel:SetRole(Wheel.current, widget.index, role)
	Wheel:Redraw()
end

-- A spell, item or macro dragged off a slot: picked up, as from an action bar.
local function Lift(widget)
	if InCombatLockdown() then
		return
	end
	local kind, value = Parse(Wheel:GetRole(Wheel.current, widget.index))
	if kind == "spell" and C_Spell.PickupSpell then
		if not ns.Mounts.Pickup(tonumber(value)) then
			C_Spell.PickupSpell(tonumber(value))
		end
	elseif kind == "item" and C_Item.PickupItem then
		C_Item.PickupItem(tonumber(value))
	elseif kind == "macro" and PickupMacro then
		PickupMacro(value)
	else
		return
	end
	Wheel:SetRole(Wheel.current, widget.index, "none")
	Wheel:Redraw()
end

local function CreateSlot(ring, index)
	local widget = CreateFrame("Button", nil, ring)
	widget.index = index
	widget:SetSize(SLOT_SIZE, SLOT_SIZE)
	-- Its place on the ring is set by Redraw, by how many slots the wheel has
	local base = widget:CreateTexture(nil, "BACKGROUND")
	base:SetAllPoints()
	base:SetTexture(ART .. "Round-Base")
	widget.icon = widget:CreateTexture(nil, "BORDER")
	widget.icon:SetPoint("TOPLEFT", 2, -2)
	widget.icon:SetPoint("BOTTOMRIGHT", -2, 2)
	local mask = widget:CreateMaskTexture()
	mask:SetTexture(ART .. "Round-Mask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetAllPoints(widget.icon)
	widget.icon:AddMaskTexture(mask)
	widget.glyph = widget:CreateTexture(nil, "BORDER", nil, 2)
	widget.glyph:SetPoint("CENTER")
	widget.glyph:SetSize(20, 20)
	widget.glyph:SetTexture(ART .. "Round-Mask")
	local border = widget:CreateTexture(nil, "ARTWORK")
	border:SetAllPoints()
	border:SetTexture(ART .. "Round-Border")
	widget.lit = widget:CreateTexture(nil, "OVERLAY")
	widget.lit:SetAllPoints()
	widget.lit:SetTexture(ART .. "Round-Checked")
	widget.lit:SetAlpha(0)
	widget:EnableMouse(false)
	widget:RegisterForClicks("LeftButtonUp")
	widget:RegisterForDrag("LeftButton")
	widget:SetScript("OnEnter", SlotTooltip)
	widget:SetScript("OnLeave", function() GameTooltip:Hide() end)
	widget:SetScript("OnReceiveDrag", Drop)
	widget:SetScript("OnDragStart", Lift)
	widget:SetScript("OnClick", function(self)
		if GetCursorInfo() then
			Drop(self)
		else
			ns.Options:OpenWheelMenu(self, Wheel.current, self.index)
		end
	end)
	return widget
end

local function CreateRing()
	local ring = CreateFrame("Frame", "GamepadUnlockedWheelRing", UIParent)
	ring:SetSize(RING_SIZE, RING_SIZE)
	ring:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
	ring:SetFrameStrata("DIALOG")
	ring:Hide()
	local shade = ring:CreateTexture(nil, "BACKGROUND")
	shade:SetAllPoints()
	shade:SetTexture(ART .. "Round-Mask")
	shade:SetVertexColor(0, 0, 0, 0.45)
	ring.title = ring:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	ring.title:SetPoint("BOTTOM", ring, "TOP", 0, 2)
	ring.label = ring:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	ring.label:SetPoint("CENTER")
	ring.label:SetWidth(RADIUS * 1.3)
	ring.label:SetWordWrap(true)
	ring.slots = {}
	for index = 1, Wheel.MAX_SLOTS do
		ring.slots[index] = CreateSlot(ring, index)
	end
	-- Setting a wheel up: a button to finish.
	ring.done = CreateFrame("Button", nil, ring, "UIPanelButtonTemplate")
	ring.done:SetSize(90, 22)
	ring.done:SetPoint("TOP", ring, "BOTTOM", 0, -4)
	ring.done:SetText("Done")
	ring.done:SetScript("OnClick", function() Wheel:StopEditing() end)
	ring.done:Hide()
	-- The sticks are the ring's while it is up: the one that picks lights its slot up.
	if ring.EnableGamePadStick then
		ring:EnableGamePadStick(true)
		ring:SetScript("OnGamePadStick", function(_, stick, x, y)
			if STICK_NAMES[ns.db.wheelStick][stick] then
				Wheel:Highlight(Wheel.current and Wheel.IndexFor(x or 0, y or 0, Wheel:GetSize(Wheel.current)))
			end
		end)
	end
	return ring
end

-- From the snippet, through CallMethod: a wheel's button was pressed (in a fight too).
function Wheel:Open(wheel)
	self:StopEditing()
	self.current, self.open, self.focus = wheel, wheel, nil
	self:Redraw()
	self.ring:Show()
end

-- And the slot it used, or nil for none.
function Wheel:Close(wheel, index)
	if self.open == wheel then
		self.open = nil
	end
	self.used = index
	if not self.editing and not self.open then
		self.ring:Hide()
	end
end

-- The wheel that is up, or nil.
function Wheel:GetOpen()
	return self.open
end

-- Setting a wheel up: the ring stays on screen, and the mouse drops things on its slots and
-- clicks them for their jobs. Out of combat.
function Wheel:Edit(wheel)
	if InCombatLockdown() then
		ns.Print("A wheel cannot be set up in combat.")
		return
	end
	self.current, self.editing, self.focus = wheel or self.current or 1, true, nil
	for _, widget in ipairs(self.ring.slots) do
		widget:EnableMouse(true)
	end
	self.ring.done:Show()
	self:Redraw()
	self.ring:Show()
end

function Wheel:StopEditing()
	if not self.editing then
		return
	end
	self.editing = false
	for _, widget in ipairs(self.ring.slots) do
		widget:EnableMouse(false)
	end
	self.ring.done:Hide()
	if not self.open then
		self.ring:Hide()
	end
end

-- The wheel being set up, or nil.
function Wheel:GetEditing()
	return self.editing and self.current or nil
end

---------------------------------------------------------------------------
-- The buttons
---------------------------------------------------------------------------
-- The stick's place in GetGamePadState().sticks. The game names its sticks counting from 0
-- (StickIndexToConfigName), and the list counts from 1, as ConsolePort reads it too.
local function StickIndex()
	local wanted = STICK_NAMES[ns.db.wheelStick]
	local name = C_GamePad and C_GamePad.StickIndexToConfigName
	if name then
		for index = 0, 7 do
			local ok, found = pcall(name, index)
			if ok and found and wanted[found] then
				return index + 1
			end
		end
	end
	return ns.db.wheelStick == "left" and 1 or 2
end

-- Out of combat. Needs the bar's header (Bindings:Create).
function Wheel:Create(header)
	self.header = header
	self.buttons = {}
	for wheel = 1, Layout.MAX_WHEELS do
		local button = CreateFrame("Button", "GamepadUnlockedWheel" .. wheel, header, "SecureActionButtonTemplate")
		button:RegisterForClicks("AnyDown", "AnyUp")
		button:SetAttribute("fc-wheel", wheel)
		header:WrapScript(button, "OnClick", WHEEL_ONCLICK)
		header:SetFrameRef("fc-wheel-" .. wheel, button)
		function button:GamepadUnlocked_Open(which)
			ns.Try(Wheel.Open, Wheel, which)
		end
		function button:GamepadUnlocked_Close(which, index)
			ns.Try(Wheel.Close, Wheel, which, index)
		end
		self.buttons[wheel] = button
	end
	-- The ring is made now, out of combat: whether a frame takes the sticks may not be changed
	-- in a fight, and the first time a wheel comes up may be in one.
	self.ring = CreateRing()
end

-- Out of combat. Hands every wheel's button what its slots do, and the header how the wheels are
-- worked.
function Wheel:Apply()
	if not self.buttons then
		return
	end
	MakeStarters()
	local header, press = self.header, ns.db.wheelFire == "press"
	header:SetAttribute("fc-wheel-fire", ns.db.wheelFire)
	header:SetAttribute("fc-wheel-stick", StickIndex())
	header:SetAttribute("fc-wheel-dead-zone", self.DEAD_ZONE)
	header:SetAttribute("fc-wheel-open", nil)
	local count = self:GetCount()
	for wheel, button in ipairs(self.buttons) do
		-- A wheel past the last has no slots: its button does nothing
		local size = wheel <= count and self:GetSize(wheel) or 0
		button:SetAttribute("fc-slots", math.max(size, 1))
		for index = 1, self.MAX_SLOTS do
			local kind, value
			if index <= size then kind, value = self:GetFire(wheel, index) end
			button:SetAttribute("fc-kind-" .. index, kind)
			button:SetAttribute("fc-value-" .. index, value)
		end
		-- With "release" the button acts as it is let go, whatever the game's "cast on key down"
		-- setting says; with "press", as the second press goes down.
		button:SetAttribute("useOnKeyDown", press)
		button:SetAttribute("fc-open", nil)
		button:SetAttribute("type", nil)
	end
	self.open = nil
	if not self.editing then
		self.ring:Hide()
	end
	self:Redraw()
end

-- Out of combat: Gamepad Unlocked was switched off. The ring goes away and the buttons do nothing.
function Wheel:Release()
	if not self.buttons then
		return
	end
	self.header:SetAttribute("fc-wheel-open", nil)
	for _, button in ipairs(self.buttons) do
		button:SetAttribute("fc-open", nil)
		button:SetAttribute("type", nil)
	end
	self:StopEditing()
	self.open = nil
	self.ring:Hide()
end

-- For /gpu status.
function Wheel:Describe()
	local stick = ns.db.wheelStick == "left" and "left stick" or "right stick"
	local fire = ns.db.wheelFire == "press" and "at the next press" or "on release"
	local wheels = {}
	for wheel = 1, self:GetCount() do
		local count = 0
		for index = 1, self:GetSize(wheel) do
			count = count + (self:GetRole(wheel, index) ~= "none" and 1 or 0)
		end
		local key = GetBindingKey(ns.Bindings.WHEEL_COMMANDS[Layout.WHEEL_JOBS[wheel][1]])
		wheels[wheel] = ("%s (%d of %d slots%s)"):format(self:GetName(wheel), count, self:GetSize(wheel), key and ", on " .. key or "")
	end
	return ("%s, used %s. %s"):format(stick, fire, table.concat(wheels, "; "))
end
