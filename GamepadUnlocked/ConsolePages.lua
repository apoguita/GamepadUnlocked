local _, ns = ...
local Layout = ns.Layout
local C = ns.Console

-- The tabs of the settings window (Console.lua) and what is in them: every setting of the pages in
-- the game's Options window (Options.lua), worked with the controller. A setting changed here is
-- changed through the same functions those pages use (Options.internal), so the two never differ.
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

-- A list for the picker from menu choices ({ value, label }): one list, the current one marked
local function ChoiceList(choices)
	local entries = {}
	for _, choice in ipairs(choices) do
		entries[#entries + 1] = { action = choice[1], name = choice[2], icon = IconFor(choice[1]) }
	end
	return entries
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

-- A tick for a setting of ns.db (or the bar's profile): `store` for one that takes more than being
-- written down
local function Check(b, label, tip, key, store)
	return b.check({ id = key, label = label, tip = tip,
		get = function() return ns.GetSettingStore(key)[key] end,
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

---------------------------------------------------------------------------
-- The Bar tab
---------------------------------------------------------------------------
local editingSet = Layout.SET_NONE

local function EditingLayer()
	if editingSet <= 3 then return editingSet end
	return Layout.SET_NONE, editingSet
end

local function LayerChoices()
	local choices = { { Layout.SET_NONE, "Main" } }
	for set = 1, 3 do
		choices[#choices + 1] = { set, Layout.GetSetName(set) }
	end
	local header = ns.Bindings.header
	if header then
		for form = 1, Layout.NUM_FORM_COMMANDS do
			local spell = header:GetAttribute("fc-main-spell-" .. form)
			if spell then
				choices[#choices + 1] = { spell, "Main: " .. Layout.GetFormInfo(form) }
			end
		end
	end
	return choices
end

local function OpenRolePicker(page, index)
	local set, spell = EditingLayer()
	page:OpenPicker({
		kicker = LabelOf(LayerChoices, editingSet) .. " layout",
		title = Layout.GetButtonName(set, index),
		lists = { { label = "Jobs", entries = function() return ChoiceList(O.RoleChoices()) end } },
		current = Layout.GetRole(set, index, spell),
		onChoose = function(entry)
			if not NotInCombat("Buttons") then return end
			O.SetRole(set, index, entry.action, spell)
			page:ClosePicker()
		end,
	})
end

C:AddTab({ key = "bar", label = "Bar", sections = {
	{ key = "bar", label = "The bar", tip = "How the bar looks and where it is.", rows = function(b)
		Check(b, "Enable Gamepad Unlocked", "Shows the bar and binds the controller. Turn it off to hand every button back to your own key bindings.", "enabled")
		Check(b, "Lock position", "Turn it off to show a handle you can drag the bar with.", "locked")
		Slider(b, "Size", "Size of the whole bar.", "scale", 0.5, 2, 0.05)
		Slider(b, "Held set size", "How much the set you are holding grows.", "activeScale", 1, 1.5, 0.05)
		Slider(b, "Other sets", "How visible the sets you are not holding stay.", "inactiveAlpha", 0.3, 1, 0.05)
		Choice(b, { id = "labelStyle", label = "Button labels", tip = "Which names and symbols are printed on the buttons, and in this window's help bar.",
			choices = O.LABEL_STYLES, get = function() return ns.db.labelStyle end, set = function(v) O.Set("labelStyle", v) end })
		Check(b, "Cooldown numbers", "Counts down the seconds left on every slot that is on cooldown. Turn it off if another addon already draws them.", "cooldownNumbers")
		b.button({ id = "resetPosition", label = "Reset position", tip = "Puts the bar back where it started, at normal size.", func = function()
			ns.db.point = CopyTable(ns.DEFAULTS.point)
			O.Set("scale", ns.DEFAULTS.scale)
			C:Toast("The bar is back where it started.")
		end })
	end },
	{ key = "slots", label = "Pages and slots", tip = "Where the bar's abilities are kept, its three pages, and what changes with your stance or form.", rows = function(b)
		Choice(b, { id = "slotSource", label = "Stored in", tip = "Controller-bar slots are the ones Blizzard's Gamepad UI uses, separate from your action bars, so anything you set up there shows up here. Regular action bars uses the Left, Bottom Left, Bottom Right and Right bars instead.",
			choices = O.SLOT_SOURCES, get = function() return ns.GetBarProfile().slotSource end, set = function(v) O.Set("slotSource", v) end })
		Check(b, "Pages", O.PageTip("The bar has three pages, each with its own buttons, and the page can be turned: by the selector under the LT + RT set, or by any button you give that job. Turn it off to keep the bar on one page, the one picked under Page below."), "pages")
		Check(b, "Page selector on the bar", O.PageTip("The small plate under the LT + RT set that shows the page and turns it. Turn it off to take it off the bar: the page can still be turned by a button you gave that job."), "showPager")
		Choice(b, { id = "page", label = "Page", tip = O.PageTip("Which of the three controller-bar pages the bar shows. Each page has its own buttons."),
			choices = O.PAGES, get = function() return ns.GetBarProfile().page end, set = function(v) O.Set("page", v) end })
		b.header("Changes with your stance or form")
		b.info(function()
			if not Layout.HasStances() then
				return "This class has no stance or form that changes what it can cast, so nothing changes here."
			end
			local which = ""
			if Layout.GetPageCount() > 1 then
				which = ("The ticks below are for page %d, the one the bar is showing: turn the page to set up another. "):format(Layout.GetPage())
			end
			return which .. "Turn on the layouts that show different buttons in each stance or form. Main and two of the other three at most, over all the pages: that is all the game has room for. A layout ticked on two pages shows the same buttons in a stance on both. On this character: " .. Layout.DescribeStance() .. "."
		end)
		for _, entry in ipairs(Layout.STANCE_LAYOUTS) do
			b.check({ id = "stance-" .. entry[1], label = O.LayoutName(entry[3]), indent = true, tip = O.StanceTooltip,
				get = function() return Layout.GetStanceFlags()[entry[1]] and true or false end,
				set = function() O.ToggleStanceLayout(entry[1]) end })
		end
	end },
	{ key = "triggers", label = "Triggers", tip = "The two buttons that switch the bar's sets.", rows = function(b)
		Choice(b, { id = "modKey1", label = "Left trigger", tip = "Press to lock or unlock the left set. Press both triggers together to toggle the combined set.",
			choices = O.TRIGGER_KEYS, get = function() return ns.db.modKeys[1] end, set = function(v) O.SetIndexed("modKeys", 1, v) end })
		Choice(b, { id = "modKey2", label = "Right trigger", tip = "Press to lock or unlock the right set. Press both triggers together to toggle the combined set.",
			choices = O.TRIGGER_KEYS, get = function() return ns.db.modKeys[2] end, set = function(v) O.SetIndexed("modKeys", 2, v) end })
		Check(b, "Toggle layers", "On: press a trigger to lock its layer and press it again to unlock. Off: hold triggers to shift layers and release them to return to Main.", "toggleLayers")
	end },
	{ key = "jobs", label = "Button jobs", tip = "What each of the eight buttons does on a layout: an action slot, one of Gamepad Unlocked's jobs, or a game command.", rows = function(b, page)
		Choice(b, { id = "layout", label = "Layout", tip = "Choose a layer or a stance's Main layout to edit all eight buttons.",
			choices = LayerChoices, get = function() return editingSet end, set = function(v) editingSet = v end })
		for index = 1, 8 do
			b.value({ id = "role" .. index,
				label = function() return Layout.GetButtonName((EditingLayer()), index) end,
				tip = "What this button does on the layout above. The job is for the page the bar is showing: the other pages keep their own. Something else opens the game's Key Bindings and lets that binding take over on this layout.",
				text = function()
					local set, spell = EditingLayer()
					return O.LabelFor(O.RoleChoices(), Layout.GetRole(set, index, spell))
				end,
				icon = function()
					local set, spell = EditingLayer()
					return IconFor(Layout.GetRole(set, index, spell))
				end,
				verb = "Choose", onA = function() OpenRolePicker(page, index) end })
		end
	end },
	{ key = "spells", label = "Spells", tip = "How the bar's spells behave.", rows = function(b)
		Check(b, "Glow when a spell procs", "A button glows while the game says its spell has procced, and while an ability such as Overpower or Riposte has come free for a moment.", "procGlow")
		Check(b, "Keep spells at their newest rank", "When you learn a new rank of a spell, the copies on these slots are moved up to it, as the game does for the regular action bars. A lower rank you put on a slot yourself is left alone.", "keepRanks")
	end },
	{ key = "controller", label = "Controller", tip = "How the game reads the controller while Gamepad Unlocked is on.", rows = function(b)
		Check(b, "Turn on controller input", "Sets GamePadEnable while Gamepad Unlocked is active so the game reads your controller. This is not Gamepad UI mode. Turn it off if a tool such as Steam Input already turns your controller into key presses.", "manageGamepad")
		Check(b, "Interact finds things by itself", "The Interact command picks the nearest corpse to loot, person to talk to or object to use, as in Gamepad UI mode.", "softInteract")
		Check(b, "Gamepad UI interact reach", "Uses the wider arc and 20 yard range that Gamepad UI mode uses for Interact.", "interactReach")
		Check(b, "Gamepad UI enemy targeting", "Narrows the enemy the game picks for you to the ones in front of you, as Gamepad UI mode does (SoftTargetEnemyArc 1; your own value is put back when Gamepad Unlocked is switched off).", "frontTargeting")
		Check(b, "Controller in quest and flight windows", "While you talk to a quest giver or a flight master, the D-pad moves a highlight over what can be pressed, A presses it and B closes the window. Not in a fight.", "menuNav")
		Check(b, "Minimap button", "A button on the edge of the minimap that opens this window. Without it, open it with /gpu or give a button the job \"Gamepad Unlocked settings\".", "minimapIcon", function(value)
			ns.Minimap:SetShown(value)
		end)
	end },
} })

---------------------------------------------------------------------------
-- The Buttons tab: the other buttons, and buttons pressed together
---------------------------------------------------------------------------
local function KeyRow(b, page, key, indent)
	local own = O.OwnUse(key)
	b.value({ id = "key-" .. key, indent = indent,
		label = O.KeyName(key),
		disabled = own ~= nil,
		tip = function()
			if own then
				return ("%s is %s, so a job here would never be reached. Held together with another button it can have one: the Combinations section."):format(Layout.GetKeyName(key), own)
			end
			local text = "What this button does. It is a normal key binding, so it shows in the game's Key Bindings screen too and stays when Gamepad Unlocked is off."
			if Layout.IsChord(key) then
				text = ("What these buttons do when they are pressed together. The game spells the combination %s."):format(key)
			end
			local modifier = O.StandIn(key)
			if modifier then
				text = text .. (" Right now the game uses it as a stand-in for the %s key; give it a job and Gamepad Unlocked makes it a plain button while it is active."):format(modifier)
			end
			return text
		end,
		text = function()
			if own then return own end
			return O.LabelFor(O.JobChoices(key), GetBindingAction(key))
		end,
		icon = function() return not own and IconFor(GetBindingAction(key)) or nil end,
		verb = "Choose",
		onA = function()
			page:OpenPicker({
				kicker = "Give a job", title = O.KeyName(key),
				lists = { { label = "Jobs", entries = function() return ChoiceList(O.JobChoices(key)) end } },
				current = GetBindingAction(key),
				onChoose = function(entry)
					if O.Bind(key, entry.action) then
						C:Toast(O.KeyName(key) .. ": " .. entry.name)
					end
					page:ClosePicker()
				end,
			})
		end })
end

C:AddTab({ key = "buttons", label = "Buttons", sections = {
	{ key = "other", label = "Other buttons", tip = "Gamepad Unlocked uses the D-pad, the four face buttons and the two triggers. Every other button is an ordinary button: give each one a job here. The jobs are the same for all your characters.", rows = function(b, page)
		b.info("Bumpers, stick clicks, Start, Back and paddles. A job picked here is a normal key binding.")
		for _, key in ipairs(Layout.OTHER_KEYS) do
			KeyRow(b, page, key)
		end
	end },
	{ key = "extra", label = "More buttons", tip = "Any other button or key of your controller or keyboard, added by pressing it.", rows = function(b, page)
		b.button({ id = "addKey", label = "Add a button...", tip = "Press a controller button or a keyboard key to add it to the list, then give it a job.", verb = "Press it", func = function()
			if not NotInCombat("Key bindings") then return end
			C:CaptureKey("Press the button or key you want to give a job.", function(key)
				for _, ordinary in ipairs(Layout.OTHER_KEYS) do
					if ordinary == key then
						C:Toast(Layout.GetKeyName(key) .. " is already in Other buttons.", true)
						return
					end
				end
				local keys = ns.db.extraKeys
				for _, known in ipairs(keys) do
					if known == key then return end
				end
				keys[#keys + 1] = key
				O.RecordKeys()
				C:Toast(O.KeyName(key) .. " added: give it a job.")
			end)
		end })
		for _, key in ipairs(ns.db.extraKeys) do
			KeyRow(b, page, key)
		end
	end },
	{ key = "combos", label = "Combinations", tip = "Two or three buttons pressed together can have a job of their own: LB + D-pad Up, or LB + RB + D-pad Right. One button is held and the other pressed. The game does this by letting a button stand in for Ctrl, Alt or Shift.", rows = function(b, page)
		b.header("Buttons to hold")
		for _, modifier in ipairs(O.HOLD_MODIFIERS) do
			Choice(b, { id = "hold-" .. modifier, label = "Hold as " .. modifier,
				tip = "The button that counts as the " .. modifier .. " key while it is held. A button held this way has no job of its own, and the buttons Gamepad Unlocked uses itself cannot be held.",
				choices = function() return O.HoldChoices(modifier) end,
				get = function() return ns.CVars:GetCombinationButton(modifier) or "none" end,
				set = function(v) O.SetHold(modifier, v) end })
		end
		b.header("Combinations")
		b.button({ id = "findCombo", label = "Find a combination...", tip = "Hold the first button and press the second. The combination appears below, to give it a job. It can end in any button, Gamepad Unlocked's D-pad and face buttons included.", verb = "Press it", func = function()
			if not NotInCombat("Key bindings") then return end
			local held = O.HeldNames()
			C:CaptureKey(held and ("Hold %s and press another button."):format(held) or "Hold the first button and press the second.", function(key)
				if not Layout.IsChord(key) then
					C:Toast(("That was %s on its own. %s"):format(Layout.GetKeyName(key),
						held and ("Hold %s and press another button with it."):format(held) or "Pick a button to hold first."), true)
					return
				elseif not Layout.IsPadChord(key) then
					C:Toast("That one ends in a keyboard key: the game's Key Bindings screen takes those.", true)
					return
				end
				ns.Options.caughtCombo = key
				ns.Options:Sync()
			end)
		end })
		local combos = O.Combos()
		if #combos == 0 then
			b.info("No combination has a job yet.")
		end
		for _, key in ipairs(combos) do
			KeyRow(b, page, key, true)
		end
	end },
} })

---------------------------------------------------------------------------
-- The Mouse tab
---------------------------------------------------------------------------
C:AddTab({ key = "mouse", label = "Mouse", sections = {
	{ key = "pointer", label = "The pointer", tip = "A mouse pointer the right stick steers, for the windows that want one.", rows = function(b)
		b.info(O.MouseNote)
		Check(b, "Mouse mode", O.MouseModeTip, "mouseMode", ns.SetMouseMode)
		Check(b, "The game may bring the pointer out", "The game brings its stick pointer out by itself: when a window opens, and to aim a spell cast on the ground. Turn this off to stop that while Gamepad Unlocked is active.", "gamePointer")
	end },
	{ key = "clicks", label = "While it is out", tip = "What the buttons do while the pointer is out.", rows = function(b)
		Check(b, "The triggers are the mouse wheel", "While the pointer is out, the left trigger turns the mouse wheel up and the right one down. Hold one to keep turning.", "mouseScroll")
		Choice(b, { id = "clickLeft", label = "Left click", tip = "The left mouse button while the pointer is out. Pick a button you can hold while your right thumb steers, such as a stick click or a bumper, to drag spells and items.",
			choices = O.ClickChoices, get = function() return ns.db.clickLeft end, set = function(v) O.SetClick(1, v) end })
		Choice(b, { id = "clickRight", label = "Right click", tip = "The right mouse button while the pointer is out.",
			choices = O.ClickChoices, get = function() return ns.db.clickRight end, set = function(v) O.SetClick(2, v) end })
		Slider(b, "Pointer speed", "How fast the right stick moves the pointer. 100% is the game's own speed.", "cursorSpeed", 0.5, 3, 0.25)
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
		kicker = ns.Wheel:GetName(wheel), title = ns.Wheel:GetSlotName(index),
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

local function WheelSection(wheel)
	return { key = "wheel" .. wheel, label = function() return ns.Wheel:GetName(wheel) end,
		tip = function()
			local job = Layout.WHEEL_JOBS[wheel][1]
			local key = GetBindingKey(ns.Bindings.WHEEL_COMMANDS[job])
			return ("Its eight slots, clockwise from the top. Give a button the job \"%s\" to bring it up%s."):format(Layout.WHEEL_JOBS[wheel][2],
				key and (": it is on " .. O.KeyName(key) .. " now") or "")
		end,
		rows = function(b, page)
			b.value({ id = "name", label = "Name", tip = "What this wheel is called, in the job lists and above the ring.",
				text = function() return ns.db.wheels[wheel] and ns.db.wheels[wheel].name or "(none)" end,
				verb = "Rename", onA = function()
					C:AskText({ kicker = "Name of wheel " .. wheel, title = "Wheel " .. wheel,
						text = ns.db.wheels[wheel] and ns.db.wheels[wheel].name or "", maxLetters = 40,
						onDone = function(text)
							ns.Wheel:SetName(wheel, text)
						end })
				end })
			b.header("Slots")
			for index = 1, ns.Wheel.NUM_SLOTS do
				b.value({ id = "slot" .. index, indent = true, label = ns.Wheel.DIRECTIONS[index],
					tip = "What this slot does: a job, a spell, an item or a macro. Spells are cast by name, at their highest rank.",
					text = function() return ns.Wheel:GetSlotLabel(wheel, index) end,
					icon = function() return ns.Wheel:GetPicture(wheel, index) end,
					verb = "Choose", onA = function() OpenSlotPicker(page, wheel, index) end,
					onX = function()
						if NotInCombat("A wheel") then ns.Wheel:SetRole(wheel, index, "none") end
					end, xVerb = "Empty" })
			end
		end }
end

do
	local sections = {
		{ key = "every", label = "Every wheel", tip = "Rings of eight slots, each brought up by a button of its own, in a fight too. Hold the button, tilt the stick towards a slot and let go.", rows = function(b)
			b.info(("Up to %d wheels. Give a button the job \"Wheel 1\", \"Wheel 2\"... in Bar > Button jobs or Buttons. A slot takes a spell, item or macro, or a job a wheel can do: targeting, the party, grouping up, loot rolls, the page. Interact, Jump and the like cannot: the game lets no addon run those from a button."):format(Layout.NUM_WHEELS))
			Choice(b, { id = "wheelStick", label = "Picked with", tip = "The stick that picks a slot. While a wheel is up that stick neither moves you nor turns the camera.",
				choices = ns.Wheel.STICKS, get = function() return ns.db.wheelStick end, set = function(v) O.Set("wheelStick", v) end })
			Choice(b, { id = "wheelFire", label = "Slot is used", tip = "When I let go of the button: hold it, tilt, let go. When I press the button again: press it once to bring the wheel up, tilt, press again. Either way, with the stick at rest nothing is used.",
				choices = { { "release", "On release" }, { "press", "On next press" } }, get = function() return ns.db.wheelFire end, set = function(v) O.Set("wheelFire", v) end })
		end },
	}
	for wheel = 1, Layout.NUM_WHEELS do
		sections[#sections + 1] = WheelSection(wheel)
	end
	C:AddTab({ key = "wheels", label = "Wheels", sections = sections })
end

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
