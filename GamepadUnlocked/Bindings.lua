local _, ns = ...
local Layout = ns.Layout

-- Turns controller presses into button clicks, and decides which slot each button shows.
--
-- The eight keys of the grid (D-pad and face buttons) are bound to the bar the two modifiers
-- select, on the page being shown, in the stance the character is in; the buttons outside the
-- grid to their jobs for that page and stance. All of that has to change in the middle of a
-- fight, so the binding is done by a secure header in the restricted environment; this file's
-- normal Lua only hands it its settings, out of combat.
--
-- The same header points every button at its slot, for the same reason: the page can be turned
-- and the stance can change in a fight, and only secure code may give a button another action then.
local Bindings = {}
ns.Bindings = Bindings

-- Restricted snippet, self = header. Binds every key for the bar that is selected, on the page
-- shown (fc-page), in the stance the character is in (state-fc-form), and highlights the bar.
--   fc-key-<i>                       the eight keys of the grid
--   fc-off-<page>-<set>              set when that bar is off on that page: its keys do nothing
--   fc-ver-<page>-<set>-<form>       set when the bar has a version for that form
--   fc-kind-<id>-<i>, fc-target-<id>-<i>
--                                    what button i does, where id is <page>-<set>, or
--                                    <page>-<set>-<form> for a version: "click" (press that
--                                    button), "cmd" (run a game command) or nil (the key's own
--                                    game binding)
--   fc-extras                        how many buttons outside the grid there are
--   fc-xkey-<n>, fc-xpage-<n>, fc-xform-<n>
--                                    each one's key, and whether it has a job per page and per
--                                    stance
--   fc-xkind-<n>-<page>-<form>, fc-xtarget-...
--                                    its job there (page and form 0 when it has none per page or
--                                    per stance; a stance with nothing of its own goes by form 0)
--
-- Mouse mode (Mouse.lua) rides on the same snippet. While fc-mouse is set the two click buttons
-- are bound to the commands the real mouse buttons run, so they click the world as well, and
-- the two bar modifiers are the mouse wheel when fc-scroll says so:
--   fc-click-<side>      the button, or nil when that click is left to the game
--   fc-clickcmd-<side>   the command
--   fc-clickfree-<side>  set when no other loop here binds that button: put away, it is let go
--
-- A window that takes the controller in a fight (the chat keyboard, the quick phrases:
-- Bindings:SetOverlay) lies over all of that while fc-overlay names it:
--   fc-ov-<name>-count, fc-ov-<name>-key-<n>, fc-ov-<name>-target-<n>
--   fc-ov-<name>-off     set while that window is switched off: its button opens nothing
--   fc-ov-last           the one bound last time, whose keys are let go when it closes
--
-- With a wand equipped, a button that is Interact shoots while an enemy is what it would act on
-- (state-fc-wand, see WAND_CONDITION). The buttons that are Interact right now are noted, so that
-- only they are bound again when that changes:
--   fc-interacts, fc-interact-<n>    how many, and each one's key
local APPLY = [=[
	local set = self:GetAttribute("fc-locked-set") or 0
	if not self:GetAttribute("fc-toggle-layers") then
		local left, right = self:GetAttribute("fc-l"), self:GetAttribute("fc-r")
		set = (left and 1 or 0) + (right and 2 or 0)
	end

	if self:GetAttribute("fc-enabled") then
		-- The keys of a window that has closed are let go first: what the bar binds below takes them
		-- back
		local last, overlay = self:GetAttribute("fc-ov-last"), self:GetAttribute("fc-overlay")
		if last and last ~= overlay then
			for n = 1, self:GetAttribute("fc-ov-" .. last .. "-count") or 0 do
				self:ClearBinding(self:GetAttribute("fc-ov-" .. last .. "-key-" .. n))
			end
		end
		self:SetAttribute("fc-ov-last", overlay)

		local page = self:GetAttribute("fc-page") or 1
		local form = tonumber(self:GetAttribute("state-fc-form")) or 0
		local mouse = self:GetAttribute("fc-mouse")
		local scroll = mouse and self:GetAttribute("fc-scroll")
		local clickLeft, clickRight
		if mouse then
			clickLeft, clickRight = self:GetAttribute("fc-click-1"), self:GetAttribute("fc-click-2")
		end

		local id = page .. "-" .. set
		if form > 0 and self:GetAttribute("fc-ver-" .. id .. "-" .. form) then
			id = id .. "-" .. form
		end
		local off = self:GetAttribute("fc-off-" .. page .. "-" .. set)
		local interacts = 0
		for i = 1, 8 do
			local key = self:GetAttribute("fc-key-" .. i)
			local kind, target = "click", "GamepadUnlockedNoAction"
			if not off then
				kind = self:GetAttribute("fc-kind-" .. id .. "-" .. i)
				target = self:GetAttribute("fc-target-" .. id .. "-" .. i)
			end
			if key == clickLeft or key == clickRight then
				kind = nil
			end
			if kind == "click" then
				self:SetBindingClick(true, key, target, "LeftButton")
			elseif kind == "cmd" then
				self:SetBinding(true, key, target)
				if target == "INTERACTTARGET" then
					interacts = interacts + 1
					self:SetAttribute("fc-interact-" .. interacts, key)
				end
			elseif key ~= clickLeft and key ~= clickRight then
				self:ClearBinding(key)
			end
		end

		for n = 1, self:GetAttribute("fc-extras") or 0 do
			local key = self:GetAttribute("fc-xkey-" .. n)
			local p = self:GetAttribute("fc-xpage-" .. n) and page or 0
			local f = self:GetAttribute("fc-xform-" .. n) and form or 0
			local kind = self:GetAttribute("fc-xkind-" .. n .. "-" .. p .. "-" .. f)
			local target = self:GetAttribute("fc-xtarget-" .. n .. "-" .. p .. "-" .. f)
			if not kind and f > 0 then
				kind = self:GetAttribute("fc-xkind-" .. n .. "-" .. p .. "-0")
				target = self:GetAttribute("fc-xtarget-" .. n .. "-" .. p .. "-0")
			end
			if scroll and kind == "click" and target == "GamepadUnlockedTrigger1" then
				target = "GamepadUnlockedScroll1"
			elseif scroll and kind == "click" and target == "GamepadUnlockedTrigger2" then
				target = "GamepadUnlockedScroll2"
			end
			if key == clickLeft or key == clickRight then
				kind = nil
			end
			if kind == "click" then
				self:SetBindingClick(true, key, target, "LeftButton")
			elseif kind == "cmd" then
				self:SetBinding(true, key, target)
				if target == "INTERACTTARGET" then
					interacts = interacts + 1
					self:SetAttribute("fc-interact-" .. interacts, key)
				end
			elseif key ~= clickLeft and key ~= clickRight then
				self:ClearBinding(key)
			end
		end
		self:SetAttribute("fc-interacts", interacts)
		self:RunAttribute("fc-wand")

		for side = 1, 2 do
			local key = self:GetAttribute("fc-click-" .. side)
			if key and mouse then
				self:SetBinding(true, key, self:GetAttribute("fc-clickcmd-" .. side))
			elseif key and self:GetAttribute("fc-clickfree-" .. side) then
				self:ClearBinding(key)
			end
		end

		if overlay then
			for n = 1, self:GetAttribute("fc-ov-" .. overlay .. "-count") or 0 do
				local key = self:GetAttribute("fc-ov-" .. overlay .. "-key-" .. n)
				self:SetBindingClick(true, key, self:GetAttribute("fc-ov-" .. overlay .. "-target-" .. n), "LeftButton")
			end
		end
	end

	local grown = self:GetAttribute("fc-scale-active")
	local faded = self:GetAttribute("fc-alpha-inactive")
	for id = 0, 3 do
		local frame = self:GetFrameRef("fc-set" .. id)
		if id == set then
			frame:SetScale(grown)
			frame:SetAlpha(1)
		else
			frame:SetScale(1)
			frame:SetAlpha(faded)
		end
	end

	self:SetAttribute("fc-set", set)
	self:CallMethod("GamepadUnlocked_OnSet", set)
]=]

-- The game's Interact command starts the melee attack on an enemy, which for a warlock, mage or
-- priest is their staff. With a wand equipped, the button shoots instead. No click can run the
-- Interact command, so the key itself goes over: to a secure button that shoots while Interact
-- would attack, and back to the game's command for everything else.
--
-- What a press would act on, in Interact's own order: the thing nearby (a corpse, a person, an
-- object) comes first and stays the game's; then the target, then an enemy nearby.
--   0  the game's Interact    1  shoot the target    2  target the enemy nearby and shoot it
local WAND_CONDITION = "[@softinteract,exists,dead] 0; [@softinteract,exists,noharm] 0; "
	.. "[@target,harm,nodead] 1; [@softinteract,harm,nodead] 2; 0"

-- Restricted snippet, self = header. Binds the buttons that are Interact by that answer. It runs
-- at the end of APPLY's jobs and when the answer changes, in a fight too. While a window has the
-- controller nothing is touched: APPLY runs again when it closes.
local WAND = [=[
	local wand = tonumber(self:GetAttribute("state-fc-wand")) or 0
	for n = 1, self:GetAttribute("fc-interacts") or 0 do
		local key = self:GetAttribute("fc-interact-" .. n)
		if wand > 0 then
			self:SetBindingClick(true, key, "GamepadUnlockedWand" .. wand, "LeftButton")
		else
			self:SetBinding(true, key, "INTERACTTARGET")
		end
	end
]=]
local WAND_ONSTATE = [=[
	if self:GetAttribute("fc-enabled") and not self:GetAttribute("fc-overlay") then
		self:RunAttribute("fc-wand")
	end
]=]

-- A press toggles its bar. For a two-modifier press, compare against the bar that was selected
-- before the first modifier, since that first press already selected a single bar.
local TRIGGER_ONCLICK = [=[
	local header = self:GetFrameRef("fc-header")
	local flag = self:GetAttribute("fc-flag")
	if not header:GetAttribute("fc-toggle-layers") then
		header:SetAttribute(flag, down and true or nil)
		header:RunAttribute("fc-apply")
		return
	end
	if not down then
		header:SetAttribute(flag, nil)
	elseif not header:GetAttribute(flag) then
		local previous = header:GetAttribute("fc-locked-set")
		header:SetAttribute(flag, true)
		local set = self:GetAttribute("fc-side")
		if header:GetAttribute("fc-l") and header:GetAttribute("fc-r") then
			set = 3
			previous = header:GetAttribute("fc-before-triggers")
		else
			header:SetAttribute("fc-before-triggers", previous)
		end
		header:SetAttribute("fc-locked-set", previous ~= set and set or nil)
		header:RunAttribute("fc-apply")
	end
]=]

local RELEASE_ONCLICK = [=[
	local header = self:GetFrameRef("fc-header")
	if down and header:GetAttribute("fc-enabled") and header:GetAttribute("fc-toggle-layers") then
		header:SetAttribute("fc-locked-set", nil)
		header:SetAttribute("fc-before-triggers", nil)
		header:RunAttribute("fc-apply")
	end
]=]

-- Restricted snippet, self = the mouse button. Like a modifier it is clicked on press and again
-- on release; only the press counts. It flips mouse mode on the header, which rebinds the click
-- buttons. Bringing the pointer out is ordinary code and follows in the button's PostClick.
-- With mouse mode switched off in the settings (fc-mouse-on, see TellMouseMode) a button still
-- bound to it does nothing.
local MOUSE_ONCLICK = [=[
	if not down then
		return
	end
	local header = self:GetFrameRef("fc-header")
	if not header:GetAttribute("fc-mouse-on") then
		return
	end
	if header:GetAttribute("fc-mouse") then
		header:SetAttribute("fc-mouse", nil)
	else
		header:SetAttribute("fc-mouse", 1)
	end
	header:RunAttribute("fc-apply")
]=]

-- Restricted snippet, self = header. Points every action button, and the key button over it, at
-- the slot it shows now: its slot on the page being shown, or its version's in the stance the
-- character is in. Hides a bar that is off on that page. It runs when the page changes, when the
-- stance does, and after Buttons:Assign has handed over new settings; the first two happen in the
-- middle of a fight.
--   fc-page, fc-pages        the page shown, and how many there are
--   state-fc-form            the form the character is in, 0 for none: kept by a state driver
--   fc-slot-<id>-<i>         a button's slot (id as in APPLY); none for one that has a job there
-- The pictures follow the "action" attribute by themselves (Buttons.lua).
local ASSIGN = [=[
	local page = self:GetAttribute("fc-page") or 1
	local form = tonumber(self:GetAttribute("state-fc-form")) or 0
	for set = 0, 3 do
		local frame = self:GetFrameRef("fc-set" .. set)
		if self:GetAttribute("fc-off-" .. page .. "-" .. set) then
			if frame:IsShown() then frame:Hide() end
		elseif not frame:IsShown() then
			frame:Show()
		end
		local id = page .. "-" .. set
		if form > 0 and self:GetAttribute("fc-ver-" .. id .. "-" .. form) then
			id = id .. "-" .. form
		end
		for i = 1, 8 do
			local slot = self:GetAttribute("fc-slot-" .. id .. "-" .. i)
			local button = self:GetFrameRef("fc-button-" .. set .. "-" .. i)
			if button:GetAttribute("action") ~= slot then
				button:SetAttribute("action", slot)
			end
			local key = self:GetFrameRef("fc-key-" .. set .. "-" .. i)
			if key:GetAttribute("action") ~= slot then
				key:SetAttribute("action", slot)
			end
			-- A button that is a slot here shows its action; one that has a job here shows the
			-- job's picture instead. Both change with the page and the stance.
			-- Each of the three is checked on its own: the job's button starts out shown, and was
			-- left over a slot's button that had been shown from the start.
			local role = self:GetFrameRef("fc-role-" .. set .. "-" .. i)
			if slot then
				if not button:IsShown() then button:Show() end
				if not key:IsShown() then key:Show() end
				if role:IsShown() then role:Hide() end
			else
				if button:IsShown() then button:Hide() end
				if key:IsShown() then key:Hide() end
				if not role:IsShown() then role:Show() end
			end
		end
	end
	self:SetAttribute("fc-shown-form", form)
	if self:GetAttribute("fc-enabled") then
		self:RunAttribute("fc-apply")
	end
	self:CallMethod("GamepadUnlocked_OnPage", page, form)
]=]

-- Restricted snippet, self = one of the two page buttons. Like the modifiers it is clicked on
-- press and again on release, by the mouse or by a key bound to it; only the press counts.
-- Past the last page comes the first again, as in the Gamepad UI.
local PAGE_ONCLICK = [=[
	if not down then
		return
	end
	local header = self:GetFrameRef("fc-header")
	local pages = header:GetAttribute("fc-pages") or 1
	if pages < 2 or not header:GetAttribute("fc-enabled") or header:GetAttribute("fc-held-page") then
		return
	end
	local page = (header:GetAttribute("fc-page") or 1) + self:GetAttribute("fc-step")
	if page > pages then
		page = 1
	elseif page < 1 then
		page = pages
	end
	header:SetAttribute("fc-page", page)
	header:RunAttribute("fc-assign")
]=]

-- Restricted snippet, self = a button that holds a page up (fc-hold: which). The last press wins;
-- letting go of either leaves the other's page up if that one is still held. A release with no
-- press before it (the bar was switched off and on in between) is passed over. With the last of
-- them let go the bar is back on the page it was on when the first went down. (From FreeControl
-- 1.10.9, by Sky Truax; before, it was always page 1.)
--   on the header:  fc-held-<page>  set while that page's button is down
--                   fc-held-page    the page held up now, nil for none
--                   fc-home-page    the page to go back to, nil while none is held
local HOLD_PAGE_ONCLICK = [=[
	local header = self:GetFrameRef("fc-header")
	local page = self:GetAttribute("fc-hold")
	if not header:GetAttribute("fc-enabled") or page > (header:GetAttribute("fc-pages") or 1) then
		return
	end
	local flag = "fc-held-" .. page
	if down then
		if header:GetAttribute(flag) then return end
		header:SetAttribute(flag, 1)
		if not header:GetAttribute("fc-held-page") then
			header:SetAttribute("fc-home-page", header:GetAttribute("fc-page") or 1)
		end
	else
		if not header:GetAttribute(flag) then return end
		header:SetAttribute(flag, nil)
		local other = page == 2 and 3 or 2
		page = header:GetAttribute("fc-held-" .. other) and other or nil
	end
	header:SetAttribute("fc-held-page", page)
	header:SetAttribute("fc-page", page or header:GetAttribute("fc-home-page") or 1)
	if not page then
		header:SetAttribute("fc-home-page", nil)
	end
	header:RunAttribute("fc-assign")
]=]

-- Restricted snippet, self = the button of the Bars can be toggled job. Bars can be toggled is the one setting
-- the secure header reads at every press, so this one changes in a fight: here, on the header.
-- What is saved follows in the button's PostClick.
local TOGGLE_ONCLICK = [=[
	if not down then
		return
	end
	local header = self:GetFrameRef("fc-header")
	if header:GetAttribute("fc-toggle-layers") then
		header:SetAttribute("fc-toggle-layers", nil)
	else
		header:SetAttribute("fc-toggle-layers", true)
	end
	header:SetAttribute("fc-locked-set", nil)
	header:SetAttribute("fc-before-triggers", nil)
	header:SetAttribute("fc-l", nil)
	header:SetAttribute("fc-r", nil)
	header:RunAttribute("fc-apply")
]=]

-- Restricted snippet, self = a button that opens a window taking the controller (fc-overlay
-- names it). In a fight, opens its keys on the header (or closes them, pressed again); the window
-- itself is shown by ordinary code in the button's PostClick. Out of a fight the window takes the
-- controller as any window does, with key bindings of its own, and this does nothing.
local OVERLAY_OPEN = [=[
	if not down or SecureCmdOptionParse("[combat] 1; 0") ~= "1" then
		return
	end
	local header = self:GetFrameRef("fc-header")
	local name = self:GetAttribute("fc-overlay")
	if header:GetAttribute("fc-ov-" .. name .. "-off") then
		return
	end
	if header:GetAttribute("fc-overlay") == name then
		header:SetAttribute("fc-overlay", nil)
	else
		header:SetAttribute("fc-overlay", name)
	end
	header:RunAttribute("fc-apply")
]=]

-- Restricted snippet, self = the button that closes such a window (B, in it). The controller is
-- the bar's again.
local OVERLAY_CLOSE = [=[
	if not down then
		return
	end
	local header = self:GetFrameRef("fc-header")
	header:SetAttribute("fc-overlay", nil)
	header:RunAttribute("fc-apply")
]=]

-- Who is in each place of the party, in the order the party frames show them on screen. The
-- game's own numbering (party1 to party4) goes by when people joined, while party frames sort
-- their own way, by role or by name: EllesmereUI's by role and then name, which turns 2, 3, 4
-- into 4, 2, 3. So the place is read off the frames, at the press, in a fight too.
--   Bindings.PARTY_FRAMES  the secure group headers of the party frames Gamepad Unlocked knows, by
--                          name; the first one there is handed to the header as fc-party-frames
--                          (Bindings:FindPartyFrames). Its buttons are its children, made in the
--                          order they are laid out, each with the unit it shows in "unit".
-- Restricted snippet, self = the header, ... = the place (1 to 4). Returns that place's unit, or
-- nil when nobody is in it. The player's own frame is passed over. With no such frames on screen
-- it is the game's numbering, as the game's own Target party member keys have it.
Bindings.PARTY_FRAMES = { "ERFPartyHeader" }
local PARTY_UNIT = [=[
	local place = ...
	local count = 0
	local frames = self:GetFrameRef("fc-party-frames")
	if frames and frames:IsVisible() then
		for i = 1, select("#", frames:GetChildren()) do
			local child = select(i, frames:GetChildren())
			local unit = child:IsVisible() and child:GetAttribute("unit")
			if unit and unit ~= "player" and UnitExists(unit) then
				count = count + 1
				if count == place then
					return unit
				end
			end
		end
		if count > 0 then
			return nil
		end
	end
	if UnitExists("party" .. place) then
		return "party" .. place
	end
	return nil
]=]

-- Restricted snippet, self = a party button, control = the header. The button is a secure action
-- button that targets its "unit", and this says which unit that is: the party member the press
-- moves to. It is worked out on the press, which is also when the button acts (useOnKeyDown). A
-- place nobody is in is skipped; with no party at all the unit is cleared and the click targets
-- nothing. Places are counted as the party frames show them (PARTY_UNIT).
--   fc-move    on the button: "Next", "Prev", "First" or "Last"; "Place" for a numbered one
--   fc-place   on a numbered button: its place, 1 to 4
--   fc-party   on the header: the place picked last (1 to 4), shared by the four that step
-- Next and previous go on from that place, not from the target: this code cannot ask who the
-- target is.
local PARTY_ONCLICK = [=[
	if not down then
		return
	end
	local move = self:GetAttribute("fc-move")
	if move == "Place" then
		self:SetAttribute("unit", control:RunAttribute("fc-party-unit", self:GetAttribute("fc-place")))
		return
	end
	local at = control:GetAttribute("fc-party") or 0
	if move == "Prev" and at < 1 then
		at = 1
	end
	local found, unit
	for step = 1, 4 do
		local index
		if move == "First" then
			index = step
		elseif move == "Last" then
			index = 5 - step
		elseif move == "Next" then
			index = (at + step - 1) % 4 + 1
		else
			index = (at - step - 1) % 4 + 1
		end
		if not found then
			unit = control:RunAttribute("fc-party-unit", index)
			if unit then
				found = index
			end
		end
	end
	if found then
		control:SetAttribute("fc-party", found)
		self:SetAttribute("unit", unit)
	else
		self:SetAttribute("unit", nil)
	end
]=]


-- What the two page buttons are called in the Key Bindings screen (Bindings.xml lists them).
Bindings.PAGE_COMMANDS = {
	next = "CLICK GamepadUnlockedPageNext:LeftButton",
	prev = "CLICK GamepadUnlockedPagePrev:LeftButton",
}
-- The mouse button as a binding of the player's own, for a button other than the eight on the
-- bar; not listed in the Key Bindings screen, offered on the Other buttons page.
Bindings.MOUSE_COMMAND = "CLICK GamepadUnlockedMouse:LeftButton"
Bindings.RELEASE_COMMAND = "CLICK GamepadUnlockedLayerRelease:LeftButton"
_G["BINDING_NAME_" .. Bindings.MOUSE_COMMAND] = "Gamepad Unlocked: mouse pointer on / off"
_G["BINDING_NAME_" .. Bindings.RELEASE_COMMAND] = "Gamepad Unlocked: back to the Main bar"
_G["BINDING_NAME_" .. Bindings.PAGE_COMMANDS.next] = "Gamepad Unlocked: next page"
_G["BINDING_NAME_" .. Bindings.PAGE_COMMANDS.prev] = "Gamepad Unlocked: previous page"
-- The buttons that hold a page up (Layout.HOLD_ROLES): [the role's name] = the click.
Bindings.HOLD_COMMANDS = {}
local IS_HOLD_COMMAND = {}
for _, hold in ipairs(Layout.HOLD_ROLES) do
	local command = ("CLICK GamepadUnlockedPageHold%d:LeftButton"):format(hold[3])
	Bindings.HOLD_COMMANDS[hold[1]] = command
	IS_HOLD_COMMAND[command] = true
	_G["BINDING_NAME_" .. command] = "Gamepad Unlocked: " .. hold[2]:lower()
end
-- The wheels (Wheel.lua): a secure button each, bound as a click like the rest. [the role's
-- name] = the click; the button is GamepadUnlockedWheel1, 2, ...
Bindings.WHEEL_COMMANDS = {}
local IS_WHEEL_COMMAND = {}
for wheel, job in ipairs(Layout.WHEEL_JOBS) do
	local command = ("CLICK GamepadUnlockedWheel%d:LeftButton"):format(wheel)
	Bindings.WHEEL_COMMANDS[job[1]] = command
	IS_WHEEL_COMMAND[command] = true
	_G["BINDING_NAME_" .. command] = ("Gamepad Unlocked: wheel %d (hold, pick with a stick)"):format(wheel)
end

-- The four party buttons (Layout.PARTY_JOBS) as bindings: [the role's name] = the click. The
-- game's Target party member 1 to 4 are done by buttons of Gamepad Unlocked's own as well, which go by
-- the party frames' order (PARTY_UNIT): GamepadUnlockedPartyPlace1 to 4, under the game's names.
Bindings.PARTY_COMMANDS = {}
Bindings.PARTY_PLACES = {} -- [the game's command] = the place
local IS_PARTY_COMMAND = {}
for _, job in ipairs(Layout.PARTY_JOBS) do
	local command = ("CLICK GamepadUnlockedParty%s:LeftButton"):format(job[4])
	Bindings.PARTY_COMMANDS[job[1]] = command
	IS_PARTY_COMMAND[command] = true
	_G["BINDING_NAME_" .. command] = "Gamepad Unlocked: " .. job[2]:lower()
end
for place = 1, 4 do
	local job = "TARGETPARTYMEMBER" .. place
	local command = ("CLICK GamepadUnlockedPartyPlace%d:LeftButton"):format(place)
	Bindings.PARTY_PLACES[job] = place
	Bindings.PARTY_COMMANDS[job] = command
	IS_PARTY_COMMAND[command] = true
	_G["BINDING_NAME_" .. command] = ("Gamepad Unlocked: target party member %d (as the party frames show)"):format(place)
end

-- The chat keyboard, the quick phrases window and the settings window as bindings: [the role's
-- name] = the click, on a button Chat/Chat.lua makes. The first two are secure, so that they open
-- in a fight too (Bindings:MakeOverlayOpener).
Bindings.CHAT_BUTTONS = { GAMEPADUNLOCKED_CHATKEYBOARD = "GamepadUnlockedChatToggle", GAMEPADUNLOCKED_PHRASES = "GamepadUnlockedPhrasesToggle",
	GAMEPADUNLOCKED_SETTINGS = "GamepadUnlockedSettingsToggle" }
Bindings.CHAT_COMMANDS = {}
local IS_CHAT_COMMAND = {}
for _, job in ipairs(Layout.CHAT_JOBS) do
	local command = ("CLICK %s:LeftButton"):format(Bindings.CHAT_BUTTONS[job[1]])
	Bindings.CHAT_COMMANDS[job[1]] = command
	IS_CHAT_COMMAND[command] = true
	_G["BINDING_NAME_" .. command] = "Gamepad Unlocked: " .. job[2]:lower()
end

-- The five jobs for grouping up (Layout.GROUP_JOBS) as bindings: [the role's name] = the click.
Bindings.GROUP_COMMANDS = {}
local IS_GROUP_COMMAND = {}
for _, job in ipairs(Layout.GROUP_JOBS) do
	local command = ("CLICK GamepadUnlockedGroup%s:LeftButton"):format(job[4])
	Bindings.GROUP_COMMANDS[job[1]] = command
	IS_GROUP_COMMAND[command] = true
	_G["BINDING_NAME_" .. command] = "Gamepad Unlocked: " .. job[2]:lower()
end

-- What three of them run: the lines a player would put in a macro for it. "/invite" alone invites
-- the target, and %t is the target's name. A secure button runs its macro text in a fight too,
-- as long as the text was there before the fight began.
Bindings.GROUP_MACROS = {
	Invite = "/invite",
	Request = "/requestinvite %t",
	Leave = "/run C_PartyInfo.LeaveParty()",
}
-- The fourth invites the target, or asks to join the group the target is in already. Which of
-- the two applies is what the game's own menu for a player shows (GetDisplayedInviteType), and
-- out of combat the button is given just that line for the press, and both lines again straight
-- after it. In a fight its text cannot be changed, and who the target is may be sealed: there it
-- holds both lines, as it does whenever it is not being pressed, of which the game carries out
-- the one that applies and refuses the other with a line of red text. (It is not left to the
-- start of a fight to put both back: a client can be locked down already when it says so.)
local INVITE_BOTH = Bindings.GROUP_MACROS.Invite .. "\n" .. Bindings.GROUP_MACROS.Request

local function PickInvite(button)
	if InCombatLockdown() then
		return
	end
	local text = Bindings.GROUP_MACROS.Invite
	local guid = UnitGUID("target")
	if guid and not ns.IsSealed(guid) and GetDisplayedInviteType and GetDisplayedInviteType(guid) == "REQUEST_INVITE" then
		text = Bindings.GROUP_MACROS.Request
	end
	button:SetAttribute("macrotext", text)
end

local function BothInvites(button)
	if not InCombatLockdown() then
		button:SetAttribute("macrotext", INVITE_BOTH)
	end
end

-- The sixth says yes to a question the game is asking about a group. There are two, each a
-- dialog of the game's with an Accept button: an invitation to a group (PARTY_INVITE), and, for
-- the one who leads, somebody asking to join or a member suggesting someone
-- (GROUP_INVITE_CONFIRMATION). The job presses that button the way a click would, through the
-- game's own function for it, so whatever the dialog does on Accept is done. With neither on
-- screen it does nothing, and no other dialog is ever answered by it.
local GROUP_QUESTIONS = { "PARTY_INVITE", "GROUP_INVITE_CONFIRMATION" }

function Bindings:AcceptGroup()
	if not (StaticPopup_FindVisible and StaticPopup_OnClick) then
		return false
	end
	for _, which in ipairs(GROUP_QUESTIONS) do
		local dialog = StaticPopup_FindVisible(which)
		if dialog then
			StaticPopup_OnClick(dialog, 1)
			return true
		end
	end
	return false
end

-- Need, Greed and Pass (Layout.LOOT_JOBS) as bindings: [the role's name] = the click.
Bindings.LOOT_COMMANDS = {}
local IS_LOOT_COMMAND = {}
for _, job in ipairs(Layout.LOOT_JOBS) do
	local command = ("CLICK GamepadUnlockedLoot%s:LeftButton"):format(job[4])
	Bindings.LOOT_COMMANDS[job[1]] = command
	IS_LOOT_COMMAND[command] = true
	_G["BINDING_NAME_" .. command] = "Gamepad Unlocked: " .. job[2]:lower()
end

-- Answers a roll for loot: `kind` is 1 for Need, 2 for Greed, 0 for Pass, as the game numbers
-- them. With several items being rolled for it answers them one at a press, in the order the
-- game lists them, and says in chat which item each answer was for.
--
-- An item that binds when picked up is not rolled for at once: the game asks first, in a dialog
-- (CONFIRM_LOOT_ROLL). That dialog is worked with a pointer, so the same job pressed again is
-- its Accept; another of the three pressed instead takes the question back and gives that
-- answer. Nothing is confirmed that the player did not press for twice.
local ROLL_NAMES = { [0] = "Pass", [1] = "Need", [2] = "Greed" }
local rolled = {}  -- [roll] = true for the rolls answered here that are still going
local asked        -- the roll the game may be asking about: { id =, kind = }

-- What the game calls the item, for the chat line. In a fight it may not say.
local function RollItem(roll)
	local link = GetLootRollItemLink and GetLootRollItemLink(roll)
	if link and not ns.IsSealed(link) then
		return link
	end
	return "the item"
end

-- The game's own windows for the rolls, by roll, for the ones on screen: nil when none is found
-- (another interface's windows, or none up yet).
local function RollWindows()
	local found
	for index = 1, NUM_GROUP_LOOT_FRAMES or 4 do
		local frame = _G["GroupLootFrame" .. index]
		local roll = frame and frame:IsShown() and frame.rollID
		if roll and not ns.IsSealed(roll) then
			found = found or {}
			found[roll] = frame
		end
	end
	return found
end

-- The roll the next press answers, and the game's window for it where there is one: the first
-- still going that was not answered here. The game takes a roll's window away once it has been
-- answered, by a click as well, so where its windows can be seen a roll without one is passed
-- over. The rolls that have ended are forgotten.
function Bindings:NextRoll()
	if not GetActiveLootRollIDs then
		return nil
	end
	local windows = RollWindows()
	local going, roll = {}, nil
	for _, id in ipairs(GetActiveLootRollIDs() or {}) do
		going[id] = true
		if not roll and not rolled[id] and (not windows or windows[id]) then
			roll = id
		end
	end
	for id in pairs(rolled) do
		if not going[id] then rolled[id] = nil end
	end
	return roll, windows and roll and windows[roll] or nil
end

-- The roll the game is asking about right now (its question is on screen), or nil.
function Bindings:AskedRoll()
	if asked and StaticPopup_FindVisible and StaticPopup_FindVisible("CONFIRM_LOOT_ROLL") then
		return asked.id
	end
	return nil
end

function Bindings:RollOnLoot(kind)
	if not (GetActiveLootRollIDs and GetLootRollItemInfo and RollOnLoot) then
		return false
	end
	local dialog = StaticPopup_FindVisible and StaticPopup_FindVisible("CONFIRM_LOOT_ROLL")
	if dialog and asked then
		if asked.kind == kind then
			StaticPopup_OnClick(dialog, 1)
			asked = nil
		else
			StaticPopup_Hide("CONFIRM_LOOT_ROLL")
			asked.kind = kind
			RollOnLoot(asked.id, kind)
			ns.Print(("%s instead: %s"):format(ROLL_NAMES[kind], RollItem(asked.id)))
		end
		return true
	end
	local roll = self:NextRoll()
	if not roll then
		ns.Print("No item is being rolled for.")
		return false
	end
	-- Need and Greed are not open to everyone for every item. What the game seals in a fight is
	-- taken as allowed: it refuses the roll itself if it is not.
	local _, _, _, _, _, canNeed, canGreed = GetLootRollItemInfo(roll)
	local can = kind == 0 or (kind == 1 and canNeed) or (kind == 2 and canGreed)
	if kind ~= 0 and ns.IsSealed(kind == 1 and canNeed or canGreed) then
		can = true
	end
	if not can then
		ns.Print(("You cannot roll %s on %s."):format(ROLL_NAMES[kind], RollItem(roll)))
		return false
	end
	RollOnLoot(roll, kind)
	rolled[roll] = true
	asked = { id = roll, kind = kind }
	ns.Print(("%s: %s"):format(ROLL_NAMES[kind], RollItem(roll)))
	self:ShowRollTooltipSoon()
	return true
end

-- The item's tooltip for the roll the next press answers, as the game shows it when the mouse is
-- on the item in its roll window: that window's own OnEnter is run, so the tooltip is the game's
-- GameTooltip with whatever other addons add to it (comparisons, best-in-slot notes). Where the
-- window cannot be found, the same tooltip is asked for the roll beside the screen's middle.
-- A setting (Settings, General). The tooltip shown here is taken away once no roll is left.
local rollTipOwner
function Bindings:ShowRollTooltip()
	if not ns.db.rollTooltip or not GetActiveLootRollIDs then return end
	local roll, frame = self:NextRoll()
	if not roll then
		if rollTipOwner and GameTooltip:GetOwner() == rollTipOwner then GameTooltip:Hide() end
		rollTipOwner = nil
		return
	end
	local icon = frame and (frame.IconFrame or _G[(frame:GetName() or "") .. "IconFrame"])
	local enter = icon and icon:GetScript("OnEnter")
	if enter then
		enter(icon)
		rollTipOwner = icon
	elseif GameTooltip.SetLootRollItem then
		GameTooltip:SetOwner(frame or UIParent, frame and "ANCHOR_RIGHT" or "ANCHOR_NONE")
		if not frame then
			GameTooltip:ClearAllPoints()
			GameTooltip:SetPoint("LEFT", UIParent, "CENTER", 120, 0)
		end
		GameTooltip:SetLootRollItem(roll)
		GameTooltip:Show()
		rollTipOwner = frame or UIParent
	end
end

-- A moment later: the game puts its roll window up after the event, and takes it away after an
-- answer.
function Bindings:ShowRollTooltipSoon()
	C_Timer.After(0.2, function() ns.Try(Bindings.ShowRollTooltip, Bindings) end)
end

for _, event in ipairs({ "START_LOOT_ROLL", "CANCEL_LOOT_ROLL", "LOOT_ROLLS_COMPLETE" }) do
	if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event) then
		ns.On(event, function() Bindings:ShowRollTooltipSoon() end)
	end
end


-- True for a command that clicks one of Gamepad Unlocked's own buttons.
function Bindings:IsOwnCommand(command)
	return command == self.PAGE_COMMANDS.next or command == self.PAGE_COMMANDS.prev
		or command == self.MOUSE_COMMAND or command == self.RELEASE_COMMAND
		or IS_PARTY_COMMAND[command] == true or IS_WHEEL_COMMAND[command] == true or IS_CHAT_COMMAND[command] == true
		or IS_HOLD_COMMAND[command] == true or IS_GROUP_COMMAND[command] == true or IS_LOOT_COMMAND[command] == true
end

-- What a setting's job does on a press: the setting goes to its next value. Bars can be toggled changes
-- on the header at once, in a fight too (TOGGLE_ONCLICK), and is only written down here. The
-- others that only change how something is drawn take effect at once; the rest change protected
-- things (bindings, console variables, the bar), which the game keeps for the end of a fight.
local function SwitchSetting(setting)
	local key = setting.key
	if key == "toggleLayers" then
		ns.db.toggleLayers = Bindings.header:GetAttribute("fc-toggle-layers") and true or false
		ns.Print(("%s: %s."):format(setting.label, ns.db.toggleLayers and "Toggle" or "Hold"))
		return
	end
	local value, label = ns.NextSettingValue(key)
	ns.db[key] = value
	ns.Print(("%s: %s."):format(setting.label, label))
	if setting.combat then
		ns.Buttons:Redraw()
	elseif key == "mouseMode" then
		ns.SetMouseMode(value)
	else
		ns.RequestRefresh()
	end
end

-- Out of combat. Needs the bar frames and the buttons to exist.
function Bindings:Create()
	local header = CreateFrame("Frame", "GamepadUnlockedHeader", UIParent, "SecureHandlerStateTemplate")
	self.header = header
	header:SetAttribute("fc-apply", APPLY)
	header:SetAttribute("fc-assign", ASSIGN)
	header:SetAttribute("fc-wand", WAND)
	header:SetAttribute("_onstate-fc-wand", WAND_ONSTATE)
	-- The two buttons that shoot (WAND_CONDITION); WatchWand gives them their lines.
	self.wandButtons = {}
	for index = 1, 2 do
		local wand = CreateFrame("Button", "GamepadUnlockedWand" .. index, header, "SecureActionButtonTemplate")
		wand:RegisterForClicks("AnyDown", "AnyUp")
		wand:SetAttribute("useOnKeyDown", true)
		wand:SetAttribute("type", "macro")
		self.wandButtons[index] = wand
	end
	-- The form the character is in changed: the state driver registered by Buttons:Assign said so.
	header:SetAttribute("_onstate-fc-form", [[ self:RunAttribute("fc-assign") ]])
	for _, set in ipairs(Layout.SETS) do
		header:SetFrameRef("fc-set" .. set, ns.Bars.sets[set])
		for index = 1, 8 do
			local id = set .. "-" .. index
			header:SetFrameRef("fc-button-" .. id, ns.Buttons.action[set][index])
			header:SetFrameRef("fc-key-" .. id, ns.Buttons.proxy[set][index])
			header:SetFrameRef("fc-role-" .. id, ns.Buttons.layerRole[set][index])
		end
	end

	-- Called from the snippets above for the parts that are not protected (glow, labels, badges,
	-- the page number).
	function header:GamepadUnlocked_OnSet(set)
		ns.Doing("following the triggers", ns.Bars.OnSetChanged, ns.Bars, set)
	end
	function header:GamepadUnlocked_OnPage(page, form)
		ns.Doing("following a change of page or stance", ns.OnPageShown, page, form)
	end

	-- The two page buttons under the bar. Bars.lua made them and gave them their looks; what a
	-- click does is decided here, in secure code, so a page can be changed in a fight.
	self.pageButtons = {}
	for step, button in pairs(ns.Bars.pageButtons) do
		button:RegisterForClicks("AnyDown", "AnyUp")
		button:SetAttribute("fc-step", step)
		button:SetFrameRef("fc-header", header)
		button:SetAttribute("_onclick", PAGE_ONCLICK)
		self.pageButtons[step] = button
	end
	self.holdButtons = {}
	for _, job in ipairs(Layout.HOLD_ROLES) do
		local hold = CreateFrame("Button", "GamepadUnlockedPageHold" .. job[3], header, "SecureHandlerClickTemplate")
		hold:RegisterForClicks("AnyDown", "AnyUp")
		hold:SetFrameRef("fc-header", header)
		hold:SetAttribute("fc-hold", job[3])
		hold:SetAttribute("_onclick", HOLD_PAGE_ONCLICK)
		self.holdButtons[job[1]] = hold
	end

	self.triggers = {}
	for side, flag in ipairs({ "fc-l", "fc-r" }) do
		local trigger = CreateFrame("Button", "GamepadUnlockedTrigger" .. side, header, "SecureHandlerClickTemplate")
		trigger:RegisterForClicks("AnyDown", "AnyUp")
		trigger:SetAttribute("fc-flag", flag)
		trigger:SetAttribute("fc-side", side)
		trigger:SetFrameRef("fc-header", header)
		trigger:SetAttribute("_onclick", TRIGGER_ONCLICK)
		self.triggers[side] = trigger
	end
	local release = CreateFrame("Button", "GamepadUnlockedLayerRelease", header, "SecureHandlerClickTemplate")
	release:RegisterForClicks("AnyDown", "AnyUp")
	release:SetFrameRef("fc-header", header)
	release:SetAttribute("_onclick", RELEASE_ONCLICK)
	self.release = release
	-- The four party buttons. Each targets the unit the snippet gives it just before the click;
	-- like the key buttons they hear the press and the release, and act on the press.
	-- And four that target a place in the party, the first to the fourth the party frames show.
	header:SetAttribute("fc-party-unit", PARTY_UNIT)
	self.partyButtons = {}
	local function PartyButton(name, move, place)
		local party = CreateFrame("Button", name, header, "SecureActionButtonTemplate")
		party:RegisterForClicks("AnyDown", "AnyUp")
		party:SetAttribute("type", "target")
		party:SetAttribute("useOnKeyDown", true)
		party:SetAttribute("fc-move", move)
		party:SetAttribute("fc-place", place)
		header:WrapScript(party, "OnClick", PARTY_ONCLICK)
		return party
	end
	for _, job in ipairs(Layout.PARTY_JOBS) do
		self.partyButtons[job[1]] = PartyButton("GamepadUnlockedParty" .. job[4], job[4])
	end
	for place = 1, 4 do
		self.partyButtons["TARGETPARTYMEMBER" .. place] = PartyButton("GamepadUnlockedPartyPlace" .. place, "Place", place)
	end
	self:FindPartyFrames()
	-- The six buttons for grouping up. Four run a macro's lines; the fifth opens the game's own
	-- menu for the target, where the pointer is, and since that menu is worked with a pointer it
	-- brings the controller's out (with mouse mode on; a real mouse needs nothing); the sixth
	-- answers the game's question about a group (Bindings:AcceptGroup).
	self.groupButtons = {}
	for _, job in ipairs(Layout.GROUP_JOBS) do
		local isAccept = job[4] == "Accept"
		local button = CreateFrame("Button", "GamepadUnlockedGroup" .. job[4], header, not isAccept and "SecureActionButtonTemplate" or nil)
		button:RegisterForClicks("AnyDown", "AnyUp")
		if isAccept then
			-- An ordinary button: answering the game's dialog is nothing an addon needs leave for.
			button:SetScript("OnClick", function(_, _, down)
				if down then
					ns.Try(self.AcceptGroup, self)
				end
			end)
		elseif job[4] == "Menu" then
			button:SetAttribute("useOnKeyDown", true)
			button:SetAttribute("type", "togglemenu")
			button:SetAttribute("unit", "target")
			button:SetScript("PostClick", function(_, _, down)
				-- With nobody targeted there is no menu. (In a fight the answer may be sealed, which
				-- cannot be compared with anything: sealed means there is someone.)
				local target = UnitGUID("target")
				local someone = ns.IsSealed(target) or target ~= nil
				if down and someone and ns.Mouse:IsEnabled() and not ns.Mouse:IsOut() then
					ns.Try(ns.Mouse.BringOut, ns.Mouse)
				end
			end)
		else
			button:SetAttribute("useOnKeyDown", true)
			button:SetAttribute("type", "macro")
			button:SetAttribute("macrotext", self.GROUP_MACROS[job[4]] or INVITE_BOTH)
			if job[4] == "InviteOrRequest" then
				button:SetScript("PreClick", function(clicked, _, down)
					if down then
						ns.Try(PickInvite, clicked)
					end
				end)
				button:SetScript("PostClick", function(clicked)
					ns.Try(BothInvites, clicked)
				end)
			end
		end
		self.groupButtons[job[1]] = button
	end
	-- The mouse wheel, up (1) and down (2): what the two bar modifiers click while the pointer is
	-- out. The press turns the wheel one notch and, held, goes on turning it (Mouse:StartScroll).
	for side = 1, 2 do
		local scroll = CreateFrame("Button", "GamepadUnlockedScroll" .. side, header)
		scroll:RegisterForClicks("AnyDown", "AnyUp")
		scroll:SetScript("OnClick", function(_, _, down)
			if down then
				ns.Try(ns.Mouse.StartScroll, ns.Mouse, side == 1 and 1 or -1)
			else
				ns.Mouse:StopScroll()
			end
		end)
	end
	-- Need, Greed and Pass: ordinary buttons, each answering a roll for loot on its press.
	self.lootButtons = {}
	for _, job in ipairs(Layout.LOOT_JOBS) do
		local button = CreateFrame("Button", "GamepadUnlockedLoot" .. job[4], header)
		button:RegisterForClicks("AnyDown", "AnyUp")
		button:SetScript("OnClick", function(_, _, down)
			if down then
				ns.Try(self.RollOnLoot, self, job[5])
			end
		end)
		self.lootButtons[job[1]] = button
	end
	-- Every setting as a job (ns.SETTINGS): a button each, which goes to the setting's next value.
	-- Bars can be toggled is a secure one, as it changes on the header in a fight; the others ordinary.
	self.settingButtons = {}
	for _, setting in ipairs(ns.SETTINGS) do
		local name = "GamepadUnlockedSetting" .. setting.key
		local button
		if setting.key == "toggleLayers" then
			button = CreateFrame("Button", name, header, "SecureHandlerClickTemplate")
			button:SetFrameRef("fc-header", header)
			button:SetAttribute("_onclick", TOGGLE_ONCLICK)
			button:SetScript("PostClick", function(_, _, down)
				if down then ns.Try(SwitchSetting, setting) end
			end)
		else
			button = CreateFrame("Button", name, header)
			button:SetScript("OnClick", function(_, _, down)
				if down then ns.Try(SwitchSetting, setting) end
			end)
		end
		button:RegisterForClicks("AnyDown", "AnyUp")
		self.settingButtons[Layout.GetSettingCommand(setting.key)] = button
	end
	-- Switch profile: the next on the active talents' list. Loading one fills the controller's
	-- slots, which waits for a fight to end.
	self.switchProfile = CreateFrame("Button", "GamepadUnlockedSwitchProfile", header)
	self.switchProfile:RegisterForClicks("AnyDown", "AnyUp")
	self.switchProfile:SetScript("OnClick", function(_, _, down)
		if down then ns.Try(ns.Profiles.SwitchNext, ns.Profiles) end
	end)
	-- An explicit empty role consumes the key without changing its game binding. A bar that is
	-- off has its keys on it too.
	self.noAction = CreateFrame("Button", "GamepadUnlockedNoAction", header, "SecureHandlerClickTemplate")

	-- What the mouse button is bound to. Ordinary code cannot rebind anything in a fight; this
	-- can. It is registered for the press and the release exactly as the modifiers are, and acts
	-- on the press only.
	local mouse = CreateFrame("Button", "GamepadUnlockedMouse", header, "SecureHandlerClickTemplate")
	mouse:RegisterForClicks("AnyDown", "AnyUp")
	mouse:SetFrameRef("fc-header", header)
	mouse:SetAttribute("_onclick", MOUSE_ONCLICK)
	-- Runs after the snippet whether or not it got through, so the pointer never depends on it.
	mouse:SetScript("PostClick", function(_, _, down)
		if down then
			ns.Try(ns.Mouse.OnButtonPressed, ns.Mouse)
		end
	end)
	self.mouse = mouse

	-- The chat keyboard's and the quick phrases' buttons: opened, and closed by B, in a fight too
	-- (Chat/Input.lua, Chat/Phrases.lua).
	self:MakeOverlayOpener(self.CHAT_BUTTONS.GAMEPADUNLOCKED_CHATKEYBOARD, "keyboard", function() ns.Chat:OnOpenerPressed() end)
	self:MakeOverlayOpener(self.CHAT_BUTTONS.GAMEPADUNLOCKED_PHRASES, "phrases", function() ns.Chat.Phrases:OnOpenerPressed() end)
	self:MakeOverlayCloser("GamepadUnlockedChatClose", function() ns.Chat:CloseInFight() end)
	self:MakeOverlayCloser("GamepadUnlockedPhrasesClose", function() ns.Chat.Phrases:Close("closed") end)

	-- The wheels' buttons, wrapped by this header (Wheel.lua).
	ns.Wheel:Create(header)
end

---------------------------------------------------------------------------
-- Windows that take the controller
---------------------------------------------------------------------------
-- The chat keyboard and the quick phrases are worked with the D-pad and the face buttons, which
-- are the bar's. Out of a fight each window binds them itself while it is open (override
-- bindings of its own, with the bar letting go meanwhile: Chat/Input.lua). The game allows that
-- outside a fight only, so in a fight their keys lie over the bar's, bound by the secure header
-- from a list handed over beforehand (APPLY): the button that opens the window and the one that
-- closes it are secure, and set fc-overlay. A window open as a fight starts moves its keys there
-- in the moment before (PLAYER_REGEN_DISABLED), and back once the fight is over.
--   keys = { [key] = the name of the button it clicks }; off: the window is switched off.
-- Out of combat.
function Bindings:DefineOverlay(name, keys, off)
	local header = self.header
	local n = 0
	for key, target in pairs(keys) do
		n = n + 1
		header:SetAttribute(("fc-ov-%s-key-%d"):format(name, n), key)
		header:SetAttribute(("fc-ov-%s-target-%d"):format(name, n), target)
	end
	header:SetAttribute(("fc-ov-%s-count"):format(name), n)
	header:SetAttribute(("fc-ov-%s-off"):format(name), off or nil)
end

-- Makes `button` (a frame of the window's, ordinary or not) open the overlay on a press: a
-- secure button that opens it is made in front of it, and clicks it after. Returns that button.
-- The opener is the one a key binding or a job clicks. Out of combat, once.
function Bindings:MakeOverlayOpener(buttonName, overlay, onPress)
	local opener = CreateFrame("Button", buttonName, self.header, "SecureHandlerClickTemplate")
	opener:RegisterForClicks("AnyDown", "AnyUp")
	opener:SetAttribute("fc-overlay", overlay)
	opener:SetFrameRef("fc-header", self.header)
	opener:SetAttribute("_onclick", OVERLAY_OPEN)
	opener:SetScript("PostClick", function(_, _, down)
		if down then ns.Try(onPress) end
	end)
	return opener
end

-- A secure button that closes whichever overlay is open, then calls onPress (ordinary code).
function Bindings:MakeOverlayCloser(buttonName, onPress, onRelease)
	local closer = CreateFrame("Button", buttonName, self.header, "SecureHandlerClickTemplate")
	closer:RegisterForClicks("AnyDown", "AnyUp")
	closer:SetFrameRef("fc-header", self.header)
	closer:SetAttribute("_onclick", OVERLAY_CLOSE)
	closer:SetScript("PostClick", function(_, _, down)
		if down and onPress then ns.Try(onPress) end
		if not down and onRelease then ns.Try(onRelease) end
	end)
	return closer
end

-- Opens or closes an overlay from ordinary code: out of combat only (in one, the secure buttons
-- above do it). Returns false when it could not.
function Bindings:SetOverlay(name)
	if not self.header or InCombatLockdown() then
		return false
	end
	self.header:SetAttribute("fc-overlay", name)
	if self.header:GetAttribute("fc-enabled") then
		self.header:Execute([[ self:RunAttribute("fc-apply") ]])
	end
	return true
end

function Bindings:GetOverlay()
	return self.header and self.header:GetAttribute("fc-overlay")
end

-- Whether a key is the open overlay's right now.
function Bindings:OverlayHoldsKey(key)
	local header = self.header
	local name = header and header:GetAttribute("fc-overlay")
	if not name then
		return false
	end
	for n = 1, header:GetAttribute(("fc-ov-%s-count"):format(name)) or 0 do
		if header:GetAttribute(("fc-ov-%s-key-%d"):format(name, n)) == key then
			return true
		end
	end
	return false
end

-- Whether a press of the mouse button counts: mouse mode is in use. Both halves of a press go by
-- this one answer, the secure snippet above and Mouse:OnButtonPressed, so they cannot disagree
-- while a change of the setting waits for a fight to end. Out of combat.
local function TellMouseMode(header)
	header:SetAttribute("fc-mouse-on", ns.Mouse:IsEnabled() or nil)
end

function Bindings:IsMouseButtonOn()
	return self.header:GetAttribute("fc-mouse-on") ~= nil
end

-- How a role is bound: "click" and a button's name, "cmd" and a game command, or nothing (the
-- key's own game binding runs). `proxy` is the key button of a bar button, for "action".
function Bindings:GetRoleBinding(role, proxy)
	if not role or role == "pass" then
		return nil
	end
	local kind, command = Layout.ParseRole(role)
	if kind == "action" then
		return proxy and "click" or nil, proxy and proxy:GetName() or nil
	elseif kind == "none" then
		return "click", self.noAction:GetName()
	elseif command == Layout.CURSOR_COMMAND then
		if ns.Mouse:IsAvailable() then return "click", self.mouse:GetName() end
		return nil
	elseif command == Layout.RELEASE_ROLE_COMMAND then
		return "click", self.release:GetName()
	elseif Layout.GetRoleModifier(role) then
		return "click", self.triggers[Layout.GetRoleModifier(role)]:GetName()
	elseif command == Layout.SWITCH_PROFILE_COMMAND then
		return "click", self.switchProfile:GetName()
	elseif Layout.GetCommandWheel(command) then
		return "click", "GamepadUnlockedWheel" .. Layout.GetCommandWheel(command)
	elseif kind == "cmd" then
		if self.holdButtons[command] then return "click", self.holdButtons[command]:GetName() end
		if self.partyButtons[command] then return "click", self.partyButtons[command]:GetName() end
		if self.CHAT_BUTTONS[command] then return "click", self.CHAT_BUTTONS[command] end
		if self.groupButtons[command] then return "click", self.groupButtons[command]:GetName() end
		if self.lootButtons[command] then return "click", self.lootButtons[command]:GetName() end
		if self.settingButtons[command] then return "click", self.settingButtons[command]:GetName() end
		for _, page in ipairs(Layout.PAGE_ROLES) do
			if command == page[1] then return "click", self.pageButtons[page[3]]:GetName() end
		end
		return "cmd", command
	end
end

-- Out of combat. Hands the header the party frames to count places by (PARTY_UNIT): the first of
-- Bindings.PARTY_FRAMES there is. An addon makes its frames when it likes, so this is looked at
-- again as the party changes; a fight waits.
function Bindings:FindPartyFrames()
	if not self.header or InCombatLockdown() then
		return
	end
	for _, name in ipairs(self.PARTY_FRAMES) do
		local frames = _G[name]
		if type(frames) == "table" and frames.IsProtected and frames:IsProtected() then
			if self.partyFrames ~= frames then
				self.partyFrames = frames
				self.header:SetFrameRef("fc-party-frames", frames)
			end
			return
		end
	end
end

for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED" }) do
	ns.On(event, function()
		Bindings:FindPartyFrames()
	end)
end

-- The wand's Shoot, where Interact is to use it: a wand is in the ranged slot and the setting is
-- on. Only a class that can use a wand can equip one, so the class is not asked for; a bow or a
-- gun is left to the game's Interact.
local SHOOT_SPELL = 5019 -- Shoot, the wand's
local RANGED_SLOT = 18
local WEAPON, WAND_KIND = 2, 19 -- item class and subclass
local wandSpell

function Bindings:GetWandSpell()
	return wandSpell
end

local function FindWandSpell()
	local item = ns.db.interactWand and GetInventoryItemID and GetInventoryItemID("player", RANGED_SLOT)
	if not item or ns.IsSealed(item) then
		return nil
	end
	local _, _, _, _, _, class, kind = C_Item.GetItemInfoInstant(item)
	return class == WEAPON and kind == WAND_KIND and C_Spell.GetSpellName(SHOOT_SPELL) and SHOOT_SPELL or nil
end

-- Out of combat. Has the header follow what Interact would act on while there is a wand to shoot.
-- The "!" keeps a second press from stopping the wand.
function Bindings:WatchWand()
	local header = self.header
	wandSpell = FindWandSpell()
	if wandSpell then
		local shoot = "/cast !" .. C_Spell.GetSpellName(wandSpell)
		self.wandButtons[1]:SetAttribute("macrotext", shoot)
		self.wandButtons[2]:SetAttribute("macrotext", "/target [@softinteract]\n" .. shoot)
		RegisterStateDriver(header, "fc-wand", WAND_CONDITION)
	else
		UnregisterStateDriver(header, "fc-wand")
		header:SetAttribute("state-fc-wand", 0)
	end
end

-- Another wand, or none any more. A swap in a fight counts from the end of it.
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_EQUIPMENT_CHANGED" }) do
	ns.On(event, function()
		ns.RunOutOfCombat("wand", function()
			local header = Bindings.header
			if header and header:GetAttribute("fc-enabled") and FindWandSpell() ~= wandSpell then
				Bindings:WatchWand()
				ns.Buttons:UpdateInteractCues()
			end
		end)
	end)
end

-- Attributes handed over last time, so that ones no longer wanted are taken away.
local handed = {}

local function Hand(header, name, value)
	header:SetAttribute(name, value)
	handed[name] = true
end

-- Out of combat. Hands the header what every button does on every page and in every stance, and
-- binds everything. While the bar's buttons are lent out (Suspend, below) nothing is bound:
-- Resume does it.
function Bindings:Apply()
	if self.suspended then
		return
	end
	local db = ns.db
	local header = self.header
	ClearOverrideBindings(header)
	for name in pairs(handed) do
		header:SetAttribute(name, nil)
	end
	wipe(handed)

	local pages = Layout.GetPageCount()
	local forms = Layout.GetForms()
	for index = 1, 8 do
		Hand(header, "fc-key-" .. index, db.keys[index])
	end
	for page = 1, pages do
		for _, set in ipairs(Layout.SETS) do
			for index = 1, 8 do
				local proxy = ns.Buttons.proxy[set][index]
				local kind, target = self:GetRoleBinding(Layout.GetRole(set, index, page), proxy)
				Hand(header, ("fc-kind-%d-%d-%d"):format(page, set, index), kind)
				Hand(header, ("fc-target-%d-%d-%d"):format(page, set, index), target)
				for _, form in ipairs(forms) do
					if Layout.GetVersion(page, set, form.spell) then
						kind, target = self:GetRoleBinding(Layout.GetRole(set, index, page, form.spell), proxy)
						Hand(header, ("fc-kind-%d-%d-%d-%d"):format(page, set, form.index, index), kind)
						Hand(header, ("fc-target-%d-%d-%d-%d"):format(page, set, form.index, index), target)
					end
				end
			end
		end
	end

	-- The buttons outside the grid the controller has.
	local n = 0
	for _, key in ipairs(Layout.GetExtraKeys()) do
		local extra = Layout.GetExtra(key)
		if extra then
			n = n + 1
			Hand(header, "fc-xkey-" .. n, key)
			Hand(header, "fc-xpage-" .. n, extra.perPage or nil)
			Hand(header, "fc-xform-" .. n, extra.perStance or nil)
			local pageList = extra.perPage and pages or 0
			for page = extra.perPage and 1 or 0, pageList do
				local spells = { { index = 0, spell = 0 } }
				if extra.perStance then
					for _, form in ipairs(forms) do spells[#spells + 1] = form end
				end
				for _, form in ipairs(spells) do
					local role = Layout.GetExtraRole(key, math.max(page, 1), form.spell)
					if role and (form.index == 0 or role ~= Layout.GetExtraRole(key, math.max(page, 1), 0)) then
						local kind, target = self:GetRoleBinding(role)
						Hand(header, ("fc-xkind-%d-%d-%d"):format(n, page, form.index), kind)
						Hand(header, ("fc-xtarget-%d-%d-%d"):format(n, page, form.index), target)
					end
				end
			end
		end
	end
	Hand(header, "fc-extras", n)

	local bound = {}
	for index = 1, 8 do bound[db.keys[index]] = true end
	for i = 1, n do bound[header:GetAttribute("fc-xkey-" .. i)] = true end
	for side = 1, 2 do
		local key = ns.Mouse:IsAvailable() and ns.Mouse:GetManagedKey(side) or nil
		Hand(header, "fc-click-" .. side, key)
		Hand(header, "fc-clickcmd-" .. side, ns.Mouse.COMMANDS[side])
		Hand(header, "fc-clickfree-" .. side, key and not bound[key] or nil)
	end
	header:SetAttribute("fc-mouse", ns.Mouse:IsOut() and 1 or nil)
	header:SetAttribute("fc-scroll", (db.mouseScroll and ns.Mouse:IsAvailable()) or nil)
	TellMouseMode(header)

	header:SetAttribute("fc-scale-active", db.activeScale)
	header:SetAttribute("fc-alpha-inactive", db.inactiveAlpha)
	if (header:GetAttribute("fc-toggle-layers") and true or false) ~= db.toggleLayers then
		header:SetAttribute("fc-locked-set", nil)
	end
	header:SetAttribute("fc-toggle-layers", db.toggleLayers or nil)
	header:SetAttribute("fc-l", nil)
	header:SetAttribute("fc-r", nil)
	header:SetAttribute("fc-before-triggers", nil)
	if ns.Chat and ns.Chat.DefineOverlays then ns.Chat:DefineOverlays() end
	header:SetAttribute("fc-interacts", 0) -- the old ones may have another job now
	self:WatchWand()
	header:SetAttribute("fc-enabled", true)
	header:Execute([[ self:RunAttribute("fc-apply") ]])
end

-- Out of combat. Forgets the pages being held up: a binding that changes, or a window that takes
-- the controller, may never let the release through. Returns true when one was up.
function Bindings:ClearPageHolds()
	local header = self.header
	local held = header:GetAttribute("fc-held-page") ~= nil
	for _, job in ipairs(Layout.HOLD_ROLES) do
		header:SetAttribute("fc-held-" .. job[3], nil)
	end
	header:SetAttribute("fc-held-page", nil)
	header:SetAttribute("fc-home-page", nil)
	return held
end

-- Out of combat. Gives every key back to the player's own bindings. A button the player bound
-- to the mouse button themselves is one of those, and still goes by the mouse mode setting.
function Bindings:Clear()
	local header = self.header
	TellMouseMode(header)
	header:SetAttribute("fc-enabled", nil)
	UnregisterStateDriver(header, "fc-wand")
	header:SetAttribute("fc-locked-set", nil)
	header:SetAttribute("fc-l", nil)
	header:SetAttribute("fc-r", nil)
	header:SetAttribute("fc-before-triggers", nil)
	if self:ClearPageHolds() then
		-- What is shown goes back to the page the player was on, as when the button is let go.
		header:SetAttribute("fc-page", Layout.GetPage())
		header:Execute([[ self:RunAttribute("fc-assign") ]])
	end
	ClearOverrideBindings(header)
end

-- The quest, flight master and mail windows (Menus.lua) and the settings window (Console.lua) are
-- worked with the D-pad and the face buttons, which are the bar's. While one of them is open the
-- bar lets go of every button it has and binds none: what is bound last is what a key does, and
-- the header binds the keys again at every press of a modifier. Out of combat, as those windows
-- are. The bar comes back on the Main bar.
function Bindings:Suspend()
	if self.suspended then
		return
	end
	self.suspended = true
	if self.header then
		self:Clear()
	end
end

function Bindings:Resume()
	if not self.suspended then
		return
	end
	self.suspended = false
	if self.header and ns.IsActive() then
		self:Apply()
	end
end

function Bindings:IsSuspended()
	return self.suspended == true
end

-- The selected bar (0 Top, 1 Left, 2 Right, 3 Bottom).
function Bindings:GetActiveSet()
	return self.header and self.header:GetAttribute("fc-set") or 0
end

---------------------------------------------------------------------------
-- Things that would stop the keys from reaching us; listed by /gpu status
---------------------------------------------------------------------------
function Bindings:FindProblems()
	local db = ns.db
	local problems = {}

	local used = {}
	local function Claim(key, what)
		if used[key] then
			problems[#problems + 1] = ("%s is set for both %s and %s."):format(key, used[key], what)
		end
		used[key] = what
	end
	for index = 1, 8 do
		Claim(db.keys[index], Layout.GetIndexName(index))
	end
	for _, key in ipairs(Layout.GetExtraKeys()) do
		if Layout.IsOwnKey(key) then used[key] = Layout.GetKeyName(key) end
	end
	local modifiers = {}
	for _, side in pairs(Layout.GetModifierKeys()) do modifiers[side] = true end
	for side = 1, 2 do
		if not modifiers[side] then
			problems[#problems + 1] = ("No button is the %s bar modifier, so the %s and RT + LT bars cannot be reached. Give the job to a button in the settings (/gpu)."):format(
				side == 1 and "Left" or "Right", side == 1 and "Left" or "Right")
		end
	end

	-- While the controller is steering the mouse cursor the client turns these two buttons into
	-- mouse clicks and they never reach the key bindings.
	for _, cvar in ipairs({ "GamePadCursorLeftClick", "GamePadCursorRightClick" }) do
		local button = GetCVar(cvar)
		if button and button ~= "" and used[button] and button ~= ns.Mouse:GetManagedKey(1) and button ~= ns.Mouse:GetManagedKey(2) then
			problems[#problems + 1] = ("%s is also the controller's mouse-click button (%s), so it clicks instead while the mouse pointer is out."):format(button, cvar)
		end
	end
	if ns.Mouse:IsEnabled() and not Layout.HasCursorRole() and not GetBindingKey(Bindings.MOUSE_COMMAND) then
		problems[#problems + 1] = "No button brings the mouse pointer out. Give a button the job \"Mouse pointer on / off\" in the settings (/gpu)."
	end
	-- With this on, the game pins the pointer to the middle of the screen instead of letting the
	-- stick move it. CVars.lua turns it off; this says so if something turned it back on.
	if GetCVar("GamePadCursorCentering") == "1" then
		problems[#problems + 1] = "GamePadCursorCentering is on, which pins the mouse pointer to the middle of the screen. Turn it off with: /console GamePadCursorCentering 0"
	end
	for side, setting in ipairs({ "clickLeft", "clickRight" }) do
		if db[setting] ~= "game" and not ns.Mouse:GetManagedKey(side) then
			problems[#problems + 1] = ("%s is a bar modifier, so it cannot also be the %s mouse click. That click is left to the game."):format(
				db[setting], side == 1 and "left" or "right")
		end
	end
	return problems
end
