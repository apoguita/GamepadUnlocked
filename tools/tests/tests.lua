-- Scenarios for Gamepad Unlocked, run against tools/tests/wowmock.lua. Each test gets a fresh Lua state.
local M = Mock
local ns

local function eq(actual, expected, what)
	if actual ~= expected then
		error(("%s: expected %s, got %s"):format(what or "value", tostring(expected), tostring(actual)), 2)
	end
end

local function truthy(value, what)
	if not value then error((what or "value") .. ": expected something true, got " .. tostring(value), 2) end
end

-- The addon runs in an environment that passes everything through to the real globals but notes
-- each name it reads or writes, so `run.py --globals` can list every client API it depends on.
GLOBAL_READS, GLOBAL_WRITES = {}, {}
TRACKED = setmetatable({}, {
	__index = function(_, key)
		GLOBAL_READS[key] = true
		return _G[key]
	end,
	__newindex = function(_, key, value)
		GLOBAL_WRITES[key] = true
		_G[key] = value
	end,
})

-- Loads the addon the way the client does: every file in the .toc, in order, sharing one table.
-- `setup` is the character's saved profiles (GamepadUnlockedSetupDB), `account` the account's.
local function Load(saved, character, setup, account)
	GamepadUnlockedDB = saved
	GamepadUnlockedCharacterDB = character
	GamepadUnlockedSetupDB = setup
	GamepadUnlockedAccountDB = account
	ns = {}
	for line in ReadFile("GamepadUnlocked/GamepadUnlocked.toc"):gmatch("[^\r\n]+") do
		if line ~= "" and not line:match("^#") then
			local chunk = assert(loadstring(ReadFile("GamepadUnlocked/" .. line), "@GamepadUnlocked/" .. line))
			setfenv(chunk, TRACKED)
			chunk("GamepadUnlocked", ns)
		end
	end
	M.Fire("ADDON_LOADED", "GamepadUnlocked")
	M.Fire("PLAYER_LOGIN")
	M.Fire("PLAYER_ENTERING_WORLD")
	return ns
end

local function Binding(key)
	local binding = M.bindings[key]
	return binding and (binding.kind .. ":" .. binding.target) or nil
end

local function Used()
	local slots = {}
	for i, use in ipairs(M.used) do slots[i] = use.slot end
	return table.concat(slots, ",")
end

local function Printed(pattern)
	for _, line in ipairs(M.printed) do
		if line:find(pattern) then return true end
	end
	return false
end

local function OtherCharacter(saved)
	GamepadUnlockedCharacterDB = saved
	M.Fire("ADDON_LOADED", "GamepadUnlocked")
	M.Fire("PLAYER_LOGIN")
end

local function Slots(set)
	local out = {}
	for index = 1, 8 do out[index] = tostring(ns.Buttons:GetSlot(set, index) or "-") end
	return table.concat(out, " ")
end

-- Opens a settings page the way the settings window does: by showing it.
local function Open(panel)
	panel:Hide()
	panel:Show()
end

TESTS = {}
-- A scenario also fails if the addon reported an error to the game along the way (the addon
-- catches errors in its event handlers so that one bad handler cannot stop the rest), unless
-- the scenario is about exactly that and says so with M.expectErrors.
local function test(name, fn)
	TESTS[#TESTS + 1] = { name = name, fn = function()
		local ok, problem = xpcall(fn, function(e) return debug.traceback(tostring(e), 2) end)
		if not M.expectErrors and #M.luaErrors > 0 then
			error("the addon raised an error: " .. M.luaErrors[1] .. (ok and "" or "\nand then: " .. tostring(problem)), 0)
		end
		if not ok then error(problem, 0) end
	end }
end

---------------------------------------------------------------------------
-- The state drivers that follow the stance or form: the only ones Gamepad Unlocked registers.
local function StanceDrivers()
	return M.drivers
end

test("slots match Blizzard's controller-bar layout", function()
	Load()
	eq(Slots(1), "189 190 191 192 193 194 195 196", "LT set")
	eq(Slots(2), "197 198 199 200 201 202 203 204", "RT set")
	eq(Slots(3), "205 206 207 208 209 210 211 212", "LT+RT set")
	eq(Slots(0), "181 182 183 184 - - - -", "no-trigger set (face buttons are commands by default)")
end)

test("default bindings: D-pad slots, Interact / mouse cursor / Cancel / Jump", function()
	Load()
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "left trigger")
	eq(Binding("PADRTRIGGER"), "click:GamepadUnlockedTrigger2", "right trigger")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedKey0_1", "d-pad left")
	eq(Binding("PADDUP"), "click:GamepadUnlockedKey0_2", "d-pad up")
	eq(Binding("PADDRIGHT"), "click:GamepadUnlockedKey0_3", "d-pad right")
	eq(Binding("PADDDOWN"), "click:GamepadUnlockedKey0_4", "d-pad down")
	eq(Binding("PAD3"), "cmd:INTERACTTARGET", "X = interact")
	eq(Binding("PAD4"), "click:GamepadUnlockedMouse", "Y = mouse cursor on / off, through the secure mouse button")
	eq(Binding("PAD2"), "cmd:TOGGLEGAMEMENU", "B = cancel")
	eq(Binding("PAD1"), "cmd:JUMP", "A = jump")
end)

test("while auto attack swings, Interact stays on the enemy; once it stops, Interact loots again", function()
	Load()
	eq(Binding("PAD3"), "cmd:INTERACTTARGET", "X = Interact")
	eq(M.cvars.SoftTargetWithLocked, "1", "the game's own: a corpse nearby wins over the target")
	M.EnterCombat()
	M.Fire("PLAYER_ENTER_COMBAT")
	eq(M.cvars.SoftTargetWithLocked, "0", "swinging, in the fight: Interact stays on the enemy")
	eq(Binding("PAD3"), "cmd:INTERACTTARGET", "and X is still the game's Interact, never anything else")
	M.Fire("PLAYER_LEAVE_COMBAT")
	eq(M.cvars.SoftTargetWithLocked, "1", "the enemy died, still in the fight: the corpse can be looted, whoever is targeted next")
	M.Fire("PLAYER_ENTER_COMBAT")
	M.LeaveCombat()
	eq(M.cvars.SoftTargetWithLocked, "0", "the fight's end alone changes nothing while the swing goes on")
	M.Fire("PLAYER_LEAVE_COMBAT")
	eq(M.cvars.SoftTargetWithLocked, "1", "the swing stopped")
	SlashCmdList.GAMEPADUNLOCKED("off")
	M.Fire("PLAYER_ENTER_COMBAT")
	eq(M.cvars.SoftTargetWithLocked, "1", "Gamepad Unlocked switched off: left alone")
	M.Fire("PLAYER_LEAVE_COMBAT")
end)

test("a key casts once, on press; the button looks held meanwhile and springs back, in combat too", function()
	Load()
	M.actions[182] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local fc = M.frames.GamepadUnlockedButton0_2.fc
	eq(fc.pressShade:GetAlpha(), 0, "not held to begin with")
	eq(fc.icon.calls.SetTexCoord[1], 0.07, "a square icon is cropped at rest")
	M.EnterCombat()
	M.KeyDown("PADDUP")
	eq(Used(), "182", "cast on press")
	eq(fc.pressShade:GetAlpha(), 1, "held look, at once")
	truthy(fc.base.calls.SetTexCoord[1] < 0, "art drawn smaller while held")
	truthy(fc.icon.calls.SetTexCoord[1] < 0.07, "icon drawn smaller while held")
	M.KeyUp("PADDUP")
	eq(Used(), "182", "no second cast on release")
	M.Advance(0.05)
	truthy(fc.pressShade:GetAlpha() > 0 and fc.pressShade:GetAlpha() < 1, "springing back")
	M.Advance(0.2)
	eq(fc.pressShade:GetAlpha(), 0, "back to rest")
	eq(fc.base.calls.SetTexCoord[1], 0, "art back to full size")
	eq(fc.icon.calls.SetTexCoord[1], 0.07, "icon back to its crop")
	M.LeaveCombat()
end)

test("a key casts on press even with the game's 'cast on key down' switched off", function()
	M.cvars.ActionButtonUseKeyDown = "0"
	Load()
	M.KeyDown("PADDUP")
	eq(Used(), "182", "cast on press, like Blizzard's own controller buttons")
	M.KeyUp("PADDUP")
	eq(Used(), "182", "nothing more on release")
end)

test("in combat the game seals a cooldown's numbers, and the sweep of what was just used still shows at once", function()
	Load()
	local cooldown = M.frames.GamepadUnlockedButton0_2.fc.cooldown
	M.actions[182] = { texture = "kick", spell = 1766, cooldownOnUse = 10 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	eq(cooldown.__cooldown, nil, "no cooldown yet")
	M.EnterCombat()
	truthy(issecretvalue(C_ActionBar.GetActionCooldown(182).duration), "this model seals the numbers in combat")
	M.KeyDown("PADDUP")
	-- No time has passed, and (checked after every test) nothing was refused or raised an error.
	truthy(cooldown.__cooldown, "cooldown showing at once")
	eq(cooldown.__cooldown[2], 10, "its duration")
	M.KeyUp("PADDUP")
	M.LeaveCombat()
end)

test("a cooldown shows the same way on a client that seals nothing", function()
	M.secretRestrictions = false
	Load()
	local cooldown = M.frames.GamepadUnlockedButton0_2.fc.cooldown
	M.actions[182] = { texture = "kick", cooldownOnUse = 10 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	M.EnterCombat()
	M.Tap("PADDUP")
	eq(cooldown.__cooldown and cooldown.__cooldown[2], 10, "cooldown showing")
	M.LeaveCombat()
end)

for _, event in ipairs({ "SPELL_UPDATE_COOLDOWN", "ACTIONBAR_UPDATE_COOLDOWN" }) do
	test("a cooldown shows when " .. event .. " is the only event the game raises for it", function()
		M.cooldownEvents = { event }
		Load()
		local cooldown = M.frames.GamepadUnlockedButton0_2.fc.cooldown
		M.actions[182] = { texture = "gouge", cooldownOnUse = 10 }
		M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
		M.EnterCombat()
		M.Tap("PADDUP")
		eq(cooldown.__cooldown and cooldown.__cooldown[2], 10, "cooldown showing")
		M.LeaveCombat()
	end)
end

test("an item's cooldown is picked up from the bag event", function()
	Load()
	local cooldown = M.frames.GamepadUnlockedButton0_2.fc.cooldown
	M.actions[182] = { texture = "potion" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	M.EnterCombat()
	M.actions[182].cooldown = { M.now, 120 }
	M.Fire("BAG_UPDATE_COOLDOWN")
	eq(cooldown.__cooldown and cooldown.__cooldown[2], 120, "potion cooldown showing")
	M.LeaveCombat()
end)

test("a cooldown that is reset early comes off the button with the next event, in combat too", function()
	Load()
	local cooldown = M.frames.GamepadUnlockedButton0_2.fc.cooldown
	M.actions[182] = { texture = "gouge", cooldownOnUse = 10 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	M.EnterCombat()
	M.Tap("PADDUP")
	truthy(cooldown.__cooldown, "running")
	M.actions[182].cooldown = nil
	M.Fire("SPELL_UPDATE_COOLDOWN", 182)
	eq(cooldown.__cooldown, nil, "cleared")
	M.LeaveCombat()
end)

test("the bar does not poll: no cooldown is read unless the game raises an event", function()
	Load()
	M.actions[182] = { texture = "kick" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local readings = 0
	local read = C_ActionBar.GetActionCooldown
	C_ActionBar.GetActionCooldown = function(slot)
		readings = readings + 1
		return read(slot)
	end
	M.Tap("PADDUP")
	for _ = 1, 60 do M.Advance(0.05) end -- three seconds
	eq(readings, 0, "readings with no event")
	M.Fire("SPELL_UPDATE_COOLDOWN", 182)
	C_ActionBar.GetActionCooldown = read
	eq(readings, 1, "one reading per filled slot per event")
end)

test("a charge count is passed on while it is sealed, never read", function()
	Load()
	M.actions[182] = { texture = "bandage", count = "5" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local count = M.frames.GamepadUnlockedButton0_2.fc.count
	eq(count:GetText(), "5", "plain out of combat")
	M.EnterCombat()
	M.actions[182].count = "4"
	M.Fire("BAG_UPDATE")
	truthy(M.IsSealed(count:GetText()), "handed to the font string still sealed")
	eq(M.Unseal(count:GetText()), "4", "and it is the new count")
	M.LeaveCombat()
end)

test("a button that cannot be drawn is reported, not hidden, and the buttons after it still update", function()
	Load()
	M.actions[182] = { texture = "kick" }
	M.actions[183] = { texture = "gouge" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 0)
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Errors since login: none"), "status says so while there are none")
	local read = C_ActionBar.GetActionCooldown
	C_ActionBar.GetActionCooldown = function(slot)
		if slot == 182 then error("the game changed its mind about slot 182") end
		return read(slot)
	end
	M.actions[183].cooldown = { M.now, 10 }
	M.expectErrors = true
	M.Fire("SPELL_UPDATE_COOLDOWN", 183)
	M.Fire("SPELL_UPDATE_COOLDOWN", 183)
	C_ActionBar.GetActionCooldown = read
	eq(M.frames.GamepadUnlockedButton0_3.fc.cooldown.__cooldown[2], 10, "the button after the failing one")
	eq(#M.luaErrors, 2, "every error reached the game's error handler")
	truthy(M.luaErrors[1]:find("changed its mind"), "with its text")
	local said = 0
	for _, line in ipairs(M.printed) do
		if line:find("Something went wrong inside Gamepad Unlocked") then said = said + 1 end
	end
	eq(said, 1, "said in chat, once")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("2 time%(s%): .*changed its mind"), "status lists it with how often it happened")
end)

test("an error in one event handler does not stop the other handlers of that event", function()
	Load()
	local ran = false
	ns.On("PLAYER_TARGET_CHANGED", function() error("first handler fails") end)
	ns.On("PLAYER_TARGET_CHANGED", function() ran = true end)
	M.expectErrors = true
	M.Fire("PLAYER_TARGET_CHANGED")
	truthy(ran, "second handler ran")
	truthy(M.luaErrors[1]:find("first handler fails"), "and the error was reported")
end)

test("/gpu trace records what the game says about a used ability, and never touches a sealed value", function()
	Load()
	M.actions[182] = { texture = "kick", spell = 1766, cooldownOnUse = 10 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	SlashCmdList.GAMEPADUNLOCKED("trace")
	truthy(Printed("Recording for 20 seconds"), "says that it started")
	M.EnterCombat()
	M.Advance(0.5)
	M.KeyDown("PADDUP")
	M.KeyUp("PADDUP")
	M.Advance(0.3)
	M.Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-1", 1766)
	M.Fire("UNIT_SPELLCAST_SUCCEEDED", "target", M.Seal("Cast-2"), M.Seal(99)) -- someone else's: not asked for
	M.Fire("UNIT_SPELLCAST_SUCCEEDED", "party1", "Cast-3", 424242)
	M.Fire("BAG_UPDATE_COOLDOWN")
	M.Fire("SPELL_UPDATE_COOLDOWN", M.Seal(1766)) -- an event may carry a sealed value too
	M.LeaveCombat()
	SlashCmdList.GAMEPADUNLOCKED("trace")
	local window = M.frames.GamepadUnlockedTrace
	truthy(window and window:IsShown(), "the box is up")
	local text = window.edit:GetText()
	local function Has(pattern, what)
		truthy(text:find(pattern), what .. " in:\n" .. text)
	end
	Has("Gamepad Unlocked test, game interface 16001, out of combat", "the header")
	Has("seals combat values from addons: yes, but cooldowns are not sealed right now", "what the client says about sealing")
	Has("PLAYER_REGEN_DISABLED", "combat starting")
	Has("SPELL_UPDATE_COOLDOWN 1766", "the cooldown event and its spell")
	Has("ACTIONBAR_UPDATE_COOLDOWN", "the action bar event")
	Has("USED [^\n]*slot 182, spell 1766, in combat", "the press")
	Has("slot: running, sealed | spell: running, sealed | sweep: showing, sealed", "what the game and the button said, sealed")
	Has("UNIT_SPELLCAST_SUCCEEDED 1766", "the player's cast")
	Has("BAG_UPDATE_COOLDOWN\n[^\n]*SPELL_UPDATE_COOLDOWN sealed", "a sealed event value is written as such")
	Has("PLAYER_REGEN_ENABLED\n[^\n]*right after: slot: running, 10.0s", "the numbers once the fight is over")
	eq(text:find("<sealed>", 1, true), nil, "no sealed value was turned into text")
	eq(select(2, text:gsub("UNIT_SPELLCAST_SUCCEEDED", "")), 1, "nobody else's casts, sealed or not")
	eq(ns.Trace.active, false, "stopped")
	eq(#M.events.UNIT_SPELLCAST_SUCCEEDED, 0, "and no longer listening")
end)

test("/gpu trace stops by itself, and does nothing at all while it is off", function()
	Load()
	M.actions[182] = { texture = "kick", cooldownOnUse = 10 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	M.Tap("PADDUP")
	eq(M.frames.GamepadUnlockedTrace, nil, "no box before it is ever used")
	eq(M.events.UNIT_SPELLCAST_SENT, nil, "not listening while off")
	SlashCmdList.GAMEPADUNLOCKED("trace")
	eq(ns.Trace.active, true, "recording")
	M.Tap("PADDUP")
	M.Advance(10)
	eq(ns.Trace.active, true, "still recording after ten seconds")
	M.Advance(11)
	eq(ns.Trace.active, false, "stopped after twenty")
	truthy(Printed("Trace ready"), "and said so")
	truthy(M.frames.GamepadUnlockedTrace.edit:GetText():find("USED"), "with what it saw")
end)

test("cooldown numbers are on by default, skip the global cooldown, and can be switched off", function()
	Load()
	M.actions[182] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local cooldown = M.frames.GamepadUnlockedButton0_2.fc.cooldown
	eq(cooldown.__calls.SetHideCountdownNumbers[1], false, "numbers shown")
	truthy(cooldown.__calls.SetMinimumCountdownDuration[1] > 1500, "not for a 1.5 second global cooldown")
	SlashCmdList.GAMEPADUNLOCKED("numbers off")
	eq(ns.db.cooldownNumbers, false, "saved")
	eq(cooldown.__calls.SetHideCountdownNumbers[1], true, "numbers hidden")
	SlashCmdList.GAMEPADUNLOCKED("numbers on")
	eq(cooldown.__calls.SetHideCountdownNumbers[1], false, "and back")
end)

test("a held button does not stay looking pressed when its key moves to another set", function()
	Load()
	M.actions[182] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local fc = M.frames.GamepadUnlockedButton0_2.fc
	M.KeyDown("PADDUP")
	eq(fc.pressShade:GetAlpha(), 1, "held")
	M.KeyDown("PADLTRIGGER") -- the D-pad now belongs to the left set
	M.Advance(0.3)
	eq(fc.pressShade:GetAlpha(), 0, "let go")
	M.KeyUp("PADDUP")
	M.KeyUp("PADLTRIGGER")
end)

test("command buttons look held while their key is down, but only with no trigger held", function()
	Load()
	local jump = ns.Buttons.role[8].fc
	M.KeyDown("PAD1")
	M.Advance(0.016)
	eq(jump.pressShade:GetAlpha(), 1, "held")
	M.KeyUp("PAD1")
	M.Advance(0.016)
	M.Advance(0.3)
	eq(jump.pressShade:GetAlpha(), 0, "released")
	M.KeyDown("PADRTRIGGER")
	M.KeyDown("PAD1") -- A now belongs to the right set
	M.Advance(0.016)
	eq(jump.pressShade:GetAlpha(), 0, "the Jump button is not what was pressed")
	eq(M.frames.GamepadUnlockedButton2_8.fc.pressShade:GetAlpha(), 1, "the right set's button is")
	M.KeyUp("PAD1")
	M.KeyUp("PADRTRIGGER")
end)

-- The colour a texture was last given, as text.
local function Colour(region)
	local c = region.calls.SetVertexColor
	return c and ("%.2f %.2f %.2f"):format(c[1], c[2], c[3]) or "none"
end
local GREEN, BLUE, PURPLE = "0.25 1.00 0.30", "0.00 0.44 0.87", "0.64 0.21 0.93"

test("the ring around an equipped item has the colour of the item's rarity", function()
	Load()
	M.itemQuality[900] = 3 -- a rare item
	M.actions[182] = { texture = "icon", equipped = true, item = 900 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local ring = M.frames.GamepadUnlockedButton0_2.fc.equipped
	eq(ring:GetAlpha(), 1, "ring shown")
	eq(Colour(ring), BLUE, "blue for a rare item, where 1.2.0 drew every ring green")
	M.itemQuality[900] = 4
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	eq(Colour(ring), PURPLE, "purple for an epic one")
	M.actions[182].equipped = false
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	eq(ring:GetAlpha(), 0, "no ring once it is no longer equipped")
	M.actions[182] = nil
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	eq(ring:GetAlpha(), 0, "nor on an empty slot")
end)

test("an item the game has not loaded yet is ringed green until it has", function()
	Load()
	M.actions[182] = { texture = "icon", equipped = true, item = 901 }
	M.actions[183] = { texture = "icon", equipped = true, item = 902 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 0)
	local ring, other = M.frames.GamepadUnlockedButton0_2.fc.equipped, M.frames.GamepadUnlockedButton0_3.fc.equipped
	eq(ring:GetAlpha(), 1, "ring shown")
	eq(Colour(ring), GREEN, "the green of the regular action bars meanwhile")
	M.itemQuality[901], M.itemQuality[902] = 3, 4
	M.Fire("GET_ITEM_INFO_RECEIVED", 902, true)
	eq(Colour(ring), GREEN, "another item's arrival does not touch it")
	eq(Colour(other), PURPLE, "only the ring that was waiting for that item")
	M.Fire("GET_ITEM_INFO_RECEIVED", 901, true)
	eq(Colour(ring), BLUE, "its own arrival colours it")
	M.itemQuality[901] = 4
	M.Fire("GET_ITEM_INFO_RECEIVED", 901, true)
	eq(Colour(ring), BLUE, "and after that the event is no longer of interest")
end)

test("an equipped item used through a macro keeps the green ring", function()
	Load()
	M.itemQuality[7] = 4 -- an item that happens to have the macro's number
	M.actions[182] = { texture = "icon", equipped = true, macro = 7 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local ring = M.frames.GamepadUnlockedButton0_2.fc.equipped
	eq(ring:GetAlpha(), 1, "ring shown")
	eq(Colour(ring), GREEN, "green: a macro's number is not an item")
end)

test("on a client that seals what is in a slot, the ring stays green and nothing fails", function()
	M.sealActionInfo = true
	Load()
	M.itemQuality[900] = 3
	M.actions[182] = { texture = "icon", equipped = true, item = 900, current = true }
	M.EnterCombat()
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local button = M.frames.GamepadUnlockedButton0_2
	eq(button.fc.equipped:GetAlpha(), 1, "ring shown")
	eq(Colour(button.fc.equipped), GREEN, "green, without reading the sealed item")
	eq(button:GetChecked(), true, "and the rest of the button was still drawn")
	M.LeaveCombat()
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	eq(Colour(button.fc.equipped), BLUE, "the rarity colour once the item can be read")
end)

test("a key released after its trigger still ends on the button it started on", function()
	Load()
	M.KeyDown("PADLTRIGGER")
	M.KeyDown("PAD1")
	M.KeyUp("PADLTRIGGER")
	M.KeyUp("PAD1")
	eq(Used(), "196", "one cast")
	eq(M.frames.GamepadUnlockedButton1_8:GetButtonState(), "NORMAL", "not left looking pushed")
	eq(#M.commands, 0, "no stray jump")
end)

test("the mouse acts on release, so a drag can pick the action up first", function()
	Load()
	M.actions[189] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 189)
	local button = M.frames.GamepadUnlockedButton1_1
	eq(M.Click(button, "LeftButton", true), false, "press is not delivered")
	eq(M.Click(button, "LeftButton", false), true, "release is")
	eq(Used(), "189", "cast once, on release")
end)

test("drag and drop follows the action bar lock and never runs in combat", function()
	Load()
	M.actions[189] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 189)
	local button = M.frames.GamepadUnlockedButton1_1
	button:GetScript("OnDragStart")(button)
	eq(#M.picked, 0, "locked bars need the modifier")
	M.pickupModifier = true
	button:GetScript("OnDragStart")(button)
	eq(M.picked[1], 189, "picked up with the modifier")

	local target = M.frames.GamepadUnlockedButton2_3
	target:GetScript("OnReceiveDrag")(target)
	eq(M.placed[1], 199, "dropped on another slot")

	M.EnterCombat()
	button:GetScript("OnDragStart")(button)
	M.cursor = "spell"
	target:GetScript("OnReceiveDrag")(target)
	eq(#M.picked, 1, "no pick-up in combat")
	eq(#M.placed, 1, "no drop in combat")
	eq(#M.errors, 2, "the player is told why")
	M.LeaveCombat()
end)

test("buttons draw what is in their slot and follow changes", function()
	Load()
	local button = M.frames.GamepadUnlockedButton2_5
	eq(button.fc.icon:GetAlpha(), 0, "empty: no icon")
	eq(button.fc.glyph:GetAlpha(), 0.5, "empty: its symbol")

	M.actions[201] = { texture = "fireball", count = "3", cooldown = { 10, 5 }, text = "aa", current = true }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 201)
	eq(button.fc.icon:GetTexture(), "fireball", "icon")
	eq(button.fc.icon:GetAlpha(), 1, "icon visible")
	eq(button.fc.glyph:GetAlpha(), 0, "glyph out of the way")
	eq(button.fc.count:GetText(), "3", "count")
	eq(button.fc.name:GetText(), "aa", "macro name")
	eq(button.fc.cooldown.__cooldown[2], 5, "cooldown running")
	eq(button:GetChecked(), true, "checked while current")

	M.actions[201].usable, M.actions[201].noMana = false, true
	M.Fire("ACTION_USABLE_CHANGED", { { slot = 201, usable = false, noMana = true } })
	eq(button.fc.icon.calls.SetVertexColor[3], 1, "blue tint when out of mana")
	M.Fire("ACTION_RANGE_CHECK_UPDATE", 201, false, true)
	eq(button.fc.icon.calls.SetVertexColor[1], 0.9, "red tint when out of range")

	M.actions[201] = nil
	M.Fire("ACTIONBAR_SLOT_CHANGED", 201)
	eq(button.fc.icon:GetAlpha(), 0, "emptied")
	eq(button.fc.cooldown.__cooldown, nil, "cooldown cleared")
end)

-- What a Druid's bar shows in each form, with everything on automatic.
local CASTER = { [0] = "181 182 183 184 - - - -", "185 186 187 188 189 190 191 192", "193 194 195 196 197 198 199 200", "201 202 203 204 205 206 207 208" }

-- The button of the "Change with stance" row: the one whose tooltip has that title.
local function StanceButton()
	Open(ns.Options.panel)
	for _, frame in ipairs(M.all) do
		local enter = frame.GetText and frame:GetScript("OnEnter")
		if enter and frame:GetParent() == ns.Options.panel then
			GameTooltip.lines = {}
			enter(frame)
			if GameTooltip.lines[1] == "Change with stance" then return frame end
		end
	end
end

test("switching off hands everything back, switching on restores it", function()
	M.cvars.GamePadEnable = "0" -- a player who had controller input switched off
	Load()
	eq(M.cvars.GamePadEnable, "1", "controller input on")
	eq(M.cvars.SoftTargetInteract, "3", "interact key on")
	eq(M.cvars.SoftTargetInteractRange, "20.000000", "gamepad reach")
	eq(M.cvars.GamePadEmulateShift, "none", "left trigger no longer stands in for Shift")
	SlashCmdList.GAMEPADUNLOCKED("off")
	eq(next(M.bindings), nil, "no bindings left")
	eq(M.frames.GamepadUnlockedBar:IsShown(), false, "bar hidden")
	eq(M.cvars.GamePadEnable, "0", "controller input back to the player's value")
	eq(M.cvars.SoftTargetInteract, "1", "interact key back")
	eq(M.cvars.SoftTargetInteractRange, "10.000000", "reach back")
	eq(M.cvars.GamePadEmulateShift, "PADLTRIGGER", "Shift stand-in back")
	for slot, refs in pairs(M.rangeRefs) do eq(refs, 0, "range checks released for slot " .. slot) end
	eq(#M.drivers, 0, "no drivers left")

	SlashCmdList.GAMEPADUNLOCKED("on")
	eq(Binding("PAD1"), "cmd:JUMP", "bound again")
	truthy(M.frames.GamepadUnlockedBar:IsShown(), "bar back")
	eq(M.cvars.GamePadEnable, "1", "controller input on again")
	eq(M.rangeRefs[189], 1, "range checks asked for again, once")
end)

test("logging out restores the player's console variables, but not ones they changed since", function()
	M.cvars.GamePadEnable = "0"
	Load()
	M.cvars.SoftTargetInteractArc = "2" -- the player changed it mid-session
	M.Fire("PLAYER_LOGOUT")
	eq(M.cvars.GamePadEnable, "0", "restored")
	eq(M.cvars.SoftTargetInteract, "1", "restored")
	eq(M.cvars.SoftTargetInteractRange, "10.000000", "restored, though the client reformats the number")
	eq(M.cvars.GamePadEmulateShift, "PADLTRIGGER", "restored")
	eq(M.cvars.SoftTargetInteractArc, "2", "the player's newer choice stands")
	eq(next(ns.db.cvarBackup), nil, "nothing left to restore")
end)

test("a console variable the player already had on is left alone", function()
	M.cvars.GamePadEnable = "1"
	Load()
	M.Fire("PLAYER_LOGOUT")
	eq(M.cvars.GamePadEnable, "1", "still on")
end)

test("leaving the game in the middle of a fight asks nothing the game refuses, and keeps what is owed", function()
	Load()
	eq(M.cvars.SoftTargetInteract, "3", "Interact on")
	eq(M.cvars.SoftTargetInteractRange, "20.000000", "with the wider reach")
	M.gameCVarRule = true
	M.EnterCombat()
	M.Fire("PLAYER_LOGOUT") -- a reload of the interface, or the game closed, with the fight still on
	eq(#M.refusedCVars, 0, "nothing was asked that the game refuses: " .. table.concat(M.refusedCVars, ", "))
	eq(#ns.GetProblems(), 0, "so there is no refusal to report")
	eq(M.cvars.SoftTargetInteract, "3", "a guarded variable stays as it is: it cannot be put back now")
	eq(M.cvars.SoftTargetInteractRange, "20.000000", "the other too")
	eq(ns.db.cvarBackup.SoftTargetInteract, "1", "and the player's own value is not forgotten")
	eq(ns.db.cvarBackup.SoftTargetInteractRange, "10.000000", "neither is this one")
	eq(ns.db.cvarApplied.SoftTargetInteract, "3", "nor what it was changed to")
	eq(M.cvars.interactKeyWarningTutorial, "0", "a variable the game does not guard goes back as before")
	eq(M.cvars.GamePadEmulateShift, "PADLTRIGGER", "all of them")
	eq(ns.db.cvarBackup.GamePadEmulateShift, nil, "with nothing left owing")

	-- The next login, out of the fight. The game kept the two as they were left.
	M.combat = false
	M.Fire("ADDON_LOADED", "GamepadUnlocked")
	M.Fire("PLAYER_LOGIN")
	eq(M.cvars.SoftTargetInteract, "3", "still on")
	eq(ns.db.cvarBackup.SoftTargetInteract, "1", "and the player's own value is still known")
	SlashCmdList.GAMEPADUNLOCKED("off")
	eq(M.cvars.SoftTargetInteract, "1", "so switching Gamepad Unlocked off puts it back")
	eq(M.cvars.SoftTargetInteractRange, "10.000000", "and the reach")
	eq(next(ns.db.cvarBackup), nil, "nothing left to restore")
	eq(#ns.GetProblems(), 0, "and the game refused nothing on the way")
end)

test("a guarded console variable is not changed in a fight, and is when the fight ends", function()
	Load()
	M.gameCVarRule = true
	M.EnterCombat()
	ns.db.interactReach = false -- the wider reach is switched off: the variable is to go back
	ns.db.frontTargeting = true -- and one the game does not guard is to change
	ns.CVars:Apply()
	eq(#M.refusedCVars, 0, "the game was asked nothing it refuses")
	eq(M.cvars.SoftTargetInteractRange, "20.000000", "the guarded one waits")
	eq(ns.db.cvarBackup.SoftTargetInteractRange, "10.000000", "with the player's own value kept")
	eq(M.cvars.SoftTargetEnemyArc, "1", "the other is changed at once")
	truthy(ns.CVars.waiting.SoftTargetInteractRange, "and the wait is noted")
	local said = false
	for _, line in ipairs(ns.CVars:Describe()) do
		said = said or line:find("SoftTargetInteractRange = 20.000000 .*a change waits for the fight to end") ~= nil
	end
	truthy(said, "the status says what is waiting")
	M.LeaveCombat()
	eq(M.cvars.SoftTargetInteractRange, "10.000000", "the fight is over: it goes back")
	eq(ns.CVars.waiting.SoftTargetInteractRange, nil, "nothing waits any more")
	eq(ns.db.cvarBackup.SoftTargetInteractRange, nil, "and nothing is owed")
	eq(#ns.GetProblems(), 0, "no refusal in all of it")
end)

test("a guarded console variable that is to be set in a fight waits too", function()
	Load()
	ns.db.softInteract = false
	ns.Refresh()
	eq(M.cvars.SoftTargetInteract, "1", "Interact left to the game")
	M.gameCVarRule = true
	M.EnterCombat()
	ns.db.softInteract = true
	ns.CVars:Apply()
	eq(#M.refusedCVars, 0, "the game was asked nothing it refuses")
	eq(M.cvars.SoftTargetInteract, "1", "not set in the fight")
	eq(ns.db.cvarBackup.SoftTargetInteract, nil, "and nothing is noted as changed")
	eq(ns.db.cvarApplied.SoftTargetInteract, nil, "since nothing was")
	eq(M.cvars.interactKeyWarningTutorial, "1", "what the game does not guard is set")
	truthy(ns.CVars.waiting.SoftTargetInteract, "the wait is noted")
	M.LeaveCombat()
	eq(M.cvars.SoftTargetInteract, "3", "set when the fight ends")
	eq(ns.db.cvarBackup.SoftTargetInteract, "1", "with the player's own value noted then")
	eq(ns.CVars.waiting.SoftTargetInteract, nil, "and nothing waits any more")
end)

test("the game is asked which console variables it guards, and its answer counts beside the two known ones", function()
	M.guardedCVars.SoftTargetEnemyArc = true -- a later build guards one more
	Load()
	M.gameCVarRule = true
	M.EnterCombat()
	ns.db.frontTargeting = true
	ns.CVars:Apply()
	eq(#M.refusedCVars, 0, "it is not asked for in a fight")
	eq(M.cvars.SoftTargetEnemyArc, "2", "and waits")
	M.LeaveCombat()
	eq(M.cvars.SoftTargetEnemyArc, "1", "until the fight ends")
	local said = false
	for _, line in ipairs(ns.CVars:Describe()) do
		said = said or line:find("SoftTargetEnemyArc = 1 .*the game lets no addon change it in a fight") ~= nil
	end
	truthy(said, "the status marks the guarded ones")
end)

test("a client that does not say which console variables it guards has the two known ones held all the same", function()
	M.noCVarInfo = true
	Load()
	M.gameCVarRule = true
	M.EnterCombat()
	M.Fire("PLAYER_LOGOUT")
	eq(#M.refusedCVars, 0, "nothing the game refuses was asked")
	eq(ns.db.cvarBackup.SoftTargetInteract, "1", "the player's own value is kept")
	C_CVar = nil -- or has no such question at all
	M.Fire("PLAYER_LOGOUT")
	eq(#M.refusedCVars, 0, "the same")
end)

test("a console variable the game does not take a change of is marked in the status", function()
	M.deafCVars.GamePadCursorCentering = true
	M.cvars.GamePadCursorCentering = "1"
	Load()
	eq(M.cvars.GamePadCursorCentering, "1", "the game left it as it was")
	truthy(ns.CVars.untaken.GamePadCursorCentering, "which is noted")
	local said = false
	for _, line in ipairs(ns.CVars:Describe()) do
		said = said or line:find("GamePadCursorCentering = 1 .*the game did not take the last change") ~= nil
	end
	truthy(said, "and said")
	M.deafCVars.GamePadCursorCentering = nil
	ns.Refresh()
	eq(M.cvars.GamePadCursorCentering, "0", "asked again the next time the settings are applied")
	eq(ns.CVars.untaken.GamePadCursorCentering, nil, "and taken: the mark is gone")
end)

test("a button's name in other letters is the same button: nothing is changed and nothing owed", function()
	M.cvars.GamePadCursorLeftClick = "padlstick"
	Load()
	eq(M.cvars.GamePadCursorLeftClick, "padlstick", "left as the player has it")
	eq(ns.db.cvarBackup.GamePadCursorLeftClick, nil, "with nothing to put back")
end)

test("each console variable is changed under its own name, for a report of a refusal", function()
	Load()
	ns.db.softInteract = false
	ns.Refresh()
	local taken = SetCVar -- a game that refuses two of them out of a fight too, for a reason of its own
	local refuses = { SoftTargetInteract = true }
	function SetCVar(name, value)
		if refuses[name] then
			return M.Refuse()
		end
		return taken(name, value)
	end
	ns.db.softInteract = true
	ns.Refresh()
	local refusal = ns.GetProblems()[1].refusal
	eq(refusal.step, "setting SoftTargetInteract to 3", "the refusal names the variable and the value")
	truthy(refusal.where:find("CVars%.lua:%d+"), "and the line that asked: " .. tostring(refusal.where))
	truthy(ns.CVars.untaken.SoftTargetInteract, "the status marks it as not taken")
	eq(M.cvars.interactKeyWarningTutorial, "1", "the others were set")
	refuses.interactKeyWarningTutorial = true
	ns.db.softInteract = false
	ns.Refresh()
	eq(#ns.GetProblems(), 2, "one that cannot be put back is another refusal")
	eq(ns.GetProblems()[2].refusal.step, "putting interactKeyWarningTutorial back to 0", "named as what it is")
end)

test("stays idle while Blizzard's Gamepad UI mode is on", function()
	M.gamepadUI = true
	Load()
	eq(ns.IsBuilt(), false, "nothing built")
	eq(next(M.bindings), nil, "nothing bound")
	eq(M.cvars.GamePadEmulateShift, "PADLTRIGGER", "console variables untouched")
	eq(M.cvars.SoftTargetInteract, "1", "console variables untouched")
	truthy(Printed("Gamepad UI mode is on"), "says why")
end)

test("dragging the handle moves the bar, and its centre stays put when the scale changes", function()
	Load()
	local mover, bar = nil, M.frames.GamepadUnlockedBar
	SlashCmdList.GAMEPADUNLOCKED("unlock")
	mover = ns.Bars.mover
	truthy(mover:IsShown(), "handle shown")
	eq(mover.__calls.SetSize[1], 760, "handle covers the bar")
	mover:GetScript("OnDragStart")(mover)
	truthy(mover.__moving, "the handle is what moves")
	mover.__center = { 900, 400 }
	mover:GetScript("OnUpdate")(mover)
	eq(bar.__calls.SetPoint[4], 100, "the bar follows during the drag (screen is 1600 wide)")
	mover:GetScript("OnDragStop")(mover)
	eq(mover.__moving, false, "dropped")
	eq(ns.db.point[1], 100, "x from the bottom-centre")
	eq(ns.db.point[2], 400, "y")
	SlashCmdList.GAMEPADUNLOCKED("scale 2")
	eq(bar.__calls.SetPoint[4], 50, "offset divided by the scale")
	eq(bar.__calls.SetPoint[5], 200, "offset divided by the scale")
	eq(mover.__calls.SetSize[1], 1520, "handle grows with the bar")
	eq(mover.__calls.SetPoint[4], 100, "handle stays in screen units")
	SlashCmdList.GAMEPADUNLOCKED("lock")
	eq(mover:IsShown(), false, "handle hidden")
end)

test("a drag is ended when combat starts", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("unlock")
	local mover = ns.Bars.mover
	mover:GetScript("OnDragStart")(mover)
	mover.__center = { 700, 350 }
	M.EnterCombat()
	eq(mover.__moving, false, "stopped")
	eq(mover:IsShown(), false, "handle hidden in combat")
	eq(ns.db.point[1], -100, "where it was dropped is kept")
	M.LeaveCombat()
	truthy(mover:IsShown(), "handle back after combat")
end)

test("if the client is already locked down when combat is announced, the bar catches up afterwards", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("unlock")
	local mover, bar = ns.Bars.mover, M.frames.GamepadUnlockedBar
	mover:GetScript("OnDragStart")(mover)
	mover.__center = { 700, 350 }
	M.combat = true -- lockdown first, then the event: nothing protected may be touched now
	M.Fire("PLAYER_REGEN_DISABLED")
	eq(mover:IsShown(), false, "handle hidden")
	eq(bar.__calls.SetPoint[4], 0, "bar not moved during the fight")
	M.LeaveCombat()
	eq(bar.__calls.SetPoint[4], -100, "bar moved once it ended")
end)

-- A window of the game's with buttons in it, as far as Menus.lua looks at one: where each button
-- is, whether it shows, and what a click on it does.
local function FakeButton(name, parent, x, y)
	local button = CreateFrame("Button", name, parent)
	button.__center = { x, y }
	button.clicked = 0
	function button:Click()
		self.clicked = self.clicked + 1
	end
	return button
end

test("the D-pad, A and B work the quest window: accept, choose a reward, complete, close", function()
	HideUIPanel = HideUIPanel or function(frame) frame:Hide() end
	QuestFrame = CreateFrame("Frame", "QuestFrame")
	QuestFrame:Hide()
	QuestFrameDetailPanel = CreateFrame("Frame", "QuestFrameDetailPanel", QuestFrame)
	QuestFrameAcceptButton = FakeButton("QuestFrameAcceptButton", QuestFrameDetailPanel, 100, 50)
	QuestFrameDeclineButton = FakeButton("QuestFrameDeclineButton", QuestFrameDetailPanel, 300, 50)
	QuestFrameRewardPanel = CreateFrame("Frame", "QuestFrameRewardPanel", QuestFrame)
	QuestFrameRewardPanel:Hide()
	QuestFrameCompleteQuestButton = FakeButton("QuestFrameCompleteQuestButton", QuestFrameRewardPanel, 100, 50)
	local first = FakeButton("QuestInfoRewardsFrameQuestInfoItem1", QuestFrameRewardPanel, 100, 200)
	local second = FakeButton("QuestInfoRewardsFrameQuestInfoItem2", QuestFrameRewardPanel, 260, 200)
	local third = FakeButton("QuestInfoRewardsFrameQuestInfoItem3", QuestFrameRewardPanel, 100, 150)
	local given = FakeButton("QuestInfoRewardsFrameQuestInfoItem4", QuestFrameRewardPanel, 100, 100)
	first.type, second.type, third.type, given.type = "choice", "choice", "choice", "reward"
	QuestInfoRewardsFrame = { RewardButtons = { first, second, third, given } }
	Load()
	local menus = ns.Menus
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedKey0_1", "with no window open the D-pad is the bar's")

	-- The game keeps Accept switched off while the quest's text is being written out.
	QuestFrameAcceptButton.__enabled = false
	QuestFrame:Show()
	truthy(menus:IsActive(), "the quest window opened: it has the controller")
	eq(menus.focus, QuestFrameDeclineButton, "with Accept still switched off there is only Decline")
	QuestFrameAcceptButton.__enabled = true
	M.Advance(0.2)
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedMenuPadPADDLEFT", "the D-pad moves the highlight")
	eq(Binding("PAD1"), "click:GamepadUnlockedMenuPadPAD1", "A presses")
	eq(Binding("PAD2"), "click:GamepadUnlockedMenuPadPAD2", "B closes")
	eq(Binding("PADLTRIGGER"), nil, "and the bar has let go of the triggers too")
	eq(menus.focus, QuestFrameAcceptButton, "the highlight goes to Accept as soon as it can be pressed")
	truthy(M.frames.GamepadUnlockedMenuFocus:IsShown(), "and shows")
	M.Tap("PADDRIGHT")
	eq(menus.focus, QuestFrameDeclineButton, "right: Decline")
	M.Tap("PADDRIGHT")
	eq(menus.focus, QuestFrameDeclineButton, "there is nothing further right")
	M.Advance(0.2)
	eq(menus.focus, QuestFrameDeclineButton, "and once the player has moved it, the highlight stays where it was put")
	M.Tap("PADDLEFT")
	M.Tap("PAD1")
	eq(QuestFrameAcceptButton.clicked, 1, "A accepts the quest")
	eq(QuestFrameDeclineButton.clicked, 0, "and nothing else")

	-- The talk goes on in the same window: the quest is handed in and there is a reward to choose.
	QuestFrameDetailPanel:Hide()
	QuestFrameRewardPanel:Show()
	M.Advance(0.2)
	eq(menus.focus, first, "the highlight is on the first reward to choose from")
	M.Tap("PADDRIGHT")
	eq(menus.focus, second, "the one beside it")
	M.Tap("PADDLEFT")
	M.Tap("PADDDOWN")
	eq(menus.focus, third, "the row below")
	M.Tap("PADDDOWN")
	eq(menus.focus, QuestFrameCompleteQuestButton, "below the last choice comes Complete Quest: what is given anyway is passed over")
	M.Tap("PADDUP")
	eq(menus.focus, third, "and up from it the last choice")
	M.Tap("PAD1")
	eq(third.clicked, 1, "A picks the reward")
	eq(menus.focus, QuestFrameCompleteQuestButton, "and the highlight goes to Complete Quest")
	M.Tap("PAD1")
	eq(QuestFrameCompleteQuestButton.clicked, 1, "which the next A presses")

	M.EnterCombat()
	eq(menus:IsActive(), false, "a fight starts: the controller is the bar's")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedKey0_1", "with its buttons back")
	M.LeaveCombat()
	truthy(menus:IsActive(), "and the window's again when the fight is over")

	M.Tap("PAD2")
	eq(QuestFrame:IsShown(), false, "B closes the window")
	eq(menus:IsActive(), false, "which gives the controller back")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedKey0_1", "the D-pad is the bar's")
	eq(Binding("PAD3"), "cmd:INTERACTTARGET", "X is Interact")
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "and the triggers are triggers")
	eq(M.frames.GamepadUnlockedMenuFocus:IsShown(), false, "the highlight is gone")

	SlashCmdList.GAMEPADUNLOCKED("menus off")
	QuestFrame:Show()
	eq(menus:IsActive(), false, "/gpu menus off: the window is left to the mouse")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedKey0_1", "and the bar keeps its buttons")
	SlashCmdList.GAMEPADUNLOCKED("menus on")
	truthy(menus:IsActive(), "/gpu menus on, with the window open: it has the controller at once")
	QuestFrame:Hide()
	QuestFrame, QuestFrameDetailPanel, QuestFrameRewardPanel, QuestInfoRewardsFrame = nil, nil, nil, nil
	QuestFrameAcceptButton, QuestFrameDeclineButton, QuestFrameCompleteQuestButton = nil, nil, nil
end)

test("the D-pad picks where to fly on the flight master's map, and A flies there", function()
	HideUIPanel = HideUIPanel or function(frame) frame:Hide() end
	TaxiFrame = CreateFrame("Frame", "TaxiFrame")
	TaxiFrame:Hide()
	local kinds = { "CURRENT", "REACHABLE", "REACHABLE", "DISTANT", "REACHABLE" }
	local places = { { 300, 300 }, { 500, 320 }, { 320, 420 }, { 310, 310 }, { 100, 100 } }
	local nodes = {}
	for index, place in ipairs(places) do
		nodes[index] = FakeButton("TaxiButton" .. index, TaxiFrame, place[1], place[2])
		_G["TaxiButton" .. index] = nodes[index]
	end
	NumTaxiNodes = function() return #kinds end
	TaxiNodeGetType = function(index) return kinds[index] end
	Load()
	local menus = ns.Menus
	TaxiFrame:Show()
	truthy(menus:IsActive(), "the flight map has the controller")
	eq(menus.focus, nodes[3], "the highlight starts on the place nearest to where you are that can be flown to")
	M.Tap("PADDRIGHT")
	eq(menus.focus, nodes[2], "right: the place to the east")
	M.Tap("PADDLEFT")
	eq(menus.focus, nodes[3], "and back")
	M.Tap("PADDLEFT")
	eq(menus.focus, nodes[5], "left again: the place to the south-west, past the ones that cannot be flown to")
	M.Tap("PAD1")
	eq(nodes[5].clicked, 1, "A takes the flight")
	eq(nodes[1].clicked + nodes[4].clicked, 0, "where you are and where you cannot go are never pressed")
	M.Tap("PAD2")
	eq(TaxiFrame:IsShown(), false, "B closes the map")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedKey0_1", "and the bar has its buttons back")
	TaxiFrame, NumTaxiNodes, TaxiNodeGetType = nil, nil, nil
	for index = 1, #places do _G["TaxiButton" .. index] = nil end
end)

-- The game's mail window, as far as Mail.lua works it: its frames by name, and the few things the
-- game's own code does when they are pressed (Blizzard_MailFrame/MailFrame.lua). `mails` is the
-- inbox: { money =, cod =, items = }. What was asked of the game is kept in the table returned.
local function Mailbox(mails)
	local box = { looted = {}, log = {}, sent = {}, attached = {}, bags = {} }
	local function Log(what) return function() box.log[#box.log + 1] = what end end
	local function On(button, fn)
		button.Click = function(self, mouse) self.clicked = self.clicked + 1; fn(self, mouse) end
		return button
	end
	local function Field(name, parent, x, y)
		local field = FakeButton(name, parent, x, y)
		field.__kind = "EditBox"
		-- An edit box answers "" when it is empty, where a font string answers nil
		function field:GetText() return self.__text or "" end
		return field
	end
	HideUIPanel = function(frame) frame:Hide() end
	strtrim = strtrim or function(text) return (text:gsub("^%s+", ""):gsub("%s+$", "")) end
	ATTACHMENTS_MAX_SEND = 12
	MailFrame = CreateFrame("Frame", "MailFrame")
	MailFrame:Hide()
	InboxFrame = CreateFrame("Frame", "InboxFrame", MailFrame)
	SendMailFrame = CreateFrame("Frame", "SendMailFrame", MailFrame)
	SendMailFrame:Hide()
	OpenMailFrame = CreateFrame("Frame", "OpenMailFrame")
	OpenMailFrame:Hide()

	-- The inbox: a page of it
	InboxFrame.pageNum = 1
	InboxFrame.PrevPageButton = On(FakeButton("TestPrev", InboxFrame, 30, 100), function() InboxFrame.pageNum = 1; box:Update() end)
	InboxFrame.NextPageButton = On(FakeButton("TestNext", InboxFrame, 300, 100), function() InboxFrame.pageNum = 2; box:Update() end)
	InboxFrame.OpenAllMail = On(FakeButton("OpenAllMail", InboxFrame, 160, 90), Log("open all"))
	for row = 1, 7 do
		_G["MailItem" .. row] = CreateFrame("Frame", "MailItem" .. row, InboxFrame)
		_G["MailItem" .. row .. "Button"] = On(FakeButton("MailItem" .. row .. "Button", _G["MailItem" .. row], 40, 500 - row * 45), function(self)
			InboxFrame.openMailID = self.index
			box:Update()
			OpenMailFrame:Show()
		end)
	end
	GetInboxHeaderInfo = function(index)
		local mail = mails[index]
		return nil, nil, "Thrall", "Hello", mail.money or 0, mail.cod or 0, 30, mail.items
	end
	AutoLootMailItem = function(index) box.looted[#box.looted + 1] = index end

	-- A letter
	OpenMailScrollFrame = CreateFrame("Frame", "OpenMailScrollFrame", OpenMailFrame)
	OpenMailLetterButton = FakeButton("OpenMailLetterButton", OpenMailFrame, 500, 150)
	OpenMailMoneyButton = FakeButton("OpenMailMoneyButton", OpenMailFrame, 500, 150)
	OpenMailFrame.OpenMailAttachments = {}
	for slot = 1, 3 do
		OpenMailFrame.OpenMailAttachments[slot] = On(FakeButton("OpenMailAttachmentButton" .. slot, OpenMailFrame, 500 + slot * 40, 150), function(self)
			box.log[#box.log + 1] = "take " .. slot
			self:Hide()
		end)
	end
	OpenMailReplyButton = On(FakeButton("OpenMailReplyButton", OpenMailFrame, 500, 100), function()
		SendMailNameEditBox:SetText("Thrall")
		SendMailSubjectEditBox:SetText("RE: Hello")
		box:Tab(2)
	end)
	OpenMailDeleteButton = On(FakeButton("OpenMailDeleteButton", OpenMailFrame, 580, 100), Log("delete"))
	OpenMailCancelButton = On(FakeButton("OpenMailCancelButton", OpenMailFrame, 660, 100), function() OpenMailFrame:Hide() end)

	-- A new mail
	SendMailNameEditBox = Field("SendMailNameEditBox", SendMailFrame, 150, 480)
	SendMailSubjectEditBox = Field("SendMailSubjectEditBox", SendMailFrame, 190, 455)
	SendMailScrollFrame = CreateFrame("Frame", "SendMailScrollFrame", SendMailFrame)
	SendMailScrollFrame.__center = { 160, 350 }
	SendMailBodyEditBox = Field("SendMailBodyEditBox", SendMailScrollFrame, 160, 350)
	SendMailFrame.SendMailAttachments = {}
	for slot = 1, 12 do
		local button = On(FakeButton("SendMailAttachment" .. slot, SendMailFrame, 20 + ((slot - 1) % 7) * 45, slot < 8 and 220 or 180), function(_, mouse)
			if mouse == "RightButton" then box.attached[slot] = nil end
		end)
		function button:GetID() return slot end
		SendMailFrame.SendMailAttachments[slot] = button
		if slot > 7 then button:Hide() end
	end
	for index, coin in ipairs({ "Gold", "Silver", "Copper" }) do
		_G["SendMailMoney" .. coin] = Field("SendMailMoney" .. coin, SendMailFrame, index * 50, 120)
	end
	SendMailSendMoneyButton = FakeButton("SendMailSendMoneyButton", SendMailFrame, 220, 125)
	SendMailCODButton = FakeButton("SendMailCODButton", SendMailFrame, 220, 110)
	SendMailMailButton = On(FakeButton("SendMailMailButton", SendMailFrame, 200, 80), function()
		box.sent[#box.sent + 1] = { SendMailNameEditBox:GetText(), SendMailSubjectEditBox:GetText(), SendMailBodyEditBox:GetText(), SendMailMoneyGold:GetText() }
	end)
	function SendMailMailButton:IsEnabled()
		return SendMailNameEditBox:GetText() ~= "" and SendMailSubjectEditBox:GetText() ~= ""
	end
	SendMailCancelButton = FakeButton("SendMailCancelButton", SendMailFrame, 280, 80)
	HasSendMailItem = function(slot) return box.attached[slot] ~= nil end

	-- The bags: { [slot] = { name =, isBound =, isLocked = } } in the backpack
	C_Container = {
		GetContainerNumSlots = function(bag) return bag == 0 and 16 or 0 end,
		GetContainerItemInfo = function(bag, slot)
			local item = box.bags[slot]
			return item and { iconFileID = slot, stackCount = item.count or 1, isLocked = item.isLocked, isBound = item.isBound, quality = 1, hyperlink = item.name }
		end,
		PickupContainerItem = function(_, slot) box.cursor = box.bags[slot] end,
	}
	ClickSendMailItemButton = function()
		if box.cursor and not box.cursor.refused then
			for slot = 1, 12 do
				if not box.attached[slot] then
					box.attached[slot] = box.cursor.name
					box.cursor.isLocked = true
					box.cursor = nil
					return
				end
			end
		end
	end
	CursorHasItem = function() return box.cursor ~= nil end
	local clear = ClearCursor
	ClearCursor = function() box.cursor = nil; clear() end
	GameTooltip.SetBagItem = function(self, bag, slot) self.lines = { "bag item " .. slot } end

	function box:Tab(index)
		InboxFrame:SetShown(index == 1)
		SendMailFrame:SetShown(index == 2)
		MailFrameTab1:SetEnabled(index ~= 1)
		MailFrameTab2:SetEnabled(index ~= 2)
	end
	MailFrameTab1 = On(FakeButton("MailFrameTab1", MailFrame, 50, 20), function() box:Tab(1) end)
	MailFrameTab2 = On(FakeButton("MailFrameTab2", MailFrame, 120, 20), function() box:Tab(2) end)
	function box:Update()
		for row = 1, 7 do
			local button = _G["MailItem" .. row .. "Button"]
			button.index = (InboxFrame.pageNum - 1) * 7 + row
			button:SetShown(mails[button.index] ~= nil)
		end
		InboxFrame.PrevPageButton:SetEnabled(InboxFrame.pageNum > 1)
		InboxFrame.NextPageButton:SetEnabled(#mails > InboxFrame.pageNum * 7)
		if mails[InboxFrame.openMailID] then
			local mail = mails[InboxFrame.openMailID]
			OpenMailLetterButton:Hide()
			OpenMailMoneyButton:SetShown((mail.money or 0) > 0)
			for slot, button in ipairs(OpenMailFrame.OpenMailAttachments) do
				button:SetShown(slot <= (mail.items or 0))
			end
		end
	end
	box:Tab(1)
	box:Update()
	Load()
	return box
end

-- Types on the chat keyboard, as far as the mail window is concerned, and presses Y.
local function Fill(text)
	truthy(ns.Chat:IsOpen(), "the keyboard is up for the field")
	ns.Chat:SetText(text)
	M.Tap("PAD4")
	eq(ns.Chat:IsOpen() and true or false, false, "Y keeps it and puts the keyboard away")
end

test("the mailbox: the D-pad goes over the mails, A opens, X takes, Y opens all, left and right turn the page", function()
	local box = Mailbox({ { money = 5 }, { items = 2 }, { cod = 100, items = 1 }, {}, {}, {}, {}, { items = 1 } })
	local menus = ns.Menus
	MailFrame:Show()
	truthy(menus:IsActive(), "the mailbox has the controller")
	eq(menus.focus, MailItem1Button, "the highlight starts on the first mail")
	eq(Binding("PAD3"), "click:GamepadUnlockedMenuPadPAD3", "X is the window's")
	eq(Binding("PADRSHOULDER"), "click:GamepadUnlockedMenuPadPADRSHOULDER", "and RB")
	truthy(menus:HoldsKey("PADLSHOULDER"), "LB is not to be held as Ctrl meanwhile")
	truthy(M.frames.GamepadUnlockedMenuHints:IsShown(), "a strip says what the buttons do")
	M.Tap("PAD3")
	eq(box.looted[1], 1, "X takes the money of the first")
	M.Tap("PADDDOWN")
	M.Tap("PAD3")
	eq(box.looted[2], 2, "and what is in the second")
	M.Tap("PADDDOWN")
	M.Tap("PAD3")
	eq(#box.looted, 2, "one that has to be paid for is not taken")
	eq(#M.errors, 1, "which is said")
	M.Tap("PADDRIGHT")
	eq(InboxFrame.pageNum, 2, "right: the next page")
	eq(menus.focus, MailItem1Button, "which has one mail")
	M.Tap("PADDDOWN")
	eq(menus.focus, InboxFrame.OpenAllMail, "below the last mail comes Open All")
	M.Tap("PADDLEFT")
	eq(menus.focus, InboxFrame.PrevPageButton, "with the page before to its left")
	M.Tap("PAD1")
	eq(InboxFrame.pageNum, 1, "which A turns to")
	M.Tap("PAD4")
	eq(box.log[1], "open all", "Y opens all")
	M.Tap("PAD2")
	eq(MailFrame:IsShown(), false, "B closes the mailbox")
	eq(menus:IsActive(), false, "and the controller is given back")
	eq(M.frames.GamepadUnlockedMenuHints:IsShown(), false, "with the strip gone")
	eq(Binding("PAD3"), "cmd:INTERACTTARGET", "X is Interact again")
	eq(#ns.GetProblems(), 0, "no errors")
end)

test("a letter: A takes one thing, X all, Delete has to be gone to, B goes back to the same mail", function()
	local box = Mailbox({ {}, { items = 2 } })
	local menus = ns.Menus
	MailFrame:Show()
	M.Tap("PADDDOWN")
	M.Tap("PAD1")
	local things = OpenMailFrame.OpenMailAttachments
	eq(menus.focus, things[1], "the letter opens with the highlight on the first thing in it")
	M.Tap("PAD3")
	eq(box.looted[1], 2, "X takes everything in this letter")
	M.Tap("PAD1")
	eq(box.log[1], "take 1", "A takes the one")
	eq(menus.focus, things[2], "and the highlight goes to what is left")
	M.Tap("PAD1")
	eq(menus.focus, OpenMailCancelButton, "with nothing left, to Close, never to Delete")
	M.Tap("PADDLEFT")
	eq(menus.focus, OpenMailDeleteButton, "Delete is one to the left")
	M.popups.DELETE_MAIL = { which = "DELETE_MAIL" }
	local yes, no = FakeButton("TestYes", nil, 300, 300), FakeButton("TestNo", nil, 400, 300)
	function M.popups.DELETE_MAIL:GetButton(index) return index == 1 and yes or no end
	M.Advance(0.2)
	eq(menus.focus, no, "the game asks: the highlight starts on No")
	M.Tap("PADDLEFT")
	eq(menus.focus, yes, "Yes is beside it")
	M.Tap("PAD2")
	eq(M.popupAnswers[1].button, 2, "B answers No")
	eq(OpenMailFrame:IsShown(), true, "and leaves the letter open")
	M.Tap("PAD2")
	eq(OpenMailFrame:IsShown(), false, "B again closes it")
	truthy(MailFrame:IsShown(), "but not the mailbox")
	eq(menus.focus, MailItem2Button, "with the highlight on the mail it was")
	M.Ask("PARTY_INVITE")
	M.Advance(0.2)
	eq(menus.focus, MailItem2Button, "a question that is not the mailbox's is left alone")
	eq(#ns.GetProblems(), 0, "no errors")
end)

test("a new mail: the fields are written with the chat keyboard, items come from the bags, Y sends", function()
	local box = Mailbox({ {} })
	local menus = ns.Menus
	box.bags = { { name = "Linen" }, { name = "Hearthstone", isBound = true }, { name = "Wool" }, { name = "Quest thing", refused = true } }
	MailFrame:Show()
	M.Tap("PADRSHOULDER")
	truthy(SendMailFrame:IsShown(), "RB: Send Mail")
	eq(menus.focus, SendMailNameEditBox, "the highlight is on To")
	M.Tap("PAD4")
	eq(#box.sent, 0, "nothing to send yet")
	M.Tap("PAD1")
	eq(menus:IsActive(), false, "the keyboard has the controller")
	Fill("Jaina")
	eq(SendMailNameEditBox:GetText(), "Jaina", "the name is in the field")
	eq(menus.focus, SendMailSubjectEditBox, "and the highlight goes on to the subject")
	M.Tap("PAD1")
	Fill("Cloth")
	eq(menus.focus, SendMailScrollFrame, "then to the message")
	M.Tap("PAD1")
	ns.Chat:SetText("not this")
	eq(SendMailBodyEditBox:GetText(), "not this", "the field follows what is typed")
	M.Tap("PAD2")
	eq(SendMailBodyEditBox:GetText(), "", "B puts back what was there")
	eq(menus.focus, SendMailScrollFrame, "and the highlight is where it was")

	M.Tap("PAD3")
	local bags = M.frames.GamepadUnlockedMailBags
	truthy(bags:IsShown(), "X: what can be mailed")
	eq(bags.shown, 3, "without what is bound")
	M.Tap("PAD1")
	eq(box.attached[1], "Linen", "A attaches the first")
	eq(menus.focus, bags.cells[1], "what was after it moves up under the highlight")
	M.Tap("PAD1")
	eq(box.attached[2], "Wool", "which the next A attaches")
	M.Tap("PAD1")
	M.Advance(0.1)
	eq(box.attached[3], nil, "one the game refuses is not attached")
	eq(box.cursor, nil, "and does not stay on the cursor")
	M.Tap("PAD2")
	eq(bags:IsShown(), false, "B puts the bags away")
	truthy(SendMailFrame:IsShown(), "and nothing else")

	M.Tap("PADDDOWN")
	M.Tap("PADDLEFT") M.Tap("PADDLEFT") M.Tap("PADDLEFT") M.Tap("PADDLEFT")
	eq(menus.focus, SendMailAttachment1, "below the message are the attachments")
	M.Tap("PAD1")
	eq(box.attached[1], nil, "A on one takes it off")
	M.Tap("PADDDOWN")
	eq(menus.focus, SendMailMoneyGold, "below them the money")
	M.Tap("PAD1")
	eq(ns.Chat.state.layer, "symbols", "with the keyboard on its digits")
	Fill("12a")
	eq(SendMailMoneyGold:GetText(), "12", "of which only digits are kept")
	M.Tap("PADDDOWN")
	eq(menus.focus, SendMailMailButton, "then Send")
	M.Tap("PAD2")
	truthy(MailFrame:IsShown() and InboxFrame:IsShown(), "B goes back to the inbox")
	M.Tap("PADRSHOULDER")
	eq(SendMailNameEditBox:GetText(), "Jaina", "and nothing written is lost")
	M.Tap("PAD4")
	eq(table.concat(box.sent[1], "|"), "Jaina|Cloth||12", "Y sends")
	eq(#ns.GetProblems(), 0, "no errors")
end)

test("a mail's name: people are suggested, and picking one is the whole answer", function()
	Mailbox({ {} })
	AUTOCOMPLETE_LIST = { MAIL = { include = 1, exclude = 0 } }
	C_AutoComplete = { GetAutoCompleteResults = function(text)
		return text == "Ja" and { { name = "Jaina" }, { name = "Jammal" } } or {}
	end }
	MailFrame:Show()
	M.Tap("PADRSHOULDER")
	M.Tap("PAD1")
	ns.Chat:SetText("Ja")
	eq(ns.Chat.state.suggestions[1], "Jaina", "the game's own suggestions")
	ns.Chat:AcceptSuggestion(1)
	eq(ns.Chat:IsOpen() and true or false, false, "picked: the keyboard is done")
	eq(SendMailNameEditBox:GetText(), "Jaina", "and the name is in the field")
	M.Tap("PADDUP")
	M.Tap("PAD1")
	MailFrame:Hide()
	eq(ns.Chat:IsOpen() and true or false, false, "walking off from the mailbox puts the keyboard away")
	eq(ns.Menus:IsActive(), false, "and the bar has its buttons")
	eq(#ns.GetProblems(), 0, "no errors")
end)

test("a reply starts in the text, and what only a click can confirm is left to the mouse pointer", function()
	local box = Mailbox({ {} })
	local menus = ns.Menus
	MailFrame:Show()
	M.Tap("PAD1")
	eq(menus.focus, OpenMailCancelButton, "a letter with nothing in it: the highlight is on Close")
	M.Tap("PAD4")
	eq(menus.focus, SendMailScrollFrame, "Y replies, with name and subject there: on to the text")
	M.Tap("PAD4")
	eq(box.sent[1][1], "Thrall", "Y sends")
	M.Fire("SECURE_TRANSFER_CONFIRM_SEND_MAIL")
	eq(menus:IsActive(), false, "the game asks in its closed window: the controller is the bar's")
	truthy(ns.Mouse:IsOut(), "with the pointer out")
	M.Advance(0.2)
	M.Fire("MAIL_SEND_SUCCESS")
	truthy(menus:IsActive(), "answered: the mailbox has it again")
	eq(ns.Mouse:IsOut(), false, "and the pointer is put away")
	M.EnterCombat()
	eq(menus:IsActive(), false, "a fight: the controller is the bar's")
	M.LeaveCombat()
	truthy(menus:IsActive(), "and the mailbox's after it")
	eq(#ns.GetProblems(), 0, "no errors")
end)

test("with a wand equipped Interact shoots an enemy; everything else stays the game's Interact", function()
	local ranged, kinds = 100, { [100] = 19, [200] = 2 } -- a wand, a bow
	GetInventoryItemID = function(_, slot) return slot == 18 and ranged or nil end
	local instant, name = C_Item.GetItemInfoInstant, C_Spell.GetSpellName
	C_Item.GetItemInfoInstant = function(item) return item, "", "", "", 0, 2, kinds[item] end
	C_Spell.GetSpellName = function(spell) return spell == 5019 and "Shoot" or name(spell) end
	Load()
	eq(Binding("PAD3"), "cmd:INTERACTTARGET", "nobody targeted: Interact")
	M.EnterCombat()
	M.targetHarm = true
	M.RunDrivers()
	eq(Binding("PAD3"), "click:GamepadUnlockedWand1", "an enemy targeted, in a fight: shoot")
	eq(GamepadUnlockedWand1:GetAttribute("macrotext"), "/cast !Shoot", "and a second press does not stop it")
	M.Fire("START_AUTOREPEAT_SPELL")
	eq(M.cvars.SoftTargetWithLocked, "0", "shooting: stays on the enemy")
	M.Fire("PLAYER_LEAVE_COMBAT")
	eq(M.cvars.SoftTargetWithLocked, "0", "the swing's end is not the wand's")
	M.Fire("STOP_AUTOREPEAT_SPELL")
	eq(M.cvars.SoftTargetWithLocked, "1", "the wand stopped")
	M.softInteract = { harm = true, dead = true }
	M.RunDrivers()
	eq(Binding("PAD3"), "cmd:INTERACTTARGET", "a corpse nearby: loot")
	M.softInteract = {}
	M.RunDrivers()
	eq(Binding("PAD3"), "cmd:INTERACTTARGET", "someone to talk to")
	M.targetHarm, M.softInteract = false, { harm = true }
	M.RunDrivers()
	eq(Binding("PAD3"), "click:GamepadUnlockedWand2", "only an enemy nearby: target it and shoot")
	M.softInteract = nil
	M.RunDrivers()
	eq(Binding("PAD3"), "cmd:INTERACTTARGET", "nothing again")
	M.targetHarm = true
	M.RunDrivers()
	ranged = 200
	M.Fire("PLAYER_EQUIPMENT_CHANGED", 18, false)
	eq(Binding("PAD3"), "click:GamepadUnlockedWand1", "a swap in a fight waits")
	M.LeaveCombat()
	eq(Binding("PAD3"), "cmd:INTERACTTARGET", "a bow: the game's own attack")
	ranged = 100
	M.Fire("PLAYER_EQUIPMENT_CHANGED", 18, false)
	eq(Binding("PAD3"), "click:GamepadUnlockedWand1", "the wand back")
	ns.db.interactWand = false
	ns.RequestRefresh()
	eq(Binding("PAD3"), "cmd:INTERACTTARGET", "the setting off")
	ns.db.interactWand = true
	ns.RequestRefresh()
	eq(Binding("PAD3"), "click:GamepadUnlockedWand1", "and on")
	SlashCmdList.GAMEPADUNLOCKED("off")
	eq(#M.drivers, 0, "switched off: nothing is followed")
	eq(Binding("PAD3"), nil, "and the button is let go")
	eq(#ns.GetProblems(), 0, "no errors")
	GetInventoryItemID, C_Item.GetItemInfoInstant, C_Spell.GetSpellName = nil, instant, name
end)

test("the Interact button shows what a press would do: attack, or the game's picture for the thing in reach", function()
	local drawn = {} -- [unit] = the picture the game has for it
	SetUnitCursorTexture = function(texture, unit)
		if drawn[unit] then
			texture:SetTexture(drawn[unit])
			return true
		end
		return false
	end
	local hostile, dead = false, false
	UnitCanAttack = function() return hostile end
	UnitIsDead = function() return dead end
	Load()
	local x = ns.Buttons.layerRole[0][5].fc
	eq(x.disc:IsShown(), false, "nothing in reach: the button keeps its own symbol")
	eq(x.cue:IsShown(), false, "with no picture over it")

	drawn.softinteract = "Interface/Cursor/Mine"
	M.Advance(0.3)
	truthy(x.disc:IsShown() and x.cue:IsShown(), "ore in reach: a picture over the symbol")
	eq(x.cue:GetTexture(), "Interface/Cursor/Mine", "the game's own picture for mining")
	drawn.softinteract = "Interface/Cursor/Skin"
	M.Advance(0.3)
	eq(x.cue:GetTexture(), "Interface/Cursor/Skin", "a corpse to skin: the skinning knife")

	hostile = true
	M.Advance(0.3)
	eq(x.cue:GetTexture(), "Interface/Cursor/Skin", "an enemy targeted out of a fight: Interact still takes the corpse nearby, and says so")
	M.EnterCombat()
	M.Fire("PLAYER_ENTER_COMBAT")
	eq(x.cue:IsShown(), false, "swinging, a press stays on the enemy, whatever lies nearby")
	truthy(x.disc:IsShown(), "and the button shows the attack")
	truthy(tostring(x.disc:GetTexture()):find("Ability_MeleeDamage", 1, true), "by an attack's icon (Auto Attack's own where the game tells it)")
	hostile = false
	M.Fire("PLAYER_LEAVE_COMBAT")
	M.LeaveCombat()
	eq(x.cue:GetTexture(), "Interface/Cursor/Skin", "the swing over: the corpse again")

	drawn.softinteract = nil
	hostile = true
	M.Advance(0.3)
	truthy(x.disc:IsShown() and not x.cue:IsShown(), "nothing nearby and an enemy targeted: attack")
	hostile = false
	drawn.target = "Interface/Cursor/Speak"
	M.Advance(0.3)
	eq(x.cue:GetTexture(), "Interface/Cursor/Speak", "someone targeted to talk to: the speech bubble")
	drawn.target = nil
	M.Advance(0.3)
	eq(x.disc:IsShown(), false, "nothing again: the button's own symbol")

	ns.Buttons.layerRole[0][8].fc.disc:Hide()
	drawn.softinteract = "Interface/Cursor/Mine"
	M.Advance(0.3)
	eq(ns.Buttons.layerRole[0][8].fc.disc:IsShown(), false, "Jump and the other jobs never wear it")
	SetUnitCursorTexture, UnitCanAttack, UnitIsDead = nil, nil, nil
end)

local function Problem(pattern)
	for _, problem in ipairs(ns.Bindings:FindProblems()) do
		if problem:find(pattern) then return true end
	end
	return false
end

test("status says so when a trigger is still the game's mouse-click button", function()
	Load()
	eq(Problem("mouse%-click button"), false, "not by default: Gamepad Unlocked moves the clicks to the stick clicks")
	SlashCmdList.GAMEPADUNLOCKED("click left game")
	eq(M.cvars.GamePadCursorLeftClick, "PADRTRIGGER", "left to the game, the client's own RT is back")
	truthy(Problem("PADRTRIGGER is also the controller's mouse%-click button"), "and status points it out")
end)

test("pressing Y while playing with the controller brings out a pointer that can be seen", function()
	Load()
	M.Tap("PADDUP") -- the player has been using the controller: the client is in camera mode
	eq(M.freeLook, true, "camera mode, in which the pointer is hidden")
	M.Tap("PAD4")
	eq(M.cursorControl, true, "the stick steers the pointer")
	eq(M.freeLook, false, "and camera mode was ended, which 1.2.0 did not do")
	eq(table.concat(M.pointerCalls, ", "), "camera false, pointer true", "in that order")
	eq(M.PointerVisible(), true, "so the pointer is there to see")
	M.pointerCalls = {}
	M.Tap("PAD4")
	eq(M.cursorControl, false, "pressed again: the pointer is away")
	eq(M.freeLook, true, "and the right stick is the camera's again at once")
	eq(table.concat(M.pointerCalls, ", "), "pointer false, camera true", "in the reverse order")
end)

test("switching Gamepad Unlocked off forgets a request the game had not answered", function()
	Load()
	M.refuseCursor = 1
	M.Tap("PAD4")
	SlashCmdList.GAMEPADUNLOCKED("off")
	M.Advance(1)
	SlashCmdList.GAMEPADUNLOCKED("on")
	M.Advance(1)
	eq(M.cursorControl, false, "no pointer pops out later")
	eq(ns.Mouse:GetHistory().retried, 0, "because nothing was asked a second time")
end)

test("the mouse button acts once for a press, however long it is held", function()
	Load()
	local button = M.frames.GamepadUnlockedMouse
	eq(button.__clicks.down and button.__clicks.up, true, "it hears the press and the release, as the triggers do")
	M.KeyDown("PAD4")
	eq(M.PointerVisible(), true, "out on the press")
	M.Advance(0.5)
	M.KeyUp("PAD4")
	eq(M.PointerVisible(), true, "and the release does not put it away again")
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "nor undo the click buttons")
	eq(ns.Mouse:GetHistory().presses, 1, "one press counted")
end)

test("the Key Bindings screen lists the page and release bindings", function()
	Load()
	eq(BINDING_NAME_GAMEPADUNLOCKED_TOGGLECURSOR, nil, "no binding for the mouse button: the addon binds that itself")
	eq(ns.ToggleCursor, nil, "and no function for one to call")
	local names = {}
	for name in ReadFile("GamepadUnlocked/Bindings.xml"):gmatch('<Binding name="([^"]+)"') do
		names[#names + 1] = name
		truthy(M.frames[name:match("^CLICK (%w+):LeftButton$")], "a click on a button that exists: " .. name)
		truthy(_G["BINDING_NAME_" .. name], "with a name to show: " .. name)
	end
	table.sort(names)
	eq(table.concat(names, " | "), "CLICK GamepadUnlockedChatToggle:LeftButton | CLICK GamepadUnlockedGroupAccept:LeftButton | CLICK GamepadUnlockedGroupInvite:LeftButton | CLICK GamepadUnlockedGroupInviteOrRequest:LeftButton | CLICK GamepadUnlockedGroupLeave:LeftButton | CLICK GamepadUnlockedGroupMenu:LeftButton | CLICK GamepadUnlockedGroupRequest:LeftButton | CLICK GamepadUnlockedLayerRelease:LeftButton | CLICK GamepadUnlockedLootGreed:LeftButton | CLICK GamepadUnlockedLootNeed:LeftButton | CLICK GamepadUnlockedLootPass:LeftButton | CLICK GamepadUnlockedPageHold2:LeftButton | CLICK GamepadUnlockedPageHold3:LeftButton | CLICK GamepadUnlockedPageNext:LeftButton | CLICK GamepadUnlockedPagePrev:LeftButton | CLICK GamepadUnlockedPartyFirst:LeftButton | CLICK GamepadUnlockedPartyLast:LeftButton | CLICK GamepadUnlockedPartyNext:LeftButton | CLICK GamepadUnlockedPartyPlace1:LeftButton | CLICK GamepadUnlockedPartyPlace2:LeftButton | CLICK GamepadUnlockedPartyPlace3:LeftButton | CLICK GamepadUnlockedPartyPlace4:LeftButton | CLICK GamepadUnlockedPartyPrev:LeftButton | CLICK GamepadUnlockedPhrasesToggle:LeftButton | CLICK GamepadUnlockedSettingsToggle:LeftButton | CLICK GamepadUnlockedWheel1:LeftButton | CLICK GamepadUnlockedWheel2:LeftButton | CLICK GamepadUnlockedWheel3:LeftButton | CLICK GamepadUnlockedWheel4:LeftButton | CLICK GamepadUnlockedWheel5:LeftButton | CLICK GamepadUnlockedWheel6:LeftButton", "page buttons, layer release, the eight party buttons and the two for the chat")
	eq(GetBindingName(ns.Bindings.PAGE_COMMANDS.next), "Gamepad Unlocked: next page", "named")
	eq(GetBindingName(ns.Bindings.PAGE_COMMANDS.prev), "Gamepad Unlocked: previous page", "both of them")
end)

test("/gpu mouse typed with a real mouse in hand does not throw the game into camera mode", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("mouse")
	eq(M.PointerVisible(), true, "out")
	M.Advance(0.02)
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "the clicks follow")
	SlashCmdList.GAMEPADUNLOCKED("mouse")
	eq(M.cursorControl, false, "away")
	eq(M.freeLook, false, "without handing the camera to a controller nobody is holding")
	M.Advance(0.02)
	eq(Binding("PADLSTICK"), nil, "and the clicks are handed back")
end)

test("a request the game ignores is made once more", function()
	Load()
	M.refuseCursor = 1
	M.Tap("PAD4")
	eq(M.cursorControl, false, "ignored the first time")
	M.Advance(0.2)
	eq(M.cursorControl, false, "given a moment")
	M.Advance(0.3)
	eq(M.PointerVisible(), true, "asked again, and this time it came")
	M.Advance(0.02)
	local history = ns.Mouse:GetHistory()
	eq(history.retried, 1, "noted")
	eq(history.came, 1, "as having come out")
	eq(history.last, "came out on the second request", "in words")
	eq(Printed("did not bring"), false, "and nothing to complain about")
	M.Advance(2)
	eq(history.asked, 1, "nothing is asked for again once it is out")
end)

test("if the game never brings the pointer out, that is said once and the click buttons are handed back", function()
	Load()
	M.refuseCursor = 99
	M.Tap("PAD4")
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "the press bound the click buttons")
	M.Advance(0.5)
	M.Advance(0.5)
	eq(M.cursorControl, false, "still no pointer")
	truthy(Printed("The game did not bring the mouse pointer out%. Type /gpu status"), "said, with what to do")
	eq(Binding("PADLSTICK"), nil, "and the stick clicks are the player's own again")
	eq(ns.Mouse:GetHistory().refused, 1, "counted")
	local lines = #M.printed
	M.Tap("PAD4")
	M.Advance(0.5)
	M.Advance(0.5)
	eq(#M.printed, lines, "not said a second time")
	eq(ns.Mouse:GetHistory().refused, 2, "though it is counted")
	M.Advance(5)
	eq(ns.Mouse:GetHistory().asked, 2, "and it does not keep asking")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("mouse button pressed 2 times, pointer asked for 2 times, came out 0, needed a second request 2, never came 2%. Last: the game did not bring it out"), "status has the whole story")
end)

test("a pointer the player puts away before the game answered is not asked for again", function()
	Load()
	M.refuseCursor = 1
	M.Tap("PAD4")
	SlashCmdList.GAMEPADUNLOCKED("mouse") -- the pointer is not out, so this asks for it too
	eq(M.cursorControl, true, "out")
	SlashCmdList.GAMEPADUNLOCKED("mouse")
	eq(M.cursorControl, false, "away")
	M.Advance(1)
	eq(M.cursorControl, false, "and it stays away")
	eq(ns.Mouse:GetHistory().retried, 0, "no second request for something that was taken back")
end)

test("a client that cannot say whether it is in camera mode still gets its pointer", function()
	SetGamePadFreeLook, IsGamePadFreelookEnabled, IsUsingGamepad, IsUsingMouse = nil, nil, nil, nil
	Load()
	M.Tap("PAD4")
	eq(M.cursorControl, true, "out")
	M.Advance(0.02)
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Controller steers the camera: this client does not say%. Using the controller: this client does not say"), "and status says what it cannot know")
	M.Tap("PAD4")
	eq(M.cursorControl, false, "away")
end)

local function Clicks()
	local out = {}
	for i, click in ipairs(M.clicks) do out[i] = click[1] .. "/" .. click[2] end
	return table.concat(out, ",")
end

local function Commands()
	local out = {}
	for i, command in ipairs(M.commands) do out[i] = command[1] .. "/" .. command[2] end
	return table.concat(out, ",")
end

local OLD_ROLES = { "action", "action", "action", "action", "cmd:INTERACTTARGET", "pass", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }

-- A setup saved by a version before 1.3, in which Y was left to the player's own key binding.
local function OldSetup(more)
	local saved = { introShown = true, roles = { unpack(OLD_ROLES) } }
	for key, value in pairs(more or {}) do saved[key] = value end
	return saved
end

-- A setup in which the player has taken the mouse button off the bar again, after being given it.
local function NoMouseButton(more)
	local saved = OldSetup(more)
	saved.mouseStep = 2
	return saved
end

test("a setup from before 1.3 on a client with no stick pointer is told nothing about mouse mode", function()
	SetGamePadCursorControl, IsGamePadCursorControlEnabled = nil, nil
	Load(OldSetup())
	eq(Printed("New:"), false, "there is no mouse mode to announce")
	eq(Binding("PAD4"), nil, "and Y is still the player's own")
end)

test("the stick clicks become the game's mouse-click buttons, and the player's own are put back", function()
	Load()
	eq(M.cvars.GamePadCursorLeftClick, "PADLSTICK", "left click")
	eq(M.cvars.GamePadCursorRightClick, "PADRSTICK", "right click")
	SlashCmdList.GAMEPADUNLOCKED("off")
	eq(M.cvars.GamePadCursorLeftClick, "PADRTRIGGER", "the client's own left click is back")
	eq(M.cvars.GamePadCursorRightClick, "PADRSHOULDER", "and its right click")
	SlashCmdList.GAMEPADUNLOCKED("on")
	eq(M.cvars.GamePadCursorLeftClick, "PADLSTICK", "ours again")
	M.Fire("PLAYER_LOGOUT")
	eq(M.cvars.GamePadCursorLeftClick, "PADRTRIGGER", "and restored at logout")
	eq(M.cvars.GamePadCursorRightClick, "PADRSHOULDER", "both")
end)

test("Y brings the mouse pointer out, the stick clicks click windows and the world, Y puts it away", function()
	Load()
	eq(Binding("PADLSTICK"), nil, "the left stick click is the player's own while the pointer is away")
	eq(M.Tap("PADLSTICK"), "unbound", "so a press goes to their binding, not to us")
	M.Tap("PAD4")
	eq(M.PointerVisible(), true, "pointer out")
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "left stick click runs the left mouse button's command")
	eq(Binding("PADRSTICK"), "cmd:TURNORACTION", "right stick click runs the right mouse button's")
	M.Tap("PADLSTICK") -- the pointer is over a window
	M.Tap("PADRSTICK")
	eq(Clicks(), "LeftButton/down,LeftButton/up,RightButton/down,RightButton/up", "real clicks on a window")
	eq(Commands(), "", "and nothing else ran")
	M.cursorOver = "world"
	M.Tap("PADLSTICK")
	M.Tap("PADRSTICK")
	eq(Commands(), "CAMERAORSELECTORMOVE/down,CAMERAORSELECTORMOVE/up,TURNORACTION/down,TURNORACTION/up", "the mouse commands on the world")
	M.Tap("PAD4")
	eq(M.cursorControl, false, "pointer away")
	eq(Binding("PADLSTICK"), nil, "stick clicks handed back")
	eq(Binding("PADRSTICK"), nil, "both of them")
	M.clicks = {}
	eq(M.Tap("PADLSTICK"), "unbound", "and a press is the player's own again")
	eq(Clicks(), "", "not a click")
end)

test("when the game brings the pointer out or puts it away by itself, the clicks follow", function()
	Load()
	M.GameShowsPointer() -- a window opened
	M.Advance(0.02)
	eq(Binding("PADRSTICK"), "cmd:TURNORACTION", "bound once the pointer is seen to be out")
	M.GameHidesPointer() -- the character jumped
	M.Advance(0.02)
	eq(Binding("PADRSTICK"), nil, "and handed back when it is gone")
	eq(ns.Mouse:GetHistory().asked, 0, "none of which Gamepad Unlocked asked for")
end)

test("a pointer the game brings out in a fight gets its world clicks when the fight ends", function()
	Load()
	M.EnterCombat()
	M.GameShowsPointer()
	M.Advance(0.02)
	eq(Binding("PADLSTICK"), nil, "bindings cannot be changed from ordinary code in a fight")
	M.Tap("PADLSTICK")
	eq(Clicks(), "LeftButton/down,LeftButton/up", "windows can be clicked all the same: that part is the game's own doing")
	M.LeaveCombat()
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "caught up")
end)

test("if the game puts the pointer away mid-fight, one press of the mouse button still brings it back", function()
	Load()
	M.EnterCombat()
	M.Tap("PAD4")
	M.Advance(0.02)
	M.GameHidesPointer() -- the character jumped
	M.Advance(0.02)
	M.Tap("PADDUP")
	M.Tap("PAD4")
	eq(M.PointerVisible(), true, "out again on the first press")
	M.Advance(0.02)
	M.LeaveCombat()
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "and the world clicks are right once the fight is over")
	M.Tap("PAD4")
	eq(M.cursorControl, false, "away")
	eq(Binding("PADLSTICK"), nil, "everything handed back")
end)

test("switching Gamepad Unlocked off and on goes by where the pointer is at that moment", function()
	Load()
	local lit = ns.Buttons.role[6].fc.lit
	M.Tap("PAD4")
	M.Advance(0.02)
	SlashCmdList.GAMEPADUNLOCKED("off")
	eq(next(M.bindings), nil, "no bindings left while off")
	eq(lit:GetAlpha(), 0, "nothing lit")
	M.GameHidesPointer() -- the game puts the pointer away while Gamepad Unlocked is off
	M.Advance(0.02)
	SlashCmdList.GAMEPADUNLOCKED("on")
	eq(Binding("PADLSTICK"), nil, "switched on with the pointer away: the stick clicks stay the player's own")
	SlashCmdList.GAMEPADUNLOCKED("off")
	M.GameShowsPointer() -- and brings it out again
	M.Advance(0.02)
	eq(next(M.bindings), nil, "the pointer is the game's own business while Gamepad Unlocked is off")
	eq(lit:GetAlpha(), 0, "Gamepad Unlocked does not even watch it then")
	SlashCmdList.GAMEPADUNLOCKED("on")
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "switched on with the pointer out: the clicks are bound at once")
	eq(lit:GetAlpha(), 1, "and the button is lit")
end)

test("pointer speed scales the game's three cursor speed settings together, from the player's own values", function()
	M.cvars.GamePadCursorSpeedMax = "2" -- a player who had already made the cursor faster
	Load()
	eq(M.cvars.GamePadCursorSpeedStart, "0.1", "left alone at 100%")
	eq(M.cvars.GamePadCursorSpeedMax, "2", "including the player's own change")
	SlashCmdList.GAMEPADUNLOCKED("pointer 150")
	eq(ns.db.cursorSpeed, 1.5, "saved")
	eq(tonumber(M.cvars.GamePadCursorSpeedStart), 0.15, "start speed")
	eq(tonumber(M.cvars.GamePadCursorSpeedAccel), 3, "acceleration")
	eq(tonumber(M.cvars.GamePadCursorSpeedMax), 3, "top speed, from the player's 2")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Pointer speed: 150%%"), "status shows it")
	SlashCmdList.GAMEPADUNLOCKED("pointer 50")
	eq(tonumber(M.cvars.GamePadCursorSpeedMax), 1, "worked out from the player's own value again, not from ours")
	SlashCmdList.GAMEPADUNLOCKED("pointer 1000")
	eq(ns.db.cursorSpeed, 3, "kept within range")
	SlashCmdList.GAMEPADUNLOCKED("pointer 100")
	eq(M.cvars.GamePadCursorSpeedMax, "2", "100% hands the settings back")
	eq(M.cvars.GamePadCursorSpeedStart, "0.1", "all of them")
	SlashCmdList.GAMEPADUNLOCKED("pointer 200")
	eq(tonumber(M.cvars.GamePadCursorSpeedAccel), 4, "doubled")
	M.Fire("PLAYER_LOGOUT")
	eq(M.cvars.GamePadCursorSpeedAccel, "2", "and logging out puts the player's own back")
end)

test("a saved pointer speed that makes no sense goes back to 100%", function()
	Load({ cursorSpeed = "fast" })
	eq(ns.db.cursorSpeed, 1, "reset")
	eq(M.cvars.GamePadCursorSpeedMax, "1", "and nothing is changed")
end)

test("the game's setting that pins the pointer to the middle of the screen is switched off while active", function()
	M.cvars.GamePadCursorCentering = "1" -- left on by something else
	Load()
	eq(M.cvars.GamePadCursorCentering, "0", "off, so the stick can move the pointer")
	eq(Problem("GamePadCursorCentering"), false, "nothing to warn about")
	M.cvars.GamePadCursorCentering = "1" -- and if it is turned back on behind our back
	truthy(Problem("GamePadCursorCentering is on, which pins the mouse pointer"), "status says so")
	M.cvars.GamePadCursorCentering = "0"
	M.Fire("PLAYER_LOGOUT")
	eq(M.cvars.GamePadCursorCentering, "1", "and the player's own value is put back at logout")
end)

-- True when one of the texts on a settings page matches.
local function PageSays(panel, pattern)
	for _, text in ipairs(panel.__texts) do
		if (text:GetText() or ""):find(pattern) then return true end
	end
	return false
end

test("a hovered castsequence tooltip follows casts and the reset without a cooldown", function()
	Load()
	local action = { macro = 1, macroSpell = 774, texture = "rejuvenation", tooltip = "Rejuvenation" }
	M.actions[181] = action
	M.Fire("ACTIONBAR_SLOT_CHANGED", 181)
	local button = ns.Buttons.action[0][1]
	button:GetScript("OnEnter")(button)
	eq(GameTooltip.lines[1], "Rejuvenation", "a false SetAction return still gives a valid tooltip")
	truthy(button.UpdateTooltip, "the game can refresh a macro tooltip while hovered")

	action.macroSpell, action.texture, action.tooltip = 8936, "regrowth", "Regrowth"
	M.Fire("UPDATE_MACROS")
	eq(GameTooltip.lines[1], "Regrowth", "the macro update refreshes the tooltip immediately")
	eq(button.fc.icon:GetTexture(), "regrowth", "the icon follows the macro update")

	action.macroSpell, action.tooltip = 5185, "Healing Touch"
	button:UpdateTooltip()
	eq(GameTooltip.lines[1], "Healing Touch", "hover refresh follows the next step without an event")
	action.macroSpell, action.tooltip = 774, "Rejuvenation"
	button:UpdateTooltip()
	eq(GameTooltip.lines[1], "Rejuvenation", "the reset is visible without moving the pointer")
	button:GetScript("OnLeave")(button)
	eq(button.UpdateTooltip, nil, "refresh stops on leave")
end)

test("reset puts the bar back", function()
	Load({ point = { 300, 500 }, scale = 1.5 })
	SlashCmdList.GAMEPADUNLOCKED("reset")
	eq(ns.db.point[1], 0, "x")
	eq(ns.db.point[2], 270, "y")
	eq(ns.db.scale, 1, "scale")
	ns.db.point[1] = 99
	eq(ns.DEFAULTS.point[1], 0, "the defaults table is not shared with the saved one")
end)

test("drag and drop is free when the action bars are unlocked", function()
	M.lockActionBars = false
	Load()
	M.actions[189] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 189)
	local button = M.frames.GamepadUnlockedButton1_1
	button:GetScript("OnDragStart")(button)
	eq(M.picked[1], 189, "picked up without a modifier")
	-- clicking a slot while holding something drops it there (UseAction places what is on the cursor)
	M.Click(M.frames.GamepadUnlockedButton1_2, "LeftButton", false)
	eq(M.placed[1], 190, "dropped by clicking")
	eq(Used(), "", "and nothing was cast")
end)

test("a saved note that makes no sense is dropped", function()
	Load({ introShown = true, mouseStep = 2, mouseNews = "everything" })
	eq(ns.db.mouseNews, nil, "dropped")
	eq(Printed("New:"), false, "and nothing is said")
end)

test("a command button on the D-pad shows the whole of its icon, ring and all", function()
	local roles = { "cmd:TARGETNEARESTENEMY", "action", "action", "action", "cmd:INTERACTTARGET", "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }
	Load({ roles = roles })
	local function Shown(frame)
		local c = frame.fc.icon.calls.SetTexCoord
		return ("%.2f %.2f %.2f %.2f"):format(c[1], c[2], c[3], c[4])
	end
	eq(Shown(ns.Buttons.role[1]), "0.00 1.00 0.00 1.00", "a square command button: nothing trimmed, or its ring would be cut")
	eq(Shown(ns.Buttons.role[5]), "0.00 1.00 0.00 1.00", "a round one never was")
	eq(Shown(M.frames.GamepadUnlockedButton0_2), "0.07 0.93 0.07 0.93", "a square action slot still trims the border spell icons come with")
end)

test("the game refusing a call is kept for status, with which call it was", function()
	Load()
	M.Fire("ADDON_ACTION_BLOCKED", "SomeOtherAddon", "CastSpellByName()")
	eq(#ns.GetProblems(), 0, "another addon's trouble is not ours")
	eq(Printed("refused"), false, "and nothing is said of it")
	M.stack = "[C]: in function 'SetGamePadCursorControl'\n[Interface/AddOns/GamepadUnlocked/Mouse.lua]:100: in function <Interface/AddOns/GamepadUnlocked/Mouse.lua:96>"
	M.Fire("ADDON_ACTION_BLOCKED", "GamepadUnlocked", "SetGamePadCursorControl()")
	M.Fire("ADDON_ACTION_BLOCKED", "GamepadUnlocked", "SetGamePadCursorControl()")
	eq(#ns.GetProblems(), 1, "ours is kept")
	eq(ns.GetProblems()[1].count, 2, "and counted")
	eq(Printed("refused"), false, "and nothing is said in chat: only status has it")
	eq(Printed("Something went wrong inside Gamepad Unlocked"), false, "in its own words: it is not an error of Gamepad Unlocked's")
	M.printed = {}
	M.Fire("ADDON_ACTION_FORBIDDEN", "GamepadUnlocked", "SetGamePadCursorControl()")
	eq(#ns.GetProblems(), 2, "a call that is never allowed is another matter than one refused for now")
	eq(Printed("refused"), false, "still nothing in chat")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("2 time%(s%): The game refused to let Gamepad Unlocked call SetGamePadCursorControl%(%)"), "and status names the call")
	truthy(Printed("1 time%(s%): The game refused to let Gamepad Unlocked call SetGamePadCursorControl%(%)"), "both of them")
	truthy(Printed("never allowed to an addon"), "and says which kind the second was")
	eq(#M.luaErrors, 0, "it is not a Lua error, so nothing goes to the error handler")
end)

test("a refusal in a fight, while one of the game's events is answered, says both", function()
	Load()
	ns.On("PLAYER_TARGET_CHANGED", function()
		M.Refuse()
	end)
	M.EnterCombat()
	M.Fire("PLAYER_TARGET_CHANGED")
	local refusal = ns.GetProblems()[1].refusal
	eq(refusal.fight, true, "a fight was on")
	eq(refusal.event, "PLAYER_TARGET_CHANGED", "and this was the event")
	eq(refusal.step, nil, "no step was named")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("in a fight, answering PLAYER_TARGET_CHANGED%."), "the status says so")
	M.LeaveCombat()
	M.Refuse()
	eq(#ns.GetProblems(), 2, "the same call out of a fight is kept apart")
	eq(ns.GetProblems()[2].refusal.event, nil, "and no event is being answered any more")
end)

test("the way to a refused call is read from the game's account of its stack, in each of its forms", function()
	Load()
	local function Where(stack)
		M.stack = stack
		M.Refuse()
		local problems = ns.GetProblems()
		return problems[#problems].refusal.where
	end
	eq(Where("[C]: ?\n[C]: in function 'SetCVar'\n"
		.. "[Interface/AddOns/Blizzard_SharedXMLBase/CvarUtil.lua]:13: in function <Interface/AddOns/Blizzard_SharedXMLBase/CvarUtil.lua:9>\n"
		.. "[tail call]: ?\n"
		.. "[Interface/AddOns/GamepadUnlocked/CVars.lua]:268: in function <Interface/AddOns/GamepadUnlocked/CVars.lua:266>\n"
		.. "[Interface/AddOns/GamepadUnlocked/Core.lua]:480: in function 'Refresh'"),
		"SetCVar < Blizzard_SharedXMLBase/CvarUtil.lua:13 < CVars.lua:268 < Core.lua:480", "this client's")
	eq(Where("[string \"=[C]\"]: in function `Show'\n[string \"@Interface/AddOns/GamepadUnlocked/Bars.lua\"]:295: in function `Apply'\n[string \"=(tail call)\"]: ?"),
		"Show < Bars.lua:295", "an older client's")
	eq(Where("[C]: in function 'SetScale'\nInterface\\AddOns\\GamepadUnlocked\\Bars.lua:273: in function 'OnSetChanged'"),
		"SetScale < Bars.lua:273", "with the folders written the other way")
	eq(Where("[C]: ?\n[C]: ?"), nil, "nothing where the game names nothing")
	eq(Where("[C]: ?\n[C]: ?"), nil, "nor the second time the same account comes")
	local problems = ns.GetProblems()
	eq(problems[#problems].count, 2, "which is the same refusal, counted")
	-- An account seen before reads as it did: it is the same refusal, and no new one.
	local before = #problems
	Where("[C]: in function 'SetScale'\nInterface\\AddOns\\GamepadUnlocked\\Bars.lua:273: in function 'OnSetChanged'")
	eq(#problems, before, "no new refusal for a way seen before")
	for _, problem in ipairs(problems) do
		if problem.refusal.where == "SetScale < Bars.lua:273" then
			eq(problem.count, 2, "the one it was is counted once more")
		end
	end
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("The game gave no trace of where it was asked from%."), "and the status says that too")
	local long = {}
	for line = 1, 40 do
		long[line] = ("[Interface/AddOns/GamepadUnlocked/Core.lua]:%d: in function <x>"):format(line)
	end
	local _, steps = Where(table.concat(long, "\n")):gsub(" < ", "")
	eq(steps, 9, "a long way there is cut to its first ten lines")
end)

test("a client without an account of its stack still has its refusals kept", function()
	debugstack = nil
	Load()
	M.Refuse()
	eq(#ns.GetProblems(), 1, "kept")
	eq(ns.GetProblems()[1].refusal.where, nil, "without the way there")
end)

test("a step that ends in an error does not lend its name to a later refusal", function()
	Load()
	M.expectErrors = true
	eq(ns.Try(ns.Doing, "a step that fails", error, "it failed"), false, "the step fails")
	eq(ns.Doing("an outer step", function()
		return ns.Doing("an inner step", function() return "done" end)
	end), "done", "a step inside a step gives back what it returns")
	M.Advance(0.02)
	M.Refuse()
	local problems = ns.GetProblems()
	eq(problems[#problems].refusal.step, nil, "the refusal a frame later has no step")
end)

test("a refused call is told by the step it came in, and a recording carries it with where it came from", function()
	Load()
	ns.Trace:Start()
	M.now = M.now + 42
	for _ = 1, 3 do ns.Doing("trying something", M.Refuse) end
	local problems = ns.GetProblems()
	eq(#problems, 1, "the same call from the same place is the same refusal")
	eq(problems[1].count, 3, "and counted")
	eq(problems[1].refusal.step, "trying something", "with the step that was named")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("First time: 42 seconds after login, out of a fight, while trying something%."), "status says when")
	truthy(Printed("Asked from: .*Core%.lua:%d+"), "and where from")
	local text = ns.Trace:GetText()
	truthy(text:find("REFUSED The game refused to let Gamepad Unlocked call UNKNOWN%(%)%. First time: [^\n]* Asked from: "), "as it happens")
	truthy(text:find("ERROR since login, 3 time%(s%): The game refused[^\n]*\n   First time: [^\n]*\n   Asked from: "), "and in the list at the end")
end)

---------------------------------------------------------------------------
-- The glow of a proc
---------------------------------------------------------------------------
local function Glowing(button)
	local fc = button.fc
	eq(fc.procPulse:IsPlaying(), fc.proc:GetAlpha() == 1, "the glow pulses exactly while it shows")
	return fc.proc:GetAlpha() == 1
end

-- Puts something in a slot the way the game reports it.
local function Fill(slot, action)
	M.actions[slot] = action
	M.Fire("ACTIONBAR_SLOT_CHANGED", slot)
end

test("a button glows while the game says its spell has procced, in a fight too", function()
	Load()
	Fill(189, { texture = "icon", spell = 5001 })
	Fill(190, { texture = "icon", spell = 5002 })
	local button, other = M.frames.GamepadUnlockedButton1_1, M.frames.GamepadUnlockedButton1_2
	eq(Glowing(button), false, "dark to begin with")
	truthy(button.fc.proc:GetTexture():find("Square%-Proc$"), "the glow of a square button")
	truthy(M.frames.GamepadUnlockedButton1_5.fc.proc:GetTexture():find("Round%-Proc$"), "and of a round one")
	M.EnterCombat()
	M.Proc(5001, true)
	eq(Glowing(button), true, "glows when the game says so")
	eq(Glowing(other), false, "and only the button with that spell")
	M.Proc(5002, true)
	eq(Glowing(other), true, "a second proc glows as well")
	M.Proc(5001, false)
	eq(Glowing(button), false, "and stops when the game says it is over")
	eq(Glowing(other), true, "leaving the other alone")
	M.LeaveCombat()
end)

test("a procced spell dropped on a slot glows at once, and taking it away ends the glow", function()
	Load()
	M.overlayed[5001] = true
	local button = M.frames.GamepadUnlockedButton1_1
	Fill(189, { texture = "icon", spell = 5001 })
	eq(Glowing(button), true, "glows as soon as it is there")
	Fill(189, { texture = "icon", spell = 5002 })
	eq(Glowing(button), false, "another spell in the slot does not")
	Fill(189, { texture = "icon", spell = 5001 })
	eq(Glowing(button), true, "back again")
	Fill(189, nil)
	eq(Glowing(button), false, "an empty slot is dark")
end)

test("a macro that casts the spell glows, and an item never does", function()
	Load()
	Fill(189, { texture = "icon", macro = 4, macroSpell = 5001 })
	Fill(190, { texture = "icon", item = 5001 })
	Fill(191, { texture = "icon", macro = 5001 })
	M.Proc(5001, true)
	eq(Glowing(M.frames.GamepadUnlockedButton1_1), true, "the macro's spell")
	eq(Glowing(M.frames.GamepadUnlockedButton1_2), false, "an item that happens to have the spell's number")
	eq(Glowing(M.frames.GamepadUnlockedButton1_3), false, "nor a macro that happens to")
end)

test("on a client that seals what is in a slot, nothing glows in a fight and nothing fails", function()
	M.sealActionInfo = true
	Load()
	Fill(189, { texture = "icon", spell = 5001 })
	local button = M.frames.GamepadUnlockedButton1_1
	M.EnterCombat()
	M.Fire("ACTIONBAR_SLOT_CHANGED", 189)
	M.Proc(5001, true)
	eq(Glowing(button), false, "the spell cannot be read, so it is not asked about")
	M.LeaveCombat()
	M.Fire("ACTIONBAR_SLOT_CHANGED", 189)
	eq(Glowing(button), true, "once it can be read the glow is there")
end)

test("a client without the proc signal gets no glow from it, and no errors", function()
	C_SpellActivationOverlay = nil
	Load()
	Fill(185, { texture = "icon", spell = 5001 })
	M.Fire("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 5001)
	eq(Glowing(M.frames.GamepadUnlockedButton1_1), false, "nothing to ask")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("the game's proc signal is there: no"), "and status says why")
end)

-- An ability that cannot be used until something has happened.
local function Reactive(slot, name, spell)
	M.spellNames[spell] = name
	Fill(slot, { texture = "icon", spell = spell, usable = false })
end

local function ComeFree(slot)
	M.actions[slot].usable, M.actions[slot].noMana = true, nil
	M.Fire("ACTIONBAR_UPDATE_USABLE")
end

local function TakenBack(slot)
	M.actions[slot].usable, M.actions[slot].noMana = false, nil
	M.Fire("ACTIONBAR_UPDATE_USABLE")
end

test("an ability that comes free for a moment glows until the game takes it back", function()
	Load()
	Reactive(189, "Overpower", 7384)
	Reactive(190, "Eviscerate", 2098) -- unusable without combo points, but not one of these
	local button, finisher = M.frames.GamepadUnlockedButton1_1, M.frames.GamepadUnlockedButton1_2
	eq(Glowing(button), false, "dark while it cannot be used")
	M.EnterCombat()
	ComeFree(189)
	eq(Glowing(button), true, "glows when the target dodges and it comes free")
	ComeFree(190)
	eq(Glowing(finisher), false, "an ordinary ability becoming usable does not")
	TakenBack(189)
	eq(Glowing(button), false, "and stops when the moment has passed")
	ComeFree(189)
	eq(Glowing(button), true, "the next time, again")
	M.LeaveCombat()
end)

test("an ability that was usable when first seen does not glow: nothing has just happened", function()
	Load()
	M.spellNames[7384] = "Overpower"
	Fill(185, { texture = "icon", spell = 7384 })
	local button = M.frames.GamepadUnlockedButton1_1
	eq(Glowing(button), false, "no glow at login")
	M.Fire("ACTIONBAR_UPDATE_USABLE")
	eq(Glowing(button), false, "nor at the next look")
end)

test("an ability that comes free while there is no rage for it glows once there is", function()
	Load()
	Reactive(189, "Overpower", 7384)
	local button = M.frames.GamepadUnlockedButton1_1
	M.actions[189].noMana = true -- free, but not enough rage: the game reports that instead
	M.Fire("ACTIONBAR_UPDATE_USABLE")
	eq(Glowing(button), false, "not while it still cannot be pressed")
	ComeFree(189)
	eq(Glowing(button), true, "as soon as it can")
	M.Advance(15)
	M.actions[189].usable, M.actions[189].noMana = false, true
	M.Fire("ACTIONBAR_UPDATE_USABLE")
	eq(Glowing(button), false, "dark again when the rage is spent")
	ComeFree(189)
	eq(Glowing(button), true, "and back while the moment lasts")
	M.Advance(5.5)
	eq(Glowing(button), false, "which is counted from when it came free, not from when the rage came back")
end)

test("the glow of an ability that came free ends by itself after twenty seconds", function()
	Load()
	Reactive(189, "Victory Rush", 34428)
	local button = M.frames.GamepadUnlockedButton1_1
	ComeFree(189)
	eq(Glowing(button), true, "glowing")
	M.Advance(19)
	eq(Glowing(button), true, "still, a second before")
	M.Advance(1.1)
	eq(Glowing(button), false, "and over, though the game never said so")
	M.Fire("ACTIONBAR_UPDATE_USABLE")
	eq(Glowing(button), false, "and it stays over while the ability stays usable")
	TakenBack(189)
	ComeFree(189)
	eq(Glowing(button), true, "until it comes free afresh")
end)

test("a redraw in the middle of the moment does not end the glow, another spell in the slot does", function()
	Load()
	Reactive(189, "Riposte", 14251)
	local button = M.frames.GamepadUnlockedButton1_1
	ComeFree(189)
	M.Fire("SPELL_UPDATE_ICON")
	M.Fire("ACTIONBAR_SLOT_CHANGED", 0)
	eq(Glowing(button), true, "still glowing after everything was redrawn")
	Fill(189, { texture = "icon", spell = 5002 })
	eq(Glowing(button), false, "a different spell starts from nothing")
	M.spellNames[14251] = "Riposte"
	Fill(189, { texture = "icon", spell = 14251 })
	eq(Glowing(button), false, "and so does the same one, put back while usable")
end)

test("an ability that is always usable from stealth glows only when it comes free outside it", function()
	Load()
	Reactive(189, "Ambush", 8676)
	local button = M.frames.GamepadUnlockedButton1_1
	M.stealthed = true
	ComeFree(189)
	eq(Glowing(button), false, "usable because of stealth: nothing to point out")
	M.stealthed = false
	TakenBack(189)
	ComeFree(189)
	eq(Glowing(button), true, "usable in the open: that is the proc")
end)

test("abilities that come free do not glow with the glow switched off", function()
	Load({ procGlow = false })
	Reactive(185, "Overpower", 7384)
	ComeFree(185)
	eq(Glowing(M.frames.GamepadUnlockedButton1_1), false, "dark")
end)

---------------------------------------------------------------------------
-- Spell ranks
---------------------------------------------------------------------------
local function SpellIn(slot)
	return M.actions[slot] and M.actions[slot].spell
end

-- A character that knows Fireball rank 1 and Frost Nova, with both on the left set.
local function Mage(saved)
	M.book = { { spell = 101, name = "Fireball" }, { spell = 201, name = "Frost Nova" } }
	M.actions[185] = { texture = "icon", spell = 101 }
	M.actions[186] = { texture = "icon", spell = 201 }
	Load(saved)
	M.Advance(0.02) -- the first look at the slots
end

test("a spell that the book files under another number while something overrides it still counts as moved", function()
	Mage()
	local real = C_SpellBook.GetSpellBookItemInfo
	C_SpellBook.GetSpellBookItemInfo = function(index, bank) -- the book's rank 2 is shown as an overriding spell
		local item = real(index, bank)
		if item and item.actionID == 102 then item.spellID = 9102 end
		return item
	end
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 102, "the slot holds what the book handed over")
	truthy(Printed("Moved up to the newest rank on your bar: Fireball"), "and that counts as moved")
	eq(Printed("Could not be moved up"), false, "not as refused")
	eq(ns.db.ranks[M.guid][185], 102, "remembered under the number the slot gives")
end)

test("before the game can say whose slots these are, nothing is decided", function()
	M.book = { { spell = 101, name = "Fireball", low = true }, { spell = 102, name = "Fireball" } }
	M.actions[185] = { texture = "icon", spell = 101 }
	M.guid = nil
	Load()
	M.Advance(0.02)
	eq(SpellIn(185), 101, "nothing moved")
	eq(next(ns.db.ranks), nil, "and nothing recorded")
	M.guid = "Player-1-00000001"
	M.Fire("SPELLS_CHANGED")
	M.Advance(0.02)
	eq(SpellIn(185), 102, "moved up once the character is known")
end)

test("a lower rank the player put on a slot is left alone", function()
	Mage()
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	Fill(187, { texture = "icon", spell = 101 }) -- rank 1 on purpose, next to rank 2
	M.Advance(0.02)
	eq(SpellIn(187), 101, "left as it was dropped")
	M.Learn(103, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 103, "the slot that was on the newest rank moves up")
	eq(SpellIn(187), 101, "the one chosen on purpose still does not")
	Fill(187, { texture = "icon", spell = 103 })
	M.Advance(0.02)
	M.Learn(104, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(187), 104, "once the player puts the newest rank there, it is looked after like the rest")
end)

test("the first time a character is seen, every lower rank on the bar is moved up, and chat says why", function()
	M.book = { { spell = 101, name = "Fireball", low = true }, { spell = 102, name = "Fireball" }, { spell = 201, name = "Frost Nova" } }
	M.actions[185] = { texture = "icon", spell = 101 }
	M.actions[190] = { texture = "icon", spell = 101 }
	M.actions[186] = { texture = "icon", spell = 201 }
	Load()
	M.Advance(0.02)
	eq(SpellIn(185), 102, "moved up")
	eq(SpellIn(190), 102, "both of them")
	eq(SpellIn(186), 201, "a spell with one rank is left")
	truthy(Printed("Moved up to the newest rank on your bar: Fireball%."), "named once, though it was in two slots")
	truthy(Printed("The game does not keep the controller's slots on the newest rank outside Gamepad UI mode"), "with the reason, this once")
	M.printed = {}
	Fill(187, { texture = "icon", spell = 101 })
	M.Advance(0.02)
	eq(SpellIn(187), 101, "from then on a lower rank is the player's choice")
	eq(#M.printed, 0, "and nothing is said")
end)

test("in a fight a new rank waits for the fight to end", function()
	Mage()
	M.EnterCombat()
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 101, "slots cannot be filled in combat")
	M.LeaveCombat()
	eq(SpellIn(185), 102, "moved up when it is over")
end)

test("while the player is carrying something, a new rank waits for the cursor to be empty", function()
	Mage()
	M.SetCursor("action")
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 101, "not while something is on the cursor")
	eq(M.cursor, "action", "which is still there")
	M.SetCursor(nil)
	M.Advance(0.02)
	eq(SpellIn(185), 102, "moved up once it is put down")
end)

test("a slot the game will not fill is reported once and not tried over and over", function()
	Mage()
	M.refusePlace = true
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 101, "the game did not take it")
	eq(M.cursor, nil, "and nothing is left on the cursor")
	truthy(Printed("Could not be moved up to the newest rank: Fireball%. Drag it onto the slot from the spell book%."), "said, with what to do")
	local lines, drops = #M.printed, #M.placed
	M.Fire("SPELLS_CHANGED")
	M.Advance(0.02)
	M.Fire("ACTIONBAR_SLOT_CHANGED", 185)
	M.Advance(0.02)
	eq(#M.printed, lines, "not said again")
	eq(#M.placed, drops, "and not tried again")
	M.refusePlace = false
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("ranks")
	eq(SpellIn(185), 102, "asking for it by hand tries afresh")
	truthy(Printed("Moved up to the newest rank on your bar: Fireball"), "and says so")
end)

test("if the spell book will not hand the spell over, nothing is dropped on the slot", function()
	Mage()
	M.refusePickup = true
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 101, "unchanged")
	eq(#M.placed, 0, "and nothing was dropped with an empty hand")
	truthy(Printed("Could not be moved up to the newest rank: Fireball"), "said")
end)

test("a slot that held something else in between starts afresh", function()
	Mage()
	M.Learn(102, "Fireball")
	M.Advance(0.02) -- slot 185 is on rank 2, and known to be
	Fill(185, { texture = "icon", item = 900 })
	M.Advance(0.02)
	M.Learn(103, "Fireball")
	M.Advance(0.02)
	Fill(185, { texture = "icon", spell = 102 }) -- rank 2 again, now on purpose
	M.Advance(0.02)
	eq(SpellIn(185), 102, "what it held before the item no longer counts")
end)

test("a slot that held a chosen lower rank in between starts afresh too", function()
	Mage()
	M.Learn(102, "Fireball")
	M.Advance(0.02) -- slot 185 is on rank 2, and known to be
	Fill(185, { texture = "icon", spell = 101 }) -- rank 1 on purpose
	M.Advance(0.02)
	M.Learn(103, "Fireball")
	M.Advance(0.02)
	Fill(185, { texture = "icon", spell = 102 }) -- rank 2, now a lower rank, on purpose
	M.Advance(0.02)
	eq(SpellIn(185), 102, "that it once held rank 2 as the newest no longer counts")
end)

test("every page and the stance bars are looked after; the regular action bars are the game's own", function()
	M.book = { { spell = 101, name = "Fireball" } }
	for _, slot in ipairs({ 5, 185, 213, 241, 265, 304 }) do M.actions[slot] = { texture = "icon", spell = 101 } end
	Load()
	M.Advance(0.02)
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 102, "the page that is showing")
	eq(SpellIn(213), 102, "page 2")
	eq(SpellIn(241), 102, "page 3")
	eq(SpellIn(265), 102, "the first stance bar")
	eq(SpellIn(304), 102, "the last slot of the last stance bar")
	eq(SpellIn(5), 101, "a regular action bar slot is not Gamepad Unlocked's to change")
end)

test("only spells are looked at: items, macros and empty slots are left as they are", function()
	M.book = { { spell = 101, name = "Fireball", low = true }, { spell = 102, name = "Fireball" } }
	M.actions[185] = { texture = "icon", item = 101 }
	M.actions[186] = { texture = "icon", macro = 101 }
	M.actions[187] = { texture = "icon", macro = 4, macroSpell = 101 }
	Load()
	M.Advance(0.02)
	eq(M.actions[185].item, 101, "an item with the number of a lower rank")
	eq(M.actions[186].macro, 101, "a macro with that number")
	eq(M.actions[187].macroSpell, 101, "a macro that casts the lower rank: a macro names its spell itself")
	eq(#M.placed, 0, "nothing was dropped anywhere")
	eq(Printed("Moved up"), false, "and nothing is said")
end)

test("two different spells of one name: a lower rank is not moved to either", function()
	M.book = { { spell = 101, name = "Blessing", low = true }, { spell = 102, name = "Blessing" }, { spell = 150, name = "Blessing" } }
	M.actions[185] = { texture = "icon", spell = 101 }
	Load()
	M.Advance(0.02)
	eq(SpellIn(185), 101, "there is no telling which of the two it belongs to")
	eq(#M.placed, 0, "so nothing is tried")
end)

test("passive spells, another specialisation's spells and spells not yet learned are not ranks to move to", function()
	M.book = {
		{ spell = 101, name = "Fireball", low = true },
		{ spell = 102, name = "Fireball", passive = true },
		{ spell = 103, name = "Fireball", offSpec = true },
		{ spell = 104, name = "Fireball", passive = "future" },
	}
	M.actions[185] = { texture = "icon", spell = 101 }
	Load()
	M.Advance(0.02)
	eq(SpellIn(185), 101, "none of them replaces it")
	eq(#M.placed, 0, "nothing was tried")
end)

test("before the spell book is loaded nothing is decided; once it is, the lower ranks move up", function()
	M.actions[185] = { texture = "icon", spell = 101 }
	Load()
	M.Advance(0.02)
	eq(ns.db.ranks[M.guid], nil, "an empty spell book is not a first look at the character")
	M.book = { { spell = 101, name = "Fireball", low = true }, { spell = 102, name = "Fireball" } }
	M.Fire("SPELLS_CHANGED")
	M.Advance(0.02)
	eq(SpellIn(185), 102, "moved up when the book arrives")
end)

test("looking after ranks can be switched off, and asked for by hand", function()
	Mage()
	SlashCmdList.GAMEPADUNLOCKED("ranks off")
	eq(ns.db.keepRanks, false, "saved")
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 101, "left alone")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Spell ranks: kept at the newest rank: no%. On a lower rank right now: Fireball%."), "status lists what is behind")
	M.EnterCombat()
	SlashCmdList.GAMEPADUNLOCKED("ranks")
	truthy(Printed("In combat; type it again when the fight is over"), "not in a fight")
	M.LeaveCombat()
	M.SetCursor("action")
	SlashCmdList.GAMEPADUNLOCKED("ranks")
	truthy(Printed("Put down what is on the cursor first"), "nor with something on the cursor")
	M.SetCursor(nil)
	eq(SpellIn(185), 101, "nothing moved by either")
	SlashCmdList.GAMEPADUNLOCKED("ranks")
	eq(SpellIn(185), 102, "by hand it moves up")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("ranks")
	truthy(Printed("Every spell on the controller's slots is at its newest rank"), "and a second time there is nothing to do")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("On a lower rank right now: none"), "as status agrees")
	SlashCmdList.GAMEPADUNLOCKED("ranks on")
	eq(ns.db.keepRanks, true, "switched on again")
	M.Learn(103, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 103, "it follows the next rank by itself")
end)

test("asking for every rank by hand also moves a lower rank the player had chosen", function()
	Mage()
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	Fill(187, { texture = "icon", spell = 101 })
	M.Advance(0.02)
	SlashCmdList.GAMEPADUNLOCKED("ranks")
	eq(SpellIn(187), 102, "that is what was asked for")
end)

test("with Gamepad Unlocked switched off no slot is touched", function()
	Mage()
	SlashCmdList.GAMEPADUNLOCKED("off")
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 101, "off: left alone")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("ranks")
	truthy(Printed("Gamepad Unlocked is switched off or idle"), "and the command says why")
	eq(SpellIn(185), 101, "without doing anything")
	SlashCmdList.GAMEPADUNLOCKED("on")
	M.Advance(0.02)
	eq(SpellIn(185), 102, "switched on again, it catches up")
end)

test("a client whose spell book does not tell lower ranks apart is left alone, and status says so", function()
	C_SpellBook.IsSpellBookItemLowRank = nil
	M.book = { { spell = 101, name = "Fireball", low = true }, { spell = 102, name = "Fireball" } }
	M.actions[185] = { texture = "icon", spell = 101 }
	Load()
	M.Advance(0.02)
	eq(SpellIn(185), 101, "nothing is moved")
	SlashCmdList.GAMEPADUNLOCKED("ranks")
	truthy(Printed("This client's spell book does not say which spells are lower ranks"), "the command says why")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Spell ranks: this client's spell book does not say which spells are lower ranks"), "and so does status")
end)

test("with the regular action bars as the slots there is nothing of the controller's to look after", function()
	C_GamepadUI = nil
	M.book = { { spell = 101, name = "Fireball", low = true }, { spell = 102, name = "Fireball" } }
	M.actions[61] = { texture = "icon", spell = 101 }
	Load()
	M.Advance(0.02)
	eq(SpellIn(61), 101, "the game looks after those itself")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Spell ranks: no controller slots to look after"), "status says so")
end)


---------------------------------------------------------------------------
-- Pages
---------------------------------------------------------------------------
-- What each page shows with nothing changed: the layout of Blizzard's controller bars.
local PAGE = {
	{ [0] = "181 182 183 184 - - - -", "185 186 187 188 189 190 191 192", "193 194 195 196 197 198 199 200", "201 202 203 204 205 206 207 208" },
	{ [0] = "209 210 211 212 - - - -", "213 214 215 216 217 218 219 220", "221 222 223 224 225 226 227 228", "229 230 231 232 233 234 235 236" },
	{ [0] = "237 238 239 240 - - - -", "241 242 243 244 245 246 247 248", "249 250 251 252 253 254 255 256", "257 258 259 260 261 262 263 264" },
}

local function ShowsPage(page, what)
	for set = 0, 3 do eq(Slots(set), PAGE[page][set], ("%s: page %d, set %d"):format(what, page, set)) end
end

-- The slot each key button would cast, which has to be the slot its picture shows.
local function KeySlots(set)
	local out = {}
	for index = 1, 8 do
		local key = M.frames[("GamepadUnlockedKey%d_%d"):format(set, index)]
		out[index] = key:IsShown() and tostring(key:GetAttribute("action")) or "-"
	end
	return table.concat(out, " ")
end

local function PageNumber()
	return tonumber(ns.Bars.pager.number:GetText())
end

test("a button held while the page turns is let go by the button it was pressed on", function()
	M.userBindings = { PADRSHOULDER = "CLICK GamepadUnlockedPageNext:LeftButton" }
	Load()
	M.actions[182] = { texture = "one" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local fc = M.frames.GamepadUnlockedButton0_2.fc
	M.KeyDown("PADDUP")
	eq(fc.pressShade:GetAlpha(), 1, "held")
	M.Tap("PADRSHOULDER")
	M.KeyUp("PADDUP")
	M.Advance(0.3)
	eq(fc.pressShade:GetAlpha(), 0, "not left looking held")
	eq(Used(), "182", "and it cast once, from the page it was pressed on")
end)

---------------------------------------------------------------------------
-- Stances and forms, with pages
---------------------------------------------------------------------------
-- Every class the classic rules give a stance or form, and clients that might number them
-- differently: nobody here has seen which Forever is.
local VARIANTS = {
	{ name = "Druid", class = "DRUID" },
	{ name = "Druid whose Prowl has a bar of its own", class = "DRUID", forms = {
		{ "Bear Form", 5487, 3 }, { "Aquatic Form", 1066, 0 }, { "Cat Form", 768, 1 }, { "Prowl", 5215, 2 }, { "Travel Form", 783, 0 }, { "Moonkin Form", 24858, 4 } } },
	{ name = "Druid whose every form has a bar, the fifth among them", class = "DRUID", forms = {
		{ "Bear Form", 5487, 3 }, { "Aquatic Form", 1066, 5 }, { "Cat Form", 768, 1 }, { "Travel Form", 783, 2 }, { "Moonkin Form", 24858, 4 } } },
	{ name = "Warrior", class = "WARRIOR" },
	{ name = "Rogue", class = "ROGUE" },
	{ name = "Priest", class = "PRIEST" },
	{ name = "Mage", class = "MAGE" },
}

-- What a button should show, from the rules as the settings page states them. This is written
-- out again on purpose, without the addon's own layout code, so that the two can disagree.
local function Expected(class, choice, option, page, bar)
	local optionPage, optionSet = 1, nil
	if option >= 2 and option <= 4 then
		optionSet = option - 1
	elseif option >= 5 then
		optionPage = math.floor((option - 5) / 4) + 2
		optionSet = (option - 5) % 4
		if optionSet == 0 then optionSet = nil end
	end
	local first, pair, dpad
	if choice == "auto" then
		first, pair, dpad = optionSet, class == "DRUID", class == "DRUID"
	elseif choice == "ltrt" or choice == "all" then
		first, pair, dpad = optionSet, true, choice == "all"
	elseif choice == "custom" then
		first = nil -- the player's own pick, which starts out with nothing ticked
	elseif choice ~= "none" then
		first = ({ lt = 1, rt = 2, both = 3 })[choice]
	end
	if pair and first ~= 1 and first ~= 2 then first = 2 end
	local second = pair and (first == 2 and 1 or 2) or nil
	local changing = bar >= 1 and bar <= 5 and page == optionPage
	local slots = {}
	for set = 0, 3 do
		slots[set] = {}
		for index = 1, 8 do
			local unit = set * 8 + index
			local slot
			if set == 0 and index > 4 then
				slot = nil -- commands, by default
			elseif changing and set == first then
				slot = 181 + 84 + (bar - 1) * 8 + index - 1
			elseif changing and set == second then
				slot = 73 + (bar - 1) * 12 + index - 1
			elseif changing and dpad and set == 0 then
				slot = 73 + (bar - 1) * 12 + 8 + index - 1
			else
				slot = 181 + 28 * (page - 1) + (unit > 8 and unit - 5 or unit - 1)
			end
			slots[set][index] = slot
		end
	end
	return slots
end

---------------------------------------------------------------------------
-- The Other buttons page
---------------------------------------------------------------------------
-- The client's menu system, as far as the settings pages use it: the last menu opened is kept,
-- with its entries in order. An entry is picked with Pick(menu, "its label").
local function UseMenus()
	local menus = {}
	MenuUtil = {
		CreateContextMenu = function(owner, generator)
			local root = { items = {}, owner = owner }
			function root:CreateRadio(text, isSelected, onSelect)
				self.items[#self.items + 1] = { text = text, isSelected = isSelected, onSelect = onSelect }
			end
			function root:CreateButton(text, onClick)
				self.items[#self.items + 1] = { text = text, onSelect = onClick, plain = true }
			end
			generator(owner, root)
			menus.last = root
		end,
	}
	return menus
end

local function Pick(menu, label)
	for _, item in ipairs(menu.items) do
		if item.text == label then
			item.onSelect()
			return
		end
	end
	error("the menu has no entry called " .. label, 2)
end

local function Selected(menu)
	for _, item in ipairs(menu.items) do
		if item.isSelected and item.isSelected() then return item.text end
	end
	return nil
end

-- The rows of the Other buttons page: [name printed on the row] = the button showing its job.
local function ButtonRows()
	local panel = ns.Options.buttonsPanel
	Open(panel)
	local rows, order = {}, {}
	local labels = {}
	for _, text in ipairs(panel.__texts) do labels[#labels + 1] = text end
	-- Every row made a label and then a button; the buttons are the panel's children in that order.
	local buttons = {}
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == panel and frame.Sync then buttons[#buttons + 1] = frame end
	end
	-- The row labels are the panel's texts that sit where a row's label sits: four in from the
	-- left column, six down from the row's top.
	local index = 0
	for _, text in ipairs(labels) do
		local point = text.calls.SetPoint
		if point and point[1] == "TOPLEFT" and point[2] == 20 and text.kind == "FontString" and text ~= panel.__texts[1] and buttons[index + 1]
			and buttons[index + 1].__calls.SetPoint[3] == point[3] + 4 then
			index = index + 1
			local name = text:GetText() or ""
			rows[name] = buttons[index]
			order[#order + 1] = name
		end
	end
	return rows, order
end

test("bindings that change in a fight, or while Gamepad Unlocked is off, do not touch the game's settings", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("off")
	M.userBindings.PADLSHOULDER = "CLICK GamepadUnlockedPagePrev:LeftButton"
	M.Fire("UPDATE_BINDINGS")
	M.Advance(0.01)
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "off: left alone")
	SlashCmdList.GAMEPADUNLOCKED("on")
	eq(M.cvars.GamePadEmulateCtrl, "none", "on: the bumper has one of Gamepad Unlocked's jobs, so it is a plain button")
	M.EnterCombat()
	for _ = 1, 5 do M.Fire("UPDATE_BINDINGS") end -- the client says this for its own reasons too
	M.Advance(0.01)
	M.LeaveCombat()
	eq(#M.luaErrors, 0, "nothing is attempted in a fight")
end)

local function ExtraKeyRows()
	local rows = {}
	for _, frame in ipairs(M.all) do
		local point = frame.__calls.SetPoint
		if frame:GetParent() == ns.Options.buttonsPanel and frame.Sync and point and point[2] == 470 then
			rows[#rows + 1] = frame
		end
	end
	return rows
end

---------------------------------------------------------------------------
-- A shapeshift on a button that changes with the form
---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- Tooltips on the settings pages
---------------------------------------------------------------------------
-- Every control on a settings page that answers the mouse, in the order it was made.
local function Hoverable(panel)
	local out = {}
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == panel and frame:GetScript("OnEnter") then out[#out + 1] = frame end
	end
	return out
end

---------------------------------------------------------------------------
-- Stances kept on their button, for every class that has them
---------------------------------------------------------------------------
-- What a button that changes should show, from the rule alone: its own slot in the stance if
-- that holds anything, else the first of its slots (no stance first, then stance 1 to 5) that
-- holds a stance or form, else its own slot.
local function ExpectKept(own, held, stance, isForm)
	if held[own[stance]] then return own[stance] end
	for other = 0, 5 do
		local spell = held[own[other]]
		if spell and isForm[spell] then return own[other] end
	end
	return own[stance]
end

test("stances scattered over a class's buttons at random: every button shows what the rule says, in every stance", function()
	Load()
	local seed = 20261123
	local function Random(n) -- a small generator of its own, so the scenario is the same on every run
		seed = (seed * 1103515245 + 12345) % 2147483648
		return seed % n + 1
	end
	local checked = 0
	for _, variant in ipairs(VARIANTS) do
		M.class, M.forms = variant.class, variant.forms
		local forms = M.GetForms()
		local isForm = {}
		for _, form in ipairs(forms) do isForm[form[2]] = true end
		for round = 1, 6 do
			M.Shapeshift(0)
			ns.db.stanceSet, ns.db.page = "all", 1
			M.actions = {}
			ns.Refresh()
			-- What each changing button's slots are, read off the bar itself in each stance while
			-- every slot is empty (nothing is kept then).
			local own = {}
			for bar = 0, 5 do
				M.bonusbar = bar
				M.RunDrivers()
				for set = 0, 2 do
					for index = 1, set == 0 and 4 or 8 do
						local id = set * 10 + index
						own[id] = own[id] or {}
						own[id][bar] = ns.Buttons:GetSlot(set, index)
					end
				end
			end
			-- Scatter stances, forms and ordinary spells over those slots.
			local held = {}
			for _, slots in pairs(own) do
				for bar = 0, 5 do
					local roll = Random(10)
					if roll <= 2 and #forms > 0 then
						held[slots[bar]] = forms[Random(#forms)][2]
					elseif roll == 3 then
						held[slots[bar]] = 5176
					end
				end
			end
			for slot, spell in pairs(held) do M.actions[slot] = { texture = "spell " .. spell, spell = spell } end
			M.Fire("ACTIONBAR_SLOT_CHANGED", 0)
			M.Advance(0.01)
			M.EnterCombat()
			for bar = 0, 5 do
				M.bonusbar = bar
				M.RunDrivers()
				for id, slots in pairs(own) do
					local set, index = math.floor(id / 10), id % 10
					local expected = ExpectKept(slots, held, bar, isForm)
					local what = ("%s, round %d, stance bar %d, button %d/%d"):format(variant.name, round, bar, set, index)
					eq(ns.Buttons:GetSlot(set, index), expected, what)
					eq(M.frames[("GamepadUnlockedKey%d_%d"):format(set, index)]:GetAttribute("action"), expected, what .. ": the key")
					checked = checked + 1
				end
			end
			M.LeaveCombat()
		end
	end
	truthy(checked > 4000, "buttons looked at: " .. checked)
	eq(#M.luaErrors, 0, "nothing refused")
end)

---------------------------------------------------------------------------
-- A button of its own for a stance or form
---------------------------------------------------------------------------
local DRUID_SWITCHER = { "cmd:SHAPESHIFTBUTTON1", "cmd:SHAPESHIFTBUTTON3", "action", "action",
	"cmd:INTERACTTARGET", "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }

---------------------------------------------------------------------------
-- The pictures, and where the pager is
---------------------------------------------------------------------------
test("every picture the addon asks for is a file in its Art folder", function()
	M.class = "DRUID"
	Load({ roles = { "cmd:TARGETNEARESTENEMY", "cmd:TARGETNEARESTFRIEND", "cmd:STARTATTACK", "cmd:TOGGLEAUTORUN",
		"cmd:INTERACTTARGET", "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }, mouseStep = 2 })
	-- Bring everything on show at least once: both label styles, a held button, a proc, the pages.
	for _, style in ipairs({ "xbox", "playstation", "nintendo" }) do
		SlashCmdList.GAMEPADUNLOCKED("off")
		ns.db.labelStyle = style
		SlashCmdList.GAMEPADUNLOCKED("on")
	end
	ns.db.roles = { "cmd:TOGGLEWORLDMAP", "cmd:OPENALLBAGS", "cmd:SOMETHINGTYPEDBYHAND", "pass", "action", "action", "action", "action" }
	ns.RequestRefresh()
	for _, name in ipairs({ "Next", "Prev" }) do
		local arrow = M.frames["GamepadUnlockedPage" .. name]
		arrow:GetScript("OnMouseDown")(arrow)
		arrow:GetScript("OnMouseUp")(arrow)
	end
	local prefix = "Interface\\AddOns\\GamepadUnlocked\\Art\\"
	local count = 0
	for texture in pairs(M.textures) do
		if texture:sub(1, #prefix) == prefix then
			local file = "GamepadUnlocked/Art/" .. texture:sub(#prefix + 1) .. ".tga"
			truthy(FileExists(file), "the file for " .. texture .. " (" .. file .. ")")
			count = count + 1
		end
	end
	truthy(count >= 40, "pictures asked for: " .. count)
end)

test("the pager hangs under the both-triggers set, and nothing of it is in the middle of the bar", function()
	Load()
	local root = M.frames.GamepadUnlockedBar
	local function Place(frame)
		local point = frame.__calls.SetPoint
		eq(point[1], "CENTER", "by its middle")
		eq(point[2], root, "on the bar")
		return point[4], point[5]
	end
	local x, y = Place(ns.Bars.pager)
	eq(x, 0, "centred under the bottom set")
	-- The bottom set's middle is 54 below the bar's; its labels reach 38.5 below that, 1.2 times
	-- as far while the set is held.
	truthy(y < -54 - 38.5 * 1.2 - 8, "its top is below the set and its labels at their held size: " .. y)
	truthy(y > -118, "and it is still on the bar: " .. y)
	local nextX, nextY = Place(M.frames.GamepadUnlockedPageNext)
	local prevX, prevY = Place(M.frames.GamepadUnlockedPagePrev)
	eq(nextY, y, "the arrow up is level with it")
	eq(prevY, y, "and the arrow down")
	truthy(prevX < 0 and nextX > 0 and prevX == -nextX, "one at each end of the plate: previous on the left, next on the right")
	truthy(ns.Bars.pager.__calls.SetSize[2] <= 16, "smaller than half a button")
	eq(ns.Bars.pager.plate:GetTexture(), "Interface\\AddOns\\GamepadUnlocked\\Art\\Page-Plate", "the number sits on a plate, not on nothing")
	eq(M.frames.GamepadUnlockedPageNext.fc.arrow:GetTexture(), "Interface\\AddOns\\GamepadUnlocked\\Art\\Page-Next", "an arrowhead on each end")
	-- A larger held set pushes the pager further down, so the two never overlap.
	SlashCmdList.GAMEPADUNLOCKED("off")
	ns.db.activeScale = 1.5
	SlashCmdList.GAMEPADUNLOCKED("on")
	local _, lower = Place(ns.Bars.pager)
	truthy(lower < y, "with a larger held set the pager sits lower: " .. lower)
	truthy(lower < -54 - 38.5 * 1.5 - 8, "clear of the labels at that size")
	local _, arrowY = Place(M.frames.GamepadUnlockedPageNext)
	eq(arrowY, lower, "arrows and all")
end)

test("an arrow of the pager darkens while the mouse holds it", function()
	Load()
	local next = M.frames.GamepadUnlockedPageNext
	next:GetScript("OnMouseDown")(next)
	eq(next.fc.arrow:GetTexture(), "Interface\\AddOns\\GamepadUnlocked\\Art\\Page-Next-Pushed", "held")
	next:GetScript("OnMouseUp")(next)
	eq(next.fc.arrow:GetTexture(), "Interface\\AddOns\\GamepadUnlocked\\Art\\Page-Next", "let go")
	local prev = M.frames.GamepadUnlockedPagePrev
	prev:GetScript("OnMouseDown")(prev)
	eq(prev.fc.arrow:GetTexture(), "Interface\\AddOns\\GamepadUnlocked\\Art\\Page-Prev-Pushed", "the other arrow has its own pictures")
end)

---------------------------------------------------------------------------
-- Pages and the page selector as settings
---------------------------------------------------------------------------
-- The tick box on a settings page with this label.
local function TickBox(panel, label)
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == panel and frame.Text and frame.Text:GetText() == label then return frame end
	end
	error("no tick box called " .. label, 2)
end

local function Tick(box, on)
	box:SetChecked(on)
	box:GetScript("OnClick")(box)
end

---------------------------------------------------------------------------
-- Mouse mode as a setting
---------------------------------------------------------------------------
-- True when a menu has an entry with this text.
local function Offers(menu, label)
	for _, item in ipairs(menu.items) do
		if item.text == label then return true end
	end
	return false
end

test("with mouse mode off the click buttons are still looked after, for the pointer the game brings out itself", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	eq(M.cvars.GamePadCursorLeftClick, "PADLSTICK", "the left click is still the stick click, not the right trigger")
	eq(M.cvars.GamePadCursorRightClick, "PADRSTICK", "and the right")
	M.GameShowsPointer() -- a window needs a pointer
	M.Advance(0.1)
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "the stick clicks click the world while it is out")
	M.GameHidesPointer()
	M.Advance(0.1)
	eq(Binding("PADLSTICK"), nil, "and are handed back when it goes")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("status")
	eq(Printed("No button brings the mouse pointer out"), false, "and status does not ask for a mouse button nobody wants")
end)

test("mouse mode switched off in a fight goes on working until the fight ends", function()
	Load()
	M.EnterCombat()
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	truthy(Printed("In combat; the change is applied when the fight ends"), "said")
	eq(Binding("PAD4"), "click:GamepadUnlockedMouse", "Y is still bound as the mouse button: nothing can be rebound in a fight")
	M.Tap("PAD4")
	M.Advance(0.02)
	eq(M.PointerVisible(), true, "and both halves of a press of it still act: the pointer comes out")
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "with the click buttons bound for it")
	eq(ns.Mouse:GetHistory().presses, 1, "counted as a press")
	M.Tap("PAD4")
	M.Advance(0.02)
	eq(M.PointerVisible(), false, "a second press puts it away")
	eq(Binding("PADLSTICK"), nil, "and hands the click buttons back")
	M.LeaveCombat()
	eq(Binding("PAD4"), "click:GamepadUnlockedKey0_6", "when the fight ends Y is a slot")
	M.Tap("PAD4")
	M.Advance(0.02)
	eq(M.PointerVisible(), false, "and brings no pointer out")
end)

test("a button the player bound to the mouse button goes by the mouse mode setting while Gamepad Unlocked itself is switched off", function()
	M.userBindings = { PADPADDLE1 = "CLICK GamepadUnlockedMouse:LeftButton" }
	Load()
	SlashCmdList.GAMEPADUNLOCKED("off")
	M.Tap("PADPADDLE1")
	eq(M.PointerVisible(), true, "Gamepad Unlocked off, mouse mode on: the binding is the player's own, and still works")
	M.Tap("PADPADDLE1")
	eq(M.PointerVisible(), false, "both ways")
	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	M.Tap("PADPADDLE1")
	eq(M.PointerVisible(), false, "mouse mode off: it does nothing")
	SlashCmdList.GAMEPADUNLOCKED("mouse on")
	M.Tap("PADPADDLE1")
	eq(M.PointerVisible(), true, "and on again it works again")
end)

---------------------------------------------------------------------------
-- The game's own pointer, and the enemy it picks
---------------------------------------------------------------------------
test("the game can be told not to bring its pointer out by itself, and its own settings come back afterwards", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("windowpointer on") -- the game's rule for windows is asked for: see below
	eq(M.cvars.GamePadCursorAutoEnable, "1", "to begin with the game's settings are left alone")
	eq(M.cvars.GamePadCursorForTargeting, "1", "both of them")
	eq(ns.db.cvarBackup.GamePadCursorAutoEnable, nil, "untouched: nothing to put back")
	SlashCmdList.GAMEPADUNLOCKED("gamepointer off")
	eq(ns.db.gamePointer, false, "saved")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "the pointer no longer comes out when a window opens")
	eq(M.cvars.GamePadCursorForTargeting, "0", "nor to aim a spell at the ground")
	eq(ns.db.cvarBackup.GamePadCursorAutoEnable, "1", "the player's own value is kept")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("The game is told not to bring the pointer out by itself %(GamePadCursorAutoEnable and GamePadCursorForTargeting are set to 0%)"), "status says so")
	truthy(Printed("GamePadCursorAutoEnable = 0, GamePadCursorForTargeting = 0"), "and shows both as they are now")
	SlashCmdList.GAMEPADUNLOCKED("off")
	eq(M.cvars.GamePadCursorAutoEnable, "1", "Gamepad Unlocked switched off: the game has its own value back")
	eq(M.cvars.GamePadCursorForTargeting, "1", "both")
	SlashCmdList.GAMEPADUNLOCKED("on")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "and on again it is as the player set it here")
	SlashCmdList.GAMEPADUNLOCKED("gamepointer on")
	eq(M.cvars.GamePadCursorAutoEnable, "1", "switched back: the game brings its pointer out again")
	eq(M.cvars.GamePadCursorForTargeting, "1", "for spells too")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("status")
	eq(Printed("The game is told not to bring the pointer out"), false, "and status no longer says otherwise")
end)

test("a player who switched the game's pointer off themselves keeps it off", function()
	M.cvars.GamePadCursorAutoEnable = "0"
	Load()
	eq(M.cvars.GamePadCursorAutoEnable, "0", "Gamepad Unlocked does not switch it on")
	eq(ns.db.cvarBackup.GamePadCursorAutoEnable, nil, "and has nothing to put back")
	SlashCmdList.GAMEPADUNLOCKED("gamepointer off")
	SlashCmdList.GAMEPADUNLOCKED("gamepointer on")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "off and on again here, it is still as they had it")
end)

test("the game's tip about binding an Interact key stays away while Interact is on, and is the player's again without it", function()
	Load()
	eq(M.cvars.SoftTargetInteract, "3", "Interact on, by a controller button the game's tip does not count")
	eq(M.cvars.interactKeyWarningTutorial, "1", "so the tip is marked as read")
	ns.db.softInteract = false
	ns.Refresh()
	eq(M.cvars.interactKeyWarningTutorial, "0", "Interact left to the game, and the tip with it")
	ns.db.softInteract = true
	ns.Refresh()
	eq(M.cvars.interactKeyWarningTutorial, "1", "on again")
	SlashCmdList.GAMEPADUNLOCKED("off")
	eq(M.cvars.interactKeyWarningTutorial, "0", "switched off: the player's own value is back")
	SlashCmdList.GAMEPADUNLOCKED("on")
	M.Fire("PLAYER_LOGOUT")
	eq(M.cvars.interactKeyWarningTutorial, "0", "and at logout")
end)

-- The game's options reset to their defaults left its Interact key off, and Interact did nothing
-- without a word.
local function InteractKeyGoes(value)
	M.cvars.SoftTargetInteract = value
	M.Fire("CVAR_UPDATE", "softTargetInteract", value)
end

test("the game's Interact key switched off while playing is switched on again, and said once", function()
	Load()
	M.Advance(60)
	InteractKeyGoes("0")
	M.Advance(1)
	eq(M.cvars.SoftTargetInteract, "3", "on again")
	truthy(Printed("is on again"), "and said")
	local said = #M.printed
	InteractKeyGoes("0")
	M.Advance(1)
	eq(M.cvars.SoftTargetInteract, "3", "the second time too")
	eq(#M.printed, said, "without saying it again")
	M.Fire("PLAYER_LOGOUT")
	eq(M.cvars.SoftTargetInteract, "1", "the player's own value at logout, not what it was switched to")
end)

test("the Interact key lost right after login, without an event, is put right quietly", function()
	Load()
	local said = #M.printed
	M.cvars.SoftTargetInteract = "0" -- account settings that arrive late
	M.Advance(6)
	eq(M.cvars.SoftTargetInteract, "3", "found by the look after login")
	eq(#M.printed, said, "nothing to say")
end)

test("the Interact key switched off in a fight is switched on when the fight ends", function()
	Load()
	M.Advance(60)
	M.EnterCombat()
	InteractKeyGoes("0")
	M.Advance(1)
	eq(M.cvars.SoftTargetInteract, "0", "not in the fight, where the game refuses it")
	M.LeaveCombat()
	eq(M.cvars.SoftTargetInteract, "3", "after it")
end)

test("an Interact key that does not stay on: the player is told to turn it on, once", function()
	Load()
	M.Advance(60)
	for _ = 1, 3 do
		InteractKeyGoes("0")
		M.Advance(1)
	end
	eq(Printed("cannot pick a target"), false, "switched on again three times")
	InteractKeyGoes("0")
	M.Advance(1)
	eq(M.cvars.SoftTargetInteract, "0", "then it is left alone, not fought over")
	truthy(Printed("Options > Controls > Enable Interact Key"), "and the player is told where it is")
	local said = #M.printed
	InteractKeyGoes("0")
	M.Advance(1)
	eq(#M.printed, said, "once")
end)

test("a game that refuses to switch the Interact key on: the player is told at once", function()
	Load()
	M.Advance(60)
	local set = SetCVar
	SetCVar = function(name, value)
		if name ~= "SoftTargetInteract" then set(name, value) end
	end
	InteractKeyGoes("0")
	M.Advance(1)
	SetCVar = set
	truthy(Printed("Options > Controls > Enable Interact Key"), "told")
end)

test("the Interact key is the player's own with the setting or Gamepad Unlocked off", function()
	Load()
	M.Advance(60)
	ns.db.softInteract = false
	ns.Refresh()
	InteractKeyGoes("0")
	M.Advance(1)
	eq(M.cvars.SoftTargetInteract, "0", "the setting is off: left alone")
	ns.db.softInteract = true
	SlashCmdList.GAMEPADUNLOCKED("off")
	InteractKeyGoes("0")
	M.Advance(1)
	eq(M.cvars.SoftTargetInteract, "0", "Gamepad Unlocked is off: left alone")
	eq(Printed("Enable Interact Key"), false, "and nothing is said")
end)

test("a player who closed the game's Interact tip themselves keeps it closed", function()
	M.cvars.interactKeyWarningTutorial = "1"
	Load()
	eq(ns.db.cvarBackup.interactKeyWarningTutorial, nil, "nothing to put back")
	SlashCmdList.GAMEPADUNLOCKED("off")
	eq(M.cvars.interactKeyWarningTutorial, "1", "it stays closed")
end)

test("a client without the Interact tip's console variable is left alone", function()
	M.cvars.interactKeyWarningTutorial = nil
	Load()
	eq(M.cvars.interactKeyWarningTutorial, nil, "nothing was set")
	eq(M.cvars.SoftTargetInteract, "3", "the rest is applied")
end)

-- A player's report on FreeControl 1.9.0: after Y had been used once, Esc turned the pointer on
-- and off and no longer opened the game menu until a reload. These are FreeControl 1.9.1's tests.
local function PressY()
	M.Tap("PAD4")
	M.Advance(0.02)
end

test("the Esc key and the Game menu job open the game menu after the mouse button has been used", function()
	M.userBindings = { ESCAPE = "TOGGLEGAMEMENU" }
	Load()
	eq(Binding("PAD2"), "cmd:TOGGLEGAMEMENU", "B is the Game menu job")
	for _, key in ipairs({ "ESCAPE", "PAD2" }) do
		PressY()
		eq(ns.Mouse:IsOut(), true, key .. ": Y brings the pointer out")
		M.Tap(key)
		eq(M.gameMenu, true, key .. " opens the menu with the pointer out")
		eq(ns.Mouse:IsOut(), true, key .. ": which stays out")
		M.Tap(key)
		eq(M.gameMenu, false, key .. " closes it")
		PressY()
		eq(ns.Mouse:IsOut(), false, key .. ": Y puts the pointer away")
		M.Tap(key)
		eq(M.gameMenu, true, key .. " opens the menu with the pointer away")
		eq(ns.Mouse:IsOut(), false, key .. ": and does not bring the pointer out in its place")
		M.Tap(key)
		eq(M.gameMenu, false, key .. " closes it again")
	end
end)

test("with mouse mode on the game is told to leave windows and Esc alone, and gets its own setting back", function()
	Load()
	eq(M.cvars.GamePadCursorAutoEnable, "0", "the game is told not to bring the pointer out for them")
	eq(ns.db.cvarBackup.GamePadCursorAutoEnable, "1", "the player's own value is kept")
	eq(M.cvars.GamePadCursorForTargeting, "1", "aiming a spell at the ground is left to the game")
	M.Tap("PADDUP")
	M.WindowOpens()
	eq(ns.Mouse:IsOut(), false, "a window that opens leaves the pointer to the mouse button")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("so that Esc opens the game menu%."), "status says what was done and why")
	truthy(Printed("the Esc key would now: open the game menu%."), "and what Esc would do")
	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	eq(M.cvars.GamePadCursorAutoEnable, "1", "mouse mode off: the game's rule is the game's again")
	SlashCmdList.GAMEPADUNLOCKED("mouse on")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "and on again")
	SlashCmdList.GAMEPADUNLOCKED("off")
	eq(M.cvars.GamePadCursorAutoEnable, "1", "switched off: the game has its own value back")
	SlashCmdList.GAMEPADUNLOCKED("on")
	M.Fire("PLAYER_LOGOUT")
	eq(M.cvars.GamePadCursorAutoEnable, "1", "and at logout")
end)

test("a player can have the game's rule for windows and Esc back, with what it does to Esc", function()
	M.userBindings = { ESCAPE = "TOGGLEGAMEMENU" }
	Load()
	ns.Options.internal.Set("windowPointer", true)
	M.Advance(0.1)
	eq(M.cvars.GamePadCursorAutoEnable, "1", "the game has its own setting back")
	M.Tap("PADDUP")
	M.WindowOpens()
	eq(ns.Mouse:IsOut(), true, "a window that opens brings the pointer out")
	M.Tap("ESCAPE")
	eq(ns.Mouse:IsOut(), false, "Esc puts the pointer away")
	M.Tap("ESCAPE")
	eq(ns.Mouse:IsOut(), true, "and brings it out again: what the player reported")
	eq(M.gameMenu, false, "and never the game menu")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("the Esc key would now: put the pointer away, and not open the game menu%."), "status says so")
	SlashCmdList.GAMEPADUNLOCKED("windowpointer off")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "switched off again")
	M.Tap("ESCAPE")
	eq(M.gameMenu, true, "Esc opens the game menu")
	SlashCmdList.GAMEPADUNLOCKED("windowpointer on")
	SlashCmdList.GAMEPADUNLOCKED("gamepointer off")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "the switch for the game's own pointer goes before it")
end)

---------------------------------------------------------------------------
-- Combinations: buttons that are held, and buttons pressed together
---------------------------------------------------------------------------
-- The rows of the Combinations page that are shown: [name printed on the row] = the button
-- showing its value, and the names in order.
local function ComboRows()
	local panel = ns.Options.combosPanel
	Open(panel)
	local buttons = {}
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == panel and frame.Sync then buttons[#buttons + 1] = frame end
	end
	local rows, order = {}, {}
	local index = 0
	for _, label in ipairs(panel.__texts) do
		local point = label.calls.SetPoint
		local button = buttons[index + 1]
		if point and point[1] == "TOPLEFT" and point[2] == 20 and label ~= panel.__texts[1] and button and button.__calls.SetPoint[3] == point[3] + 4 then
			index = index + 1
			if button:IsShown() then
				rows[label:GetText()] = button
				order[#order + 1] = label:GetText()
			end
		end
	end
	return rows, order
end

-- Presses the button on a settings page that starts listening, then a combination: the buttons
-- in `held` are held down while `key` is tapped.
local function PressTogether(panel, held, key)
	local start
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == panel and (frame:GetText() == "Press one..." or frame:GetText() == "Press it...") then start = frame end
	end
	start:GetScript("OnClick")(start)
	for _, button in ipairs(held) do M.KeyDown(button) end
	local result = M.Tap(key)
	for _, button in ipairs(held) do M.KeyUp(button) end
	return result
end

-- A party frame addon's header, as EllesmereUI makes it (ERFPartyHeader): a secure group header
-- whose buttons are made in the order they are laid out, each showing the unit in "unit".
local function PartyFrames(units)
	local header = CreateFrame("Frame", "ERFPartyHeader", UIParent, "SecureGroupHeaderTemplate")
	local buttons = {}
	for i = 1, 5 do
		buttons[i] = CreateFrame("Button", "ERFPartyHeaderUnitButton" .. i, header, "SecureUnitButtonTemplate")
	end
	local function Show(list)
		for i = 1, 5 do
			buttons[i]:SetAttribute("unit", list[i])
			if list[i] then buttons[i]:Show() else buttons[i]:Hide() end
		end
	end
	Show(units)
	return header, Show
end

---------------------------------------------------------------------------
-- The chat keyboard and the quick phrases (GamepadUnlocked/Chat)
---------------------------------------------------------------------------
-- The keyboard is one whole keyboard (QWERTY here) with a highlight that starts on G, the middle
-- of the second row. The D-pad moves it, A types the key it is on, X deletes, Y sends, B empties
-- and then closes, LB and RB change the channel.
local function Taps(...)
	for index = 1, select("#", ...) do M.Tap((select(index, ...))) end
end

local function LastSent()
	return M.sent[#M.sent] or {}
end

test("the chat keyboard opens with the chat: the D-pad moves, A types, X deletes, Y sends and B closes", function()
	Load()
	local chat = ns.Chat
	eq(chat:IsOpen(), false, "nothing on screen before the chat is opened")
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "the trigger is the bar's")
	eq(GetCVar("GamePadEmulateCtrl"), "PADLSHOULDER", "and the left bumper is the game's stand-in for Ctrl")

	M.OpenChat()
	eq(chat:IsOpen(), true, "the keyboard comes up with the chat")
	eq(Binding("PAD1"), "click:GamepadUnlockedChatPadPAD1", "A is the keyboard's")
	eq(Binding("PAD3"), "click:GamepadUnlockedChatPadPAD3", "and X")
	eq(Binding("PAD4"), "click:GamepadUnlockedChatSend", "Y sends")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedChatPadPADDLEFT", "the D-pad moves the highlight")
	eq(Binding("PADLSHOULDER"), "click:GamepadUnlockedChatPadPADLSHOULDER", "the bumpers are the channels")
	eq(Binding("PADLTRIGGER"), nil, "the bar has let go of its triggers")
	eq(ns.Bindings:IsSuspended(), true, "and of everything else, until the keyboard closes")
	eq(GetCVar("GamePadEmulateCtrl"), "none", "the bumper is no stand-in while the keyboard has it")

	M.Tap("PAD1")
	eq(chat:GetText(), "g", "the highlight starts on G")
	Taps("PADDRIGHT", "PAD1")
	eq(chat:GetText(), "gh", "right: H")
	Taps("PADDUP", "PAD1")
	eq(chat:GetText(), "ghy", "up: the key above, Y")
	Taps("PADDDOWN", "PADDDOWN", "PAD1")
	eq(chat:GetText(), "ghyb", "down twice: B, under H")
	Taps("PADDDOWN", "PAD1")
	eq(chat:GetText(), "ghyb ", "down again: Space is a key")
	Taps("PADDUP", "PAD1")
	eq(chat:GetText(), "ghyb b", "and up from Space is the key it came from")
	M.Tap("PAD3")
	eq(chat:GetText(), "ghyb ", "X deletes")

	-- Shift is a key too: five to the left of B.
	Taps("PADDLEFT", "PADDLEFT", "PADDLEFT", "PADDLEFT", "PADDLEFT", "PAD1")
	eq(chat.state.shift, true, "Shift, pressed with A")
	Taps("PADDRIGHT", "PAD1", "PAD1")
	eq(chat:GetText(), "ghyb Zz", "holds for one letter")
	Taps("PADDLEFT", "PADDLEFT", "PAD1")
	eq(chat:GetText(), "ghyb Z", "left past the end of a row comes round to the other end: Delete")

	-- The left stick moves the highlight as the D-pad does.
	chat:SetText("")
	M.Stick("Left", -1, 0)
	M.Tap("PAD1")
	eq(chat:GetText(), "m", "the stick pushed left: one key to the left")
	M.Advance(0.5)
	M.Advance(0.1)
	M.Tap("PAD1")
	eq(chat:GetText(), "mb", "held there, it goes on moving")
	M.Stick("Left", 0, 0)
	M.Advance(0.5)
	M.Tap("PAD1")
	eq(chat:GetText(), "mbb", "and stops when it is let go")

	M.Tap("PAD4")
	eq(#M.sent, 1, "Y: one message went out")
	eq(LastSent().text, "mbb", "what was typed")
	eq(LastSent().chatType, "SAY", "on the chat's channel")
	eq(chat:GetText(), "", "the keyboard is empty for the next message")
	eq(chat:IsOpen(), true, "and stays open")
	eq(ChatFrame1EditBox:GetText(), nil, "the chat's own box was never written to")

	M.Tap("PAD1")
	eq(chat:GetText(), "b", "something typed")
	M.Tap("PAD2")
	eq(chat:GetText(), "", "B empties the message")
	eq(chat:IsOpen(), true, "and the chat is still there")
	M.KeyDown("PAD2")
	eq(chat:IsOpen(), true, "B again closes on its release, not before")
	M.KeyUp("PAD2")
	eq(chat:IsOpen(), false, "the keyboard is gone")
	eq(ChatFrame1EditBox:HasFocus(), false, "and so is the chat, as Escape would have closed it")
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "the trigger is the bar's again")
	eq(Binding("PAD1"), "cmd:JUMP", "and A does what it does on the bar")
	eq(ns.Bindings:IsSuspended(), false, "the bar has its buttons back")
	eq(GetCVar("GamePadEmulateCtrl"), "PADLSHOULDER", "the bumper is the game's stand-in again")
	eq(#M.commands, 0, "none of it ran one of the bar's own jobs")
end)

test("the keyboard's 123 layer and the hold-to-delete of X", function()
	Load()
	local chat = ns.Chat
	M.OpenChat()
	-- 123 is the first key of the bottom row.
	Taps("PADDDOWN", "PADDDOWN", "PADDLEFT", "PADDLEFT", "PADDLEFT", "PAD1")
	eq(chat.state.layer, "symbols", "the 123 key")
	Taps("PADDUP", "PADDUP", "PADDUP", "PAD1")
	eq(chat:GetText(), "1", "the numbers are where the top row was")
	Taps("PADDDOWN", "PADDDOWN", "PADDDOWN", "PAD1")
	eq(chat.state.layer, "letters", "the same key brings the letters back")

	chat:SetText("hello there")
	M.KeyDown("PAD3")
	eq(chat:GetText(), "hello ther", "X deletes one")
	M.Advance(0.5)
	M.Advance(0.1)
	M.Advance(0.1)
	eq(chat:GetText(), "hello t", "and goes on deleting while it is held")
	M.KeyUp("PAD3")
	M.Advance(0.5)
	eq(chat:GetText(), "hello t", "until it is let go")
end)

test("the keyboard suggests words above the keys, and learns the player's own", function()
	Load()
	local chat = ns.Chat
	M.OpenChat()
	chat:SetText("th")
	eq(chat.state.suggestions[1], "the", "the commonest English word that starts so")
	eq(chat.state.activeRow, "keys", "the highlight is on the keys")
	Taps("PADDUP", "PADDUP")
	eq(chat.state.activeRow, "suggestions", "up from the top row: the suggestions")
	M.Tap("PAD1")
	eq(chat:GetText(), "the ", "A takes the one that is highlighted")
	M.Tap("PADDRIGHT")
	eq(chat.state.selected, 2, "left and right move along them")
	M.Tap("PADDDOWN")
	eq(chat.state.activeRow, "keys", "and down is the keys again")

	chat:SetText("zugz")
	eq(#chat.state.suggestions, 0, "a word no dictionary has")
	chat:SetText("zugzug lok")
	M.Tap("PAD4")
	eq(LastSent().text, "zugzug lok", "sent")
	chat:SetText("zugz")
	eq(chat.state.suggestions[1], "zugzug", "is known once it has been sent")
	Taps("PADDUP", "PAD1")
	eq(chat:GetText(), "zugzug ", "and can be taken")
	eq(chat.state.suggestions[1], "lok", "with the word that followed it next")
	eq(GamepadUnlockedChatDB.words.zugzug, 1, "the words learned are in the account's file")

	chat:SetText("/gpu s")
	eq(chat.state.suggestions[1], "/gpu status", "a slash command is completed too")
	SlashCmdList.GAMEPADUNLOCKED("keyboard forget")
	eq(ns.Chat.db.words.zugzug, nil, "/gpu keyboard forget empties what was learned")
end)

test("the keyboard comes back to the channel last written on, the next session too", function()
	Load()
	local chat = ns.Chat
	M.inGuild = true
	M.OpenChat()
	eq(chat:GetChatAttr("chatType"), "SAY", "a first chat is on /s")
	M.Tap("PADRSHOULDER")
	eq(chat:GetChatAttr("chatType"), "YELL", "RB: the next channel")
	M.Tap("PADRSHOULDER")
	eq(chat:GetChatAttr("chatType"), "GUILD", "party and raid are passed over by someone in neither")
	M.Tap("PADLSHOULDER")
	eq(chat:GetChatAttr("chatType"), "YELL", "LB: the one before")
	M.Tap("PADRSHOULDER")
	Taps("PAD1", "PAD4")
	eq(LastSent().chatType, "GUILD", "the message goes to the guild")
	eq(ChatFrame1EditBox:GetAttribute("chatType"), "SAY", "the chat's own channel is not written to")
	M.Tap("PAD2")
	eq(chat:IsOpen(), false, "closed")

	M.OpenChat()
	eq(chat:GetChatAttr("chatType"), "GUILD", "the next chat opens on the guild")
	M.Tap("PAD2")
	eq(ns.db.chatChannel.chatType, "GUILD", "kept with the character's settings")

	-- The next session: nothing is left in memory, only what was saved.
	chat.sticky, chat.stickyBase = nil, nil
	OtherCharacter(GamepadUnlockedCharacterDB)
	M.OpenChat()
	eq(chat:GetChatAttr("chatType"), "GUILD", "and it is the guild again after logging in")
	M.Tap("PAD2")

	-- A whisper opened by the game (a name clicked) is written on that once, and then kept too.
	M.OpenChat("WHISPER", "Friend")
	eq(chat:GetChatAttr("chatType"), "WHISPER", "a whisper the game opened is a whisper")
	Taps("PAD1", "PAD4")
	eq(LastSent().chatType, "WHISPER", "sent as one")
	eq(LastSent().target, "Friend", "to that player")
	M.Tap("PAD2")
	M.OpenChat()
	eq(chat:GetChatAttr("tellTarget"), "Friend", "the last channel written on is that whisper")
	M.Tap("PAD2")
	-- A whisper to someone else that is opened and closed without a word changes nothing.
	M.OpenChat("WHISPER", "Stranger")
	eq(chat:GetChatAttr("tellTarget"), "Stranger", "a whisper opened for someone else is theirs")
	M.Tap("PAD2")
	M.OpenChat()
	eq(chat:GetChatAttr("tellTarget"), "Friend", "but nothing was written there: the channel kept is still the last one written on")
	M.Tap("PAD2")

	-- The player moves the chat's own channel by hand: that is the latest choice.
	M.SetChatSticky("PARTY")
	M.OpenChat()
	eq(chat:GetChatAttr("chatType"), "PARTY", "a channel typed by hand since wins")
	eq(ns.db.chatChannel, nil, "and the one kept is let go")
	M.Tap("PAD2")

	chat.db.settings.stickyChannel = false
	M.SetChatSticky("SAY")
	M.OpenChat()
	Taps("PADRSHOULDER", "PAD1", "PAD4")
	eq(LastSent().chatType, "YELL", "with the setting off a channel can still be picked")
	M.Tap("PAD2")
	M.OpenChat()
	eq(chat:GetChatAttr("chatType"), "SAY", "but the next chat is on its own channel")
end)

test("the chat keyboard open as a fight starts stays open: its keys go to the bar's secure code", function()
	Load()
	local chat = ns.Chat
	M.OpenChat()
	M.Tap("PAD1")
	eq(chat:GetText(), "g", "typed")
	M.EnterCombat()
	eq(chat:IsOpen(), true, "still open in the fight")
	eq(Binding("PAD1"), "click:GamepadUnlockedChatPadPAD1", "A still types")
	eq(Binding("PAD4"), "click:GamepadUnlockedChatSendNow", "Y sends the fight's way")
	eq(Binding("PAD2"), "click:GamepadUnlockedChatClose", "B closes")
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "the triggers are the bar's for the fight")
	Taps("PADDRIGHT", "PAD1")
	eq(chat:GetText(), "gh", "typing goes on")
	M.Tap("PAD4")
	eq(LastSent().text, "gh", "Y sent it")
	eq(LastSent().chatType, "SAY", "on the chat's channel")
	eq(chat:GetText(), "", "and the keyboard is empty again")
	M.Tap("PAD1")
	M.Tap("PAD2")
	eq(chat:IsOpen(), false, "B closed it")
	eq(Binding("PAD1"), "cmd:JUMP", "the bar has its buttons back")
	M.LeaveCombat()
end)

test("the Chat keyboard job opens the keyboard in a fight, and B keeps the message for next time", function()
	Load()
	local chat = ns.Chat
	local toggle = M.frames.GamepadUnlockedChatToggle
	M.EnterCombat()
	M.Click(toggle, "LeftButton", true)
	M.Advance(0)
	eq(chat:IsOpen(), true, "open in the fight")
	eq(Binding("PAD1"), "click:GamepadUnlockedChatPadPAD1", "with its keys")
	M.Tap("PAD1")
	M.Tap("PAD2")
	eq(chat:IsOpen(), false, "B closes")
	ChatFrame1EditBox:GetScript("OnEscapePressed")(ChatFrame1EditBox)
	M.Click(toggle, "LeftButton", true)
	M.Advance(0)
	eq(chat:GetText(), "g", "what was typed is back")
	M.Click(toggle, "LeftButton", true)
	eq(chat:IsOpen(), false, "the job again closes it")
	eq(Binding("PAD1"), "cmd:JUMP", "and the bar has its buttons")
	M.LeaveCombat()
end)

test("a chat closed some other way in a fight leaves B to give the buttons back, or the fight's end", function()
	Load()
	local chat = ns.Chat
	M.OpenChat()
	M.EnterCombat()
	ChatFrame1EditBox:GetScript("OnEscapePressed")(ChatFrame1EditBox)
	eq(chat:IsOpen(), false, "closed by Escape")
	eq(Binding("PAD1"), "click:GamepadUnlockedChatPadPAD1", "its keys are still over the bar's: ordinary code cannot take them back")
	M.Tap("PAD1")
	eq(chat:IsOpen(), false, "and do nothing")
	M.LeaveCombat()
	eq(Binding("PAD1"), "cmd:JUMP", "the fight's end gives them back")
end)

test("the keyboard switched off: its job opens nothing in a fight, and the buttons stay the bar's", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("keyboard off")
	ns.Refresh()
	M.EnterCombat()
	M.Click(M.frames.GamepadUnlockedChatToggle, "LeftButton", true)
	eq(Binding("PAD1"), "cmd:JUMP", "the bar's")
	M.LeaveCombat()
end)

test("quick phrases in a fight: opened by their job, A sends, B closes", function()
	Load()
	local phrases = ns.Chat.Phrases
	M.EnterCombat()
	M.Click(M.frames.GamepadUnlockedPhrasesToggle, "LeftButton", true)
	eq(phrases:IsOpen(), true, "open in the fight")
	eq(Binding("PAD1"), "click:GamepadUnlockedPhrasesSendNow", "A sends")
	M.Tap("PAD1")
	eq(LastSent().text ~= nil, true, "a phrase was sent")
	eq(phrases:IsOpen(), false, "and the window closed")
	eq(Binding("PAD1"), "click:GamepadUnlockedPhrasesSendNow", "its keys wait for B")
	M.Tap("PAD2")
	eq(Binding("PAD1"), "cmd:JUMP", "B: the bar's again")
	M.LeaveCombat()
end)

test("a window opened from a trigger's layer keeps the controller when the trigger is let go", function()
	Load()
	local chat = ns.Chat
	local phrases = chat.Phrases
	-- Triggers that are held, not toggled: letting one go makes the bar bind its buttons again.
	ns.db.toggleLayers = false
	ns.Layout.SetRole(1, 1, "cmd:GAMEPADUNLOCKED_PHRASES")
	ns.Layout.SetRole(1, 3, "cmd:GAMEPADUNLOCKED_CHATKEYBOARD")
	ns.RequestRefresh()
	M.KeyDown("PADLTRIGGER")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedPhrasesToggle", "LT + D-pad Left is Quick phrases")
	M.KeyDown("PADDLEFT")
	eq(phrases:IsOpen(), true, "which opens the window")
	M.KeyUp("PADDLEFT")
	M.KeyUp("PADLTRIGGER")
	M.Advance(0.05)
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedPhrasesPadPADDLEFT", "the D-pad is the window's, trigger let go or not")
	eq(Binding("PAD1"), "click:GamepadUnlockedPhrasesSend", "and A")
	eq(Binding("PAD2"), "click:GamepadUnlockedPhrasesPadPAD2", "and B")
	Taps("PADDRIGHT", "PAD1")
	eq(LastSent().text, "Nice one", "the D-pad picks and A sends")
	eq(phrases:IsOpen(), false, "closed")
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "the bar is back")
	eq(ns.Bindings:GetActiveSet(), 0, "on its main layer")

	M.KeyDown("PADLTRIGGER")
	M.KeyDown("PADDRIGHT")
	M.Advance(0)
	M.KeyUp("PADDRIGHT")
	M.KeyUp("PADLTRIGGER")
	eq(chat:IsOpen(), true, "LT + D-pad Right opens the keyboard")
	eq(Binding("PAD1"), "click:GamepadUnlockedChatPadPAD1", "whose keys stay its own too")
	Taps("PAD1", "PAD4")
	eq(LastSent().text, "g", "typed and sent")
	Taps("PAD2")
	eq(chat:IsOpen(), false, "B closes")

	-- Triggers that toggle their layer.
	ns.db.toggleLayers = true
	ns.RequestRefresh()
	M.Tap("PADLTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 1, "LT pressed once: its layer")
	M.Tap("PADDLEFT")
	M.Advance(0.05)
	eq(phrases:IsOpen(), true, "the window opens from there as well")
	Taps("PADDDOWN", "PAD1")
	eq(LastSent().text, "brb", "and is worked the same: down from where the highlight was left")
end)

test("the bar's settings applied while the keyboard is open wait for it to close", function()
	Load()
	local chat = ns.Chat
	M.OpenChat()
	SlashCmdList.GAMEPADUNLOCKED("key 1 PADPADDLE4")
	eq(Binding("PADLTRIGGER"), nil, "the bar binds nothing under the keyboard")
	eq(Binding("PADPADDLE4"), nil, "not even a key the keyboard does not use")
	eq(Binding("PAD1"), "click:GamepadUnlockedChatPadPAD1", "the keyboard keeps its keys")
	M.Tap("PAD2")
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "the triggers are the bar's once it closes")
	eq(Binding("PADPADDLE4"), "click:GamepadUnlockedKey0_1", "with the setting that was changed meanwhile")
end)

test("the mouse pointer is put away when the keyboard opens", function()
	Load()
	local chat = ns.Chat
	M.Tap("PAD4")
	M.Advance(0.02)
	eq(M.PointerVisible(), true, "Y brought the pointer out")
	M.OpenChat()
	eq(chat:IsOpen(), true, "the chat is opened")
	eq(M.cursorControl, false, "the stick no longer steers the pointer")
	M.Advance(0.02)
	M.Advance(0.25)
	eq(Binding("PAD1"), "click:GamepadUnlockedChatPadPAD1", "and the keyboard has its keys")
	Taps("PADDRIGHT", "PAD1")
	eq(chat:GetText(), "h", "which type")
	eq(#M.clicks, 0, "no mouse click came of it")
end)

test("quick phrases: the D-pad or the stick picks, the bumpers change the channel, A sends and B closes", function()
	Load()
	local phrases = ns.Chat.Phrases
	M.inGroup = true
	SlashCmdList.GAMEPADUNLOCKED("phrases")
	M.Advance(0.1)
	eq(phrases:IsOpen(), true, "/gpu phrases opens the window")
	eq(phrases.channel, "p", "in a party it starts on the party's channel")
	eq(Binding("PAD1"), "click:GamepadUnlockedPhrasesSend", "A sends")
	eq(Binding("PADDRIGHT"), "click:GamepadUnlockedPhrasesPadPADDRIGHT", "the D-pad picks")
	eq(Binding("PADLTRIGGER"), nil, "the bar has let go of the controller")
	M.Tap("PAD1")
	eq(LastSent().text, "gg", "the first phrase")
	eq(LastSent().chatType, "PARTY", "to the party")
	eq(#M.sent, 1, "once")
	eq(phrases:IsOpen(), false, "and the window closes")
	eq(Binding("PAD1"), "cmd:JUMP", "A is the bar's again")
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "with its triggers")

	phrases:Toggle()
	M.Tap("PADDRIGHT")
	M.Tap("PADRSHOULDER")
	eq(phrases.channel, "y", "RB: the next channel there is (no raid, no guild)")
	M.Tap("PAD1")
	eq(LastSent().text, "Nice one", "the phrase the D-pad moved to")
	eq(LastSent().chatType, "YELL", "on the channel picked")

	phrases:Toggle()
	M.Stick("Left", 0, -1)
	eq(phrases.row, 2, "the left stick pulled down: the next row")
	M.Advance(0.4)
	eq(phrases.row, 3, "held, it goes on")
	M.Stick("Left", 0, 0)
	M.Advance(0.4)
	eq(phrases.row, 3, "let go, it stops")
	M.Stick("Left", 1, 0)
	M.Stick("Left", 0, 0)
	M.Tap("PAD1")
	eq(LastSent().text, "Need mana", "and A sends what the stick picked: two rows down, one to the right")

	phrases:Toggle()
	for _ = 1, 2 do M.Tap("PADDDOWN") end
	Taps("PADDLEFT", "PADDLEFT", "PAD1")
	eq(M.macroLines[#M.macroLines], "/wave", "a phrase that is a command is run as one")
	eq(#M.sent, 3, "and says nothing")

	phrases:Toggle()
	M.KeyDown("PAD2")
	eq(phrases:IsOpen(), true, "B closes on its release")
	M.KeyUp("PAD2")
	eq(phrases:IsOpen(), false, "closed")
	M.EnterCombat()
	phrases:Toggle()
	eq(phrases:IsOpen(), false, "not in a fight")
	M.LeaveCombat()
end)

test("quick phrases: a phrase is rewritten with the keyboard, and the defaults can be put back", function()
	Load()
	local chat = ns.Chat
	local phrases = chat.Phrases
	eq(chat.db.settings.phrases, nil, "nothing is saved while the phrases are the default ones")
	phrases:Toggle()
	M.Tap("PAD3")
	eq(chat:IsOpen(), true, "X brings the keyboard up to write the phrase")
	eq(chat:GetText(), "gg", "holding the phrase as it is")
	eq(Binding("PAD4"), "click:GamepadUnlockedChatPrompt", "Y confirms")
	eq(Binding("PAD1"), "click:GamepadUnlockedChatPadPAD1", "A types")
	M.Tap("PAD1")
	eq(chat:GetText(), "ggg", "a letter added")
	M.Tap("PAD4")
	eq(chat:IsOpen(), false, "the keyboard goes")
	eq(phrases:IsOpen(), true, "the window stays")
	eq(chat.db.settings.phrases.rows[1].tiles[1], "ggg", "the phrase is the player's now, and saved")
	eq(#M.sent, 0, "nothing was said")
	M.Advance(0.05)
	M.Tap("PAD1")
	eq(LastSent().text, "ggg", "A sends the new one")

	phrases:Toggle()
	M.Tap("PAD3")
	chat:SetText("something else")
	M.Tap("PAD2")
	eq(chat.db.settings.phrases.rows[1].tiles[1], "ggg", "B while writing changes nothing")
	eq(phrases:IsOpen(), true, "and goes back to the window")
	M.Advance(0.05)

	-- Y: the keyboard with the phrase, to add to it and send it as a message.
	M.Tap("PAD4")
	eq(phrases:IsOpen(), false, "Y leaves the window")
	eq(chat:IsOpen(), true, "for the keyboard")
	eq(chat:GetText(), "ggg", "with the phrase in it")
	M.Advance(0.05)
	M.Tap("PAD4")
	eq(LastSent().text, "ggg", "which Y sends")
	eq(chat:IsOpen(), false, "and that closes a keyboard that is on no chat")
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "the bar has the controller back")

	phrases:Reset()
	eq(chat.db.settings.phrases, nil, "the defaults are back, and nothing is saved again")
	eq(phrases:Grid().rows[1].tiles[1], "gg", "gg")
end)

test("the phrases' bubble at the end of the suggestions opens them from the keyboard, and A closes the chat with them", function()
	Load()
	local chat = ns.Chat
	local phrases = chat.Phrases
	M.inGuild = true
	M.OpenChat()
	Taps("PADRSHOULDER", "PADRSHOULDER")
	eq(chat:GetChatAttr("chatType"), "GUILD", "the keyboard on the guild")
	Taps("PADDUP", "PADDUP")
	eq(chat.state.activeRow, "suggestions", "up to the suggestions row: the bubble is there even with no word to suggest")
	M.Tap("PADDLEFT")
	eq(chat.state.phrasesChip, true, "left from the first place comes round to the bubble")
	M.Tap("PAD1")
	eq(phrases:IsOpen(), true, "A opens the phrases")
	eq(chat:IsOpen(), false, "in place of the keyboard")
	eq(phrases.channel, "g", "on the keyboard's channel")
	M.Tap("PAD2")
	eq(chat:IsOpen(), true, "B brings the keyboard back")
	eq(ChatFrame1EditBox:HasFocus(), true, "on the chat, which never closed")

	Taps("PADDUP", "PADDUP", "PADDLEFT", "PAD1")
	eq(phrases:IsOpen(), true, "the phrases again")
	M.Advance(0.05)
	M.Tap("PAD1")
	eq(LastSent().text, "gg", "a phrase sent from there")
	eq(LastSent().chatType, "GUILD", "to the guild")
	eq(phrases:IsOpen(), false, "closes the window")
	eq(chat:IsOpen(), false, "the keyboard")
	eq(ChatFrame1EditBox:HasFocus(), false, "and the chat")
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "and the bar has the controller back")
end)

test("the chat keyboard stays away when it is switched off, when Gamepad Unlocked is, and under the Gamepad UI", function()
	Load()
	local chat = ns.Chat
	SlashCmdList.GAMEPADUNLOCKED("keyboard off")
	M.OpenChat()
	eq(chat:IsOpen(), false, "/gpu keyboard off: the chat opens without it")
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "and the keys are left alone")
	ChatFrame1EditBox:GetScript("OnEscapePressed")(ChatFrame1EditBox)
	M.Click(M.frames.GamepadUnlockedChatToggle, "LeftButton", true)
	M.Advance(0)
	eq(chat:IsOpen(), false, "the job does nothing either")
	truthy(Printed("chat keyboard is switched off"), "and says so")
	chat.Phrases:Toggle()
	eq(chat.Phrases:IsOpen(), true, "the quick phrases are still there")
	chat.Phrases:Toggle()

	SlashCmdList.GAMEPADUNLOCKED("keyboard on")
	chat.db.settings.autoOpen = false
	M.OpenChat()
	eq(chat:IsOpen(), false, "Open with the chat unticked: a chat opened by hand has no keyboard")
	M.Click(M.frames.GamepadUnlockedChatToggle, "LeftButton", true)
	eq(chat:IsOpen(), true, "the job brings it up on that chat")
	M.Tap("PAD2")
	chat.db.settings.autoOpen = true

	SlashCmdList.GAMEPADUNLOCKED("off")
	M.OpenChat()
	eq(chat:IsOpen(), false, "Gamepad Unlocked switched off: no keyboard")
	chat.Phrases:Toggle()
	eq(chat.Phrases:IsOpen(), false, "and no phrases")
	ChatFrame1EditBox:GetScript("OnEscapePressed")(ChatFrame1EditBox)
	SlashCmdList.GAMEPADUNLOCKED("on")
	M.OpenChat()
	eq(chat:IsOpen(), true, "back with it")
end)

test("under the Gamepad UI the chat keyboard is idle like the rest", function()
	M.gamepadUI = true
	Load()
	M.OpenChat()
	eq(ns.Chat:IsOpen(), false, "Gamepad Unlocked stands down there, and so does its keyboard")
	eq(M.bindings.PAD1, nil, "no key is taken")
end)

test("a saved chat file that was edited by hand does not stop the keyboard", function()
	GamepadUnlockedChatDB = { settings = { scale = 40, kbLayout = "nonsense", lang = "xx", modules = "yes", phrases = { rows = "no" } }, words = "none", pos = 3 }
	Load(nil, { chatChannel = { chatType = 5 } })
	local chat = ns.Chat
	eq(chat.db.settings.scale, 1, "a size out of range is the default")
	eq(chat:GetLanguage().key, "en", "an unknown language is English")
	eq(ns.db.chatChannel, nil, "a channel that is none is dropped")
	M.OpenChat()
	eq(chat:IsOpen(), true, "and the keyboard opens")
	Taps("PAD1", "PAD4")
	eq(LastSent().text, "g", "an unknown layout is QWERTY, and it sends")
	M.Tap("PAD2")
	chat.Phrases:Toggle()
	eq(chat.Phrases:Grid().rows[1].tiles[1], "gg", "broken phrases are the default ones")
end)

test("every picture the chat keyboard and the phrases ask for is a file in Chat/Textures", function()
	Load()
	local chat = ns.Chat
	for _, style in ipairs({ "xbox", "playstation", "nintendo" }) do
		ns.db.labelStyle = style
		M.OpenChat()
		Taps("PAD1", "PADDUP", "PADDUP", "PADDDOWN", "PADDDOWN", "PADDLEFT")
		chat:SetText("")
		M.Tap("PAD2")
		chat.Phrases:Toggle()
		chat.Phrases:Toggle()
	end
	local prefix = "Interface\\AddOns\\GamepadUnlocked\\Chat\\Textures\\"
	local count = 0
	for texture in pairs(M.textures) do
		if texture:sub(1, #prefix) == prefix then
			local file = "GamepadUnlocked/Chat/Textures/" .. texture:sub(#prefix + 1) .. ".tga"
			truthy(FileExists(file), "the file for " .. texture .. " (" .. file .. ")")
			count = count + 1
		end
	end
	truthy(count >= 15, "pictures asked for: " .. count)
	-- And none is shipped that nothing asks for.
	for _, name in ipairs({ "ck_wheel_bg_8", "ck_dw_hub", "ck_sk_cursor" }) do
		eq(FileExists("GamepadUnlocked/Chat/Textures/" .. name .. ".tga"), false, "the old keyboards' " .. name .. " is gone")
	end
end)

---------------------------------------------------------------------------
-- Grouping up with the target (Layout.GROUP_JOBS)
---------------------------------------------------------------------------
local function LastLine()
	return M.macroLines[#M.macroLines]
end

test("invite or ask to join: the one that applies out of combat, both lines in a fight", function()
	Load()
	ns.Layout.SetRole(0, 1, "cmd:GAMEPADUNLOCKED_INVITEORREQUEST")
	ns.RequestRefresh()
	M.target = "Loner"
	M.Tap("PADDLEFT")
	eq(table.concat(M.macroLines, " | "), "/invite", "a target who is alone is invited, and nothing else is tried")
	M.target = "Member"
	M.grouped.Member = true
	M.Tap("PADDLEFT")
	eq(table.concat(M.macroLines, " | "), "/invite | /requestinvite %t", "one who is in a group is asked to let you join")
	M.target = nil
	M.Tap("PADDLEFT")
	eq(LastLine(), "/invite", "with nobody targeted it is the plain invite, which the game answers itself")

	-- In a fight the button cannot be changed, and the game may not say who the target is.
	M.sealTarget = true
	M.target = "Member"
	M.macroLines = {}
	M.EnterCombat()
	M.Tap("PADDLEFT")
	eq(table.concat(M.macroLines, " | "), "/invite | /requestinvite %t", "both lines: the game carries out the one that applies")
	M.target = "Loner"
	M.Tap("PADDLEFT")
	eq(#M.macroLines, 4, "whoever is targeted")
	M.LeaveCombat()
	M.macroLines = {}
	M.Tap("PADDLEFT")
	eq(table.concat(M.macroLines, " | "), "/invite", "and after the fight it picks again")
end)

test("Target's menu opens the game's own menu for the target, and brings the pointer out to work it", function()
	Load()
	ns.Layout.SetRole(0, 1, "cmd:GAMEPADUNLOCKED_TARGETMENU")
	ns.RequestRefresh()
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedGroupMenu", "the job on a button of the bar")
	M.target = "Friend"
	M.Tap("PADDLEFT")
	M.Advance(0.02)
	eq(#M.menusOpened, 1, "one menu, for a press and its release")
	eq(M.menusOpened[1], "target", "the target's")
	eq(M.PointerVisible(), true, "the mouse pointer is out to pick from it")

	M.sealTarget = true
	M.EnterCombat()
	M.Tap("PADDLEFT")
	eq(#M.menusOpened, 2, "in a fight too")
	M.LeaveCombat()

	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	M.GameHidesPointer()
	M.Tap("PADDLEFT")
	M.Advance(0.02)
	eq(#M.menusOpened, 3, "with mouse mode off the menu still opens")
	eq(M.cursorControl, false, "but the pointer is left to the mouse")
	eq(#M.luaErrors, 0, "and nothing went wrong along the way")
end)

test("Accept group invite or request says yes to the game's question about a group, and to no other", function()
	Load()
	ns.Layout.SetRole(0, 1, "cmd:GAMEPADUNLOCKED_ACCEPTGROUP")
	ns.RequestRefresh()
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedGroupAccept", "the job on a button of the bar")
	M.Tap("PADDLEFT")
	eq(#M.popupAnswers, 0, "with nothing asked it does nothing")
	M.Ask("DELETE_ITEM")
	M.Tap("PADDLEFT")
	eq(#M.popupAnswers, 0, "a question about something else is not answered")
	M.Ask("PARTY_INVITE")
	M.Tap("PADDLEFT")
	eq(#M.popupAnswers, 1, "an invitation is accepted, once for a press and its release")
	eq(M.popupAnswers[1].which, "PARTY_INVITE", "that one")
	eq(M.popupAnswers[1].button, 1, "by its first button, Accept")
	M.Ask("GROUP_INVITE_CONFIRMATION")
	M.EnterCombat()
	M.Tap("PADDLEFT")
	eq(M.popupAnswers[2].which, "GROUP_INVITE_CONFIRMATION", "and so is someone asking to join, in a fight too")
	M.LeaveCombat()
	truthy(FileExists("GamepadUnlocked/Art/Role-Accept.tga"), "the job has a picture")
end)
test("every page has thirty-two slots of its own: eight for Main and eight for each trigger set, none shared", function()
	Load({ roles = { "action", "action", "action", "action", "action", "action", "action", "action" }, mouseStep = 2, mouseMode = false })
	local owner, count = {}, 0
	for page = 1, 3 do
		for set = 0, 3 do
			for index = 1, 8 do
				local slot = ns.Layout.GetSlot(set, index, page)
				local name = ("page %d, set %d, button %d"):format(page, set, index)
				eq(owner[slot], nil, name .. " has slot " .. slot .. " to itself")
				owner[slot] = name
				count = count + 1
			end
		end
	end
	eq(count, 96, "three pages of thirty-two")
end)
test("an item that binds when picked up is confirmed by pressing the same roll again", function()
	Load()
	ns.Layout.SetRole(0, 1, "cmd:GAMEPADUNLOCKED_ROLLNEED")
	ns.Layout.SetRole(0, 2, "cmd:GAMEPADUNLOCKED_ROLLGREED")
	ns.Layout.SetRole(0, 3, "cmd:GAMEPADUNLOCKED_ROLLPASS")
	ns.RequestRefresh()
	M.rolls = { { id = 21, name = "Helm", bop = true }, { id = 22, name = "Boots", bop = true }, { id = 23, name = "Gem" } }
	M.Tap("PADDLEFT")
	truthy(M.popups.CONFIRM_LOOT_ROLL, "Need on it: the game asks first")
	eq(#M.popupAnswers, 0, "and nothing is confirmed by one press")
	M.Tap("PADDLEFT")
	eq(#M.popupAnswers, 1, "Need again says yes to that question")
	eq(M.popupAnswers[1].which, "CONFIRM_LOOT_ROLL", "that one")
	eq(#M.rollsMade, 1, "without answering another item")

	M.Tap("PADDLEFT")
	eq(M.rollsMade[2].id, 22, "the next item: Need")
	truthy(M.popups.CONFIRM_LOOT_ROLL, "asked again")
	M.Tap("PADDRIGHT")
	eq(M.popups.CONFIRM_LOOT_ROLL, nil, "Pass instead takes the question back")
	eq(M.rollsMade[3].id .. ":" .. M.rollsMade[3].kind, "22:0", "and passes on that same item")
	eq(#M.popupAnswers, 1, "nothing more was confirmed")
	truthy(Printed("Pass instead: %[Boots%]"), "and chat says so")
	M.Tap("PADDUP")
	eq(M.rollsMade[4].id .. ":" .. M.rollsMade[4].kind, "23:2", "the third item: Greed, with no question")
end)
test("while the mouse pointer is out the triggers are the mouse wheel, and triggers again when it is put away", function()
	Load()
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "a trigger is a trigger")
	M.Tap("PAD4")
	M.Advance(0.02)
	eq(M.PointerVisible(), true, "Y brings the pointer out")
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedScroll1", "the left trigger is the wheel turned up")
	eq(Binding("PADRTRIGGER"), "click:GamepadUnlockedScroll2", "the right one the wheel turned down")

	-- Over a window that listens to the wheel: its own handler is run, as the wheel would run it.
	local map = CreateFrame("Frame", "TestMap", UIParent)
	local canvas = CreateFrame("Frame", nil, map)
	local turned = {}
	map:SetScript("OnMouseWheel", function(_, delta) turned[#turned + 1] = delta end)
	M.mouseOver = canvas
	M.Tap("PADLTRIGGER")
	eq(table.concat(turned, " "), "1", "LT over the map: one notch up, to the window the pointer is in")
	M.Tap("PADRTRIGGER")
	eq(table.concat(turned, " "), "1 -1", "RT: one notch down")
	M.KeyDown("PADLTRIGGER")
	M.Advance(0.4)
	M.Advance(0.1)
	eq(#turned, 5, "held, it goes on turning")
	M.KeyUp("PADLTRIGGER")
	M.Advance(0.4)
	eq(#turned, 5, "and stops when it is let go")
	eq(ns.Bindings:GetActiveSet(), 0, "no layer was picked by any of that")
	eq(M.zoomed, 0, "and the camera stayed where it was")

	-- Over the world: the camera, which is what the wheel does there.
	M.mouseOver = nil
	M.Tap("PADLTRIGGER")
	eq(M.zoomed, 1, "LT over the world zooms in")
	Taps("PADRTRIGGER", "PADRTRIGGER")
	eq(M.zoomed, -1, "RT zooms out")

	M.Tap("PAD4")
	M.Advance(0.02)
	eq(M.PointerVisible(), false, "the pointer put away")
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "the triggers are triggers again")
	M.Tap("PADRTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 2, "and pick their layer")
	M.Tap("PADRTRIGGER")

	-- In a fight the bindings follow the pointer too: the mouse button changes them itself.
	M.EnterCombat()
	M.Tap("PAD4")
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedScroll1", "out in a fight: the wheel")
	M.Tap("PADLTRIGGER")
	eq(M.zoomed, 0, "which turns")
	M.Tap("PAD4")
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "away in a fight: a trigger")
	M.LeaveCombat()

	SlashCmdList.GAMEPADUNLOCKED("scroll off")
	M.Tap("PAD4")
	M.Advance(0.02)
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "/gpu scroll off: the triggers stay triggers with the pointer out")
end)

---------------------------------------------------------------------------
-- The wheels (Wheel.lua)
---------------------------------------------------------------------------
-- A setup with wheel `wheel` on X (no trigger held), and spells the slots can take.
local function WheelOnX(wheel)
	Load()
	M.spellNames[1766], M.spellNames[1776] = "Kick", "Gouge"
	while ns.Wheel:GetCount() < wheel do ns.Wheel:Add() end
	ns.Layout.SetRole(0, 5, "cmd:GAMEPADUNLOCKED_WHEEL" .. wheel)
	ns.RequestRefresh()
	eq(Binding("PAD3"), "click:GamepadUnlockedWheel" .. wheel, "X is the wheel")
	return _G.GamepadUnlockedWheelRing
end

local function Tilt(stick, x, y)
	M.sticks[stick == "left" and 1 or 2] = { x, y }
	M.Stick(stick == "left" and "Left" or "Right", x, y)
end

-- Holds X, tilts the right stick, lets go.
local function Flick(x, y)
	M.KeyDown("PAD3")
	Tilt("right", x, y)
	M.KeyUp("PAD3")
	Tilt("right", 0, 0)
end

local function Lines()
	return table.concat(M.macroLines, " | ")
end

test("a wheel: hold, tilt towards a slot and let go uses that slot, in a fight too", function()
	local ring = WheelOnX(3)
	ns.Wheel:SetRole(3, 3, "spell:1766") -- to the right
	ns.Wheel:SetRole(3, 7, "spell:1776") -- to the left
	M.EnterCombat()
	M.macroLines = {}
	M.KeyDown("PAD3")
	truthy(ring:IsShown(), "the press brings the ring up")
	eq(Lines(), "", "and uses nothing")
	truthy(ring.__sticks, "the ring takes the sticks while it is up: they move neither you nor the camera")
	Tilt("right", 0.9, 0.05)
	eq(ring.slots[3].lit:GetAlpha(), 1, "the slot the stick points at lights up")
	M.KeyUp("PAD3")
	eq(Lines(), "/cast Kick", "letting go casts it, by its name")
	eq(ring:IsShown(), false, "and the ring goes away")
	Flick(-0.7, -0.1)
	eq(Lines(), "/cast Kick | /cast Gouge", "the next time, the slot to the left")
	M.LeaveCombat()
end)

test("a wheel: let go with the stick at rest, or on an empty slot, and nothing is used", function()
	local ring = WheelOnX(3)
	ns.Wheel:SetRole(3, 1, "spell:1766")
	M.EnterCombat()
	M.macroLines = {}
	Flick(0.1, 0.2) -- within the dead zone
	eq(Lines(), "", "at rest: nothing")
	eq(ring:IsShown(), false, "the ring is put away")
	Flick(0, -1) -- slot 5, empty
	eq(Lines(), "", "an empty slot: nothing")
	Flick(0, 1)
	eq(Lines(), "/cast Kick", "and it still works after")
	M.LeaveCombat()
end)

test("several wheels, each on a button of its own, with slots of their own; one is up at a time", function()
	Load()
	M.spellNames[1766] = "Kick"
	ns.Layout.SetRole(0, 5, "cmd:GAMEPADUNLOCKED_WHEEL1")
	ns.Layout.SetRole(0, 6, "cmd:GAMEPADUNLOCKED_WHEEL2")
	ns.RequestRefresh()
	eq(Binding("PAD4"), "click:GamepadUnlockedWheel2", "Y is the second wheel")
	ns.Wheel:SetRole(2, 1, "spell:1766")
	M.units = { party1 = true, party2 = true }
	M.EnterCombat()
	M.targeted, M.macroLines = {}, {}
	M.KeyDown("PAD3")
	eq(ns.Wheel:GetOpen(), 1, "X brings up the first wheel")
	M.KeyDown("PAD4")
	eq(ns.Wheel:GetOpen(), 2, "Y brings up the second, which puts the first away")
	Tilt("right", 0, 1)
	M.KeyUp("PAD3")
	eq(table.concat(M.targeted, ","), "", "letting go of X, its wheel no longer up, does nothing")
	M.KeyUp("PAD4")
	eq(Lines(), "/cast Kick", "letting go of Y uses the second wheel's slot")
	Tilt("right", 0, 0)
	M.KeyDown("PAD3")
	Tilt("right", 0.7, 0.7) -- up-right: party member 1, on the first wheel as it comes
	M.KeyUp("PAD3")
	eq(table.concat(M.targeted, ","), "party1", "the first wheel still has its own slots")
	M.LeaveCombat()
end)

test("the first two wheels come filled: the party, and loot rolls with grouping up", function()
	Load()
	eq(ns.Wheel:GetName(1), "Party", "wheel 1")
	eq(ns.Wheel:GetRole(1, 1), "cmd:TARGETSELF", "up: yourself")
	eq(ns.Wheel:GetRole(1, 2), "cmd:TARGETPARTYMEMBER1", "then the party, clockwise")
	eq(ns.Wheel:GetName(2), "Loot and group", "wheel 2")
	eq(ns.Wheel:GetRole(2, 1), "cmd:GAMEPADUNLOCKED_ROLLNEED", "up: Need")
	eq(ns.Wheel:GetRole(2, 3), "cmd:GAMEPADUNLOCKED_ROLLGREED", "right: Greed")
	eq(ns.Wheel:GetRole(2, 5), "cmd:GAMEPADUNLOCKED_ROLLPASS", "down: Pass")
	eq(ns.Wheel:GetName(3), "Wheel 3", "the rest are empty")
	ns.Wheel:SetRole(1, 1, "none")
	ns.Wheel:SetName(1, "  Friends ")
	ns.RequestRefresh()
	eq(ns.Wheel:GetRole(1, 1), "none", "once changed, they stay changed")
	eq((ns.Layout.GetCommandInfo("GAMEPADUNLOCKED_WHEEL1")), "Wheel 1: Friends", "its name is in its job's label")
end)

test("a wheel's slot uses an item by its number and runs a macro of the player's by its name", function()
	WheelOnX(3)
	M.macros["Burst"] = "icon"
	ns.Wheel:SetRole(3, 1, "item:6948")
	ns.Wheel:SetRole(3, 5, "macro:Burst")
	M.EnterCombat()
	M.macroLines, M.macrosRun = {}, {}
	Flick(0, 1)
	eq(Lines(), "/use item:6948", "the item")
	Flick(0, -1)
	eq(table.concat(M.macrosRun, ","), "Burst", "the macro")
	M.LeaveCombat()
end)

test("a wheel offers only what a wheel can do: no Interact, no Jump, no pointer, no wheel", function()
	Load()
	local offered = {}
	for _, choice in ipairs(ns.Wheel:Choices(3, 1)) do offered[choice[1]] = choice[2] end
	truthy(offered.none, "empty")
	truthy(offered["cmd:GAMEPADUNLOCKED_PARTYNEXT"], "the party")
	truthy(offered["cmd:GAMEPADUNLOCKED_INVITE"], "grouping up")
	truthy(offered["cmd:GAMEPADUNLOCKED_ROLLNEED"], "loot rolls")
	truthy(offered["cmd:TARGETNEARESTENEMY"], "targeting")
	truthy(offered["cmd:STARTATTACK"], "attacking")
	truthy(offered["cmd:TARGETPARTYMEMBER2"], "party member 2, as the party frames show")
	for _, command in ipairs({ "INTERACTTARGET", "JUMP", "TOGGLEAUTORUN", "GAMEPADUNLOCKED_TOGGLECURSOR", "GAMEPADUNLOCKED_WHEEL1", "GAMEPADUNLOCKED_WHEEL3", "TOGGLEPINGLISTENER" }) do
		eq(offered["cmd:" .. command], nil, "not offered: " .. command)
	end
end)

test("the wheels can be used at the next press instead, and picked with the left stick", function()
	local ring = WheelOnX(3)
	ns.Wheel:SetRole(3, 1, "spell:1766")
	SlashCmdList.GAMEPADUNLOCKED("wheel fire press")
	SlashCmdList.GAMEPADUNLOCKED("wheel stick left")
	eq(ns.db.wheelFire, "press", "/gpu wheel fire press")
	eq(ns.db.wheelStick, "left", "/gpu wheel stick left")
	M.EnterCombat()
	M.macroLines = {}
	M.Tap("PAD3")
	truthy(ring:IsShown(), "a press brings the ring up, and it stays")
	Tilt("right", 0, 1)
	M.Tap("PAD3")
	eq(Lines(), "", "the right stick picks nothing now")
	M.Tap("PAD3")
	Tilt("right", 0, 0)
	Tilt("left", 0, 1)
	M.KeyDown("PAD3")
	eq(Lines(), "/cast Kick", "the second press uses the slot the left stick points at")
	M.KeyUp("PAD3")
	eq(Lines(), "/cast Kick", "once")
	eq(ring:IsShown(), false, "and the ring goes away")
	M.LeaveCombat()
end)

test("setting a wheel up: a spell or macro dropped on a slot is kept, and a click gives a job", function()
	local menus = UseMenus()
	local ring = WheelOnX(3)
	SlashCmdList.GAMEPADUNLOCKED("wheel 3")
	truthy(ring:IsShown() and ns.Wheel:GetEditing() == 3, "/gpu wheel 3 shows the third wheel to set up")
	M.SetCursor({ kind = "spell", spell = 1766 })
	ring.slots[2]:GetScript("OnReceiveDrag")(ring.slots[2])
	eq(ns.Wheel:GetRole(3, 2), "spell:1766", "the spell is slot 2's")
	eq(_G.GamepadUnlockedWheel3:GetAttribute("fc-value-2"), "/cast Kick", "which the button is handed")
	M.macros["Burst"] = "icon"
	PickupMacro("Burst")
	ring.slots[6]:GetScript("OnReceiveDrag")(ring.slots[6])
	eq(ns.Wheel:GetRole(3, 6), "macro:Burst", "a macro, by its name")
	ring.slots[2]:GetScript("OnDragStart")(ring.slots[2])
	eq(ns.Wheel:GetRole(3, 2), "none", "dragged off: the slot is empty")
	eq(select(4, GetCursorInfo()), 1766, "and the spell is on the cursor")
	ClearCursor()
	ring.slots[4]:GetScript("OnClick")(ring.slots[4])
	Pick(menus.last, "Invite target")
	eq(ns.Wheel:GetRole(3, 4), "cmd:GAMEPADUNLOCKED_INVITE", "a click on a slot gives it a job")
	eq(_G.GamepadUnlockedWheel3:GetAttribute("fc-value-4"), "/click GamepadUnlockedGroupInvite LeftButton true", "which the button is handed")
	SlashCmdList.GAMEPADUNLOCKED("wheel 3")
	eq(ring:IsShown(), false, "/gpu wheel 3 again puts it away")
end)

test("the wheels ask the game which of its sticks is the right one", function()
	M.stickNames = { "Movement", "Camera", "Left", "Right" }
	Load()
	eq(ns.Bindings.header:GetAttribute("fc-wheel-stick"), 2, "the camera stick, second in the list")
	M.stickNames = { "Left", "Right", "Movement", "Camera" }
end)

---------------------------------------------------------------------------
-- The settings window (Console.lua, ConsolePages.lua)
---------------------------------------------------------------------------
local function Console()
	return ns.Console
end

-- The row with the focus in the tab that is open, and its label
local function Focused()
	local row = Console():Page():FocusedRow()
	if not row then return nil end
	local label = row.label
	if type(label) == "function" then label = label() end
	return label, row
end

-- Moves the focus down the list until the row called `label`
local function FocusOn(label)
	local page = Console():Page()
	page.zone = "list"
	page:SetFocus(page:FocusIndex() or 1)
	for _ = 1, 40 do
		if Focused() == label then return end
		M.Tap("PADDUP")
	end
	for _ = 1, 40 do
		if Focused() == label then return end
		M.Tap("PADDDOWN")
	end
	error("no row called " .. label, 2)
end

-- Puts the focus on the row with id `id` in the tab that is open
local function FocusId(id)
	local page = Console():Page()
	page.zone = "list"
	for i, row in ipairs(page.rows) do
		if row.id == id then
			page:SetFocus(i)
			Console():Render()
			return row
		end
	end
	error("no row with id " .. id, 2)
end

-- Whether the tab that is open has a row (a heading included) called `label`
local function HasRow(label)
	for _, row in ipairs(Console():Page().rows) do
		local text = type(row.label) == "function" and row.label() or row.label
		if text == label then return true end
	end
	return false
end

-- From anywhere in the window, to section `index` of tab `key`, the focus in its list
local function GoTo(key, index)
	Console():SetTab(key, index)
end

test("settings window: LB and RB go through the tabs, and the window comes back where it was left", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("")
	local first = Console().tab
	M.Tap("PADRSHOULDER")
	truthy(Console().tab ~= first, "RB: the next tab")
	local second = Console().tab
	M.Tap("PADLSHOULDER")
	eq(Console().tab, first, "LB: back")
	M.Tap("PADRSHOULDER")
	SlashCmdList.GAMEPADUNLOCKED("")
	SlashCmdList.GAMEPADUNLOCKED("")
	eq(Console().tab, second, "opened again on the tab last used")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("settings window: a fight closes it and gives the controller back; it cannot be opened in one", function()
	Load()
	local barA = Binding("PAD1")
	SlashCmdList.GAMEPADUNLOCKED("")
	M.EnterCombat()
	eq(Console():IsOpen(), false, "closed as the fight starts")
	eq(Binding("PAD1"), barA, "the bar has its buttons")
	SlashCmdList.GAMEPADUNLOCKED("")
	eq(Console():IsOpen(), false, "not opened in a fight")
	truthy(Printed("can't be opened in combat"), "and says why")
	M.LeaveCombat()
end)

test("settings window: a wheel's slot takes a spell from the spellbook, and X empties it", function()
	Load()
	M.book = { { spell = 1766, name = "Kick" }, { spell = 1776, name = "Gouge" } }
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("wheels", 1)
	FocusId("wheel")
	M.Tap("PADDRIGHT") -- Wheel < 2 >
	FocusOn("Right")
	M.Tap("PAD1")
	local picker = Console():Page().picker
	truthy(picker:IsOpen(), "A opens what the slot can hold")
	M.Tap("PADRSHOULDER")
	eq(picker.def.lists[picker.list].label, "Spells", "RB: the spellbook")
	M.Tap("PADDDOWN")
	M.Tap("PAD1")
	eq(ns.Wheel:GetRole(2, 3), "spell:1776", "the spell is the slot's")
	eq(_G.GamepadUnlockedWheel2:GetAttribute("fc-value-3"), "/cast Gouge", "and the wheel's button casts it")
	M.Tap("PAD3")
	eq(ns.Wheel:GetRole(2, 3), "none", "X empties the slot")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("settings window: a wheel is renamed in a box over the window", function()
	Load()
	ns.Chat.db.settings.modules.keyboard = false -- the field alone, typed in with a keyboard
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("wheels", 1)
	FocusOn("Name")
	M.Tap("PAD1")
	local ask = Console().ask
	truthy(ask and ask:IsShown(), "A asks for the name")
	ask.edit:SetText("Healing")
	M.Tap("PAD1")
	eq(ns.Wheel:GetName(1), "Healing", "A keeps it")
	eq(ask:IsShown(), false, "and the box goes away")
	M.Advance(0.01)
	eq(Binding("PAD1"), "click:GamepadUnlockedConsolePadPAD1", "the window has the controller again, A once it was let go")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("Wheels tab: wheels are added and removed; Slots sets how many a wheel has, and the rows follow", function()
	Load()
	ns.Chat.db.settings.modules.keyboard = false
	eq(ns.Wheel:GetCount(), 2, "two to start")
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("wheels", 1)
	FocusId("addWheel")
	M.Tap("PAD1")
	eq(ns.Wheel:GetCount(), 3, "a third")
	eq(FocusId("wheel").text(), "3: Wheel 3", "and it is the one shown")
	FocusId("size")
	M.Tap("PADDLEFT")
	M.Tap("PADDLEFT")
	eq(ns.Wheel:GetSize(3), 6, "six slots")
	local slots = 0
	for _, row in ipairs(Console():Page().rows) do
		if (row.id or ""):match("^slot%d+$") then slots = slots + 1 end
	end
	eq(slots, 6, "six rows")
	FocusId("removeWheel")
	M.Tap("PAD1")
	eq(ns.Wheel:GetCount(), 3, "asks first")
	M.Tap("PAD1")
	eq(ns.Wheel:GetCount(), 2, "removed")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("a wheel of two slots: each takes half the circle, top and bottom", function()
	local ring = WheelOnX(1)
	ns.Wheel:SetSize(1, 2)
	ns.Wheel:SetRole(1, 1, "spell:1766")
	ns.Wheel:SetRole(1, 2, "spell:1776")
	ns.RequestRefresh()
	M.EnterCombat()
	M.macroLines = {}
	Flick(0.6, 0.6) -- up and to the right: still the top half
	eq(Lines(), "/cast Kick", "the top slot")
	Flick(-0.6, -0.6) -- down and to the left: the bottom half
	eq(Lines(), "/cast Kick | /cast Gouge", "the bottom slot")
	M.KeyDown("PAD3")
	eq(ring.slots[3]:IsShown(), false, "the ring shows two slots only")
	M.KeyUp("PAD3")
	M.LeaveCombat()
	eq(ns.Wheel.IndexFor(1, 0, 3), 2, "of three, to the right is the second")
end)

test("removing a wheel: the ones after it move up and their buttons follow; its own buttons lose the job", function()
	Load()
	ns.Wheel:Add()
	ns.Wheel:SetName(3, "Third")
	ns.Layout.SetRole(0, 5, "cmd:GAMEPADUNLOCKED_WHEEL3")
	ns.Layout.SetRole(0, 6, "cmd:GAMEPADUNLOCKED_WHEEL2")
	ns.Wheel:Remove(2)
	eq(ns.Wheel:GetCount(), 2, "two left")
	eq(ns.Wheel:GetName(2), "Third", "the third is the second now")
	eq(ns.Layout.GetRole(0, 5), "cmd:GAMEPADUNLOCKED_WHEEL2", "and X still brings it up")
	eq(ns.Layout.GetRole(0, 6), "action", "Y brought up the removed one: an action slot now")
end)

test("without FreeControl, nothing is taken and nothing is turned off", function()
	Load()
	eq(#M.disabled, 0, "nothing turned off")
	eq(Printed("FreeControl"), false, "and FreeControl is not mentioned")
end)

test("key bindings to FreeControl's commands are moved to ours, once", function()
	SetBinding("PADPADDLE2", "CLICK FreeControlWheel1:LeftButton")
	SetBinding("CTRL-F5", "FREECONTROL_TOGGLECURSOR")
	SetBinding("PADPADDLE3", "JUMP")
	Load()
	eq(GetBindingAction("PADPADDLE2"), "CLICK GamepadUnlockedWheel1:LeftButton", "a wheel's button")
	eq(GetBindingAction("CTRL-F5"), "GAMEPADUNLOCKED_TOGGLECURSOR", "a command, with a modifier, on the keyboard")
	eq(GetBindingAction("PADPADDLE3"), "JUMP", "the game's own are left alone")
	truthy(#M.savedBindings > 0, "and saved")
	truthy(Printed("Moved 2 key bindings from FreeControl"), "said")
	SetBinding("PADPADDLE4", "CLICK FreeControlWheel2:LeftButton")
	OtherCharacter(GamepadUnlockedCharacterDB)
	eq(GetBindingAction("PADPADDLE4"), "CLICK FreeControlWheel2:LeftButton", "not looked for again on this character")
end)


---------------------------------------------------------------------------
-- Profile › Page › Bar › Button
---------------------------------------------------------------------------
local function Spell(spell, name)
	M.book[#M.book + 1] = { spell = spell, name = name or ("Spell " .. spell) }
	M.spellNames[spell] = name or ("Spell " .. spell)
end

local function Put(slot, spell)
	M.actions[slot] = { texture = "spell " .. spell, spell = spell }
	M.Fire("ACTIONBAR_SLOT_CHANGED", slot)
end

local function Holds(slot)
	return M.actions[slot] and M.actions[slot].spell or nil
end

local function Header()
	return ns.Bindings.header
end

test("a first profile: one page, the Main bar's face buttons have jobs, the triggers reach the LT and RT bars", function()
	Load()
	eq(ns.profile.name, "Main", "named Main")
	eq(#ns.setup.order, 1, "the only one")
	eq(ns.Layout.GetPageCount(), 1, "one page")
	eq(Slots(0), "181 182 183 184 - - - -", "Main bar: the D-pad holds slots, the face buttons have jobs")
	eq(Slots(1), "189 190 191 192 193 194 195 196", "LT bar")
	eq(Slots(3), "205 206 207 208 209 210 211 212", "RT + LT bar")
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "LT is the left modifier")
	eq(Binding("PADRTRIGGER"), "click:GamepadUnlockedTrigger2", "RT the right one")
	eq(Binding("PADLSHOULDER"), nil, "LB is left to the game")
end)

test("a page is added as a copy, takes the next thirty-two slots, and a button turns to it in a fight", function()
	Spell(11, "Frostbolt")
	Put(189, 11)
	Load()
	local page = ns.Profiles:AddPage(1)
	eq(page, 2, "page 2")
	eq(Holds(221), 11, "its LT bar is a copy of page 1's")
	eq(Holds(189), 11, "and page 1 keeps its own")
	ns.Layout.SetExtraRole("PADRSHOULDER", "cmd:GAMEPADUNLOCKED_NEXTPAGE")
	ns.Refresh()
	M.EnterCombat()
	M.Tap("PADRSHOULDER")
	eq(Slots(1), "221 222 223 224 225 226 227 228", "turned in the fight")
	eq(KeySlots(1), "221 222 223 224 225 226 227 228", "and its keys cast what it shows")
	eq(ns.profile.page, 2, "remembered")
	M.LeaveCombat()
end)

test("a page cannot be added in a fight, nor past what the slots hold", function()
	Load()
	M.EnterCombat()
	local page, why = ns.Profiles:AddPage()
	eq(page, nil, "not in a fight")
	truthy(why:find("outside a fight"), "and says why")
	M.LeaveCombat()
	for _ = 2, 5 do truthy(ns.Profiles:AddPage(), "pages 2 to 5 fit") end
	page, why = ns.Profiles:AddPage()
	eq(page, nil, "a sixth does not: 22 blocks of eight, four to a page")
	truthy(why:find("no room"), "said")
end)

test("removing a page moves the pages after it down, slots and jobs", function()
	Spell(31, "Smite")
	Load()
	ns.Profiles:AddPage()
	ns.Profiles:AddPage()
	M.pickupRemoves = true
	Put(253, 31) -- page 3, LT bar, D-pad Left
	ns.Layout.SetRole(2, 3, "cmd:JUMP", 3)
	ns.Profiles:RemovePage(2)
	eq(ns.profile.pageCount, 2, "two pages left")
	eq(Holds(221), 31, "page 3's spell is on page 2 now")
	eq(Holds(253), nil, "and gone from where page 3 was")
	eq(ns.Layout.GetRole(2, 3, 2), "cmd:JUMP", "its jobs came along")
end)

test("a bar turned off is hidden and its buttons do nothing; the others are untouched", function()
	Load()
	ns.Profiles:SetBarOn(1, 1, false)
	ns.Refresh()
	eq(M.frames.GamepadUnlockedSet1:IsShown(), false, "the LT bar is hidden")
	M.Tap("PADLTRIGGER") -- toggles the LT bar
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedNoAction", "its D-pad does nothing")
	eq(Binding("PAD1"), "click:GamepadUnlockedNoAction", "nor its A")
	M.Tap("PADLTRIGGER")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedKey0_1", "the Main bar is as it was")
end)

test("a Rogue's LT bar gets a version of its own for Stealth, shown in Stealth, in a fight too", function()
	Spell(1784, "Stealth")
	Spell(41, "Sinister Strike")
	Spell(42, "Cheap Shot")
	Put(189, 41)
	Load()
	local ok = ns.Profiles:AddVersion(1, 1, 1784)
	truthy(ok, "added")
	eq(Holds(349), nil, "empty to start with, in the last block of the controller's slots")
	eq(Holds(189), 41, "the bar keeps its own")
	Put(349, 42)
	M.EnterCombat()
	M.ShapeshiftTo("Stealth")
	eq(Slots(1), "349 350 351 352 353 354 355 356", "in Stealth the LT bar shows its version")
	eq(KeySlots(1), "349 350 351 352 353 354 355 356", "and casts it")
	eq(Slots(2), "197 198 199 200 201 202 203 204", "the RT bar has none: it stays")
	M.ShapeshiftTo(nil)
	eq(Slots(1), "189 190 191 192 193 194 195 196", "out of Stealth, the bar itself")
	M.LeaveCombat()
end)

test("a version's buttons have jobs of their own", function()
	Spell(1784, "Stealth")
	Load()
	ns.Profiles:AddVersion(1, 0, 1784)
	ns.Layout.SetRole(0, 1, "cmd:JUMP", 1, 1784)
	ns.Refresh()
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedKey0_1", "outside Stealth: an action slot")
	M.ShapeshiftTo("Stealth")
	eq(Binding("PADDLEFT"), "cmd:JUMP", "in Stealth: its version's job")
end)

test("a removed version leaves no gap: the last one made moves into its slots", function()
	M.class = "DRUID"
	Spell(41, "Claw")
	Spell(42, "Rake")
	Load()
	ns.Profiles:AddVersion(1, 1, 768) -- LT bar in Cat: block 1, slots 349-356
	ns.Profiles:AddVersion(1, 2, 768) -- RT bar in Cat: block 2, slots 341-348
	M.pickupRemoves = true
	Put(341, 42)
	ns.Profiles:RemoveVersion(1, 1, 768)
	eq(ns.Layout.GetVersion(1, 2, 768).block, 1, "the RT bar's version is block 1 now")
	eq(Holds(349), 42, "with what it held")
	eq(Holds(341), nil, "and its old block is empty")
	eq(ns.Layout.CountVersions(), 1, "one version left")
end)

test("pages and versions share the slots: with five pages there is room for two versions", function()
	M.class = "WARRIOR"
	Load()
	for _ = 2, 5 do ns.Profiles:AddPage() end
	truthy(ns.Profiles:AddVersion(1, 0, 2457), "one")
	truthy(ns.Profiles:AddVersion(1, 1, 2457), "two")
	local ok, why = ns.Profiles:AddVersion(1, 2, 2457)
	eq(ok, false, "not a third")
	truthy(why:find("no room"), "said")
	eq(ns.Layout.CanAddPage(), false, "nor another page")
end)

-- A Warlock who can summon an Imp and a Voidwalker
local function Warlock()
	M.class = "WARLOCK"
	M.Learn(688, "Summon Imp")
	M.Learn(697, "Summon Voidwalker")
end

test("a Warlock's bar has buttons of its own for each demon, shown while it is out, in a fight too", function()
	Warlock()
	Load()
	eq(#ns.Layout.GetForms(), 2, "the demons it can summon, no others")
	truthy(ns.Profiles:SetBarFollowsForms(1, 1, true), "the LT bar follows them")
	ns.Refresh()
	eq(Slots(1), "189 190 191 192 193 194 195 196", "no demon out: the bar itself")
	M.EnterCombat()
	M.Summon("Imp", 23)
	eq(Slots(1), "349 350 351 352 353 354 355 356", "the Imp's buttons")
	eq(KeySlots(1), "349 350 351 352 353 354 355 356", "and the keys cast them")
	eq(Slots(2), "197 198 199 200 201 202 203 204", "the RT bar has none: it stays")
	M.Summon("Voidwalker", 16)
	eq(Slots(1), "341 342 343 344 345 346 347 348", "the Voidwalker's")
	M.Summon("Doomguard", 19)
	eq(Slots(1), "189 190 191 192 193 194 195 196", "a demon that is not one of them: the bar itself")
	M.Summon("Imp", 23)
	M.Summon(nil)
	eq(Slots(1), "189 190 191 192 193 194 195 196", "the demon is gone: the bar itself")
	M.LeaveCombat()
end)

test("a demon learned later is followed without a reload, and its button jobs too", function()
	Warlock()
	Load()
	M.Learn(691, "Summon Felhunter")
	eq(#ns.Layout.GetForms(), 3, "three now")
	ns.Layout.SetExtraScope("PADLSHOULDER", false, true)
	ns.Layout.SetExtraRole("PADLSHOULDER", "cmd:JUMP", nil, 0)
	ns.Layout.SetExtraRole("PADLSHOULDER", "cmd:INTERACTTARGET", nil, 691)
	ns.Refresh()
	M.EnterCombat()
	M.Summon("Felhunter", 15)
	eq(Binding("PADLSHOULDER"), "cmd:INTERACTTARGET", "with the Felhunter, in a fight")
	M.Summon("Imp", 23)
	eq(Binding("PADLSHOULDER"), "cmd:JUMP", "with another demon: the normal one")
	M.LeaveCombat()
end)

test("a spell book that comes after login still gives a Warlock its demons' bars", function()
	Warlock()
	local book = M.book
	M.book = {}
	Load()
	eq(#ns.Layout.GetForms(), 0, "nothing known yet")
	ns.Layout.SetExtraScope("PADLSHOULDER", false, true)
	ns.Layout.SetExtraRole("PADLSHOULDER", "cmd:JUMP", nil, 0)
	ns.Layout.SetExtraRole("PADLSHOULDER", "cmd:INTERACTTARGET", nil, 688)
	ns.Refresh()
	M.book = book
	M.Fire("SPELLS_CHANGED")
	M.EnterCombat()
	M.Summon("Imp", 23)
	eq(Binding("PADLSHOULDER"), "cmd:INTERACTTARGET", "the Imp's job")
	M.LeaveCombat()
end)

test("in another language a demon is followed once it has been out, whatever its family is called", function()
	Warlock()
	Load()
	ns.Profiles:SetBarFollowsForms(1, 1, true)
	ns.Refresh()
	M.Summon("Marcheur du Vide", 16)
	eq(Slots(1), "341 342 343 344 345 346 347 348", "its buttons, from the first time")
	eq(GamepadUnlockedAccountDB.demons[16], "Marcheur du Vide", "and its name is saved")
end)

test("a demon's saved name is used from login, so its first summoning in a fight works", function()
	Warlock()
	Load(nil, nil, nil, { demons = { [16] = "Marcheur du Vide", [23] = 5 } })
	eq(GamepadUnlockedAccountDB.demons[23], nil, "a broken name is dropped")
	ns.Profiles:SetBarFollowsForms(1, 1, true)
	ns.Refresh()
	M.EnterCombat()
	M.Summon("Marcheur du Vide", 16)
	eq(Slots(1), "341 342 343 344 345 346 347 348", "the Voidwalker's buttons")
	M.LeaveCombat()
end)

test("a class without stances spends nothing on them", function()
	M.class = "MAGE"
	Load()
	eq(ns.Layout.HasStances(), false, "no stances")
	eq(#ns.Layout.GetForms(), 0, "no forms to have versions for")
end)

test("a button outside the bars can have its own job on each page, which follows the page in a fight", function()
	Load()
	ns.Profiles:AddPage()
	ns.Layout.SetExtraScope("PADLSHOULDER", true, false)
	ns.Layout.SetExtraRole("PADLSHOULDER", "cmd:JUMP", 1)
	ns.Layout.SetExtraRole("PADLSHOULDER", "cmd:INTERACTTARGET", 2)
	ns.Layout.SetExtraRole("PADRSHOULDER", "cmd:GAMEPADUNLOCKED_NEXTPAGE")
	ns.Refresh()
	eq(Binding("PADLSHOULDER"), "cmd:JUMP", "page 1")
	M.EnterCombat()
	M.Tap("PADRSHOULDER")
	eq(Binding("PADLSHOULDER"), "cmd:INTERACTTARGET", "page 2, in the fight")
	M.LeaveCombat()
end)

test("a button outside the bars can have its own job in each stance, and the normal one elsewhere", function()
	Spell(1784, "Stealth")
	Load()
	ns.Layout.SetExtraScope("PADLSHOULDER", false, true)
	ns.Layout.SetExtraRole("PADLSHOULDER", "cmd:JUMP", nil, 0)
	ns.Layout.SetExtraRole("PADLSHOULDER", "cmd:INTERACTTARGET", nil, 1784)
	ns.Refresh()
	eq(Binding("PADLSHOULDER"), "cmd:JUMP", "outside Stealth")
	M.EnterCombat()
	M.ShapeshiftTo("Stealth")
	eq(Binding("PADLSHOULDER"), "cmd:INTERACTTARGET", "in Stealth, in a fight")
	M.ShapeshiftTo(nil)
	eq(Binding("PADLSHOULDER"), "cmd:JUMP", "and back")
	M.LeaveCombat()
end)

test("changing a button's scope keeps what it does where the player is looking", function()
	Load()
	ns.Layout.SetExtraRole("PADLSHOULDER", "cmd:JUMP")
	ns.Layout.SetExtraScope("PADLSHOULDER", true, false)
	eq(ns.Layout.GetExtraRole("PADLSHOULDER", 1), "cmd:JUMP", "page 1 keeps it")
end)

test("any button can be a bar modifier: LB made the left one, LT left to the game", function()
	Load()
	ns.Layout.SetExtraRole("PADLTRIGGER", nil)
	ns.Layout.SetExtraRole("PADLSHOULDER", "cmd:GAMEPADUNLOCKED_MODIFIER1")
	ns.Refresh()
	eq(Binding("PADLSHOULDER"), "click:GamepadUnlockedTrigger1", "LB reaches the LT bar")
	eq(Binding("PADLTRIGGER"), nil, "LT is the game's")
	M.Tap("PADLSHOULDER")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedKey1_1", "the D-pad is the LT bar's")
end)

test("a button not on the player's controller is not bound", function()
	Load()
	ns.Layout.SetExtraRole("PADPADDLE1", "cmd:JUMP")
	ns.Refresh()
	eq(Binding("PADPADDLE1"), nil, "paddles are hidden out of the box")
	ns.account.shown.PADPADDLE1 = true
	ns.Refresh()
	eq(Binding("PADPADDLE1"), "cmd:JUMP", "shown, it is bound")
end)

test("the Toggle bars job switches hold and toggle in a fight, and the setting follows", function()
	Load()
	ns.Layout.SetExtraRole("PADRSHOULDER", "cmd:" .. ns.Layout.GetSettingCommand("toggleLayers"))
	ns.Refresh()
	eq(ns.db.toggleLayers, true, "toggle to begin with")
	M.EnterCombat()
	M.Tap("PADRSHOULDER")
	eq(Header():GetAttribute("fc-toggle-layers"), nil, "hold, at once")
	M.KeyDown("PADLTRIGGER")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedKey1_1", "held: the LT bar")
	M.KeyUp("PADLTRIGGER")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedKey0_1", "let go: the Main bar")
	M.LeaveCombat()
	eq(ns.db.toggleLayers, false, "and the setting says so")
end)

test("a setting job out of a fight goes to the setting's next value", function()
	Load()
	ns.Layout.SetExtraRole("PADRSHOULDER", "cmd:" .. ns.Layout.GetSettingCommand("cooldownNumbers"))
	ns.Refresh()
	M.Tap("PADRSHOULDER")
	eq(ns.db.cooldownNumbers, false, "switched off")
end)

test("a new empty profile empties the slots, and loading the first one back fills them again", function()
	Spell(51, "Fireball")
	Put(181, 51)
	Load()
	M.pickupRemoves = true
	local id = ns.Profiles:Create("Tank")
	ns.Profiles:Load(id)
	eq(ns.profile.name, "Tank", "loaded")
	eq(Holds(181), nil, "its slots are empty")
	truthy(Printed("Profile Tank is loaded"), "said")
	ns.Profiles:Load(1)
	eq(Holds(181), 51, "Main's spell is back")
end)

-- A mount of the journal, with the spell that summons it.
local function Mount(mount, spell, name)
	M.mounts[mount] = { name = name, spell = spell }
	M.mountList[#M.mountList + 1] = mount
	M.spellNames[spell] = name
end

test("a mount on a slot is there again after another profile was loaded in between", function()
	Mount(6, 458, "Brown Horse")
	M.spellNames[150544] = "Summon Random Favorite Mount"
	M.actions[181] = { texture = "mount 6", mount = 6 }
	M.actions[182] = { texture = "mount random", mount = 268435455 }
	Load()
	M.pickupRemoves = true
	ns.Profiles:Load(ns.Profiles:Create("Tank"))
	eq(M.actions[181], nil, "the other profile's slot is empty")
	ns.Profiles:Load(1)
	eq(M.actions[181] and M.actions[181].mount, 6, "the horse is back")
	eq(M.actions[182] and M.actions[182].mount, 268435455, "and the random favorite")
	eq(ns.profile.unfilled, nil, "nothing was left unfilled")
end)

test("a mount the journal's filter hides is put back by its spell", function()
	Mount(6, 458, "Brown Horse")
	M.actions[181] = { texture = "mount 6", mount = 6 }
	Load()
	M.pickupRemoves = true
	M.mountList = {}
	ns.Profiles:Load(ns.Profiles:Create("Tank"))
	ns.Profiles:Load(1)
	eq(Holds(181), 458, "summoned by its spell")
end)

test("a mount keeps its slot through a talent switch, and goes along when its page is copied", function()
	Mount(6, 458, "Brown Horse")
	M.actions[189] = { texture = "mount 6", mount = 6 }
	M.slotsPerGroup = true
	Load()
	M.Advance(1)
	M.pickupRemoves = true
	ns.Profiles:AddPage(1)
	eq(M.actions[221] and M.actions[221].mount, 6, "page 2's copy has it")
	M.SwitchTalentGroup(2)
	M.Advance(1)
	eq(M.actions[189] and M.actions[189].mount, 6, "the same profile on the other talents: still there")
end)

test("a mount dropped on a wheel's slot is summoned by name, and dragged off is a mount again", function()
	Mount(6, 458, "Brown Horse")
	Load()
	ns.Wheel:Apply()
	SlashCmdList.GAMEPADUNLOCKED("wheel 1")
	local slot = ns.Wheel.ring.slots[2]
	C_MountJournal.Pickup(1)
	slot:GetScript("OnReceiveDrag")(slot)
	eq(ns.Wheel:GetRole(1, 2), "spell:458", "kept as its spell")
	eq(_G.GamepadUnlockedWheel1:GetAttribute("fc-value-2"), "/cast Brown Horse", "cast by name")
	slot:GetScript("OnDragStart")(slot)
	eq((GetCursorInfo()), "mount", "on the cursor as the journal has it")
	ClearCursor()
	M.SetCursor({ kind = "mount", mount = 999 })
	slot:GetScript("OnReceiveDrag")(slot)
	eq(ns.Wheel:GetRole(1, 2), "none", "one the game does not know is refused")
	ClearCursor()
end)

-- Three pages, page 1 shown, LB holding page 2 up and RB page 3.
local function PageHolds()
	Load()
	ns.Profiles:AddPage()
	ns.Profiles:AddPage()
	ns.Layout.SetExtraRole("PADLSHOULDER", "cmd:GAMEPADUNLOCKED_HOLDPAGE2")
	ns.Layout.SetExtraRole("PADRSHOULDER", "cmd:GAMEPADUNLOCKED_HOLDPAGE3")
	ns.Refresh()
end
local PAGE1, PAGE2, PAGE3 = "189 190 191 192 193 194 195 196", "221 222 223 224 225 226 227 228", "253 254 255 256 257 258 259 260"

test("Hold for page 2: up while the button is down, in a fight; let go is the page before, and it is never saved", function()
	PageHolds()
	M.EnterCombat()
	M.KeyDown("PADLSHOULDER")
	eq(Slots(1), PAGE2, "page 2 at once")
	eq(KeySlots(1), PAGE2, "and its keys cast it")
	eq(ns.Layout.GetPage(), 2, "the page shown")
	eq(ns.profile.page, 1, "not the profile's")
	M.Tap("PADLTRIGGER")
	M.KeyDown("PADRSHOULDER")
	eq(Slots(1), PAGE3, "the last press wins")
	M.KeyUp("PADRSHOULDER")
	eq(Slots(1), PAGE2, "the other is still held")
	M.KeyUp("PADLSHOULDER")
	eq(Slots(1), PAGE1, "both let go")
	eq(ns.Layout.GetPage(), 1, "page 1")
	M.LeaveCombat()
end)

test("Hold for page 2 from another page returns to that page; the page arrows wait while one is held", function()
	PageHolds()
	SlashCmdList.GAMEPADUNLOCKED("page 3")
	eq(ns.profile.page, 3, "turned to page 3")
	M.KeyDown("PADLSHOULDER")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Slots(1), PAGE2, "an arrow does nothing meanwhile")
	eq(ns.profile.page, 3, "a reload with the button down comes back to page 3")
	M.KeyUp("PADLSHOULDER")
	eq(Slots(1), PAGE3, "page 3 again")
	eq(KeySlots(1), PAGE3, "its keys too")
	eq(ns.profile.page, 3, "and still the one remembered")
end)

test("both holds from page 2 or 3 come back there, in a fight, and a page turned to since is the one to come back to", function()
	PageHolds()
	SlashCmdList.GAMEPADUNLOCKED("page 2")
	M.EnterCombat()
	M.KeyDown("PADRSHOULDER")
	eq(Slots(1), PAGE3, "page 3 held")
	M.KeyDown("PADLSHOULDER")
	eq(Slots(1), PAGE2, "the last press wins")
	M.KeyUp("PADRSHOULDER")
	M.KeyUp("PADLSHOULDER")
	eq(Slots(1), PAGE2, "both let go: page 2")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(ns.profile.page, 3, "turned to page 3 to stay")
	for _ = 1, 3 do
		M.KeyDown("PADLSHOULDER")
		eq(Slots(1), PAGE2, "page 2 held")
		M.KeyUp("PADLSHOULDER")
		eq(Slots(1), PAGE3, "back on page 3, each time")
	end
	M.LeaveCombat()
end)

test("a page hold does nothing without that page, and a button whose job changes page by page lets go too", function()
	Load()
	ns.Profiles:AddPage()
	ns.Layout.SetExtraRole("PADRSHOULDER", "cmd:GAMEPADUNLOCKED_HOLDPAGE3")
	ns.Layout.SetExtraScope("PADLSHOULDER", true, false)
	ns.Layout.SetExtraRole("PADLSHOULDER", "cmd:GAMEPADUNLOCKED_HOLDPAGE2", 1)
	ns.Layout.SetExtraRole("PADLSHOULDER", "cmd:JUMP", 2)
	ns.Refresh()
	M.Tap("PADRSHOULDER")
	eq(Slots(1), PAGE1, "there is no page 3")
	M.KeyDown("PADLSHOULDER")
	eq(Slots(1), PAGE2, "held")
	M.KeyUp("PADLSHOULDER")
	eq(Slots(1), PAGE1, "let go")
end)

test("a page held up as a window takes the controller, or as a setting changes, goes back to the page before", function()
	PageHolds()
	SlashCmdList.GAMEPADUNLOCKED("page 3")
	M.KeyDown("PADLSHOULDER")
	ns.Bindings:Suspend()
	eq(Slots(1), PAGE3, "back when the bar lets go of its buttons")
	M.KeyUp("PADLSHOULDER")
	ns.Bindings:Resume()
	eq(Slots(1), PAGE3, "and the late release changes nothing")
	M.KeyDown("PADLSHOULDER")
	ns.Refresh()
	eq(Slots(1), PAGE3, "a refresh")
	eq(ns.profile.page, 3, "nothing of a held page was saved")
	M.KeyUp("PADLSHOULDER")
	M.KeyDown("PADLSHOULDER")
	eq(Slots(1), PAGE2, "and it works the next time")
	M.KeyUp("PADLSHOULDER")
	eq(ns.Wheel:CanHold("GAMEPADUNLOCKED_HOLDPAGE2"), false, "a wheel's slot cannot hold one")
end)

test("a copied profile starts with the same buttons and is independent after", function()
	Spell(51, "Fireball")
	Put(189, 51)
	Load()
	local id = ns.Profiles:Create("Copy", 1)
	ns.Profiles:Load(id)
	eq(Holds(189), 51, "same spell")
	eq(ns.Layout.GetRole(0, 5), "cmd:INTERACTTARGET", "same jobs")
	ns.Layout.SetRole(0, 5, "cmd:JUMP")
	eq(ns.setup.profiles[1].pages[1].jobs[0][5], "cmd:INTERACTTARGET", "the first is unchanged")
end)

test("a profile does not load in a fight: it loads when the fight ends", function()
	Load()
	local id = ns.Profiles:Create("Tank")
	M.EnterCombat()
	eq(ns.Profiles:Load(id), false, "not now")
	truthy(Printed("loads when the fight ends"), "said")
	eq(ns.profile.name, "Main", "still Main")
	M.LeaveCombat()
	eq(ns.profile.name, "Tank", "loaded afterwards")
end)

test("a profile tied to a talent group loads with it", function()
	Load()
	local id = ns.Profiles:Create("Healer")
	ns.Profiles:AddToList(2, id)
	M.SwitchTalentGroup(2)
	M.Advance(1)
	eq(ns.profile.name, "Healer", "group 2's profile")
	M.SwitchTalentGroup(1)
	M.Advance(1)
	eq(ns.profile.name, "Main", "group 1 was given the profile in use at login: it comes back")
end)

test("switching talents and back keeps each profile's buttons, though the game swaps the slots itself", function()
	M.slotsPerGroup = true
	Spell(51, "Fireball")
	Spell(52, "Healing Touch")
	Put(181, 51)
	Load()
	M.Advance(2)
	local id = ns.Profiles:Create("Healer")
	ns.Profiles:AddToList(2, id)
	M.SwitchTalentGroup(2)
	M.Advance(2)
	eq(ns.profile.name, "Healer", "group 2's profile")
	eq(Holds(181), nil, "Healer's slots are empty")
	Put(181, 52)
	M.Advance(2)
	M.SwitchTalentGroup(1)
	M.Advance(2)
	eq(ns.profile.name, "Main", "back to Main")
	eq(Holds(181), 51, "Main's spell is still there")
	M.SwitchTalentGroup(2)
	M.Advance(2)
	eq(Holds(181), 52, "Healer's spell is still there")
	eq(ns.setup.profiles[1].slots[181][2], 51, "Main's record kept")
	eq(ns.setup.profiles[id].slots[181][2], 52, "Healer's record kept")
end)

test("one profile on both talents keeps its buttons, though the game swaps the slots itself", function()
	M.slotsPerGroup = true
	Spell(51, "Fireball")
	Put(181, 51)
	Load()
	M.Advance(2)
	M.SwitchTalentGroup(2)
	M.Advance(2)
	eq(Holds(181), 51, "put back over the other talents' slots")
	M.SwitchTalentGroup(1)
	M.Advance(2)
	eq(Holds(181), 51, "and still there after switching back")
	eq(ns.profile.slots[181][2], 51, "the record kept")
end)

test("after a switch, the profile waits while the spell book is still taking in the new talents' spells", function()
	M.slotsPerGroup = true
	Spell(51, "Fireball")
	Spell(52, "Healing Touch")
	Put(181, 51)
	Put(182, 52)
	Load()
	M.Advance(2)
	M.unknownSpells = { [52] = true } -- the spell book does not have it yet
	M.SwitchTalentGroup(2)
	M.Advance(0.3)
	M.unknownSpells = nil
	M.Fire("SPELLS_CHANGED")
	M.Advance(2)
	eq(Holds(181), 51, "put back")
	eq(Holds(182), 52, "the spell that came late is put back too")
	eq(Printed("could not be filled"), false, "nothing to say")
end)

test("a button that could not be filled after a switch is filled once its spell is in the spell book", function()
	M.slotsPerGroup = true
	Spell(51, "Fireball")
	Spell(52, "Healing Touch")
	Put(181, 51)
	Put(182, 52)
	Put(183, 52)
	Load()
	M.Advance(2)
	M.unknownSpells = { [52] = true }
	M.SwitchTalentGroup(2)
	M.Advance(5)
	eq(Holds(181), 51, "put back")
	eq(Holds(182), nil, "not yet")
	truthy(Printed("filled when they can be"), "said")
	Put(183, 51) -- the player puts something else in one of them meanwhile
	M.Advance(2)
	M.unknownSpells = nil
	M.Fire("SPELLS_CHANGED")
	M.Advance(1)
	eq(Holds(182), 52, "filled now")
	eq(Holds(183), 51, "what the player put there is kept")
	eq(ns.profile.unfilled, nil, "nothing is waiting any more")
	eq(ns.profile.slots[182][2], 52, "the record kept")
end)

local function Clear(slot)
	M.actions[slot] = nil
	M.Fire("ACTIONBAR_SLOT_CHANGED", slot)
end

test("a write that would empty most of a profile's buttons at once is refused, kept in the log, and said", function()
	for spell = 51, 58 do Spell(spell) end
	for i = 0, 7 do Put(181 + i, 51 + i) end
	Load()
	M.Advance(2)
	eq(ns.profile.slots[181][2], 51, "written down")
	for i = 0, 6 do M.actions[181 + i] = nil end -- the bars go empty all at once
	M.Fire("ACTIONBAR_SLOT_CHANGED", 181)
	M.Advance(2)
	eq(ns.profile.slots[181][2], 51, "the record is kept")
	eq(ns.profile.slots[187][2], 57, "all of it")
	truthy(Printed("buttons are kept"), "said")
	eq(#ns.setup.wipeLog, 1, "kept in the log")
	eq(ns.setup.wipeLog[1].reason, "a button changed", "with what asked for it")
	eq(ns.setup.wipeLog[1].before, 8, "how many it held")
	eq(ns.setup.wipeLog[1].after, 1, "and how many would have been left")
	M.Fire("PLAYER_LOGOUT")
	eq(ns.profile.slots[181][2], 51, "logging out does not empty it either")
	eq(ns.setup.wipeLog[2].reason, "logout or reload", "that is in the log too")
end)

test("buttons taken off one by one are written down as usual", function()
	for spell = 51, 58 do Spell(spell) end
	for i = 0, 7 do Put(181 + i, 51 + i) end
	Load()
	M.Advance(2)
	for i = 0, 7 do
		Clear(181 + i)
		M.Advance(2)
	end
	eq(ns.profile.slots[181], false, "emptied")
	eq(ns.profile.slots[188], false, "all of them")
	eq(ns.setup.wipeLog, nil, "nothing refused")
end)

test("/gpu slots restore puts the kept buttons back; /gpu slots save writes the empty bars down", function()
	for spell = 51, 58 do Spell(spell) end
	for i = 0, 7 do Put(181 + i, 51 + i) end
	Load()
	M.Advance(2)
	for i = 0, 7 do M.actions[181 + i] = nil end
	M.Fire("ACTIONBAR_SLOT_CHANGED", 181)
	M.Advance(2)
	SlashCmdList.GAMEPADUNLOCKED("slots restore")
	eq(Holds(181), 51, "put back")
	eq(Holds(188), 58, "all of them")
	for i = 0, 7 do M.actions[181 + i] = nil end
	M.Fire("ACTIONBAR_SLOT_CHANGED", 181)
	M.Advance(2)
	eq(ns.profile.slots[181][2], 51, "refused again")
	SlashCmdList.GAMEPADUNLOCKED("slots save")
	eq(ns.profile.slots[181], false, "written down as empty, as asked")
end)

test("removing a page that held most of the buttons is the player's doing: written down", function()
	for spell = 51, 58 do Spell(spell) end
	Load()
	M.pickupRemoves = true
	ns.Profiles:AddPage()
	local first = ns.Layout.GetBarFirst(2, 0)
	for i = 0, 7 do Put(first + i, 51 + i) end
	M.Advance(2)
	eq(ns.profile.slots[first][2], 51, "page 2 written down")
	local ok, why = ns.Profiles:RemovePage(2)
	eq(ok, true, "removed: " .. tostring(why))
	M.Advance(2)
	eq(Holds(first), nil, "the slot is empty")
	eq(ns.profile.slots[first], false, "gone with its page")
	eq(ns.setup.wipeLog, nil, "nothing refused")
end)

test("Switch profile goes to the next profile on the active talents' list, out of a fight; the lists stay as they are", function()
	Load()
	local tank = ns.Profiles:Create("Tank")
	local healer = ns.Profiles:Create("Healer")
	ns.Profiles:Create("Other") -- on no list
	ns.Profiles:AddToList(1, tank)
	ns.Profiles:AddToList(1, healer)
	ns.Layout.SetExtraRole("PADRSHOULDER", "cmd:" .. ns.Layout.SWITCH_PROFILE_COMMAND)
	ns.Refresh()
	M.Tap("PADRSHOULDER")
	eq(ns.profile.name, "Tank", "the next on Primary's list")
	ns.Layout.SetExtraRole("PADRSHOULDER", "cmd:" .. ns.Layout.SWITCH_PROFILE_COMMAND)
	ns.Refresh()
	M.EnterCombat()
	M.Tap("PADRSHOULDER")
	eq(ns.profile.name, "Tank", "not in a fight")
	M.LeaveCombat()
	eq(ns.profile.name, "Healer", "then the next")
	ns.Layout.SetExtraRole("PADRSHOULDER", "cmd:" .. ns.Layout.SWITCH_PROFILE_COMMAND)
	ns.Refresh()
	M.Tap("PADRSHOULDER")
	eq(ns.profile.name, "Main", "and round to the first; Other is on no list")
	eq(ns.Profiles:GetList(1)[1], 1, "the list's order is unchanged")
end)

test("Switch profile with one profile on the list says so and loads nothing", function()
	Load()
	ns.Profiles:Create("Tank")
	ns.Layout.SetExtraRole("PADRSHOULDER", "cmd:" .. ns.Layout.SWITCH_PROFILE_COMMAND)
	ns.Refresh()
	M.Tap("PADRSHOULDER")
	eq(ns.profile.name, "Main", "nothing else on Primary's list")
	truthy(Printed("no other profile on this talents' list"), "said")
end)

test("the look is the same whichever profile is loaded", function()
	Load()
	ns.db.scale = 1.3
	local id = ns.Profiles:Create("Other")
	ns.Profiles:Load(id)
	eq(ns.db.scale, 1.3, "same size")
end)

test("/gpu page and /gpu bar; there is no /gpu profile", function()
	Load()
	ns.Profiles:Create("Tank")
	SlashCmdList.GAMEPADUNLOCKED("profile tank")
	eq(ns.profile.name, "Main", "/gpu profile loads nothing")
	ns.Profiles:AddPage()
	SlashCmdList.GAMEPADUNLOCKED("page 2")
	eq(Slots(1), "221 222 223 224 225 226 227 228", "page 2")
	SlashCmdList.GAMEPADUNLOCKED("bar left off")
	eq(ns.Layout.IsBarOn(1, 2), false, "LT bar off on page 2")
end)

test("a client without controller slots stays idle and says so", function()
	C_GamepadUI = nil
	Load()
	eq(Binding("PADDLEFT"), nil, "nothing bound")
	truthy(Printed("no controller slots"), "said")
end)

test("saved profiles that make no sense are mended", function()
	Load(nil, nil, { profiles = { [3] = { name = 5, pageCount = "x", pages = { [1] = { off = { [9] = true }, jobs = { [0] = { [1] = 7 } } } },
		extra = { lower = {}, PADLSHOULDER = { jobs = { all = 12 } } } } }, active = 9, specLink = { [3] = 3 } })
	eq(ns.profile.name, "Profile", "a name")
	eq(ns.profile.pageCount, 1, "a page")
	eq(ns.profile.pages[1].off[9], nil, "no bar 9")
	eq(ns.Layout.GetRole(0, 1), "action", "a job that is no job is dropped")
	eq(ns.profile.extra.lower, nil, "a key that is no key is dropped")
	eq(ns.profile.extra.PADLSHOULDER.jobs.all, nil, "and a job that is no job")
	eq(ns.setup.specLists[3], nil, "there is no talent group 3")
	eq(ns.setup.specLink, nil, "the one-per-group links became lists")
end)

---------------------------------------------------------------------------
-- The drawn controller
---------------------------------------------------------------------------
-- The tab of a bar, the Main bar's when another tab is open
local function PadPage()
	if Console().tab ~= "mappings" then Console():SetTab("mappings") end
	return Console():Page():Current()
end

local function PointAt(id)
	PadPage().focus = id
	Console():Render()
end

test("settings window: the bars' tabs draw the controller, and the D-pad goes from button to button", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("")
	eq(Console().tab, "profile", "the Profile tab first")
	Console():SetTab("mappings")
	Console():Page():Select(0)
	PointAt("grid2") -- D-pad Up
	M.Tap("PADDDOWN")
	eq(PadPage().focus, "grid4", "down: D-pad Down")
	PointAt("grid3") -- D-pad Right
	M.Tap("PADDRIGHT")
	eq(PadPage().focus, "key-PADBACK", "right: Back, between the D-pad and the face buttons as on the controller")
	M.Tap("PADDRIGHT")
	eq(PadPage().focus, "key-PADFORWARD", "then Start")
	M.Tap("PADDRIGHT")
	eq(PadPage().focus, "grid5", "then the face buttons' X")
	PointAt("grid6") -- Y
	M.Tap("PADDUP")
	M.Tap("PADDUP")
	truthy(PadPage().focus:find("^key%-") or PadPage().focus == "shown" or PadPage().focus == "page" or PadPage().focus == "profile" or PadPage().focus == "stance", "up: the buttons above, then the line at the top")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("settings window: A gives a bar's button a job, X makes it an action slot again", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("")
	PointAt("grid5") -- X: Interact
	M.Tap("PAD3")
	eq(ns.Layout.GetRole(0, 5), "action", "X: an action slot")
	M.Tap("PAD1")
	local picker = PadPage().picker
	truthy(picker:IsOpen(), "A: the jobs")
	M.Tap("PADDDOWN")
	M.Tap("PAD1")
	eq(ns.Layout.GetRole(0, 5), "pass", "the one after Action slot: Game key binding")
	eq(picker:IsOpen(), false, "closed")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("settings window: a button outside the bars gets a job, and X and Y set its scope", function()
	Spell(1784, "Stealth")
	Load()
	SlashCmdList.GAMEPADUNLOCKED("")
	PointAt("key-PADLSHOULDER")
	M.Tap("PAD3")
	local perPage, perStance = ns.Layout.GetExtraScope("PADLSHOULDER")
	eq(perPage, true, "X: per page")
	M.Tap("PAD4")
	perPage, perStance = ns.Layout.GetExtraScope("PADLSHOULDER")
	eq(perStance, true, "Y: per stance, for a Rogue")
	M.Tap("PAD1")
	local picker = PadPage().picker
	local found
	for i, entry in ipairs(picker.entries) do
		if entry.action == "cmd:GAMEPADUNLOCKED_MODIFIER1" then found = i end
	end
	truthy(found, "a modifier is among its jobs")
	picker.index = found
	M.Tap("PAD1")
	eq(ns.Layout.GetExtraRole("PADLSHOULDER"), "cmd:GAMEPADUNLOCKED_MODIFIER1", "given")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("Mappings: the page at the top, Left and Right go through the active pages; A turns a bar off", function()
	Load()
	ns.Profiles:AddPage()
	ns.Profiles:RenamePage(2, "Healing")
	SlashCmdList.GAMEPADUNLOCKED("")
	PointAt("page")
	M.Tap("PADDRIGHT")
	eq(ns.Layout.GetPage(), 2, "right: page 2")
	eq(PadPage():Detail().title, "Healing", "by its name")
	M.Tap("PADDRIGHT")
	eq(ns.Layout.GetPage(), 1, "round to page 1")
	M.Tap("PADDLEFT")
	eq(ns.Layout.GetPage(), 2, "left: page 2")
	M.Tap("PAD1")
	local picker = PadPage().picker
	truthy(picker:IsOpen(), "A: the bars")
	M.Tap("PADDDOWN") -- LT bar
	M.Tap("PAD1")
	eq(ns.Layout.IsBarOn(1, 2), false, "LT bar off on page 2")
	eq(ns.Layout.IsBarOn(1, 1), true, "still on, on page 1")
	M.Tap("PAD2")
	eq(picker:IsOpen(), false, "B closes the list")
	eq(Console():IsOpen(), true, "and only the list")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("Mappings: the forms are sub-tabs under the bars; a form the bar has its own buttons in shows them", function()
	Spell(1784, "Stealth")
	Load()
	ns.Profiles:AddVersion(1, 1, 1784)
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("mappings")
	Console():Page():Select(1)
	PointAt("form1784")
	M.Tap("PAD1")
	eq(PadPage():GridState(1), "action", "the Stealth buttons")
	local _, slot = PadPage():GridState(1)
	eq(slot, 349, "their own slots")
	Console():Page():Select(2)
	PointAt("grid1")
	truthy(PadPage():FocusedSpot().same, "the RT bar has none in Stealth: it is the bar itself, dimmed")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("Profile tab: Primary < profile > goes through the profiles available to it; below, only those, with Add and Remove", function()
	Load()
	ns.Chat.db.settings.modules.keyboard = false
	ns.Profiles:Create("Tank")
	ns.Profiles:Create("Heal")
	SlashCmdList.GAMEPADUNLOCKED("")
	eq(Console().TABS[1].key, "profile", "the first tab")
	GoTo("profile", 1)
	truthy(HasRow("Available for Primary"), "the lists")
	local listed = false
	for _, row in ipairs(Console():Page().rows) do listed = listed or row.id == "on1-2" end
	eq(listed, false, "a profile not available for Primary is not in its list")
	FocusId("add1")
	M.Tap("PAD1")
	truthy(Console():Page().picker:IsOpen(), "A: the profiles not available yet")
	M.Tap("PAD1") -- Tank, the first of them
	eq(table.concat(ns.Profiles:GetList(1), " "), "1 2", "Primary: Main, Tank")
	eq(ns.profile.name, "Main", "nothing is loaded")
	FocusId("first1")
	eq(Focused(), "Primary (active)", "Primary < Main >")
	M.Tap("PADDRIGHT")
	eq(ns.Profiles:GetList(1)[1], 2, "right: Primary < Tank >")
	M.Tap("PADDRIGHT")
	eq(ns.Profiles:GetList(1)[1], 1, "round again: Main; Heal is not available to Primary")
	FocusId("on1-1")
	M.Tap("PAD1")
	eq(table.concat(ns.Profiles:GetList(1), " "), "2", "A on Main: removed")
	SlashCmdList.GAMEPADUNLOCKED("")
	M.SwitchTalentGroup(2)
	M.Advance(1)
	M.SwitchTalentGroup(1)
	M.Advance(1)
	eq(ns.profile.name, "Tank", "switching back to Primary in the game loads the one chosen")
end)

test("settings window: Buttons shown lists adding first, and a list longer than its window says how many more", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("")
	PointAt("shown")
	M.Tap("PAD1")
	local picker = PadPage().picker
	eq(picker.entries[1].action, "add", "Add a button by pressing it... is the first entry")
	eq(picker.index, 1, "and pointed at")
	truthy(picker.moreDown:IsShown(), "the list goes on: the more-below line is shown")
	eq(picker.moreUp:IsShown(), false, "nothing above yet")
	for _ = 1, #picker.entries do M.Tap("PADDDOWN") end
	truthy(picker.moreUp:IsShown(), "at the end: the more-above line is shown")
	eq(picker.moreDown:IsShown(), false, "and nothing below")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("settings window: buttons the controller lacks can be shown, and a key added by pressing it", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("")
	PointAt("shown")
	M.Tap("PAD1")
	local picker = PadPage().picker
	for i, entry in ipairs(picker.entries) do
		if entry.action == "PADPADDLE1" then picker.index = i end
	end
	M.Tap("PAD1")
	eq(ns.Layout.IsKeyShown("PADPADDLE1"), true, "paddle 1 shown")
	local found
	for _, spot in ipairs(PadPage().spots) do found = found or spot.id == "key-PADPADDLE1" end
	truthy(found, "and drawn")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("a click on a bar's button opens the window on that button", function()
	Load()
	ns.Options:OpenRoleMenu(nil, 6, 2)
	eq(Console().tab, "mappings", "the Mappings tab")
	eq(PadPage().set, 2, "on the RT bar")
	eq(PadPage().focus, "grid6", "on Y")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("Profile tab: the one in use cannot be deleted; another can after asking, and leaves the lists", function()
	Load()
	local second = ns.Profiles:Create("Second")
	ns.Profiles:AddToList(2, second)
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("profile", 1)
	eq(FocusId("profile1").onX, nil, "the profile in use has no Delete")
	FocusId("profile" .. second)
	M.Tap("PAD3")
	eq(#ns.setup.order, 2, "asked first")
	M.Tap("PAD3")
	eq(#ns.setup.order, 1, "deleted")
	eq(ns.Profiles:IsOnList(2, second), false, "and gone from Secondary's list")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("Mappings: a form's sub-tab shows the bar's buttons as they are in it, and the help bar says where", function()
	Spell(1784, "Stealth")
	Load()
	ns.Profiles:AddVersion(1, 0, 1784)
	ns.Layout.SetRole(0, 1, "cmd:JUMP", 1, 1784)
	SlashCmdList.GAMEPADUNLOCKED("")
	PointAt("form1784")
	M.Tap("PAD1")
	eq(PadPage():GridState(1), "cmd:JUMP", "the Stealth buttons' job")
	truthy(PadPage():Crumb():find("Stealth"), "and the help bar says where")
	PointAt("form0")
	M.Tap("PAD1")
	eq(PadPage():GridState(1), "action", "Normal: the bar itself")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("settings window: a picture of a controller sits behind the buttons, and the tabs are Main, LT, RT and RT + LT", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("")
	local page = PadPage()
	eq(page.pad:GetTexture(), ns.ART .. "Controller", "the picture")
	eq(ns.Layout.GetSetName(0), "Main bar", "no modifier: Main")
	eq(ns.Layout.GetSetName(1), "LT bar", "LT")
	eq(ns.Layout.GetSetName(2), "RT bar", "RT")
	eq(ns.Layout.GetSetName(3), "RT + LT bar", "both")
	SlashCmdList.GAMEPADUNLOCKED("bar both off")
	eq(ns.Layout.IsBarOn(3), false, "/gpu bar both off")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("settings window: the panel's title is what the selected button does, with the button's name above it", function()
	Spell(133, "Fireball")
	Load()
	Put(181, 133) -- Main bar, D-pad Left
	SlashCmdList.GAMEPADUNLOCKED("")
	PointAt("grid1")
	local detail = PadPage():Detail()
	eq(detail.title, "Fireball", "the spell in its slot")
	truthy(detail.kicker:find("Main bar"), "the button above it")
	PointAt("grid8") -- A: Jump
	eq(PadPage():Detail().title, ns.Layout.DescribeRole("cmd:JUMP"), "a job")
	truthy(PadPage():Detail().icon, "with its icon")
	PointAt("key-PADLTRIGGER")
	eq(PadPage():Detail().title, ns.Layout.DescribeRole(ns.Layout.GetExtraRole("PADLTRIGGER", nil, 0)), "LT: its job")
	eq(PadPage():Detail().kicker, ns.Layout.GetKeyName("PADLTRIGGER"), "under LT's name")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("the settings window speaks of demons to a Warlock", function()
	Warlock()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("profile", 2)
	FocusId("forms1-0")
	eq(Focused(), "Main bar changes with demons", "the tick")
	M.Tap("PAD1")
	eq(ns.Layout.CountVersions(), 2, "one for each demon")
	GoTo("mappings")
	PointAt("form688")
	eq(PadPage():Detail().title, "Imp", "its sub-tab")
	truthy(PadPage():Detail().body:find("with your Imp", 1, true), "in a Warlock's words")
	SlashCmdList.GAMEPADUNLOCKED("")
	SlashCmdList.GAMEPADUNLOCKED("status")
end)

test("Mappings: a Druid's form buttons start as empty action slots, X in Dire Bear Form included", function()
	M.class = "DRUID"
	Spell(5176, "Wrath")
	Load()
	Put(181, 5176) -- Main bar, D-pad Left
	eq(ns.Layout.GetRole(0, 5), "cmd:INTERACTTARGET", "X on the Main bar has a job")
	ns.Profiles:SetBarFollowsForms(1, 0, true)
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("mappings")
	local bear
	for _, form in ipairs(ns.Layout.GetForms()) do
		if form.name:find("Bear") then bear = form.spell end
	end
	truthy(bear, "a bear form")
	PointAt("form" .. bear)
	M.Tap("PAD1")
	eq(PadPage():GridState(5), "action", "X in bear form: an action slot, for a spell")
	SlashCmdList.GAMEPADUNLOCKED("")
	M.EnterCombat()
	M.ShapeshiftTo("Cat Form")
	local slot = ns.Buttons:GetSlot(0, 1)
	truthy(slot ~= 181, "in Cat Form the Main bar shows other slots")
	eq(Holds(slot), nil, "empty ones")
	M.ShapeshiftTo(nil)
	eq(ns.Buttons:GetSlot(0, 1), 181, "back in caster form: Wrath")
	M.LeaveCombat()
end)

test("Profile tab: Primary and Secondary by the talent window's names, each with its profile, and the tab follows a switch at once", function()
	Load()
	ns.Profiles:AddToList(2, ns.Profiles:Create("Healer"))
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("profile", 1)
	truthy(HasRow("Primary (active)"), "Primary, active")
	truthy(HasRow("Secondary"), "Secondary")
	M.SwitchTalentGroup(2)
	truthy(HasRow("Secondary (active)"), "the switch shows at once")
	M.Advance(1)
	eq(ns.profile.name, "Healer", "and its profile loads")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("talents not known at login: entering the world loads the profile linked to them", function()
	M.talentGroup = nil -- the game says nothing yet
	Load()
	local healer = ns.Profiles:Create("Healer")
	ns.Profiles:AddToList(2, healer)
	eq(ns.profile.name, "Main", "nothing loaded while the talents are unknown")
	M.talentGroup = 2
	M.Fire("PLAYER_ENTERING_WORLD")
	M.Advance(1)
	eq(ns.profile.name, "Healer", "Secondary's profile, once the game says Secondary is active")
	M.SwitchTalentGroup(1)
	M.Advance(1)
	eq(ns.profile.name, "Healer", "Primary had no profile linked: it keeps the one in use")
	eq(ns.Profiles:GetList(1)[1], healer, "and it is put on Primary's empty list")
end)

test("Mappings tab: one tab for the four bars, each a sub-tab the D-pad reaches and A shows", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("")
	local keys = {}
	for _, def in ipairs(Console().TABS) do keys[#keys + 1] = def.key end
	eq(table.concat(keys, " "):find("bar%d") , nil, "no tab per bar any more")
	truthy(table.concat(keys, " "):find("mappings"), "a Mappings tab")
	eq(PadPage().set, 0, "the Main bar first")
	PointAt("grid1") -- D-pad Left
	M.Tap("PADDLEFT")
	eq(PadPage().focus:match("^sub"), "sub", "left of the controller: the sub-tabs")
	PointAt("sub2")
	M.Tap("PAD1")
	eq(PadPage().set, 2, "A: the RT bar")
	eq(PadPage().focus, "sub2", "the focus stays on its sub-tab")
	M.Tap("PADDDOWN")
	eq(PadPage().focus, "sub3", "down: the next sub-tab")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

-- On the Pages section, Page < name >: Right `n` times
local function NextPage(n)
	FocusId("page")
	for _ = 1, n do M.Tap("PADDRIGHT") end
end

test("Profile tab, Pages: a Druid ticks a bar to change with forms, a Warrior with stances, a Mage sees only pages", function()
	M.class = "DRUID"
	Load()
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("profile", 2)
	FocusId("page")
	eq(Focused(), "Page", "Page < Page 1 >")
	FocusId("forms1-1")
	eq(Focused(), "LT bar changes with forms", "a Druid's word")
	M.Tap("PAD1")
	eq(ns.Layout.CountVersions(), #ns.Layout.GetForms(), "its own buttons in every form")
	M.Tap("PAD1")
	eq(ns.Layout.CountVersions(), #ns.Layout.GetForms(), "unticking asks first")
	M.Tap("PAD1")
	eq(ns.Layout.CountVersions(), 0, "then empties them")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("Profile tab, Pages: a Warrior's bars change with stances", function()
	M.class = "WARRIOR"
	Load()
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("profile", 2)
	FocusId("forms1-0")
	eq(Focused(), "Main bar changes with stances", "a Warrior's word")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("Profile tab, Pages: a Mage sees pages and nothing of forms", function()
	M.class = "MAGE"
	Load()
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("profile", 2)
	for _, row in ipairs(Console():Page().rows) do
		eq((row.id or ""):find("^forms"), nil, "no forms row")
	end
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("Profile tab, Pages: Page < name > goes through every page available; on in order, renamed, copied", function()
	M.class = "MAGE"
	Load()
	ns.Chat.db.settings.modules.keyboard = false
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("profile", 2)
	local used, blocks = ns.Layout.GetBudget()
	local available = 1 + math.floor((blocks - used) / 4)
	truthy(available > 2, "room for more pages")
	eq(ns.Layout.GetPageCount(), 1, "only page 1 on")
	NextPage(2)
	eq(FocusId("pageOn").disabled, true, "page 3 waits for page 2")
	NextPage(available - 2)
	eq(FocusId("page").text(), "Page 1", "round to page 1 again")
	NextPage(1)
	FocusId("pageOn")
	M.Tap("PAD1")
	eq(ns.Layout.GetPageCount(), 2, "page 2 on")
	FocusId("pageName")
	M.Tap("PAD1")
	Console().ask.edit:SetText("Healing")
	M.Tap("PAD1")
	M.Advance(0.1)
	eq(ns.Layout.GetPageName(2), "Healing", "renamed")
	eq(FocusId("page").text(), "Healing", "Page < Healing >")
	FocusId("copyPage")
	M.Tap("PAD1")
	truthy(Console():Page().picker:IsOpen(), "copy from: the other pages")
	M.Tap("PAD1")
	eq(ns.Layout.GetPageName(2), "Healing", "the name stays")
	FocusId("pageOn")
	M.Tap("PAD1")
	eq(ns.Layout.GetPageCount(), 2, "turning off asks first")
	M.Tap("PAD1")
	eq(ns.Layout.GetPageCount(), 1, "then page 2 is off")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("Profile tab, Pages: bars that change with forms leave a Druid fewer pages", function()
	M.class = "DRUID"
	Load()
	local function Available()
		local used, blocks = ns.Layout.GetBudget()
		return ns.Layout.GetPageCount() + math.floor((blocks - used) / 4)
	end
	local before = Available()
	for _, set in ipairs(ns.Layout.SETS) do ns.Profiles:SetBarFollowsForms(1, set, true) end
	truthy(Available() < before, "fewer pages available: " .. before .. " then " .. Available())
end)

test("an empty button shows its symbol large; one in use, a square D-pad one or a job's too, small in its corner", function()
	Spell(133, "Fireball")
	Load()
	Put(181, 133) -- Main bar, D-pad Left: a square button
	local filled, empty = ns.Buttons.action[0][1], ns.Buttons.action[0][2]
	eq(filled.fc.round, false, "a square button")
	eq(filled.fc.glyph:GetAlpha(), 0, "a spell: not the large symbol")
	eq(filled.fc.badge:IsShown(), true, "the small one in its corner")
	eq(empty.fc.glyph:GetAlpha(), 0.5, "empty: the large symbol")
	eq(empty.fc.badge:IsShown(), false, "and no small one")
	local jump = ns.Buttons.layerRole[0][8] -- A: Jump, a job
	eq(jump.fc.badge:IsShown(), true, "a job's button: the small symbol too")
	ns.Options.internal.Set("badgeAlpha", 0)
	M.Advance(0.1)
	eq(filled.fc.badge:IsShown(), false, "0%: off")
	eq(jump.fc.badge:IsShown(), false, "on a job's button too")
end)

test("Settings tab: Symbols on buttons in use sets the corner symbol of a round button with a spell; 0% turns it off", function()
	Spell(133, "Fireball")
	Load()
	local round
	for index = 1, 8 do
		local button = ns.Buttons.action[0][index]
		if button.fc.round and not round then round = button end
	end
	truthy(round, "a round button on the Main bar")
	ns.Layout.SetRole(0, round.fc.index, "action")
	Put(ns.Layout.GetSlot(0, round.fc.index), 133)
	ns.RequestRefresh()
	M.Advance(0.1)
	eq(round.fc.badge:IsShown(), true, "a spell: its corner symbol")
	eq(round.fc.glyph:GetAlpha(), 0, "and not the empty one")
	ns.Options.internal.Set("badgeAlpha", 0)
	M.Advance(0.1)
	eq(round.fc.badge:IsShown(), false, "0%: off")
end)

test("settings window: the tabs are Profile, Mappings, Settings (General, Bar, Mouse), Wheels and Chat", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("")
	local keys = {}
	for _, tab in ipairs(Console().TABS) do keys[#keys + 1] = tab.key end
	eq(table.concat(keys, " "), "profile mappings settings wheels chat", "the tabs")
	GoTo("settings", 2)
	truthy(HasRow("Lock position"), "Bar: the position")
	GoTo("settings", 4)
	truthy(HasRow("Mouse mode"), "Mouse")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("a button that is a slot hides the job's button over it, from the start: no symbol over a spell", function()
	Spell(133, "Fireball")
	Load()
	Put(181, 133)
	for index = 1, 8 do
		local role = ns.Buttons.layerRole[0][index]
		local isJob = ns.Layout.GetRole(0, index) ~= "action"
		eq(role:IsShown(), isJob, "Main bar button " .. index .. ": the job's button only for a job")
		eq(ns.Buttons.action[0][index]:IsShown(), not isJob, "Main bar button " .. index .. ": the slot's button only for a slot")
	end
end)

test("Settings: Symbols on empty buttons sets the large symbol; 0% turns it off; a spell never has it", function()
	Spell(133, "Fireball")
	Load()
	Put(181, 133)
	local filled, empty = ns.Buttons.action[0][1], ns.Buttons.action[0][2]
	ns.Options.internal.Set("glyphAlpha", 1)
	M.Advance(0.1)
	eq(empty.fc.glyph:GetAlpha(), 1, "100%")
	eq(filled.fc.glyph:GetAlpha(), 0, "never over a spell")
	ns.Options.internal.Set("glyphAlpha", 0)
	M.Advance(0.1)
	eq(empty.fc.glyph:GetAlpha(), 0, "0%: off")
end)

test("Settings: Page selector on top of the bar puts it over the Main bar", function()
	Load()
	ns.Profiles:AddPage()
	ns.RequestRefresh()
	M.Advance(0.1)
	local _, _, _, _, under = ns.Bars.pager:GetPoint()
	truthy(under < 0, "under the bars to start: " .. tostring(under))
	ns.Options.internal.Set("pagerTop", true)
	M.Advance(0.1)
	local _, _, _, _, over = ns.Bars.pager:GetPoint()
	truthy(over > ns.Layout.SET_OFFSET[0][2], "over the Main bar: " .. tostring(over))
	eq(ns.Bars.pager:IsShown(), true, "and shown")
end)

test("Settings, Controller buttons: a bar button is moved to another controller button; one taken swaps", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("settings", 3)
	FocusId("key1") -- D-pad Left
	M.Tap("PAD1")
	local picker = Console():Page().picker
	truthy(picker:IsOpen(), "A: the controller's buttons")
	for i, entry in ipairs(picker.entries) do
		if entry.action == "PADPADDLE1" then picker.index = i end
	end
	M.Tap("PAD1")
	eq(ns.db.keys[1], "PADPADDLE1", "D-pad Left's button is paddle 1")
	eq(Binding("PADPADDLE1"), Binding("PADPADDLE1"), "bound")
	FocusId("key2") -- D-pad Up
	M.Tap("PAD1")
	for i, entry in ipairs(picker.entries) do
		if entry.action == "PADPADDLE1" then picker.index = i end
	end
	M.Tap("PAD1")
	eq(ns.db.keys[2], "PADPADDLE1", "taken by D-pad Up")
	eq(ns.db.keys[1], "PADDUP", "and the two swapped")
	FocusId("keysDefault")
	M.Tap("PAD1")
	eq(table.concat(ns.db.keys, " "), "PADDLEFT PADDUP PADDRIGHT PADDDOWN PAD3 PAD4 PAD2 PAD1", "back to the start")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("Settings, Bar: party buttons going dark and form buttons lighting up can be switched off", function()
	Load()
	ns.Layout.SetRole(0, 1, "cmd:TARGETPARTYMEMBER1")
	ns.RequestRefresh()
	M.Advance(0.1)
	local widget = ns.Buttons.layerRole[0][1]
	local r = widget.fc.icon:GetVertexColor()
	truthy(r < 1, "nobody in the party: dark")
	ns.Options.internal.Set("partyDark", false)
	M.Advance(0.1)
	r = widget.fc.icon:GetVertexColor()
	eq(r, 1, "switched off: not dark")
end)

test("Settings, Help and Chat: status, trace, tips, keyboard size, put back and forget each have a button", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("settings", 5)
	FocusId("status")
	M.Tap("PAD1")
	truthy(Printed("Page"), "the status is printed")
	ns.db.introShown = true
	FocusId("tips")
	M.Tap("PAD1")
	eq(ns.db.introShown, false, "the tips again")
	FocusId("trace")
	M.Tap("PAD1")
	eq(ns.Trace.active, true, "recording")
	eq(Console():IsOpen(), false, "the window closed to play")
	ns.Trace:Stop()
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("chat", 1)
	FocusId("kbScale")
	M.Tap("PADDRIGHT")
	truthy(ns.Chat.db.settings.scale > 1, "bigger")
	FocusId("kbReset")
	M.Tap("PAD1")
	eq(ns.Chat.db.settings.scale, 1, "put back")
	truthy(FocusId("kbForget"), "and forget the words")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("Settings, General: every spell moved to its newest rank now, from a button", function()
	Load()
	local called = false
	local was = ns.Ranks.CheckAll
	ns.Ranks.CheckAll = function() called = true end
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("settings", 1)
	FocusId("ranksNow")
	M.Tap("PAD1")
	ns.Ranks.CheckAll = was
	truthy(called, "done")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("a loot roll shows the item's own tooltip, as the mouse on its window does; after an answer, the next one's", function()
	Load()
	M.rolls = { { id = 31, name = "Helm" }, { id = 32, name = "Boots" } }
	local entered = {}
	for index, id in ipairs({ 31, 32 }) do
		local frame = CreateFrame("Frame", "GroupLootFrame" .. index, UIParent)
		frame.rollID = id
		frame.IconFrame = CreateFrame("Button", nil, frame)
		frame.IconFrame:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self)
			entered[#entered + 1] = self:GetParent().rollID
		end)
		frame:Show()
	end
	M.Fire("START_LOOT_ROLL", 31)
	M.Advance(0.5)
	eq(entered[1], 31, "the first item's window, as if the mouse were on it")
	eq(GameTooltip:GetOwner(), GroupLootFrame1.IconFrame, "its tooltip, the game's own")
	ns.Bindings:RollOnLoot(2)
	GroupLootFrame1:Hide()
	M.rolls = { { id = 32, name = "Boots" } }
	M.Advance(0.5)
	eq(entered[#entered], 32, "answered: the next item's")
	M.rolls = {}
	GroupLootFrame2:Hide()
	M.Fire("LOOT_ROLLS_COMPLETE")
	M.Advance(0.5)
	eq(GameTooltip:GetOwner(), nil, "no roll left: the tooltip goes")
	ns.Options.internal.Set("rollTooltip", false)
	M.rolls = { { id = 33, name = "Gem" } }
	local count = #entered
	M.Fire("START_LOOT_ROLL", 33)
	M.Advance(0.5)
	eq(#entered, count, "switched off: no tooltip")
end)
