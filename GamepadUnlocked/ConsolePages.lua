local _, ns = ...
local Layout = ns.Layout
local C = ns.Console

-- The list tabs of the settings window (Console.lua): the settings that are not the bars' (those
-- are on the drawn controller, ConsolePad.lua). A setting is changed through Options.internal.
--
-- A long list (a button's jobs, a wheel slot's spell) opens in the picker on the right: the D-pad
-- goes through it, Left and Right jump a section, LB and RB change list, A chooses, B goes back.

local O -- Options.internal, once Options.lua has made it

local function Art(command)
	local _, art = Layout.GetCommandInfo(command)
	return art and ns.ART .. art or nil
end

-- The picture of a choice's value: a job's emblem, a spell's or item's icon
local function IconFor(value)
	if type(value) ~= "string" then return nil end
	local kind, rest = value:match("^(%a+):(.+)$")
	if kind == "cmd" then return Art(rest) end
	if kind == "spell" then return C_Spell.GetSpellTexture(tonumber(rest)) end
	if kind == "item" then return C_Item.GetItemIconByID(tonumber(rest)) end
	if kind == "macro" then
		local _, icon = GetMacroInfo(rest)
		return icon
	end
	if value == "action" then return ns.ART .. "Role-Generic" end
	if value:find("^CLICK ") or Layout.GetCommandInfo(value) then return Art(value) end
	return nil
end

-- Steps a < value > row through its choices
local function Stepper(choices, get, set)
	return function(delta)
		local list = type(choices) == "function" and choices() or choices
		local at = 1
		for i, choice in ipairs(list) do
			if choice[1] == get() then at = i end
		end
		local nextChoice = list[(at - 1 + delta) % #list + 1]
		if nextChoice then set(nextChoice[1]) end
	end
end

local function LabelOf(choices, value)
	local list = type(choices) == "function" and choices() or choices
	return O.LabelFor(list, value)
end

-- A tick for a setting of ns.db: `store` for one that takes more than being written down
local function Check(b, label, tip, key, store)
	return b.check({ id = key, label = label, tip = tip,
		get = function() return ns.db[key] end,
		set = function(value)
			if store then store(value) else O.Set(key, value) end
		end })
end

local function Percent(value)
	return ("%d%%"):format(value * 100 + 0.5)
end

local function Slider(b, label, tip, key, minimum, maximum, step)
	return b.slider({ id = key, label = label, tip = tip, min = minimum, max = maximum, stepSize = step, fmt = Percent,
		get = function() return ns.db[key] end,
		set = function(value)
			O.Set(key, math.floor(value / step + 0.5) * step)
		end })
end

local function Choice(b, o)
	o.text = function() return LabelOf(o.choices, o.get()) end
	o.step = Stepper(o.choices, o.get, o.set)
	return b.choice(o)
end

local function NotInCombat(what)
	if InCombatLockdown() then
		C:Toast(what .. " cannot be changed in combat.", true)
		return false
	end
	return true
end

-- Every button of a controller, for the bars' eight buttons: the D-pad and face buttons, then the
-- rest, and the ones the player added
local PAD_KEYS = { "PADDLEFT", "PADDUP", "PADDRIGHT", "PADDDOWN", "PAD3", "PAD4", "PAD2", "PAD1" }

local function OpenBarKeyPicker(page, index)
	local function Entries()
		local list, seen = {}, {}
		local function Add(key)
			if seen[key] then return end
			seen[key] = true
			local used
			for other, own in ipairs(ns.db.keys) do
				if own == key and other ~= index then used = other end
			end
			list[#list + 1] = { action = key, name = Layout.GetKeyName(key) .. (used and (" (now Bar " .. Layout.GetIndexName(used) .. ")") or "") }
		end
		for _, key in ipairs(PAD_KEYS) do Add(key) end
		for _, entry in ipairs(Layout.EXTRA_KEYS) do Add(entry[1]) end
		for _, key in ipairs(ns.account and ns.account.added or {}) do Add(key) end
		return list
	end
	page:OpenPicker({ kicker = "Bar " .. Layout.GetIndexName(index), title = "Controller button",
		lists = { { label = "Buttons", entries = Entries } },
		current = ns.db.keys[index],
		onChoose = function(entry)
			if not NotInCombat("The bars' buttons") then return end
			local key = entry.action
			if Layout.GetModifierKeys()[key] then
				return C:Toast(Layout.GetKeyName(key) .. " brings up a bar (LT or RT): it cannot also be one of the eight.", true)
			end
			local keys = ns.db.keys
			for other, own in ipairs(keys) do
				if own == key and other ~= index then keys[other] = keys[index] end
			end
			keys[index] = key
			ns.RequestRefresh()
			page:ClosePicker()
			ns.Options:Sync()
		end })
end

---------------------------------------------------------------------------
-- The Settings tab: the addon, the bar and the mouse pointer. A setting marked "this profile"
-- belongs to the loaded profile; the rest are the same whichever is loaded.
---------------------------------------------------------------------------
C:AddTab({ key = "settings", label = "Settings", sections = {
	{ key = "general", label = "General", tip = "The addon, the bar modifiers, and how the game reads the controller.", rows = function(b)
		Check(b, "Enable Gamepad Unlocked", "Shows the bar and binds the controller. Turn it off to hand every button back to your own key bindings.", "enabled")
		Check(b, "Minimap button", "A button on the edge of the minimap that opens this window. Without it, open it with /gpu or give a button the job \"Gamepad Unlocked settings\".", "minimapIcon", function(value)
			ns.Minimap:SetShown(value)
		end)
		Check(b, "Keep spells at their newest rank", "When you learn a new rank of a spell, the copies on these slots are moved up to it, as the game does for the regular action bars. A lower rank you put on a slot yourself is left alone. For this profile.", "keepRanks")
		b.button({ id = "ranksNow", label = "Move every spell to its newest rank now", tip = "Looks at every slot of the bars now and moves a spell up to its newest rank, whatever the setting above says.", func = function()
			if not NotInCombat("Spell ranks") then return end
			ns.Ranks:CheckAll()
			C:Toast("Every spell on the bars is at its newest rank.")
		end })
		Check(b, "Turn on controller input", "Sets GamePadEnable while Gamepad Unlocked is active so the game reads your controller. This is not Gamepad UI mode. Turn it off if a tool such as Steam Input already turns your controller into key presses. For this profile.", "manageGamepad")
		Check(b, "Interact finds things by itself", "The Interact command picks the nearest corpse to loot, person to talk to or object to use, as in Gamepad UI mode.", "softInteract")
		Check(b, "Gamepad UI interact reach", "Uses the wider arc and 20 yard range that Gamepad UI mode uses for Interact.", "interactReach")
		Check(b, "Interact shoots your wand", "With a wand equipped, Interact shoots an enemy instead of walking up to hit it with your staff. Without a wand it attacks as usual. Looting, talking and using things stay the same. For this profile.", "interactWand")
		Check(b, "Gamepad UI enemy targeting", "Narrows the enemy the game picks for you to the ones in front of you, as Gamepad UI mode does.", "frontTargeting")
		Check(b, "Controller in quest, flight and mail windows", "While you talk to a quest giver or a flight master, or have a mailbox open, the D-pad moves a highlight over what can be pressed, A presses it and B closes the window. In the mailbox X, Y, LB and RB work too: a strip under it says what they do. Not in a fight.", "menuNav")
		Check(b, "Tooltip of an item being rolled for", "While the group rolls for loot, the item your Need, Greed or Pass button answers next shows its tooltip, the same one the mouse on the item shows, with what other addons add to it. After an answer, the next item's.", "rollTooltip")
	end },
	{ key = "bar", label = "Bar", tip = "Where the bar is, its size, and what its buttons show.", rows = function(b)
		Check(b, "Bars can be toggled", "On: press LT or RT once to lock its bar and press it again to unlock. Off: hold modifiers to reach their bar and let go to come back to the Main bar. A button can switch this too, in a fight as well: give it the job \"Setting: Bars can be toggled\". For this profile.", "toggleLayers")
		Check(b, "Lock position", "Turn it off to show a handle you can drag the bar with.", "locked")
		b.button({ id = "resetPosition", label = "Reset position", tip = "Puts the bar back where it started, at normal size.", func = function()
			ns.db.point = CopyTable(ns.DEFAULTS.point)
			O.Set("scale", ns.DEFAULTS.scale)
			C:Toast("The bar is back where it started.")
		end })
		Slider(b, "Size", "Size of the whole bar.", "scale", 0.5, 2, 0.05)
		Slider(b, "Held bar size", "How much the bar you are holding grows.", "activeScale", 1, 1.5, 0.05)
		Slider(b, "Other bars", "How visible the bars you are not holding stay.", "inactiveAlpha", 0.3, 1, 0.05)
		Choice(b, { id = "labelStyle", label = "Button labels", tip = "Which names and symbols are printed on the buttons, and in this window.",
			choices = O.LABEL_STYLES, get = function() return ns.db.labelStyle end, set = function(v) O.Set("labelStyle", v) end })
		Slider(b, "Symbols on empty buttons", "How visible the large symbol (X, Y, A, B, the D-pad's arrows) on an empty button is. 0% turns them off.", "glyphAlpha", 0, 1, 0.05)
		Slider(b, "Symbols on buttons in use", "How visible the small symbol (X, Y, A, B, the D-pad's arrows) in the corner of a button with a spell, an item or a job is, on the bar you are holding. An empty button shows its symbol large instead. 0% turns the small ones off.", "badgeAlpha", 0, 1, 0.05)
		Check(b, "Cooldown numbers", "Counts down the seconds left on every slot that is on cooldown. Turn it off if another addon already draws them.", "cooldownNumbers")
		Check(b, "Glow when a spell procs", "A button glows while the game says its spell has procced, and while an ability such as Overpower or Riposte has come free for a moment.", "procGlow")
		Check(b, "Page selector on the bar", "The small plate under the RT + LT bar (or over the Main bar) that shows the page and turns it. Off, the page is still turned by a button with that job.", "showPager")
		Check(b, "Page selector on top of the bar", "Puts the page selector over the Main bar instead of under the RT + LT bar.", "pagerTop")
		Check(b, "Interact shows what it would do", "A button with the job Interact shows what it would do right now: the attack's icon, or the game's picture of the thing in reach (loot, someone to talk to, an object to use).", "interactCue")
		Check(b, "Party buttons go dark with nobody there", "A button that targets a party member is dark while that place in the party is empty, like a spell that cannot be cast.", "partyDark")
		Check(b, "Form buttons light up", "A button that changes to a stance or form is lit while you are in it, and dark while you cannot change to it.", "formLit")
	end },
	{ key = "buttons", label = "Controller buttons", tip = "Which button of your controller is each of the bars' eight buttons. For this profile.", rows = function(b, page)
		b.info("The bars' eight buttons are the D-pad and the four face buttons to start. Any of them can be another button of the controller: a paddle, a bumper, a stick click. A button taken by another of the eight swaps with it.")
		for index = 1, 8 do
			b.value({ id = "key" .. index, label = "Bar " .. Layout.GetIndexName(index),
				tip = "The controller button that presses this button of the bars. A chooses another.",
				text = function() return Layout.GetKeyName(ns.db.keys[index]) end,
				verb = "Choose", onA = function() OpenBarKeyPicker(page, index) end })
		end
		b.button({ id = "keysDefault", label = "Back to the D-pad and the face buttons", tip = "Each of the eight back on the button it started on.", func = function()
			if not NotInCombat("The bars' buttons") then return end
			ns.db.keys = { "PADDLEFT", "PADDUP", "PADDRIGHT", "PADDDOWN", "PAD3", "PAD4", "PAD2", "PAD1" }
			ns.RequestRefresh()
			ns.Options:Sync()
		end })
	end },
	{ key = "mouse", label = "Mouse", tip = "A mouse pointer the right stick steers, for the windows that want one, and what the buttons do while it is out.", rows = function(b)
		b.info(O.MouseNote)
		Check(b, "Mouse mode", O.MouseModeTip, "mouseMode", ns.SetMouseMode)
		Check(b, "The game may bring the pointer out", "The game brings its stick pointer out by itself: to aim a spell cast on the ground, and when a window opens (with Mouse mode on, only if the setting below is on too). Turn this off to stop both while Gamepad Unlocked is active.", "gamePointer")
		Check(b, "Windows and the Esc key bring the pointer out", "For when Mouse mode is on. The game has one rule for both: where a window that opens brings the pointer out, Esc does too, and no longer opens the game menu; neither does the Game menu job. Off, Esc opens the game menu and the pointer is left to your own button.", "windowPointer")
		Slider(b, "Pointer speed", "How fast the right stick moves the pointer. 100% is the game's own speed.", "cursorSpeed", 0.5, 3, 0.25)
		Choice(b, { id = "clickLeft", label = "Left click", tip = "The left mouse button while the pointer is out. Pick a button you can hold while your right thumb steers, such as a stick click or a bumper, to drag spells and items.",
			choices = O.ClickChoices, get = function() return ns.db.clickLeft end, set = function(v) O.SetClick(1, v) end })
		Choice(b, { id = "clickRight", label = "Right click", tip = "The right mouse button while the pointer is out.",
			choices = O.ClickChoices, get = function() return ns.db.clickRight end, set = function(v) O.SetClick(2, v) end })
		Check(b, "The triggers are the mouse wheel", "While the pointer is out, the left trigger turns the mouse wheel up and the right one down. Hold one to keep turning.", "mouseScroll")
	end },
	{ key = "help", label = "Help", tip = "For when something does not work as it should, and the tips shown once.", rows = function(b)
		b.info("While it is on, Gamepad Unlocked changes a few of the game's own settings (controller input, the Interact key, targeting; see General) and puts your own values back when you log out or switch it off.")
		b.button({ id = "status", label = "Print what Gamepad Unlocked sees", tip = "Writes in the chat what Gamepad Unlocked sees: the page, the profile, the bindings, the wheels. For bug reports.", func = function()
			SlashCmdList.GAMEPADUNLOCKED("status")
		end })
		b.button({ id = "trace", label = function() return ns.Trace.active and "Stop recording and show it" or "Record a cooldown trace" end,
			tip = "For when the bar and the game disagree about a cooldown: records for twenty seconds what the game reports while you use an ability on the bar, then shows it in a box you can copy from. This window closes so you can play.",
			func = function()
				local starting = not ns.Trace.active
				ns.Trace:Toggle()
				if starting and C:IsOpen() then C:Toggle() end
			end })
		b.button({ id = "tips", label = "Show the tips again", tip = "The tips shown once (the introduction, the first time the mouse pointer comes out, the notes about forms) are shown again the next time they apply. The introduction at your next login.", func = function()
			ns.db.introShown, ns.db.mouseHintShown, ns.db.formNotes = false, false, {}
			C:Toast("The tips are shown again the next time they apply.")
		end })
	end },
} })

---------------------------------------------------------------------------
-- The Wheels tab: how every wheel works, then a section for each
---------------------------------------------------------------------------
-- What the picker offers a wheel's slot: its jobs, the spellbook, the bags, the macros. Ported
-- from Easy Controller's lists for its own wheels (Mapping.lua, Catalog).
local function JobEntries(wheel, index)
	local entries = {}
	for _, choice in ipairs(ns.Wheel:Choices(wheel, index)) do
		if choice[1] == "none" or choice[1]:find("^cmd:") then
			entries[#entries + 1] = { action = choice[1], name = choice[2], icon = IconFor(choice[1]) }
		end
	end
	return entries
end

local function SpellEntries()
	local list = {}
	local book = C_SpellBook
	if not (book and book.GetNumSpellBookSkillLines) then return list end
	local bank = Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
	local spellType = Enum.SpellBookItemType and Enum.SpellBookItemType.Spell
	for line = 1, book.GetNumSpellBookSkillLines() do
		local info = book.GetSpellBookSkillLineInfo(line)
		if info and not info.shouldHide then
			local first = true
			for i = info.itemIndexOffset + 1, info.itemIndexOffset + info.numSpellBookItems do
				local item = book.GetSpellBookItemInfo(i, bank)
				if item and item.spellID and not item.isPassive and not item.isOffSpec and (not spellType or item.itemType == spellType) then
					if first then
						list[#list + 1] = { header = info.name }
						first = false
					end
					list[#list + 1] = { action = "spell:" .. item.spellID, icon = item.iconID, name = item.name, sub = item.subName ~= "" and item.subName or nil }
				end
			end
		end
	end
	return list
end

local function ItemEntries()
	local list, seen = {}, {}
	if not C_Container then return list end
	for bag = 0, NUM_BAG_SLOTS or 4 do
		for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
			local id = C_Container.GetContainerItemID(bag, slot)
			if id and not seen[id] and (not C_Item.GetItemSpell or C_Item.GetItemSpell(id)) then
				seen[id] = true
				list[#list + 1] = { action = "item:" .. id, name = C_Item.GetItemNameByID(id) or ("Item " .. id), icon = C_Item.GetItemIconByID(id) }
			end
		end
	end
	return list
end

local function MacroEntries()
	local list = {}
	if not GetNumMacros then return list end
	local account, character = GetNumMacros()
	local perAccount = MAX_ACCOUNT_MACROS or 120
	local function Add(i)
		local name, icon = GetMacroInfo(i)
		if name then list[#list + 1] = { action = "macro:" .. name, name = name, icon = icon } end
	end
	for i = 1, account or 0 do Add(i) end
	for i = perAccount + 1, perAccount + (character or 0) do Add(i) end
	return list
end

local function OpenSlotPicker(page, wheel, index)
	page:OpenPicker({
		kicker = ns.Wheel:GetName(wheel), title = ns.Wheel:GetSlotName(wheel, index),
		lists = {
			{ label = "Jobs", entries = function() return JobEntries(wheel, index) end },
			{ label = "Spells", entries = SpellEntries },
			{ label = "Items", entries = ItemEntries },
			{ label = "Macros", entries = MacroEntries },
		},
		current = ns.Wheel:GetRole(wheel, index),
		onChoose = function(entry)
			if not NotInCombat("A wheel") then return end
			ns.Wheel:SetRole(wheel, index, entry.action)
			page:ClosePicker()
		end,
	})
end

-- The wheel the Wheels section is about (Wheel < name >)
local wheelViewed = 1

C:AddTab({ key = "wheels", label = "Wheels", sections = {
	{ key = "wheels", label = "Wheels", tip = "Rings of slots, each brought up by a button of its own, in a fight too. Hold the button, tilt the stick towards a slot and let go. This profile's own.", rows = function(b, page)
		local W = ns.Wheel
		local count = W:GetCount()
		if wheelViewed > count then wheelViewed = math.max(count, 1) end
		local wheel = count > 0 and wheelViewed or nil
		b.info(("This profile has %d wheel%s. Give a button the job \"Wheel 1\", \"Wheel 2\"... on the Mappings tab. A slot takes a spell, item or macro, or a job a wheel can do: targeting, the party, grouping up, loot rolls, the page. Interact, Jump and the like cannot: the game lets no addon run those from a button."):format(count, count == 1 and "" or "s"))
		-- Wheel < name >: which wheel the lines below are about
		b.choice({ id = "wheel", label = "Wheel", disabled = count == 0,
			tip = "Left and Right go through this profile's wheels; the lines below are about the one chosen.",
			text = function() return wheel and ("%d: %s"):format(wheel, W:GetName(wheel)) or "None" end,
			step = function(delta)
				if count > 0 then wheelViewed = (wheelViewed - 1 + delta) % count + 1 end
			end })
		if wheel then
			b.value({ id = "name", label = "Name", tip = "What this wheel is called, in the job lists and above the ring.",
				text = function() return ns.db.wheels[wheel] and ns.db.wheels[wheel].name or "(none)" end,
				verb = "Rename", onA = function()
					C:AskText({ kicker = "Name of wheel " .. wheel, title = "Wheel " .. wheel,
						text = ns.db.wheels[wheel] and ns.db.wheels[wheel].name or "", maxLetters = 40,
						onDone = function(text)
							ns.Wheel:SetName(wheel, text)
						end })
				end })
			b.choice({ id = "size", label = "Slots",
				tip = ("How many slots the wheel has, 1 to %d: the circle is cut into that many equal parts, the first at the top. A slot taken away keeps what it held, in case it comes back."):format(W.MAX_SLOTS),
				text = function() return tostring(W:GetSize(wheel)) end,
				step = function(delta)
					if NotInCombat("A wheel") then W:SetSize(wheel, W:GetSize(wheel) + delta) end
				end })
			for index = 1, W:GetSize(wheel) do
				b.value({ id = "slot" .. index, indent = true, label = W:GetDirection(wheel, index),
					tip = "What this slot does: a job, a spell, an item or a macro. Spells are cast by name, at their highest rank.",
					text = function() return W:GetSlotLabel(wheel, index) end,
					icon = function() return W:GetPicture(wheel, index) end,
					verb = "Choose", onA = function() OpenSlotPicker(page, wheel, index) end,
					onX = function()
						if NotInCombat("A wheel") then W:SetRole(wheel, index, "none") end
					end, xVerb = "Empty" })
			end
			b.button({ id = "removeWheel", label = "Remove this wheel", danger = true, armedLabel = "Press A again to remove it",
				tip = "Removes the wheel and what its slots hold. The wheels after it move up, and the buttons that brought them up still do; a button that brought this one up has no job any more.",
				func = function()
					if not NotInCombat("A wheel") then return end
					W:Remove(wheel)
					ns.Options:Sync()
				end })
		end
		b.button({ id = "addWheel", label = "Add a wheel", disabled = count >= Layout.MAX_WHEELS,
			tip = count >= Layout.MAX_WHEELS and ("This profile has as many wheels as there can be: %d."):format(Layout.MAX_WHEELS) or "A new, empty wheel after the last, with eight slots.",
			func = function()
				if not NotInCombat("A wheel") then return end
				local new = W:Add()
				if new then wheelViewed = new end
				ns.Options:Sync()
			end })
	end },
	{ key = "using", label = "How they are used", tip = "Which stick picks a slot, and when the slot is used. For every wheel.", rows = function(b)
		Choice(b, { id = "wheelStick", label = "Picked with", tip = "The stick that picks a slot. While a wheel is up that stick neither moves you nor turns the camera.",
			choices = ns.Wheel.STICKS, get = function() return ns.db.wheelStick end, set = function(v) O.Set("wheelStick", v) end })
		Choice(b, { id = "wheelFire", label = "Slot is used", tip = "When I let go of the button: hold it, tilt, let go. When I press the button again: press it once to bring the wheel up, tilt, press again. Either way, with the stick at rest nothing is used.",
			choices = { { "release", "On release" }, { "press", "On next press" } }, get = function() return ns.db.wheelFire end, set = function(v) O.Set("wheelFire", v) end })
	end },
} })

---------------------------------------------------------------------------
-- The Chat tab
---------------------------------------------------------------------------
local function ChatSettings() return ns.Chat.db.settings end

local function ChatCheck(b, label, tip, get, set)
	return b.check({ label = label, tip = tip, get = get, set = function(value)
		set(value)
		O.RedrawKeyboard()
	end })
end

local function ChatSetting(b, label, tip, key)
	return ChatCheck(b, label, tip, function() return ChatSettings()[key] end, function(value) ChatSettings()[key] = value end)
end

C:AddTab({ key = "chat", label = "Chat", sections = {
	{ key = "keyboard", label = "The keyboard", tip = "A keyboard for the chat, worked with the controller. Give a button the job \"Chat keyboard\". Not in a fight.", rows = function(b)
		ChatCheck(b, "Chat keyboard", "The keyboard for the chat. Off, the chat opens without it; the quick phrases stay.",
			function() return ChatSettings().modules.keyboard end, O.SetKeyboard)
		ChatSetting(b, "Open with the chat", "The keyboard comes up whenever the chat is opened. Off, only the Chat keyboard job brings it up.", "autoOpen")
		Choice(b, { id = "kbLayout", label = "Key layout", tip = "How the keyboard's keys are laid out.",
			choices = O.KEYBOARD_LAYOUTS, get = function() return ChatSettings().kbLayout end,
			set = function(v) ChatSettings().kbLayout = v; O.RedrawKeyboard() end })
		Choice(b, { id = "language", label = "Words", tip = "The language of the words suggested above the keyboard, and of the accented letters on its 123 layer.",
			choices = O.KeyboardLanguages, get = function() return ns.Chat:GetLanguage().key end, set = function(v) ns.Chat:SetLanguage(v) end })
		ChatSetting(b, "Learn the words I use", "Every message you send teaches the suggestions your words. They are kept on this computer. /gpu keyboard forget empties them.", "learn")
		ChatSetting(b, "Come back to the last channel", "The keyboard opens on the channel you wrote on last. Off, it opens on the chat's own channel.", "stickyChannel")
		ChatSetting(b, "Buttons for the mouse", "A row of buttons under the keys for a mouse or a touch screen.", "showActions")
		ChatCheck(b, "Keep the keyboard where it is", "Off, the keyboard shows a grip to drag it by.",
			function() return ChatSettings().locked end, function(value) ChatSettings().locked = value end)
		b.slider({ id = "kbScale", label = "Keyboard size", tip = "How big the chat keyboard is.", min = 0.4, max = 2, stepSize = 0.05,
			fmt = function(v) return ("%d%%"):format(v * 100 + 0.5) end,
			get = function() return ChatSettings().scale or 1 end,
			set = function(v)
				ChatSettings().scale = math.floor(v / 0.05 + 0.5) * 0.05
				if ns.Chat.frame then ns.Chat:RestorePosition() end
			end })
		b.button({ id = "kbReset", label = "Put the keyboard back", tip = "Back beside the chat window, at its own size.", func = function()
			ns.Chat.db.pos = nil
			ChatSettings().scale = 1
			if ns.Chat.frame then ns.Chat:RestorePosition() end
			C:Toast("The keyboard is back beside the chat window, at its own size.")
		end })
		b.button({ id = "kbForget", label = "Forget the words it learned", danger = true, armedLabel = "Press A again to forget them",
			tip = "The keyboard suggests the words you use most. This forgets the ones it learned from you.", func = function()
				ns.Chat.Predict:Forget()
				C:Toast("The words the keyboard learned from you are forgotten.")
			end })
	end },
	{ key = "phrases", label = "Quick phrases", tip = "A window of ready-made phrases sent in one press. Give a button the job \"Quick phrases\".", rows = function(b)
		ChatSetting(b, "Bubble in the keyboard", "A bubble at the end of the keyboard's suggestions opens the quick phrases.", "phrasesChip")
		b.button({ id = "openPhrases", label = "Open the quick phrases", tip = "Closes this window and opens the quick phrases.", func = function()
			C:Close()
			ns.Chat.Phrases:Toggle()
		end })
		b.button({ id = "resetPhrases", label = "Default phrases", danger = true, armedLabel = "Press A again to reset", tip = "Puts the phrases and their rows back as they came. Yours are lost.", func = function()
			ns.Chat.Phrases:Reset()
			C:Toast("The quick phrases are the default ones again.")
		end })
	end },
} })

-- Options.lua, loaded before this file, has made its internals
O = ns.Options.internal
