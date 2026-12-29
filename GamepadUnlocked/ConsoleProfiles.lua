local _, ns = ...
local C = ns.Console

-- The Profile tab of the settings window (Console.lua), its first: the only place profiles are
-- made, renamed, deleted and given to the Primary and Secondary talents (the talent window's two
-- groups). The profile in use is the active talents', and it is the only one every other tab
-- changes: the other talents' profile, or another character's, is changed by switching to them.
--
-- Profiles belong to the character (GamepadUnlockedSetupDB).

local Profiles = ns.Profiles

local function Name(id)
	local profile = ns.setup.profiles[id]
	return profile and profile.name or "None"
end

-- The profiles in the order they were made
local function Order()
	return ns.setup.order
end

-- The talent window's names for the two talent groups: Primary and Secondary
local GROUP_NAME = { "Primary", "Secondary" }

local function SpecName(group)
	return GROUP_NAME[group] or ("Talent group %d"):format(group)
end

local function SpecList(id)
	local names = {}
	for _, group in ipairs(Profiles:GetGroups(id)) do names[#names + 1] = SpecName(group) end
	return names
end

-- A profile asked to be deleted: X again deletes it
local deleting

-- A bar's own buttons in forms asked to be unticked: A again does it
local formsOffAsked
-- A page asked to be turned off: A again does it
local pageRemoveAsked
-- The page the Pages section is about (Page < Page 1 >)
local pageViewed

-- What the game calls what changes a class's bar: a Druid's forms, a Warrior's stances, a
-- Rogue's Stealth, a Warlock's demons. Nil for every other class, which is shown nothing of it.
local CLASS_FORMS = {
	DRUID = { title = "Forms", one = "form", with = "with forms", each = "in each of your forms", while_ = "while you are in that form" },
	WARRIOR = { title = "Stances", one = "stance", with = "with stances", each = "in each of your stances", while_ = "while you are in that stance" },
	ROGUE = { title = "Stealth", one = "Stealth", with = "in Stealth", each = "in Stealth", while_ = "while you are in Stealth" },
	WARLOCK = { title = "Demons", one = "demon", with = "with demons", each = "for each of your demons", while_ = "while that demon is out" },
}
local function ClassForms()
	local _, class = UnitClass("player")
	local word = CLASS_FORMS[class]
	if word and ns.Layout.HasStances() and #ns.Layout.GetForms() > 0 then return word end
	return nil
end

local function AskName(title, text, onDone)
	C:AskText({ kicker = "Name of the profile", title = title, text = text or "", maxLetters = 40, onDone = function(name)
		if name and name ~= "" then onDone(name) end
		C:Render()
	end })
end

C:AddTab({ key = "profile", label = "Profile", sections = {
	{ key = "profiles", label = "Profiles", tip = "Your Primary and your Secondary talents each have a list of profiles; below, this character's profiles: make, rename and delete them. The profile in use is the only one every other tab changes.", rows = function(b, page)
		local active = Profiles.GetActiveGroup and Profiles.GetActiveGroup()
		b.info(("In use: %s. Switching talents in the game loads the profile chosen for them; choosing one here loads nothing."):format(Name(ns.setup.active)))
		-- The profile each talents load: Primary < DPS >, among the ones available to them
		for group = 1, 2 do
			local list = Profiles:GetList(group)
			local name = SpecName(group)
			b.choice({ id = "first" .. group, label = name .. (group == active and " (active)" or ""),
				tip = ("The profile loaded when you switch to your %s talents in the game, or log in with them. Left and Right go through the profiles available to them (the list below)."):format(name),
				disabled = #list == 0,
				text = function() return list[1] and Name(list[1]) or "None available" end,
				step = function(delta)
					if #list < 2 then return end
					-- Round the available ones: the first goes last, or the last first
					if delta > 0 then
						table.insert(list, table.remove(list, 1))
					else
						table.insert(list, 1, table.remove(list))
					end
				end })
		end
		-- Which profiles each talents can have: only those, and a line to add another
		for group = 1, 2 do
			local name = SpecName(group)
			local list = Profiles:GetList(group)
			b.header("Available for " .. name)
			for _, id in ipairs(list) do
				b.value({ id = ("on%d-%d"):format(group, id), label = Name(id), text = "Remove",
					tip = ("Available for %s: it can be chosen on the %s line above, and Switch profile goes to it. A removes it from here; the profile itself stays."):format(name, name),
					onA = function() Profiles:RemoveFromList(group, id) end, verb = "Remove" })
			end
			local others = {}
			for _, id in ipairs(Order()) do
				if not Profiles:IsOnList(group, id) then others[#others + 1] = { action = id, name = Name(id) } end
			end
			b.button({ id = "add" .. group, label = "Add a profile...",
				tip = #others == 0 and "Every profile is available already. Make another under Profiles." or ("Makes one of your other profiles available for %s."):format(name),
				disabled = #others == 0,
				func = function()
					page:OpenPicker({ kicker = "Available for " .. name, title = "Add a profile",
						lists = { { label = "Profiles", current = false, entries = function() return others end } },
						onChoose = function(entry)
							Profiles:AddToList(group, entry.action)
							page:ClosePicker()
						end })
				end })
		end
		-- The profiles themselves, under a heading
		b.header("Profiles")
		for _, id in ipairs(Order()) do
			local specs = SpecList(id)
			local inUse = id == ns.setup.active
			b.value({ id = "profile" .. id, label = Name(id),
				text = #specs > 0 and ("On " .. table.concat(specs, ", ")) or "On no list",
				title = Name(id) .. (inUse and " (in use)" or ""),
				tip = (#specs > 0 and ("On the list of your %s talents."):format(table.concat(specs, " and ")) or "On neither your Primary's nor your Secondary's list.")
					.. " A renames it." .. (inUse and "" or " X deletes it."),
				onA = function()
					AskName("Rename", Name(id), function(name) Profiles:Rename(id, name) end)
				end, verb = "Rename",
				onX = not inUse and function()
					if deleting ~= id then
						deleting = id
						C:Toast(("X again to delete %s."):format(Name(id)), true)
						return
					end
					deleting = nil
					local name = Name(id)
					local ok, why = Profiles:Delete(id)
					C:Toast(ok and ("Profile %s is deleted."):format(name) or why, not ok)
				end or nil, xVerb = "Delete" })
		end
		b.button({ id = "new", label = "New profile", tip = "A new, empty profile: every button an action slot, nothing in the slots. Give it to your Primary or Secondary talents under Talents to use it.", func = function()
			AskName("New profile", "", function(name) Profiles:Create(name) end)
		end })
		b.button({ id = "copy", label = "New profile, a copy of the one in use", tip = "A new profile that starts as a copy of the one in use, its slots included. The two are separate from then on.", func = function()
			AskName("New profile", Name(ns.setup.active) .. " copy", function(name) Profiles:Create(name, ns.setup.active) end)
		end })
	end },
	{ key = "pages", label = "Pages", tip = "The pages of the profile in use: which are on, their names, and how many there is room for.", rows = function(b, view)
		local Layout = ns.Layout
		local count = Layout.GetPageCount()
		local used, blocks = Layout.GetBudget()
		-- Pages there is room for: the ones on, and as many more as the room left takes
		local available = count + math.floor((blocks - used) / 4)
		local word = ClassForms()
		if not pageViewed or pageViewed > available then pageViewed = 1 end
		local page = pageViewed
		local on = page <= count
		b.info(("Pages available: %d, %d active. An active page uses room in the controller's slots%s; an inactive one uses none. Pages become active and inactive in order."):format(
			available, count, word and (", and so does a bar that changes " .. word.with .. ": the more of those, the fewer pages") or ""))
		-- Page < Page 1 >: which page the lines below are about (the bar's page is not changed)
		b.choice({ id = "page", label = "Page",
			tip = ("Left and Right go through the %d pages available; the lines below are about the one chosen. The page your bar shows does not change."):format(available),
			text = function()
				return Layout.GetPageName(page) .. (page <= Layout.GetPageCount() and "" or " (inactive)")
			end,
			step = function(delta)
				pageViewed = (page - 1 + delta) % available + 1
				pageRemoveAsked, formsOffAsked = nil, nil
			end })
		do
			local changeable = page > 1 and (page == count or page == count + 1)
			b.check({ id = "pageOn", label = "Active",
				disabled = not changeable,
				tip = page == 1 and "Page 1 is always active: a profile has one page at least."
					or changeable and (on and ("Unticking turns page %d off: its buttons and name are emptied, so it asks first."):format(page) or ("Ticking makes page %d active, empty."):format(page))
					or (on and ("Untick the pages after page %d first."):format(page) or ("Make page %d active first."):format(page - 1)),
				get = function() return page <= Layout.GetPageCount() end,
				set = function(value)
					if InCombatLockdown() then
						return C:Toast("Pages cannot be changed in combat: the game fills the controller's slots outside a fight only.", true)
					end
					local ok, why
					if value then
						pageRemoveAsked = nil
						ok, why = Profiles:AddPage()
					else
						if pageRemoveAsked ~= page then
							pageRemoveAsked = page
							return C:Toast(("A again to make page %d inactive and empty its buttons."):format(page), true)
						end
						pageRemoveAsked = nil
						ok, why = Profiles:RemovePage(page)
					end
					if not ok and why then C:Toast(why, true) end
					ns.Options:Sync()
				end })
		end
		if not on then return end
		b.value({ id = "pageName", label = "Name", text = Layout.GetPageName(page),
			tip = "A renames the page. An empty name gives it back its number.",
			onA = function()
				C:AskText({ kicker = "Name of the page", title = "Rename", text = Layout.GetPageRecord(page).name or "", maxLetters = 40,
					onDone = function(name)
						if name then Profiles:RenamePage(page, name) end
						ns.Options:Sync()
						C:Render()
					end })
			end, verb = "Rename" })
		-- What changes with the class's forms, stances or Stealth: nothing for a class without
		if word then
			for _, set in ipairs(Layout.SETS) do
				local bar = Layout.GetSetName(set)
				local id = ("forms%d-%d"):format(page, set)
				b.check({ id = id, label = ("%s changes %s"):format(bar, word.with), disabled = not Layout.IsBarOn(set, page),
					tip = ("Ticked: on this page, the %s has its own buttons %s, shown %s, in a fight too. They start empty. Unticking empties them, so it asks first."):format(bar, word.each, word.while_),
					get = function()
						local missing, have = Profiles:FormsWithout(page, set)
						return have > 0 and #missing == 0
					end,
					set = function(value)
						if InCombatLockdown() then
							return C:Toast(("%s cannot be changed in combat: the game fills the controller's slots outside a fight only."):format(word.title), true)
						end
						if not value then
							local _, have = Profiles:FormsWithout(page, set)
							if have > 0 and formsOffAsked ~= id then
								formsOffAsked = id
								return C:Toast(("A again to untick it: the %s's own buttons %s on this page are emptied."):format(bar, word.each), true)
							end
						end
						formsOffAsked = nil
						local ok, why = Profiles:SetBarFollowsForms(page, set, value)
						if not ok and why then C:Toast(why, true) end
						ns.Options:Sync()
					end })
			end
		end
		if count > 1 then
			local others = {}
			for other = 1, count do
				if other ~= page then others[#others + 1] = { action = other, name = Layout.GetPageName(other) } end
			end
			b.button({ id = "copyPage", label = "Copy from page...",
				tip = "Makes this page a copy of another page: its buttons, their jobs and what is in its slots. What this page had is replaced; its name stays.",
				func = function()
					view:OpenPicker({ kicker = Layout.GetPageName(page), title = "Copy from",
						lists = { { label = "Pages", current = false, entries = function() return others end } },
						onChoose = function(entry)
							local ok, why = Profiles:CopyPage(page, entry.action)
							if ok then C:Toast(("%s is a copy of %s now."):format(Layout.GetPageName(page), Layout.GetPageName(entry.action))) elseif why then C:Toast(why, true) end
							view:ClosePicker()
							ns.Options:Sync()
						end })
				end })
		end
	end },
} })

-- Switching between Primary and Secondary shows at once; the profile follows a moment later
-- (Profiles.lua), and the window is drawn again then too.
for _, event in ipairs({ "ACTIVE_TALENT_GROUP_CHANGED" }) do
	if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event) then
		ns.On(event, function() C:Refresh() end)
	end
end
