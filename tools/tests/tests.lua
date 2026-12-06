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
-- Most scenarios were written when the addon picked what changes with the stance by itself (the
-- "auto" choice) and when a button's job was on every page. They still check those: /gpu stance
-- takes the older choices, and a job in db.roles or db.layerRoles is one for every page. They start from there. A test of what a player gets out of the box, or of an older
-- saved setup being brought along, sets this to false before it loads the addon.
local startOnAutomatic = true

local function Load(saved, character)
	GamepadUnlockedDB = saved
	GamepadUnlockedCharacterDB = character
	ns = {}
	for line in ReadFile("GamepadUnlocked/GamepadUnlocked.toc"):gmatch("[^\r\n]+") do
		if line ~= "" and not line:match("^#") then
			local chunk = assert(loadstring(ReadFile("GamepadUnlocked/" .. line), "@GamepadUnlocked/" .. line))
			setfenv(chunk, TRACKED)
			chunk("GamepadUnlocked", ns)
			if line == "Core.lua" and startOnAutomatic then
				ns.DEFAULTS.stanceSet, ns.DEFAULTS.stancePicked = "auto", true
				ns.DEFAULTS.jobsPaged = true
			end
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
test("each character inherits an independent copy of the legacy settings", function()
	local legacy = { keys = { "PADSOCIAL" }, mouseStep = 2, page = 3 }
	Load(legacy)
	local first = GamepadUnlockedCharacterDB
	SlashCmdList.GAMEPADUNLOCKED("key 1 PADPADDLE1")
	SlashCmdList.GAMEPADUNLOCKED("page 2")
	eq(legacy.keys[1], "PADSOCIAL", "account key is preserved")
	eq(legacy.page, 3, "account page is preserved")
	eq(legacy.keys[2], nil, "defaults are filled in on the character only")

	OtherCharacter(nil)
	eq(ns.db.keys[1], "PADSOCIAL", "the second character gets the old binding")
	eq(ns.GetBarProfile().page, 3, "the second character gets the old page")
	SlashCmdList.GAMEPADUNLOCKED("key 1 PADPADDLE2")

	OtherCharacter(first)
	eq(ns.db.keys[1], "PADPADDLE1", "the first character gets their own binding back")
	eq(ns.GetBarProfile().page, 2, "the first character gets their own page back")
end)

test("each talent group has a layout of its own: its slots and its jobs come back when it is active again", function()
	local group = 1
	C_SpecializationInfo = { GetActiveSpecGroup = function() return group end }
	C_EventUtils = { IsEventValid = function(event) return event == "ACTIVE_TALENT_GROUP_CHANGED" end }
	M.lastGamepadSlot = 360
	M.pickupRemoves = true
	Load()
	local function Switch(to)
		group = to
		M.Fire("ACTIVE_TALENT_GROUP_CHANGED")
		M.Advance(0.6)
	end
	local function Put(slot, spell)
		M.actions[slot] = spell and { texture = "spell " .. spell, spell = spell } or nil
		M.Fire("ACTIONBAR_SLOT_CHANGED", slot)
	end
	local function Spell(slot)
		return M.actions[slot] and M.actions[slot].spell or nil
	end
	local lt, rt, both = ns.Layout.GetSlot(1, 1, 1), ns.Layout.GetSlot(2, 3, 2), ns.Layout.GetSlot(3, 8, 3)
	Put(lt, 9001)
	Put(rt, 9002)
	Put(both, nil)
	M.Advance(1.1)
	ns.Layout.SetRole(1, 2, "cmd:JUMP")
	eq(ns.Layout.GetRole(1, 2), "cmd:JUMP", "a job is given in the first talent group")

	M.printed = {}
	Switch(2)
	truthy(Printed("Talent group 2 has its own layout from now on%. It starts as a copy"), "the second talent group starts as a copy, and chat says so")
	eq(Spell(lt), 9001, "so nothing moves the first time")
	eq(ns.Layout.GetRole(1, 2), "cmd:JUMP", "and the jobs are the same")
	Put(lt, 9003)
	Put(rt, nil)
	Put(both, 9004)
	M.Advance(1.1)
	ns.Layout.SetRole(1, 2, "action")
	ns.Layout.SetRole(2, 4, "cmd:TOGGLEAUTORUN")

	Switch(1)
	eq(Spell(lt), 9001, "back in the first, a slot on the left set holds what it held there")
	eq(Spell(rt), 9002, "a slot that was emptied in the second is filled again, on another page too")
	eq(Spell(both), nil, "and one that was filled in the second is empty")
	eq(ns.Layout.GetRole(1, 2), "cmd:JUMP", "the first talent group's job is back")
	eq(ns.Layout.GetRole(2, 4), "action", "and the second's is not here")

	Switch(2)
	eq(Spell(lt), 9003, "the second talent group has its own again")
	eq(Spell(rt), nil, "its empty slot")
	eq(Spell(both), 9004, "and its filled one")
	eq(ns.Layout.GetRole(1, 2), "action", "with its jobs")
	eq(ns.Layout.GetRole(2, 4), "cmd:TOGGLEAUTORUN", "both of them")

	-- A spell the other talent group does not have cannot be put back there.
	M.unknownSpells = { [9001] = true }
	M.printed = {}
	Switch(1)
	eq(Spell(lt), nil, "a spell this talent group no longer has leaves its slot empty")
	eq(Spell(rt), 9002, "the rest is as it was")
	truthy(Printed("Talent group 1: 1 of its buttons could not be filled again"), "and chat says how many")
	M.unknownSpells = nil

	-- In a fight nothing can be moved: it waits.
	M.EnterCombat()
	Switch(2)
	eq(Spell(rt), 9002, "a switch in a fight moves nothing yet")
	M.LeaveCombat()
	M.Advance(0.6)
	eq(Spell(lt), 9003, "and is done when the fight ends")

	SlashCmdList.GAMEPADUNLOCKED("specs off")
	Switch(1)
	eq(Spell(lt), 9003, "/gpu specs off: the bar stays as it is on a switch")
end)

-- The state drivers that follow the stance or form: the only ones Gamepad Unlocked registers.
local function StanceDrivers()
	return M.drivers
end

test("Forever talent groups select independent bar settings and share character bindings", function()
	local group = 1
	C_SpecializationInfo = { GetActiveSpecGroup = function() return group end }
	C_EventUtils = { IsEventValid = function(event) return event == "ACTIVE_TALENT_GROUP_CHANGED" end }
	Load({ page = 3, stanceSet = "lt" })
	local slash = SlashCmdList.GAMEPADUNLOCKED
	eq(ns.GetBarProfile().page, 3, "primary group inherits the legacy page")
	slash("page 2")
	slash("stance rt")
	slash("key 1 PADPADDLE1")

	group = 2
	M.Fire("ACTIVE_TALENT_GROUP_CHANGED")
	eq(ns.GetBarProfile().page, 3, "secondary group inherits the original page")
	eq(ns.GetBarProfile().stanceSet, "lt", "secondary group inherits the original stance setting")
	eq(ns.db.keys[1], "PADPADDLE1", "character binding still applies")
	slash("slots bars")
	eq(ns.Layout.GetSlotSource(), "bars", "secondary group applies its own slot source")

	M.combat = true
	group = 1
	M.Fire("ACTIVE_TALENT_GROUP_CHANGED")
	eq(ns.activeSpecGroup, 2, "protected refresh waits for combat to end")
	M.combat = false
	M.Fire("PLAYER_REGEN_ENABLED")
	eq(ns.activeSpecGroup, 1, "primary group is restored")
	eq(ns.GetBarProfile().page, 2, "primary page is restored")
	eq(ns.GetBarProfile().stanceSet, "rt", "primary stance setting is restored")
	eq(ns.Layout.GetSlotSource(), "gamepad", "protected bar configuration is restored")

	group = 2
	OtherCharacter(GamepadUnlockedCharacterDB)
	eq(ns.GetBarProfile().slotSource, "bars", "secondary group is restored after reloading")
end)

test("loads, builds 32 slots and shows the bar", function()
	Load()
	truthy(ns.IsBuilt(), "built")
	truthy(M.frames.GamepadUnlockedBar:IsShown(), "bar shown")
	for set = 0, 3 do
		for index = 1, 8 do
			truthy(M.frames[("GamepadUnlockedButton%d_%d"):format(set, index)], "visible button")
			truthy(M.frames[("GamepadUnlockedKey%d_%d"):format(set, index)], "key button")
		end
	end
	eq(ns.Buttons:IsSecureClickMissing(), false, "secure click check")
	eq(M.frames.GamepadUnlockedButton1_1:GetScript("OnClick"), SecureActionButton_OnClick, "visible OnClick is the secure one")
	eq(M.frames.GamepadUnlockedKey1_1:GetScript("OnClick"), SecureActionButton_OnClick, "key OnClick is the secure one")
	eq(M.category ~= nil, true, "settings page registered")
end)

test("slots match Blizzard's controller-bar layout", function()
	Load()
	eq(Slots(1), "185 186 187 188 189 190 191 192", "LT set")
	eq(Slots(2), "193 194 195 196 197 198 199 200", "RT set")
	eq(Slots(3), "201 202 203 204 205 206 207 208", "LT+RT set")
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

test("triggers switch sets in combat without a protected-call error", function()
	Load()
	ns.Options.Bind("PADPADDLE1", ns.Bindings.RELEASE_COMMAND)
	M.EnterCombat()
	M.KeyDown("PADLTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 1, "left set held")
	eq(Binding("PADDUP"), "click:GamepadUnlockedKey1_2", "d-pad up now on the left set")
	eq(Binding("PAD1"), "click:GamepadUnlockedKey1_8", "A now on the left set")
	eq(Binding("PAD4"), "click:GamepadUnlockedKey1_6", "Y now on the left set")
	M.Tap("PAD1")
	eq(Used(), "192", "LT + A")

	M.KeyDown("PADRTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 3, "both held")
	M.Tap("PAD3")
	eq(Used(), "192,205", "LT + RT + X")

	M.KeyUp("PADLTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 3, "the combined set stays after releasing the left trigger")
	M.Tap("PADDLEFT")
	eq(Used(), "192,205,201", "combined set + d-pad left")

	M.KeyUp("PADRTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 3, "the combined set stays after releasing both triggers")
	M.Tap("PADPADDLE1")
	eq(ns.Bindings:GetActiveSet(), 0, "configured release restores main")
	eq(Binding("PAD1"), "cmd:JUMP", "A is jump again")
	eq(Binding("PAD4"), "click:GamepadUnlockedMouse", "Y is the mouse button again")
	M.Tap("PAD1")
	eq(M.commands[1][1] .. "/" .. M.commands[1][2], "JUMP/down", "jump pressed")
	eq(M.commands[2][1] .. "/" .. M.commands[2][2], "JUMP/up", "jump released")
	M.LeaveCombat()
end)

test("all three trigger layers latch and a configured release restores main", function()
	Load({ modKeys = { "PADLSHOULDER", "PADRSHOULDER" } })
	local left, right = unpack(ns.db.modKeys)
	truthy(ns.Options.Bind("PADPADDLE1", ns.Bindings.RELEASE_COMMAND), "bind release through Other buttons")
	for _, combat in ipairs({ false, true }) do
		if combat then M.EnterCombat() end
		M.Tap(left)
		eq(ns.Bindings:GetActiveSet(), 1, "left stays selected")
		M.Tap(left)
		eq(ns.Bindings:GetActiveSet(), 0, "left toggles itself off")
		M.Tap(left)
		M.Tap(right)
		eq(ns.Bindings:GetActiveSet(), 2, "right replaces left")
		M.Tap(right)
		eq(ns.Bindings:GetActiveSet(), 0, "right toggles itself off")
		M.KeyDown(left)
		M.KeyDown(right)
		M.KeyUp(right)
		M.KeyUp(left)
		eq(ns.Bindings:GetActiveSet(), 3, "both stay selected after release")
		eq(Binding("PAD3"), "click:GamepadUnlockedKey3_5", "combined layer remains bound")
		M.KeyDown(right)
		M.KeyDown(left)
		M.KeyUp(left)
		M.KeyUp(right)
		eq(ns.Bindings:GetActiveSet(), 0, "the combined layer toggles off in either press order")
		M.Tap(right)
		M.Tap("PADPADDLE1")
		eq(ns.Bindings:GetActiveSet(), 0, "release returns to main")
		eq(Binding("PAD1"), "cmd:JUMP", "main bindings restored")
		M.KeyDown(left)
		M.Tap("PADPADDLE1")
		M.KeyUp(left)
		eq(ns.Bindings:GetActiveSet(), 0, "release works even with a trigger held")
		if combat then M.LeaveCombat() end
	end
end)

test("the held set grows and the others fade, in combat too", function()
	Load()
	ns.Options.Bind("PADPADDLE1", ns.Bindings.RELEASE_COMMAND)
	M.EnterCombat()
	M.KeyDown("PADRTRIGGER")
	eq(M.frames.GamepadUnlockedSet2:GetScale(), 1.2, "held set scale")
	eq(M.frames.GamepadUnlockedSet2:GetAlpha(), 1, "held set alpha")
	eq(M.frames.GamepadUnlockedSet0:GetScale(), 1, "other set scale")
	eq(M.frames.GamepadUnlockedSet0:GetAlpha(), 0.8, "other set alpha")
	truthy(ns.Bars.deco[2].shade:IsShown(), "faint shade behind the held set")
	eq(ns.Bars.deco[0].shade:IsShown(), false, "none elsewhere")
	M.KeyUp("PADRTRIGGER")
	M.Tap("PADPADDLE1")
	eq(M.frames.GamepadUnlockedSet0:GetScale(), 1.2, "no-trigger set grows back")
	M.LeaveCombat()
end)

test("a key released after its trigger still ends on the button it started on", function()
	Load()
	M.KeyDown("PADLTRIGGER")
	M.KeyDown("PAD1")
	M.KeyUp("PADLTRIGGER")
	M.KeyUp("PAD1")
	eq(Used(), "192", "one cast")
	eq(M.frames.GamepadUnlockedButton1_8:GetButtonState(), "NORMAL", "not left looking pushed")
	eq(#M.commands, 0, "no stray jump")
end)

test("the mouse acts on release, so a drag can pick the action up first", function()
	Load()
	M.actions[185] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 185)
	local button = M.frames.GamepadUnlockedButton1_1
	eq(M.Click(button, "LeftButton", true), false, "press is not delivered")
	eq(M.Click(button, "LeftButton", false), true, "release is")
	eq(Used(), "185", "cast once, on release")
end)

test("drag and drop follows the action bar lock and never runs in combat", function()
	Load()
	M.actions[185] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 185)
	local button = M.frames.GamepadUnlockedButton1_1
	button:GetScript("OnDragStart")(button)
	eq(#M.picked, 0, "locked bars need the modifier")
	M.pickupModifier = true
	button:GetScript("OnDragStart")(button)
	eq(M.picked[1], 185, "picked up with the modifier")

	local target = M.frames.GamepadUnlockedButton2_3
	target:GetScript("OnReceiveDrag")(target)
	eq(M.placed[1], 195, "dropped on another slot")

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
	eq(button.fc.glyph:GetAlpha(), 0.5, "empty: glyph")

	M.actions[197] = { texture = "fireball", count = "3", cooldown = { 10, 5 }, text = "aa", current = true }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 197)
	eq(button.fc.icon:GetTexture(), "fireball", "icon")
	eq(button.fc.icon:GetAlpha(), 1, "icon visible")
	eq(button.fc.glyph:GetAlpha(), 0, "glyph out of the way")
	eq(button.fc.count:GetText(), "3", "count")
	eq(button.fc.name:GetText(), "aa", "macro name")
	eq(button.fc.cooldown.__cooldown[2], 5, "cooldown running")
	eq(button:GetChecked(), true, "checked while current")

	M.actions[197].usable, M.actions[197].noMana = false, true
	M.Fire("ACTION_USABLE_CHANGED", { { slot = 197, usable = false, noMana = true } })
	eq(button.fc.icon.calls.SetVertexColor[3], 1, "blue tint when out of mana")
	M.Fire("ACTION_RANGE_CHECK_UPDATE", 197, false, true)
	eq(button.fc.icon.calls.SetVertexColor[1], 0.9, "red tint when out of range")

	M.actions[197] = nil
	M.Fire("ACTIONBAR_SLOT_CHANGED", 197)
	eq(button.fc.icon:GetAlpha(), 0, "emptied")
	eq(button.fc.cooldown.__cooldown, nil, "cooldown cleared")
end)

test("the face badge shows only on the held set", function()
	Load()
	ns.Options.Bind("PADPADDLE1", ns.Bindings.RELEASE_COMMAND)
	M.actions[197] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 197)
	local badge = M.frames.GamepadUnlockedButton2_5.fc.badge
	eq(badge:IsShown(), false, "not held")
	M.KeyDown("PADRTRIGGER")
	eq(badge:IsShown(), true, "held")
	M.KeyUp("PADRTRIGGER")
	M.Tap("PADPADDLE1")
	eq(badge:IsShown(), false, "released")
end)

test("a no-trigger button can be turned into an action slot", function()
	Load()
	ns.db.roles[5] = "action"
	ns.RequestRefresh()
	eq(Slots(0), "181 182 183 184 13 - - -", "it has a slot of its own, outside the controller's")
	eq(Binding("PAD3"), "click:GamepadUnlockedKey0_5", "X now presses that slot")
	truthy(M.frames.GamepadUnlockedButton0_5:IsShown(), "action button shown")
	eq(ns.Buttons.role[5]:IsShown(), false, "stand-in hidden")
	M.Tap("PAD3")
	eq(Used(), "13", "casts")

	ns.db.page = 3
	ns.RequestRefresh()
	eq(Slots(0), "237 238 239 240 21 - - -", "and another one on page 3")
	eq(Slots(3), "257 258 259 260 261 262 263 264", "page 3 LT+RT set keeps its own slots")
end)

test("all eight main slots follow the form independently of the bonus bar or trigger layers", function()
	M.class = "DRUID"
	M.lastGamepadSlot = 360
	Load()
	local caster, left, right = Slots(0), Slots(1), Slots(2)
	M.ShapeshiftTo("Bear Form")
	eq(Slots(0), "305 306 307 308 309 310 311 312", "Bear gets eight slots including the four face buttons")
	for index, button in ipairs(ns.Buttons.action[0]) do
		truthy(button:IsShown(), "the action button is visible")
		eq(ns.Buttons.role[index]:IsShown(), false, "the caster command is hidden")
		M.cursor = { kind = "spell", spell = 5487 }
		button:GetScript("OnReceiveDrag")(button)
		eq(M.placed[index], 304 + index, "the drop goes to the form's own slot")
	end
	M.EnterCombat()
	for index, key in ipairs(ns.db.keys) do
		M.used = {}
		eq(Binding(key), "click:GamepadUnlockedKey0_" .. index, "form action takes over the key")
		M.Tap(key)
		eq(Used(), tostring(304 + index), "the key casts the form's slot")
	end
	M.ShapeshiftTo("Cat Form")
	eq(Slots(0), "321 322 323 324 325 326 327 328", "Cat gets separate slots")
	M.ShapeshiftTo("Travel Form")
	eq(M.bonusbar, 0, "no native bonus bar")
	eq(Slots(0), "329 330 331 332 333 334 335 336", "Travel still gets separate slots")
	eq(Slots(1), left, "LT still follows its native mapping")
	eq(Slots(2), right, "RT still follows its native mapping")
	M.ShapeshiftTo(nil)
	eq(Slots(0), caster, "caster slots restored in combat")
	eq(Binding("PAD1"), "cmd:JUMP", "caster command restored")
	M.LeaveCombat()
end)

test("form storage follows spell identity when forms are learned or reordered", function()
	M.class = "WARRIOR"
	M.lastGamepadSlot = 360
	M.forms = { M.FORMS.WARRIOR[2] }
	M.actions[305] = { texture = "existing" }
	Load()
	M.Shapeshift(1)
	local defensive = Slots(0)
	eq(defensive, "313 314 315 316 317 318 319 320", "an occupied block is skipped")
	eq(M.actions[305].texture, "existing", "existing storage is left intact")
	M.forms = M.FORMS.WARRIOR
	M.Fire("UPDATE_SHAPESHIFT_FORMS")
	M.Shapeshift(2)
	eq(Slots(0), defensive, "Defensive keeps the same eight saved slots at its new form index")
	M.Shapeshift(3)
	truthy(Slots(0) ~= defensive, "Berserker has its own slots")
end)

test("stance set swaps slots with the stance, in combat", function()
	Load({ stanceSet = "lt" })
	-- before the client has evaluated the drivers the buttons already point at the plain slots
	eq(M.frames.GamepadUnlockedKey1_1:GetAttribute("action"), 185, "key button has a slot straight away")
	eq(Slots(1), "185 186 187 188 189 190 191 192", "and so does the picture")
	M.RunDrivers()
	eq(Slots(1), "185 186 187 188 189 190 191 192", "no stance")
	M.EnterCombat()
	M.bonusbar = 2
	M.RunDrivers()
	eq(Slots(1), "273 274 275 276 277 278 279 280", "stance 2")
	eq(M.frames.GamepadUnlockedKey1_1:GetAttribute("action"), 273, "the key button follows")
	M.KeyDown("PADLTRIGGER")
	M.Tap("PADDLEFT")
	eq(Used(), "273", "casts the stance slot")
	M.KeyUp("PADLTRIGGER")
	M.bonusbar = 0
	M.RunDrivers()
	eq(Slots(1), "185 186 187 188 189 190 191 192", "back out of stance")
	eq(Slots(2), "193 194 195 196 197 198 199 200", "other sets untouched")
	M.LeaveCombat()
end)

test("stance set 'auto' follows the Gamepad options choice", function()
	M.cvars.GamepadStanceBarOverride = "3" -- page 1, right bar
	Load()
	M.bonusbar = 1
	M.RunDrivers()
	eq(Slots(2), "265 266 267 268 269 270 271 272", "right set swaps")
	eq(Slots(1), "185 186 187 188 189 190 191 192", "left set does not")
	eq(Slots(0), "181 182 183 184 - - - -", "nor does the D-pad: a Rogue needs one changing set")
	eq(Printed("Druid"), false, "and is told nothing about forms")
end)

-- What a Druid's bar shows in each form, with everything on automatic.
local CASTER = { [0] = "181 182 183 184 - - - -", "185 186 187 188 189 190 191 192", "193 194 195 196 197 198 199 200", "201 202 203 204 205 206 207 208" }

test("a Druid's right set, left set and D-pad all change with the form, and the rest stays", function()
	M.class = "DRUID"
	Load()
	M.RunDrivers()
	for set = 0, 3 do eq(Slots(set), CASTER[set], "caster form, set " .. set) end
	M.bonusbar = 1 -- Cat
	M.RunDrivers()
	eq(Slots(2), "265 266 267 268 269 270 271 272", "right set: the controller's own Cat slots, as before")
	eq(Slots(1), "73 74 75 76 77 78 79 80", "left set: the first eight slots of the game's own Cat bar")
	eq(Slots(0), "81 82 83 84 - - - -", "D-pad: the last four of them")
	eq(Slots(3), CASTER[3], "the both-triggers set is the same in every form")
	M.bonusbar = 3 -- Bear
	M.RunDrivers()
	eq(Slots(2), "281 282 283 284 285 286 287 288", "right set in Bear")
	eq(Slots(1), "97 98 99 100 101 102 103 104", "left set in Bear")
	eq(Slots(0), "105 106 107 108 - - - -", "D-pad in Bear")
	M.bonusbar = 5
	M.RunDrivers()
	eq(Slots(1), "121 122 123 124 125 126 127 128", "the fifth stance bar has slots too")
	eq(Slots(0), "129 130 131 132 - - - -", "for both groups")
	M.bonusbar = 0
	M.RunDrivers()
	for set = 0, 3 do eq(Slots(set), CASTER[set], "back in caster form, set " .. set) end
end)

test("a Druid changes form in a fight and every changing button casts the form's slot", function()
	M.class = "DRUID"
	Load()
	M.EnterCombat()
	M.bonusbar = 1
	M.RunDrivers()
	M.Tap("PADDLEFT")
	M.KeyDown("PADLTRIGGER")
	M.Tap("PADDLEFT")
	M.KeyUp("PADLTRIGGER")
	M.KeyDown("PADRTRIGGER")
	M.Tap("PAD1")
	M.KeyUp("PADRTRIGGER")
	M.KeyDown("PADLTRIGGER")
	M.KeyDown("PADRTRIGGER")
	M.Tap("PADDLEFT")
	M.KeyUp("PADRTRIGGER")
	M.KeyUp("PADLTRIGGER")
	eq(Used(), "81,73,272,201", "D-pad, left set and right set use the Cat slots; the both-triggers set its own")
	M.LeaveCombat()
end)

test("a Druid's first changing set is the one the Gamepad options name, when that is a trigger set", function()
	M.class = "DRUID"
	M.cvars.GamepadStanceBarOverride = "2" -- page 1, left bar
	Load()
	M.bonusbar = 1
	M.RunDrivers()
	eq(Slots(1), "265 266 267 268 269 270 271 272", "left set gets the controller's Cat slots")
	eq(Slots(2), "73 74 75 76 77 78 79 80", "and the right set the game's own Cat bar")
end)

test("a Druid whose Gamepad options name no usable set still gets all three", function()
	M.class = "DRUID"
	M.cvars.GamepadStanceBarOverride = "4" -- page 1, bottom bar: the both-triggers set
	Load()
	M.bonusbar = 1
	M.RunDrivers()
	eq(Slots(2), "265 266 267 268 269 270 271 272", "right set")
	eq(Slots(1), "73 74 75 76 77 78 79 80", "left set")
	eq(Slots(0), "81 82 83 84 - - - -", "D-pad")
	eq(Slots(3), CASTER[3], "the both-triggers set is left alone: something has to stay")
	M.cvars.GamepadStanceBarOverride = "1" -- none
	ns.RequestRefresh()
	M.RunDrivers()
	eq(Slots(2), "265 266 267 268 269 270 271 272", "the same with the Gamepad option set to none")
	eq(Slots(1), "73 74 75 76 77 78 79 80", "both sets")
end)

test("any class can ask for two changing sets, or two and the D-pad", function()
	Load({ stanceSet = "ltrt" })
	SlashCmdList.GAMEPADUNLOCKED("stance ltrt")
	truthy(Printed("Changes with your stance or form: RT set and LT set, on page 1%."), "two sets, in words, and the page they change on")
	M.bonusbar = 2
	M.RunDrivers()
	eq(Slots(2), "273 274 275 276 277 278 279 280", "right set")
	eq(Slots(1), "85 86 87 88 89 90 91 92", "left set")
	eq(Slots(0), CASTER[0], "D-pad stays")
	SlashCmdList.GAMEPADUNLOCKED("stance all")
	truthy(Printed("Changes with your stance or form: RT set, LT set and the D%-pad, on page 1%."), "the command says what changes now")
	M.RunDrivers()
	eq(Slots(0), "93 94 95 96 - - - -", "D-pad joins in")
	SlashCmdList.GAMEPADUNLOCKED("stance none")
	truthy(Printed("Changes with your stance or form: nothing%."), "and when nothing does")
	eq(#StanceDrivers(), 0, "no driver is left behind")
	for set = 0, 3 do eq(Slots(set), CASTER[set], "everything back on its plain slot, set " .. set) end
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("stance sideways")
	eq(ns.db.stanceSet, "none", "a choice that does not exist changes nothing")
	truthy(Printed("/gpu stance auto"), "and brings up the help")
end)

test("only D-pad buttons that are action slots change with the stance", function()
	local roles = { "cmd:TARGETNEARESTENEMY", "action", "action", "action", "action", "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }
	Load({ stanceSet = "all", roles = roles })
	M.bonusbar = 1
	M.RunDrivers()
	eq(Slots(0), "- 82 83 84 13 - - -", "D-pad Left runs a command and X is a plain slot; neither changes")
	eq(Binding("PADDLEFT"), "cmd:TARGETNEARESTENEMY", "the command button still runs its command")
end)

test("a Druid is told once which buttons change with the form", function()
	M.class = "DRUID"
	Load()
	truthy(Printed("Druid: RT set, LT set and the D%-pad change with your form on page 1"), "said at the first login on a Druid")
	truthy(Printed("The LT %+ RT set, the face buttons and the other pages stay the same in every form"), "with where to put the shapeshifts")
	M.printed = {}
	M.Fire("PLAYER_LOGIN")
	eq(Printed("Druid"), false, "only once")
end)

test("a Druid who chose the changing sets by hand is not told what automatic does", function()
	M.class = "DRUID"
	Load({ stanceSet = "all" })
	eq(Printed("Druid"), false, "nothing said")
	eq(ns.db.stanceNoteShown, false, "and it is kept for when they go back to automatic")
	SlashCmdList.GAMEPADUNLOCKED("stance rt")
	M.bonusbar = 1
	M.RunDrivers()
	eq(Slots(2), "265 266 267 268 269 270 271 272", "the one set they chose changes")
	eq(Slots(1), CASTER[1], "and the left set does not, Druid or not")
	eq(Slots(0), CASTER[0], "nor the D-pad")
end)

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

test("the settings page offers every stance choice", function()
	Load()
	local button = StanceButton()
	truthy(button, "the button showing the current choice")
	local seen, labels = {}, {}
	-- Every choice but the player's own pick of layouts, which is ticked in the menu or typed.
	for _ = 1, #ns.Layout.STANCE_CHOICES - 1 do
		button:GetScript("OnClick")(button)
		seen[#seen + 1] = ns.db.stanceSet
		labels[#labels + 1] = button:GetText()
	end
	eq(table.concat(seen, " "), "none lt rt both ltrt all auto", "stepping through them reaches every choice the addon accepts")
	eq(table.concat(labels, " | "), "Nothing | LT | RT | LT + RT | LT, RT | LT, RT, D-pad | RT", "each shown as the layouts it changes; the last is what the game's own option comes to here")
end)

test("settings changed in combat wait for the fight to end", function()
	Load()
	M.EnterCombat()
	ns.db.roles[6] = "cmd:TARGETNEARESTENEMY"
	eq(ns.RequestRefresh(), false, "queued")
	eq(Binding("PAD4"), "click:GamepadUnlockedMouse", "not applied yet")
	M.LeaveCombat()
	eq(Binding("PAD4"), "cmd:TARGETNEARESTENEMY", "applied after combat")
end)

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
	eq(M.rangeRefs[185], 1, "range checks asked for again, once")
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

test("stays idle while Blizzard's Gamepad UI mode is on", function()
	M.gamepadUI = true
	Load()
	eq(ns.IsBuilt(), false, "nothing built")
	eq(next(M.bindings), nil, "nothing bound")
	eq(M.cvars.GamePadEmulateShift, "PADLTRIGGER", "console variables untouched")
	eq(M.cvars.SoftTargetInteract, "1", "console variables untouched")
	truthy(Printed("Gamepad UI mode is on"), "says why")
end)

test("falls back to the regular action bars when there are no controller slots", function()
	C_GamepadUI = nil
	Load()
	eq(ns.Layout.GetSlotSource(), "bars", "source")
	eq(Slots(1), "61 62 63 64 65 66 67 68", "LT set on the Bottom Left bar")
	eq(Slots(2), "49 50 51 52 53 54 55 56", "RT set on the Bottom Right bar")
	eq(Slots(3), "25 26 27 28 29 30 31 32", "LT+RT set on the Right bar")
	eq(Slots(0), "37 38 39 40 - - - -", "no-trigger set on the Left bar")
end)

test("with the regular action bars as the slots, automatic leaves every stance alone", function()
	M.class = "DRUID"
	Load({ slotSource = "bars" })
	eq(#ns.Layout.GetStanceGroups(), 0, "nothing changes with the stance")
	eq(#StanceDrivers(), 0, "no drivers")
	M.ShapeshiftTo("Cat Form")
	eq(Slots(1), "61 62 63 64 65 66 67 68", "the left set stays on the Bottom Left bar")
	eq(Slots(0), "37 38 39 40 - - - -", "and the D-pad on the Left bar")
	eq(Printed("Druid:"), false, "and a Druid is not told otherwise")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Changes with your stance or form %(setting: auto%): nothing"), "status says so")
end)

test("with the regular action bars as the slots, a set asked for by hand changes, and the D-pad can join it", function()
	Load({ slotSource = "bars", stanceSet = "rt" })
	M.EnterCombat()
	M.ShapeshiftTo("Stealth")
	eq(Slots(2), "73 74 75 76 77 78 79 80", "the right set shows the first eight slots the game's own bar has in the stance")
	eq(Slots(1), "61 62 63 64 65 66 67 68", "the left set stays")
	M.KeyDown("PADRTRIGGER")
	M.Tap("PAD1")
	M.KeyUp("PADRTRIGGER")
	eq(Used(), "80", "and the key casts from there")
	M.ShapeshiftTo(nil)
	eq(Slots(2), "49 50 51 52 53 54 55 56", "back on the Bottom Right bar outside the stance")
	M.LeaveCombat()
	SlashCmdList.GAMEPADUNLOCKED("stance all")
	truthy(Printed("Changes with your stance or form: RT set and the D%-pad%."), "one set and the D-pad: there is nowhere to keep a second set, and no page to name")
	M.ShapeshiftTo("Stealth")
	eq(Slots(2), "73 74 75 76 77 78 79 80", "the set")
	eq(Slots(0), "81 82 83 84 - - - -", "and the D-pad: the last four of the twelve")
	eq(Slots(1), "61 62 63 64 65 66 67 68", "the other trigger set has nowhere to keep a stance's actions, and stays")
end)

test("a client without the controller's stance bars still changes one set, kept in the game's own stance slots", function()
	M.lastGamepadSlot = 264
	Load({ stanceSet = "lt" })
	eq(ns.Layout.HasGamepadSlots(), true, "pages usable")
	eq(ns.Layout.HasStanceSlots(), false, "stance bars not")
	M.ShapeshiftTo("Stealth")
	eq(Slots(1), "73 74 75 76 77 78 79 80", "the set changes, in the regular action bar's slots for the stance")
	eq(Slots(2), "193 194 195 196 197 198 199 200", "the other set does not")
	SlashCmdList.GAMEPADUNLOCKED("stance all")
	eq(Slots(2), "73 74 75 76 77 78 79 80", "asked for everything: the first set takes those slots")
	eq(Slots(0), "81 82 83 84 - - - -", "the D-pad the last four")
	eq(Slots(1), "185 186 187 188 189 190 191 192", "and the second set, with nowhere to go, stays")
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

test("slash commands", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("page 2")
	eq(Slots(1), "213 214 215 216 217 218 219 220", "page 2")
	SlashCmdList.GAMEPADUNLOCKED("slots bars")
	eq(Slots(1), "61 62 63 64 65 66 67 68", "bars")
	SlashCmdList.GAMEPADUNLOCKED("key lt PADLSHOULDER")
	eq(Binding("PADLSHOULDER"), "click:GamepadUnlockedTrigger1", "left trigger moved")
	eq(Binding("PADLTRIGGER"), nil, "old key released")
	SlashCmdList.GAMEPADUNLOCKED("key 8 SPACE")
	eq(Binding("SPACE"), "cmd:JUMP", "slot key moved")
	SlashCmdList.GAMEPADUNLOCKED("")
	truthy(ns.Console:IsOpen(), "opens Gamepad Unlocked's settings window")
	SlashCmdList.GAMEPADUNLOCKED("")
	eq(ns.Console:IsOpen(), false, "and closes it")
	SlashCmdList.GAMEPADUNLOCKED("options")
	eq(M.opened[1], "Gamepad Unlocked", "/gpu options opens the pages in the game's Options window")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("State: active"), "status prints")
	SlashCmdList.GAMEPADUNLOCKED("nonsense")
	truthy(Printed("/gpu status"), "help prints")
end)

test("the minimap button opens the settings and closes them, can be dragged, and can be switched off", function()
	Minimap = CreateFrame("Frame", "Minimap")
	Minimap:SetSize(140, 140)
	Minimap.__center = { 1000, 800 }
	local pointer = { 1000, 900 }
	GetCursorPosition = function() return pointer[1], pointer[2] end
	SettingsPanel = CreateFrame("Frame", "SettingsPanel")
	SettingsPanel:Hide()
	Load()
	local button = M.frames.GamepadUnlockedMinimapButton
	truthy(button and button:IsShown(), "there from the start")
	eq(button:GetParent(), Minimap, "on the minimap")

	M.opened = {}
	button:GetScript("OnClick")(button, "LeftButton")
	truthy(ns.Console:IsOpen(), "a click opens Gamepad Unlocked's settings window")
	button:GetScript("OnClick")(button, "LeftButton")
	eq(ns.Console:IsOpen(), false, "and another closes it")
	eq(#M.opened, 0, "the game's Options window is not used")

	button:GetScript("OnDragStart")(button)
	button:GetScript("OnUpdate")(button)
	eq(ns.db.minimapAngle, 90, "dragged to the top of the minimap")
	truthy(math.abs(button.__calls.SetPoint[4]) < 0.001, "it is over the middle")
	eq(button.__calls.SetPoint[5], 75, "just outside the edge")
	button:GetScript("OnDragStop")(button)
	eq(button:GetScript("OnUpdate"), nil, "let go")

	Open(ns.Options.panel)
	local box
	for _, frame in ipairs(M.all) do
		if frame.Text and frame.Text:GetText() == "Minimap button" then box = frame end
	end
	truthy(box and box:GetChecked(), "a tick box for it on the settings page, ticked")
	box:SetChecked(false)
	box:GetScript("OnClick")(box)
	eq(button:IsShown(), false, "unticked, the button is gone")
	SlashCmdList.GAMEPADUNLOCKED("minimap on")
	truthy(button:IsShown() and box:GetChecked(), "/gpu minimap on brings it back and ticks the box")
	SlashCmdList.GAMEPADUNLOCKED("minimap off")
	eq(button:IsShown(), false, "/gpu minimap off hides it")
	eq(ns.db.minimapIcon, false, "and that is remembered")
	M.EnterCombat()
	SlashCmdList.GAMEPADUNLOCKED("minimap on")
	truthy(button:IsShown(), "back, in a fight too")
	M.LeaveCombat()
	eq(button.__calls.SetPoint[5], 75, "where it was left")
	Minimap, GetCursorPosition, SettingsPanel = nil, nil, nil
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

test("a job that targets a party member is dark while there is nobody for it to target", function()
	local roles = { "cmd:TARGETPARTYMEMBER1", "cmd:TARGETPARTYMEMBER3", "cmd:GAMEPADUNLOCKED_PARTYNEXT", "cmd:JUMP",
		"cmd:INTERACTTARGET", "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:GAMEPADUNLOCKED_PARTYLAST" }
	M.units = {}
	Load({ roles = roles, mouseStep = 2 })
	local function Shade(index)
		return ns.Buttons.layerRole[0][index].fc.icon.calls.SetVertexColor[1]
	end
	eq(Shade(1), 0.4, "alone: Target party member 1 is dark")
	eq(Shade(2), 0.4, "and so is 3")
	eq(Shade(3), 0.4, "and next party member")
	eq(Shade(8), 0.4, "and last")
	eq(Shade(4), 1, "Jump is never dark")
	eq(Shade(5), 1, "nor Interact")

	M.units = { party1 = true }
	M.Fire("GROUP_ROSTER_UPDATE")
	eq(Shade(1), 1, "someone joined: their button is bright")
	eq(Shade(2), 0.4, "the third place is still empty")
	eq(Shade(3), 1, "next has someone to go to")
	eq(Shade(8), 1, "and so has last")

	M.units = { party1 = true, party3 = true }
	M.EnterCombat()
	M.Fire("GROUP_ROSTER_UPDATE")
	eq(Shade(2), 1, "a third joined, in a fight: the button follows there too")
	M.LeaveCombat()
	M.units = {}
	M.Fire("GROUP_ROSTER_UPDATE")
	eq(Shade(1), 0.4, "the party broke up: dark again")
	eq(Shade(3), 0.4, "all of them")
end)

test("the settings page builds and reflects the saved settings", function()
	Load()
	local panel = ns.Options.panel
	Open(panel)
	truthy(panel.built, "built on first show")
	ns.db.scale = 1.5
	ns.Options:Sync()
end)

local function Problem(pattern)
	for _, problem in ipairs(ns.Bindings:FindProblems()) do
		if problem:find(pattern) then return true end
	end
	return false
end

test("status points out a key used twice", function()
	Load({ modKeys = { "PAD1", "PADRTRIGGER" } })
	truthy(Problem("PAD1 is set for both"), "names the key")
end)

test("status says so when a trigger is still the game's mouse-click button", function()
	Load()
	eq(Problem("mouse%-click button"), false, "not by default: Gamepad Unlocked moves the clicks to the stick clicks")
	SlashCmdList.GAMEPADUNLOCKED("click left game")
	eq(M.cvars.GamePadCursorLeftClick, "PADRTRIGGER", "left to the game, the client's own RT is back")
	truthy(Problem("PADRTRIGGER is also the controller's mouse%-click button"), "and status points it out")
end)

test("saved settings that make no sense are replaced by defaults", function()
	Load({ page = 9, scale = "big", roles = { "action", "action", "action", "action", "explode" }, keys = { 5 }, stanceSet = "every" })
	eq(ns.db.stanceSet, "auto", "stance sets")
	eq(ns.db.page, 1, "page")
	eq(ns.db.scale, 1, "scale")
	eq(ns.db.roles[5], "cmd:INTERACTTARGET", "role")
	eq(ns.db.keys[1], "PADDLEFT", "key")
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
	eq(table.concat(names, " | "), "CLICK GamepadUnlockedChatToggle:LeftButton | CLICK GamepadUnlockedGroupAccept:LeftButton | CLICK GamepadUnlockedGroupInvite:LeftButton | CLICK GamepadUnlockedGroupInviteOrRequest:LeftButton | CLICK GamepadUnlockedGroupLeave:LeftButton | CLICK GamepadUnlockedGroupMenu:LeftButton | CLICK GamepadUnlockedGroupRequest:LeftButton | CLICK GamepadUnlockedLayerRelease:LeftButton | CLICK GamepadUnlockedLootGreed:LeftButton | CLICK GamepadUnlockedLootNeed:LeftButton | CLICK GamepadUnlockedLootPass:LeftButton | CLICK GamepadUnlockedPageNext:LeftButton | CLICK GamepadUnlockedPagePrev:LeftButton | CLICK GamepadUnlockedPartyFirst:LeftButton | CLICK GamepadUnlockedPartyLast:LeftButton | CLICK GamepadUnlockedPartyNext:LeftButton | CLICK GamepadUnlockedPartyPlace1:LeftButton | CLICK GamepadUnlockedPartyPlace2:LeftButton | CLICK GamepadUnlockedPartyPlace3:LeftButton | CLICK GamepadUnlockedPartyPlace4:LeftButton | CLICK GamepadUnlockedPartyPrev:LeftButton | CLICK GamepadUnlockedPhrasesToggle:LeftButton | CLICK GamepadUnlockedSettingsToggle:LeftButton | CLICK GamepadUnlockedWheel1:LeftButton | CLICK GamepadUnlockedWheel2:LeftButton | CLICK GamepadUnlockedWheel3:LeftButton | CLICK GamepadUnlockedWheel4:LeftButton | CLICK GamepadUnlockedWheel5:LeftButton | CLICK GamepadUnlockedWheel6:LeftButton", "page buttons, layer release, the eight party buttons and the two for the chat")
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

test("a new setup has the mouse pointer on Y", function()
	Load()
	eq(ns.db.roles[6], "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "new setup")
	eq(ns.Mouse:GetBarButtonName(), "Y", "found by name")
	eq(Printed("New:"), false, "and it is not told what is new")
end)

test("a setup from before 1.3 gets the mouse button on Y, bound by the addon, and is told once", function()
	M.userBindings = { PAD4 = "GAMEPADUNLOCKED_TOGGLECURSOR" } -- what 1.2 asked the player to set up
	Load(OldSetup({ mouseTipShown = true }))
	eq(ns.db.mouseTipShown, nil, "a leftover of 1.2 is cleared out of the saved settings")
	eq(ns.db.roles[6], "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "Y is the mouse button now")
	eq(Binding("PAD4"), "click:GamepadUnlockedMouse", "and Gamepad Unlocked binds it, over whatever was there")
	truthy(Printed("New: Y is now the mouse button%. Press it and the right stick steers a mouse pointer; Left stick click is the left click and Right stick click is the right click"), "told what it does")
	truthy(Printed("To give Y another job, click it on the bar"), "and how to undo it")
	M.Tap("PAD4")
	eq(M.PointerVisible(), true, "it works straight away")
	M.Tap("PAD4")
	local saved = GamepadUnlockedCharacterDB
	M.printed = {}
	saved.roles[6] = "pass" -- the player takes it off again
	M.Fire("ADDON_LOADED", "GamepadUnlocked")
	M.Fire("PLAYER_LOGIN")
	eq(saved.roles[6], "pass", "which is respected from then on")
	eq(Printed("New:"), false, "and nothing is said again")
end)

test("a Y that had another job becomes the mouse button too, once, and chat says what it was", function()
	local roles = { unpack(OLD_ROLES) }
	roles[6] = "cmd:TARGETNEARESTENEMY"
	Load(OldSetup({ roles = roles }))
	eq(ns.db.roles[6], "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "Y is the mouse button")
	eq(Binding("PAD4"), "click:GamepadUnlockedMouse", "and is bound as one")
	truthy(Printed("New: Y is now the mouse button%. Press it and the right stick steers a mouse pointer"), "told")
	truthy(Printed("It was \"Target nearest enemy\" before: to put that back, click Y on the bar%."), "with what it was and how to get it back")
	local saved = GamepadUnlockedCharacterDB
	M.printed = {}
	saved.roles[6] = "cmd:TARGETNEARESTENEMY" -- the player puts it back
	M.Fire("ADDON_LOADED", "GamepadUnlocked")
	M.Fire("PLAYER_LOGIN")
	eq(saved.roles[6], "cmd:TARGETNEARESTENEMY", "and from then on their choice stands")
	eq(Printed("New:"), false, "with nothing more said")
end)

test("a Y that was an action slot becomes the mouse button, and what was in the slot is kept", function()
	local roles = { unpack(OLD_ROLES) }
	roles[6] = "action"
	M.actions[14] = { texture = "icon" } -- Y's own slot on page 1
	Load(OldSetup({ roles = roles }))
	eq(ns.db.roles[6], "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "Y is the mouse button")
	truthy(Printed("It was an action slot before, and what was in it is still there: to put that back, click Y on the bar%."), "told")
	eq(#M.picked + #M.placed, 0, "nothing was moved out of the slot")
	ns.db.roles[6] = "action"
	ns.RequestRefresh()
	eq(ns.Buttons:GetSlot(0, 6), 14, "switched back, it shows the same slot")
	eq(M.frames.GamepadUnlockedButton0_6.fc.hasAction, true, "with its action")
end)

test("a setup that 1.3.0 left without a mouse button, because Y had a job, gets one now", function()
	local roles = { unpack(OLD_ROLES) }
	roles[6] = "cmd:OPENALLBAGS"
	Load(OldSetup({ roles = roles, mouseButtonSet = true, mouseNews = "taken" })) -- as 1.3.0 saved it
	eq(ns.db.roles[6], "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "Y is the mouse button")
	truthy(Printed("It was \"Bags\" before"), "and chat says what it was")
	eq(ns.db.mouseButtonSet, nil, "1.3.0's own note is cleared out of the saved settings")
end)

test("news that 1.3.0 had not said yet is still said", function()
	M.gamepadUI = true
	Load({ introShown = true, mouseButtonSet = true, mouseNews = "given" }) -- 1.3.0 gave Y the job with the Gamepad UI on
	eq(Printed("New:"), false, "not while Gamepad Unlocked is idle")
	M.gamepadUI = false
	M.Fire("ADDON_LOADED", "GamepadUnlocked")
	M.Fire("PLAYER_LOGIN")
	truthy(Printed("New: Y is now the mouse button.*To give Y another job, click it on the bar%."), "said once Gamepad Unlocked is in use")
end)

test("a setup from before 1.3 that has the mouse button on another button is left alone", function()
	local roles = { unpack(OLD_ROLES) }
	roles[5] = "cmd:GAMEPADUNLOCKED_TOGGLECURSOR"
	Load(OldSetup({ roles = roles }))
	eq(ns.db.roles[6], "pass", "Y untouched")
	eq(ns.Mouse:GetBarButtonName(), "X", "the player's own choice stands")
	eq(Printed("New:"), false, "nothing to say")
end)

test("a setup from before 1.3 on a client with no stick pointer is told nothing about mouse mode", function()
	SetGamePadCursorControl, IsGamePadCursorControlEnabled = nil, nil
	Load(OldSetup())
	eq(Printed("New:"), false, "there is no mouse mode to announce")
	eq(Binding("PAD4"), nil, "and Y is still the player's own")
end)

test("a player who took the mouse button off the bar is left without one, and status says so", function()
	Load(NoMouseButton())
	eq(ns.db.roles[6], "pass", "untouched")
	eq(Binding("PAD4"), nil, "Y unbound by us")
	eq(ns.Mouse:GetBarButtonName(), nil, "so no button brings the pointer out")
	truthy(Problem("No button brings the mouse pointer out"), "which status points out")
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

test("in a fight the mouse button still brings the pointer out and rebinds the clicks", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("scroll off") -- the triggers stay triggers with the pointer out: this is about the clicks
	ns.Options.Bind("PADPADDLE1", ns.Bindings.RELEASE_COMMAND)
	M.EnterCombat()
	M.Tap("PADDUP")
	M.Tap("PAD4")
	eq(M.PointerVisible(), true, "pointer out")
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "left click bound by the secure button")
	M.Advance(0.1)
	M.KeyDown("PADRTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 2, "RT still selects its set while the cursor is out")
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "and the clicks survive a set change")
	M.KeyUp("PADRTRIGGER")
	M.Tap("PADPADDLE1")
	eq(M.PointerVisible(), true, "a trigger does not send the pointer away")
	M.Tap("PAD4")
	eq(M.cursorControl, false, "pointer away")
	eq(Binding("PADLSTICK"), nil, "clicks handed back")
	M.LeaveCombat()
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

test("the mouse button on the bar is lit while the pointer is out, whoever brought it out", function()
	Load()
	local lit = ns.Buttons.role[6].fc.lit
	eq(lit:GetAlpha(), 0, "dark while the pointer is away")
	M.Tap("PAD4")
	M.Advance(0.02)
	eq(lit:GetAlpha(), 1, "lit")
	M.GameHidesPointer()
	M.Advance(0.02)
	eq(lit:GetAlpha(), 0, "dark again")
	M.GameShowsPointer()
	M.Advance(0.02)
	eq(lit:GetAlpha(), 1, "lit when the game brings it out")
	ns.db.roles[6] = "cmd:JUMP"
	ns.RequestRefresh()
	eq(lit:GetAlpha(), 0, "a button that is no longer the mouse button is not lit")
end)

test("the first time the pointer comes out chat explains the clicks, and only that once", function()
	Load()
	M.Tap("PAD4")
	M.Advance(0.02)
	truthy(Printed("Mouse pointer out%. The right stick moves it; Left stick click is the left click and Right stick click is the right click%. Press Y again to put it away; jumping puts it away too"), "explained")
	local lines = #M.printed
	M.Tap("PAD4")
	M.Advance(0.02)
	M.Tap("PAD4")
	M.Advance(0.02)
	eq(#M.printed, lines, "not again")
	eq(ns.db.mouseHintShown, true, "and that is remembered between sessions")
end)

test("the click buttons can be changed and swapped, and a trigger is refused", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("click left padlshoulder")
	eq(M.cvars.GamePadCursorLeftClick, "PADLSHOULDER", "left click on the left bumper")
	eq(M.cvars.GamePadEmulateCtrl, "none", "which therefore stops standing in for Ctrl")
	truthy(Printed("Mouse clicks: LB is the left click and Right stick click is the right click"), "confirmed in words")
	SlashCmdList.GAMEPADUNLOCKED("click right padlshoulder")
	eq(ns.db.clickRight, "PADLSHOULDER", "choosing the other click's button")
	eq(ns.db.clickLeft, "PADRSTICK", "swaps the two")
	SlashCmdList.GAMEPADUNLOCKED("click left padrtrigger")
	eq(ns.db.clickLeft, "PADRSTICK", "a trigger is refused")
	truthy(Printed("RT is a trigger, so it cannot also be a mouse click"), "with the reason")
	SlashCmdList.GAMEPADUNLOCKED("click left game")
	eq(M.cvars.GamePadCursorLeftClick, "PADRTRIGGER", "'game' gives that click back to the game")
	SlashCmdList.GAMEPADUNLOCKED("off")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "and switching off puts the Ctrl stand-in back")
end)

test("Y can be the left click instead: it clicks while the pointer is out and is a slot key otherwise", function()
	Load(NoMouseButton({ clickLeft = "PAD4" }))
	ns.Options.Bind("PADPADDLE1", ns.Bindings.RELEASE_COMMAND)
	eq(M.cvars.GamePadCursorLeftClick, "PAD4", "the game is told")
	SlashCmdList.GAMEPADUNLOCKED("mouse")
	M.Advance(0.02)
	eq(Binding("PAD4"), "cmd:CAMERAORSELECTORMOVE", "Y is the left mouse button while the pointer is out")
	M.KeyDown("PADLTRIGGER")
	eq(Binding("PAD4"), "cmd:CAMERAORSELECTORMOVE", "with a trigger held too")
	M.KeyUp("PADLTRIGGER")
	M.Tap("PADPADDLE1")
	SlashCmdList.GAMEPADUNLOCKED("mouse")
	M.Advance(0.02)
	eq(Binding("PAD4"), nil, "back to the player's own binding")
	M.KeyDown("PADLTRIGGER")
	eq(Binding("PAD4"), "click:GamepadUnlockedKey1_6", "and to its slot with a trigger held")
	M.KeyUp("PADLTRIGGER")
end)

test("click settings that make no sense fall back", function()
	Load({ clickLeft = 7, clickRight = "PADRTRIGGER" })
	eq(ns.db.clickLeft, "PADLSTICK", "nonsense becomes the default")
	eq(ns.db.clickRight, "game", "a trigger is left to the game")
	eq(M.cvars.GamePadCursorRightClick, "PADRSHOULDER", "whose own setting stands")
end)

test("a button made a trigger later stops being a click button, and status says so", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("key lt padlstick")
	eq(Binding("PADLSTICK"), "click:GamepadUnlockedTrigger1", "the left stick click is the left trigger now")
	eq(M.cvars.GamePadCursorLeftClick, "PADRTRIGGER", "so the left click goes back to the game")
	truthy(Problem("PADLSTICK is a trigger, so it cannot also be the left mouse click"), "and status explains")
	M.Tap("PAD4")
	eq(Binding("PADLSTICK"), "click:GamepadUnlockedScroll1", "with the pointer out it is the wheel, as the left trigger is, and still no click button")
	eq(Binding("PADRSTICK"), "cmd:TURNORACTION", "while the right click works as before")
end)

test("two clicks saved on one button: the left keeps it", function()
	Load({ clickLeft = "PADRSTICK", clickRight = "PADRSTICK" })
	eq(ns.db.clickLeft, "PADRSTICK", "left click")
	eq(ns.db.clickRight, "game", "the right is left to the game")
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

test("a client without the stick pointer is left alone", function()
	SetGamePadCursorControl, IsGamePadCursorControlEnabled = nil, nil
	Load()
	eq(Binding("PAD4"), nil, "the mouse button is not bound to something that cannot work")
	eq(M.cvars.GamePadCursorCentering, "0", "and nothing about the pointer is changed")
	eq(ns.db.cvarApplied.GamePadCursorCentering, nil, "or even claimed")
	SlashCmdList.GAMEPADUNLOCKED("mouse")
	truthy(Printed("This client has no controller mouse pointer"), "the command says so")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Mouse pointer: this client has no controller mouse pointer"), "and so does status")
	ns.db.roles[6] = "pass"
	ns.RequestRefresh()
	eq(Problem("No button brings"), false, "without complaining that no button brings it out")
	M.Advance(1)
	eq(Binding("PADLSTICK"), nil, "no click bindings")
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

test("status and the mouse button's tooltip say which buttons click", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Mouse pointer: away%. Mouse button: Y %(PAD4%), bound right now to: CLICK GamepadUnlockedMouse:LeftButton%. Pointer speed: 100%%"), "state, button and what the button is bound to")
	truthy(Printed("Left click: PADLSTICK %(setting: PADLSTICK%), bound right now to: nothing"), "left click while away")
	truthy(Printed("The game says: stick steers the pointer: no%. Controller steers the camera: no%. Using the controller: no%. Using the mouse: no"), "what the game itself reports")
	truthy(Printed("Since login: mouse button pressed 0 times, pointer asked for 0 times, came out 0, needed a second request 0, never came 0%. Last: nothing yet"), "and what has happened so far")
	truthy(Printed("The game's own pointer settings: GamePadCursorAutoEnable = 1, GamePadCursorForTargeting = 1, GamePadCursorAutoDisableSticks = 2, GamePadCursorAutoDisableJump = 1, GamePadCursorCentering = 0, GamePadCursorCenteredEmulation = 1"), "with the settings that decide when the game brings it out and hides it")
	M.printed = {}
	M.Tap("PAD4")
	M.Advance(0.02)
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Mouse pointer: out"), "out")
	truthy(Printed("Right click: PADRSTICK %(setting: PADRSTICK%), bound right now to: TURNORACTION"), "right click while out")
	truthy(Printed("The game says: stick steers the pointer: yes%. Controller steers the camera: no%. Using the controller: yes"), "the game's side of it")
	truthy(Printed("mouse button pressed 1 times, pointer asked for 1 times, came out 1, needed a second request 0, never came 0%. Last: came out"), "and the count")
	M.Tap("PAD4")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Last: put away"), "putting it away is the last thing that happened")
	local role = ns.Buttons.role[6]
	role:GetScript("OnEnter")(role)
	eq(GameTooltip.lines[2], "Mouse pointer on / off", "what the button does")
	truthy(GameTooltip.lines[3]:find("Press it to bring the mouse pointer out, and again to put it away%. The right stick moves the pointer; Left stick click is the left click and Right stick click is the right click"), "and which buttons click")
end)

test("status names the mouse button's own binding when Gamepad Unlocked has none", function()
	Load(NoMouseButton())
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Mouse pointer: away%. Mouse button: none %(%-%), bound right now to: nothing"), "no button")
end)

test("status warns when the mouse button is also a click button", function()
	Load({ clickLeft = "PAD4" })
	truthy(Problem("Y is both the mouse button and a click button"), "warned")
end)

-- True when one of the texts on a settings page matches.
local function PageSays(panel, pattern)
	for _, text in ipairs(panel.__texts) do
		if (text:GetText() or ""):find(pattern) then return true end
	end
	return false
end

test("mouse mode has a page of its own that explains it and names the button that brings the pointer out", function()
	Load()
	eq(M.subcategories[1].GetID(), "Mouse mode", "a page under Gamepad Unlocked")
	local main = ns.Options.panel
	Open(main)
	truthy(PageSays(main, "^Mouse mode and other buttons$"), "the main page has its heading and its switch")
	truthy(PageSays(main, "^Change with stance$"), "and the stance choice under its name")
	local toMouse
	for _, frame in ipairs(M.all) do
		if frame:GetText() == "Clicks and speed..." then toMouse = frame end
	end
	toMouse:GetScript("OnClick")(toMouse)
	eq(M.opened[#M.opened], "Mouse mode", "and a button that leads to the page")
	local panel = ns.Options.mousePanel
	Open(panel)
	truthy(PageSays(panel, "^Left click$") and PageSays(panel, "^Right click$") and PageSays(panel, "^Pointer speed$"), "the two click buttons and the pointer speed")
	truthy(PageSays(panel, "Y brings the mouse pointer out and puts it away; jumping puts it away too%. Gamepad Unlocked binds it: there is nothing to set up%. While the pointer is out, the right stick moves it and the two buttons below click"), "the explanation")
	ns.db.roles[6] = "pass"
	ns.RequestRefresh()
	truthy(PageSays(panel, "No button brings the mouse pointer out%. Click a no%-trigger button on the bar and choose \"Mouse pointer on / off\", or give a bumper or a paddle that job under Other buttons"), "and it says so when no button does")
end)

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

test("tooltips name the button and what it does", function()
	Load()
	local empty = M.frames.GamepadUnlockedButton1_5
	empty:GetScript("OnEnter")(empty)
	eq(GameTooltip.lines[1], "LT + X", "empty slot is named")
	M.actions[189] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 189)
	eq(GameTooltip.lines[1], "action 189", "refreshes to the action")
	eq(GameTooltip.lines[2], "LT + X", "with the button name under it")
	empty:GetScript("OnLeave")(empty)

	local role = ns.Buttons.role[8]
	role:GetScript("OnEnter")(role)
	eq(GameTooltip.lines[1], "A", "role button is named")
	eq(GameTooltip.lines[2], "Jump", "and says what it does")
end)

test("labels follow the controller: PlayStation shapes and L2 / R2", function()
	M.labelStyle = "Shapes"
	Load()
	truthy(M.frames.GamepadUnlockedButton1_5.fc.glyph:GetTexture():find("Glyph%-Square$"), "square on the left face button")
	truthy(ns.Bars.deco[1].labels[1].texture:GetTexture():find("Badge%-L2$"), "L2 badge")
	eq(ns.Layout.GetButtonName(3, 8), "L2 + R2 + Cross", "button name")
end)

test("settings page buttons step through choices when there is no menu system", function()
	Load()
	local panel = ns.Options.panel
	Open(panel)
	eq(ns.db.labelStyle, "auto", "starts on auto")
	ns.db.roles[6] = "pass"
	ns.Options:OpenRoleMenu(ns.Buttons.role[6], 6)
	eq(ns.Layout.GetRole(0, 6), "cmd:INTERACTTARGET", "'pass' steps to the first command")
	eq(Binding("PAD4"), "cmd:INTERACTTARGET", "and it is bound")
end)

test("settings page buttons open a menu when the client has one", function()
	local picked
	MenuUtil = {
		CreateContextMenu = function(owner, generator)
			local root = { items = {} }
			function root:CreateRadio(text, isSelected, onSelect, data)
				self.items[#self.items + 1] = { text = text, isSelected = isSelected, onSelect = onSelect }
			end
			function root:CreateButton(text, onSelect)
				self.items[#self.items + 1] = { text = text, onSelect = onSelect }
			end
			generator(owner, root)
			picked = root
		end,
	}
	Load({ mouseStep = 2, roles = { [6] = "pass" } })
	ns.Options:OpenRoleMenu(ns.Buttons.role[6], 6)
	eq(picked.items[1].text, "Action slot", "first choice")
	eq(picked.items[2].isSelected(), true, "'My own key binding' is the current one")
	picked.items[4].onSelect()
	eq(ns.Layout.GetRole(0, 6), "cmd:JUMP", "picking sets the role")
	eq(picked.items[4].isSelected(), true, "and the menu shows it selected")
	eq(picked.items[2].isSelected(), false, "and no longer the old one")
end)

test("a button left to the player's own binding says what that binding is", function()
	M.userBindings = { PAD4 = "TARGETNEARESTENEMY" }
	Load({ mouseStep = 2, roles = { [6] = "pass" } })
	local role = ns.Buttons.role[6]
	role:GetScript("OnEnter")(role)
	eq(GameTooltip.lines[2], "Your own key binding: <TARGETNEARESTENEMY>", "names the binding")
	M.userBindings = nil
	role:GetScript("OnEnter")(role)
	truthy(GameTooltip.lines[2]:find("nothing is bound"), "says when nothing is bound")
end)

test("status reports the stance slots and agrees with the client", function()
	Load({ stanceSet = "rt" })
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("No stance or form bar is up right now"), "outside any stance")
	truthy(Printed("Stances or forms the game lists: Stealth%."), "the forms the game lists for the class")
	M.bonusbar = 3
	M.RunDrivers()
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Stance bar 3 is up%. The bar is following stance bar 3$"), "what the game says and what the secure code went by")
	truthy(Printed("Stance 3: its controller slots start at 281 %(the game says 281%)"), "the controller's stance slots")
	truthy(Printed("Stance 3: its regular action bar slots start at 97 %(the game says 97%)"), "and the regular bar's")
	eq(Printed("these differ"), false, "no mismatch")
	truthy(Printed("Page 1 of 3 %(pages: on, page selector: shown%)%. Class: ROGUE%. Changes with your stance or form %(setting: rt%): RT set, on page 1"), "names what changes, and where")
end)

test("status says which form the character is in, and flags a bar the secure code did not follow", function()
	M.class = "DRUID"
	Load()
	M.ShapeshiftTo("Cat Form")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Stances or forms the game lists: Bear Form, Aquatic Form, Cat Form %(in it now%), Travel Form, Moonkin Form%."), "the list, with the one in use")
	truthy(Printed("Stance bar 1 is up%. The bar is following stance bar 1$"), "both agree")
	M.printed = {}
	M.bonusbar = 3 -- the game says another bar is up, but the macro condition was never looked at again
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Stance bar 3 is up%. The bar is following stance bar 1.*these differ, please report it"), "a stance the bar did not follow is flagged")
	M.printed = {}
	M.bonusbar = 6
	M.RunDrivers()
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Gamepad Unlocked has slots for stance bars 1 to 5 only, please report this one"), "and so is a stance bar there are no slots for")
	eq(Slots(2), "193 194 195 196 197 198 199 200", "for which the buttons keep their plain slots")
end)

test("a form with no bar of its own is listed, and changes nothing", function()
	M.class = "DRUID"
	Load()
	M.ShapeshiftTo("Travel Form")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Travel Form %(in it now%)"), "status knows the form")
	truthy(Printed("No stance or form bar is up right now"), "and that it brings no bar")
	eq(Slots(1), "185 186 187 188 189 190 191 192", "the buttons stay as they are")
end)

test("status says so when the game keeps a stance's slots somewhere else", function()
	Load()
	M.bonusbar = 2
	C_ActionBar.GetBonusBarIndex = function() return 9 end -- a client that pages differently
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Stance 2: its regular action bar slots start at 85 %(the game says 97%).*these differ, please report it"), "flagged")
	eq(Printed("controller slots start at 273 %(the game says 273%).*these differ"), false, "the line that agrees is not")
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

test("a command typed by hand still gets a name and an icon", function()
	Load({ roles = { "action", "action", "action", "action", "cmd:TOGGLESHEATH" } })
	eq(Binding("PAD3"), "cmd:TOGGLESHEATH", "bound")
	local role = ns.Buttons.role[5]
	truthy(role.fc.icon:GetTexture():find("Role%-Generic$"), "generic icon")
	role:GetScript("OnEnter")(role)
	eq(GameTooltip.lines[2], "<TOGGLESHEATH>", "named by the game")
end)

test("drag and drop is free when the action bars are unlocked", function()
	M.lockActionBars = false
	Load()
	M.actions[185] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 185)
	local button = M.frames.GamepadUnlockedButton1_1
	button:GetScript("OnDragStart")(button)
	eq(M.picked[1], 185, "picked up without a modifier")
	-- clicking a slot while holding something drops it there (UseAction places what is on the cursor)
	M.Click(M.frames.GamepadUnlockedButton1_2, "LeftButton", false)
	eq(M.placed[1], 186, "dropped by clicking")
	eq(Used(), "", "and nothing was cast")
end)

test("a trigger that stands in for Shift is made a plain button, other buttons are left alone", function()
	Load()
	eq(M.cvars.GamePadEmulateShift, "none", "left trigger: stand-in off")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "left bumper still Ctrl: not one of our buttons")
	eq(Problem("act as a modifier"), false, "nothing to warn about")
	M.KeyDown("PADLTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 1, "holding it selects the left set")
	M.KeyUp("PADLTRIGGER")

	-- move the left trigger onto the bumper: the two stand-ins swap
	SlashCmdList.GAMEPADUNLOCKED("key lt PADLSHOULDER")
	eq(M.cvars.GamePadEmulateShift, "PADLTRIGGER", "old trigger gets its stand-in back")
	eq(M.cvars.GamePadEmulateCtrl, "none", "new trigger loses its own")
	M.KeyDown("PADLSHOULDER")
	eq(ns.Bindings:GetActiveSet(), 1, "the bumper now selects the left set")
	M.KeyUp("PADLSHOULDER")

	-- and if something sets it again behind our back, status says so
	M.cvars.GamePadEmulateCtrl = "PADLSHOULDER"
	truthy(Problem("GamePadEmulateCtrl"), "warns")
	eq(M.KeyDown("PADLSHOULDER"), "modifier", "because the press no longer arrives")
end)

test("the first login explains itself once", function()
	Load()
	truthy(Printed("Press a trigger"), "hint shown")
	truthy(Printed("Y brings out a mouse pointer that the right stick steers; Left stick click is the left click"), "with the mouse button")
	eq(Printed("New:"), false, "and not the note meant for older setups")
	local saved = GamepadUnlockedCharacterDB
	M.printed = {}
	ns.db.roles[6] = "pass" -- a player who took the mouse button off the bar knows it is there
	M.Fire("ADDON_LOADED", "GamepadUnlocked")
	M.Fire("PLAYER_LOGIN")
	eq(Printed("Press a trigger"), false, "not repeated")
	eq(Printed("mouse pointer"), false, "none of it")
	eq(Printed("New:"), false, "and no note meant for setups from before 1.3")
	eq(saved.roles[6], "pass", "and the button they took off the bar stays off")
	eq(saved.introShown, true, "remembered")
end)

test("what is new is not announced while the Gamepad UI is on, and is kept for the login after it", function()
	M.gamepadUI = true
	M.class = "DRUID"
	Load(OldSetup())
	eq(Printed("New:"), false, "the Gamepad UI line is all there is")
	eq(Printed("Druid"), false, "nothing about forms either")
	eq(ns.db.roles[6], "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "the button is ready for when Gamepad Unlocked is used again")
	M.gamepadUI = false
	M.printed = {}
	M.Fire("ADDON_LOADED", "GamepadUnlocked")
	M.Fire("PLAYER_LOGIN")
	truthy(Printed("New: Y is now the mouse button"), "said at the first login with Gamepad Unlocked in use")
	truthy(Printed("Druid: RT set, LT set and the D%-pad"), "with the Druid note")
	M.printed = {}
	M.Fire("ADDON_LOADED", "GamepadUnlocked")
	M.Fire("PLAYER_LOGIN")
	eq(#M.printed, 0, "and not after that")
end)

test("what is new is not announced while Gamepad Unlocked is switched off", function()
	M.class = "DRUID"
	Load(OldSetup({ enabled = false }))
	eq(#M.printed, 0, "nothing at all is said")
	eq(ns.db.stanceNoteShown, false, "and the Druid note is kept for when it is switched on")
	eq(ns.db.mouseNews, "pass", "as is the news about the mouse button: what Y was before")
end)

test("a saved note that makes no sense is dropped", function()
	Load({ introShown = true, mouseStep = 2, mouseNews = "everything" })
	eq(ns.db.mouseNews, nil, "dropped")
	eq(Printed("New:"), false, "and nothing is said")
end)

test("a saved step that makes no sense is taken as not done", function()
	Load(OldSetup({ mouseStep = "done" }))
	eq(ns.db.mouseStep, 2, "worked out afresh")
	eq(ns.db.roles[6], "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "and Y is given the job")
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

test("a setup that was never logged into gets the mouse button without the note for older setups", function()
	Load({ roles = { unpack(OLD_ROLES) } }) -- saved by 1.1 while the Gamepad UI was on: never introduced
	eq(ns.db.roles[6], "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "Y is the mouse button")
	truthy(Printed("Press a trigger"), "the first-login lines")
	truthy(Printed("Y brings out a mouse pointer"), "which cover the mouse button")
	eq(Printed("New:"), false, "so the note is not needed")
	M.printed = {}
	M.Fire("ADDON_LOADED", "GamepadUnlocked")
	M.Fire("PLAYER_LOGIN")
	eq(Printed("New:"), false, "at the next login either")
end)

test("the game refusing a call is kept for status, with which call it was", function()
	Load()
	M.Fire("ADDON_ACTION_BLOCKED", "SomeOtherAddon", "CastSpellByName()")
	eq(#ns.GetProblems(), 0, "another addon's trouble is not ours")
	M.Fire("ADDON_ACTION_BLOCKED", "GamepadUnlocked", "SetGamePadCursorControl()")
	M.Fire("ADDON_ACTION_FORBIDDEN", "GamepadUnlocked", "SetGamePadCursorControl()")
	eq(#ns.GetProblems(), 1, "ours is kept")
	eq(ns.GetProblems()[1].count, 2, "and counted")
	truthy(Printed("Something went wrong inside Gamepad Unlocked"), "said in chat the first time")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("2 time%(s%): The game refused to let Gamepad Unlocked call SetGamePadCursorControl%(%)"), "and status names the call")
	eq(#M.luaErrors, 0, "it is not a Lua error, so nothing goes to the error handler")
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
	Fill(185, { texture = "icon", spell = 5001 })
	Fill(186, { texture = "icon", spell = 5002 })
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
	Fill(185, { texture = "icon", spell = 5001 })
	eq(Glowing(button), true, "glows as soon as it is there")
	Fill(185, { texture = "icon", spell = 5002 })
	eq(Glowing(button), false, "another spell in the slot does not")
	Fill(185, { texture = "icon", spell = 5001 })
	eq(Glowing(button), true, "back again")
	Fill(185, nil)
	eq(Glowing(button), false, "an empty slot is dark")
end)

test("a macro that casts the spell glows, and an item never does", function()
	Load()
	Fill(185, { texture = "icon", macro = 4, macroSpell = 5001 })
	Fill(186, { texture = "icon", item = 5001 })
	Fill(187, { texture = "icon", macro = 5001 })
	M.Proc(5001, true)
	eq(Glowing(M.frames.GamepadUnlockedButton1_1), true, "the macro's spell")
	eq(Glowing(M.frames.GamepadUnlockedButton1_2), false, "an item that happens to have the spell's number")
	eq(Glowing(M.frames.GamepadUnlockedButton1_3), false, "nor a macro that happens to")
end)

test("the glow can be switched off, and status says what is glowing", function()
	Load()
	Fill(185, { texture = "icon", spell = 5001 })
	M.Proc(5001, true)
	local button = M.frames.GamepadUnlockedButton1_1
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Proc glow: yes %(the game's proc signal is there: yes%)%. Glowing right now: LT %+ D%-pad Left"), "status names the button")
	SlashCmdList.GAMEPADUNLOCKED("glow off")
	eq(ns.db.procGlow, false, "saved")
	eq(Glowing(button), false, "dark")
	M.Proc(5001, false)
	M.Proc(5001, true)
	eq(Glowing(button), false, "and it stays dark")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Proc glow: no .*Glowing right now: nothing"), "status says so")
	SlashCmdList.GAMEPADUNLOCKED("glow on")
	eq(Glowing(button), true, "switched on again, it picks up the proc that is still running")
end)

test("on a client that seals what is in a slot, nothing glows in a fight and nothing fails", function()
	M.sealActionInfo = true
	Load()
	Fill(185, { texture = "icon", spell = 5001 })
	local button = M.frames.GamepadUnlockedButton1_1
	M.EnterCombat()
	M.Fire("ACTIONBAR_SLOT_CHANGED", 185)
	M.Proc(5001, true)
	eq(Glowing(button), false, "the spell cannot be read, so it is not asked about")
	M.LeaveCombat()
	M.Fire("ACTIONBAR_SLOT_CHANGED", 185)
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
	Reactive(185, "Overpower", 7384)
	Reactive(186, "Eviscerate", 2098) -- unusable without combo points, but not one of these
	local button, finisher = M.frames.GamepadUnlockedButton1_1, M.frames.GamepadUnlockedButton1_2
	eq(Glowing(button), false, "dark while it cannot be used")
	M.EnterCombat()
	ComeFree(185)
	eq(Glowing(button), true, "glows when the target dodges and it comes free")
	ComeFree(186)
	eq(Glowing(finisher), false, "an ordinary ability becoming usable does not")
	TakenBack(185)
	eq(Glowing(button), false, "and stops when the moment has passed")
	ComeFree(185)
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
	Reactive(185, "Overpower", 7384)
	local button = M.frames.GamepadUnlockedButton1_1
	M.actions[185].noMana = true -- free, but not enough rage: the game reports that instead
	M.Fire("ACTIONBAR_UPDATE_USABLE")
	eq(Glowing(button), false, "not while it still cannot be pressed")
	ComeFree(185)
	eq(Glowing(button), true, "as soon as it can")
	M.Advance(15)
	M.actions[185].usable, M.actions[185].noMana = false, true
	M.Fire("ACTIONBAR_UPDATE_USABLE")
	eq(Glowing(button), false, "dark again when the rage is spent")
	ComeFree(185)
	eq(Glowing(button), true, "and back while the moment lasts")
	M.Advance(5.5)
	eq(Glowing(button), false, "which is counted from when it came free, not from when the rage came back")
end)

test("the glow of an ability that came free ends by itself after twenty seconds", function()
	Load()
	Reactive(185, "Victory Rush", 34428)
	local button = M.frames.GamepadUnlockedButton1_1
	ComeFree(185)
	eq(Glowing(button), true, "glowing")
	M.Advance(19)
	eq(Glowing(button), true, "still, a second before")
	M.Advance(1.1)
	eq(Glowing(button), false, "and over, though the game never said so")
	M.Fire("ACTIONBAR_UPDATE_USABLE")
	eq(Glowing(button), false, "and it stays over while the ability stays usable")
	TakenBack(185)
	ComeFree(185)
	eq(Glowing(button), true, "until it comes free afresh")
end)

test("a redraw in the middle of the moment does not end the glow, another spell in the slot does", function()
	Load()
	Reactive(185, "Riposte", 14251)
	local button = M.frames.GamepadUnlockedButton1_1
	ComeFree(185)
	M.Fire("SPELL_UPDATE_ICON")
	M.Fire("ACTIONBAR_SLOT_CHANGED", 0)
	eq(Glowing(button), true, "still glowing after everything was redrawn")
	Fill(185, { texture = "icon", spell = 5002 })
	eq(Glowing(button), false, "a different spell starts from nothing")
	M.spellNames[14251] = "Riposte"
	Fill(185, { texture = "icon", spell = 14251 })
	eq(Glowing(button), false, "and so does the same one, put back while usable")
end)

test("an ability that is always usable from stealth glows only when it comes free outside it", function()
	Load()
	Reactive(185, "Ambush", 8676)
	local button = M.frames.GamepadUnlockedButton1_1
	M.stealthed = true
	ComeFree(185)
	eq(Glowing(button), false, "usable because of stealth: nothing to point out")
	M.stealthed = false
	TakenBack(185)
	ComeFree(185)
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

test("a spell on the bar moves up when a new rank of it is learned", function()
	Mage()
	eq(#M.printed, 2, "nothing to say about ranks at login: only the first-login lines")
	M.Learn(102, "Fireball")
	eq(SpellIn(185), 101, "not on the spot: on the next frame")
	M.Advance(0.02)
	eq(SpellIn(185), 102, "the slot holds the new rank")
	eq(SpellIn(186), 201, "another spell is not touched")
	eq(M.cursor, nil, "and the old rank is not left on the cursor")
	truthy(Printed("Moved up to the newest rank on your bar: Fireball%."), "chat says so")
	eq(Printed("The game does not keep"), false, "without the explanation meant for the first time")
	eq(ns.Buttons:GetSlot(1, 1), 185, "the button still shows its slot")
	eq(M.frames.GamepadUnlockedButton1_1.fc.spell, 102, "and has drawn what is in it now")
	M.Learn(103, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 103, "and again for the rank after that")
end)

test("a slot whose spell the game changed without announcing the slot is redrawn when the spell book changes", function()
	Mage()
	local button = M.frames.GamepadUnlockedButton1_1
	eq(button.fc.spell, 101, "drawn as rank 1")
	M.actions[185] = { texture = "icon two", spell = 102 } -- the game moved it up itself, and said nothing about the slot
	M.book = { { spell = 101, name = "Fireball", low = true }, { spell = 102, name = "Fireball" }, { spell = 201, name = "Frost Nova" } }
	M.Fire("SPELLS_CHANGED")
	eq(button.fc.spell, 102, "the button knows what it holds now")
	eq(button.fc.icon:GetTexture(), "icon two", "and shows it")
	M.actions[185] = { texture = "icon three", spell = 103 }
	M.Fire("LEARNED_SPELL_IN_SKILL_LINE", 103, 1, false)
	eq(button.fc.icon:GetTexture(), "icon three", "the other event for a learned spell does the same")
end)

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

test("what one character's slots held says nothing about another character's", function()
	M.book = { { spell = 101, name = "Fireball", low = true }, { spell = 102, name = "Fireball" } }
	M.actions[185] = { texture = "icon", spell = 101 }
	Load({ ranks = { ["Player-1-0000BEEF"] = { [185] = 55 } } })
	M.Advance(0.02)
	eq(SpellIn(185), 102, "a character seen for the first time gets its lower ranks moved up")
	eq(ns.db.ranks["Player-1-0000BEEF"][185], 55, "and the other character's record is untouched")
	eq(ns.db.ranks[M.guid][185], 102, "next to its own")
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

test("a saved record of ranks that makes no sense is dropped", function()
	Load({ ranks = { broken = 5, ["Player-1-0000BEEF"] = { [185] = 101 } } })
	eq(ns.db.ranks.broken, nil, "dropped")
	eq(ns.db.ranks["Player-1-0000BEEF"][185], 101, "a real one is kept")
end)

test("the settings page has the two spell options", function()
	Load()
	local panel = ns.Options.panel
	Open(panel)
	local found = {}
	for _, frame in ipairs(M.all) do
		if frame.Text and frame.Text:GetText() then found[frame.Text:GetText()] = frame end
	end
	truthy(found["Glow when a spell procs"], "the glow")
	truthy(found["Keep spells at their newest rank"], "and the ranks")
	eq(found["Glow when a spell procs"]:GetChecked(), true, "both ticked to begin with")
	found["Keep spells at their newest rank"]:SetChecked(false)
	found["Keep spells at their newest rank"]:GetScript("OnClick")(found["Keep spells at their newest rank"])
	eq(ns.db.keepRanks, false, "unticking saves it")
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

test("the arrows in the middle of the bar turn the page, round and round", function()
	Load()
	local next, prev = M.frames.GamepadUnlockedPageNext, M.frames.GamepadUnlockedPagePrev
	truthy(next:IsVisible() and prev:IsVisible(), "both arrows are on the bar")
	truthy(ns.Bars.pager:IsVisible(), "and the number between them")
	eq(PageNumber(), 1, "which is the page being shown")
	ShowsPage(1, "to begin with")
	M.MouseClick(next)
	ShowsPage(2, "one click on")
	eq(ns.Bars.pager.number:GetText(), "2", "the number follows, as text for the font string")
	eq(ns.db.page, 2, "and the page is remembered")
	for set = 0, 3 do eq(KeySlots(set), PAGE[2][set], "the keys cast what the pictures show, set " .. set) end
	M.MouseClick(next)
	ShowsPage(3, "two clicks on")
	M.MouseClick(next)
	ShowsPage(1, "after the last page comes the first")
	M.MouseClick(prev)
	ShowsPage(3, "and before the first the last")
	M.MouseClick(prev)
	ShowsPage(2, "back one more")
	eq(ns.db.page, 2, "remembered again")
	eq(#M.luaErrors, 0, "nothing went wrong on the way")
end)

test("a click turns one page, on the way down", function()
	Load()
	local next = M.frames.GamepadUnlockedPageNext
	M.Click(next, "LeftButton", true)
	eq(ns.db.page, 2, "at once, on the press")
	M.Click(next, "LeftButton", false)
	eq(ns.db.page, 2, "the release does nothing more")
end)

test("a button bound to a page arrow turns the page in the middle of a fight", function()
	M.userBindings = { PADRSHOULDER = "CLICK GamepadUnlockedPageNext:LeftButton", PADLSHOULDER = "CLICK GamepadUnlockedPagePrev:LeftButton" }
	Load()
	M.actions[214] = { texture = "page two" }
	M.EnterCombat()
	M.Tap("PADRSHOULDER")
	ShowsPage(2, "in combat")
	eq(PageNumber(), 2, "the number too")
	eq(M.frames.GamepadUnlockedButton1_2.fc.icon:GetTexture(), "page two", "the buttons draw the new page's actions at once")
	M.KeyDown("PADLTRIGGER")
	M.Tap("PADDUP")
	M.KeyUp("PADLTRIGGER")
	eq(Used(), "214", "and a key casts from the page being shown")
	M.Tap("PADLSHOULDER")
	M.Tap("PADLSHOULDER")
	ShowsPage(3, "back past the first page to the last")
	eq(ns.db.page, 3, "remembered, though it was a fight")
	M.LeaveCombat()
	eq(#M.luaErrors, 0, "no protected call was refused")
end)

test("the page shown at logout is the page shown at the next login", function()
	Load({ page = 3 })
	ShowsPage(3, "saved page")
	eq(PageNumber(), 3, "the number")
	eq(M.frames.GamepadUnlockedHeader:GetAttribute("fc-page"), 3, "the secure header starts from it")
end)

test("the settings page and /gpu page turn the page as well, and follow the arrows", function()
	Load()
	Open(ns.Options.panel)
	local button
	for _, frame in ipairs(M.all) do
		if frame:GetText() == "Page 1" then button = frame end
	end
	truthy(button, "the page choice on the settings page")
	SlashCmdList.GAMEPADUNLOCKED("page 3")
	ShowsPage(3, "/gpu page 3")
	eq(button:GetText(), "Page 3", "the settings page shows it")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(button:GetText(), "Page 1", "and follows the arrows while it is open")
	button:GetScript("OnClick")(button)
	ShowsPage(2, "its own button steps on")
	SlashCmdList.GAMEPADUNLOCKED("page 4")
	eq(ns.db.page, 2, "there is no page 4")
end)

test("turned in a fight from the settings, the page waits; the arrows do not have to", function()
	Load()
	M.EnterCombat()
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("page 2")
	truthy(Printed("In combat"), "ordinary code may not touch the buttons in a fight, and says so")
	ShowsPage(1, "still page 1")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	ShowsPage(3, "the arrows are secure code")
	M.LeaveCombat()
	ShowsPage(3, "and what they chose stands when the fight ends: the page asked for earlier is not forced on top")
end)

test("with the regular action bars as the slots there is one page, and no arrows", function()
	Load({ slotSource = "bars", page = 2 })
	eq(ns.Layout.GetPageCount(), 1, "one page")
	eq(M.frames.GamepadUnlockedPageNext:IsShown(), false, "no arrow up")
	eq(M.frames.GamepadUnlockedPagePrev:IsShown(), false, "no arrow down")
	eq(ns.Bars.pager:IsShown(), false, "no number")
	eq(Slots(1), "61 62 63 64 65 66 67 68", "the bars' own slots")
	M.userBindings = { PADRSHOULDER = "CLICK GamepadUnlockedPageNext:LeftButton" }
	M.Tap("PADRSHOULDER")
	eq(Slots(1), "61 62 63 64 65 66 67 68", "a button bound to an arrow does nothing")
	eq(ns.db.page, 2, "and the page saved for the controller's slots is kept")
	SlashCmdList.GAMEPADUNLOCKED("slots gamepad")
	ShowsPage(2, "it is back when they are")
	truthy(M.frames.GamepadUnlockedPageNext:IsShown(), "with the arrows")
end)

test("switched off, a button bound to a page arrow does nothing", function()
	M.userBindings = { PADRSHOULDER = "CLICK GamepadUnlockedPageNext:LeftButton" }
	Load()
	SlashCmdList.GAMEPADUNLOCKED("off")
	M.Tap("PADRSHOULDER")
	eq(ns.db.page, 1, "the page is not turned behind the player's back")
	SlashCmdList.GAMEPADUNLOCKED("on")
	M.Tap("PADRSHOULDER")
	ShowsPage(2, "on again, it works again")
end)

test("a face button made a slot has a slot of its own on every page, shared with no other button", function()
	Load({ roles = { "action", "action", "action", "action", "action", "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "action", "cmd:JUMP" }, mouseStep = 2 })
	local borrowed = { "13 - 15 -", "17 - 19 -", "21 - 23 -" } -- the main action bar's second page, four to a page
	for page = 1, 3 do
		eq(Slots(0), PAGE[page][0]:sub(1, 15) .. " " .. borrowed[page], "page " .. page .. ": the D-pad is the page's own, and so are the face slots")
		local seen = {}
		for set = 0, 3 do
			for index = 1, 8 do
				local slot = ns.Buttons:GetSlot(set, index)
				if slot then
					eq(seen[slot], nil, ("page %d shows slot %d once"):format(page, slot))
					seen[slot] = true
				end
			end
		end
		M.MouseClick(M.frames.GamepadUnlockedPageNext)
	end
end)

test("turning the page keeps the range checks in step: one for each slot on show, none left behind", function()
	Load()
	local function Check(what)
		local shown = {}
		for set = 0, 3 do
			for index = 1, 8 do
				local slot = ns.Buttons:GetSlot(set, index)
				if slot then shown[slot] = (shown[slot] or 0) + 1 end
			end
		end
		for slot, count in pairs(M.rangeRefs) do
			eq(count, shown[slot] or 0, ("%s: range checks asked for slot %d"):format(what, slot))
		end
		for slot, count in pairs(shown) do
			eq(M.rangeRefs[slot], count, ("%s: slot %d is on show and watched"):format(what, slot))
		end
	end
	Check("at login")
	for turn = 1, 7 do
		M.MouseClick(turn % 3 == 0 and M.frames.GamepadUnlockedPagePrev or M.frames.GamepadUnlockedPageNext)
		Check("after turn " .. turn)
	end
	SlashCmdList.GAMEPADUNLOCKED("off")
	for slot, count in pairs(M.rangeRefs) do eq(count, 0, "switched off, nothing is watched: slot " .. slot) end
end)

test("a cooldown and a proc on another page show the moment that page is turned to", function()
	Load()
	M.actions[213] = { texture = "frost", spell = 116, cooldown = { M.now, 8 } }
	M.spellNames[116] = "Frostbolt"
	M.overlayed[116] = true
	local button = M.frames.GamepadUnlockedButton1_1
	eq(button.fc.cooldown.__cooldown, nil, "nothing on page 1")
	M.EnterCombat()
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	truthy(button.fc.cooldown.__cooldown, "the sweep is there on page 2")
	eq(button.fc.proc:GetAlpha(), 1, "and the glow")
	M.MouseClick(M.frames.GamepadUnlockedPagePrev)
	eq(button.fc.cooldown.__cooldown, nil, "gone again on page 1")
	eq(button.fc.proc:GetAlpha(), 0, "with the glow")
	M.LeaveCombat()
end)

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

test("the arrows say what they do and which button does it", function()
	Load()
	local next = M.frames.GamepadUnlockedPageNext
	next:GetScript("OnEnter")(next)
	eq(GameTooltip.lines[1], "Next page", "title")
	truthy(GameTooltip.lines[2]:find("Page 1 of 3"), "where the bar is")
	truthy(GameTooltip.lines[3]:find("No button does this yet.*Other buttons"), "and where to give it a button")
	M.userBindings = { PADRSHOULDER = "CLICK GamepadUnlockedPageNext:LeftButton" }
	next:GetScript("OnEnter")(next)
	truthy(GameTooltip.lines[3]:find("^RB does this"), "or the button that has the job, by the name printed on it")
	local prev = M.frames.GamepadUnlockedPagePrev
	prev:GetScript("OnEnter")(prev)
	eq(GameTooltip.lines[1], "Previous page", "the other arrow")
	prev:GetScript("OnLeave")(prev)
	eq(GameTooltip.owner, nil, "tooltip put away")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Page buttons: next page is on PADRSHOULDER, previous page on no button"), "status lists them too")
end)

---------------------------------------------------------------------------
-- Stances and forms, with pages
---------------------------------------------------------------------------
test("a stance changes the buttons on its own page only; the other pages are the same in every stance", function()
	Load()
	M.EnterCombat()
	M.ShapeshiftTo("Stealth")
	eq(Slots(2), "265 266 267 268 269 270 271 272", "page 1, in stealth: the right set changes")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	ShowsPage(2, "page 2 in stealth is page 2")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	ShowsPage(3, "page 3 in stealth is page 3")
	M.ShapeshiftTo(nil)
	ShowsPage(3, "and out of it")
	M.ShapeshiftTo("Stealth")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Slots(2), "265 266 267 268 269 270 271 272", "back on page 1, the stance set is there again")
	eq(KeySlots(2), "265 266 267 268 269 270 271 272", "for the keys as well")
	M.LeaveCombat()
end)

test("the stance page is the one the Gamepad options put the stance bar on", function()
	M.cvars.GamepadStanceBarOverride = "6" -- page 2, left bar
	Load()
	eq(ns.Layout.GetStancePage(), 2, "page 2")
	M.ShapeshiftTo("Stealth")
	ShowsPage(1, "page 1 is left alone")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Slots(1), "265 266 267 268 269 270 271 272", "on page 2 the left set changes")
	eq(Slots(2), PAGE[2][2], "and the right set does not")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Changes with your stance or form %(setting: auto%): LT set, on page 2"), "status says where")
	M.cvars.GamepadStanceBarOverride = "9" -- page 3, top bar: no set there can change
	ns.RequestRefresh()
	eq(Slots(1), PAGE[2][1], "a stance bar on the top bar means nothing changes")
	SlashCmdList.GAMEPADUNLOCKED("stance rt")
	eq(ns.Layout.GetStancePage(), 3, "a set picked by hand changes on the page the option names")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Slots(2), "265 266 267 268 269 270 271 272", "there it is")
end)

test("a Druid's pages: the first follows the form, the other two never do", function()
	M.class = "DRUID"
	Load()
	M.EnterCombat()
	M.ShapeshiftTo("Cat Form")
	eq(Slots(2), "265 266 267 268 269 270 271 272", "page 1 in Cat: right set")
	eq(Slots(1), "73 74 75 76 77 78 79 80", "left set")
	eq(Slots(0), "81 82 83 84 - - - -", "D-pad")
	eq(Slots(3), PAGE[1][3], "the both-triggers set stays")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	ShowsPage(2, "page 2 in Cat")
	M.ShapeshiftTo("Bear Form")
	ShowsPage(2, "page 2 in Bear")
	M.MouseClick(M.frames.GamepadUnlockedPagePrev)
	eq(Slots(2), "281 282 283 284 285 286 287 288", "page 1 in Bear: right set")
	eq(Slots(1), "97 98 99 100 101 102 103 104", "left set")
	eq(Slots(0), "105 106 107 108 - - - -", "D-pad")
	M.ShapeshiftTo("Travel Form")
	ShowsPage(1, "Travel form has no bar of its own: the caster's buttons")
	M.ShapeshiftTo("Moonkin Form")
	eq(Slots(1), "109 110 111 112 113 114 115 116", "Moonkin has")
	M.ShapeshiftTo(nil)
	ShowsPage(1, "caster again")
	M.LeaveCombat()
	eq(#M.luaErrors, 0, "all of it in a fight, with nothing refused")
end)

test("a Druid who logs in in a form sees that form's buttons from the start", function()
	M.class = "DRUID"
	M.form, M.bonusbar = 3, 1 -- Cat
	Load()
	eq(Slots(2), "265 266 267 268 269 270 271 272", "right set")
	eq(Slots(1), "73 74 75 76 77 78 79 80", "left set")
	eq(KeySlots(1), "73 74 75 76 77 78 79 80", "and the keys with them, before anything else has happened")
	M.Tap("PADDLEFT")
	eq(Used(), "81", "the D-pad casts the form's slot")
end)

test("what is dropped on a button in a form stays in that form", function()
	M.class = "DRUID"
	M.lockActionBars = false
	Load()
	M.ShapeshiftTo("Cat Form")
	local button = M.frames.GamepadUnlockedButton1_1
	M.SetCursor({ kind = "spell", spell = 1082 })
	button:GetScript("OnReceiveDrag")(button)
	eq(M.placed[#M.placed], 73, "dropped into the Cat slot the button shows")
	eq(button.fc.icon:GetTexture(), "spell 1082", "and drawn there")
	M.ShapeshiftTo("Bear Form")
	eq(button.fc.hasAction, false, "not there in Bear")
	M.ShapeshiftTo(nil)
	eq(button.fc.hasAction, false, "nor as a caster")
	M.ShapeshiftTo("Cat Form")
	eq(button.fc.icon:GetTexture(), "spell 1082", "there again in Cat")
end)

test("a shapeshift dropped on a button that changes with the form is pointed out, once for the character", function()
	M.class = "DRUID"
	Load()
	M.printed = {}
	M.actions[193] = { texture = "cat", spell = 768 } -- Cat Form on RT + D-pad Left, as a caster
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	truthy(Printed("Cat Form is on RT %+ D%-pad Left, a button that changes with your stance or form"), "said when it happens")
	truthy(Printed("It shows there in every one of them, until you put something else on that button while you are in one"), "with how that works")
	truthy(Printed("A button can also be given a stance for good: click a no%-trigger button on the bar, or see Other buttons"), "and where a stance can have a button of its own")
	M.printed = {}
	M.actions[194] = { texture = "bear", spell = 5487 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 194)
	eq(#M.printed, 0, "and not again for that character")
	M.guid = "Player-1-00000002"
	M.Fire("ACTIONBAR_SLOT_CHANGED", 194)
	truthy(Printed("Bear Form is on RT %+ D%-pad Up"), "another character is told in turn")
end)

test("a shapeshift where it is safe, or an ordinary spell where it is not, is not pointed out", function()
	M.class = "DRUID"
	Load()
	M.printed = {}
	M.actions[201] = { texture = "cat", spell = 768 } -- on the both-triggers set
	M.Fire("ACTIONBAR_SLOT_CHANGED", 201)
	M.actions[193] = { texture = "wrath", spell = 5176 } -- not a form, on a button that changes
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	M.actions[221] = { texture = "cat", spell = 768 } -- on page 2, which no form changes
	M.Fire("ACTIONBAR_SLOT_CHANGED", 221)
	eq(#M.printed, 0, "nothing said")
	eq(next(ns.db.formNotes), nil, "and nothing used up")
end)

test("a class with no stances is told nothing about shapeshifts, and a broken record of it is dropped", function()
	M.class = "MAGE"
	Load({ stanceSet = "all", formNotes = { ["Player-1-00000009"] = "yes", ["Player-1-00000008"] = true } })
	eq(ns.db.formNotes["Player-1-00000009"], nil, "a saved value that makes no sense is dropped")
	eq(ns.db.formNotes["Player-1-00000008"], true, "a good one is kept")
	M.printed = {}
	M.actions[193] = { texture = "frost", spell = 116 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	eq(#M.printed, 0, "nothing said")
end)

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

test("every class, every stance setting, every page, every form: each button shows and casts the slot the rules give it", function()
	Load()
	local states = 0
	local function CheckState(variant, choice, option, what)
		local page = ns.db.page
		local expected = Expected(variant.class, choice, option, page, M.bonusbar)
		local seen = {}
		for set = 0, 3 do
			for index = 1, 8 do
				local button = M.frames[("GamepadUnlockedButton%d_%d"):format(set, index)]
				local key = M.frames[("GamepadUnlockedKey%d_%d"):format(set, index)]
				local slot = expected[set][index]
				local where = ("%s, button %d/%d"):format(what, set, index)
				eq(ns.Buttons:GetSlot(set, index), slot, where .. ": the picture")
				if slot then
					eq(key:GetAttribute("action"), slot, where .. ": the key")
					eq(button:GetAttribute("action"), slot, where .. ": the button under the mouse")
					eq(seen[slot], nil, where .. ": a slot on show twice")
					seen[slot] = true
					eq(M.rangeRefs[slot], 1, where .. ": its range is watched once")
				end
			end
		end
		for slot, count in pairs(M.rangeRefs) do
			eq(count, seen[slot] and 1 or 0, what .. ": range checks for slot " .. slot)
		end
		states = states + 1
	end
	for _, variant in ipairs(VARIANTS) do
		M.class, M.forms = variant.class, variant.forms
		local forms = M.GetForms()
		for _, choice in ipairs(ns.Layout.STANCE_CHOICES) do
			for _, option in ipairs({ 1, 2, 3, 4, 5, 6, 11, 12 }) do
				M.Shapeshift(0)
				M.cvars.GamepadStanceBarOverride = tostring(option)
				ns.db.stanceSet = choice
				ns.db.page = 1
				ns.Refresh()
				local label = ("%s, stance sets %s, Gamepad option %d"):format(variant.name, choice, option)
				-- Out of a fight and in one; every form on every page, and back out again.
				for round = 1, 2 do
					if round == 2 then M.EnterCombat() end
					for page = 1, 3 do
						for form = 0, #forms do
							M.Shapeshift(form)
							CheckState(variant, choice, option, ("%s, page %d, form %d%s"):format(label, page, form, round == 2 and ", in combat" or ""))
						end
						M.Shapeshift(0)
						CheckState(variant, choice, option, label .. ", out of every form again")
						M.MouseClick(M.frames.GamepadUnlockedPageNext)
					end
					if round == 2 then M.LeaveCombat() end
				end
			end
		end
	end
	truthy(states > 5000, "looked at a few thousand states: " .. states)
	eq(#M.luaErrors, 0, "and nothing was refused or went wrong in any of them")
end)

test("in every form a key casts exactly what its button shows, whichever trigger is held", function()
	Load()
	ns.Options.Bind("PADPADDLE1", ns.Bindings.RELEASE_COMMAND)
	for _, variant in ipairs(VARIANTS) do
		M.class, M.forms = variant.class, variant.forms
		ns.db.stanceSet = "auto"
		ns.Refresh()
		M.EnterCombat()
		for form = 0, #M.GetForms() do
			M.Shapeshift(form)
			for set = 0, 3 do
				if set == 1 or set == 3 then M.KeyDown("PADLTRIGGER") end
				if set == 2 or set == 3 then M.KeyDown("PADRTRIGGER") end
				for index = 1, 8 do
					local slot = ns.Buttons:GetSlot(set, index)
					if slot then
						M.used = {}
						M.Tap(ns.db.keys[index])
						eq(Used(), tostring(slot), ("%s, form %d, set %d, button %d"):format(variant.name, form, set, index))
					end
				end
				M.KeyUp("PADRTRIGGER")
				M.KeyUp("PADLTRIGGER")
				M.Tap("PADPADDLE1")
			end
		end
		M.Shapeshift(0)
		M.LeaveCombat()
	end
end)

test("no two forms share a button's slot, and what a form without a bar shows is what no form shows", function()
	M.class = "DRUID"
	Load()
	local function Snapshot()
		local out = {}
		for set = 0, 3 do
			for index = 1, 8 do out[#out + 1] = ns.Buttons:GetSlot(set, index) or 0 end
		end
		return out
	end
	local caster = Snapshot()
	local byBar = {}
	for index, form in ipairs(M.GetForms()) do
		M.Shapeshift(index)
		local now = Snapshot()
		if form[3] == 0 then
			for i = 1, #now do eq(now[i], caster[i], form[1] .. " has no bar: button " .. i) end
		else
			byBar[form[1]] = now
		end
	end
	for name, slots in pairs(byBar) do
		for other, otherSlots in pairs(byBar) do
			if name ~= other then
				for i = 1, #slots do
					if slots[i] ~= caster[i] then
						truthy(slots[i] ~= otherSlots[i], ("%s and %s keep button %d apart"):format(name, other, i))
					end
				end
			end
		end
		local changed = 0
		for i = 1, #slots do
			if slots[i] ~= caster[i] then changed = changed + 1 end
		end
		eq(changed, 20, name .. ": two sets of eight and the D-pad change, the other twelve do not")
	end
end)

test("switched off in a form and on again, the bar comes back in that form", function()
	M.class = "DRUID"
	Load()
	M.ShapeshiftTo("Bear Form")
	SlashCmdList.GAMEPADUNLOCKED("off")
	eq(#M.drivers, 0, "no driver is left running while it is off")
	M.ShapeshiftTo("Cat Form")
	SlashCmdList.GAMEPADUNLOCKED("on")
	eq(Slots(1), "73 74 75 76 77 78 79 80", "the form the character is in now")
	eq(KeySlots(1), "73 74 75 76 77 78 79 80", "keys too")
end)

test("one driver follows the stance for the whole bar, and none is left when nothing changes", function()
	M.class = "DRUID"
	Load()
	eq(#StanceDrivers(), 1, "one driver, on the secure header")
	eq(StanceDrivers()[1].frame, M.frames.GamepadUnlockedHeader, "that frame")
	eq(StanceDrivers()[1].values, "[bonusbar:1] 1; [bonusbar:2] 2; [bonusbar:3] 3; [bonusbar:4] 4; [bonusbar:5] 5; 0", "asking which stance bar is up")
	M.ShapeshiftTo("Cat Form")
	SlashCmdList.GAMEPADUNLOCKED("stance none")
	eq(#StanceDrivers(), 0, "none with nothing to change")
	ShowsPage(1, "and the buttons are back on their plain slots, form or no form")
	M.ShapeshiftTo("Bear Form")
	ShowsPage(1, "and stay there")
end)

test("the stance sets choice says what it comes to on this character", function()
	M.class = "DRUID"
	Load()
	local button = StanceButton()
	eq(button:GetText(), "LT, RT, D-pad", "the button names what changes, not a choice that picks it")
	button:GetScript("OnEnter")(button)
	eq(GameTooltip.lines[1], "Change with stance", "title")
	truthy(GameTooltip.lines[2]:find("four layouts: Main %(no trigger%), LT, RT and LT %+ RT"), "it names the four layouts it is about")
	truthy(GameTooltip.lines[2]:find("On this character: RT set, LT set and the D%-pad, on page 1%.$"), "a Druid on automatic")
	truthy(GameTooltip.lines[2]:find("Each page has its own ticks"), "with the rule about pages")
	eq(GameTooltip.lines[2]:find("regular action bars as the slots"), nil, "and not a word about a setup the player is not using")
	SlashCmdList.GAMEPADUNLOCKED("slots bars")
	button:GetScript("OnEnter")(button)
	truthy(GameTooltip.lines[2]:find("With the regular action bars as the slots, nothing changes until you tick a layout"), "and why nothing does with the regular bars")
	truthy(GameTooltip.lines[2]:find("On this character: nothing%.$"), "said plainly")
end)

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

test("form layouts accept independent commands on all eight main buttons", function()
	M.class = "DRUID"
	M.lastGamepadSlot = 360
	local menus = UseMenus()
	Load()
	local panel = ns.Options.panel
	Open(panel)
	local selector, rows = nil, {}
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == panel and frame.Sync then
			if frame:GetText() == "Main" then
				selector = frame
			elseif selector and #rows < 8 then
				rows[#rows + 1] = frame
			end
		end
	end
	truthy(selector, "layout picker")
	selector:GetScript("OnClick")(selector)
	Pick(menus.last, "Main: Bear Form")
	for index, row in ipairs(rows) do
		row:GetScript("OnClick")(row)
		Pick(menus.last, index == 8 and "Interact (loot, talk, use)" or "Jump")
	end
	M.EnterCombat()
	M.ShapeshiftTo("Bear Form")
	for index, key in ipairs(ns.db.keys) do
		eq(Binding(key), "cmd:" .. (index == 8 and "INTERACTTARGET" or "JUMP"), "Bear command on " .. key)
		truthy(ns.Buttons.role[index]:IsShown(), "command visible")
	end
	M.ShapeshiftTo("Cat Form")
	eq(Binding("PAD1"), "click:GamepadUnlockedKey0_8", "Cat still has its action")
	M.ShapeshiftTo(nil)
	eq(Binding("PAD1"), "cmd:JUMP", "caster command restored")
	M.LeaveCombat()
	M.ShapeshiftTo("Bear Form")
	local widget = ns.Buttons.role[8]
	widget:GetScript("OnClick")(widget)
	Pick(menus.last, "Action slot")
	eq(ns.Buttons:GetSlot(0, 8), 312, "returning to action restores the form slot")
end)

test("the layer selector assigns commands to all eight buttons independently", function()
	local menus = UseMenus()
	Load()
	local panel = ns.Options.panel
	Open(panel)
	local layer, rows = nil, {}
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == panel and frame.Sync then
			if frame:GetText() == "Main" then
				layer = frame
			elseif layer and #rows < 8 then
				rows[#rows + 1] = frame
			end
		end
	end
	truthy(layer, "the layer picker is visible")
	for set, label in ipairs({ "LT", "RT", "LT + RT" }) do
		layer:GetScript("OnClick")(layer)
		Pick(menus.last, label)
		for index, row in ipairs(rows) do
			row:GetScript("OnClick")(row)
			eq(Selected(menus.last), "Action slot", "unconfigured slots keep their actions")
			Pick(menus.last, "Jump")
			eq(ns.Layout.GetRole(set, index), "cmd:JUMP", "button " .. index .. " was assigned")
			eq(ns.Buttons:GetSlot(set, index), nil, "the action is hidden by the command")
		end
	end
	eq(ns.db.roles[1], "action", "main layer kept its original role")
	M.EnterCombat()
	M.Tap("PADLTRIGGER")
	eq(Binding("PADDLEFT"), "cmd:JUMP", "D-pad command works during combat")
	eq(Binding("PAD1"), "cmd:JUMP", "face command works during combat")
	M.LeaveCombat()
	local widget = ns.Buttons.layerRole[3][8]
	widget:GetScript("OnClick")(widget)
	Pick(menus.last, "Action slot")
	truthy(ns.Buttons:GetSlot(3, 8), "the original action slot is accessible again")
	eq(ns.Layout.GetRole(2, 8), "cmd:JUMP", "only the chosen layer changed")
end)

test("mouse pointer commands on a trigger layer follow mouse mode", function()
	Load({ layerRoles = { [2] = { [1] = "cmd:GAMEPADUNLOCKED_TOGGLECURSOR" } } })
	M.Tap("PADRTRIGGER")
	eq(ns.Mouse:GetBarButtonName(), "RT + D-pad Left", "the active layer's pointer button is named")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedMouse", "the slot toggles the pointer")
	M.Tap("PADDLEFT")
	truthy(M.PointerVisible(), "the command opens the pointer")
	ns.SetMouseMode(false)
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedKey2_1", "disabling mouse mode restores the slot")
	ns.SetMouseMode(true)
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedMouse", "reenabling mouse mode restores the command")
end)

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

test("the Other buttons page lists the controller's ordinary buttons with what each one does", function()
	M.userBindings = { PADRSHOULDER = "TARGETNEARESTENEMY", PADFORWARD = "TOGGLEGAMEMENU", PADBACK = "SOMETHINGELSE" }
	Load()
	eq(M.subcategories[2].GetID(), "Other buttons", "a page of its own under Gamepad Unlocked")
	eq(M.subcategories[2].parent, M.category, "in the game's list of addon settings")
	local rows, order = ButtonRows()
	eq(table.concat(order, ", "), "LB, RB, Left stick click, Right stick click, Back, Start, Paddle 1, Paddle 2, Paddle 3, Paddle 4", "ten standard buttons")
	eq(rows.RB:GetText(), "Target nearest enemy", "a button with a job shows it")
	eq(rows.Start:GetText(), "Cancel / game menu", "another")
	eq(rows.Back:GetText(), "<SOMETHINGELSE>", "a job that is not in the list shows by the name the game gives it")
	eq(rows["Paddle 1"]:GetText(), "Nothing", "a button with no job says so")
	eq(rows.LB:GetText(), "Stand in for the Ctrl key", "the left bumper is the game's Ctrl key unless told otherwise, and the page says so")
	eq(#ns.db.extraKeys, 0, "the extra list starts empty")
end)

test("picking a job gives the button a key binding of the player's own, and saves it", function()
	local menus = UseMenus()
	Load()
	local rows = ButtonRows()
	local row = rows.RB
	row:GetScript("OnClick")(row)
	eq(Selected(menus.last), "Nothing", "the menu marks what the button does now")
	M.printed = {}
	Pick(menus.last, "Gamepad Unlocked: next page")
	eq(M.userBindings.PADRSHOULDER, "CLICK GamepadUnlockedPageNext:LeftButton", "bound")
	eq(M.savedBindings[#M.savedBindings], 2, "and saved for this character")
	truthy(Printed("RB now does this: Gamepad Unlocked: next page%."), "chat says what happened")
	eq(row:GetText(), "Gamepad Unlocked: next page", "the row shows it")
	eq(Selected(menus.last), "Gamepad Unlocked: next page", "and so does the menu")
	M.EnterCombat()
	M.Tap("PADRSHOULDER")
	eq(ns.db.page, 2, "the button turns the page, in a fight")
	M.LeaveCombat()
	row:GetScript("OnClick")(row)
	M.printed = {}
	Pick(menus.last, "Nothing")
	eq(M.userBindings.PADRSHOULDER, nil, "Nothing takes the binding away")
	truthy(Printed("RB now does nothing%."), "and says so")
	eq(#M.savedBindings, 2, "saved again")
end)

test("special buttons offer the same jobs as Other buttons", function()
	local menus = UseMenus()
	Load()
	local other = ButtonRows()["Paddle 2"]
	other:GetScript("OnClick")(other)
	local otherJobs = menus.last.items
	ns.Options:OpenRoleMenu(ns.Buttons.action[2][1], 1, 2)
	local roles = {}
	for _, item in ipairs(menus.last.items) do roles[item.text] = true end
	local labels = { ["Gamepad Unlocked: next page"] = "Next page", ["Gamepad Unlocked: previous page"] = "Previous page" }
	for _, item in ipairs(otherJobs) do
		truthy(roles[labels[item.text] or item.text], "special button offers " .. item.text)
	end

	Pick(menus.last, "Ping (hold for the wheel)")
	ns.Options:OpenRoleMenu(ns.Buttons.action[2][2], 2, 2)
	Pick(menus.last, "Return to main layer")
	ns.Options:OpenRoleMenu(ns.Buttons.action[2][3], 3, 2)
	Pick(menus.last, "Something else...")
	eq(ns.Layout.GetRole(2, 3), "pass", "the custom binding can take over this slot")
	eq(M.opened[#M.opened], "Keybindings", "the game's binding screen opens")
	SetBinding("PADDDOWN", "JUMP")
	ns.Options:OpenRoleMenu(ns.Buttons.action[2][4], 4, 2)
	Pick(menus.last, "Nothing")

	M.EnterCombat()
	M.Tap("PADRTRIGGER")
	eq(Binding("PADDLEFT"), "cmd:TOGGLEPINGLISTENER", "Ping uses the game's binding")
	eq(Binding("PADDDOWN"), "click:GamepadUnlockedNoAction", "nothing masks the WoW binding on this layer")
	eq(GetBindingAction("PADDDOWN"), "JUMP", "WoW's own binding is preserved")
	M.Tap("PADDUP")
	eq(ns.Bindings:GetActiveSet(), 0, "the release command returns to Main in combat")
	M.LeaveCombat()
end)

test("the list of jobs: the pages, the mouse pointer, the game's common commands, and the way to everything else", function()
	local menus = UseMenus()
	Load()
	local rows = ButtonRows()
	rows["Paddle 2"]:GetScript("OnClick")(rows["Paddle 2"])
	local labels = {}
	for index, item in ipairs(menus.last.items) do labels[index] = item.text end
	eq(table.concat(labels, " | "), "Nothing | Gamepad Unlocked: next page | Gamepad Unlocked: previous page | Return to main layer | Interact (loot, talk, use) | Jump | Cancel / game menu | Target nearest enemy | Target previous enemy | Target nearest friend | Target yourself | Start attacking | Auto-run | Mouse pointer on / off | World map | Bags | Stance or form: Stealth | Target your target's target | Target party member 1 | Target party member 2 | Target party member 3 | Target party member 4 | Target next party member | Target previous party member | Target first party member | Target last party member | Ping (hold for the wheel) | Character | Spellbook | Talents | Quest log | Friends and guild | Dismount | Sit or stand | Chat keyboard | Quick phrases | Gamepad Unlocked settings | Invite target | Ask to join target's group | Invite target, or ask to join | Leave party | Target's menu (inspect, mark, ...) | Accept group invite or request | Loot roll: Need | Loot roll: Greed | Loot roll: Pass | Wheel 1: Party | Wheel 2: Loot and group | Wheel 3 | Wheel 4 | Wheel 5 | Wheel 6 | Something else...", "in this order, with the character's own stances among them")
	eq(menus.last.items[#menus.last.items].plain, true, "the last is something to do, not a job to have")
	Pick(menus.last, "Mouse pointer on / off")
	eq(M.userBindings.PADPADDLE2, "CLICK GamepadUnlockedMouse:LeftButton", "the mouse button can go on any button")
	M.Tap("PADPADDLE2")
	eq(M.PointerVisible(), true, "and brings the pointer out from there")
	rows["Paddle 2"]:GetScript("OnClick")(rows["Paddle 2"])
	Pick(menus.last, "Something else...")
	eq(M.opened[#M.opened], "Keybindings", "Something else opens the game's Key Bindings screen")
	eq(M.userBindings.PADPADDLE2, "CLICK GamepadUnlockedMouse:LeftButton", "and leaves the button as it was")
end)

test("a client with no stick pointer is not offered the mouse pointer as a job", function()
	local menus = UseMenus()
	SetGamePadCursorControl = nil
	Load()
	local rows = ButtonRows()
	rows.RB:GetScript("OnClick")(rows.RB)
	for _, item in ipairs(menus.last.items) do
		truthy(item.text ~= "Mouse pointer on / off", "not in the list")
	end
end)

test("the left bumper stops being the Ctrl key when it is given a job, and is Ctrl again when the job is taken away", function()
	local menus = UseMenus()
	Load()
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "the game's own setting, left alone so far")
	eq(M.KeyDown("PADLSHOULDER"), "modifier", "so a press of the bumper is not a button press at all")
	M.KeyUp("PADLSHOULDER")
	local rows = ButtonRows()
	local row = rows.LB
	row:GetScript("OnEnter")(row)
	eq(GameTooltip.lines[1], "LB", "the tooltip is headed by the button's name")
	truthy(GameTooltip.lines[2]:find("stand%-in for the Ctrl key %(its GamePadEmulateCtrl setting%)"), "and says what the game is doing with it")
	row:GetScript("OnClick")(row)
	eq(Selected(menus.last), "Stand in for the Ctrl key", "that is what it does now")
	M.printed = {}
	Pick(menus.last, "Gamepad Unlocked: previous page")
	eq(M.cvars.GamePadEmulateCtrl, "none", "with a job it is a plain button")
	eq(ns.db.cvarBackup.GamePadEmulateCtrl, "PADLSHOULDER", "and the player's own setting is kept for later")
	truthy(Printed("LB now does this: Gamepad Unlocked: previous page%. It no longer stands in for the Ctrl key while Gamepad Unlocked is active%."), "chat says both")
	eq(row:GetText(), "Gamepad Unlocked: previous page", "the row shows the job")
	M.Tap("PADLSHOULDER")
	eq(ns.db.page, 3, "and the bumper turns the page")
	row:GetScript("OnEnter")(row)
	eq(GameTooltip.lines[2]:find("stand%-in"), nil, "nothing more about Ctrl in the tooltip")
	SlashCmdList.GAMEPADUNLOCKED("off")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "switched off, the game has its setting back")
	SlashCmdList.GAMEPADUNLOCKED("on")
	eq(M.cvars.GamePadEmulateCtrl, "none", "and on again it is a plain button again")
	row:GetScript("OnClick")(row)
	eq(menus.last.items[1].text, "Nothing", "the first choice has its plain name while the bumper is a plain button")
	M.printed = {}
	Pick(menus.last, "Nothing")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "without a job it stands in for Ctrl again")
	truthy(Printed("LB has no job of its own now, and stands in for the Ctrl key again, as the game has it set%.$"), "which chat says, and whose doing it is")
	eq(row:GetText(), "Stand in for the Ctrl key", "and the row")
	eq(next(ns.db.plainKeys), nil, "nothing is left over")
end)

test("a page arrow bound in the game's Key Bindings screen works on the left bumper too", function()
	Load()
	SetBinding("PADLSHOULDER", "CLICK GamepadUnlockedPagePrev:LeftButton") -- what the Key Bindings screen does
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "nothing yet: the client is still in the middle of the change")
	M.Advance(0.01)
	eq(M.cvars.GamePadEmulateCtrl, "none", "a moment later the bumper is a plain button")
	M.Tap("PADLSHOULDER")
	eq(ns.db.page, 3, "and turns the page")
	SetBinding("PADLSHOULDER", "TOGGLEWORLDMAP")
	M.Advance(0.01)
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "bound to something of the game's own there, it is the player's business again")
	SetBinding("PADLSHOULDER", nil)
	M.Advance(0.01)
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "and unbound")
end)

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

test("a job cannot be given in a fight", function()
	local menus = UseMenus()
	Load()
	local rows = ButtonRows()
	rows.RB:GetScript("OnClick")(rows.RB)
	M.EnterCombat()
	M.printed = {}
	Pick(menus.last, "Jump")
	truthy(Printed("Key bindings cannot be changed in combat"), "said")
	eq(M.userBindings.PADRSHOULDER, nil, "and nothing is bound")
	eq(#M.savedBindings, 0, "or saved")
	M.LeaveCombat()
	eq(#M.luaErrors, 0, "no protected call was tried")
end)

test("a client that will not make the binding is reported, and the row stays as it was", function()
	local menus = UseMenus()
	Load()
	M.refuseBinding = true
	local rows = ButtonRows()
	rows.RB:GetScript("OnClick")(rows.RB)
	M.printed = {}
	Pick(menus.last, "Jump")
	truthy(Printed("The game would not bind RB to that"), "said")
	eq(#M.savedBindings, 0, "nothing saved")
	eq(rows.RB:GetText(), "Nothing", "the row is unchanged")
	eq(ns.db.plainKeys.PADRSHOULDER, nil, "and the button is not taken for one with a job")
end)

test("a button Gamepad Unlocked uses itself says so instead of offering jobs", function()
	local menus = UseMenus()
	Load({ modKeys = { "PADLSHOULDER", "PADRTRIGGER" } })
	local rows = ButtonRows()
	eq(rows.LB:GetText(), "Gamepad Unlocked's left trigger", "the left bumper is the left trigger here")
	M.printed = {}
	rows.LB:GetScript("OnClick")(rows.LB)
	eq(menus.last, nil, "no menu")
	truthy(Printed("LB is Gamepad Unlocked's left trigger, so a key binding on it would never be reached"), "but the reason")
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

test("any other button or key can be pressed to give it a job", function()
	local menus = UseMenus()
	Load()
	ButtonRows()
	local find
	for _, frame in ipairs(M.all) do
		if frame:GetText() == "Press it..." then find = frame end
	end
	truthy(find, "the button that starts listening")
	local catcher = ns.Options.catcher
	eq(catcher:IsShown(), false, "not listening to begin with")
	find:GetScript("OnClick")(find)
	truthy(catcher:IsVisible(), "listening")
	eq(M.KeyDown("LSHIFT"), "caught", "a modifier key on its own")
	M.KeyUp("LSHIFT")
	truthy(catcher:IsVisible(), "is waited through")
	eq(M.KeyDown("PADSOCIAL"), "caught", "a controller button goes to the page, not to its binding")
	M.KeyUp("PADSOCIAL")
	eq(catcher:IsShown(), false, "one press ends the listening")
	local rows = ExtraKeyRows()
	local row = rows[1]
	truthy(row:IsShown(), "the button has a row now")
	eq(row:GetText(), "Nothing", "showing its job")
	local named = false
	for _, text in ipairs(ns.Options.buttonsPanel.__texts) do named = named or text:GetText() == "PADSOCIAL" end
	truthy(named, "and named for the button that was pressed")
	row:GetScript("OnClick")(row)
	Pick(menus.last, "World map")
	eq(M.userBindings.PADSOCIAL, "TOGGLEWORLDMAP", "which can be changed like any other")
	eq(row:GetText(), "World map", "and shows")

	find:GetScript("OnClick")(find)
	M.Tap("ESCAPE")
	eq(catcher:IsShown(), false, "Escape ends the listening")
	eq(#ns.db.extraKeys, 1, "and adds no row")
	find:GetScript("OnClick")(find)
	catcher:GetScript("OnMouseDown")(catcher, "LeftButton")
	eq(catcher:IsShown(), false, "so does a click")
	find:GetScript("OnClick")(find)
	M.Tap("F")
	eq(ns.db.extraKeys[2], "F", "a key on the keyboard gets its own row")
	eq(row:GetText(), "World map", "the first row keeps its job")
	find:GetScript("OnClick")(find)
	M.Tap("PAD1")
	eq(rows[3]:GetText(), "Gamepad Unlocked's A", "one of Gamepad Unlocked's own buttons is named as that")

	M.EnterCombat()
	M.printed = {}
	find:GetScript("OnClick")(find)
	eq(catcher:IsShown(), false, "no listening in a fight")
	truthy(Printed("Key bindings cannot be changed in combat"), "with the reason")
	M.LeaveCombat()
end)

test("extra buttons keep their rows, page bindings, and per-character list", function()
	local menus = UseMenus()
	Load({ plainKeys = { PADSOCIAL = true, PADPADDLE1 = true } })
	ButtonRows()
	local panel = ns.Options.buttonsPanel
	local find, previous, nextPage
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == panel then
			if frame:GetText() == "Press it..." then find = frame end
			if frame:GetText() == "Previous" then previous = frame end
			if frame:GetText() == "Next" then nextPage = frame end
		end
	end
	eq(table.concat(ns.db.extraKeys, ","), "PADSOCIAL", "old extra binding is recovered without duplicating a standard row")
	for index = 1, 12 do
		find:GetScript("OnClick")(find)
		M.Tap("F" .. index)
	end
	eq(#ns.db.extraKeys, 13, "all captured keys are saved")
	local rows = ExtraKeyRows()
	truthy(rows[1]:IsShown() and not rows[2]:IsShown(), "the thirteenth key appears on the next page")
	rows[1]:GetScript("OnClick")(rows[1])
	Pick(menus.last, "Gamepad Unlocked: previous page")
	previous:GetScript("OnClick")(previous)
	truthy(rows[12]:IsShown(), "all twelve earlier rows are accessible")
	rows[2]:GetScript("OnClick")(rows[2])
	Pick(menus.last, "Gamepad Unlocked: next page")
	nextPage:GetScript("OnClick")(nextPage)
	eq(rows[1]:GetText(), "Gamepad Unlocked: previous page", "the last key kept its job")
	find:GetScript("OnClick")(find)
	M.Tap("F1")
	eq(#ns.db.extraKeys, 13, "capturing a key twice selects its existing page")
	eq(rows[2]:GetText(), "Gamepad Unlocked: next page", "the first key kept its own job")

	panel:Hide()
	M.EnterCombat()
	M.Tap("F1")
	eq(ns.Layout.GetPage(), 2, "an extra key advances the hotbar in combat")
	M.Tap("F12")
	eq(ns.Layout.GetPage(), 1, "another extra key goes back")
	M.LeaveCombat()

	local saved = GamepadUnlockedCharacterDB
	OtherCharacter({})
	eq(#ns.db.extraKeys, 0, "another character has its own list")
	OtherCharacter(saved)
	eq(ns.db.extraKeys[13], "F12", "the list survives reloading this character")
end)

test("a layer slot can turn the hotbar page in combat", function()
	local menus = UseMenus()
	Load()
	ns.Options:OpenRoleMenu(ns.Buttons.action[2][1], 1, 2)
	Pick(menus.last, "Next page")
	ns.Options:OpenRoleMenu(ns.Buttons.action[2][2], 2, 2)
	Pick(menus.last, "Previous page")
	M.EnterCombat()
	M.Tap("PADRTRIGGER")
	M.Tap("PADDLEFT")
	eq(ns.Layout.GetPage(), 2, "a controller slot advances the page")
	eq(Binding("PADDUP"), "click:GamepadUnlockedKey2_2", "the job that goes back was given on page 1: on page 2 that button is a slot")
	M.MouseClick(M.frames.GamepadUnlockedPagePrev)
	M.Tap("PADDUP")
	eq(ns.Layout.GetPage(), 3, "back on page 1 it turns the page back, round to 3")
	M.LeaveCombat()
end)

test("a click button's row says it is a mouse button while the pointer is out", function()
	Load()
	local rows = ButtonRows()
	local row = rows["Left stick click"]
	row:GetScript("OnEnter")(row)
	truthy(GameTooltip.lines[2]:find("While the mouse pointer is out it is the left mouse button instead"), "left click")
	row = rows["Right stick click"]
	row:GetScript("OnEnter")(row)
	truthy(GameTooltip.lines[2]:find("it is the right mouse button instead"), "right click")
	row = rows.Start
	row:GetScript("OnEnter")(row)
	eq(GameTooltip.lines[2]:find("mouse button"), nil, "not said of a button that is not one")
end)

test("the rows follow bindings made somewhere else while the page is open, and only then", function()
	Load()
	local rows = ButtonRows()
	SetBinding("PADRSHOULDER", "JUMP")
	eq(rows.RB:GetText(), "Jump", "open: the row follows")
	ns.Options.buttonsPanel:Hide()
	SetBinding("PADRSHOULDER", "TOGGLEAUTORUN")
	eq(rows.RB:GetText(), "Jump", "closed: nothing is redrawn")
	Open(ns.Options.buttonsPanel)
	eq(rows.RB:GetText(), "Auto-run", "and it is brought up to date when opened")
end)

test("the main page and /gpu buttons lead to the Other buttons page, and the Key Bindings screen is one click from it", function()
	Load()
	Open(ns.Options.panel)
	local toButtons
	for _, frame in ipairs(M.all) do
		if frame:GetText() == "Other buttons..." then toButtons = frame end
	end
	truthy(toButtons, "a button on the main page")
	toButtons:GetScript("OnClick")(toButtons)
	eq(M.opened[#M.opened], "Other buttons", "opens the page")
	M.opened = {}
	SlashCmdList.GAMEPADUNLOCKED("buttons")
	eq(M.opened[1], "Other buttons", "/gpu buttons does the same")
	Open(ns.Options.buttonsPanel)
	local toBindings
	for _, frame in ipairs(M.all) do
		if frame:GetText() == "Open Key Bindings" then toBindings = frame end
	end
	toBindings:GetScript("OnClick")(toBindings)
	eq(M.opened[#M.opened], "Keybindings", "the game's own screen")
	local found = false
	for _, text in ipairs(ns.Options.panel.__texts) do
		found = found or (text:GetText() or ""):find("Unassigned bumpers, stick clicks, Start, Back and paddles keep their usual jobs") ~= nil
	end
	truthy(found, "and the main page says in so many words that those buttons are the player's own")
end)

test("without the menu system a row steps through the jobs, and never onto the way out", function()
	Load()
	local rows = ButtonRows()
	local row = rows.RB
	local seen = {}
	for _ = 1, 60 do -- more steps than there are jobs in the list
		row:GetScript("OnClick")(row)
		seen[#seen + 1] = M.userBindings.PADRSHOULDER or "-"
	end
	eq(seen[1], "CLICK GamepadUnlockedPageNext:LeftButton", "first the next job in the list")
	eq(#M.opened, 0, "the Key Bindings screen is never opened by stepping")
	local back = false
	for _, value in ipairs(seen) do back = back or value == "-" end
	truthy(back, "and it comes round to nothing again")
end)

test("saved notes about plain buttons that make no sense are dropped", function()
	Load({ plainKeys = { PADRSHOULDER = true, padlshoulder = true, PADBACK = "yes", [5] = true } })
	eq(ns.db.plainKeys.PADRSHOULDER, true, "a good one is kept")
	eq(ns.db.plainKeys.padlshoulder, nil, "a name in the wrong case is not a button")
	eq(ns.db.plainKeys.PADBACK, nil, "nor is a value that is not yes")
	eq(ns.db.plainKeys[5], nil, "nor a number")
end)

---------------------------------------------------------------------------
-- A shapeshift on a button that changes with the form
---------------------------------------------------------------------------
test("a shapeshift on a button that changes with the form stays there in every form with nothing of its own on it", function()
	M.class = "DRUID"
	Load()
	M.actions[193] = { texture = "cat", spell = 768 }  -- Cat Form on RT + D-pad Left, as a caster
	M.actions[194] = { texture = "wrath", spell = 5176 } -- an ordinary spell next to it
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.Fire("ACTIONBAR_SLOT_CHANGED", 194)
	M.Advance(0.01)
	M.EnterCombat()
	M.ShapeshiftTo("Cat Form")
	eq(Slots(2), "193 266 267 268 269 270 271 272", "in Cat the shapeshift is still on its button; the rest of the set is Cat's own")
	eq(KeySlots(2), "193 266 267 268 269 270 271 272", "for the key as well")
	M.KeyDown("PADRTRIGGER")
	M.Tap("PADDLEFT")
	M.KeyUp("PADRTRIGGER")
	eq(Used(), "193", "and the key casts it: the way out of the form is where it was put")
	M.ShapeshiftTo("Bear Form")
	eq(Slots(2), "193 282 283 284 285 286 287 288", "the same in Bear")
	M.ShapeshiftTo(nil)
	eq(Slots(2), "193 194 195 196 197 198 199 200", "and as a caster nothing has changed")
	M.LeaveCombat()
	eq(#M.luaErrors, 0, "all in a fight, nothing refused")
end)

test("what is dropped on a kept shapeshift in a form becomes the form's own, and covers it in that form only", function()
	M.class = "DRUID"
	M.lockActionBars = false
	Load()
	M.actions[193] = { texture = "cat", spell = 768 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.Advance(0.01)
	M.ShapeshiftTo("Cat Form")
	local button = M.frames.GamepadUnlockedButton2_1
	eq(button.fc.slot, 193, "kept")
	button:GetScript("OnEnter")(button)
	truthy(GameTooltip.lines[#GameTooltip.lines]:find("A stance or form you put on this button elsewhere"), "the tooltip says why it is there")
	M.SetCursor({ kind = "spell", spell = 1082 }) -- Claw
	button:GetScript("OnReceiveDrag")(button)
	eq(M.placed[#M.placed], 265, "dropped into Cat's own slot for the button, not onto the shapeshift")
	eq(M.actions[193].spell, 768, "which is untouched")
	M.Advance(0.01)
	eq(button.fc.slot, 265, "Cat now has its own action there")
	eq(button.fc.icon:GetTexture(), "spell 1082", "and shows it")
	button:GetScript("OnEnter")(button)
	eq(GameTooltip.lines[#GameTooltip.lines]:find("put on this button elsewhere"), nil, "no note on a button that is the form's own")
	M.ShapeshiftTo("Bear Form")
	eq(button.fc.slot, 193, "Bear has nothing there: the shapeshift is still on show")
	M.ShapeshiftTo("Cat Form")
	M.actions[265] = nil -- taken off again
	M.Fire("ACTIONBAR_SLOT_CHANGED", 265)
	M.Advance(0.01)
	eq(button.fc.slot, 193, "with Cat's own gone the shapeshift is back")
end)

test("only a shapeshift is kept: an ordinary spell gives way, and an empty stance button stays empty", function()
	Load({ stanceSet = "rt" })
	M.actions[193] = { texture = "stealth", spell = 1784 }  -- Stealth
	M.actions[194] = { texture = "strike", spell = 1752 }   -- not a stance
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.Fire("ACTIONBAR_SLOT_CHANGED", 194)
	M.Advance(0.01)
	M.ShapeshiftTo("Stealth")
	eq(Slots(2), "193 266 267 268 269 270 271 272", "a Rogue's Stealth stays in stealth; the strike next to it gives way")
	eq(M.frames.GamepadUnlockedButton2_2.fc.hasAction, false, "to an empty button, as before")
	M.ShapeshiftTo(nil)
	M.actions[193] = { texture = "macro", macro = 7, macroSpell = 1784 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.Advance(0.01)
	M.ShapeshiftTo("Stealth")
	eq(ns.Buttons:GetSlot(2, 1), 193, "a macro that casts the shapeshift counts as one")
end)

test("what is kept is worked out outside a fight and stands through one", function()
	M.class = "DRUID"
	Load()
	M.EnterCombat()
	M.actions[193] = { texture = "cat", spell = 768 } -- the game changes a slot in mid-fight
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.Advance(0.01)
	M.ShapeshiftTo("Cat Form")
	eq(ns.Buttons:GetSlot(2, 1), 265, "nothing is looked at or handed over in a fight")
	M.LeaveCombat()
	eq(ns.Buttons:GetSlot(2, 1), 193, "it catches up when the fight ends")
	eq(#M.luaErrors, 0, "and nothing was refused")
end)

test("learning a form makes its button a kept one", function()
	M.class = "DRUID"
	M.forms = { { "Bear Form", 5487, 3 } }
	Load()
	M.actions[193] = { texture = "cat", spell = 768 } -- on the bar before it is a form the game lists
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.Advance(0.01)
	M.ShapeshiftTo("Bear Form")
	eq(ns.Buttons:GetSlot(2, 1), 281, "not a form of this character's: it gives way")
	M.forms = { { "Bear Form", 5487, 3 }, { "Cat Form", 768, 1 } }
	M.Fire("UPDATE_SHAPESHIFT_FORMS")
	M.Advance(0.01)
	eq(ns.Buttons:GetSlot(2, 1), 193, "learned: it stays")
end)

test("with nothing changing by stance nothing is kept, and switching the stance sets brings it back", function()
	M.class = "DRUID"
	Load()
	M.actions[185] = { texture = "bear", spell = 5487 } -- on the left set
	M.Fire("ACTIONBAR_SLOT_CHANGED", 185)
	M.Advance(0.01)
	local header = M.frames.GamepadUnlockedHeader
	eq(header:GetAttribute("fc-keep-1-1-1-1"), 185, "in Cat the button shows the slot that holds the form")
	eq(header:GetAttribute("fc-keep-1-3-1-1"), 185, "and in Bear")
	eq(header:GetAttribute("fc-keep-1-0-1-1"), nil, "as a caster it is the button's own slot: nothing to borrow")
	SlashCmdList.GAMEPADUNLOCKED("stance rt")
	eq(header:GetAttribute("fc-keep-1-1-1-1"), nil, "the left set no longer changes: nothing to keep")
	SlashCmdList.GAMEPADUNLOCKED("stance auto")
	eq(header:GetAttribute("fc-keep-1-1-1-1"), 185, "back on automatic")
	M.actions[73] = { texture = "claw", spell = 1082 } -- the game's own Cat bar has something on that button
	M.Fire("ACTIONBAR_SLOT_CHANGED", 73)
	M.Advance(0.01)
	eq(header:GetAttribute("fc-keep-1-1-1-1"), nil, "Cat has its own: not kept there")
	eq(header:GetAttribute("fc-keep-1-3-1-1"), 185, "still kept in Bear")
	M.ShapeshiftTo("Cat Form")
	eq(ns.Buttons:GetSlot(1, 1), 73, "Cat shows its own")
	M.ShapeshiftTo("Bear Form")
	eq(ns.Buttons:GetSlot(1, 1), 185, "Bear the shapeshift")
end)

test("in a form, a drop on a page that no form changes goes to that page's own slot", function()
	M.class = "DRUID"
	M.lockActionBars = false
	Load()
	M.ShapeshiftTo("Cat Form")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	local button = M.frames.GamepadUnlockedButton1_1
	eq(button.fc.slot, 213, "page 2, left set: the page's slot, Cat or not")
	M.SetCursor({ kind = "spell", spell = 1082 })
	button:GetScript("OnReceiveDrag")(button)
	eq(M.placed[#M.placed], 213, "which is where the drop goes, not into Cat's slots on page 1")
	eq(M.actions[73], nil, "those are untouched")
end)

test("with nothing set to change, status says so and does not call a stance bar unfollowed", function()
	M.class = "DRUID"
	Load({ stanceSet = "none" })
	M.ShapeshiftTo("Cat Form")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Stance bar 1 is up%. Nothing on the bar is set to change with it%."), "said plainly")
	eq(Printed("these differ"), false, "and nothing is flagged")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("stance auto")
	SlashCmdList.GAMEPADUNLOCKED("stance none")
	M.ShapeshiftTo("Bear Form")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Stance bar 3 is up%. Nothing on the bar is set to change with it%."), "the same after the sets were on for a while")
	eq(Printed("these differ"), false, "still nothing flagged")
	ShowsPage(1, "and the buttons are the plain ones")
end)

test("status does not ask for a mouse button when another button has that job", function()
	local roles = { "action", "action", "action", "action", "cmd:INTERACTTARGET", "pass", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }
	Load({ mouseStep = 2, roles = roles })
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("No button brings the mouse pointer out.*Other buttons"), "none on the bar: status says so, and where else one can be given")
	M.printed = {}
	SetBinding("PADPADDLE1", ns.Bindings.MOUSE_COMMAND)
	SlashCmdList.GAMEPADUNLOCKED("status")
	eq(Printed("No button brings the mouse pointer out"), false, "a paddle has the job: nothing to say")
	eq(GetBindingName(ns.Bindings.MOUSE_COMMAND), "Gamepad Unlocked: mouse pointer on / off", "and the binding has a name to show")
end)

test("a job given while Gamepad Unlocked is switched off is bound, and the game's settings wait until it is on", function()
	local menus = UseMenus()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("off")
	local rows = ButtonRows()
	rows.LB:GetScript("OnClick")(rows.LB)
	Pick(menus.last, "World map")
	eq(M.userBindings.PADLSHOULDER, "TOGGLEWORLDMAP", "the binding is the player's own, whatever Gamepad Unlocked is doing")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "but Gamepad Unlocked touches no setting of the game's while it is off")
	eq(rows.LB:GetText(), "World map", "the row shows the job")
	SlashCmdList.GAMEPADUNLOCKED("on")
	eq(M.cvars.GamePadEmulateCtrl, "none", "switched on, the bumper is a plain button")
end)

test("a shapeshift already on the bar at login is kept once the game has listed the character's forms", function()
	M.class = "DRUID"
	M.forms = {} -- at login the game has not listed them yet
	M.actions[193] = { texture = "cat", spell = 768 }
	Load()
	M.Advance(0.01)
	local header = M.frames.GamepadUnlockedHeader
	eq(header:GetAttribute("fc-keep-1-1-2-1"), nil, "not known to be a form yet")
	M.forms = nil -- now it has
	M.Fire("PLAYER_ENTERING_WORLD")
	M.Advance(0.01)
	eq(header:GetAttribute("fc-keep-1-1-2-1"), 193, "kept from then on")
	M.ShapeshiftTo("Cat Form")
	eq(ns.Buttons:GetSlot(2, 1), 193, "and there in the form")
end)

test("slots announced all through a fight book one look for when it ends, and start no timers", function()
	M.class = "DRUID"
	Load()
	M.Advance(0.01)
	M.EnterCombat()
	local before = #M.timers
	M.actions[193] = { texture = "cat", spell = 768 }
	for _ = 1, 50 do M.Fire("ACTIONBAR_SLOT_CHANGED", 193) end -- a macro's icon flickering, say
	eq(#M.timers, before, "nothing is scheduled in the fight")
	eq(M.frames.GamepadUnlockedHeader:GetAttribute("fc-keep-1-1-2-1"), nil, "and nothing handed over")
	M.LeaveCombat()
	eq(M.frames.GamepadUnlockedHeader:GetAttribute("fc-keep-1-1-2-1"), 193, "one look when it ends")
	M.actions[193] = nil
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.Advance(0.01)
	eq(M.frames.GamepadUnlockedHeader:GetAttribute("fc-keep-1-1-2-1"), nil, "and the usual look after that")
end)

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

test("every control on the settings page has a tooltip with a title and an explanation", function()
	Load()
	local panel = ns.Options.panel
	Open(panel)
	local controls = Hoverable(panel)
	truthy(#controls > 30, "the page's controls: " .. #controls)
	for index, control in ipairs(controls) do
		GameTooltip.lines = {}
		control:GetScript("OnEnter")(control)
		eq(type(GameTooltip.lines[1]), "string", "control " .. index .. ": a title")
		truthy(GameTooltip.lines[1] ~= "", "control " .. index .. ": a title that says something")
		eq(type(GameTooltip.lines[2]), "string", "control " .. index .. " (" .. GameTooltip.lines[1] .. "): an explanation")
		control:GetScript("OnLeave")(control)
	end
	eq(#M.luaErrors, 0, "and hovering raises nothing")
end)

test("the eight no-trigger buttons on the settings page are headed by the button's name", function()
	Load({ labelStyle = "playstation" })
	Open(ns.Options.panel)
	local titles = {}
	for _, control in ipairs(Hoverable(ns.Options.panel)) do
		control:GetScript("OnEnter")(control)
		if GameTooltip.lines[2]:find("^Choose a special command") then
			titles[#titles + 1] = GameTooltip.lines[1]
		end
	end
	eq(table.concat(titles, ", "), "D-pad Left, D-pad Up, D-pad Right, D-pad Down, Square, Triangle, Circle, Cross", "one tooltip for each, by the name printed on the controller")
end)

test("Toggle layers can be unchecked to restore momentary shifting", function()
	Load()
	Open(ns.Options.panel)
	local checkbox
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == ns.Options.panel and frame.Text and frame.Text:GetText() == "Toggle layers" then
			checkbox = frame
			break
		end
	end
	truthy(checkbox, "Toggle layers is available in settings")
	eq(checkbox:GetChecked(), true, "toggle mode remains the default")
	M.Tap("PADLTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 1, "starts with a locked layer")
	checkbox:SetChecked(false)
	checkbox:GetScript("OnClick")(checkbox)
	eq(ns.db.toggleLayers, false, "unchecked preference is saved")
	eq(ns.Bindings:GetActiveSet(), 0, "changing modes clears the lock")
	M.EnterCombat()
	M.KeyDown("PADLTRIGGER")
	M.KeyDown("PADRTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 3, "both triggers select the combined layer while held")
	M.KeyUp("PADLTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 2, "releasing one returns to the other held layer")
	M.KeyUp("PADRTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 0, "releasing both returns to main")
	M.LeaveCombat()
	checkbox:SetChecked(true)
	checkbox:GetScript("OnClick")(checkbox)
	M.Tap("PADRTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 2, "checking the box restores locking")
end)

test("every row of the Other buttons page has a tooltip, before and after a button was found", function()
	Load()
	local panel = ns.Options.buttonsPanel
	Open(panel)
	local function HoverAll(what)
		local seen = 0
		for index, control in ipairs(Hoverable(panel)) do
			if control:IsShown() then
				GameTooltip.lines = {}
				control:GetScript("OnEnter")(control)
				eq(type(GameTooltip.lines[1]), "string", what .. ", control " .. index .. ": a title")
				truthy(GameTooltip.lines[1] ~= "", what .. ", control " .. index .. ": a title that says something")
				eq(type(GameTooltip.lines[2]), "string", what .. ", control " .. index .. ": an explanation")
				control:GetScript("OnLeave")(control)
				seen = seen + 1
			end
		end
		return seen
	end
	eq(HoverAll("at first"), 13, "ten buttons, the one that listens, the way to combinations and the one that opens Key Bindings")
	ns.db.extraKeys[1] = "PADSOCIAL"
	ns.Options:Sync()
	eq(HoverAll("with a button found"), 14, "and the found button's own row")
	eq(#M.luaErrors, 0, "hovering raises nothing")
end)

---------------------------------------------------------------------------
-- Stances kept on their button, for every class that has them
---------------------------------------------------------------------------
test("a Warrior's stance buttons, put on the bar in one stance, are there in the other two", function()
	M.class = "WARRIOR"
	M.lockActionBars = false
	M.form, M.bonusbar = 1, 1 -- a Warrior is always in a stance: Battle, to begin with
	Load()
	eq(Slots(2), "265 266 267 268 269 270 271 272", "in Battle Stance the right set is Battle's own")
	-- Dropped on the bar in Battle Stance: the three stances, on three buttons of the right set.
	for index, spell in ipairs({ 2457, 71, 2458 }) do
		local button = M.frames[("GamepadUnlockedButton2_%d"):format(index)]
		M.SetCursor({ kind = "spell", spell = spell })
		button:GetScript("OnReceiveDrag")(button)
	end
	eq(M.actions[265].spell, 2457, "they went into Battle's slots: there are no others to be seen")
	M.Advance(0.01)
	M.EnterCombat()
	M.ShapeshiftTo("Defensive Stance")
	eq(Slots(2), "265 266 267 276 277 278 279 280", "in Defensive Stance the three stance buttons are still there, and the rest is Defensive's own")
	M.KeyDown("PADRTRIGGER")
	M.Tap("PADDRIGHT")
	M.KeyUp("PADRTRIGGER")
	eq(Used(), "267", "and the key casts it: Berserker Stance, from Defensive")
	M.ShapeshiftTo("Berserker Stance")
	eq(Slots(2), "265 266 267 284 285 286 287 288", "the same in Berserker Stance")
	M.LeaveCombat()
	-- Something of Berserker's own on the first of them covers it in Berserker only.
	local first = M.frames.GamepadUnlockedButton2_1
	M.SetCursor({ kind = "spell", spell = 1680 }) -- Whirlwind
	first:GetScript("OnReceiveDrag")(first)
	eq(M.placed[#M.placed], 281, "dropped into Berserker's own slot")
	M.Advance(0.01)
	eq(Slots(2), "281 266 267 284 285 286 287 288", "Berserker has its own there now")
	M.ShapeshiftTo("Battle Stance")
	eq(Slots(2), "265 266 267 268 269 270 271 272", "Battle is as it was")
	M.ShapeshiftTo("Defensive Stance")
	eq(Slots(2), "265 266 267 276 277 278 279 280", "and Defensive still shows all three")
	eq(#M.luaErrors, 0, "nothing refused")
end)

test("a form put on a button while in another form shows as a caster too", function()
	M.class = "DRUID"
	M.lockActionBars = false
	Load()
	M.ShapeshiftTo("Bear Form")
	local button = M.frames.GamepadUnlockedButton2_3
	M.SetCursor({ kind = "spell", spell = 768 }) -- Cat Form, dropped while a bear
	button:GetScript("OnReceiveDrag")(button)
	eq(M.placed[#M.placed], 283, "into Bear's slot for the button")
	M.Advance(0.01)
	M.ShapeshiftTo(nil)
	eq(ns.Buttons:GetSlot(2, 3), 283, "as a caster the button shows it, having nothing of its own there")
	M.ShapeshiftTo("Cat Form")
	eq(ns.Buttons:GetSlot(2, 3), 283, "and as a cat")
	M.ShapeshiftTo(nil)
	M.SetCursor({ kind = "spell", spell = 5176 }) -- Wrath, dropped as a caster
	button:GetScript("OnReceiveDrag")(button)
	eq(M.placed[#M.placed], 195, "what is dropped on it as a caster is the caster's own")
	M.Advance(0.01)
	eq(ns.Buttons:GetSlot(2, 3), 195, "and covers it there")
	M.ShapeshiftTo("Cat Form")
	eq(ns.Buttons:GetSlot(2, 3), 283, "but not as a cat")
end)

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

test("a no-trigger button can be a stance's own button: it changes to it, in a fight, on every page", function()
	M.class = "DRUID"
	Load({ roles = DRUID_SWITCHER, mouseStep = 2 })
	eq(Binding("PADDLEFT"), "cmd:SHAPESHIFTBUTTON1", "D-pad Left runs the game's own command for the first stance or form")
	eq(Binding("PADDUP"), "cmd:SHAPESHIFTBUTTON3", "D-pad Up the one for the third")
	local bear, cat = ns.Buttons.role[1], ns.Buttons.role[2]
	truthy(bear:IsShown() and cat:IsShown(), "both show on the bar, in place of action slots")
	eq(bear.fc.icon:GetTexture(), "icon 5487", "wearing Bear Form's own icon")
	eq(cat.fc.icon:GetTexture(), "icon 768", "and Cat Form's")
	eq(bear.fc.lit:GetAlpha(), 0, "not lit: the character is in no form")
	M.EnterCombat()
	M.Tap("PADDLEFT")
	eq(M.form, 1, "a press changes to Bear Form")
	eq(bear.fc.lit:GetAlpha(), 1, "its button is lit while the character is a bear")
	eq(cat.fc.lit:GetAlpha(), 0, "the other is not")
	eq(Slots(2), "281 282 283 284 285 286 287 288", "and the bar has followed the form")
	eq(Slots(0), "- - 107 108 - - - -", "the two D-pad buttons left as slots change with it; the stance buttons are not slots at all")
	M.Tap("PADDUP")
	eq(M.form, 3, "straight from bear to cat")
	eq(cat.fc.lit:GetAlpha(), 1, "lit")
	eq(bear.fc.lit:GetAlpha(), 0, "and the bear's is out")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Binding("PADDLEFT"), "cmd:SHAPESHIFTBUTTON1", "on page 2 the stance buttons are the same")
	truthy(bear:IsShown(), "and on show")
	M.Tap("PADDUP")
	eq(M.form, 0, "pressed in the form it is for, a Druid's button leaves the form")
	M.LeaveCombat()
	eq(#M.luaErrors, 0, "nothing refused: the game runs its own command")
end)

test("a stance's button says what it is, and that nothing can cover it", function()
	M.class = "DRUID"
	Load({ roles = DRUID_SWITCHER, mouseStep = 2 })
	local bear = ns.Buttons.role[1]
	bear:GetScript("OnEnter")(bear)
	eq(GameTooltip.lines[1], "D-pad Left", "the button")
	eq(GameTooltip.lines[2], "Stance or form: Bear Form", "what it changes to")
	truthy(GameTooltip.lines[3]:find("whenever this layout is active"), "and when it is available")
end)

test("the menu of a no-trigger button offers the character's own stances and forms, by name", function()
	local menus = UseMenus()
	M.class = "WARRIOR"
	M.form, M.bonusbar = 1, 1
	Load()
	ns.Options:OpenRoleMenu(ns.Buttons.action[0][1], 1)
	local labels = {}
	for index, item in ipairs(menus.last.items) do labels[index] = item.text end
	local list = table.concat(labels, " | ")
	truthy(list:find("Stance or form: Battle Stance | Stance or form: Defensive Stance | Stance or form: Berserker Stance", 1, true), "all three stances are listed: " .. list)
	Pick(menus.last, "Stance or form: Defensive Stance")
	eq(ns.Layout.GetRole(0, 1), "cmd:SHAPESHIFTBUTTON2", "picking one gives the button the game's command for it")
	eq(Binding("PADDLEFT"), "cmd:SHAPESHIFTBUTTON2", "bound")
	eq(ns.Buttons.role[1].fc.icon:GetTexture(), "icon 71", "and wearing the stance's icon")
	M.Tap("PADDLEFT")
	eq(M.form, 2, "a press changes stance")
	eq(Slots(2), "273 274 275 276 277 278 279 280", "and the right set follows")
	M.Tap("PADDLEFT")
	eq(M.form, 2, "pressed again, a Warrior stays in the stance")
	eq(ns.Buttons.role[1].fc.lit:GetAlpha(), 1, "its button lit")
end)

test("a stance's button on a character without that stance is named for what it is, and does nothing", function()
	M.class = "MAGE"
	Load({ roles = DRUID_SWITCHER, mouseStep = 2 }) -- the buttons' jobs are shared by every character
	local widget = ns.Buttons.role[1]
	eq(widget.fc.icon:GetTexture(), "Interface\\AddOns\\GamepadUnlocked\\Art\\Role-Generic", "a plain icon")
	eq(widget.fc.lit:GetAlpha(), 0, "never lit")
	widget:GetScript("OnEnter")(widget)
	eq(GameTooltip.lines[2], "Stance or form 1 (this character has none)", "the tooltip says why")
	M.Tap("PADDLEFT")
	eq(M.form, 0, "a press does nothing")
	local menus = UseMenus()
	ns.Options:OpenRoleMenu(widget, 1)
	for _, item in ipairs(menus.last.items) do
		eq(item.text:find("Stance or form"), nil, "and the menu offers no stances to a class that has none")
	end
	Open(ns.Options.panel)
	local found = false
	for _, frame in ipairs(M.all) do
		found = found or frame:GetText() == "Stance or form 1 (this character has none)"
	end
	truthy(found, "the settings page names the job the same way instead of showing the command")
end)

test("a stance that cannot be changed to right now is dark, and one the game learns of later gets its icon", function()
	M.class = "DRUID"
	M.forms = { { "Bear Form", 5487, 3 } }
	M.uncastable[1] = true
	Load({ roles = DRUID_SWITCHER, mouseStep = 2 })
	local bear, cat = ns.Buttons.role[1], ns.Buttons.role[2]
	eq(bear.fc.icon.calls.SetVertexColor[1], 0.4, "Bear Form cannot be used here: dark")
	eq(cat.fc.icon:GetTexture(), "Interface\\AddOns\\GamepadUnlocked\\Art\\Role-Generic", "the third form is not learned yet: a plain icon")
	M.uncastable[1] = nil
	M.Fire("UPDATE_SHAPESHIFT_USABLE")
	eq(bear.fc.icon.calls.SetVertexColor[1], 1, "usable again: bright")
	M.forms = { { "Bear Form", 5487, 3 }, { "Aquatic Form", 1066, 0 }, { "Cat Form", 768, 1 } }
	M.Fire("UPDATE_SHAPESHIFT_FORMS")
	eq(cat.fc.icon:GetTexture(), "icon 768", "learned: the button wears the form's icon")
end)

test("the game's icon on a square button is trimmed like a spell's, and the addon's own icons are not", function()
	M.class = "DRUID"
	Load({ roles = DRUID_SWITCHER, mouseStep = 2 })
	local bear = ns.Buttons.role[1]
	eq(bear.fc.icon.calls.SetTexCoord[1], 0.07, "D-pad Left is square: the form's icon is trimmed")
	SlashCmdList.GAMEPADUNLOCKED("off")
	SlashCmdList.GAMEPADUNLOCKED("on")
	ns.db.roles[1] = "cmd:TARGETNEARESTENEMY"
	ns.RequestRefresh()
	eq(bear.fc.icon.calls.SetTexCoord[1], 0, "one of the addon's own icons is shown whole again")
	ns.db.roles[6] = "cmd:SHAPESHIFTBUTTON3"
	ns.RequestRefresh()
	eq(ns.Buttons.role[6].fc.icon.calls.SetTexCoord[1], 0, "a round button's icon is cut to shape by its mask, not trimmed")
end)

test("on a client that seals what it says about stances in a fight, the buttons keep their pictures and nothing fails", function()
	M.class = "DRUID"
	M.sealForms = true
	Load({ roles = DRUID_SWITCHER, mouseStep = 2 })
	local bear = ns.Buttons.role[1]
	eq(bear.fc.icon:GetTexture(), "icon 5487", "outside a fight everything is known")
	M.EnterCombat()
	M.Tap("PADDLEFT")
	eq(M.form, 1, "the button still changes stance")
	eq(bear.fc.icon:GetTexture(), "icon 5487", "and keeps its icon")
	eq(bear.fc.lit:GetAlpha(), 0, "what is not known is not shown: no light")
	bear:GetScript("OnEnter")(bear)
	eq(GameTooltip.lines[2], "Stance or form: Stance or form 1", "the tooltip falls back on the number")
	M.LeaveCombat()
	M.Fire("UPDATE_SHAPESHIFT_FORM")
	eq(bear.fc.lit:GetAlpha(), 1, "after the fight the light is right again")
	eq(#M.luaErrors, 0, "no sealed value was read")
end)

test("a bumper or a paddle can be given a stance from the Other buttons page", function()
	local menus = UseMenus()
	M.class = "DRUID"
	Load()
	local rows = ButtonRows()
	rows["Paddle 1"]:GetScript("OnClick")(rows["Paddle 1"])
	Pick(menus.last, "Stance or form: Cat Form")
	eq(M.userBindings.PADPADDLE1, "SHAPESHIFTBUTTON3", "the game's own command, as a key binding of the player's")
	eq(rows["Paddle 1"]:GetText(), "Stance or form: Cat Form", "named on the row")
	M.EnterCombat()
	M.Tap("PADPADDLE1")
	eq(M.form, 3, "the paddle changes form, in a fight")
	M.LeaveCombat()
	M.class, M.forms = "MAGE", nil
	ns.Options:Sync()
	eq(rows["Paddle 1"]:GetText(), "Stance or form 3 (this character has none)", "on a character without it, the row still says what the binding is")
end)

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

test("the names on the settings page follow the controller style while the page is open", function()
	Load()
	local panel = ns.Options.panel
	Open(panel)
	local function Has(name)
		for _, text in ipairs(panel.__texts) do
			if text:GetText() == name then return true end
		end
		return false
	end
	truthy(Has("X") and Has("D-pad Left"), "Xbox names to begin with")
	eq(Has("Square"), false, "no PlayStation ones")
	SlashCmdList.GAMEPADUNLOCKED("off")
	ns.db.labelStyle = "playstation"
	SlashCmdList.GAMEPADUNLOCKED("on")
	truthy(Has("Square") and Has("Triangle"), "changed to PlayStation: the rows are renamed")
	eq(Has("X"), false, "and the old names are gone")
end)

test("a kept stance shows on the stance page only: the other pages are untouched", function()
	M.class = "DRUID"
	Load()
	M.actions[193] = { texture = "cat", spell = 768 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.Advance(0.01)
	M.ShapeshiftTo("Cat Form")
	eq(ns.Buttons:GetSlot(2, 1), 193, "page 1 in Cat: kept")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	ShowsPage(2, "page 2 in Cat is page 2, with nothing kept on it")
	M.ShapeshiftTo(nil)
	ShowsPage(2, "and as a caster")
end)

test("where the Gamepad options put the stance bar on page 2, it is page 2's buttons that keep a stance", function()
	M.class = "DRUID"
	M.cvars.GamepadStanceBarOverride = "7" -- page 2, right bar
	Load()
	M.actions[221] = { texture = "cat", spell = 768 }  -- page 2, right set, first button
	M.actions[193] = { texture = "bear", spell = 5487 } -- the same button on page 1, which no form changes
	M.Fire("ACTIONBAR_SLOT_CHANGED", 221)
	M.Advance(0.01)
	local header = M.frames.GamepadUnlockedHeader
	eq(header:GetAttribute("fc-keep-2-1-2-1"), 221, "the stance on page 2 is the one kept")
	M.ShapeshiftTo("Cat Form")
	eq(ns.Buttons:GetSlot(2, 1), 193, "page 1 does not change with the form at all")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Slots(2), "221 266 267 268 269 270 271 272", "page 2 does, and keeps its stance button")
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

test("with pages switched off the bar stays on the page picked in the settings, and nothing turns it", function()
	M.userBindings = { PADRSHOULDER = "CLICK GamepadUnlockedPageNext:LeftButton", PADLSHOULDER = "CLICK GamepadUnlockedPagePrev:LeftButton" }
	Load({ pages = false, page = 2 })
	eq(ns.Layout.GetPageCount(), 1, "nothing to turn through")
	ShowsPage(2, "the page picked")
	eq(ns.Bars.pager:IsShown(), false, "no selector")
	eq(M.frames.GamepadUnlockedPageNext:IsShown(), false, "no arrow up")
	eq(M.frames.GamepadUnlockedPagePrev:IsShown(), false, "no arrow down")
	M.Tap("PADRSHOULDER")
	ShowsPage(2, "a button bound to an arrow does nothing")
	M.Tap("PADLSHOULDER")
	ShowsPage(2, "either way")
	eq(ns.db.page, 2, "and the page saved is untouched")
	SlashCmdList.GAMEPADUNLOCKED("page 3")
	ShowsPage(3, "the settings still pick the page")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Page 3 of 3 %(pages: off, page selector: shown%)"), "status says pages are off")
	SlashCmdList.GAMEPADUNLOCKED("pages on")
	truthy(ns.Bars.pager:IsVisible(), "switched on again, the selector is back")
	M.Tap("PADRSHOULDER")
	ShowsPage(1, "and the page turns")
	SlashCmdList.GAMEPADUNLOCKED("pages off")
	eq(ns.Bars.pager:IsShown(), false, "and off again from chat")
end)

test("with pages off, a stance changes the buttons of the page the bar is on, as it did before there were pages", function()
	Load({ pages = false, page = 2 })
	eq(ns.Layout.GetStancePage(), 2, "the only page the player has")
	M.ShapeshiftTo("Stealth")
	eq(Slots(2), "265 266 267 268 269 270 271 272", "the right set changes on it")
	eq(Slots(1), PAGE[2][1], "the rest is page 2")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Changes with your stance or form %(setting: auto%): RT set$"), "and with one page there is no page to name")
end)

test("the page selector can be taken off the bar, and a bound button still turns the page", function()
	M.userBindings = { PADRSHOULDER = "CLICK GamepadUnlockedPageNext:LeftButton" }
	Load({ showPager = false })
	eq(ns.Bars.pager:IsShown(), false, "no plate, no number")
	local next = M.frames.GamepadUnlockedPageNext
	truthy(next:IsShown(), "the arrows stay where a bound button finds them")
	eq(next:GetAlpha(), 0, "but there is nothing of them to see")
	eq(M.TakesMouse(next), false, "and nothing to click")
	eq(M.TakesMouse(M.frames.GamepadUnlockedPagePrev), false, "either of them")
	M.EnterCombat()
	M.Tap("PADRSHOULDER")
	ShowsPage(2, "the bound button turns the page, in a fight")
	M.LeaveCombat()
	SlashCmdList.GAMEPADUNLOCKED("pager on")
	truthy(ns.Bars.pager:IsVisible(), "switched on: the plate is back")
	eq(next:GetAlpha(), 1, "the arrows can be seen")
	truthy(M.TakesMouse(next), "and clicked")
	M.MouseClick(next)
	ShowsPage(3, "which turns the page")
	SlashCmdList.GAMEPADUNLOCKED("pager off")
	eq(ns.Bars.pager:IsShown(), false, "and off again from chat")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("pages: on, page selector: hidden"), "status says so")
end)

test("the settings page has a tick box for pages and one for the page selector", function()
	Load()
	local panel = ns.Options.panel
	Open(panel)
	local pages, selector = TickBox(panel, "Pages"), TickBox(panel, "Page selector on the bar")
	eq(pages:GetChecked(), true, "pages are on to begin with")
	eq(selector:GetChecked(), true, "and so is the selector")
	Tick(selector, false)
	eq(ns.db.showPager, false, "unticked: saved")
	eq(ns.Bars.pager:IsShown(), false, "and gone from the bar")
	Tick(pages, false)
	eq(ns.db.pages, false, "pages too")
	eq(ns.Layout.GetPageCount(), 1, "one page")
	Tick(pages, true)
	Tick(selector, true)
	truthy(ns.Bars.pager:IsVisible(), "both ticked again: as it was")
	SlashCmdList.GAMEPADUNLOCKED("pages off")
	eq(pages:GetChecked(), false, "and the boxes follow what is typed in chat")
end)

test("saved page and mouse settings that make no sense go back to their defaults", function()
	Load({ pages = "yes", showPager = 0, mouseMode = "no", mouseIndex = 12 })
	eq(ns.db.pages, true, "pages")
	eq(ns.db.showPager, true, "the selector")
	eq(ns.db.mouseMode, true, "mouse mode")
	eq(ns.db.mouseIndex, 6, "and the button remembered for it")
end)

---------------------------------------------------------------------------
-- Mouse mode as a setting
---------------------------------------------------------------------------
test("with mouse mode switched off its button is an ordinary slot, with an action of its own on each page", function()
	M.lockActionBars = false
	Load()
	eq(Binding("PAD4"), "click:GamepadUnlockedMouse", "to begin with Y is the mouse button")
	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	eq(ns.db.mouseMode, false, "switched off")
	eq(ns.db.roles[6], "action", "Y is an action slot")
	eq(ns.db.mouseIndex, 6, "and it is remembered that Y was the mouse button")
	eq(Binding("PAD4"), "click:GamepadUnlockedKey0_6", "bound as one")
	eq(ns.Buttons.role[6]:IsShown(), false, "the mouse button's picture is off the bar")
	local button = M.frames.GamepadUnlockedButton0_6
	truthy(button:IsShown(), "and a slot is in its place")
	local seen, slots = {}, {}
	for page = 1, 3 do
		local slot = ns.Buttons:GetSlot(0, 6)
		eq(seen[slot], nil, "page " .. page .. " has a slot of its own for it")
		seen[slot] = true
		slots[page] = slot
		M.SetCursor({ kind = "spell", spell = 1000 + page })
		button:GetScript("OnReceiveDrag")(button)
		eq(M.placed[#M.placed], slot, "page " .. page .. ": what is dropped on it goes there")
		M.MouseClick(M.frames.GamepadUnlockedPageNext)
	end
	eq(table.concat(slots, " "), "14 18 22", "kept in slots of its own, which no other button shows")
	for page = 1, 3 do
		eq(button.fc.icon:GetTexture(), "spell " .. (1000 + page), "page " .. page .. " shows its own action")
		M.used = {}
		M.Tap("PAD4")
		eq(Used(), tostring(slots[page]), "and Y casts it")
		M.MouseClick(M.frames.GamepadUnlockedPageNext)
	end
	eq(M.PointerVisible(), false, "no pointer came out of any of that")
end)

test("switched on again, the button is the mouse button again and what was on it is kept", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	M.actions[262] = { texture = "kept" }
	SlashCmdList.GAMEPADUNLOCKED("mouse on")
	eq(ns.db.mouseMode, true, "on")
	eq(ns.db.roles[6], "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "Y is the mouse button")
	eq(Binding("PAD4"), "click:GamepadUnlockedMouse", "bound as before")
	truthy(ns.Buttons.role[6]:IsShown(), "with its picture on the bar")
	M.Tap("PAD4")
	eq(M.PointerVisible(), true, "and it brings the pointer out")
	eq(M.actions[262].texture, "kept", "the action that was on the slot is still in it")
end)

test("the mouse button on another button is remembered there, and one given another job since is left alone", function()
	local roles = { "action", "action", "action", "action", "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "cmd:TARGETNEARESTENEMY", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }
	Load({ mouseStep = 2, roles = roles })
	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	eq(ns.db.roles[5], "action", "X was the mouse button: it is the slot now")
	eq(ns.db.mouseIndex, 5, "remembered")
	eq(ns.db.roles[6], "cmd:TARGETNEARESTENEMY", "Y keeps its own job")
	SlashCmdList.GAMEPADUNLOCKED("mouse on")
	eq(ns.db.roles[5], "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "and X gets the job back")
	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	ns.db.roles[5] = "cmd:JUMP" -- the player gives X another job while mouse mode is off
	SlashCmdList.GAMEPADUNLOCKED("mouse on")
	eq(ns.db.roles[5], "cmd:JUMP", "which is not taken away again")
	eq(ns.Mouse:GetBarButtonName(), nil, "so no button is the mouse button")
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("No button brings the mouse pointer out"), "and status says how to give one the job")
end)

-- True when a menu has an entry with this text.
local function Offers(menu, label)
	for _, item in ipairs(menu.items) do
		if item.text == label then return true end
	end
	return false
end

test("with mouse mode off nothing of Gamepad Unlocked's brings the pointer out, and nothing offers to", function()
	local menus = UseMenus()
	M.userBindings = { PADPADDLE1 = "CLICK GamepadUnlockedMouse:LeftButton" } -- a paddle given the job earlier
	Load()
	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	M.Tap("PADPADDLE1")
	eq(M.PointerVisible(), false, "the paddle does nothing")
	eq(M.frames.GamepadUnlockedHeader:GetAttribute("fc-mouse"), nil, "and the click buttons are not rebound for a pointer that is not there")
	eq(ns.Mouse:GetHistory().presses, 0, "it is not counted as a press of the mouse button")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("mouse")
	eq(M.PointerVisible(), false, "/gpu mouse does not bring it out either")
	truthy(Printed("Mouse mode is switched off%. /gpu mouse on switches it on again"), "and says why")
	ns.Options:OpenRoleMenu(ns.Buttons.action[0][1], 1)
	for _, item in ipairs(menus.last.items) do
		truthy(item.text ~= "Mouse pointer on / off", "a button's menu does not offer the pointer")
	end
	local rows = ButtonRows()
	rows.RB:GetScript("OnClick")(rows.RB)
	for _, item in ipairs(menus.last.items) do
		truthy(item.text ~= "Mouse pointer on / off", "nor does the Other buttons page")
	end
	eq(rows["Paddle 1"]:GetText(), "Mouse pointer on / off (mouse mode is off)", "the paddle's row says what it was given, and why it does nothing")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("status")
	eq(Printed("No button brings the mouse pointer out"), false, "status does not ask for a mouse button")
	truthy(Printed("Mouse mode is switched off: no button of Gamepad Unlocked's brings the pointer out"), "it says mouse mode is off")
	local panel = ns.Options.mousePanel
	Open(panel)
	truthy(PageSays(panel, "^Mouse mode is switched off%. No button of Gamepad Unlocked's brings the mouse pointer out, and the button that did is an ordinary action slot"), "and so does its page")
	SlashCmdList.GAMEPADUNLOCKED("mouse on")
	eq(rows["Paddle 1"]:GetText(), "Mouse pointer on / off", "switched on again, the paddle has its job back")
	ns.Options:OpenRoleMenu(ns.Buttons.action[0][1], 1)
	truthy(Offers(menus.last, "Mouse pointer on / off"), "and a button's menu offers the pointer again")
end)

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

test("mouse mode has a tick box on the main page and on its own, and they are one setting", function()
	Load()
	Open(ns.Options.panel)
	Open(ns.Options.mousePanel)
	local main, own = TickBox(ns.Options.panel, "Mouse mode"), TickBox(ns.Options.mousePanel, "Mouse mode")
	eq(main:GetChecked(), true, "on to begin with")
	Tick(own, false)
	eq(ns.db.mouseMode, false, "unticked on its own page")
	eq(ns.db.roles[6], "action", "the mouse button is a slot")
	eq(main:GetChecked(), false, "and the box on the main page follows")
	Tick(main, true)
	eq(ns.db.roles[6], "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "ticked on the main page: the mouse button is back")
	eq(own:GetChecked(), true, "and the other box follows")
	main:GetScript("OnEnter")(main)
	truthy(GameTooltip.lines[2]:find("Untick it and that button is an ordinary action slot instead: on each page it holds whatever you drop on it"), "the tip says what unticking does")
end)

test("every control on the Mouse mode page has a tooltip", function()
	Load()
	local panel = ns.Options.mousePanel
	Open(panel)
	local count = 0
	for index, control in ipairs(Hoverable(panel)) do
		GameTooltip.lines = {}
		control:GetScript("OnEnter")(control)
		eq(type(GameTooltip.lines[1]), "string", "control " .. index .. ": a title")
		truthy(GameTooltip.lines[1] ~= "", "control " .. index .. ": a title that says something")
		eq(type(GameTooltip.lines[2]), "string", "control " .. index .. ": an explanation")
		count = count + 1
	end
	eq(count, 7, "the switch, the game's own pointer, the wheel, the two clicks and the two ends of the speed")
end)

test("a setup saved with mouse mode off has no mouse button, is told nothing about one, and keeps what it had", function()
	Load({ mouseMode = false })
	eq(ns.db.roles[6], "action", "a new setup: Y is a slot from the start")
	eq(Binding("PAD4"), "click:GamepadUnlockedKey0_6", "bound as one")
	eq(Printed("mouse pointer"), false, "and the first login says nothing about a pointer")
end)

test("a setup from before 1.3 with mouse mode off is not given a mouse button", function()
	local roles = { "action", "action", "action", "action", "cmd:INTERACTTARGET", "pass", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }
	Load({ mouseMode = false, introShown = true, roles = roles })
	eq(ns.db.roles[6], "pass", "Y keeps what it had")
	eq(Printed("New:"), false, "and nothing is announced")
	eq(ns.db.mouseStep, 2, "the step is not left for a later login to take")
end)

test("a no-trigger face slot has an action of its own on each of the three pages", function()
	Load({ roles = { "action", "action", "action", "action", "action", "action", "action", "action" }, mouseStep = 2 })
	local seen = {}
	for page = 1, 3 do
		for index = 5, 8 do
			local slot = ns.Buttons:GetSlot(0, index)
			eq(seen[slot], nil, ("page %d, face button %d: a slot no other page uses for a face button"):format(page, index))
			seen[slot] = true
		end
		M.MouseClick(M.frames.GamepadUnlockedPageNext)
	end
end)

test("the Mouse mode page follows what is typed in chat while it is the only page open", function()
	Load()
	local panel = ns.Options.mousePanel
	Open(panel)
	local box = TickBox(panel, "Mouse mode")
	eq(box:GetChecked(), true, "on to begin with")
	truthy(PageSays(panel, "^Y brings the mouse pointer out and puts it away; jumping puts it away too%. Gamepad Unlocked binds it"), "and the page names the button")
	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	eq(box:GetChecked(), false, "the box follows")
	truthy(PageSays(panel, "^Mouse mode is switched off"), "and so do the words")
	SlashCmdList.GAMEPADUNLOCKED("mouse on")
	eq(box:GetChecked(), true, "both ways")
	truthy(PageSays(panel, "^Y brings the mouse pointer out"), "words and all")
end)

test("on a client without a stick pointer the Mouse mode page and a button given the job say so", function()
	M.userBindings = { PADPADDLE1 = "CLICK GamepadUnlockedMouse:LeftButton" }
	SetGamePadCursorControl = nil
	Load()
	local panel = ns.Options.mousePanel
	Open(panel)
	truthy(PageSays(panel, "^This client has no controller mouse pointer, so there is no mouse mode here%.$"), "the page")
	local rows = ButtonRows()
	eq(rows["Paddle 1"]:GetText(), "Mouse pointer on / off (this client has no pointer)", "and the paddle's row")
	M.Tap("PADPADDLE1")
	eq(#M.pointerCalls, 0, "which asks the game for nothing")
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

test("mouse mode switched on in a fight starts when the fight ends", function()
	M.userBindings = { PADPADDLE1 = "CLICK GamepadUnlockedMouse:LeftButton" }
	Load({ mouseMode = false })
	M.EnterCombat()
	SlashCmdList.GAMEPADUNLOCKED("mouse on")
	M.Tap("PADPADDLE1")
	M.Advance(0.02)
	eq(M.PointerVisible(), false, "a button bound to it does nothing yet")
	eq(ns.Mouse:GetHistory().presses, 0, "neither half of the press acted")
	eq(Binding("PADLSTICK"), nil, "so the click buttons were not rebound for a pointer that did not come")
	eq(Binding("PAD4"), "click:GamepadUnlockedKey0_6", "and Y is still a slot")
	M.LeaveCombat()
	eq(Binding("PAD4"), "click:GamepadUnlockedMouse", "when the fight ends Y is the mouse button")
	M.Tap("PADPADDLE1")
	M.Advance(0.02)
	eq(M.PointerVisible(), true, "and the paddle brings the pointer out")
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

test("with mouse mode off, the first pointer the game brings out is explained without a mouse button", function()
	Load({ mouseMode = false })
	M.GameShowsPointer() -- a window needs a pointer
	M.Advance(0.02)
	truthy(Printed("Mouse pointer out%. The right stick moves it; Left stick click is the left click and Right stick click is the right click%. Jumping puts it away%.$"), "the clicks, and the way to put it away")
	eq(Printed("again to put it away"), false, "no button is named for that: there is none")
	eq(ns.db.mouseHintShown, true, "said once, like the other wording")
end)

test("news of the mouse button is not told while mouse mode is switched off", function()
	Load(OldSetup({ enabled = false })) -- given the button at a login with Gamepad Unlocked switched off, so not told yet
	eq(ns.db.mouseNews, "pass", "the news is waiting")
	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	eq(ns.db.roles[6], "action", "Y is a slot")
	ns.db.enabled = true
	M.printed = {}
	M.Fire("ADDON_LOADED", "GamepadUnlocked")
	M.Fire("PLAYER_LOGIN")
	eq(Printed("New:"), false, "and the next login does not call it the mouse button")
end)

test("with the regular action bars as the slots, the page settings say they change nothing and the mouse mode tip leaves the pages out", function()
	Load({ slotSource = "bars" })
	local panel = ns.Options.panel
	Open(panel)
	local function Tip(control)
		GameTooltip.lines = {}
		control:GetScript("OnEnter")(control)
		return GameTooltip.lines[2]
	end
	local nothing = "With the regular action bars as the slots there is one page, so this changes nothing%.$"
	truthy(Tip(TickBox(panel, "Pages")):find(nothing), "the Pages box says so")
	truthy(Tip(TickBox(panel, "Page selector on the bar")):find(nothing), "and the selector's")
	local mouse = Tip(TickBox(panel, "Mouse mode"))
	truthy(mouse:find("Untick it and that button is an ordinary action slot instead: it holds whatever you drop on it%.$"), "the mouse button there is a plain slot")
	eq(mouse:find("LT %+ RT"), nil, "that borrows from nowhere")
	SlashCmdList.GAMEPADUNLOCKED("slots gamepad")
	eq(Tip(TickBox(panel, "Pages")):find("changes nothing"), nil, "on the controller's slots the page settings say no such thing")
	truthy(Tip(TickBox(panel, "Mouse mode")):find("It keeps that in a slot of its own for each page"), "and the mouse mode tip says where the slot keeps its action")
	SlashCmdList.GAMEPADUNLOCKED("slots bars")
	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	eq(ns.Buttons:GetSlot(0, 6), 42, "the slot itself is the sixth of the Bottom Left bar's own")
end)

---------------------------------------------------------------------------
-- The game's own pointer, and the enemy it picks
---------------------------------------------------------------------------
test("the game can be told not to bring its pointer out by itself, and its own settings come back afterwards", function()
	Load()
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

test("the Mouse mode page has a tick box for the game's own pointer, and says what is left of the pointer", function()
	Load()
	local panel = ns.Options.mousePanel
	Open(panel)
	local box = TickBox(panel, "The game may bring the pointer out")
	eq(box:GetChecked(), true, "ticked to begin with")
	box:GetScript("OnEnter")(box)
	truthy(GameTooltip.lines[2]:find("console variables GamePadCursorAutoEnable and GamePadCursorForTargeting are set to 0"), "the tip names what it changes")
	Tick(box, false)
	eq(ns.db.gamePointer, false, "unticked: saved")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "and applied")
	truthy(PageSays(panel, "^Y brings the mouse pointer out and puts it away.*The game is told not to bring the pointer out by itself%. While the pointer is out"), "with mouse mode on the page says the button is the one way left")
	Tick(TickBox(panel, "Mouse mode"), false)
	truthy(PageSays(panel, "^Mouse mode is switched off%..*The game is told not to bring its own pointer out either, so the controller leaves the mouse pointer to your mouse%.$"), "with both off, nothing on the controller takes the pointer")
	Tick(box, true)
	truthy(PageSays(panel, "The game still brings its own pointer out when a window needs one, and the two buttons below are what click then%.$"), "ticked again, the game's own pointer is back")
	SlashCmdList.GAMEPADUNLOCKED("gamepointer off")
	eq(box:GetChecked(), false, "and the box follows what is typed in chat")
end)

test("the game picks only enemies in front of you when asked to, as Gamepad UI mode has it", function()
	Load()
	eq(M.cvars.SoftTargetEnemyArc, "2", "to begin with the game's own setting stands: anywhere around you")
	local panel = ns.Options.panel
	Open(panel)
	local box = TickBox(panel, "Gamepad UI enemy targeting")
	eq(box:GetChecked(), false, "not ticked unless asked for")
	box:GetScript("OnEnter")(box)
	truthy(GameTooltip.lines[2]:find("console variable SoftTargetEnemyArc 1"), "the tip names what it changes")
	truthy(GameTooltip.lines[2]:find("an addon is not allowed to"), "and what it cannot do")
	Tick(box, true)
	eq(ns.db.frontTargeting, true, "ticked: saved")
	eq(M.cvars.SoftTargetEnemyArc, "1", "in front of you")
	eq(ns.db.cvarBackup.SoftTargetEnemyArc, "2", "with the player's own value kept")
	eq(M.cvars.SoftTargetEnemy, "1", "whether the game picks enemies at all is left as it was")
	eq(M.cvars.SoftTargetForce, "1", "and so is whether it makes them your target")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("SoftTargetEnemyArc = 1 %(yours: 2%)"), "status shows both values")
	SlashCmdList.GAMEPADUNLOCKED("front off")
	eq(M.cvars.SoftTargetEnemyArc, "2", "switched off from chat: back to the player's own")
	eq(box:GetChecked(), false, "and the box follows")
	SlashCmdList.GAMEPADUNLOCKED("front on")
	eq(M.cvars.SoftTargetEnemyArc, "1", "and on from chat")
end)

test("saved settings for the game's pointer, the targeting and the buttons to hold that make no sense are dropped", function()
	Load({ gamePointer = "no", frontTargeting = 1, standIns = { Ctrl = "PADRSHOULDER", Alt = "padpaddle1", Shift = 5, Meta = "PADPADDLE2", Bogus = "none" } })
	eq(ns.db.gamePointer, true, "the game's pointer")
	eq(ns.db.frontTargeting, false, "the targeting")
	eq(ns.db.standIns.Ctrl, "PADRSHOULDER", "a button name is kept")
	eq(ns.db.standIns.Alt, nil, "one that is not in capitals is not a button name")
	eq(ns.db.standIns.Shift, nil, "nor is a number")
	eq(ns.db.standIns.Meta, nil, "and only Ctrl, Alt and Shift have a button")
	eq(ns.db.standIns.Bogus, nil, "whatever it says")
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

test("there is a Combinations page, and three ways to it", function()
	Load()
	eq(M.subcategories[3].GetID(), "Combinations", "a third page under Gamepad Unlocked")
	eq(M.subcategories[3].parent, M.category, "in the game's list of addon settings")
	SlashCmdList.GAMEPADUNLOCKED("combos")
	eq(M.opened[#M.opened], "Combinations", "/gpu combos opens it")
	M.opened = {}
	local buttons = ns.Options.buttonsPanel
	Open(buttons)
	local way
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == buttons and frame:GetText() == "Combinations..." then way = frame end
	end
	way:GetScript("OnClick")(way)
	eq(M.opened[#M.opened], "Combinations", "and so does a button on the Other buttons page")
	local main = ns.Options.panel
	Open(main)
	local other
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == main and frame:GetText() == "Other buttons..." then other = frame end
	end
	other:GetScript("OnEnter")(other)
	truthy(GameTooltip.lines[2]:find("Buttons pressed together can have a job as well: that is the Combinations page"), "which the main page points to")
	local _, order = ComboRows()
	eq(table.concat(order, ", "), "Hold as Ctrl, Hold as Alt, Hold as Shift", "the page starts with the three buttons to hold, and no combinations")
	truthy(PageSays(ns.Options.combosPanel, "^No combination has a job yet%.$"), "which it says")
end)

test("out of the box the left bumper is the button to hold, and the left trigger is not", function()
	Load()
	eq(ns.CVars:GetCombinationButton("Ctrl"), "PADLSHOULDER", "the game makes LB its Ctrl key, and Gamepad Unlocked leaves that alone")
	eq(ns.CVars:GetCombinationButton("Alt"), nil, "the game has no button for Alt")
	eq(ns.CVars:GetCombinationButton("Shift"), nil, "and its Shift is the left trigger, which Gamepad Unlocked needs as a trigger")
	eq(M.cvars.GamePadEmulateShift, "none", "so that one is switched off while Gamepad Unlocked is active")
	local rows = ComboRows()
	eq(rows["Hold as Ctrl"]:GetText(), "LB", "the page shows the bumper")
	eq(rows["Hold as Alt"]:GetText(), "No button", "and no button for Alt")
	eq(rows["Hold as Shift"]:GetText(), "No button", "or Shift")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Held for combinations: Ctrl PADLSHOULDER, Alt none, Shift none%. Combinations with a job: none"), "status says the same")
end)

test("the menu of buttons to hold leaves out the buttons Gamepad Unlocked uses itself", function()
	local menus = UseMenus()
	Load()
	local rows = ComboRows()
	rows["Hold as Alt"]:GetScript("OnClick")(rows["Hold as Alt"])
	local labels = {}
	for index, item in ipairs(menus.last.items) do labels[index] = item.text end
	eq(table.concat(labels, " | "), "No button | LB | RB | Back | Start | Paddle 1 | Paddle 2 | Paddle 3 | Paddle 4", "the stick clicks are the two mouse clicks, so they are not offered")
	eq(Selected(menus.last), "No button", "and what is in force is marked")
	SlashCmdList.GAMEPADUNLOCKED("click left padpaddle1")
	SlashCmdList.GAMEPADUNLOCKED("click right padpaddle2")
	rows["Hold as Alt"]:GetScript("OnClick")(rows["Hold as Alt"])
	labels = {}
	for index, item in ipairs(menus.last.items) do labels[index] = item.text end
	eq(table.concat(labels, " | "), "No button | LB | RB | Left stick click | Right stick click | Back | Start | Paddle 3 | Paddle 4", "with the clicks moved to two paddles it is those that are left out")
end)

test("a second button to hold is picked on the page, and the game's own setting comes back when Gamepad Unlocked is switched off", function()
	local menus = UseMenus()
	Load()
	local rows = ComboRows()
	M.printed = {}
	rows["Hold as Alt"]:GetScript("OnClick")(rows["Hold as Alt"])
	Pick(menus.last, "RB")
	eq(ns.db.standIns.Alt, "PADRSHOULDER", "saved")
	eq(M.cvars.GamePadEmulateAlt, "PADRSHOULDER", "and the game is told")
	eq(ns.db.cvarBackup.GamePadEmulateAlt, "none", "with the game's own setting kept for later")
	truthy(Printed("RB is the button to hold as Alt now: hold it and press another button, and the two together are a combination%."), "chat says what it is for")
	eq(rows["Hold as Alt"]:GetText(), "RB", "the page shows it")
	eq(M.KeyDown("PADRSHOULDER"), "modifier", "held, RB is no button press of its own")
	eq(IsAltKeyDown(), true, "it is the Alt key")
	M.KeyUp("PADRSHOULDER")
	eq(IsAltKeyDown(), false, "until it is let go")
	SlashCmdList.GAMEPADUNLOCKED("off")
	eq(M.cvars.GamePadEmulateAlt, "none", "Gamepad Unlocked switched off: the game has no Alt button, as before")
	SlashCmdList.GAMEPADUNLOCKED("on")
	eq(M.cvars.GamePadEmulateAlt, "PADRSHOULDER", "and on again RB is held as Alt again")
	rows["Hold as Alt"]:GetScript("OnClick")(rows["Hold as Alt"])
	M.printed = {}
	Pick(menus.last, "No button")
	eq(ns.db.standIns.Alt, "none", "No button is a choice as well")
	eq(M.cvars.GamePadEmulateAlt, "none", "and RB is a plain button again")
	truthy(Printed("No button is held as Alt now%."), "said")
end)

test("a button is held as one thing at a time", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("hold alt padlshoulder")
	eq(M.cvars.GamePadEmulateAlt, "PADLSHOULDER", "LB chosen as Alt is Alt")
	eq(M.cvars.GamePadEmulateCtrl, "none", "and no longer the game's Ctrl with it")
	eq(ns.CVars:GetCombinationButton("Ctrl"), nil, "no button is held as Ctrl")
	SlashCmdList.GAMEPADUNLOCKED("hold alt none")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "let go of as Alt, it is the game's Ctrl again")
	eq(M.cvars.GamePadEmulateAlt, "none", "and nothing is Alt")
	SlashCmdList.GAMEPADUNLOCKED("hold ctrl padrshoulder")
	SlashCmdList.GAMEPADUNLOCKED("hold shift padrshoulder")
	eq(ns.db.standIns.Ctrl, nil, "a button chosen for a second key gives up the first")
	eq(M.cvars.GamePadEmulateShift, "PADRSHOULDER", "RB is Shift")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "and Ctrl is back with the game's own button")
end)

test("no button at all can be held as Ctrl, and the bumper is then a plain button", function()
	Load()
	eq(M.KeyDown("PADLSHOULDER"), "modifier", "out of the box the bumper is held, not pressed")
	M.KeyUp("PADLSHOULDER")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("hold ctrl none")
	eq(ns.db.standIns.Ctrl, "none", "saved as no button")
	truthy(Printed("No button is held as Ctrl now%."), "and said")
	eq(Problem("was chosen to be held"), false, "which status does not take for a button that went missing")
	eq(M.cvars.GamePadEmulateCtrl, "none", "the game's own setting is switched off")
	eq(ns.db.cvarBackup.GamePadEmulateCtrl, "PADLSHOULDER", "and kept for later")
	eq(M.KeyDown("PADLSHOULDER"), "unbound", "a press of the bumper is a press now")
	M.KeyUp("PADLSHOULDER")
end)

test("a button that is held has no job of its own: choosing one takes its job away, and says so", function()
	local menus = UseMenus()
	Load()
	local jobs = ButtonRows()
	jobs.RB:GetScript("OnClick")(jobs.RB)
	Pick(menus.last, "Jump")
	eq(M.userBindings.PADRSHOULDER, "JUMP", "RB jumps")
	eq(ns.db.plainKeys.PADRSHOULDER, true, "and is a plain button")
	local saved = #M.savedBindings
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("hold alt padrshoulder")
	eq(M.userBindings.PADRSHOULDER, nil, "chosen to be held, its job is gone")
	eq(#M.savedBindings, saved + 1, "which the game is told to keep")
	eq(ns.db.plainKeys.PADRSHOULDER, nil, "and it is no plain button")
	truthy(Printed("RB no longer does this: Jump%. A button that is held for combinations has no job of its own%."), "chat says what was taken away")
	eq(M.cvars.GamePadEmulateAlt, "PADRSHOULDER", "and RB is held as Alt")
	eq(jobs.RB:GetText(), "Stand in for the Alt key", "its row on the Other buttons page says what it is now")
end)

test("a button to hold that is given a job sleeps as one until the job is taken away again", function()
	local menus = UseMenus()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("hold alt padrshoulder")
	local jobs = ButtonRows()
	jobs.RB:GetScript("OnClick")(jobs.RB)
	M.printed = {}
	Pick(menus.last, "Bags")
	eq(M.cvars.GamePadEmulateAlt, "none", "with a job RB is a plain button")
	truthy(Printed("RB now does this: Bags%. It no longer stands in for the Alt key while Gamepad Unlocked is active%."), "chat says both")
	eq(ns.CVars:GetCombinationButton("Alt"), nil, "and the Combinations page has no button for Alt")
	eq(ns.db.standIns.Alt, "PADRSHOULDER", "the choice is kept, though")
	jobs.RB:GetScript("OnClick")(jobs.RB)
	M.printed = {}
	Pick(menus.last, "Nothing")
	eq(M.cvars.GamePadEmulateAlt, "PADRSHOULDER", "without the job it is held as Alt again")
	truthy(Printed("RB has no job of its own now, and stands in for the Alt key again, as you chose on the Combinations page%."), "and chat says whose choice that was")
end)

test("a button Gamepad Unlocked uses itself cannot be held, in a fight nothing changes, and status says when a chosen button is taken", function()
	Load()
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("hold ctrl padrtrigger")
	truthy(Printed("RT is one of the buttons Gamepad Unlocked uses itself, so it cannot be held for combinations%."), "a trigger is refused")
	SlashCmdList.GAMEPADUNLOCKED("hold ctrl padlstick")
	truthy(Printed("Left stick click is one of the buttons Gamepad Unlocked uses itself"), "and so is a click button")
	SlashCmdList.GAMEPADUNLOCKED("hold ctrl f")
	truthy(Printed("F is not a button of the controller%. They go by the game's names for them, such as PADRSHOULDER or PADPADDLE1; none is for no button%."), "and a key of the keyboard is no button to hold")
	eq(ns.db.standIns.Ctrl, nil, "nothing was saved")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "and nothing changed")
	M.EnterCombat()
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("hold alt padrshoulder")
	truthy(Printed("Combination buttons cannot be changed in combat%."), "refused in a fight")
	eq(ns.db.standIns.Alt, nil, "with nothing saved")
	M.LeaveCombat()
	SlashCmdList.GAMEPADUNLOCKED("hold alt padrshoulder")
	eq(Problem("was chosen to be held"), false, "a button that is held is no problem")
	SlashCmdList.GAMEPADUNLOCKED("key rt padrshoulder")
	eq(M.cvars.GamePadEmulateAlt, "none", "made a trigger afterwards, RB is not held")
	truthy(Problem("RB was chosen to be held as Alt, but Gamepad Unlocked uses that button itself or it has a job of its own, so it is not held for combinations%."), "and status says why")
end)

test("a button the player made a stand-in by hand is shown, and can be changed", function()
	local menus = UseMenus()
	M.cvars.GamePadEmulateAlt = "PADSOCIAL"
	Load()
	eq(ns.CVars:GetCombinationButton("Alt"), "PADSOCIAL", "it is the button held as Alt")
	local rows = ComboRows()
	eq(rows["Hold as Alt"]:GetText(), "PADSOCIAL", "and the page shows it, by the only name there is for it")
	rows["Hold as Alt"]:GetScript("OnClick")(rows["Hold as Alt"])
	eq(Selected(menus.last), "PADSOCIAL", "it is in the menu, marked")
	Pick(menus.last, "Paddle 4")
	eq(M.cvars.GamePadEmulateAlt, "PADPADDLE4", "another can be picked")
	eq(ns.db.cvarBackup.GamePadEmulateAlt, "PADSOCIAL", "and the player's own is kept for when Gamepad Unlocked is off")
end)

test("two buttons pressed together are given a job, and in play the combination wins over the button alone", function()
	local menus = UseMenus()
	M.lockActionBars = false
	Load()
	local panel = ns.Options.combosPanel
	Open(panel)
	eq(PressTogether(panel, { "PADLSHOULDER" }, "PADDRIGHT"), "caught", "the page hears the two together")
	eq(ns.Options.caughtCombo, "CTRL-PADDRIGHT", "by the name the game gives them")
	eq(ns.Options.comboCatcher:IsShown(), false, "one combination ends the listening")
	local rows, order = ComboRows()
	eq(order[4], "LB + D-pad Right", "it has a row, named by the buttons")
	local row = rows["LB + D-pad Right"]
	eq(row:GetText(), "Nothing", "with no job yet")
	eq(PageSays(panel, "^No combination has a job yet%.$"), false, "the page no longer says there is none")
	row:GetScript("OnEnter")(row)
	eq(GameTooltip.lines[1], "LB + D-pad Right", "the tooltip is headed by the same name")
	truthy(GameTooltip.lines[2]:find("What these buttons do when they are pressed together%..*where the combination is spelled CTRL%-PADDRIGHT%."), "and says how the game spells it")
	row:GetScript("OnClick")(row)
	eq(menus.last.items[1].text, "Nothing", "the menu is the one every button has")
	M.printed = {}
	Pick(menus.last, "Gamepad Unlocked: next page")
	eq(M.userBindings["CTRL-PADDRIGHT"], "CLICK GamepadUnlockedPageNext:LeftButton", "a key binding of the player's own")
	eq(M.savedBindings[#M.savedBindings], 2, "saved for this character")
	truthy(Printed("LB %+ D%-pad Right now does this: Gamepad Unlocked: next page%.$"), "chat says so")
	eq(ns.db.plainKeys["CTRL-PADDRIGHT"], nil, "a combination is not a button to keep plain")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "and the bumper stays a button to hold")
	eq(row:GetText(), "Gamepad Unlocked: next page", "the row shows the job")
	rows, order = ComboRows()
	eq(table.concat(order, ", ", 4), "LB + D-pad Right", "and with a job it is still listed once")

	M.used = {}
	M.KeyDown("PADLSHOULDER")
	M.Tap("PADDRIGHT")
	M.KeyUp("PADLSHOULDER")
	ShowsPage(2, "LB + D-pad Right turns the page")
	eq(Used(), "", "and does not cast what is on D-pad Right")
	M.Tap("PADDRIGHT")
	eq(Used(), "211", "D-pad Right alone casts its slot, on the page now showing")
	ShowsPage(2, "and turns nothing")
	M.EnterCombat()
	M.KeyDown("PADLSHOULDER")
	M.Tap("PADDRIGHT")
	M.KeyUp("PADLSHOULDER")
	ShowsPage(3, "in a fight the combination works as well")
	M.used = {}
	M.KeyDown("PADLSHOULDER")
	M.Tap("PADDUP")
	M.KeyUp("PADLSHOULDER")
	eq(Used(), "238", "a combination that has no job of its own is the button alone")
	M.LeaveCombat()
end)

test("three buttons together: two are held, and each combination is its own", function()
	local menus = UseMenus()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("hold alt padrshoulder")
	local panel = ns.Options.combosPanel
	Open(panel)
	PressTogether(panel, { "PADLSHOULDER", "PADRSHOULDER" }, "PADDLEFT")
	eq(ns.Options.caughtCombo, "ALT-CTRL-PADDLEFT", "the game spells Alt before Ctrl")
	local rows, order = ComboRows()
	eq(order[4], "LB + RB + D-pad Left", "the row names the buttons in the order they sit on the controller")
	rows[order[4]]:GetScript("OnClick")(rows[order[4]])
	Pick(menus.last, "Gamepad Unlocked: previous page")
	PressTogether(panel, { "PADLSHOULDER" }, "PADDUP")
	rows, order = ComboRows()
	eq(order[4], "LB + D-pad Up", "the one just pressed comes first")
	eq(order[5], "LB + RB + D-pad Left", "and the one with a job stays listed")
	rows["LB + D-pad Up"]:GetScript("OnClick")(rows["LB + D-pad Up"])
	Pick(menus.last, "Target party member 1")
	eq(M.userBindings["CTRL-PADDUP"], "CLICK GamepadUnlockedPartyPlace1:LeftButton", "a party member is a job like any other, done by Gamepad Unlocked's own button")

	M.KeyDown("PADLSHOULDER")
	M.KeyDown("PADRSHOULDER")
	M.Tap("PADDLEFT")
	M.KeyUp("PADRSHOULDER")
	M.KeyUp("PADLSHOULDER")
	ShowsPage(3, "LB + RB + D-pad Left turns the page back, from 1 round to 3")
	M.used, M.commands = {}, {}
	M.KeyDown("PADLSHOULDER")
	M.Tap("PADDLEFT")
	eq(Used(), "237", "LB + D-pad Left is another combination, with no job: the D-pad casts")
	M.Tap("PADDUP")
	M.KeyUp("PADLSHOULDER")
	eq(table.concat(M.targeted, ","), "", "LB + D-pad Up with nobody in the party targets nobody")
	ShowsPage(3, "and neither turned a page")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("status")
	truthy(Printed("Held for combinations: Ctrl PADLSHOULDER, Alt PADRSHOULDER, Shift none%. Combinations with a job: ALT%-CTRL%-PADDLEFT = CLICK GamepadUnlockedPagePrev:LeftButton, CTRL%-PADDUP = CLICK GamepadUnlockedPartyPlace1:LeftButton"), "status lists them as the game spells them")
end)

test("the list shows every combination of controller buttons that has a job, wherever it was given", function()
	local menus = UseMenus()
	M.userBindings = {
		["CTRL-PADDDOWN"] = "TOGGLEWORLDMAP",                     -- made in the game's Key Bindings screen
		["CTRL-PAD1"] = "CLICK GamepadUnlockedMouse:LeftButton",       -- Gamepad Unlocked's own, which that screen does not list
		["CTRL-F"] = "OPENALLBAGS",                                -- of the keyboard: not this page's business
		["SHIFT-PADPADDLE1"] = "CLICK SomeAddonButton:LeftButton", -- another addon's, which nothing here can find
		PADPADDLE2 = "JUMP",                                       -- one button, not a combination
	}
	Load()
	local rows, order = ComboRows()
	eq(table.concat(order, ", ", 4), "LB + A, LB + D-pad Down", "the two that can be found, in the game's order")
	eq(rows["LB + A"]:GetText(), "Mouse pointer on / off", "with their jobs")
	eq(rows["LB + D-pad Down"]:GetText(), "World map", "both")
	rows["LB + D-pad Down"]:GetScript("OnClick")(rows["LB + D-pad Down"])
	Pick(menus.last, "Nothing")
	eq(M.userBindings["CTRL-PADDDOWN"], nil, "a job is taken away like any other")
	rows, order = ComboRows()
	eq(table.concat(order, ", ", 4), "LB + A", "and the combination leaves the list")
	M.userBindings["CTRL-PADDLEFT"] = "JUMP" -- the player binds one in the game's own screen while this page is open
	M.Fire("UPDATE_BINDINGS")
	rows, order = ComboRows()
	eq(table.concat(order, ", ", 4), "LB + A, LB + D-pad Left", "which the list picks up")
	SlashCmdList.GAMEPADUNLOCKED("hold ctrl padpaddle3")
	rows, order = ComboRows()
	eq(table.concat(order, ", ", 4), "Paddle 3 + A, Paddle 3 + D-pad Left", "and the names follow the button that is held")
	SlashCmdList.GAMEPADUNLOCKED("hold ctrl none")
	rows, order = ComboRows()
	eq(table.concat(order, ", ", 4), "Ctrl + A, Ctrl + D-pad Left", "with no button to hold they are named for the key")
end)

test("more combinations than the page has rows for are counted, not dropped without a word", function()
	M.userBindings = {}
	for index, key in ipairs({ "PADDUP", "PADDDOWN", "PADDLEFT", "PADDRIGHT", "PAD1", "PAD2", "PAD3", "PAD4", "PADPADDLE1", "PADPADDLE2", "PADPADDLE3", "PADPADDLE4" }) do
		M.userBindings["CTRL-" .. key] = "ACTIONBUTTON" .. index
	end
	Load()
	local _, order = ComboRows()
	eq(#order, 13, "the three buttons to hold and ten combinations")
	truthy(PageSays(ns.Options.combosPanel, "^2 more are not shown here%. The game's Key Bindings screen has them all%.$"), "and a line for the rest")
	M.userBindings["CTRL-PADPADDLE4"] = nil
	M.userBindings["CTRL-PADPADDLE3"] = nil
	M.Fire("UPDATE_BINDINGS")
	eq(PageSays(ns.Options.combosPanel, "more are not shown"), false, "which goes when they all fit")
end)

test("the Combinations page says so when what was pressed is no combination of controller buttons", function()
	Load()
	local panel = ns.Options.combosPanel
	Open(panel)
	M.printed = {}
	PressTogether(panel, {}, "PADDRIGHT")
	truthy(Printed("That was D%-pad Right on its own%. Hold LB and press another button with it%."), "one button: it names the button to hold")
	eq(ns.Options.caughtCombo, nil, "and takes nothing")
	SlashCmdList.GAMEPADUNLOCKED("hold ctrl none")
	M.printed = {}
	PressTogether(panel, {}, "PADDRIGHT")
	truthy(Printed("That was D%-pad Right on its own%. No button is set to be held yet: pick one above%."), "with no button to hold, it says to pick one")
	M.printed = {}
	PressTogether(panel, { "LCTRL" }, "F")
	truthy(Printed("That one ends in a key of the keyboard%. This page is for the controller's buttons"), "the keyboard's combinations belong to the game's own screen")
	eq(ns.Options.caughtCombo, nil, "nothing taken")
	local start
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == panel and frame:GetText() == "Press one..." then start = frame end
	end
	M.EnterCombat()
	M.printed = {}
	start:GetScript("OnClick")(start)
	eq(ns.Options.comboCatcher:IsShown(), false, "no listening in a fight")
	truthy(Printed("Key bindings cannot be changed in combat"), "with the reason")
	M.LeaveCombat()
end)

test("the Other buttons page hears a combination too, and does not take it for one of Gamepad Unlocked's buttons", function()
	local menus = UseMenus()
	Load()
	local rows = ButtonRows()
	PressTogether(ns.Options.buttonsPanel, { "PADLSHOULDER" }, "PAD1")
	eq(ns.db.extraKeys[1], "CTRL-PAD1", "LB + A is heard as one")
	local row = ExtraKeyRows()[1]
	eq(row:GetText(), "Nothing", "it has no job, and is not Gamepad Unlocked's A")
	row:GetScript("OnClick")(row)
	Pick(menus.last, "Ping (hold for the wheel)")
	eq(M.userBindings["CTRL-PAD1"], "TOGGLEPINGLISTENER", "and takes one: the game's own Ping key")
	M.commands = {}
	M.KeyDown("PADLSHOULDER")
	M.Tap("PAD1")
	M.KeyUp("PADLSHOULDER")
	eq(M.commands[1][1] .. " " .. M.commands[1][2], "TOGGLEPINGLISTENER down", "the game is given the press")
	eq(M.commands[2][1] .. " " .. M.commands[2][2], "TOGGLEPINGLISTENER up", "and the release, which is what sends a ping")
	M.printed = {}
	rows.LB:GetScript("OnClick")(rows.LB)
	PressTogether(ns.Options.buttonsPanel, {}, "PAD1")
	row = ExtraKeyRows()[2]
	row:GetScript("OnClick")(row)
	truthy(Printed("A is Gamepad Unlocked's A, so a key binding on it would never be reached%..*held together with another button it can have a job, on the Combinations page%."), "A alone is still Gamepad Unlocked's, and the page says where a combination goes")
end)

test("the right stick click can be given the Ping key", function()
	local menus = UseMenus()
	Load()
	local rows = ButtonRows()
	rows["Right stick click"]:GetScript("OnClick")(rows["Right stick click"])
	Pick(menus.last, "Ping (hold for the wheel)")
	eq(M.userBindings.PADRSTICK, "TOGGLEPINGLISTENER", "bound to the game's own command")
	M.commands = {}
	M.Tap("PADRSTICK")
	eq(#M.commands, 2, "a press and a release go to the game")
	M.Tap("PAD4") -- the pointer comes out: the stick click is the right mouse button for as long
	M.Advance(0.02)
	eq(Binding("PADRSTICK"), "cmd:TURNORACTION", "while the pointer is out it clicks instead")
	M.Tap("PAD4")
	M.Advance(0.02)
	M.commands = {}
	M.Tap("PADRSTICK")
	eq(M.commands[1][1], "TOGGLEPINGLISTENER", "and pings again when the pointer is away")
end)

test("every control on the Combinations page has a tooltip, with and without combinations", function()
	M.userBindings = { ["CTRL-PADDDOWN"] = "TOGGLEWORLDMAP" }
	Load()
	local panel = ns.Options.combosPanel
	Open(panel)
	local function HoverAll(what)
		local seen = 0
		for index, control in ipairs(Hoverable(panel)) do
			if control:IsShown() then
				GameTooltip.lines = {}
				control:GetScript("OnEnter")(control)
				eq(type(GameTooltip.lines[1]), "string", what .. ", control " .. index .. ": a title")
				truthy(GameTooltip.lines[1] ~= "", what .. ", control " .. index .. ": a title that says something")
				eq(type(GameTooltip.lines[2]), "string", what .. ", control " .. index .. ": an explanation")
				control:GetScript("OnLeave")(control)
				seen = seen + 1
			end
		end
		return seen
	end
	eq(HoverAll("with one"), 5, "three buttons to hold, the one that listens, and the combination")
	M.userBindings["CTRL-PADDDOWN"] = nil
	M.Fire("UPDATE_BINDINGS")
	eq(HoverAll("with none"), 4, "and without the combination")
	eq(#M.luaErrors, 0, "hovering raises nothing")
end)

test("the other buttons and the combinations are the account's: every character has the same", function()
	GamepadUnlockedKeysDB = nil
	M.userBindings = { PADLSTICK = "TOGGLEAUTORUN" }
	Load()
	eq(GamepadUnlockedKeysDB.jobs.PADLSTICK, "TOGGLEAUTORUN", "the first character played is what the account starts from")
	ns.Options.Bind("PADRSHOULDER", "CLICK GamepadUnlockedPageNext:LeftButton")
	ns.Options.Bind("CTRL-PADDRIGHT", "CLICK GamepadUnlockedPageNext:LeftButton")
	ns.Options.SetHold("Alt", "PADPADDLE1")
	eq(GamepadUnlockedKeysDB.jobs.PADRSHOULDER, "CLICK GamepadUnlockedPageNext:LeftButton", "a job given on the Other buttons page is the account's at once")
	eq(GamepadUnlockedKeysDB.jobs["CTRL-PADDRIGHT"], "CLICK GamepadUnlockedPageNext:LeftButton", "a combination's too")
	eq(GamepadUnlockedKeysDB.standIns.Alt, "PADPADDLE1", "and the buttons to hold")
	M.userBindings.PADBACK = "TOGGLEWORLDMAP" -- given in the game's Key Bindings screen
	M.Fire("PLAYER_LOGOUT")
	eq(GamepadUnlockedKeysDB.jobs.PADBACK, "TOGGLEWORLDMAP", "one given in the game's own screen is written down on the way out")

	-- A second character, with keys of its own from before.
	local account = GamepadUnlockedKeysDB
	M.playerName, M.class = "Second", "MAGE"
	M.userBindings = { PADRSHOULDER = "TARGETNEARESTENEMY", PADRSTICK = "JUMP" }
	M.savedBindings = {}
	ns.Options.keysApplied = false -- a login starts the addon afresh
	OtherCharacter({})
	M.Fire("PLAYER_ENTERING_WORLD")
	eq(GamepadUnlockedKeysDB, account, "the account's are not replaced by a character that comes later")
	eq(M.userBindings.PADRSHOULDER, "CLICK GamepadUnlockedPageNext:LeftButton", "it has the account's job on a button")
	eq(M.userBindings["CTRL-PADDRIGHT"], "CLICK GamepadUnlockedPageNext:LeftButton", "the account's combinations")
	eq(M.userBindings.PADLSTICK, "TOGGLEAUTORUN", "every other button's job")
	eq(M.userBindings.PADRSTICK, nil, "and none the account does not have")
	eq(ns.db.standIns.Alt, "PADPADDLE1", "the same buttons to hold")
	eq(M.cvars.GamePadEmulateAlt, "PADPADDLE1", "in force at once")
	eq(M.savedBindings[#M.savedBindings], 2, "saved with this character's bindings")

	ns.Options.Bind("PADLSTICK", "")
	eq(GamepadUnlockedKeysDB.jobs.PADLSTICK, nil, "a job taken away on one character is taken away for the account")
	M.playerName = nil
end)

test("a button held as Shift makes combinations as well", function()
	local menus = UseMenus()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("hold shift padpaddle1")
	eq(M.cvars.GamePadEmulateShift, "PADPADDLE1", "the paddle is the Shift key while it is held, not the left trigger")
	local panel = ns.Options.combosPanel
	Open(panel)
	PressTogether(panel, { "PADPADDLE1" }, "PADDUP")
	eq(ns.Options.caughtCombo, "SHIFT-PADDUP", "heard as the game spells it")
	local rows, order = ComboRows()
	eq(order[4], "Paddle 1 + D-pad Up", "and named by its buttons")
	rows[order[4]]:GetScript("OnClick")(rows[order[4]])
	Pick(menus.last, "Target party member 2")
	PressTogether(panel, { "PADLSHOULDER", "PADPADDLE1" }, "PADDUP")
	eq(ns.Options.caughtCombo, "CTRL-SHIFT-PADDUP", "with the bumper too: Ctrl is spelled before Shift")
	rows, order = ComboRows()
	eq(table.concat(order, ", ", 4), "LB + Paddle 1 + D-pad Up, Paddle 1 + D-pad Up", "three buttons together are another combination")
	M.commands = {}
	M.KeyDown("PADPADDLE1")
	M.Tap("PADDUP")
	M.KeyUp("PADPADDLE1")
	eq(M.userBindings["SHIFT-PADDUP"], "CLICK GamepadUnlockedPartyPlace2:LeftButton", "Paddle 1 + D-pad Up has its job")
end)

test("switching mouse mode off says where the game's own pointer is switched off, unless it is off or there is none", function()
	Load()
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	truthy(Printed("Mouse mode is off%. The game still brings its own pointer out when a window opens: to stop that too, untick \"The game may bring the pointer out\" on the Mouse mode page, or type /gpu gamepointer off%.$"), "told about the second switch")
	SlashCmdList.GAMEPADUNLOCKED("mouse on")
	SlashCmdList.GAMEPADUNLOCKED("gamepointer off")
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	eq(Printed("The game still brings its own pointer out"), false, "not told when the game's pointer is switched off already")
end)

test("a client without a stick pointer is told nothing about the game's pointer when mouse mode is switched off", function()
	SetGamePadCursorControl = nil
	Load()
	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	eq(Printed("The game still brings its own pointer out"), false, "there is no pointer to speak of")
	eq(ns.db.roles[6], "action", "and Y is a slot all the same")
end)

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

test("Target party member 1 to 4 go by the order the party frames show, not the game's numbering", function()
	local menus = UseMenus()
	-- Sorted by role and then name, the frames show the party as 1, 3, 4, 2: the game's own
	-- Target party member 2 hit the fourth frame, 3 the second and 4 the third.
	local header = PartyFrames({ "player", "party1", "party3", "party4", "party2" })
	Load()
	local rows = ButtonRows()
	for place, button in ipairs({ "Paddle 1", "Paddle 2", "Paddle 3", "Paddle 4" }) do
		rows[button]:GetScript("OnClick")(rows[button])
		Pick(menus.last, "Target party member " .. place)
	end
	eq(M.userBindings.PADPADDLE2, "CLICK GamepadUnlockedPartyPlace2:LeftButton", "a click on Gamepad Unlocked's own button")
	eq(GetBindingName(M.userBindings.PADPADDLE2), "Gamepad Unlocked: target party member 2 (as the party frames show)", "named for the Key Bindings screen")

	M.units = { party1 = true, party2 = true, party3 = true, party4 = true }
	M.EnterCombat()
	local function Targeted() return table.concat(M.targeted, ",") end
	for _, key in ipairs({ "PADPADDLE1", "PADPADDLE2", "PADPADDLE3", "PADPADDLE4" }) do
		M.Tap(key)
	end
	eq(Targeted(), "party1,party3,party4,party2", "each the one in that place on screen, in a fight, the player's own frame passed over")
	M.targeted = {}
	M.LeaveCombat()
	ns.Options.Bind("PADPADDLE5", ns.Bindings.PARTY_COMMANDS.GAMEPADUNLOCKED_PARTYNEXT)
	M.EnterCombat()
	for _ = 1, 5 do M.Tap("PADPADDLE5") end
	eq(Targeted(), "party1,party3,party4,party2,party1", "next goes down the frames too")

	M.targeted = {}
	M.LeaveCombat()
	header:Hide()
	M.EnterCombat()
	M.Tap("PADPADDLE2")
	eq(Targeted(), "party2", "with the party frames not on screen it is the game's numbering")
	M.LeaveCombat()
	eq(#M.luaErrors, 0, "and nothing was blocked")
end)

test("party frames an addon makes after Gamepad Unlocked are found as the party changes", function()
	Load()
	ns.Options.Bind("PADPADDLE1", ns.Bindings.PARTY_COMMANDS.TARGETPARTYMEMBER1)
	M.units = { party1 = true, party2 = true }
	PartyFrames({ "party2", "player", "party1" })
	M.Fire("GROUP_ROSTER_UPDATE")
	M.Tap("PADPADDLE1")
	eq(table.concat(M.targeted, ","), "party2", "the first frame on screen")
end)

test("other buttons and combinations given the game's Target party member keep their place, by the frames now", function()
	GamepadUnlockedKeysDB = { jobs = { ["CTRL-PADDUP"] = "TARGETPARTYMEMBER3", PADPADDLE1 = "JUMP" }, extraKeys = {}, plainKeys = {}, standIns = {} }
	Load()
	eq(M.userBindings["CTRL-PADDUP"], "CLICK GamepadUnlockedPartyPlace3:LeftButton", "the account's combination moves to Gamepad Unlocked's own button")
	eq(M.userBindings.PADPADDLE1, "JUMP", "and nothing else changes")
end)

test("four jobs step through the party in a fight, skipping the places nobody is in", function()
	local menus = UseMenus()
	Load()
	eq(GetBindingName(ns.Bindings.PARTY_COMMANDS.GAMEPADUNLOCKED_PARTYNEXT), "Gamepad Unlocked: target next party member", "named for the Key Bindings screen")
	ns.Options:OpenRoleMenu(ns.Buttons.action[2][1], 1, 2)
	Pick(menus.last, "Target next party member")
	eq(ns.Layout.GetRole(2, 1), "cmd:GAMEPADUNLOCKED_PARTYNEXT", "a button on the bar takes the job")
	local rows = ButtonRows()
	rows["Paddle 1"]:GetScript("OnClick")(rows["Paddle 1"])
	Pick(menus.last, "Target previous party member")
	eq(M.userBindings.PADPADDLE1, "CLICK GamepadUnlockedPartyPrev:LeftButton", "and so does any other button, as a click on Gamepad Unlocked's own")
	truthy(ns.Bindings:IsOwnCommand(M.userBindings.PADPADDLE1), "which counts as one of Gamepad Unlocked's commands")
	truthy(ns.Options.Bind("PADPADDLE2", ns.Bindings.PARTY_COMMANDS.GAMEPADUNLOCKED_PARTYFIRST), "first")
	truthy(ns.Options.Bind("PADPADDLE3", ns.Bindings.PARTY_COMMANDS.GAMEPADUNLOCKED_PARTYLAST), "last")

	M.units = { party2 = true, party4 = true }
	M.EnterCombat()
	M.Tap("PADRTRIGGER")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedPartyNext", "the bar button clicks the secure party button")
	local function Targeted() return table.concat(M.targeted, ",") end
	M.Tap("PADPADDLE1")
	eq(Targeted(), "party4", "previous, with nobody picked yet, is the last member there is")
	M.Tap("PADDLEFT")
	eq(Targeted(), "party4,party2", "next goes round to the first, past the empty place")
	M.Tap("PADDLEFT")
	eq(Targeted(), "party4,party2,party4", "and on past another")
	M.Tap("PADPADDLE2")
	M.Tap("PADPADDLE3")
	eq(Targeted(), "party4,party2,party4,party2,party4", "first and last, one target a press")
	M.Tap("PADPADDLE1")
	eq(Targeted(), "party4,party2,party4,party2,party4,party2", "previous goes on from the member picked last")
	M.units = {}
	M.Tap("PADDLEFT")
	M.Tap("PADPADDLE2")
	eq(#M.targeted, 6, "with no party nothing is targeted")
	M.LeaveCombat()
	eq(#M.luaErrors, 0, "and nothing was blocked")
end)

test("the player's own pick of layouts changes with the stance on the stance page, two trigger sets at most", function()
	M.class = "DRUID"
	M.lastGamepadSlot = 360
	Load()
	local function Slot(set, index) return ns.Buttons:GetSlot(set, index) end
	local caster = { [0] = Slot(0, 1), Slot(1, 1), Slot(2, 1), Slot(3, 1) }
	SlashCmdList.GAMEPADUNLOCKED("stance custom lt both")
	eq(ns.db.stanceSet, "custom", "the choice is the player's own pick")
	eq(ns.db.stanceLT and ns.db.stanceBoth and not ns.db.stanceRT and not ns.db.stanceMain, true, "the two layouts named, and no other")
	truthy(Printed("Changes with your stance or form: LT set and LT %+ RT set, on page 1%."), "said back")

	M.EnterCombat()
	M.ShapeshiftTo("Cat Form")
	local bar = M.bonusbar
	eq(Slot(1, 1), 181 + 84 + (bar - 1) * 8, "the left set is kept in the controller's stance bar")
	eq(Slot(3, 1), 73 + (bar - 1) * 12, "the both-triggers set in the regular bar's stance slots")
	eq(Slot(2, 1), caster[2], "the right set, not picked, stays as it is")
	eq(Slot(0, 1), caster[0], "and so does Main")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Slot(1, 1), caster[1] + 28, "page 2 is the same in every stance: the left set shows its page 2 slot")
	eq(Slot(3, 1), caster[3] + 28, "and the both-triggers set too")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Slot(1, 1), 181 + 84 + (bar - 1) * 8, "back on page 1 the left set changes again")
	M.ShapeshiftTo(nil)
	M.LeaveCombat()

	M.printed = {}
	SlashCmdList.GAMEPADUNLOCKED("stance custom main lt rt both")
	truthy(Printed("Only two of LT, RT and LT %+ RT can change with your stance or form"), "a third trigger set is said to be one too many")
	eq(ns.db.stanceLT and ns.db.stanceRT and ns.db.stanceMain and not ns.db.stanceBoth, true, "and the last of the three is left out")
end)

test("picked as a layout, Main changes with the form on the stance page alone", function()
	M.class = "DRUID"
	M.lastGamepadSlot = 360
	Load()
	local function Slots(set)
		local slots = {}
		for index = 1, 8 do slots[index] = tostring(ns.Buttons:GetSlot(set, index)) end
		return table.concat(slots, " ")
	end
	local caster = Slots(0)
	M.ShapeshiftTo("Bear Form")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Slots(0), "305 306 307 308 309 310 311 312", "with a ready-made choice Main changes on every page")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	M.ShapeshiftTo(nil)

	SlashCmdList.GAMEPADUNLOCKED("stance custom main")
	M.EnterCombat()
	M.ShapeshiftTo("Bear Form")
	eq(Slots(0), "305 306 307 308 309 310 311 312", "on the stance page Bear has its own eight")
	eq(Binding("PAD1"), "click:GamepadUnlockedKey0_8", "and the form's button takes the key")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(ns.Buttons:GetSlot(0, 1), 181 + 28, "on page 2 Main is the caster's page 2, bear or not")
	eq(Binding("PAD1"), "cmd:JUMP", "with the caster's commands")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Slots(0), "305 306 307 308 309 310 311 312", "and back on page 1 it is Bear's again")
	M.ShapeshiftTo(nil)
	eq(Slots(0), caster, "out of the form, the caster's")
	M.LeaveCombat()

	SlashCmdList.GAMEPADUNLOCKED("stance custom rt")
	M.ShapeshiftTo("Bear Form")
	eq(Slots(0), caster, "with Main not picked it never changes")
	M.ShapeshiftTo(nil)
end)

test("each page has its own ticks for what changes with the stance or form", function()
	M.class = "DRUID"
	M.lastGamepadSlot = 360
	Load()
	local function Slots(set)
		local slots = {}
		for index = 1, 8 do slots[index] = tostring(ns.Buttons:GetSlot(set, index)) end
		return table.concat(slots, " ")
	end
	SlashCmdList.GAMEPADUNLOCKED("stance custom")
	local O = ns.Options.internal
	local caster = { Slots(0), nil, nil }
	O.ToggleStanceLayout("stanceLT")
	eq(ns.Layout.GetStanceFlags(nil, 1).stanceLT, true, "LT ticked on page 1")
	eq(ns.Layout.GetStanceFlags(nil, 2).stanceLT or ns.Layout.GetStanceFlags(nil, 3).stanceLT, false, "and not on pages 2 and 3")
	SlashCmdList.GAMEPADUNLOCKED("page 3")
	O.ToggleStanceLayout("stanceMain")
	eq(ns.Layout.GetStanceFlags(nil, 3).stanceMain, true, "Main ticked on page 3")
	eq(ns.Layout.GetStanceFlags(nil, 1).stanceMain or ns.Layout.GetStanceFlags(nil, 2).stanceMain, false, "and not on pages 1 and 2")
	truthy(ns.Layout.DescribeStance():find("LT set, on page 1; Main, on page 3"), "described page by page")
	local page3 = Slots(0)
	SlashCmdList.GAMEPADUNLOCKED("page 1")
	local lt1 = ns.Buttons:GetSlot(1, 1)

	M.EnterCombat()
	M.ShapeshiftTo("Bear Form")
	local bar = M.bonusbar
	eq(ns.Buttons:GetSlot(1, 1), 181 + 84 + (bar - 1) * 8, "page 1 in Bear: the left set changes")
	eq(Slots(0), caster[1], "and Main does not")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(ns.Buttons:GetSlot(1, 1), lt1 + 28, "page 2 in Bear: nothing changes")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Slots(0), "305 306 307 308 309 310 311 312", "page 3 in Bear: Main is Bear's own eight")
	eq(ns.Buttons:GetSlot(1, 1), lt1 + 56, "and the left set does not change there")
	M.ShapeshiftTo(nil)
	eq(Slots(0), page3, "out of the form, page 3 is its own again")
	M.LeaveCombat()

	SlashCmdList.GAMEPADUNLOCKED("page 1")
	O.ToggleStanceLayout("stanceLT")
	eq(ns.db.stanceLT, false, "unticked on its only page, the left set no longer changes anywhere")
	eq(ns.Layout.GetStanceFlags(nil, 3).stanceMain, true, "and page 3 keeps Main")
end)

test("a pick saved before the ticks were by page stays on the stance page", function()
	M.class = "DRUID"
	M.lastGamepadSlot = 360
	Load({ stanceSet = "custom", stancePicked = true, stanceMain = true, stanceLT = true, jobsPaged = true })
	eq(ns.Layout.GetStanceFlags(nil, 1).stanceMain and ns.Layout.GetStanceFlags(nil, 1).stanceLT, true, "on page 1, the stance page")
	eq(ns.Layout.GetStanceFlags(nil, 2).stanceMain or ns.Layout.GetStanceFlags(nil, 3).stanceLT, false, "and nowhere else")
end)

test("the stance menu has a tick for each of the four layouts, which starts from what changes now", function()
	M.class = "DRUID"
	M.lastGamepadSlot = 360
	local menus = UseMenus()
	local makeMenu = MenuUtil.CreateContextMenu
	MenuUtil.CreateContextMenu = function(owner, generator)
		makeMenu(owner, function(frame, root)
			function root:CreateCheckbox(text, isSelected, onToggle)
				self.items[#self.items + 1] = { text = text, isSelected = isSelected, onSelect = onToggle, check = true }
			end
			generator(frame, root)
		end)
	end
	Load()
	SlashCmdList.GAMEPADUNLOCKED("stance rt")
	local button = StanceButton()
	eq(button:GetText(), "Main, RT", "the button names the layouts that change now")
	button:GetScript("OnClick")(button)
	local labels, ticked = {}, {}
	for _, item in ipairs(menus.last.items) do
		labels[#labels + 1] = item.text
		if item.check and item.isSelected() then ticked[#ticked + 1] = item.text end
	end
	eq(table.concat(labels, " | "), "Main | LT | RT | LT + RT", "the four layouts by name, and nothing that picks for the player")
	eq(table.concat(ticked, " | "), "Main | RT", "ticked as the choice in force has them")

	Pick(menus.last, "LT")
	eq(ns.db.stanceSet, "custom", "a tick makes the pick the player's own")
	eq(ns.db.stanceMain and ns.db.stanceLT and ns.db.stanceRT and not ns.db.stanceBoth, true, "the left set is added to what changed already")
	eq(button:GetText(), "Main, LT, RT", "the button names the layouts that are ticked")
	M.printed = {}
	Pick(menus.last, "LT + RT")
	truthy(Printed("Untick one of them first"), "a third trigger set is refused")
	eq(ns.db.stanceBoth, false, "and not ticked")
	Pick(menus.last, "RT")
	Pick(menus.last, "LT + RT")
	eq(ns.db.stanceLT and ns.db.stanceBoth and not ns.db.stanceRT, true, "with one unticked there is room for it")
	eq(button:GetText(), "Main, LT, LT + RT", "and the button follows")
	Pick(menus.last, "Main")
	Pick(menus.last, "LT")
	Pick(menus.last, "LT + RT")
	eq(button:GetText(), "Nothing", "with all four unticked nothing changes on this page")
	eq(#ns.Layout.GetStanceGroups(), 0, "no trigger layout")
	eq(ns.Layout.GetStanceFlags(nil, 2).stanceMain and ns.Layout.GetStanceFlags(nil, 3).stanceMain, true,
		"pages 2 and 3 keep their own ticks: Main, as the ready-made choice had it there")
	SlashCmdList.GAMEPADUNLOCKED("page 2")
	Pick(menus.last, "Main")
	SlashCmdList.GAMEPADUNLOCKED("page 3")
	Pick(menus.last, "Main")
	eq(next(ns.Layout.GetMainFormSlots()), nil, "unticked on every page, Main does not change at all")
end)

test("a Paladin's auras are on the stance bar and are no stances: nothing changes with them", function()
	local auras = { { "Devotion Aura", 465, 0 }, { "Retribution Aura", 7294, 0 }, { "Concentration Aura", 19746, 0 } }
	local picked = { stanceSet = "custom", stanceMain = true, stanceLT = true, stanceRT = true }
	M.class, M.forms = "PALADIN", auras
	M.lastGamepadSlot = 360
	Load(nil, picked)
	eq(ns.Layout.HasStances(), false, "the class has none")
	eq(next(ns.Layout.GetMainFormSlots()), nil, "Main has no layout for an aura, ticked or not")
	eq(#ns.Layout.GetStanceGroups(), 0, "and no trigger layout changes")
	eq(ns.Layout.DescribeStance(), "nothing", "which is what the settings say")
	local header = ns.Bindings.header
	local before = ns.Buttons:GetSlot(0, 5)
	for index = 1, #auras do
		M.Shapeshift(index)
		eq(header:GetAttribute("fc-active-main-form"), nil, "aura " .. index .. " brings up no layout of its own")
		eq(ns.Buttons:GetSlot(0, 5), before, "and Main shows the same slots")
	end
	eq(ns.Layout.GetFormInfo(1), "Devotion Aura", "an aura can still be given a button of its own")

	for class, has in pairs({ WARRIOR = true, DRUID = true, ROGUE = true,
		PRIEST = false, PALADIN = false, HUNTER = false, SHAMAN = false, MAGE = false, WARLOCK = false }) do
		M.class = class
		eq(ns.Layout.HasStances(), has, class)
	end
end)

test("a saved pick of three trigger sets is cut back to two", function()
	Load(nil, { stanceSet = "custom", stanceMain = "yes", stanceLT = true, stanceRT = true, stanceBoth = true })
	eq(ns.db.stanceLT and ns.db.stanceRT and not ns.db.stanceBoth, true, "the last of the three is dropped")
	eq(ns.db.stanceMain, false, "and a setting that is not yes or no goes back to its default")
end)

test("out of the box nothing changes with the stance: no layout is ticked for the player", function()
	startOnAutomatic = false
	M.class = "DRUID"
	M.lastGamepadSlot = 360
	Load()
	eq(ns.db.stanceSet, "custom", "the choice is the player's own pick")
	eq(ns.db.stanceMain or ns.db.stanceLT or ns.db.stanceRT or ns.db.stanceBoth, false, "with nothing ticked")
	local before = {}
	for set = 0, 3 do before[set] = ns.Buttons:GetSlot(set, 1) end
	M.ShapeshiftTo("Cat Form")
	for set = 0, 3 do
		eq(ns.Buttons:GetSlot(set, 1), before[set], "a Druid's cat form changes no button of layout " .. set)
	end
	M.ShapeshiftTo(nil)
	eq(StanceButton():GetText(), "Nothing", "and the settings page says so")
	eq(Printed("stance or form"), false, "nothing is said about it")
end)

test("a setup saved while the addon picked for the player becomes the player's own pick, as it stood", function()
	startOnAutomatic = false
	M.class = "DRUID"
	Load(nil, { stanceSet = "auto" })
	eq(ns.db.stanceSet, "custom", "the automatic choice is gone")
	eq(ns.db.stanceLT and ns.db.stanceRT and ns.db.stanceMain and not ns.db.stanceBoth, true, "a Druid keeps the two trigger layouts that changed, and Main")
	truthy(Printed("The D%-pad no longer changes on its own"), "and is told that the D-pad alone no longer does")
	eq(StanceButton():GetText():find("D%-pad"), nil, "the settings page names layouts only")
	M.cvars.GamepadStanceBarOverride = "1"
	ns.Refresh()
	eq(ns.db.stanceLT and ns.db.stanceRT, true, "what the game's own option says no longer changes the pick")
	M.printed = {}
	ns.Refresh()
	eq(#M.printed, 0, "it is done once")
end)

test("a saved choice of one set becomes a tick, and a saved choice of nothing stays nothing", function()
	startOnAutomatic = false
	M.class = "WARRIOR"
	Load(nil, { stanceSet = "rt" })
	eq(ns.db.stanceSet, "custom", "the choice is the player's own pick now")
	eq(ns.db.stanceRT and ns.db.stanceMain and not ns.db.stanceLT and not ns.db.stanceBoth, true, "the right set, and Main")
	eq(Printed("D%-pad no longer"), false, "with no D-pad to speak of, nothing is said")
	SlashCmdList.GAMEPADUNLOCKED("stance none")
	ns.db.stancePicked = false
	ns.Refresh()
	eq(ns.db.stanceSet, "custom", "nothing, turned into a pick")
	eq(ns.db.stanceMain or ns.db.stanceLT or ns.db.stanceRT or ns.db.stanceBoth, false, "has nothing ticked")
end)

test("a job belongs to the page it was given on: the same button is a plain slot on the other pages", function()
	local menus = UseMenus()
	Load()
	local button, widget = ns.Buttons.action[2][1], ns.Buttons.layerRole[2][1]
	ns.Options:OpenRoleMenu(button, 1, 2)
	Pick(menus.last, "Target party member 1")
	eq(ns.Layout.GetRole(2, 1), "cmd:TARGETPARTYMEMBER1", "on page 1 the button has the job")
	eq(ns.Layout.GetRole(2, 1, nil, 2), "action", "on page 2 it is a slot")
	eq(ns.Layout.GetRole(2, 1, nil, 3), "action", "and on page 3")
	eq(widget:IsShown() and not button:IsShown(), true, "page 1 shows the job's picture")

	M.EnterCombat()
	M.Tap("PADRTRIGGER")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedPartyPlace1", "and the key runs it")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedKey2_1", "on page 2, in a fight, the key is the slot's again")
	eq(button:IsShown() and not widget:IsShown(), true, "and the slot shows, not the job")
	eq(ns.Buttons:GetSlot(2, 1), 181 + 28 + 12, "its page 2 slot")
	M.used = {}
	M.Tap("PADDLEFT")
	eq(Used(), tostring(181 + 28 + 12), "which the key casts")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedKey2_1", "page 3 is a slot too")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedPartyPlace1", "back on page 1 the job is there again")
	eq(widget:IsShown() and not button:IsShown(), true, "with its picture")
	M.LeaveCombat()

	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	ns.Options:OpenRoleMenu(button, 1, 2)
	Pick(menus.last, "Target party member 2")
	eq(ns.Layout.GetRole(2, 1, nil, 2), "cmd:TARGETPARTYMEMBER2", "page 2 can have a job of its own on the same button")
	eq(ns.Layout.GetRole(2, 1, nil, 1), "cmd:TARGETPARTYMEMBER1", "which leaves page 1's as it was")
	eq(widget.fc.icon:GetTexture():match("Role%-%w+$"), "Role-Party2", "the picture is the one for this page's job")
	ns.Options:OpenRoleMenu(widget, 1, 2)
	Pick(menus.last, "Action slot")
	eq(ns.Layout.GetRole(2, 1, nil, 2), "action", "and can be made a slot again")
	eq(ns.Layout.GetRole(2, 1, nil, 1), "cmd:TARGETPARTYMEMBER1", "without touching page 1")
end)

test("every job is for its page: turning the page, returning to the main layer and the mouse button too", function()
	local menus = UseMenus()
	Load()
	ns.Options:OpenRoleMenu(ns.Buttons.action[2][1], 1, 2)
	Pick(menus.last, "Next page")
	ns.Options:OpenRoleMenu(ns.Buttons.action[2][2], 2, 2)
	Pick(menus.last, "Return to main layer")
	ns.Options:OpenRoleMenu(ns.Buttons.action[2][3], 3, 2)
	Pick(menus.last, "Mouse pointer on / off")
	eq(ns.Layout.GetRole(2, 1, nil, 1), "cmd:GAMEPADUNLOCKED_NEXTPAGE", "turning the page, on page 1")
	eq(ns.Layout.GetRole(2, 2, nil, 1), "cmd:GAMEPADUNLOCKED_RELEASELAYER", "returning to the main layer, on page 1")
	eq(ns.Layout.GetRole(2, 3, nil, 1), "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "the mouse button, on page 1")
	for page = 2, 3 do
		for index = 1, 3 do
			eq(ns.Layout.GetRole(2, index, nil, page), "action", ("button %d is a slot on page %d"):format(index, page))
		end
	end
	M.EnterCombat()
	M.Tap("PADRTRIGGER")
	eq(Binding("PADDRIGHT"), "click:GamepadUnlockedMouse", "page 1: the key is the mouse button")
	M.Tap("PADDLEFT")
	eq(ns.Layout.GetPage(), 2, "the job turns the page")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedKey2_1", "and on page 2 the same key is a slot")
	eq(Binding("PADDRIGHT"), "click:GamepadUnlockedKey2_3", "as is the one that was the mouse button")
	M.LeaveCombat()
end)

test("jobs saved on a trigger layout by an older version are moved to page 1", function()
	startOnAutomatic = false
	Load(nil, { layerRoles = { [2] = { [1] = "cmd:TARGETPARTYMEMBER1" } }, roles = { "cmd:TARGETSELF", "cmd:GAMEPADUNLOCKED_NEXTPAGE" } })
	eq(ns.Layout.GetRole(2, 1, nil, 1), "cmd:TARGETPARTYMEMBER1", "the job is on page 1")
	eq(ns.Layout.GetRole(2, 1, nil, 2), "action", "and no longer on page 2")
	eq(ns.Layout.GetRole(2, 1, nil, 3), "action", "or page 3")
	eq(next(ns.db.layerRoles), nil, "nothing is left for every page")
	eq(ns.Layout.GetRole(0, 1, nil, 1), "cmd:TARGETSELF", "a Main button's job is on page 1 as well")
	eq(ns.Layout.GetRole(0, 1, nil, 2), "action", "and not on page 2")
	eq(ns.Layout.GetRole(0, 8, nil, 1), "cmd:JUMP", "Jump, which the bar starts with, is on page 1")
	eq(ns.Layout.GetRole(0, 8, nil, 3), "action", "and its button is a slot on page 3")
	eq(ns.Layout.GetRole(0, 2, nil, 1), "cmd:GAMEPADUNLOCKED_NEXTPAGE", "a button that turned the page does so on page 1")
	eq(ns.Layout.GetRole(0, 2, nil, 2), "action", "and is a slot on page 2")
	eq(ns.Layout.GetRole(0, 6, nil, 1), "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "the mouse button is on page 1")
	eq(ns.Layout.GetRole(0, 6, nil, 2), "action", "and not on page 2")
	eq(next(ns.db.pageRoles[2] or {}), nil, "page 2 has no job at all")
	eq(next(ns.db.pageRoles[3] or {}), nil, "nor page 3")
	eq(ns.db.jobsPaged, true, "and it is done once")
end)

test("saved page jobs that make no sense are dropped", function()
	Load(nil, { pageRoles = { [1] = { [2] = { [1] = "cmd:JUMP", [9] = "cmd:JUMP", [2] = 5 }, [7] = {} }, [4] = {}, x = {} } })
	eq(ns.Layout.GetRole(2, 1, nil, 1), "cmd:JUMP", "a good one is kept")
	eq(ns.db.pageRoles[1][2][9], nil, "a ninth button is not")
	eq(ns.db.pageRoles[1][2][2], nil, "nor a job that is not one")
	eq(ns.db.pageRoles[1][7], nil, "nor a fifth layout")
	eq(ns.db.pageRoles[4], nil, "nor a fourth page")
	eq(ns.db.pageRoles.x, nil, "nor a page with a name")
end)

test("out of the box Main's jobs are on page 1, and on the other pages those buttons are slots", function()
	startOnAutomatic = false
	Load()
	local function Slots()
		local slots = {}
		for index = 1, 8 do slots[index] = tostring(ns.Buttons:GetSlot(0, index) or "-") end
		return table.concat(slots, " ")
	end
	eq(Slots(), "181 182 183 184 - - - -", "page 1: the D-pad's slots, and the four face buttons with their jobs")
	eq(Binding("PAD3"), "cmd:INTERACTTARGET", "Interact")
	eq(Binding("PAD2"), "cmd:TOGGLEGAMEMENU", "the game menu")
	eq(Binding("PAD1"), "cmd:JUMP", "Jump")
	eq(Binding("PAD4"), "click:GamepadUnlockedMouse", "and the mouse button")

	M.EnterCombat()
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Slots(), "209 210 211 212 17 18 19 20", "page 2: all four face buttons are slots, with slots of their own")
	eq(Binding("PAD1"), "click:GamepadUnlockedKey0_8", "the Jump button casts its slot there")
	eq(Binding("PAD4"), "click:GamepadUnlockedKey0_6", "and the mouse button is a slot too: it was given on page 1")
	M.used = {}
	M.Tap("PAD1")
	eq(Used(), "20", "the key casts it")
	eq(ns.Buttons.role[8]:IsShown(), false, "with no picture of Jump over it")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Slots(), "237 238 239 240 21 22 23 24", "page 3 likewise")
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	eq(Slots(), "181 182 183 184 - - - -", "and page 1 has its jobs back")
	eq(Binding("PAD1"), "cmd:JUMP", "Jump among them")
	eq(Binding("PAD4"), "click:GamepadUnlockedMouse", "and the mouse button")
	eq(ns.Buttons.role[8]:IsShown(), true, "with its picture")
	M.LeaveCombat()
	eq(#ns.Bindings:FindProblems(), 0, "a page without a mouse button is nothing to report: page 1 has one")

	SlashCmdList.GAMEPADUNLOCKED("mouse off")
	eq(Binding("PAD4"), "click:GamepadUnlockedKey0_6", "with mouse mode off the mouse button is a slot on page 1")
	SlashCmdList.GAMEPADUNLOCKED("mouse on")
	eq(Binding("PAD4"), "click:GamepadUnlockedMouse", "and with it on again it is back, on page 1")
	eq(ns.Layout.GetRole(0, 6, nil, 2), "action", "and on no other page")

	local menus = UseMenus()
	M.MouseClick(M.frames.GamepadUnlockedPageNext)
	ns.Options:OpenRoleMenu(ns.Buttons.action[0][8], 8)
	Pick(menus.last, "Jump")
	eq(Binding("PAD1"), "cmd:JUMP", "a page can be given Jump of its own")
	eq(ns.Layout.GetRole(0, 8, nil, 3), "action", "which leaves page 3 a slot")
end)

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

test("no chat keyboard in a fight, and it is back afterwards", function()
	Load()
	local chat = ns.Chat
	M.OpenChat()
	M.Tap("PAD1")
	eq(chat:IsOpen(), true, "open")
	M.EnterCombat()
	eq(chat:IsOpen(), false, "closed as the fight starts")
	eq(Binding("PADLTRIGGER"), "click:GamepadUnlockedTrigger1", "the triggers are the bar's for the fight")
	eq(Binding("PAD1"), "cmd:JUMP", "and its buttons")
	M.Tap("PADRTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 2, "which select their set")
	M.Tap("PADRTRIGGER")
	M.frames.GamepadUnlockedChatToggle:GetScript("OnClick")(M.frames.GamepadUnlockedChatToggle, "LeftButton", true)
	eq(chat:IsOpen(), false, "the Chat keyboard job does nothing in a fight")
	eq(M.errors[#M.errors], "Not possible in combat", "and says why")
	M.LeaveCombat()
	eq(chat:IsOpen(), true, "the chat is still being typed in when the fight ends: the keyboard is back")
	eq(Binding("PAD1"), "click:GamepadUnlockedChatPadPAD1", "with its keys")
	eq(Binding("PADLTRIGGER"), nil, "and the bar out of the way again")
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

test("Chat keyboard and Quick phrases are jobs for a button, on the bar or off it", function()
	Load()
	local chat = ns.Chat
	ns.Layout.SetRole(0, 1, "cmd:GAMEPADUNLOCKED_CHATKEYBOARD")
	ns.RequestRefresh()
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedChatToggle", "the job on a button of the bar")
	eq((ns.Layout.GetCommandInfo("GAMEPADUNLOCKED_CHATKEYBOARD")), "Chat keyboard", "by its name")
	truthy(FileExists("GamepadUnlocked/Art/Role-Chat.tga"), "with a picture")
	truthy(FileExists("GamepadUnlocked/Art/Role-Phrases.tga"), "and one for the phrases")
	M.Tap("PADDLEFT")
	M.Advance(0)
	eq(chat:IsOpen(), true, "the button opens the chat with the keyboard")
	eq(ChatFrame1EditBox:HasFocus(), true, "the chat is being typed in")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedChatPadPADDLEFT", "the button is the keyboard's while it is open")
	M.Tap("PAD2")
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedChatToggle", "and has its job back after")

	ns.Options.Bind("PADPADDLE1", ns.Bindings.CHAT_COMMANDS.GAMEPADUNLOCKED_PHRASES)
	eq(M.userBindings.PADPADDLE1, "CLICK GamepadUnlockedPhrasesToggle:LeftButton", "the other job on a paddle, as a key binding")
	M.Tap("PADPADDLE1")
	eq(chat.Phrases:IsOpen(), true, "the paddle opens the quick phrases")
	M.Tap("PADPADDLE1")
	eq(chat.Phrases:IsOpen(), false, "and closes them")

	ns.Options.Bind("PADPADDLE2", ns.Bindings.CHAT_COMMANDS.GAMEPADUNLOCKED_CHATKEYBOARD)
	M.Tap("PADPADDLE2")
	M.Advance(0)
	eq(chat:IsOpen(), true, "a paddle opens the keyboard")
	M.Tap("PADPADDLE2")
	eq(chat:IsOpen(), false, "and the same paddle closes it")
	eq(ChatFrame1EditBox:HasFocus(), false, "with the chat")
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
	M.frames.GamepadUnlockedChatToggle:GetScript("OnClick")(M.frames.GamepadUnlockedChatToggle, "LeftButton", true)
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
	M.frames.GamepadUnlockedChatToggle:GetScript("OnClick")(M.frames.GamepadUnlockedChatToggle, "LeftButton", true)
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

test("the Chat settings page: the keyboard, its place and size, the words and the phrases", function()
	local menus = UseMenus()
	Load()
	local chat = ns.Chat
	SlashCmdList.GAMEPADUNLOCKED("chat")
	eq(M.opened[#M.opened], "Chat", "/gpu chat opens the page")
	Open(ns.Options.chatPanel)
	SlashCmdList.GAMEPADUNLOCKED("keyboard scale 1.5")
	eq(chat.db.settings.scale, 1.5, "its size")
	SlashCmdList.GAMEPADUNLOCKED("keyboard scale 9")
	eq(chat.db.settings.scale, 2, "within its range")
	SlashCmdList.GAMEPADUNLOCKED("keyboard reset")
	eq(chat.db.settings.scale, 1, "and back to its own")
	SlashCmdList.GAMEPADUNLOCKED("keyboard unlock")
	M.Advance(0)
	eq(chat.db.settings.locked, false, "unlocked")
	eq(chat:IsOpen(), true, "and shown, to be dragged into place")
	eq(chat.frame.grip:IsShown(), true, "by its grip")
	M.Tap("PAD2")
	eq(chat:IsOpen(), false, "B closes a keyboard that is on no chat")
	SlashCmdList.GAMEPADUNLOCKED("keyboard lock")
	eq(chat.db.settings.locked, true, "locked again")

	chat.db.settings.kbLayout = "azerty"
	M.OpenChat()
	Taps("PADDUP", "PAD1")
	eq(chat:GetText(), "t", "another layout: the key above G on an AZERTY keyboard")
	chat:SetLanguage("fr")
	chat:SetText("bonj")
	eq(chat.state.suggestions[1], "bonjour", "the French dictionary")
	chat:SetLanguage("de")
	chat:SetText("vielle")
	eq(chat.state.suggestions[1], "vielleicht", "the German one")
	chat:SetLanguage("en")
	M.Tap("PAD2")
	M.Tap("PAD2")
	eq(menus.last, nil, "no menu was opened along the way")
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

test("invite, ask to join and leave the party are jobs that run the macro a player would write, in a fight too", function()
	Load()
	M.target = "Friend"
	ns.Layout.SetRole(0, 1, "cmd:GAMEPADUNLOCKED_INVITE")
	ns.Layout.SetRole(0, 2, "cmd:GAMEPADUNLOCKED_REQUESTINVITE")
	ns.Layout.SetRole(0, 3, "cmd:GAMEPADUNLOCKED_LEAVEPARTY")
	ns.RequestRefresh()
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedGroupInvite", "Invite target on a button of the bar")
	M.Tap("PADDLEFT")
	eq(LastLine(), "/invite", "runs /invite, which invites the target")
	eq(#M.macroLines, 1, "once for a press and its release")
	M.Tap("PADDUP")
	eq(LastLine(), "/requestinvite %t", "Ask to join runs /requestinvite for the target")
	M.Tap("PADDRIGHT")
	eq(LastLine(), "/run C_PartyInfo.LeaveParty()", "Leave party runs the game's own call")

	M.EnterCombat()
	Taps("PADDLEFT", "PADDUP", "PADDRIGHT")
	eq(#M.macroLines, 6, "all three work in a fight")
	eq(LastLine(), "/run C_PartyInfo.LeaveParty()", "the same way")
	M.LeaveCombat()

	ns.Options.Bind("PADPADDLE1", ns.Bindings.GROUP_COMMANDS.GAMEPADUNLOCKED_INVITE)
	eq(M.userBindings.PADPADDLE1, "CLICK GamepadUnlockedGroupInvite:LeftButton", "and they go on any other button, as key bindings")
	M.Tap("PADPADDLE1")
	eq(#M.macroLines, 7, "which run them too")
	for _, job in ipairs(ns.Layout.GROUP_JOBS) do
		truthy(FileExists("GamepadUnlocked/Art/" .. job[3] .. ".tga"), "a picture for " .. job[2])
	end
end)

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
test("Need, Greed and Pass answer the items being rolled for, one at a press", function()
	Load()
	ns.Layout.SetRole(0, 1, "cmd:GAMEPADUNLOCKED_ROLLNEED")
	ns.Layout.SetRole(0, 2, "cmd:GAMEPADUNLOCKED_ROLLGREED")
	ns.Layout.SetRole(0, 3, "cmd:GAMEPADUNLOCKED_ROLLPASS")
	ns.RequestRefresh()
	eq(Binding("PADDLEFT"), "click:GamepadUnlockedLootNeed", "Need on a button of the bar")
	local function Made()
		local out = {}
		for index, made in ipairs(M.rollsMade) do out[index] = made.id .. ":" .. made.kind end
		return table.concat(out, " ")
	end
	M.Tap("PADDLEFT")
	eq(Made(), "", "with nothing being rolled for there is nothing to answer")
	truthy(Printed("No item is being rolled for"), "and it says so")

	M.rolls = { { id = 11, name = "Sword" }, { id = 12, name = "Ring" }, { id = 13, name = "Cloth", canNeed = false } }
	M.Tap("PADDLEFT")
	eq(Made(), "11:1", "Need: the first item, once for a press and its release")
	truthy(Printed("Need: %[Sword%]"), "named in chat, so it is clear which item that was")
	M.Tap("PADDUP")
	eq(Made(), "11:1 12:2", "Greed: the next one, not the one already answered")
	M.Tap("PADDLEFT")
	eq(Made(), "11:1 12:2", "an item that cannot be needed is not")
	truthy(Printed("You cannot roll Need on %[Cloth%]"), "and it says why nothing happened")
	M.EnterCombat()
	M.Tap("PADDRIGHT")
	eq(Made(), "11:1 12:2 13:0", "Pass, in a fight too")
	M.LeaveCombat()
	M.Tap("PADDRIGHT")
	eq(Made(), "11:1 12:2 13:0", "every item answered: nothing more to do")

	ns.Options.Bind("PADPADDLE1", ns.Bindings.LOOT_COMMANDS.GAMEPADUNLOCKED_ROLLPASS)
	eq(M.userBindings.PADPADDLE1, "CLICK GamepadUnlockedLootPass:LeftButton", "the jobs go on any other button too")
	for _, job in ipairs(ns.Layout.LOOT_JOBS) do
		truthy(FileExists("GamepadUnlocked/Art/" .. job[3] .. ".tga"), "a picture for " .. job[2])
	end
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

test("a wheel's slots take Gamepad Unlocked's own jobs and the game's targeting, and run them in a fight", function()
	WheelOnX(4)
	M.units = { party1 = true, party2 = true }
	ns.Wheel:SetRole(4, 1, "cmd:GAMEPADUNLOCKED_PARTYNEXT")
	ns.Wheel:SetRole(4, 5, "cmd:TARGETNEARESTENEMY")
	ns.Wheel:SetRole(4, 3, "cmd:GAMEPADUNLOCKED_NEXTPAGE")
	M.EnterCombat()
	M.targeted = {}
	Flick(0, 1)
	eq(table.concat(M.targeted, ","), "party1", "up: the next party member")
	Flick(0, 1)
	eq(table.concat(M.targeted, ","), "party1,party2", "and the one after")
	M.macroLines = {}
	Flick(0, -1)
	eq(Lines(), "/targetenemy", "down: the game's Target nearest enemy, as its macro line")
	local page = ns.Bindings.header:GetAttribute("fc-page")
	Flick(1, 0)
	eq(ns.Bindings.header:GetAttribute("fc-page"), page % 3 + 1, "right: the page turns")
	M.LeaveCombat()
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

test("every wheel is a job for any button: on the bar, on a paddle, and in the Key Bindings screen", function()
	Load()
	local command = ns.Bindings.WHEEL_COMMANDS.GAMEPADUNLOCKED_WHEEL2
	eq(command, "CLICK GamepadUnlockedWheel2:LeftButton", "a click of its own button")
	eq(GetBindingName(command), "Gamepad Unlocked: wheel 2 (hold, pick with a stick)", "named for the Key Bindings screen")
	ns.Options.Bind("PADPADDLE1", command)
	eq(M.userBindings.PADPADDLE1, command, "a paddle can be a wheel")
	eq(select(2, ns.Layout.GetCommandInfo("GAMEPADUNLOCKED_WHEEL2")), "Role-Wheel", "with a picture of its own")
	truthy(ns.Wheel:Describe():find("Loot and group"), "/gpu status lists the wheels")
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

-- From anywhere in the window, to section `index` of tab `key`, the focus in its list
local function GoTo(key, index)
	Console():SetTab(key, index)
end

test("settings window: /gpu opens it, the controller works it, and the bar has its buttons back after", function()
	Load()
	local barA = Binding("PAD1")
	SlashCmdList.GAMEPADUNLOCKED("")
	truthy(Console():IsOpen(), "/gpu opens the window")
	eq(Binding("PAD1"), "click:GamepadUnlockedConsolePadPAD1", "A is the window's while it is open")
	eq(Binding("PADDDOWN"), "click:GamepadUnlockedConsolePadPADDDOWN", "and the D-pad")
	eq(Binding("ESCAPE"), "click:GamepadUnlockedConsolePadESCAPE", "Escape closes it")
	GoTo("bar", 1)
	FocusOn("Cooldown numbers")
	local before = ns.db.cooldownNumbers
	M.Tap("PAD1")
	eq(ns.db.cooldownNumbers, not before, "A turns a setting on or off")
	FocusOn("Size")
	local scale = ns.db.scale
	M.Tap("PADDRIGHT")
	eq(ns.db.scale, scale + 0.05, "Right makes a slider bigger")
	M.Tap("PADDLEFT")
	eq(ns.db.scale, scale, "Left smaller")
	M.Tap("PAD2")
	eq(Console():Page().zone, "rail", "B goes back to the sections")
	truthy(Console():IsOpen(), "the window is still open")
	M.Tap("PAD2")
	eq(Console():IsOpen(), false, "B again closes it")
	eq(Binding("PAD1"), barA, "the bar has A back")
end)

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

test("settings window: a button's job is chosen from a list, as a key binding", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("buttons", 1)
	FocusOn("RB")
	M.Tap("PAD1")
	truthy(Console():Page().picker:IsOpen(), "A opens the list of jobs")
	local picker = Console():Page().picker
	for _ = 1, 80 do
		local entry = picker.entries[picker.index]
		if entry.name == "Invite target" then break end
		M.Tap("PADDDOWN")
	end
	M.Tap("PAD1")
	eq(GetBindingAction("PADRSHOULDER"), "CLICK GamepadUnlockedGroupInvite:LeftButton", "RB invites the target now")
	eq(picker:IsOpen(), false, "the list closes")
	local _, row = Focused()
	eq(row.text(), "Invite target", "and the row shows the job")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("settings window: a wheel's slot takes a spell from the spellbook, and X empties it", function()
	Load()
	M.book = { { spell = 1766, name = "Kick" }, { spell = 1776, name = "Gouge" } }
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("wheels", 4) -- every wheel, then wheel 1, 2, 3
	eq(Console():Page():Section().key, "wheel3", "the third wheel's section")
	FocusOn("Right")
	M.Tap("PAD1")
	local picker = Console():Page().picker
	truthy(picker:IsOpen(), "A opens what the slot can hold")
	M.Tap("PADRSHOULDER")
	eq(picker.def.lists[picker.list].label, "Spells", "RB: the spellbook")
	M.Tap("PADDDOWN")
	M.Tap("PAD1")
	eq(ns.Wheel:GetRole(3, 3), "spell:1776", "the spell is the slot's")
	eq(_G.GamepadUnlockedWheel3:GetAttribute("fc-value-3"), "/cast Gouge", "and the wheel's button casts it")
	M.Tap("PAD3")
	eq(ns.Wheel:GetRole(3, 3), "none", "X empties the slot")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("settings window: a wheel is renamed in a box over the window", function()
	Load()
	ns.Chat.db.settings.modules.keyboard = false -- the field alone, typed in with a keyboard
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("wheels", 2)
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

test("settings window: a button pressed together with a held one is found and given a job", function()
	Load()
	SlashCmdList.GAMEPADUNLOCKED("hold ctrl PADLSHOULDER")
	SlashCmdList.GAMEPADUNLOCKED("")
	GoTo("buttons", 3)
	FocusOn("Find a combination...")
	M.Tap("PAD1")
	truthy(Console():IsCapturing(), "waits for the press")
	M.KeyDown("PADLSHOULDER")
	M.Tap("PADDUP")
	M.KeyUp("PADLSHOULDER")
	eq(Console():IsCapturing(), false, "heard")
	local found
	for _, row in ipairs(Console():Page().rows) do
		if row.id == "key-CTRL-PADDUP" then found = row end
	end
	truthy(found, "LB + D-pad Up is listed, to give it a job")
	SlashCmdList.GAMEPADUNLOCKED("")
end)

test("settings window: a button with the job \"Gamepad Unlocked settings\" opens it", function()
	Load()
	ns.Options.Bind("PADBACK", ns.Bindings.CHAT_COMMANDS.GAMEPADUNLOCKED_SETTINGS)
	M.Tap("PADBACK")
	truthy(Console():IsOpen(), "Back opens the window")
	M.Tap("PAD2")
	M.Tap("PAD2")
	eq(Console():IsOpen(), false, "closed with B")
end)

---------------------------------------------------------------------------
-- Coming from FreeControl
---------------------------------------------------------------------------
test("a FreeControl player keeps their settings, with its command names changed to ours, and FreeControl is turned off", function()
	M.addons.FreeControl = true
	FreeControlCharacterDB = { scale = 1.3, roles = { "action", "action", "action", "action", "cmd:INTERACTTARGET", "cmd:FREECONTROL_TOGGLECURSOR", "cmd:FREECONTROL_WHEEL2", "cmd:JUMP" } }
	FreeControlChatDB = { settings = { scale = 1.5 } }
	FreeControlKeysDB = { jobs = { PADPADDLE1 = "FREECONTROL_PARTYNEXT" }, extraKeys = {}, plainKeys = {}, standIns = {} }
	Load()
	eq(ns.db.scale, 1.3, "the bar's size came along")
	eq(ns.db.roles[6], "cmd:GAMEPADUNLOCKED_TOGGLECURSOR", "a job of FreeControl's own is ours")
	eq(ns.db.roles[7], "cmd:GAMEPADUNLOCKED_WHEEL2", "a wheel too")
	eq(GamepadUnlockedChatDB.settings.scale, 1.5, "the chat keyboard's settings")
	eq(GamepadUnlockedKeysDB.jobs.PADPADDLE1, "GAMEPADUNLOCKED_PARTYNEXT", "and the account's buttons")
	eq(FreeControlCharacterDB.scale, 1.3, "FreeControl's own are left as they were")
	eq(#M.disabled, 1, "FreeControl is turned off")
	eq(M.disabled[1][1], "FreeControl", "FreeControl itself")
	eq(M.disabled[1][2], UnitName("player"), "for this character only, so the others can still be moved")
	truthy(Printed("Your FreeControl settings are now Gamepad Unlocked's"), "said")
	truthy(Printed("Type /reload now"), "with what to do")
end)

test("settings of Gamepad Unlocked's own are never replaced by FreeControl's", function()
	M.addons.FreeControl = true
	FreeControlCharacterDB = { scale = 1.3 }
	Load(nil, { scale = 0.8 })
	eq(ns.db.scale, 0.8, "ours stay")
	eq(Printed("Your FreeControl settings"), false, "nothing is said to be taken")
	eq(#M.disabled, 1, "FreeControl is still turned off: the two would fight over the controller")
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
