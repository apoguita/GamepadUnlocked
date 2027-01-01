local _, ns = ...

-- Everything that is a fixed fact about the bar and the controller: which bars a page has, where
-- the buttons sit, which action slot each one shows, what the controller's buttons are called,
-- and the jobs a button can have. And the questions about the loaded profile the rest of the
-- addon asks: what a button does, on which page, in which stance (redesign-plan.md).
local Layout = {}
ns.Layout = Layout

---------------------------------------------------------------------------
-- Bars
---------------------------------------------------------------------------
-- A page has four bars of eight buttons, named and numbered as the game's controller bars are
-- (Enum.GamepadStanceBarOverride: Page1TopBar, Page1LeftBar, ...), and named in the interface by
-- what reaches them: Main with no modifier held (the game's Top bar), LT with the left one (Left),
-- RT with the right one (Right), RT + LT with both (Bottom).
Layout.SET_NONE, Layout.SET_LT, Layout.SET_RT, Layout.SET_BOTH = 0, 1, 2, 3
Layout.SETS = { 0, 1, 2, 3 }
Layout.BAR_NAMES = { [0] = "Main", [1] = "LT", [2] = "RT", [3] = "RT + LT" }

---------------------------------------------------------------------------
-- Geometry, in bar units (the whole bar is scaled by the "scale" setting)
---------------------------------------------------------------------------
Layout.BUTTON_SIZE = 36
Layout.ROOT_SIZE = { 760, 236 }
Layout.SET_SIZE = { 232, 74 }

-- Centre of each bar, relative to the centre of the whole.
Layout.SET_OFFSET = {
	[0] = { 0, 54 },
	[1] = { -236, 0 },
	[2] = { 236, 0 },
	[3] = { 0, -54 },
}

-- Centre of each button, relative to the centre of its bar.
Layout.BUTTON_OFFSET = {
	{ -98, 0 }, { -60, 19 }, { -22, 0 }, { -60, -19 },
	{ 22, 0 }, { 60, 19 }, { 98, 0 }, { 60, -19 },
}

-- The modifier label sits in the gap between the two lower buttons of a bar.
Layout.LABEL_OFFSET = { 0, -30 }
Layout.LABEL_SIZE = { 34, 17 }

-- The pager hangs under the RT + LT bar: a small plate with the page number on it and an arrow
-- at each end, like the page indicator of the game's own action bar.
Layout.PAGER_SIZE = { 64, 16 } -- the plate
Layout.PAGER_ARROW = 12        -- an arrowhead, drawn on its end of the plate
Layout.PAGER_STEP = 23         -- from the middle of the plate to the middle of an arrow
Layout.PAGER_HIT = 24          -- how wide an arrow's click target is: its end of the plate
Layout.PAGER_GAP = 2           -- between the pager and what is above it

-- Where the middle of the pager is, from the middle of the bar: just under the RT + LT bar at the
-- size that bar has while it is held. Its labels reach lower than its buttons.
function Layout.GetPagerOffset()
	-- On top: over the Main bar's highest buttons, as much higher as a held bar grows
	if ns.db.pagerTop then
		local highest = Layout.BUTTON_OFFSET[2][2] + Layout.BUTTON_SIZE / 2
		return 0, Layout.SET_OFFSET[0][2] + highest * ns.db.activeScale + Layout.PAGER_GAP + Layout.PAGER_SIZE[2] / 2
	end
	local lowest = Layout.LABEL_OFFSET[2] - Layout.LABEL_SIZE[2] / 2
	return 0, Layout.SET_OFFSET[Layout.SET_BOTH][2] + lowest * ns.db.activeScale - Layout.PAGER_GAP - Layout.PAGER_SIZE[2] / 2
end

function Layout.IsRound(index)
	return index > 4
end

---------------------------------------------------------------------------
-- Controller button names
---------------------------------------------------------------------------
-- WoW names face buttons by position (PAD1 bottom, PAD2 right, PAD3 left, PAD4 top), so only the
-- printed label differs between controllers.
local STYLES = {
	xbox = {
		face = { "X", "Y", "B", "A" },         -- left, top, right, bottom
		triggers = { "LT", "RT" },
		bumpers = { "LB", "RB" },
		middle = { "Back", "Start" },          -- the two small buttons in the middle, left and right
	},
	playstation = {
		face = { "Square", "Triangle", "Circle", "Cross" },
		triggers = { "L2", "R2" },
		bumpers = { "L1", "R1" },
		middle = { "Share", "Options" },
	},
	nintendo = {
		face = { "Y", "X", "A", "B" },
		triggers = { "ZL", "ZR" },
		bumpers = { "L", "R" },
		middle = { "Minus", "Plus" },
	},
}
local DPAD = { "DpadLeft", "DpadUp", "DpadRight", "DpadDown" }
local DPAD_NAME = { "D-pad Left", "D-pad Up", "D-pad Right", "D-pad Down" }

-- The client reports how the connected controller labels its buttons, the same value Blizzard's
-- own controller icons follow.
local function DetectStyle()
	if C_GamePad and C_GamePad.GetActiveDeviceID and C_GamePad.GetDeviceMappedState then
		local state = C_GamePad.GetDeviceMappedState(C_GamePad.GetActiveDeviceID())
		local labelStyle = state and state.labelStyle
		if labelStyle == "Shapes" then
			return "playstation"
		elseif labelStyle == "Reverse" then
			return "nintendo"
		end
	end
	return "xbox"
end

function Layout.GetStyleKey()
	local key = ns.db.labelStyle
	if key == "auto" then
		key = DetectStyle()
	end
	return key
end

-- Art file (without path or extension) of the glyph printed on a button.
function Layout.GetGlyph(index)
	if index <= 4 then
		return "Glyph-" .. DPAD[index]
	end
	return "Glyph-" .. STYLES[Layout.GetStyleKey()].face[index - 4]
end

-- Art file of a modifier badge; side is 1 (left trigger) or 2 (right trigger).
function Layout.GetTriggerBadge(side)
	return "Badge-" .. STYLES[Layout.GetStyleKey()].triggers[side]
end

-- A bar's name: "Main bar", "LT bar".
function Layout.GetSetName(set)
	return Layout.BAR_NAMES[set] .. " bar"
end

-- The name of a button of the grid alone ("X", "D-pad Up"), and with its bar ("LT bar X").
function Layout.GetIndexName(index)
	return index <= 4 and DPAD_NAME[index] or STYLES[Layout.GetStyleKey()].face[index - 4]
end

function Layout.GetButtonName(set, index)
	return Layout.GetSetName(set) .. " " .. Layout.GetIndexName(index)
end

-- Name of any controller button as text, by the name the game gives the button ("PADLSTICK").
-- A key this does not know, such as a keyboard key, is shown as it is.
local FACE_POSITION = { PAD3 = 1, PAD4 = 2, PAD2 = 3, PAD1 = 4 } -- place in a style's face list
local KEY_NAME = {
	PADLSTICK = "Left stick click", PADRSTICK = "Right stick click",
	PADDLEFT = DPAD_NAME[1], PADDUP = DPAD_NAME[2], PADDRIGHT = DPAD_NAME[3], PADDDOWN = DPAD_NAME[4],
	PADPADDLE1 = "Paddle 1", PADPADDLE2 = "Paddle 2", PADPADDLE3 = "Paddle 3", PADPADDLE4 = "Paddle 4",
	PADSOCIAL = "Share", PADSYSTEM = "Guide",
}

function Layout.GetKeyName(key)
	local style = STYLES[Layout.GetStyleKey()]
	if FACE_POSITION[key] then
		return style.face[FACE_POSITION[key]]
	elseif key == "PADLTRIGGER" then
		return style.triggers[1]
	elseif key == "PADRTRIGGER" then
		return style.triggers[2]
	elseif key == "PADLSHOULDER" then
		return style.bumpers[1]
	elseif key == "PADRSHOULDER" then
		return style.bumpers[2]
	elseif key == "PADBACK" then
		return style.middle[1]
	elseif key == "PADFORWARD" then
		return style.middle[2]
	end
	return KEY_NAME[key] or key
end

---------------------------------------------------------------------------
-- The buttons outside the page grid
---------------------------------------------------------------------------
-- Every button that is not one of the eight of a bar: the triggers, the bumpers, the stick
-- clicks, the middle buttons, the paddles, and any key the player adds by pressing it (a keyboard
-- key, or what a controller's own software sends for a button the game has no name for). Each
-- can have any job, the same on every page and in every stance or its own per page and per
-- stance (Layout.GetExtraRole). { key, shown out of the box }: what the drawn controller shows
-- until the player says what this controller has (ns.account.shown).
Layout.EXTRA_KEYS = {
	{ "PADLTRIGGER", true }, { "PADRTRIGGER", true }, { "PADLSHOULDER", true }, { "PADRSHOULDER", true },
	{ "PADLSTICK", true }, { "PADRSTICK", true }, { "PADBACK", true }, { "PADFORWARD", true },
	{ "PADSOCIAL", false }, { "PADSYSTEM", false },
	{ "PADPADDLE1", false }, { "PADPADDLE2", false }, { "PADPADDLE3", false }, { "PADPADDLE4", false },
}
local EXTRA_DEFAULT = {}
for _, entry in ipairs(Layout.EXTRA_KEYS) do EXTRA_DEFAULT[entry[1]] = entry[2] end

-- Whether the player's controller has this button (the drawn controller shows it). A button
-- that is not shown is not bound at all.
function Layout.IsKeyShown(key)
	local shown = ns.account and ns.account.shown[key]
	if shown ~= nil then
		return shown
	end
	if EXTRA_DEFAULT[key] ~= nil then
		return EXTRA_DEFAULT[key]
	end
	return true -- one the player added
end

-- Every button outside the grid the controller has, in the order the window lists them: the
-- known ones, then the added ones. A key that is also one of the eight of the grid is left out.
function Layout.GetExtraKeys(all)
	local keys, slotKey = {}, {}
	for _, key in ipairs(ns.db.keys) do slotKey[key] = true end
	local function Add(key)
		if not slotKey[key] and (all or Layout.IsKeyShown(key)) then keys[#keys + 1] = key end
	end
	for _, entry in ipairs(Layout.EXTRA_KEYS) do Add(entry[1]) end
	for _, key in ipairs(ns.account and ns.account.added or {}) do
		if EXTRA_DEFAULT[key] == nil then Add(key) end
	end
	return keys
end

---------------------------------------------------------------------------
-- Jobs
---------------------------------------------------------------------------
-- Game commands offered for a button: { binding name, label, art file }. Each has a picture of its
-- own, if only in its colour, so a row of them can be told apart. The names are the ones the Key
-- Bindings screen uses (Blizzard_FrameXML/Bindings_Camelot.xml).
--
-- The four in Layout.PARTY_JOBS are not game commands. They step through the party: next and
-- previous from the member picked last, and the first and the last there is, each skipping the
-- places nobody is in. Bindings.lua makes a secure button for each, so they work in a fight:
-- { the name a role is saved under, label, art file, the button's name after "GamepadUnlockedParty" }.
Layout.PARTY_JOBS = {
	{ "GAMEPADUNLOCKED_PARTYNEXT", "Target next party member", "Role-PartyNext", "Next" },
	{ "GAMEPADUNLOCKED_PARTYPREV", "Target previous party member", "Role-PartyPrev", "Prev" },
	{ "GAMEPADUNLOCKED_PARTYFIRST", "Target first party member", "Role-PartyFirst", "First" },
	{ "GAMEPADUNLOCKED_PARTYLAST", "Target last party member", "Role-PartyLast", "Last" },
}

-- Gamepad Unlocked's own for the chat (the Chat folder): the keyboard that types with the sticks,
-- and the window of ready-made phrases; and the settings window. Bindings.lua binds each as a
-- click on a button of its own. The chat keyboard and the phrases open in a fight too (their
-- controls go through the secure header); the settings window opens in one but changes little
-- until it ends, the game keeping most of what it changes for then.
Layout.CHAT_JOBS = {
	{ "GAMEPADUNLOCKED_CHATKEYBOARD", "Chat keyboard", "Role-Chat" },
	{ "GAMEPADUNLOCKED_PHRASES", "Quick phrases", "Role-Phrases" },
	{ "GAMEPADUNLOCKED_SETTINGS", "Gamepad Unlocked settings", "Role-Menu" },
}

-- Five more of Gamepad Unlocked's own, for grouping up with whoever is targeted. Like the party jobs
-- each is a secure button Bindings.lua makes, so they work in a fight:
-- { the name a role is saved under, label, art file, the button's name after "GamepadUnlockedGroup" }.
Layout.GROUP_JOBS = {
	{ "GAMEPADUNLOCKED_INVITE", "Invite target", "Role-Invite", "Invite" },
	{ "GAMEPADUNLOCKED_REQUESTINVITE", "Ask to join target's group", "Role-Request", "Request" },
	{ "GAMEPADUNLOCKED_INVITEORREQUEST", "Invite target, or ask to join", "Role-InviteOrRequest", "InviteOrRequest" },
	{ "GAMEPADUNLOCKED_LEAVEPARTY", "Leave party", "Role-Leave", "Leave" },
	{ "GAMEPADUNLOCKED_TARGETMENU", "Target's menu (inspect, mark, ...)", "Role-Menu", "Menu" },
	-- Says yes to the game's question about a group: an invitation that came, or someone asking to
	-- join yours. An ordinary button: it presses the question's own Accept.
	{ "GAMEPADUNLOCKED_ACCEPTGROUP", "Accept group invite or request", "Role-Accept", "Accept" },
}

-- Need, Greed and Pass, for an item the group is rolling for:
-- { the name a role is saved under, label, art file, the button's name after "GamepadUnlockedLoot",
--   the kind of roll as the game numbers it }.
Layout.LOOT_JOBS = {
	{ "GAMEPADUNLOCKED_ROLLNEED", "Loot roll: Need", "Role-Need", "Need", 1 },
	{ "GAMEPADUNLOCKED_ROLLGREED", "Loot roll: Greed", "Role-Greed", "Greed", 2 },
	{ "GAMEPADUNLOCKED_ROLLPASS", "Loot roll: Pass", "Role-Pass", "Pass", 0 },
}

-- The wheels (Wheel.lua): each is a job of its own, so each can be on a button of its own. A
-- button with one brings up that wheel's ring of slots, the stick picks one, and the slot is
-- used when the button is let go (or pressed again: Wheel.FIRE_MODES). A profile has as many as
-- the player made (Wheel:GetCount), up to MAX_WHEELS: each needs a secure button, made at load.
Layout.MAX_WHEELS = 24
Layout.WHEEL_JOBS = {}
for wheel = 1, Layout.MAX_WHEELS do
	Layout.WHEEL_JOBS[wheel] = { "GAMEPADUNLOCKED_WHEEL" .. wheel, "Wheel " .. wheel, "Role-Wheel" }
end

-- The wheel a command brings up, or nil for any other command.
function Layout.GetCommandWheel(command)
	local wheel = tonumber(type(command) == "string" and command:match("^GAMEPADUNLOCKED_WHEEL(%d+)$") or nil)
	return wheel and wheel >= 1 and wheel <= Layout.MAX_WHEELS and wheel or nil
end

Layout.MORE_JOBS = {
	{ "ASSISTTARGET", "Target your target's target", "Role-Assist" },
	{ "TARGETPARTYMEMBER1", "Target party member 1", "Role-Party1" },
	{ "TARGETPARTYMEMBER2", "Target party member 2", "Role-Party2" },
	{ "TARGETPARTYMEMBER3", "Target party member 3", "Role-Party3" },
	{ "TARGETPARTYMEMBER4", "Target party member 4", "Role-Party4" },
	Layout.PARTY_JOBS[1], Layout.PARTY_JOBS[2], Layout.PARTY_JOBS[3], Layout.PARTY_JOBS[4],
	-- The game's own Ping key (Blizzard_PingUI/Bindings.xml): a press pings what is under the
	-- pointer or in the middle of the screen, and holding it brings up the wheel of pings.
	{ "TOGGLEPINGLISTENER", "Ping (hold for the wheel)", "Role-Ping" },
	{ "TOGGLECHARACTER0", "Character", "Role-Character" },
	{ "TOGGLESPELLBOOK", "Spellbook", "Role-Spellbook" },
	{ "TOGGLETALENTS", "Talents", "Role-Talents" },
	{ "TOGGLEQUESTLOG", "Quest log", "Role-Quests" },
	{ "TOGGLESOCIAL", "Friends and guild", "Role-Social" },
	{ "DISMOUNT", "Dismount", "Role-Dismount" },
	{ "SITORSTAND", "Sit or stand", "Role-Sit" },
	Layout.CHAT_JOBS[1], Layout.CHAT_JOBS[2], Layout.CHAT_JOBS[3],
	Layout.GROUP_JOBS[1], Layout.GROUP_JOBS[2], Layout.GROUP_JOBS[3], Layout.GROUP_JOBS[4], Layout.GROUP_JOBS[5],
	Layout.GROUP_JOBS[6],
	Layout.LOOT_JOBS[1], Layout.LOOT_JOBS[2], Layout.LOOT_JOBS[3],
}
for _, job in ipairs(Layout.WHEEL_JOBS) do
	Layout.MORE_JOBS[#Layout.MORE_JOBS + 1] = job
end

-- { binding name as used by the Key Bindings screen, label, art file }
Layout.COMMANDS = {
	{ "INTERACTTARGET", "Interact (loot, talk, use)", "Role-Interact" },
	{ "JUMP", "Jump", "Role-Jump" },
	{ "TOGGLEGAMEMENU", "Cancel / game menu", "Role-Cancel" },
	{ "TARGETNEARESTENEMY", "Target nearest enemy", "Role-TargetEnemy" },
	{ "TARGETPREVIOUSENEMY", "Target previous enemy", "Role-TargetEnemy" },
	{ "TARGETNEARESTFRIEND", "Target nearest friend", "Role-TargetFriend" },
	{ "TARGETSELF", "Target yourself", "Role-TargetFriend" },
	{ "STARTATTACK", "Start attacking", "Role-Attack" },
	{ "TOGGLEAUTORUN", "Auto-run", "Role-Run" },
	{ "GAMEPADUNLOCKED_TOGGLECURSOR", "Mouse pointer on / off", "Role-Cursor" }, -- see Mouse.lua
	{ "TOGGLEWORLDMAP", "World map", "Role-Map" },
	{ "OPENALLBAGS", "Bags", "Role-Bags" },
}

-- Not game commands: the names a button's job is saved under for the mouse pointer, the two bar
-- modifiers, turning the page, and going back to the Main bar. Bindings.lua binds each itself.
Layout.CURSOR_COMMAND = "GAMEPADUNLOCKED_TOGGLECURSOR"
Layout.CURSOR_ROLE = "cmd:" .. Layout.CURSOR_COMMAND
Layout.PAGE_ROLES = { { "GAMEPADUNLOCKED_NEXTPAGE", "Next page", 1 }, { "GAMEPADUNLOCKED_PREVPAGE", "Previous page", -1 } }
-- A page shown for as long as the button is held; let go, the bar is back on the page it
-- was on. (From FreeControl 1.10.0 and 1.10.9, by Sky Truax.) The third field is the page.
Layout.HOLD_ROLES = { { "GAMEPADUNLOCKED_HOLDPAGE2", "Hold for page 2", 2 }, { "GAMEPADUNLOCKED_HOLDPAGE3", "Hold for page 3", 3 } }
Layout.RELEASE_ROLE_COMMAND = "GAMEPADUNLOCKED_RELEASELAYER"
-- The two bar modifiers: held (or pressed, with Bars can be toggled on) for the LT and the RT bar,
-- both for the RT + LT bar. Any button can be one; LT and RT are, out of the box.
Layout.MODIFIER_JOBS = {
	{ "GAMEPADUNLOCKED_MODIFIER1", "LT bar modifier", "Role-Generic" },
	{ "GAMEPADUNLOCKED_MODIFIER2", "RT bar modifier", "Role-Generic" },
}
-- Profiles: the next one, in the order they are listed. Loading a profile fills the controller's
-- slots, which the game allows outside a fight only: in one, it waits for the fight to end.
-- The next profile on the active talents' list (Profiles:SwitchNext)
Layout.SWITCH_PROFILE_COMMAND = "GAMEPADUNLOCKED_SWITCHPROFILE"

-- Every setting is a job as well (ns.SETTINGS): a press goes to the setting's next value.
local SETTING_PREFIX = "GAMEPADUNLOCKED_SET_"
function Layout.GetSettingCommand(key)
	return SETTING_PREFIX .. key:upper()
end
local SETTING_BY_COMMAND = {}
for _, setting in ipairs(ns.SETTINGS) do SETTING_BY_COMMAND[Layout.GetSettingCommand(setting.key)] = setting end

-- The setting a command switches, or nil for any other command.
function Layout.GetCommandSetting(command)
	return SETTING_BY_COMMAND[command]
end

-- The page a command shows while its button is held, or nil for any other command.
function Layout.GetHeldPage(command)
	for _, hold in ipairs(Layout.HOLD_ROLES) do
		if hold[1] == command then return hold[3] end
	end
	return nil
end

function Layout.IsCursorRole(role)
	return role == Layout.CURSOR_ROLE
end

-- The modifier (1 or 2) a job is, or nil.
function Layout.GetRoleModifier(role)
	if role == "cmd:GAMEPADUNLOCKED_MODIFIER1" then return 1 end
	if role == "cmd:GAMEPADUNLOCKED_MODIFIER2" then return 2 end
	return nil
end

local COMMAND_BY_NAME = {}
for _, command in ipairs(Layout.COMMANDS) do
	COMMAND_BY_NAME[command[1]] = command
end
for _, command in ipairs(Layout.PAGE_ROLES) do
	COMMAND_BY_NAME[command[1]] = { command[1], command[2], command[3] > 0 and "Role-PageNext" or "Role-PagePrev" }
end
for _, hold in ipairs(Layout.HOLD_ROLES) do
	COMMAND_BY_NAME[hold[1]] = { hold[1], hold[2], "Role-PageHold" .. hold[3] }
end
for _, command in ipairs(Layout.MORE_JOBS) do
	COMMAND_BY_NAME[command[1]] = command
end
for _, command in ipairs(Layout.MODIFIER_JOBS) do
	COMMAND_BY_NAME[command[1]] = command
end
COMMAND_BY_NAME[Layout.SWITCH_PROFILE_COMMAND] = { Layout.SWITCH_PROFILE_COMMAND, "Switch profile (the next on this talents' list)", "Role-Generic" }
COMMAND_BY_NAME[Layout.RELEASE_ROLE_COMMAND] = { Layout.RELEASE_ROLE_COMMAND, "Back to the Main bar", "Role-Release" }

-- Splits a saved role into its kind ("action", "pass", "none" or "cmd") and, for commands, the
-- binding name.
function Layout.ParseRole(role)
	local command = role:match("^cmd:(.+)$")
	if command then
		return "cmd", command
	end
	return role, nil
end

---------------------------------------------------------------------------
-- A button of its own for a stance or form
---------------------------------------------------------------------------
-- The game has ten commands that change to the first, the second, ... stance or form the
-- character has: the ones its own stance bar is bound through ("Special Action Button 1" to 10
-- in the Key Bindings screen; each runs StanceBar:Select). Any button can be given one.
local FORM_COMMAND = "SHAPESHIFTBUTTON"
Layout.NUM_FORM_COMMANDS = 10

function Layout.GetFormCommand(index)
	return FORM_COMMAND .. index
end

-- The number of the stance or form a command changes to; nil for any other command.
function Layout.GetCommandForm(command)
	return tonumber(command:match("^" .. FORM_COMMAND .. "(%d+)$"))
end

-- How many stances or forms the character has.
function Layout.GetNumForms()
	return GetNumShapeshiftForms and GetShapeshiftFormInfo and GetNumShapeshiftForms() or 0
end

-- What the game says about stance or form number `index`: its name, its icon, whether the
-- character is in it and whether it can be changed to right now. Nothing for one the character
-- does not have. What the game seals in a fight comes back as nil: not known just now.
function Layout.GetFormInfo(index)
	if index > Layout.GetNumForms() then
		return nil
	end
	local texture, active, castable, spell = GetShapeshiftFormInfo(index)
	local function Known(value)
		if ns.IsSealed(value) then
			return nil
		end
		return value
	end
	spell = Known(spell)
	return spell and C_Spell.GetSpellName(spell) or ("Stance or form " .. index), Known(texture), Known(active), Known(castable)
end

-- Label and art file for a command; commands typed by hand get a generic icon and their binding name.
function Layout.GetCommandInfo(command)
	local wheel = Layout.GetCommandWheel(command)
	if wheel and ns.Wheel then
		return ns.Wheel:GetLabel(wheel), "Role-Wheel"
	end
	local known = COMMAND_BY_NAME[command]
	if known then
		return known[2], known[3]
	end
	local setting = Layout.GetCommandSetting(command)
	if setting then
		return "Setting: " .. setting.label .. (setting.combat and "" or " (after a fight)"), "Role-Generic"
	end
	local form = Layout.GetCommandForm(command)
	if form then
		local name = Layout.GetFormInfo(form)
		return name and ("Stance or form: " .. name) or ("Stance or form %d (this character has none)"):format(form), "Role-Generic"
	end
	return GetBindingName(command), "Role-Generic"
end

-- What a role is, in a few words: "Action slot", "Jump", "Game key binding", "Nothing".
function Layout.DescribeRole(role)
	if role == nil or role == "action" then
		return "Action slot"
	elseif role == "pass" then
		return "Game key binding"
	elseif role == "none" then
		return "Nothing"
	end
	local _, command = Layout.ParseRole(role)
	return (Layout.GetCommandInfo(command))
end

---------------------------------------------------------------------------
-- Abilities that come free for a moment
---------------------------------------------------------------------------
-- Most procs are marked by the game itself, and a button glows for those whatever the spell is
-- (Buttons.lua). A few abilities are different: they cannot be used at all until something has
-- happened (the target dodged, the player parried, an enemy died), and all the game does then is
-- light the button up, which is easy to miss in a fight. These are glowed for as long as they stay
-- usable after coming free. Matched by name, in English.
Layout.REACTIVE = {
	["Overpower"] = true,
	["Victory Rush"] = true,
	["Riposte"] = true,
	["Counterattack"] = true,
	["Mongoose Bite"] = true,
	["Ambush"] = "unstealthed",
}
Layout.REACTIVE_TIME = 20 -- seconds a glow may last; the game takes the ability back sooner than that

---------------------------------------------------------------------------
-- Action slots
---------------------------------------------------------------------------
-- Everything is kept in the controller's own slots, which Blizzard's bars and bar addons do not
-- show (181 to 360 on Forever: 180 slots, 22 blocks of eight). The regular action bars are left
-- to the player.
--
-- A profile spends them like this:
--   pages     from the first slot up, 32 each in a row: Top, Left, Right, Bottom, eight each
--   versions  from the last block down, eight each: a bar of a page as it is in one stance
-- They may not meet: pages x 4 + versions <= the blocks there are. With all 22, that is five
-- pages and two versions, or four pages and six.
local PAGE_SLOTS = 32
local MAX_BLOCKS = 22

-- What the client says about its controller slots; filled in by Layout.Prepare.
local gamepad = { first = nil, blocks = 0 }

-- Asks the client where its controller slots are and how many it accepts. Action functions
-- raise an error for a slot that does not exist, so nothing is handed a slot before this has run.
function Layout.Prepare()
	gamepad.first, gamepad.blocks = nil, 0
	if not (C_GamepadUI and C_GamepadUI.GetFirstGamepadActionStorageSlotIndex and C_GamepadUI.IsValidGamepadActionStorageSlotIndex) then
		return
	end
	local first = C_GamepadUI.GetFirstGamepadActionStorageSlotIndex()
	local isValid = C_GamepadUI.IsValidGamepadActionStorageSlotIndex
	if not first or not isValid(first) then
		return
	end
	gamepad.first = first
	local blocks = 0
	while blocks < MAX_BLOCKS and isValid(first + blocks * 8) and isValid(first + blocks * 8 + 7) do
		blocks = blocks + 1
	end
	gamepad.blocks = blocks
end

function Layout.GetFirstGamepadSlot()
	return gamepad.first
end

-- At least one page fits.
function Layout.HasGamepadSlots()
	return gamepad.blocks >= 4
end

function Layout.GetBlocks()
	return gamepad.blocks
end

-- The first and the last of the controller's slots there are. Nothing without usable ones.
function Layout.GetGamepadSlotRange()
	if not Layout.HasGamepadSlots() then
		return nil
	end
	return gamepad.first, gamepad.first + gamepad.blocks * 8 - 1
end

-- Every one of them, as a list.
function Layout.GetGamepadSlots()
	local slots = {}
	local first, last = Layout.GetGamepadSlotRange()
	if first then
		for slot = first, last do slots[#slots + 1] = slot end
	end
	return slots
end

-- The first slot of version block `block` (1 is the last block of the controller's slots).
function Layout.GetVersionFirst(block)
	return gamepad.first + (gamepad.blocks - block) * 8
end

-- The first slot of a page's bar.
function Layout.GetBarFirst(page, set)
	return gamepad.first + (page - 1) * PAGE_SLOTS + set * 8
end

---------------------------------------------------------------------------
-- Pages
---------------------------------------------------------------------------
local function Profile(profile)
	return profile or ns.profile
end

-- How many stance versions a profile has, and the highest block they take.
function Layout.CountVersions(profile)
	profile = Profile(profile)
	local count, highest = 0, 0
	for page = 1, profile.pageCount do
		for _, forms in pairs(profile.pages[page].versions) do
			for _, version in pairs(forms) do
				count = count + 1
				highest = math.max(highest, version.block)
			end
		end
	end
	return count, highest
end

-- How many 8-slot blocks a profile uses, and how many there are.
function Layout.GetBudget(profile)
	profile = Profile(profile)
	local versions = Layout.CountVersions(profile)
	return profile.pageCount * 4 + versions, gamepad.blocks
end

-- Whether a page, or a stance version, still fits.
function Layout.CanAddPage(profile)
	local used, blocks = Layout.GetBudget(profile)
	return used + 4 <= blocks
end

function Layout.CanAddVersion(profile)
	local used, blocks = Layout.GetBudget(profile)
	return used + 1 <= blocks
end

-- How many pages there are: the profile's, as far as this client's slots go.
function Layout.GetPageCount()
	return math.max(1, math.min(ns.profile.pageCount, math.floor(gamepad.blocks / 4)))
end

-- The page being shown. While a button holds one up the secure header has it; only a page that
-- was turned to is the profile's.
function Layout.GetPage()
	local header = ns.Bindings and ns.Bindings.header
	local held = header and header:GetAttribute("fc-held-page")
	if held then
		return held
	end
	local page = ns.profile.page
	return page <= Layout.GetPageCount() and page or 1
end

-- A page's record: { off, jobs, versions }.
function Layout.GetPageRecord(page, profile)
	return Profile(profile).pages[page or Layout.GetPage()]
end

-- A page's name: the one the player gave it, or "Page 2" (the page shown without one).
function Layout.GetPageName(page, profile)
	page = page or Layout.GetPage()
	local record = Profile(profile).pages[page]
	return record and record.name or ("Page %d"):format(page)
end

-- Whether a bar is on, on a page (the one shown without one).
function Layout.IsBarOn(set, page)
	local record = Layout.GetPageRecord(page)
	return not (record and record.off[set])
end

-- Action slot a button shows on a page (the one shown, if none is given), outside any version.
function Layout.GetSlot(set, index, page)
	return Layout.GetBarFirst(page or Layout.GetPage(), set) + index - 1
end

---------------------------------------------------------------------------
-- Stances and forms
---------------------------------------------------------------------------
-- The classes whose stances or forms change what they can cast, so that a stance is worth a bar
-- of its own: the ones the game itself turns the action bar for.
--   Warrior  Battle, Defensive and Berserker Stance: most abilities need one of them
--   Druid    Bear, Cat and the other forms: no caster spell can be used in one
--   Rogue    Stealth: the openers work from it alone
-- Any bar of any page can have a version of its own for any of them (a block of eight slots
-- from the profile's), and shows it while the character is in that stance. Without one the bar
-- stays as it is: the bar itself is what it is in every other stance, so a Warrior's Battle
-- Stance needs no version. Other classes have nothing of the kind and spend nothing on it.
--   Warlock  no form of its own, but the demon that is out plays the same part: each demon the
--            character can summon counts as a "form", known by its summoning spell
local STANCE_CLASSES = { WARRIOR = true, DRUID = true, ROGUE = true, WARLOCK = true }

-- The Warlock's demons, by the spell that summons each: { spell, family (the game's number for
-- the kind of creature), name (that family's name in English) }. A demon's place in this list is
-- its form number in the secure header, so new ones go at the end.
local DEMONS = {
	{ spell = 688, family = 23, name = "Imp" },
	{ spell = 697, family = 16, name = "Voidwalker" },
	{ spell = 712, family = 17, name = "Succubus" },
	{ spell = 691, family = 15, name = "Felhunter" },
	{ spell = 30146, family = 29, name = "Felguard" },
}

-- Whether this character's "forms" are the demons it summons.
function Layout.HasDemons()
	local _, class = UnitClass("player")
	return class == "WARLOCK"
end

-- The macro condition [pet:...] goes by the family's name in the client's language. The game
-- gives that name for a demon that is out, so it is noted then, for the whole account; until a
-- demon has been out once in a client that is not in English, its bar does not follow it.
local function DemonName(demon)
	return ns.account and ns.account.demons[demon.family] or demon.name
end

-- Notes the name of the demon that is out, unless the game seals it just now.
function Layout.NoteDemon()
	if not (Layout.HasDemons() and UnitCreatureFamily and UnitExists("pet")) then
		return
	end
	local name, family = UnitCreatureFamily("pet")
	if ns.IsSealed(name) or ns.IsSealed(family) or type(name) ~= "string" or name == "" then
		return
	end
	for _, demon in ipairs(DEMONS) do
		if demon.family == family then ns.account.demons[family] = name end
	end
end

local function KnowsSpell(spell)
	return C_SpellBook and C_SpellBook.IsSpellKnown and C_SpellBook.IsSpellKnown(spell) or false
end

function Layout.HasStances()
	local _, class = UnitClass("player")
	return STANCE_CLASSES[class] or false
end

function Layout.GetFormSpell(index)
	if Layout.HasDemons() then
		return DEMONS[index] and DEMONS[index].spell
	end
	local _, _, _, spell = GetShapeshiftFormInfo(index)
	if not ns.IsSealed(spell) and type(spell) == "number" then return spell end
end

-- The character's stances or forms that can have versions: { index, spell, name }, in the
-- game's order; for a Warlock, the demons it can summon. Nothing for a class that has none of
-- the kind.
function Layout.GetForms()
	local forms = {}
	if not Layout.HasStances() then
		return forms
	end
	if Layout.HasDemons() then
		for index, demon in ipairs(DEMONS) do
			if KnowsSpell(demon.spell) then
				forms[#forms + 1] = { index = index, spell = demon.spell, name = DemonName(demon) }
			end
		end
		return forms
	end
	for index = 1, math.min(Layout.GetNumForms(), Layout.NUM_FORM_COMMANDS) do
		local spell = Layout.GetFormSpell(index)
		if spell then
			forms[#forms + 1] = { index = index, spell = spell, name = C_Spell.GetSpellName(spell) or ("Stance " .. index) }
		end
	end
	return forms
end

-- Macro conditions for the secure header's form state: the number of the form the character is
-- in, 0 for none. For a Warlock, the number of the demon that is out.
function Layout.GetFormCondition()
	local parts = {}
	if Layout.HasDemons() then
		for index, demon in ipairs(DEMONS) do
			parts[#parts + 1] = ("[pet:%s] %d"):format(DemonName(demon), index)
		end
		parts[#parts + 1] = "0"
		return table.concat(parts, "; ")
	end
	for form = 1, Layout.NUM_FORM_COMMANDS do
		parts[#parts + 1] = ("[form:%d] %d"):format(form, form)
	end
	parts[#parts + 1] = "0"
	return table.concat(parts, "; ")
end

-- What the secure header has to be told again when it changes: which demons the character can
-- summon, and what they are called.
function Layout.GetDemonState()
	local parts = { Layout.GetFormCondition() }
	for _, form in ipairs(Layout.GetForms()) do parts[#parts + 1] = form.spell end
	return table.concat(parts, "; ")
end

-- The version a bar of a page has for a stance (by the stance's spell), or nil.
function Layout.GetVersion(page, set, spell, profile)
	local record = Layout.GetPageRecord(page, profile)
	local forms = record and record.versions[set]
	local version = forms and spell and forms[spell]
	if not version then
		return nil
	end
	-- One the client has no room for (a client with fewer slots than the one it was made on).
	if gamepad.blocks > 0 and version.block > gamepad.blocks - Profile(profile).pageCount * 4 then
		return nil
	end
	return version
end

-- The slot a button shows in a version.
function Layout.GetVersionSlot(version, index)
	return Layout.GetVersionFirst(version.block) + index - 1
end

-- The form spell the secure header is following right now, or nil for none (or none with a
-- version of the bar that is meant).
function Layout.GetActiveFormSpell()
	local header = ns.Bindings and ns.Bindings.header
	local form = header and tonumber(header:GetAttribute("state-fc-form")) or 0
	return form > 0 and Layout.HasStances() and Layout.GetFormSpell(form) or nil
end

---------------------------------------------------------------------------
-- What a button does
---------------------------------------------------------------------------
-- A button of a bar is an action slot unless it has a job: "pass" (the game key binding of its
-- key runs), "none" (nothing) or "cmd:<NAME>". Jobs belong to the page, and a stance version
-- has its own. `page` is the one shown without it; `spell` asks for that stance's version, and
-- is the bar itself where it has none.
function Layout.GetRole(set, index, page, spell)
	page = page or Layout.GetPage()
	local version = spell and Layout.GetVersion(page, set, spell)
	local roles
	if version then
		roles = version.jobs
	else
		local record = Layout.GetPageRecord(page)
		roles = record and record.jobs[set]
	end
	local role = roles and roles[index] or "action"
	if not ns.db.mouseMode and Layout.IsCursorRole(role) then
		return "action"
	end
	return role
end

-- Gives a button its job on a page (the one shown without one), or in a stance's version.
function Layout.SetRole(set, index, value, page, spell)
	page = page or Layout.GetPage()
	local version = spell and Layout.GetVersion(page, set, spell)
	local roles
	if version then
		roles = version.jobs
	else
		local record = Layout.GetPageRecord(page)
		record.jobs[set] = record.jobs[set] or {}
		roles = record.jobs[set]
	end
	roles[index] = value ~= "action" and value or nil
end

-- True when some button somewhere in the loaded profile is the mouse button, whether or not
-- mouse mode is on.
function Layout.HasCursorRole()
	local found = false
	Layout.ForEachRole(function(role)
		found = found or Layout.IsCursorRole(role)
	end)
	return found
end

-- Calls fn(role, where) for every job in the loaded profile: the bars', the versions' and the
-- buttons outside the grid. `where` is { page, set, index, spell, key }.
function Layout.ForEachRole(fn)
	local profile = ns.profile
	for page = 1, profile.pageCount do
		local record = profile.pages[page]
		for set, roles in pairs(record.jobs) do
			for index, role in pairs(roles) do fn(role, { page = page, set = set, index = index }) end
		end
		for set, forms in pairs(record.versions) do
			for spell, version in pairs(forms) do
				for index, role in pairs(version.jobs) do fn(role, { page = page, set = set, index = index, spell = spell }) end
			end
		end
	end
	for key, extra in pairs(profile.extra) do
		local jobs = extra.jobs
		if jobs.all then fn(jobs.all, { key = key }) end
		for page, role in pairs(jobs.page) do fn(role, { key = key, page = page }) end
		for spell, role in pairs(jobs.stance) do fn(role, { key = key, spell = spell }) end
		for page, forms in pairs(jobs.both) do
			for spell, role in pairs(forms) do fn(role, { key = key, page = page, spell = spell }) end
		end
	end
end

---------------------------------------------------------------------------
-- What a button outside the grid does
---------------------------------------------------------------------------
-- Each has two switches, per page and per stance. Both off, it does one thing everywhere in the
-- profile; per page, each page has its own; per stance, each stance has its own (and the bar's
-- own, outside any stance, goes for a stance with nothing of its own); both, each page in each
-- stance. A button with no job is left to the game's key binding of that key.
function Layout.GetExtra(key, create)
	local extra = ns.profile.extra[key]
	if not extra and create then
		extra = { jobs = { page = {}, stance = {}, both = {} } }
		ns.profile.extra[key] = extra
	end
	return extra
end

function Layout.GetExtraScope(key)
	local extra = Layout.GetExtra(key)
	return extra and extra.perPage or false, extra and extra.perStance or false
end

function Layout.SetExtraScope(key, perPage, perStance)
	local extra = Layout.GetExtra(key, true)
	-- What the button did where the player was looking goes along, so it keeps doing it.
	local current = Layout.GetExtraRole(key)
	extra.perPage, extra.perStance = perPage or nil, perStance or nil
	Layout.SetExtraRole(key, current)
end

-- The job of an extra button on a page in a stance (the one shown, and the one the character
-- is in, without them; spell 0 for outside any stance). nil: none.
function Layout.GetExtraRole(key, page, spell)
	local extra = Layout.GetExtra(key)
	if not extra then
		return nil
	end
	page = page or Layout.GetPage()
	if spell == nil then spell = Layout.GetActiveFormSpell() or 0 end
	local jobs = extra.jobs
	local role
	if extra.perPage and extra.perStance then
		local forms = jobs.both[page]
		role = forms and (forms[spell] or forms[0])
	elseif extra.perPage then
		role = jobs.page[page]
	elseif extra.perStance then
		role = jobs.stance[spell] or jobs.stance[0]
	else
		role = jobs.all
	end
	if role and not ns.db.mouseMode and Layout.IsCursorRole(role) then
		return nil
	end
	return role
end

function Layout.SetExtraRole(key, role, page, spell)
	local extra = Layout.GetExtra(key, true)
	page = page or Layout.GetPage()
	if spell == nil then spell = Layout.GetActiveFormSpell() or 0 end
	local jobs = extra.jobs
	if extra.perPage and extra.perStance then
		jobs.both[page] = jobs.both[page] or {}
		jobs.both[page][spell] = role
	elseif extra.perPage then
		jobs.page[page] = role
	elseif extra.perStance then
		jobs.stance[spell] = role
	else
		jobs.all = role
	end
end

-- The keys that are one of the two bar modifiers anywhere in the profile, as [key] = side.
function Layout.GetModifierKeys()
	local keys = {}
	for key, extra in pairs(ns.profile.extra) do
		local jobs = extra.jobs
		local function Look(role)
			local side = Layout.GetRoleModifier(role)
			if side then keys[key] = keys[key] or side end
		end
		Look(jobs.all)
		for _, role in pairs(jobs.page) do Look(role) end
		for _, role in pairs(jobs.stance) do Look(role) end
		for _, forms in pairs(jobs.both) do
			for _, role in pairs(forms) do Look(role) end
		end
	end
	return keys
end

-- Whether a key is one Gamepad Unlocked binds: one of the eight, or a shown extra with a job.
function Layout.IsOwnKey(key)
	for _, own in ipairs(ns.db.keys) do
		if own == key then return true end
	end
	local extra = ns.profile.extra[key]
	if not extra or not Layout.IsKeyShown(key) then
		return false
	end
	local found = false
	local jobs = extra.jobs
	local function Look(role)
		found = found or (role ~= nil and role ~= "pass")
	end
	Look(jobs.all)
	for _, role in pairs(jobs.page) do Look(role) end
	for _, role in pairs(jobs.stance) do Look(role) end
	for _, forms in pairs(jobs.both) do
		for _, role in pairs(forms) do Look(role) end
	end
	return found
end
