local _, ns = ...

-- Profiles, and what changes the controller's slots: loading a profile, adding and removing a
-- page or a stance version.
--
-- A profile is a complete set of everything functional, as if it were another character
-- (Core.lua). The game keeps one set of controller slots, so a profile's slots are written down
-- while it is loaded (profile.slots, whenever a slot changes) and put back when it is loaded
-- again. A profile can be tied to a talent group, and loads when that group does; any can be
-- loaded by hand, from the settings window or by a button with the Next profile job.
--
-- Slots can only be filled outside a fight and through the cursor, as a hand would. A spell, an
-- item, a macro and a mount can be picked up that way; a slot holding anything else is left as it
-- is. That is a limit of the game: a profile loads, and a page or a version is added or removed, out of
-- combat only. Turning pages and changing stance, which only point the buttons at other slots,
-- work in a fight.
local Profiles = {}
ns.Profiles = Profiles

local Layout = ns.Layout

local SETTLE = 1         -- seconds a change is left to settle before the slots are written down
local AFTER_SWITCH = 0.5 -- seconds the game is given to finish its own part of a talent switch
local SPELLS_WAIT = 3    -- at most this long after a switch, the spell book is waited for
-- A write that would take most of a profile's buttons away at once is refused (WIPE_SHARE of
-- them or more, when it holds WIPE_LEAST at least): nobody empties a bar that fast by hand, and
-- what does is not known yet. The refusals are kept in setup.wipeLog (the last WIPE_LOG).
local WIPE_LEAST = 6
local WIPE_SHARE = 0.75
local WIPE_LOG = 10

local generation = 0  -- goes up at every load: a write that was waiting from before is dropped
local waiting = false -- a write is due
local busy = false    -- slots are being moved by this file: what changes is not the player's doing

---------------------------------------------------------------------------
-- What a slot holds
---------------------------------------------------------------------------
-- false for nothing, { kind, id } for something that can be put back, "keep" for something that
-- cannot, and nil when the game will not say just now.
local function Read(slot)
	local kind, id, subKind = GetActionInfo(slot)
	if kind == nil then
		return false
	elseif ns.IsSealed(kind) or ns.IsSealed(id) then
		return nil
	elseif kind == "macro" then
		-- The number the game gives for a macro is not always the macro's own: its name is.
		local name = C_ActionBar.GetActionText and C_ActionBar.GetActionText(slot)
		if type(name) == "string" and not ns.IsSealed(name) and name ~= "" then
			return { "macro", name }
		end
		return "keep"
	elseif (kind == "spell" or kind == "item") and type(id) == "number" then
		return { kind, id }
	end
	-- A mount is written down as the spell that summons it.
	local mount = not ns.IsSealed(subKind) and ns.Mounts.GetActionSpell(kind, id, subKind)
	if mount then
		return { "spell", mount }
	end
	return "keep"
end

local function Same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	return a[1] == b[1] and a[2] == b[2]
end

local function Pickup(held)
	local kind, id = held[1], held[2]
	if kind == "spell" then
		if ns.Mounts.Pickup(id) then return true end
		local pickup = C_Spell and C_Spell.PickupSpell or PickupSpell
		if pickup then pickup(id) end
	elseif kind == "item" then
		local pickup = C_Item and C_Item.PickupItem or PickupItem
		if pickup then pickup(id) end
	elseif kind == "macro" and PickupMacro then
		PickupMacro(id)
	end
	return GetCursorInfo() ~= nil
end

local function Empty(slot)
	if C_ActionBar.HasAction(slot) then
		PickupAction(slot)
		ClearCursor()
	end
end

-- Moves what is in slot a to b, and what was in b to a.
local function Swap(a, b)
	local inA, inB = C_ActionBar.HasAction(a), C_ActionBar.HasAction(b)
	ClearCursor()
	if inA then
		PickupAction(a)
		PlaceAction(b)
		if inB then PlaceAction(a) end
	elseif inB then
		PickupAction(b)
		PlaceAction(a)
	end
	ClearCursor()
end

-- Puts in slot `to` the same thing as is in slot `from` (a spell can be in two slots). Returns
-- false when it could not be put there.
local function Copy(from, to)
	local held = Read(from)
	if held == false then
		Empty(to)
		return true
	elseif type(held) ~= "table" then
		return false
	end
	ClearCursor()
	if Pickup(held) then
		PlaceAction(to)
		ClearCursor()
		return true
	end
	ClearCursor()
	return false
end

-- Runs fn with the slots being this file's to move. Out of combat.
local function Moving(fn, ...)
	busy = true
	local ok, a, b = pcall(fn, ...)
	busy = false
	ClearCursor()
	if not ok then error(a, 0) end
	return a, b
end

---------------------------------------------------------------------------
-- Writing down and putting back
---------------------------------------------------------------------------
-- Primary (1) or Secondary (2), as the talent window has them; nil while the game does not say
-- (early at login) or seals it. The way 1.x read it, which was right in the game.
local function ActiveGroup()
	local get = C_SpecializationInfo and C_SpecializationInfo.GetActiveSpecGroup or GetActiveTalentGroup
	local group = get and get()
	if ns.IsSealed(group) or (group ~= 1 and group ~= 2) then
		return nil
	end
	return group
end
Profiles.GetActiveGroup = ActiveGroup

-- The talents the profile was last chosen for: a switch is a change from these
local lastGroup

-- The game keeps a set of controller slots for each talent group, and swaps them itself at a
-- switch. Until the profile has followed the switch (FollowGroup), the slots hold the other
-- talent group's things, not the loaded profile's: nothing may be written down from them then.
local function SlotsAreTheProfiles()
	local group = ActiveGroup()
	return lastGroup == nil or group == nil or group == lastGroup
end

local function CountHeld(record)
	local held = 0
	for _, wanted in pairs(record) do
		if type(wanted) == "table" then held = held + 1 end
	end
	return held
end

local warned = {} -- [profile] = true: a refused write was said in chat for it this session

-- A write was refused: it is kept, with what was going on, and said once a session.
local function Refused(profile, reason, before, after)
	local log = ns.setup.wipeLog
	if type(log) ~= "table" then
		log = {}
		ns.setup.wipeLog = log
	end
	log[#log + 1] = {
		when = date and date("%Y-%m-%d %H:%M:%S") or nil,
		reason = reason or "unknown",
		profile = profile.name,
		before = before,
		after = after,
		group = ActiveGroup(),
		lastGroup = lastGroup,
		following = Profiles.IsFollowing and Profiles.IsFollowing() or nil,
	}
	while #log > WIPE_LOG do table.remove(log, 1) end
	if not warned[profile] then
		warned[profile] = true
		ns.Print(("Profile %s's buttons are kept: %d of its %d would have been written down as empty at once (%s). If you emptied them on purpose, type /gpu slots save; /gpu slots restore puts them back on your bars."):format(
			profile.name, before - after, before, reason or "unknown"))
	end
end

-- Out of combat. Writes down what every slot holds, for the loaded profile. A slot the profile
-- wanted filled and that could not be (a spell another talent group has, an item that is in the
-- bank) keeps what it wanted in the record, until the player puts something else there.
-- `reason` says what asked for it (kept when a write is refused); `force`: the player's own
-- change, written down even when it empties most of the buttons.
function Profiles:Record(reason, force)
	local profile = ns.profile
	if not profile or busy or InCombatLockdown() or not Layout.HasGamepadSlots() then
		return false
	end
	if not SlotsAreTheProfiles() then
		return false
	end
	local record, unfilled = {}, profile.unfilled or {}
	local old = profile.slots or {}
	for _, slot in ipairs(Layout.GetGamepadSlots()) do
		local held = Read(slot)
		if held == nil then
			return false -- sealed: what is written down stays as it is
		end
		if held == false and unfilled[slot] and old[slot] then
			record[slot] = old[slot]
		else
			record[slot] = held
		end
	end
	local before, after = CountHeld(old), CountHeld(record)
	if not force and before >= WIPE_LEAST and before - after >= before * WIPE_SHARE then
		Refused(profile, reason, before, after)
		return false
	end
	for slot in pairs(unfilled) do
		if record[slot] ~= old[slot] then unfilled[slot] = nil end
	end
	profile.slots = record
	profile.unfilled = next(unfilled) and unfilled or nil
	return true
end

-- Out of combat. Makes every slot hold what is written down for the loaded profile. Returns how
-- many slots were changed and how many could not be filled: those are left empty, and wanted.
function Profiles:Restore()
	local profile = ns.profile
	local record = profile.slots
	if type(record) ~= "table" or not Layout.HasGamepadSlots() then
		return 0, 0
	end
	local changed, missing = 0, 0
	local unfilled = {}
	Moving(function()
		ClearCursor()
		for _, slot in ipairs(Layout.GetGamepadSlots()) do
			local wanted, held = record[slot] or false, Read(slot)
			if wanted ~= "keep" and held ~= nil and not Same(wanted, held) then
				if wanted == false then
					Empty(slot)
				elseif Pickup(wanted) then
					PlaceAction(slot)
					ClearCursor()
				else
					ClearCursor()
					Empty(slot)
					unfilled[slot] = true
					missing = missing + 1
				end
				changed = changed + 1
			end
		end
	end)
	profile.unfilled = next(unfilled) and unfilled or nil
	return changed, missing
end

-- Out of combat. Fills the slots the loaded profile wanted filled and that could not be, when
-- they can be now (a spell of these talents that the spell book did not have yet when the
-- profile was put back). A slot the player has put something in since is left as it is.
-- Returns how many were filled.
function Profiles:FillUnfilled()
	local profile = ns.profile
	local unfilled, record = profile and profile.unfilled, profile and profile.slots
	if not unfilled or type(record) ~= "table" or busy or InCombatLockdown() or not Layout.HasGamepadSlots()
		or not SlotsAreTheProfiles() then
		return 0
	end
	local filled = 0
	Moving(function()
		ClearCursor()
		for slot in pairs(unfilled) do
			local wanted = record[slot]
			if type(wanted) ~= "table" then
				unfilled[slot] = nil
			elseif Read(slot) == false and Pickup(wanted) then
				PlaceAction(slot)
				ClearCursor()
				unfilled[slot] = nil
				filled = filled + 1
			else
				ClearCursor()
			end
		end
	end)
	profile.unfilled = next(unfilled) and unfilled or nil
	return filled
end

-- A slot changed: what the loaded profile holds is written down once things are quiet.
local function RecordSoon()
	if waiting or busy or not ns.profile then
		return
	end
	waiting = true
	local asked = generation
	C_Timer.After(SETTLE, function()
		waiting = false
		if asked == generation then
			ns.RunOutOfCombat("profile-record", function() Profiles:Record("a button changed") end)
		end
	end)
end

---------------------------------------------------------------------------
-- Loading a profile
---------------------------------------------------------------------------
-- Loads profile `id`. Out of combat: in a fight it is done when the fight ends, and that is said.
-- Returns true when it was loaded now. `switched`: the game has just swapped in another talent
-- group's slots, so the profile that was loaded is not written down from them.
function Profiles:Load(id, quiet, switched)
	local profile = ns.setup.profiles[id]
	if not profile then
		return false
	end
	if InCombatLockdown() then
		ns.Print(("Profile %s loads when the fight ends: the game fills the controller's slots outside a fight only."):format(profile.name))
		ns.RunOutOfCombat("profile-load", function() Profiles:Load(id, quiet, switched) end)
		return false
	end
	if id == ns.setup.active then
		return true
	end
	generation = generation + 1
	waiting = false
	if not switched then
		self:Record("before loading another profile")
	end
	ns.SelectProfile(id)
	local _, missing = self:Restore()
	if profile.slots == nil then
		self:Record("a new profile", true)
	end
	if not quiet then
		ns.Print(("Profile %s is loaded."):format(profile.name))
	end
	if missing > 0 then
		ns.Print(("Profile %s: %d of its buttons could not be filled (a spell this character does not have now, or an item or macro that is gone). They are kept for it, and filled when they can be."):format(profile.name, missing))
	end
	ns.Refresh()
	if ns.Console then ns.Console:Refresh() end
	return true
end

---------------------------------------------------------------------------
-- Making, copying, renaming and deleting
---------------------------------------------------------------------------
local function DeepCopy(value)
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, inner in pairs(value) do copy[key] = DeepCopy(inner) end
	return copy
end

-- A new profile, empty or a copy of profile `from` (the copy is made once; after that the two
-- are independent). Returns its id.
function Profiles:Create(name, from)
	local setup = ns.setup
	local id = setup.nextId
	setup.nextId = id + 1
	local profile
	if from and setup.profiles[from] then
		if from == setup.active then self:Record("before copying the profile") end
		profile = DeepCopy(setup.profiles[from])
		profile.name = name
	else
		profile = ns.NewProfile(name)
		profile.slots = {} -- nothing in its slots
	end
	ns.SanitizeProfile(profile)
	setup.profiles[id] = profile
	setup.order[#setup.order + 1] = id
	return id
end

function Profiles:Rename(id, name)
	local profile = ns.setup.profiles[id]
	if profile and type(name) == "string" and name ~= "" then
		profile.name = name
		return true
	end
	return false
end

-- Deletes a profile; never the one in use. It leaves the talents' lists it was on. Returns
-- true, or false and why not.
function Profiles:Delete(id)
	local setup = ns.setup
	if not setup.profiles[id] or #setup.order < 2 then
		return false, "There has to be one profile at least."
	end
	if id == setup.active then
		return false, "This profile is in use: switch to another first."
	end
	setup.profiles[id] = nil
	for i, candidate in ipairs(setup.order) do
		if candidate == id then table.remove(setup.order, i) break end
	end
	for group = 1, 2 do self:RemoveFromList(group, id) end
	return true
end

---------------------------------------------------------------------------
-- The talents' lists: Primary (1) and Secondary (2) each have a list of profiles. Switching to
-- the talents in the game (or logging in with them) loads the first; the Switch profile job goes
-- to the next on the active talents' list. Changing a list loads nothing.
---------------------------------------------------------------------------
function Profiles:GetList(group)
	local lists = ns.setup.specLists
	lists[group] = lists[group] or {}
	return lists[group]
end

function Profiles:IsOnList(group, id)
	for _, listed in ipairs(self:GetList(group)) do
		if listed == id then return true end
	end
	return false
end

function Profiles:AddToList(group, id)
	if not ns.setup.profiles[id] or self:IsOnList(group, id) then return false end
	local list = self:GetList(group)
	list[#list + 1] = id
	return true
end

function Profiles:RemoveFromList(group, id)
	local list = self:GetList(group)
	for i, listed in ipairs(list) do
		if listed == id then
			table.remove(list, i)
			return true
		end
	end
	return false
end

-- Moves a profile to the top of a list: the one the talents load
function Profiles:MakeFirst(group, id)
	if self:RemoveFromList(group, id) then
		table.insert(self:GetList(group), 1, id)
		return true
	end
	return false
end

-- The talent groups whose list has a profile, in order
function Profiles:GetGroups(id)
	local groups = {}
	for group = 1, 2 do
		if self:IsOnList(group, id) then groups[#groups + 1] = group end
	end
	return groups
end

-- Talents with an empty list are given the profile in use
function Profiles:TieToActiveSpec()
	local group = Profiles.GetActiveGroup and Profiles.GetActiveGroup()
	if group and ns.setup.active and #self:GetList(group) == 0 then
		self:AddToList(group, ns.setup.active)
	end
end

-- The Switch profile job: the next profile on the active talents' list, after the one in use
-- (the first when the one in use is not on it). Out of combat: in a fight it loads after.
function Profiles:SwitchNext()
	local group = Profiles.GetActiveGroup()
	local list = group and self:GetList(group) or {}
	if #list < 2 and (list[1] == nil or list[1] == ns.setup.active) then
		ns.Print("There is no other profile on this talents' list: add one on the Profile tab (/gpu).")
		return false
	end
	local at = 0
	for i, id in ipairs(list) do
		if id == ns.setup.active then at = i end
	end
	return self:Load(list[at % #list + 1])
end

---------------------------------------------------------------------------
-- Pages
---------------------------------------------------------------------------
local function RecordAfter()
	Profiles:Record("a page or version changed", true)
	ns.Refresh()
end

-- Adds a page after the last, empty or a copy of page `from` (its buttons and their jobs; not its
-- stance versions). Out of combat. Returns the page, or nil and why not.
function Profiles:AddPage(from)
	if InCombatLockdown() then
		return nil, "The game fills the controller's slots outside a fight only."
	end
	local profile = ns.profile
	if not Layout.CanAddPage(profile) then
		return nil, "There is no room for another page: the controller's slots are all in use (each page takes 32, each stance version 8)."
	end
	local page = profile.pageCount + 1
	local record = { off = {}, jobs = {}, versions = {} }
	if from and profile.pages[from] then
		record.off = DeepCopy(profile.pages[from].off)
		record.jobs = DeepCopy(profile.pages[from].jobs)
	end
	profile.pages[page] = record
	profile.pageCount = page
	Moving(function()
		for _, set in ipairs(Layout.SETS) do
			for index = 1, 8 do
				local slot = Layout.GetSlot(set, index, page)
				if from then
					Copy(Layout.GetSlot(set, index, from), slot)
				else
					Empty(slot)
				end
			end
		end
	end)
	RecordAfter()
	return page
end

-- Names a page of the profile in use; an empty name gives it back its number ("Page 2").
function Profiles:RenamePage(page, name)
	local record = ns.profile.pages[page]
	if not record then return false end
	name = name and name:match("^%s*(.-)%s*$") or ""
	record.name = name ~= "" and name:sub(1, 40) or nil
	return true
end

-- Makes page `to` a copy of page `from`: its buttons, their jobs and what is in its slots (not
-- its stance versions). What page `to` had is replaced. Out of combat. Returns true, or false and
-- why not.
function Profiles:CopyPage(to, from)
	if InCombatLockdown() then
		return false, "The game fills the controller's slots outside a fight only."
	end
	local profile = ns.profile
	if to == from or not profile.pages[to] or not profile.pages[from] then
		return false
	end
	profile.pages[to].off = DeepCopy(profile.pages[from].off)
	profile.pages[to].jobs = DeepCopy(profile.pages[from].jobs)
	Moving(function()
		for _, set in ipairs(Layout.SETS) do
			for index = 1, 8 do
				Copy(Layout.GetSlot(set, index, from), Layout.GetSlot(set, index, to))
			end
		end
	end)
	RecordAfter()
	return true
end

-- Removes a page and everything on it, its stance versions too. The pages after it move up.
-- Never the last page there is. Out of combat.
function Profiles:RemovePage(page)
	if InCombatLockdown() then
		return false, "The game moves the controller's slots outside a fight only."
	end
	local profile = ns.profile
	if profile.pageCount < 2 or not profile.pages[page] then
		return false, "A profile has at least one page."
	end
	for set, forms in pairs(profile.pages[page].versions) do
		for spell in pairs(forms) do self:RemoveVersion(page, set, spell, true) end
	end
	Moving(function()
		for later = page, profile.pageCount - 1 do
			for offset = 0, 31 do
				Swap(Layout.GetBarFirst(later, 0) + offset, Layout.GetBarFirst(later + 1, 0) + offset)
			end
		end
		for offset = 0, 31 do
			Empty(Layout.GetBarFirst(profile.pageCount, 0) + offset)
		end
	end)
	table.remove(profile.pages, page)
	profile.pageCount = profile.pageCount - 1
	if profile.page > page or profile.page > profile.pageCount then
		profile.page = math.max(1, profile.page - 1)
	end
	RecordAfter()
	return true
end

-- Turns a bar of a page on or off. A bar that is off has no stance versions: they go.
function Profiles:SetBarOn(page, set, on)
	local record = ns.profile.pages[page]
	if not record then
		return false
	end
	if not on then
		if InCombatLockdown() and next(record.versions[set] or {}) then
			return false, "The bar's stance versions are taken out of the controller's slots, which the game allows outside a fight only."
		end
		for spell in pairs(record.versions[set] or {}) do self:RemoveVersion(page, set, spell, true) end
	end
	record.off[set] = not on or nil
	ns.RequestRefresh()
	return true
end

---------------------------------------------------------------------------
-- Stance versions
---------------------------------------------------------------------------
-- A bar of a page gets a version of its own for a stance (by its spell): eight slots of its own,
-- starting empty, so the stance is seen to change the bar; its buttons keep the bar's jobs (Jump
-- stays Jump in Bear Form). Out of combat. Returns true, or
-- false and why not.
function Profiles:AddVersion(page, set, spell)
	if InCombatLockdown() then
		return false, "The game fills the controller's slots outside a fight only."
	end
	local profile = ns.profile
	local record = profile.pages[page]
	if not record or record.off[set] then
		return false, "That bar is off on that page."
	end
	if Layout.GetVersion(page, set, spell) then
		return true
	end
	if not Layout.CanAddVersion(profile) then
		return false, "There is no room for another stance version: the controller's slots are all in use (each page takes 32, each version 8)."
	end
	local count = Layout.CountVersions(profile)
	-- Its own buttons start as action slots, empty: none of the bar's jobs
	local version = { block = count + 1, jobs = {} }
	record.versions[set] = record.versions[set] or {}
	record.versions[set][spell] = version
	Moving(function()
		for index = 1, 8 do
			Empty(Layout.GetVersionSlot(version, index))
		end
	end)
	RecordAfter()
	return true
end

-- The forms of this character a bar of a page has no version for, and how many it has
function Profiles:FormsWithout(page, set)
	local missing, have = {}, 0
	for _, form in ipairs(Layout.GetForms()) do
		if Layout.GetVersion(page, set, form.spell) then
			have = have + 1
		else
			missing[#missing + 1] = form.spell
		end
	end
	return missing, have
end

-- Every form gets a version of this bar of this page (on), or none has one (off): what 1.x's
-- "Change with stance" ticks did. All or nothing: refused, with why, when the slots have no room
-- for every one. Out of combat.
function Profiles:SetBarFollowsForms(page, set, on)
	if InCombatLockdown() then
		return false, "The game fills the controller's slots outside a fight only."
	end
	local missing, have = self:FormsWithout(page, set)
	if on then
		if #missing == 0 then return true end
		local used, blocks = Layout.GetBudget()
		if used + #missing > blocks then
			return false, ("Not enough room: this needs %d blocks of eight slots and %d are free. Make a page inactive, or untick another bar that changes with %s."):format(#missing, blocks - used, Layout.HasDemons() and "demons" or "forms")
		end
		for _, spell in ipairs(missing) do
			local ok, why = self:AddVersion(page, set, spell)
			if not ok then return false, why end
		end
		return true
	end
	local record = ns.profile.pages[page]
	local spells = {}
	for spell in pairs(record and record.versions[set] or {}) do spells[#spells + 1] = spell end
	for _, spell in ipairs(spells) do self:RemoveVersion(page, set, spell, true) end
	RecordAfter()
	return true
end

-- Removes a version. The last one made moves into its slots, so that they stay together at the
-- end of the controller's slots. Out of combat.
function Profiles:RemoveVersion(page, set, spell, noRefresh)
	if InCombatLockdown() then
		return false, "The game moves the controller's slots outside a fight only."
	end
	local profile = ns.profile
	local forms = profile.pages[page] and profile.pages[page].versions[set]
	local version = forms and forms[spell]
	if not version then
		return false
	end
	local count = Layout.CountVersions(profile)
	local last
	for p = 1, profile.pageCount do
		for _, byForm in pairs(profile.pages[p].versions) do
			for _, other in pairs(byForm) do
				if other.block == count then last = other end
			end
		end
	end
	Moving(function()
		if last and last ~= version then
			for index = 1, 8 do
				Swap(Layout.GetVersionSlot(version, index), Layout.GetVersionSlot(last, index))
			end
			last.block = version.block
			version.block = count
		end
		for index = 1, 8 do
			Empty(Layout.GetVersionSlot(version, index))
		end
	end)
	forms[spell] = nil
	if not next(forms) then
		profile.pages[page].versions[set] = nil
	end
	if not noRefresh then
		RecordAfter()
	end
	return true
end

---------------------------------------------------------------------------
-- Talent groups
---------------------------------------------------------------------------
-- Loads the profile linked to the active talents if they changed; talents with no profile linked
-- are given the one in use. Out of combat.
--
-- The game has just swapped in the other talent group's slots: what they hold belongs to no
-- profile, so the profile that was loaded is not written down from them (it was, whenever a slot
-- changed before the switch), and the profile that follows is put back over them, even when it
-- is the same one.
local function FollowGroup(quiet)
	local group = ActiveGroup()
	if not group or group == lastGroup then
		return
	end
	local switched = lastGroup ~= nil
	lastGroup = group
	local id = Profiles:GetList(group)[1]
	if id and id ~= ns.setup.active and ns.setup.profiles[id] then
		Profiles:Load(id, quiet, switched)
	else
		Profiles:TieToActiveSpec()
		if switched then
			generation = generation + 1
			waiting = false
			local changed, missing = Profiles:Restore()
			Profiles:Record("after a talent switch")
			if missing > 0 then
				ns.Print(("Profile %s: %d of its buttons could not be filled (a spell these talents do not have, or an item or macro that is gone). They are kept for it, and filled when they can be."):format(ns.profile.name, missing))
			end
			if changed > 0 then ns.Refresh() end
		end
	end
	if ns.Console then ns.Console:Refresh() end
end

-- At login, before the bar is first set up (Core.lua). The talents may not be known yet: then
-- entering the world settles it (FollowGroup).
function Profiles:OnLogin()
	local group = ActiveGroup()
	local id = group and self:GetList(group)[1]
	if id and id ~= ns.setup.active and ns.setup.profiles[id] then
		-- Nothing is on screen yet: the slots are filled as the profile is chosen.
		if not InCombatLockdown() and Layout.HasGamepadSlots() then
			self:Record("login, before loading the talents' profile")
		end
		ns.SelectProfile(id)
		if not InCombatLockdown() then
			Layout.Prepare()
			self:Restore()
		end
	end
	Layout.Prepare()
	if ns.setup.restoreAtLogin then
		-- Asked for once, by hand in the saved settings: the slots are made to hold what the
		-- profile has written down, before anything is written down from them.
		ns.setup.restoreAtLogin = nil
		if not InCombatLockdown() and Layout.HasGamepadSlots() then
			self:Restore()
		end
	end
	if group then
		lastGroup = group
		self:TieToActiveSpec()
	end
	if ns.profile.slots == nil and not InCombatLockdown() then
		-- The character's first profile starts with what the controller's slots hold.
		self:Record("the first profile", true)
	end
end

-- After a switch the game is given a moment to finish its part; then, out of a fight, the
-- profile follows. Entering the world looks again, as 1.x did, for talents that were not known
-- at login or changed while loading.
--
-- The game says the talents have switched before the spell book has the new talents' spells:
-- put back then, a spell only these talents have cannot be picked up, and its slot stays empty.
-- So while the spell book keeps changing after a switch, the profile waits for it (SPELLS_WAIT
-- at most); a slot that still could not be filled is filled once its spell is there (FillSoon).
local following = false -- a switch is waiting to be followed
local followSince = 0

local function FollowLater()
	generation = generation + 1
	local asked = generation
	C_Timer.After(AFTER_SWITCH, function()
		if asked == generation then
			following = false
			ns.RunOutOfCombat("profile-group", function() FollowGroup() end)
		end
	end)
end

function Profiles.IsFollowing()
	return following
end

local function FollowSoon()
	following = true
	followSince = GetTime()
	FollowLater()
end

local filling = 0
local function FillSoon()
	if not ns.profile or not ns.profile.unfilled then
		return
	end
	filling = filling + 1
	local asked = filling
	C_Timer.After(AFTER_SWITCH, function()
		if asked == filling then
			ns.RunOutOfCombat("profile-fill", function()
				if Profiles:FillUnfilled() > 0 then
					Profiles:Record("buttons filled once their spells came")
					ns.Refresh()
				end
			end)
		end
	end)
end

local function SpellsChanged()
	if following and GetTime() - followSince < SPELLS_WAIT then
		FollowLater()
	elseif not following then
		FillSoon()
	end
end
ns.On("SPELLS_CHANGED", SpellsChanged)
ns.On("LEARNED_SPELL_IN_SKILL_LINE", SpellsChanged)
if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid("ACTIVE_TALENT_GROUP_CHANGED") then
	ns.On("ACTIVE_TALENT_GROUP_CHANGED", FollowSoon)
end
ns.On("PLAYER_ENTERING_WORLD", FollowSoon)

ns.On("ACTIONBAR_SLOT_CHANGED", RecordSoon)
ns.On("PLAYER_LOGOUT", function()
	if ns.profile and not InCombatLockdown() then
		Profiles:Record("logout or reload")
	end
end)

-- /gpu slots save | restore: after a refused write, the player says which is right.
function Profiles:SlotsCommand(what)
	if InCombatLockdown() then
		ns.Print("In combat; type it again when the fight is over.")
		return false
	end
	if not ns.profile or not Layout.HasGamepadSlots() then
		return false
	end
	warned[ns.profile] = nil
	if what == "save" then
		if self:Record("by hand", true) then
			ns.Print(("Profile %s: what your bars hold now is written down."):format(ns.profile.name))
			return true
		end
		ns.Print("Not now: the talents are switching. Try again in a moment.")
		return false
	end
	generation = generation + 1
	waiting = false
	local changed, missing = self:Restore()
	ns.Print(("Profile %s: %d buttons put back%s."):format(ns.profile.name, changed - missing,
		missing > 0 and (", %d could not be (a spell you do not have now, or an item or macro that is gone)"):format(missing) or ""))
	ns.Refresh()
	return true
end
