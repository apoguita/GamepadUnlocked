local _, ns = ...

-- The few console variables Gamepad Unlocked needs while it is active. The player's own value is
-- remembered the first time one is changed and put back at logout or when Gamepad Unlocked is turned
-- off, so removing the addon leaves the game exactly as it was.
local CVars = {}
ns.CVars = CVars

-- Enum.SoftTargetEnableFlags.Any: the Interact command picks a nearby target with any input device
-- (the same thing as Options > Controls > Enable Interact Key).
local SOFT_TARGET_ANY = "3"
local NO_BUTTON = "none"

-- The player's own value of a variable: what it was before we changed it, or what it is now.
local function OwnValue(name)
	local backup = ns.db.cvarBackup[name]
	if backup ~= nil then
		return backup
	end
	return GetCVar(name)
end

local function IsOurKey(button)
	if not button then
		return false
	end
	button = button:upper()
	-- One of the eight of the grid, or a button outside it that has a job (Layout.lua), or one
	-- bound to one of Gamepad Unlocked's own commands in the game's Key Bindings screen.
	if ns.Layout.IsOwnKey(button) or ns.Bindings:IsOwnCommand(GetBindingAction(button)) then
		return true
	end
	-- A button the chat keyboard, the quick phrases or the settings window is using while it is
	-- open (LB changes the channel, held): for that long it is no stand-in either.
	if ns.Chat and ns.Chat:HoldsKey(button) then
		return true
	end
	if ns.Console and ns.Console:HoldsKey(button) then
		return true
	end
	-- The mail window's LB and RB (Menus.lua)
	if ns.Menus and ns.Menus:HoldsKey(button) then
		return true
	end
	for side = 1, 2 do
		local key = ns.Mouse:GetManagedKey(side)
		if key and key:upper() == button then
			return true
		end
	end
	return false
end

-- The client can make a controller button stand in for Shift, Ctrl or Alt, and out of the box the
-- left trigger is Shift and the left bumper is Ctrl. A button used that way only reports a press
-- of its own when it is tapped, so a held trigger would never select a bar, and a job given to
-- the bumper would come late or not at all. The stand-in is therefore switched off for the
-- buttons Gamepad Unlocked uses, and the game's own setting is left alone for every other.
-- (Versions up to 1.8 could pick the buttons to hold, for combinations; that is gone, and the
-- game's own setting applies again.)
local STAND_INS = { "GamePadEmulateShift", "GamePadEmulateCtrl", "GamePadEmulateAlt" }

local function IsButton(value)
	return value ~= nil and value ~= "" and value:upper() ~= NO_BUTTON:upper()
end

local function WantedStandIn(name)
	return function()
		local own = OwnValue(name)
		if IsButton(own) and IsOurKey(own) then
			return NO_BUTTON
		end
		return nil
	end
end

-- Whether the game is using this button as Shift, Ctrl or Alt at this very moment, whoever set
-- that and whether or not Gamepad Unlocked is active.
function CVars:IsStandInNow(button)
	for _, name in ipairs(STAND_INS) do
		local value = GetCVar(name)
		if value and value:upper() == button then
			return true
		end
	end
	return false
end

-- How fast the stick moves the mouse cursor. The client has three settings for it: the speed it
-- starts at, how quickly it picks up, and where it tops out. Multiplying all three by the same
-- amount makes the cursor that much faster or slower without changing how it handles. At 100%
-- they are left exactly as the player has them.
local function PointerSpeed(name)
	return function(db)
		local own = tonumber(OwnValue(name))
		if db.cursorSpeed == 1 or not own then
			return nil
		end
		return ("%.3f"):format(own * db.cursorSpeed)
	end
end

-- Two of these the game guards: SoftTargetInteract and SoftTargetInteractRange. Its list of
-- console variables marks them "secure", and an addon may not change such a one while a fight is
-- on. A change asked for then is no error: the game leaves the variable as it was and says so
-- with an event (Core.lua, "Calls the game refuses"). Gamepad Unlocked changes its variables when its
-- settings are applied, which is never in a fight, and puts them back when the player leaves: and
-- a player can leave in the middle of a fight, by reloading the interface or by closing the game.
-- Put back there like the rest, the game would refuse, and the player's own value would be taken for
-- restored and forgotten. So a guarded variable is left alone while a fight is on, and what is owed
-- is kept: until the fight ends, or in the saved settings until the next login. (From FreeControl
-- 1.10.8, by Sky Truax.)
local GUARDED = { SoftTargetInteract = true, SoftTargetInteractRange = true }

-- What the game says of a variable: guarded, locked, read-only. Nothing where it does not say.
local function Flags(name)
	if not (C_CVar and C_CVar.GetCVarInfo) then
		return nil
	end
	local _, _, _, _, locked, secure, readOnly = C_CVar.GetCVarInfo(name)
	return secure, locked, readOnly
end

-- The list above is what build 1.60.1 marks. A later build may mark more, so the game is asked too.
local function IsGuarded(name)
	return GUARDED[name] == true or Flags(name) == true
end

-- A guarded variable in a fight: not to be written now.
local function Held(name)
	return InCombatLockdown() and IsGuarded(name)
end

-- { name, function(db) returning the value wanted, or nil to leave the variable alone }
local MANAGED = {
	-- Lets the client read the controller at all. This is not Gamepad UI mode.
	{ "GamePadEnable", function(db) return db.manageGamepad and "1" or nil end },
	{ "GamePadEmulateShift", WantedStandIn("GamePadEmulateShift") },
	{ "GamePadEmulateCtrl", WantedStandIn("GamePadEmulateCtrl") },
	{ "GamePadEmulateAlt", WantedStandIn("GamePadEmulateAlt") },
	-- The two buttons the client turns into mouse clicks while its stick pointer is out. It starts
	-- with RT and RB, and RT is a trigger here; see Mouse.lua.
	{ "GamePadCursorLeftClick", function() return ns.Mouse:GetManagedKey(1) end },
	{ "GamePadCursorRightClick", function() return ns.Mouse:GetManagedKey(2) end },
	-- With this on the client pins the pointer to the middle of the screen and the stick cannot
	-- move it. It is off unless something turned it on.
	{ "GamePadCursorCentering", function() return ns.Mouse:IsAvailable() and "0" or nil end },
	-- The game brings its stick pointer out by itself, when a window opens and to aim a spell that
	-- is cast on the ground. A player with a real mouse beside the controller can switch that off
	-- (the Mouse mode page); with Gamepad Unlocked's own mouse button off as well, nothing takes the
	-- pointer from the mouse.
	--
	-- The first of the two variables is one rule for two things in the game's own code. Where a
	-- window may bring the pointer out, the Esc key brings it out as well and puts it away on the
	-- next press, and never opens the game menu (the handlers in Blizzard_Game/Shared/Game.lua,
	-- which ask CanAutoSetGamePadCursorControl first). That is the game's way to the pointer for
	-- a controller with no button for it. Mouse mode is such a button, so while it is on the rule
	-- is switched off, unless the player asks for it back (the windowPointer setting). With mouse
	-- mode off it is left as the game has it. The fix is FreeControl 1.9.1's.
	{ "GamePadCursorAutoEnable", function(db)
		if not db.gamePointer or (ns.Mouse:IsEnabled() and not db.windowPointer) then
			return "0"
		end
		return nil
	end },
	{ "GamePadCursorForTargeting", function(db) return not db.gamePointer and "0" or nil end },
	{ "GamePadCursorSpeedStart", PointerSpeed("GamePadCursorSpeedStart") },
	{ "GamePadCursorSpeedAccel", PointerSpeed("GamePadCursorSpeedAccel") },
	{ "GamePadCursorSpeedMax", PointerSpeed("GamePadCursorSpeedMax") },
	{ "SoftTargetInteract", function(db) return db.softInteract and SOFT_TARGET_ANY or nil end },
	-- With the Interact key on and no key on "Interact With Target" in the game's own Key Bindings
	-- screen, the game shows a tip at login: "Assign an Interact Key binding under Control options"
	-- (Blizzard_Tutorials_Frame_Tutorials.lua). Gamepad Unlocked gives Interact to a controller
	-- button with an override binding, which the tip does not count. This variable is the game's own
	-- note that the tip has been read, the one its close button sets. It is set before the buttons
	-- are bound (ns.Refresh), so a tip that is already up is taken down by the game when it hears
	-- of the bindings. The fix is FreeControl 1.9.1's.
	{ "interactKeyWarningTutorial", function(db) return db.softInteract and "1" or nil end },
	-- The reach the Gamepad UI uses (Blizzard_Gamepad/Core.lua): in front of you, out to 20 yards,
	-- and with the interact icon on objects as well as creatures.
	{ "SoftTargetInteractArc", function(db) return db.softInteract and db.interactReach and "1" or nil end },
	{ "SoftTargetInteractRange", function(db) return db.softInteract and db.interactReach and "20" or nil end },
	{ "SoftTargetIconGameObject", function(db) return db.softInteract and db.interactReach and "1" or nil end },
	-- While the character's auto attack is swinging (or the wand Interact fires is), Interact stays on the enemy and leaves the
	-- corpses, ore and NPCs nearby alone: looting or skinning one would stop the attack. The moment
	-- the swing stops (the enemy died) the player's own value is back, and Interact loots, skins
	-- and talks again, even with the next enemy already targeted, which the game does by itself
	-- out of the box (SoftTargetForce 1). 0 = no soft target while a target is locked; the game's
	-- default, 1, lets one in. Not a secure variable, so it changes in a fight too (measured on
	-- WoW: Forever by WowVision, github.com/wow-vision/WowVision pull 41).
	{ "SoftTargetWithLocked", function(db) return db.softInteract and CVars.swinging and "0" or nil end },
	-- The enemy the game picks for you by where you face (its "soft target") can be anywhere around
	-- you unless told otherwise. Gamepad UI mode narrows that to the arc in front of you
	-- (Blizzard_Gamepad/Core.lua); this is the same setting, for those who ask for it.
	{ "SoftTargetEnemyArc", function(db) return db.frontTargeting and "1" or nil end },
}

-- Names this client does not have, kept for the status report.
CVars.missing = {}

-- Some variables are stored as "20.000000"; the same number is not a change. Neither is a
-- button's name in other letters: the game reads "none" and "NONE" alike.
local function Same(a, b)
	if a == b then
		return true
	end
	local x, y = tonumber(a), tonumber(b)
	if x ~= nil or y ~= nil then
		return x == y
	end
	return type(a) == "string" and type(b) == "string" and a:lower() == b:lower()
end

-- Names whose change waits for a fight to end, and names the game did not take a change of;
-- both for the status report.
CVars.waiting = {}
CVars.untaken = {}

local Again

-- A change that could not be made in a fight is made when it ends.
local function Wait(name)
	CVars.waiting[name] = true
	ns.RunOutOfCombat("cvars", Again)
end

-- Writes a variable and looks whether the game took it. The step is named, so that a refusal
-- can be told from every other (Core.lua).
local function Write(name, value, back)
	ns.Doing((back and "putting %s back to %s" or "setting %s to %s"):format(name, tostring(value)), SetCVar, name, value)
	CVars.untaken[name] = not Same(GetCVar(name), value) or nil
end

local function Set(name, value)
	local current = GetCVar(name)
	if current == nil then
		CVars.missing[name] = true
		return
	end
	local db = ns.db
	if not Same(current, value) then
		if Held(name) then
			Wait(name)
			return
		end
		if db.cvarBackup[name] == nil then
			db.cvarBackup[name] = current
		end
		Write(name, value, false)
	end
	CVars.waiting[name] = nil
	db.cvarApplied[name] = value
end

local function Release(name)
	local db = ns.db
	local backup, applied = db.cvarBackup[name], db.cvarApplied[name]
	-- If the player changed it again after we did, their newer choice stands.
	if backup ~= nil and Same(GetCVar(name), applied) then
		if Held(name) then
			-- Both notes are kept: this is where the player's own value used to be lost.
			Wait(name)
			return
		end
		Write(name, backup, true)
	end
	CVars.waiting[name] = nil
	db.cvarBackup[name], db.cvarApplied[name] = nil, nil
end

function CVars:Apply()
	wipe(self.missing)
	for _, entry in ipairs(MANAGED) do
		local name, wanted = entry[1], entry[2](ns.db)
		if wanted then
			Set(name, wanted)
		else
			Release(name)
		end
	end
end

-- Auto attack started or stopped (PLAYER_ENTER_COMBAT and PLAYER_LEAVE_COMBAT are the swing's
-- events, not the fight's), or the wand did, where Interact shoots it (Bindings.lua). Only
-- SoftTargetWithLocked follows, which may change in a fight.
CVars.swinging = false
local LOCK = "SoftTargetWithLocked"

function CVars:SetSwinging(swinging)
	self.swinging = swinging and true or false
	if not ns.db or not ns.IsActive() then
		return
	end
	for _, entry in ipairs(MANAGED) do
		if entry[1] == LOCK then
			local wanted = entry[2](ns.db)
			if wanted then
				ns.Try(Set, LOCK, wanted)
			else
				ns.Try(Release, LOCK)
			end
		end
	end
	if ns.Buttons and ns.Buttons.UpdateInteractCues then
		ns.Buttons:UpdateInteractCues()
	end
end

local melee, shooting = false, false
ns.On("PLAYER_ENTER_COMBAT", function()
	melee = true
	CVars:SetSwinging(true)
end)
ns.On("PLAYER_LEAVE_COMBAT", function()
	melee = false
	CVars:SetSwinging(shooting)
end)
-- A hunter's Auto Shot raises these too; it is not Interact's, and changes nothing.
ns.On("START_AUTOREPEAT_SPELL", function()
	if ns.Bindings:GetWandSpell() then
		shooting = true
		CVars:SetSwinging(true)
	end
end)
ns.On("STOP_AUTOREPEAT_SPELL", function()
	if shooting then
		shooting = false
		CVars:SetSwinging(melee)
	end
end)

-- Interact picks nothing by itself unless the game's "Enable Interact Key" is on, and nothing on
-- screen says when it is off: the button just does nothing. It is switched on with the rest, but it
-- can go off again behind our back: the game's options reset to their defaults, account settings
-- that arrive from the server after login, another addon. So it is looked at when it changes, after
-- login and after every loading screen, and switched on again. Where it does not stay on, the player
-- is told how to do it by hand.
local INTERACT = "SoftTargetInteract"
local KEEP_TRIES = 3       -- times per loading screen it is switched on again before giving up
local SETTLE = 0.5         -- seconds a change is left to settle
local LOOKS = { 5, 30 }    -- seconds after a loading screen
local QUIET = 30           -- seconds after one in which putting it right needs no mention
local tries, quietUntil = 0, 0
local lookDue, saidOn, saidOff = false, false, false

local function KeepInteract()
	local db = ns.db
	if not db or not ns.IsActive() or not db.softInteract then
		return
	end
	local current = GetCVar(INTERACT)
	if current == nil or Same(current, SOFT_TARGET_ANY) then
		return
	end
	if tries < KEEP_TRIES then
		tries = tries + 1
		-- Not through Set: what it went to is not the player's own value, to be put back at logout.
		pcall(SetCVar, INTERACT, SOFT_TARGET_ANY)
		if Same(GetCVar(INTERACT), SOFT_TARGET_ANY) then
			db.cvarApplied[INTERACT] = SOFT_TARGET_ANY
			if not saidOn and GetTime() >= quietUntil then
				saidOn = true
				ns.Print("The game's \"Enable Interact Key\" was switched off. It is on again, as the Interact button needs it. To leave it off, untick \"Interact finds things by itself\" in /gpu.")
			end
			return
		end
	end
	if not saidOff then
		saidOff = true
		ns.Print("The Interact button cannot pick a target: the game's \"Enable Interact Key\" is off and does not stay on. Please turn it on yourself in Options > Controls > Enable Interact Key. If it goes off again, another addon is switching it off.")
	end
end

local function LookAtInteract()
	ns.RunOutOfCombat("interact-key", function() ns.Try(KeepInteract) end)
end

ns.On("CVAR_UPDATE", function(_, name)
	if lookDue or type(name) ~= "string" or name:lower() ~= INTERACT:lower() then
		return
	end
	lookDue = true
	C_Timer.After(SETTLE, function()
		lookDue = false
		LookAtInteract()
	end)
end)

ns.On("PLAYER_ENTERING_WORLD", function()
	tries, quietUntil = 0, GetTime() + QUIET
	for _, seconds in ipairs(LOOKS) do
		C_Timer.After(seconds, LookAtInteract)
	end
end)

function CVars:RestoreAll()
	for _, entry in ipairs(MANAGED) do
		Release(entry[1])
	end
end

-- What a fight held up: everything is gone through once more, the way the settings say now.
function Again()
	if not ns.db then
		return
	end
	if ns.IsActive() then
		CVars:Apply()
	else
		CVars:RestoreAll()
	end
end

-- The player's own key bindings changed. One of them may have put one of Gamepad Unlocked's
-- commands on a button the game uses as a stand-in, or taken it off again, and the stand-in has
-- to follow. This is looked
-- at once, after the client has finished with the change; nobody's bindings change in a fight.
local looking = false

local function LookAtStandIns()
	looking = false
	if not ns.IsActive() then
		return
	end
	for _, entry in ipairs(MANAGED) do
		local name = entry[1]
		if name:find("^GamePadEmulate") and entry[2](ns.db) ~= ns.db.cvarApplied[name] then
			ns.RunOutOfCombat("cvars", Again)
			return
		end
	end
end

ns.On("UPDATE_BINDINGS", function()
	if looking or not ns.db or InCombatLockdown() then
		return
	end
	looking = true
	C_Timer.After(0, function()
		ns.Try(LookAtStandIns)
	end)
end)

-- For the status report: name, current value, and the player's own value where we changed it.
function CVars:Describe()
	local lines = {}
	for _, entry in ipairs(MANAGED) do
		local name = entry[1]
		local current = GetCVar(name)
		local notes = {}
		if current == nil then
			notes[#notes + 1] = "not in this client"
		else
			if ns.db.cvarBackup[name] ~= nil then
				notes[#notes + 1] = ("yours: %s"):format(ns.db.cvarBackup[name])
			end
			local _, locked, readOnly = Flags(name)
			if IsGuarded(name) then
				notes[#notes + 1] = "the game lets no addon change it in a fight"
			end
			if locked then
				notes[#notes + 1] = "the game says it is locked"
			end
			if readOnly then
				notes[#notes + 1] = "the game says it is read-only"
			end
			if self.waiting[name] then
				notes[#notes + 1] = "a change waits for the fight to end"
			end
			if self.untaken[name] then
				notes[#notes + 1] = "the game did not take the last change"
			end
		end
		lines[#lines + 1] = ("%s = %s%s"):format(name, tostring(current), #notes > 0 and (" (" .. table.concat(notes, "; ") .. ")") or "")
	end
	return lines
end
