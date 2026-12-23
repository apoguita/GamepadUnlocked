local _, ns = ...

-- Mounts of the game's journal. A slot of the game's holds one as a mount, under a number of the
-- journal's; written down (a profile's slots, a wheel's) it is the spell that summons it: one
-- more spell, as far as the pictures and the saved settings go. From FreeControl 1.10.7, by Sky
-- Truax.
local Mounts = {}
ns.Mounts = Mounts

-- The journal's own button for a random favorite mount is a spell too
-- (Blizzard_MountCollection.xml gives it this one), under a mount number of its own.
local RANDOM_FAVORITE_MOUNT = 268435455
local RANDOM_FAVORITE_SPELL = 150544

-- The spell that summons a mount of the journal, or nil where the game knows no such mount.
function Mounts.GetSpell(mount)
	if type(mount) ~= "number" or not (C_MountJournal and C_MountJournal.GetMountInfoByID) then return nil end
	if mount == RANDOM_FAVORITE_MOUNT then
		return C_Spell.GetSpellName(RANDOM_FAVORITE_SPELL) and RANDOM_FAVORITE_SPELL or nil
	end
	local _, spell = C_MountJournal.GetMountInfoByID(mount)
	return spell
end

-- Whether a spell is one that summons a mount of the journal.
local function IsMountSpell(spell)
	if spell == RANDOM_FAVORITE_SPELL then return true end
	return C_MountJournal ~= nil and C_MountJournal.GetMountFromSpell ~= nil and C_MountJournal.GetMountFromSpell(spell) ~= nil
end

-- The spell of the mount an action slot holds, by what GetActionInfo says of the slot (none of it
-- sealed); nil for anything that is no mount.
function Mounts.GetActionSpell(kind, id, subKind)
	if kind == "summonmount" or kind == "mount" then
		return Mounts.GetSpell(id)
	elseif kind == "companion" and subKind == "MOUNT" and type(id) == "number" and IsMountSpell(id) then
		return id -- how an older client names a mount in a slot: by its spell
	end
	return nil
end

-- Puts a mount on the cursor as the journal would, from its place in the journal's list as it is
-- filtered just now. False for a spell that is no mount's, and for a mount not in that list: the
-- caller picks the spell itself up then. Out of combat.
function Mounts.Pickup(spell)
	if not IsMountSpell(spell) then return false end
	if not (C_MountJournal and C_MountJournal.Pickup and C_MountJournal.GetNumDisplayedMounts and C_MountJournal.GetDisplayedMountInfo) then return false end
	if spell == RANDOM_FAVORITE_SPELL then
		C_MountJournal.Pickup(0)
		return GetCursorInfo() ~= nil
	end
	for index = 1, C_MountJournal.GetNumDisplayedMounts() do
		local _, shown = C_MountJournal.GetDisplayedMountInfo(index)
		if shown == spell then
			C_MountJournal.Pickup(index)
			return GetCursorInfo() ~= nil
		end
	end
	return false
end
