local ADDON, ns = ...

-- Exposed for /run debugging. Blizzard code never reads it.
_G.GamepadUnlocked = ns

ns.name = ADDON
ns.version = C_AddOns.GetAddOnMetadata(ADDON, "Version") or "dev"
if ns.version:find("@", 1, true) then ns.version = "dev" end -- run from the repository, not a release zip
ns.ART = "Interface\\AddOns\\" .. ADDON .. "\\Art\\"

---------------------------------------------------------------------------
-- Saved settings
---------------------------------------------------------------------------
-- Everything is organized top to bottom (redesign-plan.md):
--
--   Profile  a complete set of everything functional, as if it were another character: its pages,
--            what every button does and holds, its extra buttons, its wheels, how it is worked.
--            A character has as many as it likes; one is loaded at a time. One can be tied to a
--            talent group, so that it loads when that group does, and any can be loaded by hand.
--   Page     32 buttons in a row of the controller's slots: four bars.
--   Bar      eight buttons, Top, Left, Right and Bottom, as the game names them: reached with no
--            modifier, LT, RT and LT + RT. Each can be turned off, page by page.
--   Button   an action slot, or a job.
--
-- How the bar looks is not part of any profile: it stays the same whichever is loaded.
--
-- Saved per character in GamepadUnlockedSetupDB:
--   look      appearance (LOOK below)
--   profiles  [id] = profile; order = { ids }, active = id, nextId
--   specLists [talent group] = { profile ids }: Primary's (1) and Secondary's (2) profiles; the
--             first loads when the talents are switched to, Switch profile goes through the rest
--   ...       and the character's own bookkeeping (CHARACTER below)
-- The settings of versions up to 1.8 (GamepadUnlockedCharacterDB and the account's) are left in
-- the save file as they were, untouched: this version does not read them.
--
-- Button order everywhere in this addon (same as Blizzard's controller bars):
--        2            6
--     1     3      5     7        1-4 = D-pad left/up/right/down
--        4            8           5-8 = face left/top/right/bottom

-- How the bar looks. The same in every profile.
local LOOK = {
	locked = true,
	scale = 1,
	point = { 0, 270 },    -- centre of the bar, measured from the bottom-centre of the screen
	activeScale = 1.2,     -- the bar you are holding grows by this much
	inactiveAlpha = 0.8,   -- the other bars fade to this
	labelStyle = "auto",   -- auto | xbox | playstation | nintendo
	glyphAlpha = 0.5,      -- how visible the large symbol on an empty button is (0: off)
	badgeAlpha = 1,        -- how visible the small symbol in the corner of a button in use is (0: hidden)
	cooldownNumbers = true, -- count down the seconds left on a slot that is on cooldown
	procGlow = true,       -- glow a button whose spell has procced, or has come free for a moment
	showPager = true,      -- the page selector under the RT + LT bar
	pagerTop = false,      -- the page selector over the Main bar instead
	interactCue = true,    -- a button with Interact shows what it would do right now
	partyDark = true,      -- a button that targets a party member is dark while nobody is there
	formLit = true,        -- a stance or form button is lit while in it, dark while it cannot be used
	minimapIcon = true,    -- a button on the minimap that opens and closes the settings (Minimap.lua)
	minimapAngle = 215,    -- where on the minimap's edge it sits, in degrees
}

-- The character's own: not a setting of any profile.
local CHARACTER = {
	enabled = true,
	ranks = {},            -- what Ranks.lua last saw in each slot
	cvarBackup = {},       -- the player's own value of every console variable we changed
	cvarApplied = {},      -- the value we changed it to
	formNotes = {},
	introShown = false,
	mouseHintShown = false,
	console = {},          -- the settings window (Console.lua): { tab, section = { [tab] = section }, pos }
}

-- A profile's settings: how the controller works. Everything functional that is not a button.
local PROFILE = {
	toggleLayers = true,   -- press a modifier to lock its bar (off: hold it)
	keys = { "PADDLEFT", "PADDUP", "PADDRIGHT", "PADDDOWN", "PAD3", "PAD4", "PAD2", "PAD1" },
	keepRanks = true,      -- move a spell on the controller's slots up when a new rank of it is learned
	manageGamepad = true,  -- turn controller input (GamePadEnable) on while Gamepad Unlocked is active
	softInteract = true,   -- make the Interact command pick nearby loot, NPCs and objects by itself
	interactReach = true,  -- use the Gamepad UI's wider interact arc and range
	interactWand = true,   -- with a wand equipped, Interact shoots an enemy instead of hitting it (Bindings.lua)
	menuNav = true,        -- the D-pad, A and B work the quest, flight master and mail windows (Menus.lua)
	rollTooltip = true,    -- an item being rolled for shows its tooltip (Bindings.lua: ShowRollTooltip)
	frontTargeting = false, -- the enemy the game picks for you has to be in front of you
	mouseMode = true,      -- the mouse pointer job works; off, a button with it is an action slot
	gamePointer = true,    -- the game may bring its own mouse pointer out (a window opens, a spell is aimed)
	windowPointer = false, -- with mouse mode on: windows and the Esc key bring the pointer out (the game's rule); off, Esc opens the game menu
	mouseScroll = true,    -- while the pointer is out the two modifiers are the mouse wheel (Mouse.lua)
	clickLeft = "PADLSTICK",
	clickRight = "PADRSTICK",
	cursorSpeed = 1,       -- how fast the stick moves the mouse cursor, as a multiple of the player's own setting
	-- The wheels (Wheel.lua): [wheel] = { name, size (how many slots, 8 without), slots = [1-12] =
	-- "cmd:<NAME>", "spell:<id>", "item:<id>" or "macro:<name>" }. wheelCount: how many there are.
	-- wheelsMade: the first two were filled once.
	wheels = {},
	wheelCount = 2,
	wheelsMade = false,
	wheelStick = "right",
	wheelFire = "release",
}

local DEFAULTS = {}
for _, part in ipairs({ LOOK, CHARACTER, PROFILE }) do
	for key, value in pairs(part) do DEFAULTS[key] = value end
end
ns.DEFAULTS = DEFAULTS
ns.LOOK_KEYS, ns.PROFILE_KEYS = {}, {}
for key in pairs(LOOK) do ns.LOOK_KEYS[key] = true end
for key in pairs(PROFILE) do ns.PROFILE_KEYS[key] = true end

-- What the eight buttons of the Main bar on page 1 do in a character's first profile. Every
-- button keeps its own slot underneath, so any of them can be made an action slot.
local FIRST_JOBS = { nil, nil, nil, nil, "cmd:INTERACTTARGET", "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }

-- What an extra button does in a new profile: the triggers pick the bars.
local FIRST_EXTRA = { PADLTRIGGER = "cmd:GAMEPADUNLOCKED_MODIFIER1", PADRTRIGGER = "cmd:GAMEPADUNLOCKED_MODIFIER2" }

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
ns.CopyDefaults = CopyDefaults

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
ns.IsRole = IsRole

-- What a slot of a wheel can hold (Wheel.lua).
local function IsWheelRole(value)
	return type(value) == "string" and (value:match("^cmd:[%w_]+$") ~= nil or value:match("^spell:%d+$") ~= nil
		or value:match("^item:%d+$") ~= nil or value:match("^macro:.+$") ~= nil)
end

local function IsWhole(value, low, high)
	return type(value) == "number" and value % 1 == 0 and value >= low and value <= high
end

local function CleanRoles(roles)
	if type(roles) ~= "table" then return {} end
	for index, role in pairs(roles) do
		if not IsWhole(index, 1, 8) or not IsRole(role) then roles[index] = nil end
	end
	return roles
end

local function SanitizeSettings(s)
	local function Reset(key)
		local default = PROFILE[key]
		s[key] = type(default) == "table" and CopyTable(default) or default
	end
	for key, default in pairs(PROFILE) do
		if type(default) == "boolean" and type(s[key]) ~= "boolean" then Reset(key) end
	end
	if type(s.cursorSpeed) ~= "number" or s.cursorSpeed < 0.25 or s.cursorSpeed > 4 then Reset("cursorSpeed") end
	if type(s.keys) ~= "table" then Reset("keys") end
	for i = 1, 8 do
		if type(s.keys[i]) ~= "string" or s.keys[i] == "" then s.keys[i] = PROFILE.keys[i] end
	end
	for _, key in ipairs({ "clickLeft", "clickRight" }) do
		local value = s[key]
		if type(value) ~= "string" or value == "" or (value ~= "game" and value ~= value:upper()) then Reset(key) end
	end
	if s.clickLeft == s.clickRight then s.clickRight = "game" end
	if type(s.wheels) ~= "table" then s.wheels = {} end
	for wheel, record in pairs(s.wheels) do
		if not IsWhole(wheel, 1, 24) or type(record) ~= "table" then
			s.wheels[wheel] = nil
		else
			if type(record.name) ~= "string" or record.name == "" then record.name = nil end
			if not IsWhole(record.size, 1, 12) then record.size = nil end
			if type(record.slots) ~= "table" then record.slots = {} end
			for index, role in pairs(record.slots) do
				if not IsWhole(index, 1, 12) or not IsWheelRole(role) then record.slots[index] = nil end
			end
		end
	end
	-- As many wheels as there are, the ones with something in them at least (builds before the first release had six)
	if not IsWhole(s.wheelCount, 0, 24) then s.wheelCount = PROFILE.wheelCount end
	for wheel in pairs(s.wheels) do
		if wheel > s.wheelCount then s.wheelCount = wheel end
	end
	if not IsOneOf(s.wheelStick, "left", "right") then Reset("wheelStick") end
	if not IsOneOf(s.wheelFire, "release", "press") then Reset("wheelFire") end
end

-- A profile as it is kept:
--   name, settings (PROFILE), pageCount, page,
--   pages[page] = { name (given by the player, or none), off = { [bar] = true }, jobs = { [bar] = { [index] = role } },
--                   versions = { [bar] = { [form spell] = { block = n, jobs = { [index] = role } } } } }
--   extra[key] = { perPage, perStance, jobs = { all = role, page = { [page] = role },
--                  stance = { [spell] = role }, both = { [page] = { [spell] = role } } } }
--   slots = { [slot] = what it held }: written down while another profile is loaded (Profiles.lua)
local MAX_PAGES = 22 -- more than the controller's slots can ever hold: Layout.GetBudget says how many fit

local function SanitizeProfile(profile)
	if type(profile.name) ~= "string" or profile.name == "" then profile.name = "Profile" end
	if type(profile.settings) ~= "table" then profile.settings = {} end
	CopyDefaults(profile.settings, PROFILE)
	SanitizeSettings(profile.settings)
	-- A wheel a button of the profile brings up is one of its wheels
	local function Scan(t)
		for _, v in pairs(t) do
			if type(v) == "table" then
				Scan(v)
			elseif type(v) == "string" then
				local wheel = tonumber(v:match("^cmd:GAMEPADUNLOCKED_WHEEL(%d+)$"))
				if wheel and wheel <= 24 and wheel > profile.settings.wheelCount then profile.settings.wheelCount = wheel end
			end
		end
	end
	if type(profile.pages) == "table" then Scan(profile.pages) end
	if type(profile.extra) == "table" then Scan(profile.extra) end
	if not IsWhole(profile.pageCount, 1, MAX_PAGES) then profile.pageCount = 1 end
	if type(profile.pages) ~= "table" then profile.pages = {} end
	for page in pairs(profile.pages) do
		if not IsWhole(page, 1, MAX_PAGES) then profile.pages[page] = nil end
	end
	for page = 1, profile.pageCount do
		local record = profile.pages[page]
		if type(record) ~= "table" then
			record = {}
			profile.pages[page] = record
		end
		if type(record.name) ~= "string" or record.name == "" then record.name = nil end
		if type(record.off) ~= "table" then record.off = {} end
		if type(record.jobs) ~= "table" then record.jobs = {} end
		if type(record.versions) ~= "table" then record.versions = {} end
		for bar in pairs(record.off) do
			if not IsWhole(bar, 0, 3) or record.off[bar] ~= true then record.off[bar] = nil end
		end
		for bar, roles in pairs(record.jobs) do
			if not IsWhole(bar, 0, 3) then record.jobs[bar] = nil else record.jobs[bar] = CleanRoles(roles) end
		end
		for bar, forms in pairs(record.versions) do
			if not IsWhole(bar, 0, 3) or type(forms) ~= "table" then
				record.versions[bar] = nil
			else
				for spell, version in pairs(forms) do
					if type(spell) ~= "number" or type(version) ~= "table" or not IsWhole(version.block, 1, MAX_PAGES * 4) then
						forms[spell] = nil
					else
						version.jobs = CleanRoles(version.jobs)
					end
				end
			end
		end
	end
	if not IsWhole(profile.page, 1, profile.pageCount) then profile.page = 1 end
	if type(profile.extra) ~= "table" then profile.extra = {} end
	for key, record in pairs(profile.extra) do
		if type(key) ~= "string" or key == "" or key ~= key:upper() or type(record) ~= "table" then
			profile.extra[key] = nil
		else
			record.perPage = record.perPage == true or nil
			record.perStance = record.perStance == true or nil
			if type(record.jobs) ~= "table" then record.jobs = {} end
			local jobs = record.jobs
			if jobs.all ~= nil and not IsRole(jobs.all) then jobs.all = nil end
			for _, name in ipairs({ "page", "stance" }) do
				if type(jobs[name]) ~= "table" then jobs[name] = {} end
				for id, role in pairs(jobs[name]) do
					if not IsRole(role) then jobs[name][id] = nil end
				end
			end
			if type(jobs.both) ~= "table" then jobs.both = {} end
			for page, forms in pairs(jobs.both) do
				if type(forms) ~= "table" then jobs.both[page] = nil else
					for spell, role in pairs(forms) do
						if not IsRole(role) then forms[spell] = nil end
					end
				end
			end
		end
	end
	if profile.slots ~= nil and type(profile.slots) ~= "table" then profile.slots = nil end
end
ns.SanitizeProfile = SanitizeProfile

-- A new profile: the defaults, one page, every button an action slot (jobs: FIRST_JOBS for a
-- character's first profile), the triggers on the LT and RT bars.
function ns.NewProfile(name, first)
	local profile = { name = name, settings = CopyDefaults({}, PROFILE), pageCount = 1, page = 1, pages = {}, extra = {} }
	profile.pages[1] = { off = {}, jobs = { [0] = {} }, versions = {} }
	if first then
		for index = 1, 8 do profile.pages[1].jobs[0][index] = FIRST_JOBS[index] end
	end
	for key, role in pairs(FIRST_EXTRA) do
		profile.extra[key] = { jobs = { all = role, page = {}, stance = {}, both = {} } }
	end
	SanitizeProfile(profile)
	return profile
end

local function SanitizeSetup(setup)
	local function Reset(key)
		local default = DEFAULTS[key]
		local store = LOOK[key] ~= nil and setup.look or setup
		store[key] = type(default) == "table" and CopyTable(default) or default
	end
	if type(setup.look) ~= "table" then setup.look = {} end
	CopyDefaults(setup.look, LOOK)
	CopyDefaults(setup, CHARACTER)
	local look = setup.look
	if type(look.scale) ~= "number" or look.scale < 0.4 or look.scale > 2.5 then Reset("scale") end
	if type(look.activeScale) ~= "number" or look.activeScale < 1 or look.activeScale > 1.6 then Reset("activeScale") end
	if type(look.inactiveAlpha) ~= "number" or look.inactiveAlpha < 0.2 or look.inactiveAlpha > 1 then Reset("inactiveAlpha") end
	if not IsOneOf(look.labelStyle, "auto", "xbox", "playstation", "nintendo") then Reset("labelStyle") end
	if type(look.glyphAlpha) ~= "number" or look.glyphAlpha < 0 or look.glyphAlpha > 1 then Reset("glyphAlpha") end
	if type(look.badgeAlpha) ~= "number" or look.badgeAlpha < 0 or look.badgeAlpha > 1 then Reset("badgeAlpha") end
	if type(look.point[1]) ~= "number" or type(look.point[2]) ~= "number" then Reset("point") end
	for _, key in ipairs({ "locked", "cooldownNumbers", "procGlow", "showPager", "pagerTop", "interactCue", "partyDark", "formLit", "minimapIcon" }) do
		if type(look[key]) ~= "boolean" then Reset(key) end
	end
	if type(setup.enabled) ~= "boolean" then Reset("enabled") end
	for character, record in pairs(setup.ranks) do
		if type(record) ~= "table" then setup.ranks[character] = nil end
	end
	if type(setup.profiles) ~= "table" then setup.profiles = {} end
	for id, profile in pairs(setup.profiles) do
		if type(id) ~= "number" or type(profile) ~= "table" then
			setup.profiles[id] = nil
		else
			SanitizeProfile(profile)
		end
	end
	-- The order profiles are listed in: every one there is, once.
	local order, seen = {}, {}
	if type(setup.order) == "table" then
		for _, id in ipairs(setup.order) do
			if setup.profiles[id] and not seen[id] then
				order[#order + 1], seen[id] = id, true
			end
		end
	end
	local rest = {}
	for id in pairs(setup.profiles) do
		if not seen[id] then rest[#rest + 1] = id end
	end
	table.sort(rest)
	for _, id in ipairs(rest) do order[#order + 1] = id end
	setup.order = order
	if #order == 0 then
		setup.profiles[1] = ns.NewProfile("Main", true)
		setup.order = { 1 }
	end
	local highest = 0
	for id in pairs(setup.profiles) do highest = math.max(highest, id) end
	if not IsWhole(setup.nextId, highest + 1, math.huge) then setup.nextId = highest + 1 end
	if not setup.profiles[setup.active] then setup.active = setup.order[1] end
	if type(setup.specLists) ~= "table" then setup.specLists = {} end
	-- One profile per talent group, as this version first kept them: a list of one
	if type(setup.specLink) == "table" then
		for group, id in pairs(setup.specLink) do
			if setup.specLists[group] == nil then setup.specLists[group] = { id } end
		end
	end
	setup.specLink = nil
	for group, list in pairs(setup.specLists) do
		if not IsOneOf(group, 1, 2) or type(list) ~= "table" then
			setup.specLists[group] = nil
		else
			local seen, clean = {}, {}
			for _, id in ipairs(list) do
				if setup.profiles[id] and not seen[id] then
					seen[id] = true
					clean[#clean + 1] = id
				end
			end
			setup.specLists[group] = clean
		end
	end
end

-- The settings the rest of the addon reads, as one table: ns.db.scale is the look's,
-- ns.db.toggleLayers the loaded profile's, ns.db.enabled the character's. Reading and writing go
-- to the right place by the name.
local function StoreFor(key)
	local setup = ns.setup
	if LOOK[key] ~= nil then
		return setup.look
	elseif PROFILE[key] ~= nil then
		return ns.profile.settings
	end
	return setup
end

ns.db = nil
local view = setmetatable({}, {
	__index = function(_, key) return StoreFor(key)[key] end,
	__newindex = function(_, key, value) StoreFor(key)[key] = value end,
})

-- The loaded profile, and the one with that id.
function ns.GetProfile(id)
	if id == nil then return ns.profile end
	return ns.setup.profiles[id]
end

-- Makes profile `id` the one everything reads. Out of combat; Profiles.lua does the rest of a
-- switch (the slots).
function ns.SelectProfile(id)
	local profile = ns.setup.profiles[id]
	if not profile then return false end
	ns.setup.active = id
	ns.profile = profile
	return true
end

---------------------------------------------------------------------------
-- Every setting, for the settings window and for the config jobs
---------------------------------------------------------------------------
-- Every setting can be a button's job: a press goes to the next of its values. { key, label,
-- values = { { value, label }, ... }, combat }. combat = true: it takes effect at once, in a
-- fight too; otherwise the game itself keeps the change for the end of the fight (it changes
-- bindings, console variables or protected frames), and the job says so.
local ON_OFF = { { true, "On" }, { false, "Off" } }
ns.SETTINGS = {
	{ key = "toggleLayers", label = "Bars can be toggled", values = { { true, "On" }, { false, "Off" } }, combat = true },
	{ key = "locked", label = "Lock the bar's position", values = ON_OFF },
	{ key = "scale", label = "Bar size", values = { { 0.75, "75%" }, { 1, "100%" }, { 1.25, "125%" }, { 1.5, "150%" } } },
	{ key = "activeScale", label = "Held bar size", values = { { 1, "100%" }, { 1.2, "120%" }, { 1.4, "140%" } } },
	{ key = "inactiveAlpha", label = "Other bars", values = { { 0.5, "50%" }, { 0.8, "80%" }, { 1, "100%" } } },
	{ key = "labelStyle", label = "Button labels", values = { { "auto", "Automatic" }, { "xbox", "Xbox" }, { "playstation", "PlayStation" }, { "nintendo", "Nintendo" } } },
	{ key = "glyphAlpha", label = "Symbols on empty buttons", values = { { 0, "Off" }, { 0.25, "25%" }, { 0.5, "50%" }, { 1, "100%" } }, combat = true },
	{ key = "badgeAlpha", label = "Symbols on buttons in use", values = { { 0, "Off" }, { 0.25, "25%" }, { 0.5, "50%" }, { 1, "100%" } }, combat = true },
	{ key = "cooldownNumbers", label = "Cooldown numbers", values = ON_OFF, combat = true },
	{ key = "procGlow", label = "Glow when a spell procs", values = ON_OFF, combat = true },
	{ key = "showPager", label = "Page selector on the bar", values = ON_OFF },
	{ key = "pagerTop", label = "Page selector on top of the bar", values = ON_OFF },
	{ key = "interactCue", label = "Interact shows what it would do", values = ON_OFF, combat = true },
	{ key = "partyDark", label = "Party buttons go dark with nobody there", values = ON_OFF, combat = true },
	{ key = "formLit", label = "Form buttons light up", values = ON_OFF, combat = true },
	{ key = "minimapIcon", label = "Minimap button", values = ON_OFF },
	{ key = "keepRanks", label = "Keep spells at their newest rank", values = ON_OFF, combat = true },
	{ key = "manageGamepad", label = "Turn on controller input", values = ON_OFF },
	{ key = "softInteract", label = "Interact finds things by itself", values = ON_OFF },
	{ key = "interactReach", label = "Gamepad UI interact reach", values = ON_OFF },
	{ key = "interactWand", label = "Interact shoots your wand", values = ON_OFF },
	{ key = "frontTargeting", label = "Gamepad UI enemy targeting", values = ON_OFF },
	{ key = "menuNav", label = "Controller in quest, flight and mail windows", values = ON_OFF },
	{ key = "rollTooltip", label = "Tooltip of an item being rolled for", values = ON_OFF, combat = true },
	{ key = "mouseMode", label = "Mouse mode", values = ON_OFF },
	{ key = "gamePointer", label = "The game may bring the pointer out", values = ON_OFF },
	{ key = "windowPointer", label = "Windows and the Esc key bring the pointer out", values = ON_OFF },
	{ key = "mouseScroll", label = "The modifiers are the mouse wheel", values = ON_OFF },
	{ key = "cursorSpeed", label = "Pointer speed", values = { { 0.5, "50%" }, { 1, "100%" }, { 1.5, "150%" }, { 2, "200%" } } },
	{ key = "wheelStick", label = "Wheels: picked with", values = { { "right", "Right stick" }, { "left", "Left stick" } } },
	{ key = "wheelFire", label = "Wheels: slot is used", values = { { "release", "On release" }, { "press", "On next press" } } },
}
ns.SETTING_BY_KEY = {}
for _, setting in ipairs(ns.SETTINGS) do ns.SETTING_BY_KEY[setting.key] = setting end

-- The value after the current one, and its label.
function ns.NextSettingValue(key)
	local setting = ns.SETTING_BY_KEY[key]
	local current, at = ns.db[key], 0
	for i, value in ipairs(setting.values) do
		if value[1] == current then at = i end
	end
	local nextValue = setting.values[at % #setting.values + 1]
	return nextValue[1], nextValue[2]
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
local problemByKey = {}
local saidError = false

-- Keeps a problem under `key`, or counts it once more. Returns it, and true when it is new;
-- nothing when the list is full.
local function Record(key, text)
	local problem = problemByKey[key]
	if problem then
		problem.count = problem.count + 1
		return problem, false
	elseif #problems >= MAX_PROBLEMS then
		return nil
	end
	problem = { text = text, count = 1 }
	problems[#problems + 1] = problem
	problemByKey[key] = problem
	return problem, true
end

local function OnError(message)
	local text = tostring(message)
	local _, new = Record(text, text)
	if new then
		if not saidError then
			saidError = true
			ns.Print("|cffff4040Something went wrong inside Gamepad Unlocked|r, so part of the bar may not be updating. Type /gpu status to see the error.")
		end
		if ns.Trace then
			ns.Trace:Add("ERROR " .. text)
		end
	end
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

---------------------------------------------------------------------------
-- Calls the game refuses
---------------------------------------------------------------------------
-- The game refuses some calls from addons, in a fight above all. That is not an error in Lua:
-- the call simply does nothing and the game announces it with one of two events, which nobody
-- sees. They are kept with the errors, so that a button that quietly does nothing can be traced.
-- (From FreeControl 1.10.8, by Sky Truax.)
--
-- The event carries a name for the call, and on this client the name is as a rule "UNKNOWN()",
-- whatever the call was: other addons' reports show it for a console variable, a frame and a chat
-- message alike. So the name tells nothing. What does tell the calls apart is where the
-- call was made from and when. The game sends the event while the refused call is still
-- being made (the documentation marks it synchronous), so the lines of code that led to it can
-- be read off at that very moment, and the rest is known here: whether a fight was on, how long
-- after login it was, which of the game's events was being answered, and which step of its own
-- Gamepad Unlocked had named (ns.Doing).
local MAX_CHAIN = 10 -- lines of the way there that are kept

local doing, doingAt -- the step named by ns.Doing, and the frame it was named in
local handling       -- the game event being answered, set by the dispatcher below
local loginTime      -- when PLAYER_LOGIN came

-- Frames are counted, to know whether two things happened in the same one.
local frameCount = 0
CreateFrame("Frame"):SetScript("OnUpdate", function()
	frameCount = frameCount + 1
end)

-- Runs fn(...) under a name, for a report of a refusal to carry: "setting SoftTargetInteract to
-- 3". A step that ends in an error leaves its name behind, so a name only counts in the frame
-- it was given in: a refusal comes while the call is being made, never a frame later.
function ns.Doing(what, fn, ...)
	local before, beforeAt = doing, doingAt
	doing, doingAt = what, frameCount
	local function Done(...)
		doing, doingAt = before, beforeAt
		return ...
	end
	return Done(fn(...))
end

-- The way to a call, innermost first, from what the game says of its stack: "CVars.lua:247" for
-- a line of this addon, "Blizzard_SharedXMLBase/CvarUtil.lua:13" for a line of anyone else's,
-- and the name alone for one of the game's own functions where it has one ("SetCVar").
local function Chain(raw)
	if type(raw) ~= "string" then
		return nil
	end
	local parts = {}
	for line in raw:gmatch("[^\r\n]+") do
		local folder, file, number = line:match("([^/\\\"@%[%]%s]+)[/\\]([^/\\\"@%[%]]+%.lua)[\"%]]*:(%d+)")
		local part
		if file then
			part = (folder == ADDON and "" or folder .. "/") .. file .. ":" .. number
		else
			part = line:match("in function [`'\"]([%w_%.:]+)[`'\"]")
		end
		if part and part ~= parts[#parts] and #parts < MAX_CHAIN then
			parts[#parts + 1] = part
		end
	end
	return #parts > 0 and table.concat(parts, " < ") or nil
end

-- A call that is refused once is often refused again and again from the same place, so the way
-- there is worked out once for each account of the stack (and for a handful of them at most).
local MAX_ACCOUNTS = 40
local chains, accounts = {}, 0

local function Way(raw)
	if type(raw) ~= "string" then
		return nil
	end
	local known = chains[raw]
	if known ~= nil then
		return known or nil
	end
	local chain = Chain(raw)
	if accounts < MAX_ACCOUNTS then
		accounts = accounts + 1
		chains[raw] = chain or false
	end
	return chain
end

local function NoteRefusal(event, what, raw)
	local now = GetTime()
	local fight = InCombatLockdown() and true or false
	local step = doing ~= nil and doingAt == frameCount and doing or nil
	local where = Way(raw)
	local key = table.concat({ event, tostring(what), fight and "fight" or "calm", step or "", handling or "", where or "" }, "|")
	local problem, new = Record(key, ("The game refused to let Gamepad Unlocked call %s."):format(tostring(what)))
	if not new then
		return
	end
	problem.refusal = {
		forbidden = event == "ADDON_ACTION_FORBIDDEN",
		fight = fight,
		step = step,
		event = handling,
		where = where,
		after = loginTime and (now - loginTime) or nil,
	}
	-- Nothing is said in chat: it is mostly harmless, and /gpu status has it for whoever looks.
	if ns.Trace then
		ns.Trace:Add("REFUSED " .. table.concat(ns.DescribeProblem(problem), " "))
	end
end

-- What /gpu status and /gpu trace say of a problem: one line for an error, and for a refusal a
-- second and a third with when it was and where it was asked from.
function ns.DescribeProblem(problem)
	local lines = { problem.text }
	local refusal = problem.refusal
	if not refusal then
		return lines
	end
	local when
	if not refusal.after then
		when = "while the game was still loading"
	elseif refusal.after < 90 then
		when = ("%d seconds after login"):format(math.floor(refusal.after + 0.5))
	else
		when = ("%d minutes after login"):format(math.floor(refusal.after / 60 + 0.5))
	end
	local parts = { when, refusal.fight and "in a fight" or "out of a fight" }
	if refusal.step then
		parts[#parts + 1] = "while " .. refusal.step
	end
	if refusal.event then
		parts[#parts + 1] = "answering " .. refusal.event
	end
	lines[#lines + 1] = ("First time: %s.%s"):format(table.concat(parts, ", "),
		refusal.forbidden and " The game says this one is never allowed to an addon." or "")
	lines[#lines + 1] = refusal.where and ("Asked from: " .. refusal.where)
		or "The game gave no trace of where it was asked from."
	return lines
end

-- A frame of its own, and no ns.Try around the look at the stack: what the game says of the
-- stack starts with whoever called this function, and that has to be the game itself.
local refusals = CreateFrame("Frame")
refusals:RegisterEvent("ADDON_ACTION_BLOCKED")
refusals:RegisterEvent("ADDON_ACTION_FORBIDDEN")
refusals:SetScript("OnEvent", function(_, event, addon, what)
	if addon ~= ADDON then
		return
	end
	local raw = type(debugstack) == "function" and debugstack(2, 30, 0) or nil
	ns.Try(NoteRefusal, event, what, raw)
end)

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

-- The event being answered is noted for a report of a refusal (above). One event can arrive
-- inside another: the one outside is put back when the one inside is done.
eventFrame:SetScript("OnEvent", function(_, event, ...)
	local outside = handling
	handling = event
	for _, fn in ipairs(handlers[event]) do
		ns.Try(fn, event, ...)
	end
	handling = outside
end)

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

-- The bars live in the controller's own slots (Layout.lua): a client without enough of them
-- (one page's worth) has nothing for the bar to show, and Gamepad Unlocked stays idle.
function ns.IsActive()
	return ns.db.enabled and not ns.IsGamepadUI() and ns.Layout.HasGamepadSlots()
end

local saidNoSlots = false

local built = false

-- Applies every setting. Out of combat only; use ns.RequestRefresh from anywhere else.
function ns.Refresh()
	if ns.IsActive() then
		-- Each step has a name, for a report of something the game refused (ns.Doing). The console
		-- variables name theirs one by one.
		if not built then
			ns.Doing("building the bar", ns.Bars.Create, ns.Bars)
			ns.Doing("building the buttons", ns.Buttons.Create, ns.Buttons)
			ns.Doing("building the secure header", ns.Bindings.Create, ns.Bindings)
			built = true
		end
		ns.CVars:Apply()
		ns.Doing("pointing the buttons at their slots", ns.Buttons.Assign, ns.Buttons)
		ns.Doing("placing the bar", ns.Bars.Apply, ns.Bars)
		ns.Doing("binding the buttons", ns.Bindings.Apply, ns.Bindings)
		ns.Doing("setting up the wheels", ns.Wheel.Apply, ns.Wheel)
		ns.Mouse:Apply()
		ns.Ranks:CheckSoon() -- ranks learned while Gamepad Unlocked was off or idle
	else
		if ns.db.enabled and not ns.IsGamepadUI() and not ns.Layout.HasGamepadSlots() and not saidNoSlots then
			saidNoSlots = true
			ns.Print("This client has no controller slots for the bar to keep its buttons in, so Gamepad Unlocked stays idle. Please report it (/gpu status).")
		end
		if built then
			ns.Doing("putting the wheels away", ns.Wheel.Release, ns.Wheel)
			ns.Doing("unbinding the buttons", ns.Bindings.Clear, ns.Bindings)
			ns.Buttons:Release()
			ns.Doing("hiding the bar", ns.Bars.Hide, ns.Bars)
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

-- Called by the secure header (in combat too) each time it has pointed the buttons at their
-- slots, with the page they now show. The page is remembered for the next login.
-- A page held up is not: the page to stay on is still the one the player was on, and a reload
-- with the button still down comes back to that one.
local pageShown
function ns.OnPageShown(page)
	ns.Bars:OnPageChanged(page)
	local profile = ns.profile
	local held = ns.Bindings.header:GetAttribute("fc-held-page")
	local turned = not held and profile.page ~= page and page <= profile.pageCount
	if turned then
		profile.page = page
	end
	if turned or pageShown ~= page then
		pageShown = page
		-- A button's job belongs to the page: the pictures of the jobs follow it. (Which button
		-- is a job and which a slot was changed by the secure header already.)
		ns.Buttons:UpdateRoleWidgets()
		ns.Options:Sync()
	end
end

-- Switches mouse mode on or off. Off, a button whose job is the mouse pointer is an action slot.
function ns.SetMouseMode(on)
	ns.db.mouseMode = on
	if not on and ns.db.gamePointer and ns.Mouse:IsAvailable() then
		-- This setting does not reach the pointer the game brings out by itself.
		ns.Print("Mouse mode is off. The game still brings its own pointer out when a window opens: to stop that too, turn off \"The game may bring the pointer out\" (Mouse, in the settings), or type /gpu gamepointer off.")
	end
	return ns.RequestRefresh()
end

---------------------------------------------------------------------------
-- Coming from FreeControl
---------------------------------------------------------------------------
-- Gamepad Unlocked began as a fork of FreeControl. FreeControl is turned off for this character
-- from the next reload, as the two would fight over the controller, and key bindings to
-- FreeControl's commands are moved to ours once (ns.MoveFreeControlBindings). Its settings are
-- copied into the saved variables of Gamepad Unlocked 1.8, which this version leaves alone.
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

---------------------------------------------------------------------------
-- The account's: which buttons the player's controller has
---------------------------------------------------------------------------
-- The drawn controller in the settings window shows the buttons the player says the controller
-- has. The list is the account's, not a profile's: it is the controller in the player's hands,
-- whichever profile or character is loaded. A button that is not shown is not bound at all.
--   shown[key] = true | false; absent means the button's default (Layout.EXTRA_KEYS)
--   added = { key, ... }: keys the player added by pressing them (keyboard keys, unnamed buttons)
-- And what the client calls a Warlock's demons (Layout.NoteDemon): demons[family number] = name
local function SanitizeAccount(account)
	if type(account.shown) ~= "table" then account.shown = {} end
	for key, shown in pairs(account.shown) do
		if type(key) ~= "string" or type(shown) ~= "boolean" then account.shown[key] = nil end
	end
	local added, seen = {}, {}
	if type(account.added) == "table" then
		for _, key in ipairs(account.added) do
			if type(key) == "string" and key ~= "" and key == key:upper() and not seen[key] then
				added[#added + 1], seen[key] = key, true
			end
		end
	end
	account.added = added
	if type(account.demons) ~= "table" then account.demons = {} end
	for family, name in pairs(account.demons) do
		if type(family) ~= "number" or type(name) ~= "string" or name == "" then account.demons[family] = nil end
	end
end

ns.On("ADDON_LOADED", function(_, name)
	if name ~= ADDON then
		return
	end
	TakeOverFreeControl()
	if type(GamepadUnlockedAccountDB) ~= "table" then GamepadUnlockedAccountDB = {} end
	ns.account = GamepadUnlockedAccountDB
	SanitizeAccount(ns.account)
	if type(GamepadUnlockedSetupDB) ~= "table" then GamepadUnlockedSetupDB = {} end
	ns.setup = GamepadUnlockedSetupDB
	SanitizeSetup(ns.setup)
	ns.profile = ns.setup.profiles[ns.setup.active]
	ns.db = view
end)

ns.On("PLAYER_LOGIN", function()
	loginTime = GetTime()
	if ns.Profiles then ns.Profiles:OnLogin() end
	ns.Options:Create()
	ns.RunOutOfCombat("refresh", ns.Refresh)
	if not ns.setup.freeControlBindingsMoved then
		ns.RunOutOfCombat("freecontrol-bindings", function()
			ns.setup.freeControlBindingsMoved = true
			local moved = ns.MoveFreeControlBindings()
			if moved > 0 then
				ns.Print(("Moved %d key binding%s from FreeControl."):format(moved, moved == 1 and "" or "s"))
			end
		end)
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
		ns.Print("Press LT or RT to switch to the LT or RT bar, or both for the RT + LT bar. Type /gpu to set every button up.")
	end
end)

-- Console variables are saved by the client on the way out, so the player's own values go back first.
ns.On("PLAYER_LOGOUT", function()
	ns.CVars:RestoreAll()
end)
