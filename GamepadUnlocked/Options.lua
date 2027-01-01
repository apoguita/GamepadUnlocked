local _, ns = ...
local Layout = ns.Layout

-- The choices the settings window offers and the functions that change a setting (the window is
-- Console.lua and ConsolePages.lua: Gamepad Unlocked's own frames, worked with the controller),
-- the /gpu command, and /gpu status. Versions up to 1.8 had pages in the game's Options window as
-- well; those are gone: one window, our own.
local Options = {}
ns.Options = Options

---------------------------------------------------------------------------
-- Choices: { value, label }
---------------------------------------------------------------------------
local LABEL_STYLES = {
	{ "auto", "Match my controller" },
	{ "xbox", "Xbox (A B X Y)" },
	{ "playstation", "PlayStation (shapes)" },
	{ "nintendo", "Nintendo (B A Y X)" },
}

-- Buttons offered for the two mouse clicks. The stick clicks and bumpers can be held while the
-- right thumb steers, which dragging needs; the top face button and paddles are there for taste.
local function ClickChoices()
	local choices = {}
	for _, key in ipairs({ "PADLSTICK", "PADRSTICK", "PADLSHOULDER", "PADRSHOULDER", ns.db.keys[6], "PADPADDLE1", "PADPADDLE2" }) do
		choices[#choices + 1] = { key, Layout.GetKeyName(key) }
	end
	choices[#choices + 1] = { "game", "Leave to the game" }
	return choices
end

-- Every job a button can have, in sections, for the picker: { header } or { action, name }.
-- `extra`: for a button outside the grid, which can also be a bar modifier.
local function RoleEntries(extra)
	local entries = {}
	local function Header(text) entries[#entries + 1] = { header = text } end
	local function Add(role, name) entries[#entries + 1] = { action = role, name = name } end
	Header("The button")
	Add("action", extra and "Nothing of Gamepad Unlocked's" or "Action slot")
	Add("pass", "Game key binding")
	Add("none", "Nothing at all")
	Header("Bars and pages")
	if extra then
		for _, job in ipairs(Layout.MODIFIER_JOBS) do Add("cmd:" .. job[1], job[2]) end
	end
	for _, command in ipairs(Layout.PAGE_ROLES) do Add("cmd:" .. command[1], command[2]) end
	for _, hold in ipairs(Layout.HOLD_ROLES) do Add("cmd:" .. hold[1], hold[2]) end
	Add("cmd:" .. Layout.RELEASE_ROLE_COMMAND, "Back to the Main bar")
	Add("cmd:" .. Layout.SWITCH_PROFILE_COMMAND, "Switch profile (the next on this talents' list)")
	Header("Game")
	for _, command in ipairs(Layout.COMMANDS) do
		if command[1] ~= Layout.CURSOR_COMMAND or ns.Mouse:IsEnabled() then
			Add("cmd:" .. command[1], command[2])
		end
	end
	local forms = math.min(Layout.GetNumForms(), Layout.NUM_FORM_COMMANDS)
	if forms > 0 then
		Header("Stances and forms")
		for index = 1, forms do
			local command = Layout.GetFormCommand(index)
			Add("cmd:" .. command, (Layout.GetCommandInfo(command)))
		end
	end
	Header("More")
	for _, job in ipairs(Layout.MORE_JOBS) do
		-- Only the wheels this profile has
		local wheel = Layout.GetCommandWheel(job[1])
		if not wheel or wheel <= ns.Wheel:GetCount() then
			Add("cmd:" .. job[1], wheel and (Layout.GetCommandInfo(job[1])) or job[2])
		end
	end
	Header("Settings")
	for _, setting in ipairs(ns.SETTINGS) do
		local command = Layout.GetSettingCommand(setting.key)
		Add("cmd:" .. command, (Layout.GetCommandInfo(command)))
	end
	return entries
end

-- The same as { value, label } choices, without the headers.
local function RoleChoices(extra)
	local choices = {}
	for _, entry in ipairs(RoleEntries(extra)) do
		if not entry.header then choices[#choices + 1] = { entry.action, entry.name } end
	end
	return choices
end

-- Label of the current value; a value typed by hand (a key or command not in the list) shows as itself.
local function LabelFor(choices, value)
	for _, choice in ipairs(choices) do
		if choice[1] == value then
			return choice[2]
		end
	end
	local command = type(value) == "string" and value:match("^cmd:(.+)$")
	if command then
		return (Layout.GetCommandInfo(command))
	end
	return tostring(value)
end

---------------------------------------------------------------------------
-- Changing a setting
---------------------------------------------------------------------------
local function Set(key, value)
	ns.db[key] = value
	ns.RequestRefresh()
end

-- side 1 is the left click, 2 the right. Returns false, having said why, if the button cannot be used.
local function SetClick(side, value)
	local db = ns.db
	local mine, other = side == 1 and "clickLeft" or "clickRight", side == 1 and "clickRight" or "clickLeft"
	if value ~= "game" then
		if Layout.GetModifierKeys()[value] then
			ns.Print(("%s is a bar modifier, so it cannot also be a mouse click."):format(Layout.GetKeyName(value)))
			return false
		end
		if db[other] == value then
			db[other] = db[mine] -- choosing the other click's button swaps the two
		end
	end
	db[mine] = value
	ns.RequestRefresh()
	return true
end

-- A button of a bar: its job on the page shown, in the stance version `spell` (or the bar).
local function SetRole(set, index, value, spell)
	Layout.SetRole(set, index, value, nil, spell)
	ns.RequestRefresh()
end

-- A button outside the grid: its job where the player is looking (Layout.SetExtraRole).
local function SetExtraRole(key, value, spell)
	if value == "action" then value = nil end
	Layout.SetExtraRole(key, value, nil, spell)
	ns.RequestRefresh()
end

-- A click on a button of the bar that has a job: the settings window, on that button.
function Options:OpenRoleMenu(_, index, set)
	if ns.Console then ns.Console:OpenButton(set, index) end
end

-- Opens a menu of choices next to `owner`; get() returns the current value. Without the game's
-- menu system the button steps through the values instead.
local function Choose(owner, choices, get, onPick)
	if MenuUtil and MenuUtil.CreateContextMenu then
		MenuUtil.CreateContextMenu(owner, function(_, root)
			for _, choice in ipairs(choices) do
				root:CreateRadio(choice[2], function() return choice[1] == get() end, function() onPick(choice[1]) end)
			end
		end)
		return
	end
	local position = 0
	for i, choice in ipairs(choices) do
		if choice[1] == get() then position = i end
	end
	local nextChoice = choices[position % #choices + 1]
	if nextChoice then onPick(nextChoice[1]) end
end

-- The menu of what one of a wheel's slots does (Wheel.lua), from its slot on the ring.
function Options:OpenWheelMenu(owner, wheel, index)
	if InCombatLockdown() then
		ns.Print("A wheel cannot be changed in combat.")
		return
	end
	Choose(owner, ns.Wheel:Choices(wheel, index), function() return ns.Wheel:GetRole(wheel, index) end, function(value)
		ns.Wheel:SetRole(wheel, index, value)
	end)
end

local function MouseModeTip()
	return "A button with the job \"Mouse pointer on / off\" brings out a mouse pointer that the right stick steers. Turn mouse mode off and such a button is an ordinary action slot instead: it holds whatever you drop on it."
end

-- What mouse mode is at the moment, in a few sentences.
local function MouseNote()
	if not ns.Mouse:IsAvailable() then
		return "This client has no controller mouse pointer, so there is no mouse mode here."
	elseif not ns.Mouse:IsEnabled() then
		local game = "The game still brings its own pointer out when a window needs one, and the two buttons below are what click then."
		if not ns.db.gamePointer then
			game = "The game is told not to bring its own pointer out either, so the controller leaves the mouse pointer to your mouse."
		end
		return "Mouse mode is switched off. No button of Gamepad Unlocked's brings the mouse pointer out, and the button that did is an ordinary action slot. " .. game
	end
	local button = ns.Mouse:GetBarButtonName()
	local how = button and (button .. " brings the mouse pointer out and puts it away; jumping puts it away too.")
		or "No button brings the mouse pointer out. Give a button the job \"Mouse pointer on / off\" on the bars' tabs."
	if not ns.db.gamePointer then
		how = how .. " The game is told not to bring the pointer out by itself."
	elseif ns.db.windowPointer then
		how = how .. " A window that opens brings it out as well, and so does the Esc key, which no longer opens the game menu then."
	end
	return how .. " While the pointer is out, the right stick moves it and the two buttons below click."
end

---------------------------------------------------------------------------
-- The chat keyboard's settings (the account's: ns.Chat.db.settings)
---------------------------------------------------------------------------
local KEYBOARD_LAYOUTS = {
	{ "qwerty", "QWERTY" }, { "azerty", "AZERTY" }, { "qwertz", "QWERTZ" },
	{ "qwerty_es", "QWERTY (Spanish)" }, { "qwerty_it", "QWERTY (Italian)" },
}

local function KeyboardLanguages()
	local choices = {}
	for index, language in ipairs(ns.Chat.LANGUAGES) do
		choices[index] = { language.key, language.name }
	end
	return choices
end

-- Brings the keyboard on screen, if it is, in line with a setting that changes how it is drawn.
local function RedrawKeyboard()
	local chat = ns.Chat
	if chat.frame then
		chat:Layout()
		chat:UpdateLock()
		chat:UpdateMethod()
	end
end

-- The keyboard itself, on or off. Off, an open one is closed with the chat it is on.
local function SetKeyboard(on)
	local chat = ns.Chat
	chat.db.settings.modules.keyboard = on
	if not on and chat:IsOpen() then
		chat:CloseChat()
	end
end

---------------------------------------------------------------------------
-- For the settings window
---------------------------------------------------------------------------
Options.internal = {
	Set = Set, LabelFor = LabelFor,
	RoleChoices = RoleChoices, RoleEntries = RoleEntries, SetRole = SetRole, SetExtraRole = SetExtraRole,
	ClickChoices = ClickChoices, SetClick = SetClick,
	MouseModeTip = MouseModeTip, MouseNote = MouseNote,
	LABEL_STYLES = LABEL_STYLES,
	KEYBOARD_LAYOUTS = KEYBOARD_LAYOUTS, KeyboardLanguages = KeyboardLanguages,
	RedrawKeyboard = RedrawKeyboard, SetKeyboard = SetKeyboard,
}

function Options:Create()
end

-- Anything in the settings changed: the settings window shows it.
function Options:Sync()
	if ns.Console then
		ns.Console:Refresh()
	end
end

function Options:Open()
	ns.Console:Open()
end

ns.On("UPDATE_BINDINGS", function()
	Options:Sync()
end)

---------------------------------------------------------------------------
-- /gpu status
---------------------------------------------------------------------------
local function YesNo(value)
	return value and "yes" or "no"
end

-- The stances or forms the game lists for this character, and which one it is in.
local function DescribeForms()
	if Layout.HasDemons() then
		local names = {}
		for _, form in ipairs(Layout.GetForms()) do names[#names + 1] = ("%s (form %d)"):format(form.name, form.index) end
		local out = "none"
		if UnitCreatureFamily and UnitExists("pet") then
			local name, family = UnitCreatureFamily("pet")
			out = (ns.IsSealed(name) or ns.IsSealed(family)) and "sealed just now" or ("%s, family %s"):format(tostring(name), tostring(family))
		end
		return ("Demons you can summon: %s. Out now: %s."):format(#names > 0 and table.concat(names, ", ") or "none found", out)
	end
	if not (GetNumShapeshiftForms and GetShapeshiftFormInfo) then
		return nil
	end
	local names = {}
	for index = 1, GetNumShapeshiftForms() do
		local _, active, _, spell = GetShapeshiftFormInfo(index)
		local name = spell and not ns.IsSealed(spell) and C_Spell.GetSpellName(spell) or ("number " .. index)
		names[index] = name .. ((not ns.IsSealed(active) and active) and " (in it now)" or "")
	end
	return "Stances or forms the game lists: " .. (#names > 0 and table.concat(names, ", ") or "none") .. "."
end

local function PrintStatus()
	local db = ns.db
	ns.Print(("version %s, game interface %s"):format(ns.version, tostring(select(4, GetBuildInfo()))))
	if not db.enabled then
		ns.Print("State: switched off (/gpu on).")
	elseif ns.IsGamepadUI() then
		ns.Print("State: idle, because Gamepad UI mode is on (Options > Gamepad).")
	else
		ns.Print("State: active.")
	end

	local connected = C_GamePad and C_GamePad.GetAllDeviceIDs and #C_GamePad.GetAllDeviceIDs() or 0
	ns.Print(("Controller input enabled: %s, controllers connected: %d"):format(
		YesNo(C_GamePad and C_GamePad.IsEnabled and C_GamePad.IsEnabled()), connected))

	Layout.Prepare()
	local profile = ns.profile
	local used, blocks = Layout.GetBudget()
	ns.Print(("Profile: %s (%d of %d). Controller slots start at %s: %d blocks of eight, %d in use (pages and stance versions)."):format(
		profile.name, #ns.setup.order, #ns.setup.order, tostring(Layout.GetFirstGamepadSlot()), blocks, used))
	local _, class = UnitClass("player")
	ns.Print(("Page %d of %d (page selector: %s). Class: %s. Stance versions: %d."):format(Layout.GetPage(), Layout.GetPageCount(),
		db.showPager and "shown" or "hidden", tostring(class), (Layout.CountVersions())))
	local off = {}
	for _, set in ipairs(Layout.SETS) do
		if not Layout.IsBarOn(set) then off[#off + 1] = Layout.GetSetName(set) end
	end
	if #off > 0 then
		ns.Print("Off on this page: " .. table.concat(off, ", "))
	end
	ns.Print("Wheels: " .. ns.Wheel:Describe())
	local forms = DescribeForms()
	if forms then
		ns.Print(forms)
	end
	if ns.IsBuilt() then
		local form = tonumber(ns.Bindings.header:GetAttribute("state-fc-form")) or 0
		ns.Print(("The bar is following form %d."):format(form))
		for _, set in ipairs(Layout.SETS) do
			local slots = {}
			for index = 1, 8 do
				slots[index] = tostring(ns.Buttons:GetSlot(set, index) or "-")
			end
			ns.Print(("  %s: %s"):format(Layout.GetSetName(set), table.concat(slots, " ")))
		end
		ns.Print("Secure click handler present: " .. YesNo(not ns.Buttons:IsSecureClickMissing()))
		ns.Print("Bar held: " .. Layout.GetSetName(ns.Bindings:GetActiveSet()))
	end
	ns.Print(("Cooldown numbers: %s. The game seals combat values from addons: %s"):format(
		YesNo(db.cooldownNumbers), ns.DescribeSealing()))
	ns.Print(("Proc glow: %s (the game's proc signal is there: %s). Glowing right now: %s"):format(YesNo(db.procGlow),
		YesNo(C_SpellActivationOverlay ~= nil), ns.IsBuilt() and ns.Buttons:DescribeGlows() or "nothing"))
	ns.Print(ns.Ranks:Describe())
	local log = ns.setup.wipeLog
	local last = type(log) == "table" and log[#log]
	if last then
		ns.Print(("Buttons kept from being emptied: %d time(s). Last: %s, profile %s, %s of %s left, because of: %s (talents %s, followed %s%s)."):format(#log,
			tostring(last.when or "?"), tostring(last.profile), tostring(last.after), tostring(last.before), tostring(last.reason),
			tostring(last.group), tostring(last.lastGroup), last.following and ", a switch under way" or ""))
	end

	if ns.Mouse:IsAvailable() then
		local name, key = ns.Mouse:GetBarButtonName()
		local bound = key and GetBindingAction(key, true) or ""
		ns.Print(("Mouse pointer: %s. Mouse button: %s (%s), bound right now to: %s. Pointer speed: %d%%"):format(ns.Mouse:IsOut() and "out" or "away",
			name or "none", key or "-", bound ~= "" and bound or "nothing", db.cursorSpeed * 100 + 0.5))
		for _, line in ipairs(ns.Mouse:Describe()) do
			ns.Print("  " .. line)
		end
	else
		ns.Print("Mouse pointer: this client has no controller mouse pointer.")
	end

	local extras = {}
	for _, key in ipairs(Layout.GetExtraKeys()) do
		local role = Layout.GetExtraRole(key)
		if role then extras[#extras + 1] = ("%s = %s"):format(key, Layout.DescribeRole(role)) end
	end
	ns.Print("Keys: " .. table.concat(db.keys, " ") .. " | other buttons: " .. (#extras > 0 and table.concat(extras, ", ") or "none"))
	for _, problem in ipairs(ns.Bindings:FindProblems()) do
		ns.Print("|cffffd100Note:|r " .. problem)
	end
	for _, line in ipairs(ns.CVars:Describe()) do
		ns.Print("  " .. line)
	end

	local problems = ns.GetProblems()
	if #problems == 0 then
		ns.Print("Errors since login: none.")
	end
	for _, problem in ipairs(problems) do
		local lines = ns.DescribeProblem(problem)
		ns.Print(("|cffff4040Error|r since login, %d time(s): %s"):format(problem.count, lines[1]))
		for index = 2, #lines do
			ns.Print("   " .. lines[index])
		end
	end
end
Options.PrintStatus = PrintStatus

---------------------------------------------------------------------------
-- /gpu
---------------------------------------------------------------------------
local HELP = {
	"/gpu - open Gamepad Unlocked's settings window, or close it",
	"/gpu on | off - switch Gamepad Unlocked on or off",
	"/gpu lock | unlock - hide or show the handle for dragging the bar",
	"/gpu scale <0.5-2> - size of the bar",
	"/gpu reset - put the bar back where it started",
	"/gpu page <number> - the page to show",
	"/gpu bar main | lt | rt | both on | off - turn a bar of the page shown on or off",
	"/gpu numbers on | off - count down the seconds on slots that are on cooldown",
	"/gpu glow on | off - glow a button whose spell has procced or come free for a moment",
	"/gpu ranks - move every spell on the bar up to its newest rank now (on | off: do it by itself whenever you learn one)",
	"/gpu slots save | restore - after Gamepad Unlocked kept a profile's buttons from being emptied: write down what your bars hold now (save), or put the profile's buttons back on them (restore)",
	"/gpu key <1-8> <KEY> - use a different key for a button of the bars (1-4 D-pad left/up/right/down, 5-8 face left/top/right/bottom)",
	"/gpu toggle on | off - press a modifier to lock its bar (on), or hold it (off)",
	"/gpu pager on | off - show or hide the page selector under the RT + LT bar",
	"/gpu mouse - bring the controller's mouse pointer out or put it away (on | off: mouse mode itself; off makes its button an action slot)",
	"/gpu gamepointer on | off - whether the game may bring the mouse pointer out by itself (off: for playing with a real mouse)",
	"/gpu windowpointer on | off - with mouse mode on: whether a window that opens, and the Esc key, bring the mouse pointer out (off: Esc opens the game menu)",
	"/gpu front on | off - have the game pick only enemies in front of you, as Gamepad UI mode does",
	"/gpu click left | right <BUTTON> - the button that clicks while the mouse pointer is out (game = leave it to the game)",
	"/gpu pointer <50-300> - how fast the stick moves the mouse pointer, in percent",
	"/gpu scroll on | off - while the mouse pointer is out, the bar modifiers are the mouse wheel",
	"/gpu menus on | off - the D-pad, A and B work the quest, flight master and mail windows",
	"/gpu minimap on | off - show or hide the minimap button that opens the settings",
	"/gpu keyboard - open the chat with the keyboard, or close it (on | off: the keyboard itself)",
	"/gpu keyboard unlock | lock | reset | scale <0.4-2> - move the keyboard, put it back, or change its size (forget: empty the words it learned)",
	"/gpu phrases - open the quick phrases window, or close it",
	"/gpu wheel [1-6] - set a wheel up on screen: drop spells, items and macros on its slots, click one for a job",
	"/gpu wheel stick left | right - the stick that picks a slot of the wheel",
	"/gpu wheel fire release | press - use the slot when the wheel's button is let go, or at its next press",
	"/gpu status - what Gamepad Unlocked sees, for bug reports",
	"/gpu trace - record what the game reports about the next abilities you use (type it again to see the result)",
}

local BAR_WORDS = { main = 0, lt = 1, rt = 2, both = 3, top = 0, left = 1, right = 2, bottom = 3 }

-- /gpu keyboard, and what can follow it. Alone it opens the chat with the keyboard, or closes it.
local function KeyboardCommand(what, value)
	local chat = ns.Chat
	local settings = chat.db.settings
	if what == nil or what == "" then
		-- The chat edit box is still sending this command: open once it has closed.
		C_Timer.After(0, function() ns.Try(chat.Toggle, chat) end)
	elseif what == "on" or what == "off" then
		SetKeyboard(what == "on")
		ns.Print(("The chat keyboard is switched %s."):format(what))
	elseif what == "lock" or what == "unlock" then
		settings.locked = what == "lock"
		chat:UpdateLock()
		if what == "unlock" then
			ns.Print("The chat keyboard can be dragged by its grip. /gpu keyboard lock keeps it where it is.")
			C_Timer.After(0, function() ns.Try(chat.OpenStandalone, chat) end)
		else
			ns.Print("The chat keyboard stays where it is.")
		end
	elseif what == "reset" then
		chat.db.pos = nil
		settings.scale = 1
		if chat.frame then chat:RestorePosition() end
		ns.Print("The chat keyboard is back beside the chat window, at its own size.")
	elseif what == "scale" and tonumber(value) then
		settings.scale = math.max(0.4, math.min(2, tonumber(value)))
		if chat.frame then chat:RestorePosition() end
		ns.Print(("The chat keyboard is at %d%% of its size."):format(settings.scale * 100 + 0.5))
	elseif what == "forget" then
		chat.Predict:Forget()
		ns.Print("The words the chat keyboard learned from you are forgotten.")
	else
		ns.Print("/gpu keyboard [on | off | unlock | lock | reset | scale <0.4-2> | forget]")
		return
	end
	Options:Sync()
end


SLASH_GAMEPADUNLOCKED1 = "/gpu"
SLASH_GAMEPADUNLOCKED2 = "/gamepadunlocked"
SlashCmdList.GAMEPADUNLOCKED = function(message)
	local command, first, second = strsplit(" ", strtrim(message or ""):lower())
	if command == "" or command == "settings" or command == "options" then
		ns.Console:Toggle()
	elseif command == "on" then
		Set("enabled", true)
	elseif command == "off" then
		Set("enabled", false)
	elseif command == "lock" then
		Set("locked", true)
	elseif command == "unlock" then
		Set("locked", false)
	elseif command == "reset" then
		ns.db.point = CopyTable(ns.DEFAULTS.point)
		Set("scale", ns.DEFAULTS.scale)
	elseif command == "scale" and tonumber(first) then
		Set("scale", math.max(0.5, math.min(2, tonumber(first))))
	elseif command == "page" and tonumber(first) then
		local page = tonumber(first)
		if page < 1 or page > Layout.GetPageCount() or page % 1 ~= 0 then
			ns.Print(("This profile has %d page(s)."):format(Layout.GetPageCount()))
		else
			ns.profile.page = page
			ns.RequestRefresh()
		end
	elseif command == "bar" and BAR_WORDS[first] and ns.IsOneOf(second, "on", "off") then
		local ok, why = ns.Profiles:SetBarOn(Layout.GetPage(), BAR_WORDS[first], second == "on")
		if not ok and why then ns.Print(why) end
	elseif command == "gamepointer" and ns.IsOneOf(first, "on", "off") then
		Set("gamePointer", first == "on")
	elseif command == "windowpointer" and ns.IsOneOf(first, "on", "off") then
		Set("windowPointer", first == "on")
	elseif command == "front" and ns.IsOneOf(first, "on", "off") then
		Set("frontTargeting", first == "on")
	elseif command == "numbers" and ns.IsOneOf(first, "on", "off") then
		Set("cooldownNumbers", first == "on")
	elseif command == "glow" and ns.IsOneOf(first, "on", "off") then
		Set("procGlow", first == "on")
	elseif command == "toggle" and ns.IsOneOf(first, "on", "off") then
		Set("toggleLayers", first == "on")
	elseif command == "ranks" and ns.IsOneOf(first, "on", "off") then
		Set("keepRanks", first == "on")
		ns.Ranks:CheckSoon()
	elseif command == "ranks" and first == nil then
		ns.Ranks:CheckAll()
	elseif command == "slots" and ns.IsOneOf(first, "save", "restore") then
		ns.Profiles:SlotsCommand(first)
	elseif command == "key" and tonumber(first) and second and second ~= "" then
		local index = tonumber(first)
		if index >= 1 and index <= 8 and index % 1 == 0 then
			ns.db.keys[index] = second:upper()
			ns.RequestRefresh()
			ns.Print("Keys: " .. table.concat(ns.db.keys, " "))
		end
	elseif command == "pager" and ns.IsOneOf(first, "on", "off") then
		Set("showPager", first == "on")
	elseif command == "mouse" and ns.IsOneOf(first, "on", "off") then
		ns.SetMouseMode(first == "on")
	elseif command == "mouse" then
		ns.Mouse:Toggle()
	elseif command == "pointer" and tonumber(first) then
		Set("cursorSpeed", math.max(0.5, math.min(3, tonumber(first) / 100)))
	elseif command == "click" and ns.IsOneOf(first, "left", "right") and second and second ~= "" then
		if SetClick(first == "left" and 1 or 2, second == "game" and "game" or second:upper()) and not InCombatLockdown() then
			ns.Print(("Mouse clicks: %s."):format(ns.Mouse:DescribeClicks()))
		end
	elseif command == "menus" and ns.IsOneOf(first, "on", "off") then
		Set("menuNav", first == "on")
	elseif command == "minimap" and ns.IsOneOf(first, "on", "off") then
		ns.Minimap:SetShown(first == "on")
	elseif command == "scroll" and ns.IsOneOf(first, "on", "off") then
		Set("mouseScroll", first == "on")
	elseif command == "chat" then
		ns.Console:Open("chat")
	elseif command == "keyboard" then
		KeyboardCommand(first, second)
	elseif command == "phrases" then
		-- The chat edit box is still sending this command: open once it is done.
		C_Timer.After(0.1, function() ns.Try(ns.Chat.Phrases.Toggle, ns.Chat.Phrases) end)
	elseif command == "wheel" and first == "stick" and ns.IsOneOf(second, "left", "right") then
		Set("wheelStick", second)
	elseif command == "wheel" and first == "fire" and ns.IsOneOf(second, "release", "press") then
		Set("wheelFire", second)
	elseif command == "wheel" and first == "settings" then
		ns.Console:Open("wheels")
	elseif command == "wheel" and (not first or (tonumber(first) and tonumber(first) >= 1 and tonumber(first) <= ns.Wheel:GetCount())) then
		local wheel = tonumber(first) or 1
		if ns.Wheel:GetEditing() == wheel then ns.Wheel:StopEditing() else ns.Wheel:Edit(wheel) end
	elseif command == "status" then
		PrintStatus()
	elseif command == "trace" then
		ns.Trace:Toggle()
	else
		for _, line in ipairs(HELP) do
			ns.Print(line)
		end
	end
end
