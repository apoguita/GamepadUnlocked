local ADDON, ns = ...

-- Exposed for /run debugging. Blizzard code never reads it.
_G.GamepadUnlocked = ns

ns.name = ADDON
ns.version = C_AddOns.GetAddOnMetadata(ADDON, "Version") or "dev"
ns.ART = "Interface\\AddOns\\" .. ADDON .. "\\Art\\"

---------------------------------------------------------------------------
-- Saved settings
---------------------------------------------------------------------------
-- Slot order everywhere in this addon (same as Blizzard's controller bars):
--        2            6
--     1     3      5     7        1-4 = D-pad left/up/right/down
--        4            8           5-8 = face left/top/right/bottom
local DEFAULTS = {
	enabled = true,
	toggleLayers = true,
	locked = true,
	scale = 1,
	point = { 0, 270 },    -- centre of the bar, measured from the bottom-centre of the screen
	activeScale = 1.2,     -- the set you are holding grows by this much
	inactiveAlpha = 0.8,   -- the other sets fade to this
	cooldownNumbers = true, -- count down the seconds left on a slot that is on cooldown
	procGlow = true,       -- glow a button whose spell has procced, or has come free for a moment
	keepRanks = true,      -- move a spell on the controller's slots up when a new rank of it is learned
	ranks = {},            -- per character, what Ranks.lua last saw in each slot
	labelStyle = "auto",   -- auto | xbox | playstation | nintendo
	slotSource = "gamepad", -- gamepad (Blizzard's controller-bar slots) | bars (regular action bar slots)
	page = 1,              -- which of Blizzard's three controller-bar pages to show (gamepad source only)
	pages = true,          -- the page can be turned; off, the bar stays on the one above
	showPager = true,      -- the page selector under the bottom set (pages can be turned without it, by a bound button)
	-- What changes with your stance or form: one of Layout.STANCE_CHOICES. Out of the box it is
	-- "custom", the player's own pick of the four layouts (Layout.STANCE_LAYOUTS) with none of
	-- them ticked: nothing changes until the player says so. The other choices are older ones
	-- that picked for the player; /gpu stance still takes them.
	stanceSet = "custom",
	stancePicked = false,  -- a setup saved by an older version has been turned into the player's own pick (Layout.AdoptStancePick)
	stanceMain = false,
	stanceLT = false,
	stanceRT = false,
	stanceBoth = false,
	-- stancePages = { [page] = { stanceMain = true, ... } }: the same four, ticked page by page
	-- (Layout.GetPageStance). Not here: a profile without it is given one from the four above.
	manageGamepad = true,  -- turn controller input (GamePadEnable) on while Gamepad Unlocked is active
	softInteract = true,   -- make the Interact command pick nearby loot, NPCs and objects by itself
	interactReach = true,  -- use the Gamepad UI's wider interact arc and range
	menuNav = true,        -- the D-pad, A and B work the quest and flight master windows (Menus.lua)
	minimapIcon = true,    -- a button on the minimap that opens and closes the settings (Minimap.lua)
	minimapAngle = 215,    -- where on the minimap's edge it sits, in degrees
	frontTargeting = false, -- the enemy the game picks for you has to be in front of you, as in Gamepad UI mode
	keys = { "PADDLEFT", "PADDUP", "PADDRIGHT", "PADDDOWN", "PAD3", "PAD4", "PAD2", "PAD1" },
	modKeys = { "PADLTRIGGER", "PADRTRIGGER" },
	-- What the eight buttons do while no trigger is held:
	--   "action"      an action slot you can drop things into
	--   "pass"        Gamepad Unlocked leaves the button to your own key binding
	--   "cmd:<NAME>"  run a game command (the names used by the Key Bindings screen)
	-- The top face button (Y) is the mouse button; its role is Layout.CURSOR_ROLE, see Mouse.lua.
	roles = { "action", "action", "action", "action", "cmd:INTERACTTARGET", "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" },
	layerRoles = {},       -- [trigger set][button]; absent entries are action slots
	-- What a button does on one page instead of the two above: [page][set 0-3][button]. A job
	-- given on the bar or in the settings goes here (Layout.SetRole).
	pageRoles = {},
	jobsPaged = false,     -- the jobs of an older version, which were on every page, have been moved to their page
	mainFormSlots = {},    -- [form spell ID] = reserved eight-slot block
	mainFormRoles = {},    -- [form spell ID][button]; absent entries are action slots
	-- The wheels (Wheel.lua): [wheel] = { name = what the player called it, slots = [1-8] = what
	-- the slot does: "cmd:<NAME>" (a job), "spell:<id>", "item:<id>" or "macro:<name>"; an absent
	-- slot is empty }. Which stick picks, and when the slot is used: "release" as the wheel's button
	-- is let go, "press" at the button's next press. wheelsMade: the first two were filled once.
	wheels = {},
	wheelsMade = false,
	wheelStick = "right",
	wheelFire = "release",
	-- The two buttons that are the mouse buttons while the controller's mouse cursor is out: a
	-- button name, or "game" to leave that one to the game's own setting.
	mouseMode = true,      -- a button on the bar brings the mouse pointer out; off, that button is an action slot
	mouseIndex = 6,        -- the no-trigger button that was the mouse button when mouse mode was switched off
	gamePointer = true,    -- the game may bring its own mouse pointer out (a window opens, a spell is aimed); off, it is told not to
	specLayouts = true,    -- each talent group has its own jobs and its own slots (Specs.lua)
	mouseScroll = true,    -- while the pointer is out the two triggers are the mouse wheel, up and down (Mouse.lua)
	clickLeft = "PADLSTICK",
	clickRight = "PADRSTICK",
	cursorSpeed = 1,       -- how fast the stick moves the mouse cursor, as a multiple of the player's own setting
	mouseHintShown = false, -- the chat line that explains the clicks, said the first time the pointer comes out
	mouseStep = 0,         -- how far this setup has been brought along by GiveMouseButton
	stanceNoteShown = false, -- the chat line telling a Druid which buttons change with the form
	formNotes = {},        -- per character: has been told about a shapeshift on a button that changes with the form
	plainKeys = {},        -- buttons given a job on the Other buttons page: they are no modifier stand-ins while we are active
	standIns = {},         -- [Ctrl | Alt | Shift] = the button chosen to be held for combinations, or "none"; one not in here is as the game has it
	cvarBackup = {},       -- the player's own value of every console variable we changed
	cvarApplied = {},      -- the value we changed it to
	introShown = false,
	console = {},          -- the settings window (Console.lua): { tab, section = { [tab] = section }, pos }
}
ns.DEFAULTS = DEFAULTS

local function CopyDefaults(dst, src)
	for key, value in pairs(src) do
		if type(value) == "table" then
			if type(dst[key]) ~= "table" then
				dst[key] = {}
			end
			CopyDefaults(dst[key], value)
		elseif dst[key] == nil then
			dst[key] = value
		end
	end
	return dst
end

local function IsOneOf(value, ...)
	for i = 1, select("#", ...) do
		if value == select(i, ...) then
			return true
		end
	end
	return false
end
ns.IsOneOf = IsOneOf

-- Saved variables are plain text the player can edit, and they outlive versions of this addon,
-- so anything out of range goes back to its default instead of breaking the bars later.
local function IsRole(value)
	return type(value) == "string" and (value == "action" or value == "pass" or value == "none" or value:match("^cmd:[%w_]+$") ~= nil)
end

-- What a slot of a wheel can hold (Wheel.lua).
local function IsWheelRole(value)
	return type(value) == "string" and (value:match("^cmd:[%w_]+$") ~= nil or value:match("^spell:%d+$") ~= nil
		or value:match("^item:%d+$") ~= nil or value:match("^macro:.+$") ~= nil)
end

local BAR_SETTINGS = {
	page = true, pages = true, showPager = true, slotSource = true, stanceSet = true,
	stanceMain = true, stanceLT = true, stanceRT = true, stanceBoth = true, stancePicked = true,
	stancePages = true,
}

local function SanitizeBarSettings(bar)
	if not IsOneOf(bar.page, 1, 2, 3) then bar.page = DEFAULTS.page end
	if type(bar.pages) ~= "boolean" then bar.pages = DEFAULTS.pages end
	if type(bar.showPager) ~= "boolean" then bar.showPager = DEFAULTS.showPager end
	if not IsOneOf(bar.slotSource, "gamepad", "bars") then bar.slotSource = DEFAULTS.slotSource end
	if not IsOneOf(bar.stanceSet, unpack(ns.Layout.STANCE_CHOICES)) then bar.stanceSet = DEFAULTS.stanceSet end
	for _, entry in ipairs(ns.Layout.STANCE_LAYOUTS) do
		if type(bar[entry[1]]) ~= "boolean" then bar[entry[1]] = DEFAULTS[entry[1]] end
	end
	if bar.stancePages ~= nil and type(bar.stancePages) ~= "table" then bar.stancePages = nil end
	ns.Layout.SyncStancePages(bar)
	if type(bar.stancePicked) ~= "boolean" then bar.stancePicked = DEFAULTS.stancePicked end
end

local function Sanitize(db)
	local function Reset(key)
		local default = DEFAULTS[key]
		db[key] = type(default) == "table" and CopyTable(default) or default
	end
	if type(db.scale) ~= "number" or db.scale < 0.4 or db.scale > 2.5 then Reset("scale") end
	if type(db.activeScale) ~= "number" or db.activeScale < 1 or db.activeScale > 1.6 then Reset("activeScale") end
	if type(db.inactiveAlpha) ~= "number" or db.inactiveAlpha < 0.2 or db.inactiveAlpha > 1 then Reset("inactiveAlpha") end
	if type(db.cursorSpeed) ~= "number" or db.cursorSpeed < 0.25 or db.cursorSpeed > 4 then Reset("cursorSpeed") end
	if not IsOneOf(db.labelStyle, "auto", "xbox", "playstation", "nintendo") then Reset("labelStyle") end
	SanitizeBarSettings(db)
	if type(db.point[1]) ~= "number" or type(db.point[2]) ~= "number" then
		Reset("point")
	end
	for i = 1, 8 do
		if type(db.keys[i]) ~= "string" or db.keys[i] == "" then db.keys[i] = DEFAULTS.keys[i] end
		if not IsRole(db.roles[i]) then
			db.roles[i] = DEFAULTS.roles[i]
		end
	end
	for _, layouts in ipairs({ db.layerRoles, db.mainFormRoles }) do
		for id, roles in pairs(layouts) do
			if type(id) ~= "number" or id % 1 ~= 0 or id < 1
				or (layouts == db.layerRoles and id > 3) or type(roles) ~= "table" then
				layouts[id] = nil
			else
				for index, role in pairs(roles) do
					if type(index) ~= "number" or index < 1 or index > 8 or index % 1 ~= 0 or not IsRole(role) then
						roles[index] = nil
					end
				end
			end
		end
	end
	for page, sets in pairs(db.pageRoles) do
		if type(page) ~= "number" or page % 1 ~= 0 or page < 1 or page > ns.Layout.NUM_PAGES or type(sets) ~= "table" then
			db.pageRoles[page] = nil
		else
			for set, roles in pairs(sets) do
				if type(set) ~= "number" or set % 1 ~= 0 or set < 0 or set > 3 or type(roles) ~= "table" then
					sets[set] = nil
				else
					for index, role in pairs(roles) do
						if type(index) ~= "number" or index < 1 or index > 8 or index % 1 ~= 0 or not IsRole(role) then
							roles[index] = nil
						end
					end
				end
			end
		end
	end
	db.wheelRoles = nil -- an unreleased build's single wheel
	for wheel, record in pairs(db.wheels) do
		if type(wheel) ~= "number" or wheel % 1 ~= 0 or wheel < 1 or wheel > ns.Layout.NUM_WHEELS or type(record) ~= "table" then
			db.wheels[wheel] = nil
		else
			if type(record.name) ~= "string" or record.name == "" then record.name = nil end
			if type(record.slots) ~= "table" then record.slots = {} end
			for index, role in pairs(record.slots) do
				if type(index) ~= "number" or index < 1 or index > 8 or index % 1 ~= 0 or not IsWheelRole(role) then
					record.slots[index] = nil
				end
			end
		end
	end
	if type(db.wheelsMade) ~= "boolean" then Reset("wheelsMade") end
	if not IsOneOf(db.wheelStick, "left", "right") then Reset("wheelStick") end
	if not IsOneOf(db.wheelFire, "release", "press") then Reset("wheelFire") end
	for i = 1, 2 do
		if type(db.modKeys[i]) ~= "string" or db.modKeys[i] == "" then db.modKeys[i] = DEFAULTS.modKeys[i] end
	end
	-- A click button has to be a button name. It cannot be a trigger (a held trigger must stay a
	-- trigger) and the two clicks cannot share one; either falls back to the game's own setting.
	for _, key in ipairs({ "clickLeft", "clickRight" }) do
		local value = db[key]
		if type(value) ~= "string" or value == "" or (value ~= "game" and value ~= value:upper()) then
			value = DEFAULTS[key]
		end
		if value == db.modKeys[1] or value == db.modKeys[2] then
			value = "game"
		end
		db[key] = value
	end
	if db.clickLeft == db.clickRight then
		db.clickRight = "game"
	end
	for character, record in pairs(db.ranks) do
		if type(record) ~= "table" then db.ranks[character] = nil end
	end
	for character, told in pairs(db.formNotes) do
		if told ~= true then db.formNotes[character] = nil end
	end
	for key, plain in pairs(db.plainKeys) do
		if type(key) ~= "string" or key ~= key:upper() or plain ~= true then db.plainKeys[key] = nil end
	end
	local seen = {}
	for _, key in ipairs(ns.Layout.OTHER_KEYS) do seen[key] = true end
	local extraKeys = {}
	if type(db.extraKeys) == "table" then
		for _, key in ipairs(db.extraKeys) do
			if type(key) == "string" and key ~= "" and key == key:upper() and not seen[key] then
				extraKeys[#extraKeys + 1] = key
				seen[key] = true
			end
		end
	else
		-- Earlier versions kept the bindings but only displayed the last captured key.
		for key in pairs(db.plainKeys) do
			if key ~= "" and not seen[key] then extraKeys[#extraKeys + 1] = key end
		end
		table.sort(extraKeys)
	end
	db.extraKeys = extraKeys
	db.mouseTipShown = nil -- used by 1.2.0 only
	-- Version 1.3.0 kept its own notes on the mouse button. Its "given" meant the button had no
	-- job before, which is what "pass" says now; anything else it wrote is dropped.
	db.mouseButtonSet = nil
	if db.mouseNews == "given" then
		db.mouseNews = "pass"
	end
	if type(db.mouseStep) ~= "number" then Reset("mouseStep") end
	if db.mouseNews ~= nil and not IsRole(db.mouseNews) then db.mouseNews = nil end
	for _, key in ipairs({ "mouseMode", "gamePointer", "frontTargeting", "minimapIcon", "menuNav", "toggleLayers", "mouseScroll", "specLayouts" }) do
		if type(db[key]) ~= "boolean" then Reset(key) end
	end
	for modifier, button in pairs(db.standIns) do
		local isName = type(button) == "string" and button ~= "" and (button == "none" or button == button:upper())
		if not IsOneOf(modifier, "Ctrl", "Alt", "Shift") or not isName then db.standIns[modifier] = nil end
	end
	if not IsOneOf(db.mouseIndex, 1, 2, 3, 4, 5, 6, 7, 8) then Reset("mouseIndex") end
	-- The chat channel this character wrote on last with the chat keyboard (Chat/Message.lua).
	if db.chatChannel ~= nil and (type(db.chatChannel) ~= "table" or type(db.chatChannel.chatType) ~= "string") then
		db.chatChannel = nil
	end
	-- With mouse mode off no button is the mouse button: one that still says so is an action slot.
	if not db.mouseMode then
		for index = 8, 1, -1 do
			if ns.Layout.IsCursorRole(db.roles[index]) then
				db.roles[index], db.mouseIndex = "action", index
			end
		end
	end
end

---------------------------------------------------------------------------
-- Output
---------------------------------------------------------------------------
local PREFIX = "|cff5fd7ffGamepad Unlocked|r: "
function ns.Print(...)
	local parts = {}
	for i = 1, select("#", ...) do
		parts[i] = tostring((select(i, ...)))
	end
	print(PREFIX .. table.concat(parts, " "))
end

---------------------------------------------------------------------------
-- Sealed values
---------------------------------------------------------------------------
-- While the game's addon restrictions are in force (in combat, among other times) some of what
-- it tells an addon comes back sealed: a "secret" value that can be stored and passed on, but not
-- compared, calculated with or handed to most game functions. Doing any of that is an error on
-- the spot. Blizzard's interface code marks which answers can be sealed (SecretWhen... in
-- Blizzard_APIDocumentationGenerated); nothing in this addon may read one of those.
function ns.IsSealed(value)
	return issecretvalue ~= nil and issecretvalue(value)
end

-- For /gpu status and /gpu trace: "yes", "no", or that this client cannot say.
function ns.DescribeSealing()
	local secrets = C_Secrets
	if not (secrets and secrets.HasSecretRestrictions) then
		return "this client does not say"
	end
	if not secrets.HasSecretRestrictions() then
		return "no"
	end
	return secrets.ShouldCooldownsBeSecret and secrets.ShouldCooldownsBeSecret() and "yes, and cooldowns are sealed right now"
		or "yes, but cooldowns are not sealed right now"
end

---------------------------------------------------------------------------
-- Errors
---------------------------------------------------------------------------
-- The game hides addon errors unless the player has switched them on, so an error in the code
-- that draws the bar would end that update without anyone seeing why. Code run through ns.Try
-- still hands every error to the game's own error handler, exactly as an uncaught one would be;
-- on top of that the first one is said in chat and they are kept for /gpu status, so a problem
-- can be reported even with errors hidden. One failing handler or button does not stop the next.
local MAX_PROBLEMS = 8 -- different errors kept; repeats of a kept one are only counted
local problems = {}    -- { text = "...", count = n }, in order of first appearance
local problemByText = {}

local function Record(text)
	local problem = problemByText[text]
	if problem then
		problem.count = problem.count + 1
	elseif #problems < MAX_PROBLEMS then
		problem = { text = text, count = 1 }
		problems[#problems + 1] = problem
		problemByText[text] = problem
		if #problems == 1 then
			ns.Print("|cffff4040Something went wrong inside Gamepad Unlocked|r, so part of the bar may not be updating. Type /gpu status to see the error.")
		end
		if ns.Trace then
			ns.Trace:Add("ERROR " .. text)
		end
	end
end

local function OnError(message)
	Record(tostring(message))
	geterrorhandler()(message)
	return message
end

-- Runs fn(...). Returns true and what it returned, or false after reporting what went wrong.
function ns.Try(fn, ...)
	return xpcall(fn, OnError, ...)
end

function ns.GetProblems()
	return problems
end

-- The game refuses some calls from addons, in a fight above all. That is not an error in Lua:
-- the call simply does nothing and the game announces it with one of these events, which nobody
-- sees. They are kept with the errors, so that a button that quietly does nothing can be traced.
local function OnBlocked(_, addon, what)
	if addon == ADDON then
		Record(("The game refused to let Gamepad Unlocked call %s."):format(tostring(what)))
	end
end

---------------------------------------------------------------------------
-- Events: modules register handlers here, Core owns the single event frame
---------------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
local handlers = {}

function ns.On(event, fn)
	if not handlers[event] then
		handlers[event] = {}
		eventFrame:RegisterEvent(event)
	end
	table.insert(handlers[event], fn)
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
	for _, fn in ipairs(handlers[event]) do
		ns.Try(fn, event, ...)
	end
end)

ns.On("ADDON_ACTION_BLOCKED", OnBlocked)
ns.On("ADDON_ACTION_FORBIDDEN", OnBlocked)

---------------------------------------------------------------------------
-- Combat: protected frames and bindings can only be changed out of combat
---------------------------------------------------------------------------
local pending, order = {}, {}

-- Runs fn now, or as soon as combat ends. A later call with the same key replaces the earlier one.
-- Returns true when it ran right away.
function ns.RunOutOfCombat(key, fn)
	if InCombatLockdown() then
		if not pending[key] then
			order[#order + 1] = key
		end
		pending[key] = fn
		return false
	end
	fn()
	return true
end

ns.On("PLAYER_REGEN_ENABLED", function()
	local keys = order
	order = {}
	for _, key in ipairs(keys) do
		local fn = pending[key]
		pending[key] = nil
		fn()
	end
end)

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
-- Blizzard's own Gamepad UI ("Enable Gamepad UI" in Options > Gamepad) has its own cross hotbar and
-- rebinds the same buttons. Gamepad Unlocked is for the normal interface, so it stands down while that is on.
-- Changing that option reloads the UI, so checking once per load is enough.
function ns.IsGamepadUI()
	return C_InputInterfaceStyle ~= nil
		and Enum.InputDeviceInterfaceType ~= nil
		and C_InputInterfaceStyle.GetCurrentStyle() == Enum.InputDeviceInterfaceType.Gamepad
end

function ns.IsActive()
	return ns.db.enabled and not ns.IsGamepadUI()
end

local built = false

-- Applies every setting. Out of combat only; use ns.RequestRefresh from anywhere else.
function ns.Refresh()
	if ns.IsActive() then
		if not built then
			ns.Bars:Create()
			ns.Buttons:Create()
			ns.Bindings:Create()
			built = true
		end
		ns.CVars:Apply()
		ns.Buttons:Assign()
		ns.Bars:Apply()
		ns.Bindings:Apply()
		ns.Wheel:Apply()
		ns.Mouse:Apply()
		ns.Ranks:CheckSoon() -- ranks learned while Gamepad Unlocked was off or idle
	else
		if built then
			ns.Wheel:Release()
			ns.Bindings:Clear()
			ns.Buttons:Release()
			ns.Bars:Hide()
		end
		ns.Mouse:Release()
		ns.CVars:RestoreAll()
	end
	if ns.Options then
		ns.Options:Sync()
	end
	if ns.Menus then
		ns.Menus:Update()
	end
end

-- Returns true when the change was applied right away, false when it waits for combat to end.
function ns.RequestRefresh()
	local ranNow = ns.RunOutOfCombat("refresh", ns.Refresh)
	if not ranNow then
		ns.Print("In combat; the change is applied when the fight ends.")
	end
	return ranNow
end

function ns.IsBuilt()
	return built
end

function ns.GetBarProfile()
	return ns.barProfile or ns.db
end

function ns.GetSettingStore(key)
	return BAR_SETTINGS[key] and ns.GetBarProfile() or ns.db
end

-- Which button is a slot and which has a job is kept apart for each talent group as well: these
-- tables of ns.db are the active group's own, kept under db.specLayouts[group] and put in their
-- places in ns.db when the group becomes active, so that everything that reads ns.db.pageRoles
-- reads the active group's. The first group seen takes the tables as they are; one that comes
-- after it starts with a copy.
local LAYOUT_TABLES = { "roles", "layerRoles", "pageRoles", "mainFormRoles" }

local function SelectSpecLayout(db, group)
	if not db.specLayouts then
		return
	end
	if type(db.specJobs) ~= "table" then db.specJobs = {} end
	local layout = db.specJobs[group]
	if type(layout) ~= "table" then
		local copy = next(db.specJobs) ~= nil
		layout = {}
		for _, key in ipairs(LAYOUT_TABLES) do
			layout[key] = copy and CopyTable(db[key]) or db[key]
		end
		db.specJobs[group] = layout
	end
	for _, key in ipairs(LAYOUT_TABLES) do
		if type(layout[key]) ~= "table" then layout[key] = CopyTable(db[key]) end
		db[key] = layout[key]
	end
	Sanitize(db)
end

-- Forever's primary and secondary talent groups can have the same class specialization.
local function SelectBarProfile()
	local getGroup = C_SpecializationInfo and C_SpecializationInfo.GetActiveSpecGroup
	local group = getGroup and getGroup()
	if ns.IsSealed(group) or not IsOneOf(group, 1, 2) or ns.activeSpecGroup == group then
		return false
	end
	local db = ns.db
	if type(db.barProfiles) ~= "table" then db.barProfiles = {} end
	local profile = db.barProfiles[group]
	if type(profile) ~= "table" then
		profile = {}
		for key in pairs(BAR_SETTINGS) do
			profile[key] = type(db[key]) == "table" and CopyTable(db[key]) or db[key]
		end
		db.barProfiles[group] = profile
	end
	SanitizeBarSettings(profile)
	local first = ns.activeSpecGroup == nil
	ns.activeSpecGroup, ns.barProfile = group, profile
	SelectSpecLayout(db, group)
	if ns.Specs then
		ns.Specs:OnGroupChanged(first)
	end
	return true
end

local function RefreshBarProfile()
	if not ns.db then return end
	ns.RunOutOfCombat("bar-profile", function()
		if SelectBarProfile() then ns.Refresh() end
	end)
end

if C_EventUtils and C_EventUtils.IsEventValid and C_EventUtils.IsEventValid("ACTIVE_TALENT_GROUP_CHANGED") then
	ns.On("ACTIVE_TALENT_GROUP_CHANGED", RefreshBarProfile)
end
ns.On("PLAYER_ENTERING_WORLD", RefreshBarProfile)

-- Called by the secure header (in combat too) each time it has pointed the buttons at their
-- slots, with the page they now show. The page is remembered for the next login; with the
-- regular action bars as the slots there is only one, and the saved page is kept for later.
function ns.OnPageShown(page)
	ns.Bars:OnPageChanged(page)
	local profile = ns.GetBarProfile()
	if ns.Layout.GetPageCount() > 1 and profile.page ~= page then
		profile.page = page
		-- A button's job belongs to the page: the pictures of the jobs follow it. (Which button
		-- is a job and which a slot was changed by the secure header already.)
		ns.Buttons:UpdateRoleWidgets()
		ns.Options:Sync()
	end
end

-- The top face button: Y, Triangle, or X on a Nintendo pad.
local MOUSE_INDEX = 6

-- Switches mouse mode on or off. Off, the button that was the mouse button becomes an ordinary
-- action slot: on each page it holds whatever the player drops on it. Which button that was is
-- remembered, and it is the mouse button again when the mode is switched back on, unless the
-- player has given it another job in between, or another button has the job by then.
function ns.SetMouseMode(on)
	local db = ns.db
	local Layout = ns.Layout
	db.mouseMode = on
	if on then
		-- A mouse button saved on a page was only hidden while mouse mode was off, and is back.
		-- With none on any page, the button that was the mouse button is made one again: on every
		-- page if it was (mouseEveryPage, noted below), on the page being shown otherwise.
		if not Layout.HasCursorRole() then
			if db.mouseEveryPage ~= false and db.roles[db.mouseIndex] == "action" and Layout.GetRole(0, db.mouseIndex) == "action" then
				db.roles[db.mouseIndex] = Layout.CURSOR_ROLE
			elseif Layout.GetRole(0, db.mouseIndex) == "action" then
				Layout.SetRole(0, db.mouseIndex, Layout.CURSOR_ROLE)
			end
		end
	else
		-- A mouse button that is on every page (an older setup's, or with slots that have no
		-- pages) is taken off, and where it was is remembered. One saved on a page stays saved:
		-- Layout.GetRole shows it as a slot while mouse mode is off.
		local everyPage = false
		for index = 8, 1, -1 do
			if Layout.IsCursorRole(db.roles[index]) then
				db.roles[index], db.mouseIndex, everyPage = "action", index, true
			end
		end
		db.mouseEveryPage = everyPage
		-- This setting does not reach the pointer the game brings out by itself. A player who wants
		-- no stick pointer at all is told where the switch for that one is.
		if db.gamePointer and ns.Mouse:IsAvailable() then
			ns.Print("Mouse mode is off. The game still brings its own pointer out when a window opens: to stop that too, untick \"The game may bring the pointer out\" on the Mouse mode page, or type /gpu gamepointer off.")
		end
	end
	return ns.RequestRefresh()
end

-- The top face button is the mouse button for every setup, and Gamepad Unlocked binds it, the way it
-- binds Interact. A new setup starts that way. One from an earlier version that has the mouse
-- button on no button at all is given it there, once, whatever the button was doing: up to 1.2
-- it was left to the player's own key binding, and 1.3.0 gave it the job only where it had none,
-- so a player whose Y did something else still had to find the menu entry. What the button was
-- is kept in db.mouseNews until the player has been told, so the chat line can say how to put it
-- back. After that the player's own choice stands, including taking the mouse button off again.
local MOUSE_STEP = 2 -- 1 was version 1.3.0's

local function GiveMouseButton(db)
	if db.mouseStep >= MOUSE_STEP then
		return
	end
	db.mouseStep = MOUSE_STEP
	if not db.mouseMode then
		return -- the player wants no mouse button
	end
	for index = 1, 8 do
		if ns.Layout.IsCursorRole(db.roles[index]) then
			return
		end
	end
	db.mouseNews = db.roles[MOUSE_INDEX]
	db.roles[MOUSE_INDEX] = ns.Layout.CURSOR_ROLE
end

-- Once. Up to 1.8.0 a job was on its button on every page. Jobs belong to a page now, every one
-- of them: the ones the bar starts with on Main (Interact, the game menu, Jump), the mouse
-- button, and whatever the player gave a button on any layout. The ones there were are moved to
-- the page they were most likely given on: the first, or the page the bar was kept on with pages
-- switched off. On the other pages those buttons are slots. It runs after GiveMouseButton, which
-- looks at what Y was doing before.
local function PageJobs(db)
	if db.jobsPaged then
		return
	end
	db.jobsPaged = true
	local page = db.pages == false and IsOneOf(db.page, 1, 2, 3) and db.page or 1
	local function Move(set, index, role)
		db.pageRoles[page] = db.pageRoles[page] or {}
		db.pageRoles[page][set] = db.pageRoles[page][set] or {}
		if db.pageRoles[page][set][index] == nil then
			db.pageRoles[page][set][index] = role
		end
	end
	for index = 1, 8 do
		if db.roles[index] ~= "action" then
			Move(0, index, db.roles[index])
			db.roles[index] = "action"
		end
	end
	for set, roles in pairs(db.layerRoles) do
		for index, role in pairs(roles) do
			Move(set, index, role)
		end
		db.layerRoles[set] = nil
	end
end

---------------------------------------------------------------------------
-- Coming from FreeControl
---------------------------------------------------------------------------
-- Gamepad Unlocked began as a fork of FreeControl, and takes over a player's FreeControl settings
-- once. The game reads an addon's saved settings from a file named after the addon, so FreeControl's
-- can be read only while FreeControl itself is loaded; OptionalDeps in the .toc loads it first. Each
-- of ours that is still empty is given a copy of FreeControl's, with its command and button names
-- changed to ours. FreeControl is then turned off for this character from the next reload, as the
-- two would fight over the controller; another character keeps it until it logs in and is moved too.
-- Key bindings are the game's, kept whichever addons are loaded: those of FreeControl's commands are
-- moved to ours at the first login (ns.MoveFreeControlBindings).
local LEGACY_DBS = {
	{ "GamepadUnlockedDB", "FreeControlDB" },
	{ "GamepadUnlockedChatDB", "FreeControlChatDB" },
	{ "GamepadUnlockedKeysDB", "FreeControlKeysDB" },
	{ "GamepadUnlockedCharacterDB", "FreeControlCharacterDB" },
}

-- A name of FreeControl's as ours: FREECONTROL_PARTYNEXT, CLICK FreeControlWheel1:LeftButton.
local function Renamed(value)
	if type(value) ~= "string" then
		return value
	end
	return (value:gsub("FREECONTROL_", "GAMEPADUNLOCKED_"):gsub("FreeControl(%u)", "GamepadUnlocked%1"))
end
ns.RenamedFromFreeControl = Renamed

local function RenamedCopy(value)
	if type(value) ~= "table" then
		return Renamed(value)
	end
	local copy = {}
	for key, inner in pairs(value) do
		copy[Renamed(key)] = RenamedCopy(inner)
	end
	return copy
end

local function TakeOverFreeControl()
	for _, names in ipairs(LEGACY_DBS) do
		local ours, theirs = names[1], names[2]
		if _G[ours] == nil and type(_G[theirs]) == "table" then
			_G[ours] = RenamedCopy(_G[theirs])
			ns.tookFreeControlSettings = true
		end
	end
	if C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("FreeControl") and C_AddOns.DisableAddOn then
		C_AddOns.DisableAddOn("FreeControl", UnitName("player"))
		ns.turnedFreeControlOff = true
	end
end

-- Every button a binding of FreeControl's could be on: the controller's, the keyboard's and the
-- mouse's, alone and with each combination of modifiers.
local function EveryKey()
	local keys = {
		"PAD1", "PAD2", "PAD3", "PAD4", "PAD5", "PAD6", "PADDUP", "PADDDOWN", "PADDLEFT", "PADDRIGHT",
		"PADLSHOULDER", "PADRSHOULDER", "PADLTRIGGER", "PADRTRIGGER", "PADLSTICK", "PADRSTICK",
		"PADBACK", "PADFORWARD", "PADSYSTEM", "PADSOCIAL", "PADPADDLE1", "PADPADDLE2", "PADPADDLE3", "PADPADDLE4",
		"BUTTON3", "BUTTON4", "BUTTON5", "MOUSEWHEELUP", "MOUSEWHEELDOWN",
		"SPACE", "TAB", "ESCAPE", "ENTER", "BACKSPACE", "`", "-", "=", "[", "]", ";", "'", ",", ".", "/", "\\",
	}
	for i = 0, 9 do
		keys[#keys + 1] = tostring(i)
		keys[#keys + 1] = "NUMPAD" .. i
	end
	for i = 1, 12 do
		keys[#keys + 1] = "F" .. i
	end
	for code = string.byte("A"), string.byte("Z") do
		keys[#keys + 1] = string.char(code)
	end
	if ns.db and type(ns.db.extraKeys) == "table" then
		for _, key in ipairs(ns.db.extraKeys) do
			keys[#keys + 1] = key
		end
	end
	local all = {}
	for _, modifiers in ipairs({ "", "ALT-", "CTRL-", "SHIFT-", "ALT-CTRL-", "ALT-SHIFT-", "CTRL-SHIFT-", "ALT-CTRL-SHIFT-" }) do
		for _, key in ipairs(keys) do
			all[#all + 1] = modifiers .. key
		end
	end
	return all
end

-- Moves each key binding to one of FreeControl's commands onto ours. Returns how many moved.
function ns.MoveFreeControlBindings()
	local moved = 0
	for _, key in ipairs(EveryKey()) do
		local action = GetBindingAction(key)
		if action and Renamed(action) ~= action then
			SetBinding(key, Renamed(action))
			moved = moved + 1
		end
	end
	if moved > 0 then
		SaveBindings(GetCurrentBindingSet())
	end
	return moved
end

ns.On("ADDON_LOADED", function(_, name)
	if name ~= ADDON then
		return
	end
	TakeOverFreeControl()
	if type(GamepadUnlockedCharacterDB) ~= "table" then
		-- Each character gets its own copy of the old account settings on first login.
		local legacy = type(GamepadUnlockedDB) == "table" and GamepadUnlockedDB
		GamepadUnlockedCharacterDB = legacy and CopyTable(legacy) or {}
	end
	ns.db = CopyDefaults(GamepadUnlockedCharacterDB, DEFAULTS)
	ns.activeSpecGroup, ns.barProfile = nil, nil
	Sanitize(ns.db)
	GiveMouseButton(ns.db)
	PageJobs(ns.db)
end)

-- Said at the first login at which Gamepad Unlocked is in use, which need not be the one that made the change.
local function SayMouseNews()
	local was = ns.db.mouseNews
	if not was or not ns.Mouse:IsEnabled() then
		return
	end
	ns.db.mouseNews = nil
	local name = ns.Layout.GetButtonName(ns.Layout.SET_NONE, MOUSE_INDEX)
	local kind, command = ns.Layout.ParseRole(was)
	local before
	if kind == "cmd" then
		before = ("It was \"%s\" before: to put that back, click %s on the bar."):format(ns.Layout.GetCommandInfo(command), name)
	elseif kind == "action" then
		before = ("It was an action slot before, and what was in it is still there: to put that back, click %s on the bar."):format(name)
	else
		before = ("To give %s another job, click it on the bar."):format(name)
	end
	ns.Print(("New: %s is now the mouse button. Press it and the right stick steers a mouse pointer; %s. Press it again to put the pointer away. %s"):format(
		name, ns.Mouse:DescribeClicks(), before))
end

-- Said once, the first time a Druid logs in: more of their bar changes with the form than a
-- player coming from another class, or from an earlier version, would expect.
local function SayStanceNote()
	local db = ns.db
	if db.stanceNoteShown or ns.GetBarProfile().stanceSet ~= "auto" then
		return
	end
	-- On automatic only a class whose forms replace the whole bar has more than one group.
	local groups = ns.Layout.GetStanceGroups()
	if #groups < 2 then
		return
	end
	db.stanceNoteShown = true
	if ns.IsBuilt() and ns.Bindings.header:GetAttribute("fc-main-forms") then
		ns.Print("All eight Main buttons have their own action slots in each form. Leave the form to get your normal Main layout back.")
		return
	end
	ns.Print(("Druid: %s change with your form on page %d, so each form has its own buttons there. The %s set, the face buttons and the other pages stay the same in every form: put your shapeshifts there. Stance sets on the settings page (/gpu) changes this."):format(
		ns.Layout.DescribeStanceGroups(groups), ns.Layout.GetStancePage(), ns.Layout.GetSetName(ns.Layout.SET_BOTH)))
end

ns.On("PLAYER_LOGIN", function()
	SelectBarProfile()
	ns.Options:Create()
	ns.RunOutOfCombat("refresh", ns.Refresh)
	if not ns.db.freeControlBindingsMoved then
		ns.RunOutOfCombat("freecontrol-bindings", function()
			ns.db.freeControlBindingsMoved = true
			local moved = ns.MoveFreeControlBindings()
			if moved > 0 then
				ns.Print(("Moved %d key binding%s from FreeControl."):format(moved, moved == 1 and "" or "s"))
			end
		end)
	end
	if ns.tookFreeControlSettings then
		ns.Print("Your FreeControl settings are now Gamepad Unlocked's: FreeControl was the addon this one grew from.")
	end
	if ns.turnedFreeControlOff then
		ns.Print("FreeControl is turned off for this character from the next reload, as the two would fight over the controller. Type /reload now.")
	end
	if ns.IsGamepadUI() and ns.db.enabled then
		ns.Print("Gamepad UI mode is on, so Gamepad Unlocked is idle. Turn off Options > Gamepad > Enable Gamepad UI to use it.")
		return
	elseif not ns.db.enabled then
		return
	end
	if not ns.db.introShown then
		ns.db.introShown = true
		ns.db.mouseNews = nil -- these lines cover the mouse button
		ns.Print("Press a trigger to toggle its layer, or press both to toggle the combined layer. Assign Return to main layer under /gpu buttons or Key Bindings.")
		if ns.Mouse:IsAvailable() and ns.Mouse:GetBarButtonName() then
			ns.Print(("%s brings out a mouse pointer that the right stick steers; %s."):format(ns.Mouse:GetBarButtonName(), ns.Mouse:DescribeClicks()))
		end
	end
	SayMouseNews()
	ns.Layout.Prepare()
	SayStanceNote()
end)

-- Console variables are saved by the client on the way out, so the player's own values go back first.
ns.On("PLAYER_LOGOUT", function()
	ns.CVars:RestoreAll()
end)
