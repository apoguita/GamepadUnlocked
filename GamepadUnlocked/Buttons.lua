local _, ns = ...
local Layout = ns.Layout

-- The buttons themselves. Every action slot gets two frames:
--
--   * a visible button that draws the action and answers the mouse (click on release, drag and
--     drop, tooltip), and
--   * an invisible "key" button on top of it that the controller is bound to, which acts on press.
--
-- Cooldowns follow the game's events (the list at the end of this file) and are drawn without
-- reading them, because in combat the game seals their numbers; see UpdateCooldown.
--
-- Both are plain SecureActionButtonTemplate buttons whose click runs Blizzard's own
-- SecureActionButton_OnClick and nothing else, so nothing of ours runs before the protected
-- call and casting keeps working in combat. Two rules follow from that:
--
--   * everything this addon stores on a button lives under button.fc, and
--   * no field that Blizzard's click path reads (popup, isExtra, buttonType) is ever written.
local Buttons = {}
ns.Buttons = Buttons

Buttons.action = {} -- [set][index] = visible action button
Buttons.proxy = {}  -- [set][index] = key button
Buttons.role = {}   -- main layer's command widgets
Buttons.layerRole = { [0] = Buttons.role }

local ART = ns.ART
local ICON_INSET = 2       -- the icon starts just under the inner edge of the rim
local ICON_CROP = 0.07     -- trims the built-in border most spell icons have (square buttons)
local MIN_COUNTDOWN = 1750 -- milliseconds: shorter cooldowns (the global cooldown) show no number
local PROC_SIZE = Layout.BUTTON_SIZE * 128 / 88 -- the glow's picture is larger than the button: see proc() in tools/make_art.py

local all = {}     -- every visible action button
local bySlot = {}  -- [slot] = { [button] = true }, for events that name a slot
local activeSet = 0

---------------------------------------------------------------------------
-- Drawing an action
---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- The glow of a proc
---------------------------------------------------------------------------
-- A button glows while the game says its spell has procced: the same question Blizzard's own
-- action buttons ask (C_SpellActivationOverlay.IsSpellOverlayed), answered by the same two events,
-- so whatever lights up on the regular bars lights up here.
--
-- A handful of abilities are never marked that way: they simply cannot be used until something
-- has happened (Layout.REACTIVE). Those glow from the moment they come free until the game takes
-- them back, they are used, or Layout.REACTIVE_TIME has passed.
--
-- The glow is a picture on the button's overlay frame, shown by alpha and pulsed by an
-- animation, neither of which the game restricts in combat.
local function IsReactiveFree(fc)
	if not (fc.reactive and fc.ready and fc.freeSince) or GetTime() - fc.freeSince >= Layout.REACTIVE_TIME then
		return false
	end
	return fc.reactive ~= "unstealthed" or not IsStealthed()
end

local function UpdateGlow(button)
	local fc = button.fc
	local glow = false
	if fc.hasAction and ns.db.procGlow then
		glow = (fc.spell ~= nil and C_SpellActivationOverlay ~= nil and C_SpellActivationOverlay.IsSpellOverlayed(fc.spell))
			or IsReactiveFree(fc)
	end
	if glow == fc.glowing then
		return
	end
	fc.glowing = glow
	if glow then
		fc.proc:SetAlpha(1)
		fc.procPulse:Play()
	else
		fc.procPulse:Stop()
		fc.proc:SetAlpha(0)
	end
end

-- Follows an ability that can only be used for a moment after something has happened. "Locked"
-- is unusable for a reason other than power: that is its resting state. Coming out of it is the
-- moment it came free.
local function NoteReactive(button, usable, lackingResources)
	local fc = button.fc
	local locked = not usable and not lackingResources
	if locked then
		fc.freeSince = nil
	elseif fc.locked then
		fc.freeSince = GetTime()
		-- Nothing announces that the time is up, so the glow is looked at again when it is.
		C_Timer.After(Layout.REACTIVE_TIME, function()
			ns.Try(UpdateGlow, button)
		end)
	end
	fc.locked = locked
	fc.ready = usable
end

local function UpdateUsable(button)
	local fc = button.fc
	if not fc.hasAction then
		return
	end
	local usable, lackingResources = C_ActionBar.IsUsableAction(fc.slot)
	if fc.outOfRange then
		fc.icon:SetVertexColor(0.9, 0.25, 0.25)
	elseif usable then
		fc.icon:SetVertexColor(1, 1, 1)
	elseif lackingResources then
		fc.icon:SetVertexColor(0.5, 0.5, 1)
	else
		fc.icon:SetVertexColor(0.4, 0.4, 0.4)
	end
	if fc.reactive then
		NoteReactive(button, usable, lackingResources)
		UpdateGlow(button)
	end
end

-- A cooldown is drawn without ever reading it. In combat the game seals when a cooldown started
-- and how long it is (see "Sealed values" in Core.lua): C_ActionBar.GetActionCooldown still
-- answers, but startTime, duration and modRate come back sealed, and a cooldown frame refuses
-- sealed numbers from an addon with an error. Versions up to 1.1.1 handed it exactly those
-- (Cooldown:SetCooldown), so a sweep could not appear for as long as the numbers stayed sealed.
--
-- Two things are never sealed, and they are all a bar needs: isActive, which says whether there
-- is a cooldown to show, and a duration object, which carries the timing to the frame without
-- exposing it. The frame then draws the sweep and the countdown number itself.
local function UpdateCooldown(button)
	local fc = button.fc
	if not fc.hasAction then
		return
	end
	local info = C_ActionBar.GetActionCooldown(fc.slot)
	if info and info.isActive then
		fc.cooldown:SetCooldownFromDurationObject(C_ActionBar.GetActionCooldownDuration(fc.slot))
	else
		fc.cooldown:Clear()
	end
end

-- The count is sealed in combat as well (charges are cooldown information). It is only ever
-- passed on to the font string, which accepts a sealed text.
local function UpdateCount(button)
	local fc = button.fc
	if fc.hasAction then
		fc.count:SetText(C_ActionBar.GetActionDisplayCount(fc.slot))
	end
end

local function UpdateState(button)
	local fc = button.fc
	if fc.hasAction then
		button:SetChecked(C_ActionBar.IsCurrentAction(fc.slot) or C_ActionBar.IsAutoRepeatAction(fc.slot))
	else
		button:SetChecked(false)
	end
end

local function UpdateBadge(button)
	local fc = button.fc
	local alpha = ns.db and ns.db.badgeAlpha or 1
	fc.badge:SetAlpha(alpha)
	fc.badge:SetShown(alpha > 0 and fc.hasAction and fc.set == activeSet)
end

-- The icon and the empty-slot glyph swap by alpha, not Show/Hide. They are anchored to the
-- protected button and this runs in combat (a slot can change mid-fight); alpha is never a
-- protected property, whatever the client thinks of regions anchored to protected frames.
-- The button's own symbol (X, Y, the D-pad's arrows) fills an empty button; a button in use has
-- it small in its corner instead (the badge, Settings: Symbols on buttons in use).
local function GlyphAlpha()
	local alpha = ns.db and ns.db.glyphAlpha
	return type(alpha) == "number" and alpha or 0.5
end
local function ShowIcon(fc, shown)
	fc.icon:SetAlpha(shown and 1 or 0)
	fc.glyph:SetAlpha(shown and 0 or GlyphAlpha())
end

-- A job's button has the small symbol in its corner too, while its bar is the one held
local function UpdateRoleBadge(widget)
	local fc = widget.fc
	local alpha = ns.db and ns.db.badgeAlpha or 1
	fc.badge:SetAlpha(alpha)
	fc.badge:SetShown(alpha > 0 and fc.isJob and fc.set == activeSet or false)
end

-- The ring around an equipped item has the colour of the item's rarity, as the item's border has
-- in the bags. Up to 1.2.0 it was always green, the one colour the regular action bars use, which
-- made a rare item look like an uncommon one. Green is kept for an item used through a macro, and
-- for one the game has not loaded yet: that one is coloured when GET_ITEM_INFO_RECEIVED arrives.
local EQUIPPED_COLOR = { 0.25, 1, 0.3 }

local function UpdateRing(button)
	local fc = button.fc
	fc.ringPending = nil
	if not (fc.hasAction and C_ActionBar.IsEquippedAction(fc.slot)) then
		fc.equipped:SetAlpha(0)
		return
	end
	local r, g, b = unpack(EQUIPPED_COLOR)
	local item = fc.item
	if item then
		local quality = C_Item.GetItemQualityByID(item)
		if quality then
			r, g, b = C_Item.GetItemQualityColor(quality)
		else
			fc.ringPending = item
		end
	end
	fc.equipped:SetVertexColor(r, g, b)
	fc.equipped:SetAlpha(1)
end

local ShowTooltip

-- What is in the slot, as far as the pictures need to know: the item for the ring, the spell for
-- the glow. On a client that seals what is in a slot, neither is known while it does.
local function ReadAction(fc)
	local item, spell
	fc.isMacro = false
	if fc.hasAction then
		local kind, id, subKind = GetActionInfo(fc.slot)
		fc.isMacro = not ns.IsSealed(kind) and kind == "macro"
		if id and not ns.IsSealed(id) then
			if kind == "item" then
				item = id
			elseif kind == "spell" or (kind == "macro" and subKind == "spell") then
				spell = id
			end
		end
	end
	if spell ~= fc.spell then
		-- A different spell: what was known about the old one coming free no longer applies. A
		-- redraw of the same spell must leave that alone, or it would end a glow in mid-fight.
		fc.reactive = spell and Layout.REACTIVE[C_Spell.GetSpellName(spell) or ""] or nil
		fc.locked, fc.ready, fc.freeSince = nil, nil, nil
	end
	fc.item, fc.spell = item, spell
end

local function Update(button)
	local fc = button.fc
	local slot = fc.slot
	fc.hasAction = slot ~= nil and C_ActionBar.HasAction(slot)
	ReadAction(fc)
	if fc.hasAction then
		fc.icon:SetTexture(C_ActionBar.GetActionTexture(slot))
		ShowIcon(fc, true)
		fc.cooldown:SetHideCountdownNumbers(not ns.db.cooldownNumbers)
		local text = C_ActionBar.UsesActionText(slot) and C_ActionBar.GetActionText(slot)
		fc.name:SetText(text or "")
		UpdateUsable(button)
		UpdateCooldown(button)
		UpdateCount(button)
	else
		ShowIcon(fc, false)
		fc.cooldown:Clear()
		fc.count:SetText("")
		fc.name:SetText("")
	end
	UpdateRing(button)
	UpdateGlow(button)
	UpdateState(button)
	UpdateBadge(button)
	if GameTooltip:GetOwner() == button then
		ShowTooltip(button)
	end
end

-- Each button on its own: if one cannot be drawn, that is reported and the rest still are.
local function ForEachWithAction(fn)
	for _, button in ipairs(all) do
		if button.fc.hasAction then
			ns.Try(fn, button)
		end
	end
end

local function UpdateAll()
	for _, button in ipairs(all) do
		Update(button)
	end
end

---------------------------------------------------------------------------
-- Which slot a button shows
---------------------------------------------------------------------------
-- The client only reports range changes for slots that asked for them, and counts the requests,
-- so every "on" is paired with exactly one "off".
local function SetRangeSlot(button, slot)
	local fc = button.fc
	if fc.rangeSlot == slot then
		return
	end
	if fc.rangeSlot then
		C_ActionBar.EnableActionRangeCheck(fc.rangeSlot, false)
	end
	fc.rangeSlot = slot
	fc.outOfRange = false
	if slot then
		C_ActionBar.EnableActionRangeCheck(slot, true)
	end
end

local function SetSlot(button, slot)
	local fc = button.fc
	if fc.slot ~= slot then
		if fc.slot then
			bySlot[fc.slot][button] = nil
		end
		fc.slot = slot
		if slot then
			bySlot[slot] = bySlot[slot] or {}
			bySlot[slot][button] = true
		end
	end
	SetRangeSlot(button, slot)
	Update(button)
end

-- The "action" attribute is the single source of truth for the slot. The secure header sets it,
-- when the page or the stance changes as much as when the settings do, and the picture follows
-- it from here.
local function OnAttributeChanged(button, name, value)
	if name == "action" then
		SetSlot(button, tonumber(value))
	end
end

---------------------------------------------------------------------------
-- Mouse: tooltip, drag and drop
---------------------------------------------------------------------------
function ShowTooltip(button)
	local fc = button.fc
	GameTooltip_SetDefaultAnchor(GameTooltip, button)
	if fc.hasAction then
		-- SetAction reports whether the tooltip needs a cooldown refresh. Macro sequences
		-- can also change while hovered, including when their reset timer expires.
		local refresh = GameTooltip:SetAction(fc.slot)
		GameTooltip:AddLine(Layout.GetButtonName(fc.set, fc.index), 0.37, 0.84, 1)
		GameTooltip:Show()
		button.UpdateTooltip = (refresh or fc.isMacro) and ShowTooltip or nil
	else
		GameTooltip:SetText(Layout.GetButtonName(fc.set, fc.index), 0.37, 0.84, 1)
		GameTooltip:AddLine("Empty. Drop a spell, item, macro or mount here.", 1, 1, 1, true)
		GameTooltip:Show()
		button.UpdateTooltip = nil
	end
end

local function HideTooltip(button)
	button.UpdateTooltip = nil
	if GameTooltip:GetOwner() == button then
		GameTooltip:Hide()
	end
end

local function WarnInCombat()
	UIErrorsFrame:AddMessage("You can't move actions on the Gamepad Unlocked bar in combat.", 1, 0.1, 0.1)
end

local function OnDragStart(button)
	local slot = button.fc.slot
	if not slot or not button.fc.hasAction then
		return
	end
	-- Same rule as the regular action bars: locked bars need the pick-up modifier (Shift by default).
	if Settings.GetValue("lockActionBars") and not IsModifiedClick("PICKUPACTION") then
		return
	end
	if InCombatLockdown() then
		WarnInCombat()
		return
	end
	PickupAction(slot)
end

local function OnReceiveDrag(button)
	if not button.fc.slot or not GetCursorInfo() then
		return
	end
	if InCombatLockdown() then
		WarnInCombat()
		return
	end
	PlaceAction(button.fc.slot)
end

---------------------------------------------------------------------------
-- Press feedback
---------------------------------------------------------------------------
-- A held button draws its art a little smaller and darker, and springs back when it is let go.
-- Nothing is resized: the buttons are protected and may not be touched in combat. Each texture
-- is told to sample a slightly larger area instead, which draws its picture that much smaller
-- inside the same rectangle (the art has clear edges, so what lies beyond them is empty).
local PRESS_INSET = 0.045 -- at full press the art is about 8% smaller
local RELEASE_TIME = 0.12 -- seconds it takes to spring back
local pressed = {}        -- [frame] = true while its key or mouse button is down
local releasing = {}      -- [frame] = seconds since it was let go
local watchRoleKeys = false

local animator = CreateFrame("Frame")
animator:Hide()
local CUE_EVERY, sinceCues = 0.25, 0 -- how often the Interact button's picture is looked at again

local function ApplyPress(frame, amount)
	local fc = frame.fc
	for _, part in ipairs(fc.pressParts) do
		local crop = part.crop
		local inset = PRESS_INSET * amount * (1 - 2 * crop)
		part.texture:SetTexCoord(crop - inset, 1 - crop + inset, crop - inset, 1 - crop + inset)
	end
	fc.pressShade:SetAlpha(amount)
end

-- source is "keyDown" or "mouseDown"; the button looks held while either is.
local function Press(frame, source, down)
	local fc = frame.fc
	fc[source] = down or nil
	if fc.keyDown or fc.mouseDown then
		releasing[frame] = nil
		if not pressed[frame] then
			pressed[frame] = true
			ApplyPress(frame, 1) -- at once: the press is the moment that has to feel immediate
		end
	elseif pressed[frame] then
		pressed[frame] = nil
		releasing[frame] = 0
		animator:Show()
	end
end

-- A button that runs a game command, or is left to the player's own binding, is bound straight
-- to that command: no click passes through this addon, so the key itself is watched (Blizzard's
-- ClassActionFlyout watches its own combination the same way).
local function WatchRoleKeys()
	for index, widget in ipairs(Buttons.layerRole[activeSet]) do
		if widget:IsShown() then
			Press(widget, "keyDown", IsKeyDown(ns.db.keys[index]))
		end
	end
end

animator:SetScript("OnUpdate", function(self, elapsed)
	for frame, age in pairs(releasing) do
		age = age + elapsed
		if age >= RELEASE_TIME then
			releasing[frame] = nil
			ApplyPress(frame, 0)
		else
			releasing[frame] = age
			local left = 1 - age / RELEASE_TIME
			ApplyPress(frame, left * left) -- quick at first, settling at the end
		end
	end
	sinceCues = sinceCues + elapsed
	if sinceCues >= CUE_EVERY then
		sinceCues = 0
		ns.Try(Buttons.UpdateInteractCues, Buttons)
	end
	if watchRoleKeys then
		WatchRoleKeys()
	elseif not next(releasing) then
		self:Hide()
	end
end)

-- A slot was just used, by key or by mouse. Nothing needs doing for the bar itself: the game's
-- events bring the cooldown. This only tells /gpu trace, when it is recording, which button to watch.
local function NoteUse(button)
	if ns.Trace.active then
		ns.Try(ns.Trace.Press, ns.Trace, button)
	end
end

local function OnMouseDown(frame)
	Press(frame, "mouseDown", true)
end

local function OnMouseUp(frame)
	Press(frame, "mouseDown", false)
end

---------------------------------------------------------------------------
-- Building
---------------------------------------------------------------------------
local secureClickMissing = false

-- Both templates define OnClick and the one listed last wins, which has to be the secure one.
-- If a client ever resolved that the other way round the buttons would silently do nothing, so
-- it is checked once and reported instead.
local SECURE_TEMPLATES = "FlyoutButtonTemplate, SecureActionButtonTemplate"

local function CheckSecureClick(frame)
	if frame:GetScript("OnClick") ~= SecureActionButton_OnClick then
		secureClickMissing = true
	end
end

function Buttons:IsSecureClickMissing()
	return secureClickMissing
end

-- ownIcon: the icon is one of this addon's own, which has no border to trim.
local function AddArt(frame, round, ownIcon)
	local shape = round and "Round" or "Square"
	local fc = frame.fc
	fc.shape = shape

	fc.base = frame:CreateTexture(nil, "BACKGROUND")
	fc.base:SetAllPoints()
	fc.base:SetTexture(ART .. shape .. "-Base")

	fc.icon = frame:CreateTexture(nil, "BORDER")
	fc.icon:SetPoint("TOPLEFT", ICON_INSET, -ICON_INSET)
	fc.icon:SetPoint("BOTTOMRIGHT", -ICON_INSET, ICON_INSET)
	-- A white disc or rounded square: it clips the icon to the shape of the rim, and (below) gives
	-- the cooldown sweep the same shape, so nothing shows past the rim's rounded corners.
	fc.maskFile = ART .. shape .. "-Mask"
	local mask = frame:CreateMaskTexture()
	mask:SetTexture(fc.maskFile, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetAllPoints(fc.icon)
	fc.icon:AddMaskTexture(mask)

	-- What the button is, shown while the slot is empty.
	fc.glyph = frame:CreateTexture(nil, "BORDER", nil, 2)
	fc.glyph:SetPoint("CENTER")
	fc.glyph:SetSize(20, 20)
	fc.glyph:SetAlpha(GlyphAlpha())

	-- The rim. The pushed texture is the same picture: the held look is drawn by ApplyPress, the
	-- same way for a key and for the mouse.
	frame:SetNormalTexture(ART .. shape .. "-Border")
	frame:SetPushedTexture(ART .. shape .. "-Border")
	frame:SetHighlightTexture(ART .. shape .. "-Highlight", "ADD")

	-- Darkens the inside of a held button; invisible otherwise.
	fc.pressShade = frame:CreateTexture(nil, "ARTWORK", nil, 1)
	fc.pressShade:SetAllPoints()
	fc.pressShade:SetTexture(ART .. shape .. "-Pushed")

	fc.iconPart = { texture = fc.icon, crop = (round or ownIcon) and 0 or ICON_CROP }
	fc.pressParts = {
		{ texture = fc.base, crop = 0 },
		fc.iconPart,
		{ texture = fc.glyph, crop = 0 },
		{ texture = frame:GetNormalTexture(), crop = 0 },
		{ texture = frame:GetPushedTexture(), crop = 0 },
		{ texture = fc.pressShade, crop = 0 },
	}
	ApplyPress(frame, 0) -- the resting state, which is also what crops the icon
end

local function CreateActionButton(set, index, parent)
	local round = Layout.IsRound(index)
	local button = CreateFrame("CheckButton", ("GamepadUnlockedButton%d_%d"):format(set, index), parent, SECURE_TEMPLATES)
	CheckSecureClick(button)
	button:SetSize(Layout.BUTTON_SIZE, Layout.BUTTON_SIZE)
	button:SetPoint("CENTER", parent, "CENTER", unpack(Layout.BUTTON_OFFSET[index]))

	button:SetAttribute("type", "action")
	-- A mouse click acts on release, so a drag can pick the action up without casting it first.
	button:SetAttribute("useOnKeyDown", false)
	button:SetAttribute("checkselfcast", true)
	button:SetAttribute("checkfocuscast", true)
	button:RegisterForClicks("AnyUp")
	button:RegisterForDrag("LeftButton", "RightButton")

	local fc = { set = set, index = index, round = round, hasAction = false, outOfRange = false }
	button.fc = fc
	AddArt(button, round)
	button:SetCheckedTexture(ART .. fc.shape .. "-Checked")

	-- A ring for an equipped item, in the colour of its rarity (UpdateRing). Shown by alpha.
	fc.equipped = button:CreateTexture(nil, "ARTWORK", nil, 2)
	fc.equipped:SetAllPoints()
	fc.equipped:SetTexture(ART .. fc.shape .. "-Highlight")
	fc.equipped:SetAlpha(0)

	fc.pressParts[#fc.pressParts + 1] = { texture = button:GetCheckedTexture(), crop = 0 }
	fc.pressParts[#fc.pressParts + 1] = { texture = fc.equipped, crop = 0 }

	fc.cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
	fc.cooldown:SetAllPoints(fc.icon)
	fc.cooldown:SetDrawEdge(false)
	fc.cooldown:SetDrawBling(false)
	fc.cooldown:SetSwipeColor(0, 0, 0, 0.72)
	fc.cooldown:SetMinimumCountdownDuration(MIN_COUNTDOWN)
	fc.cooldown:SetSwipeTexture(fc.maskFile)
	if round then
		fc.cooldown:SetUseCircularEdge(true)
	end

	-- Text and the corner badge sit above the cooldown sweep.
	fc.overlay = CreateFrame("Frame", nil, button)
	fc.overlay:SetAllPoints()
	fc.overlay:SetFrameLevel(button:GetFrameLevel() + 4)

	fc.count = fc.overlay:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	fc.count:SetPoint("BOTTOMRIGHT", -2, 3)

	fc.name = fc.overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmallOutline")
	fc.name:SetPoint("BOTTOMLEFT", 2, 3)
	fc.name:SetPoint("BOTTOMRIGHT", -2, 3)
	fc.name:SetHeight(10)
	fc.name:SetWordWrap(false)

	-- The glow of a proc (UpdateGlow), spilling past the rim. It is added to what is under it.
	fc.proc = fc.overlay:CreateTexture(nil, "BORDER")
	fc.proc:SetTexture(ART .. fc.shape .. "-Proc")
	fc.proc:SetPoint("CENTER")
	fc.proc:SetSize(PROC_SIZE, PROC_SIZE)
	fc.proc:SetBlendMode("ADD")
	fc.proc:SetAlpha(0)
	fc.procPulse = fc.proc:CreateAnimationGroup()
	fc.procPulse:SetLooping("BOUNCE")
	local fade = fc.procPulse:CreateAnimation("Alpha")
	fade:SetFromAlpha(1)
	fade:SetToAlpha(0.4)
	fade:SetDuration(0.5)
	fade:SetSmoothing("IN_OUT")

	-- Anchored to the overlay, not the button, so showing it never touches a protected frame.
	fc.badge = fc.overlay:CreateTexture(nil, "OVERLAY")
	fc.badge:SetSize(15, 15)
	fc.badge:SetPoint("CENTER", fc.overlay, "TOPRIGHT", -4, -4)
	fc.badge:Hide()

	-- HookScript keeps the flyout template's own handlers (they track hover and press for its arrow).
	button:HookScript("OnEnter", ShowTooltip)
	button:HookScript("OnLeave", HideTooltip)
	button:HookScript("OnDragStart", OnDragStart)
	button:HookScript("OnDragStart", OnMouseUp) -- a drag carries the action away: the button is no longer held
	button:HookScript("OnMouseDown", OnMouseDown)
	button:HookScript("OnMouseUp", OnMouseUp)
	button:SetScript("OnReceiveDrag", OnReceiveDrag)
	button:SetScript("PostClick", function(self)
		UpdateState(self)
		NoteUse(self)
	end)
	button:HookScript("OnAttributeChanged", OnAttributeChanged)

	all[#all + 1] = button
	return button
end

local function CreateKeyButton(set, index, button)
	local proxy = CreateFrame("Button", ("GamepadUnlockedKey%d_%d"):format(set, index), button:GetParent(), SECURE_TEMPLATES)
	CheckSecureClick(proxy)
	-- Same rectangle as the visible button, so a spell flyout opened from the controller lands
	-- in the right place, but never in the mouse's way.
	proxy:SetAllPoints(button)
	proxy:EnableMouse(false)
	proxy:SetAttribute("type", "action")
	-- Like Blizzard's own controller buttons (GamepadActionBarStandardButtonMixin:OnLoad), the key
	-- always acts on the press, whatever the player's "cast on key down" setting says: a pad
	-- button that waits for the release feels late.
	proxy:SetAttribute("useOnKeyDown", true)
	proxy:RegisterForClicks("AnyDown", "AnyUp")
	proxy:SetScript("PostClick", function(_, _, down)
		Press(button, "keyDown", down)
		if down then
			NoteUse(button)
		else
			UpdateState(button)
		end
	end)
	return proxy
end

---------------------------------------------------------------------------
-- Stand-ins for buttons that run a command or are left alone
---------------------------------------------------------------------------
local function RoleTooltip(widget)
	local set, index = widget.fc.set, widget.fc.index
	local kind, command = Layout.ParseRole(Layout.GetRole(set, index, nil, Layout.GetActiveFormSpell()))
	GameTooltip_SetDefaultAnchor(GameTooltip, widget)
	GameTooltip:SetText(Layout.GetButtonName(set, index), 0.37, 0.84, 1)
	if kind == "cmd" then
		GameTooltip:AddLine(Layout.GetCommandInfo(command), 1, 1, 1, true)
		if command == Layout.CURSOR_COMMAND then
			GameTooltip:AddLine(("Press it to bring the mouse pointer out, and again to put it away. The right stick moves the pointer; %s."):format(ns.Mouse:DescribeClicks()), 0.8, 0.8, 0.8, true)
		elseif Layout.GetHeldPage(command) then
			GameTooltip:AddLine("Hold to show this page. Let go to return to the page you were on.", 0.8, 0.8, 0.8, true)
		elseif Layout.GetCommandForm(command) then
			GameTooltip:AddLine("This button changes to that stance or form.", 0.8, 0.8, 0.8, true)
		end
	elseif kind == "none" then
		GameTooltip:AddLine("Does nothing on this bar.", 1, 1, 1, true)
	else
		local bound = GetBindingAction(ns.db.keys[index], true)
		if bound and bound ~= "" then
			GameTooltip:AddLine("Game key binding: " .. GetBindingName(bound), 1, 1, 1, true)
		else
			GameTooltip:AddLine("Game key binding (nothing is bound to this key yet).", 1, 1, 1, true)
		end
	end
	GameTooltip:AddLine("Click to change what this button does.", 0.6, 0.6, 0.6, true)
	GameTooltip:Show()
end

local function CreateRoleWidget(set, index, parent)
	local widget = CreateFrame("Button", nil, parent, "SecureFrameTemplate")
	widget:SetSize(Layout.BUTTON_SIZE, Layout.BUTTON_SIZE)
	widget:SetPoint("CENTER", parent, "CENTER", unpack(Layout.BUTTON_OFFSET[index]))
	widget.fc = { set = set, index = index, round = Layout.IsRound(index) }
	widget:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	-- Its icon is a ring that reaches the edge of the picture: trimmed, the ring would be cut.
	AddArt(widget, widget.fc.round, true)
	-- A bright ring while what the button switches is on: the mouse pointer being out.
	local lit = widget:CreateTexture(nil, "ARTWORK", nil, 2)
	lit:SetAllPoints()
	lit:SetTexture(ART .. widget.fc.shape .. "-Checked")
	lit:SetAlpha(0)
	widget.fc.lit = lit
	widget.fc.pressParts[#widget.fc.pressParts + 1] = { texture = lit, crop = 0 }
	-- The small symbol in the corner, above everything (UpdateRoleBadge)
	local overlay = CreateFrame("Frame", nil, widget)
	overlay:SetAllPoints()
	overlay:SetFrameLevel(widget:GetFrameLevel() + 4)
	widget.fc.badge = overlay:CreateTexture(nil, "OVERLAY")
	widget.fc.badge:SetSize(15, 15)
	widget.fc.badge:SetPoint("CENTER", overlay, "TOPRIGHT", -4, -4)
	widget.fc.badge:SetTexture(ART .. Layout.GetGlyph(index))
	widget.fc.badge:Hide()
	-- What Interact would do right now, drawn over the button's own symbol (UpdateInteractCue): a
	-- dark disc inside the ring, or the attack's own icon, and on the disc the game's picture for
	-- the thing in reach.
	local inset = Layout.BUTTON_SIZE * 0.2
	local disc = widget:CreateTexture(nil, "ARTWORK", nil, 0)
	disc:SetPoint("TOPLEFT", inset, -inset)
	disc:SetPoint("BOTTOMRIGHT", -inset, inset)
	local discMask = widget:CreateMaskTexture()
	discMask:SetTexture(ART .. "Round-Mask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	discMask:SetAllPoints(disc)
	disc:AddMaskTexture(discMask)
	disc:Hide()
	local cue = widget:CreateTexture(nil, "ARTWORK", nil, 1)
	cue:SetPoint("TOPLEFT", inset + 1, -inset - 1)
	cue:SetPoint("BOTTOMRIGHT", -inset - 1, inset + 1)
	cue:Hide()
	widget.fc.disc, widget.fc.cue = disc, cue
	widget:SetScript("OnMouseDown", OnMouseDown)
	widget:SetScript("OnMouseUp", OnMouseUp)
	widget:SetScript("OnEnter", RoleTooltip)
	widget:SetScript("OnLeave", function()
		GameTooltip:Hide()
	end)
	widget:SetScript("OnClick", function(self)
		ns.Options:OpenRoleMenu(self, index, set)
	end)
	return widget
end

local mouseLit = false -- the controller's mouse pointer is out

-- The Interact button shows what a press would do: the attack's icon with an enemy to fight, and
-- otherwise the game's own picture for the thing in reach, the one its mouse pointer turns into
-- over it (a sack over a corpse to loot, a knife over one to skin, a pick over ore, a speech
-- bubble over someone to talk to). The game draws that picture itself, into a texture it is
-- handed (SetUnitCursorTexture); Blizzard's controller bar does the same for its own Interact
-- button (Blizzard_GamepadActionBars/MainActionBarFrame.lua). With nothing in reach the button
-- keeps its own symbol.
--
-- The order is the order a press goes by: while auto attack is swinging it stays on the enemy
-- (SoftTargetWithLocked, CVars.lua); otherwise the game's Interact command takes the thing
-- nearby before the target. All of it works in a fight; an answer the game seals there is
-- not looked into.
local ATTACK_SPELL = 6603 -- Auto Attack
local interactWidgets = {} -- [widget] = true for a button that is Interact right now

local function Holds(answer)
	return ns.IsSealed(answer) or (answer and true or false)
end

local function AttackIcon()
	local get = C_Spell and C_Spell.GetSpellTexture or GetSpellTexture
	return get and get(ns.Bindings:GetWandSpell() or ATTACK_SPELL) or "Interface\\Icons\\Ability_MeleeDamage"
end

-- "attack" (the wand's icon where a press shoots), "thing" (the game drew its picture into fc.cue) or nil for nothing to show.
local function InteractCue(fc)
	if ns.CVars.swinging and ns.db and ns.db.softInteract then
		return "attack"
	end
	if not SetUnitCursorTexture then
		return nil
	end
	if Holds(SetUnitCursorTexture(fc.cue, "softinteract", nil, nil, false)) then
		return "thing"
	end
	local hostile, dead = UnitCanAttack("player", "target"), UnitIsDead("target")
	if not ns.IsSealed(hostile) and not ns.IsSealed(dead) and hostile and not dead then
		return "attack"
	end
	if Holds(SetUnitCursorTexture(fc.cue, "target", nil, nil, false)) then
		return "thing"
	end
	return nil
end

local function UpdateInteractCue(widget)
	local fc = widget.fc
	local cue = interactWidgets[widget] and ns.db.interactCue and widget:IsShown() and InteractCue(fc) or nil
	if cue == "attack" then
		fc.disc:SetTexture(AttackIcon())
		fc.disc:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
	elseif cue == "thing" then
		fc.disc:SetColorTexture(0.04, 0.07, 0.14, 1)
	end
	fc.disc:SetShown(cue ~= nil)
	fc.cue:SetShown(cue == "thing")
end

-- Looked at a few times a second: what is in reach changes as the character walks, and the game
-- announces only part of that. Also called when the fight's state changes (Bindings.lua).
function Buttons:UpdateInteractCues()
	for widget in pairs(interactWidgets) do
		UpdateInteractCue(widget)
	end
end

-- A button that targets a party member is dark while there is nobody for it to target, like a
-- spell that cannot be cast: the numbered ones (the game's own commands) while that place in the
-- party is empty, and the four that step through the party while the player is in none.
local PARTY_PLACE = {}
for place = 1, 4 do
	PARTY_PLACE["TARGETPARTYMEMBER" .. place] = place
end
local PARTY_STEP = {}
for _, job in ipairs(Layout.PARTY_JOBS) do
	PARTY_STEP[job[1]] = true
end

-- Whether someone is in that place of the party. In a fight the game may seal the answer; a
-- sealed one is taken for yes, so that a button is never dark with someone there.
local function InParty(place)
	local there = UnitExists("party" .. place)
	return ns.IsSealed(there) or (there and true or false)
end

local function NobodyToTarget(command)
	local place = PARTY_PLACE[command]
	if place then
		return not InParty(place)
	elseif PARTY_STEP[command] then
		for other = 1, 4 do
			if InParty(other) then
				return false
			end
		end
		return true
	end
	return false
end

-- A button that changes to a stance or form wears that stance's own icon from the game, is lit
-- while the character is in it, and dark while it cannot be changed to. Like every other icon
-- of the game's it is trimmed on a square button; the addon's own icons are drawn to the edge.
local function UpdateRoleWidget(widget)
	local fc = widget.fc
	local kind, command = Layout.ParseRole(Layout.GetRole(fc.set, fc.index, nil, Layout.GetActiveFormSpell()))
	local lit, dark, gameIcon = false, false, false
	if kind == "cmd" then
		local _, art = Layout.GetCommandInfo(command)
		local form = Layout.GetCommandForm(command)
		local name, texture, active, castable
		if form then
			name, texture, active, castable = Layout.GetFormInfo(form)
		end
		if texture then
			fc.icon:SetTexture(texture)
			gameIcon = true
		elseif not (form and name) then
			-- Not a stance, or one this character does not have. A stance whose icon the game
			-- is not telling just now keeps the picture it has.
			fc.icon:SetTexture(ART .. art)
		end
		-- Each of these is a setting (Settings, Bar)
		local forms, party = ns.db.formLit, ns.db.partyDark
		lit = (forms and form and active) or (mouseLit and command == Layout.CURSOR_COMMAND)
		dark = (forms and form ~= nil and name ~= nil and castable == false) or (party and NobodyToTarget(command))
	end
	local crop = gameIcon and not fc.round and ICON_CROP or 0
	if fc.iconPart.crop ~= crop then
		fc.iconPart.crop = crop
		ApplyPress(widget, pressed[widget] and 1 or 0)
	end
	local shade = dark and 0.4 or 1
	fc.icon:SetVertexColor(shade, shade, shade)
	ShowIcon(fc, kind == "cmd")
	fc.isJob = kind == "cmd"
	UpdateRoleBadge(widget)
	fc.lit:SetAlpha(lit and 1 or 0)
	interactWidgets[widget] = (kind == "cmd" and command == "INTERACTTARGET") or nil
	UpdateInteractCue(widget)
end

-- Called by Mouse.lua (in combat too) when the mouse pointer comes out or goes away. Alpha only.
function Buttons:SetMouseLit(out)
	mouseLit = out
	self:UpdateRoleWidgets()
end

function Buttons:UpdateRoleWidgets()
	for _, layer in pairs(self.layerRole) do
		for _, widget in ipairs(layer) do UpdateRoleWidget(widget) end
	end
end

---------------------------------------------------------------------------
-- Module interface
---------------------------------------------------------------------------
-- Out of combat. Needs ns.Bars:Create() to have made the set frames.
function Buttons:Create()
	for _, set in ipairs(Layout.SETS) do
		local parent = ns.Bars.sets[set]
		self.action[set], self.proxy[set] = {}, {}
		self.layerRole[set] = self.layerRole[set] or {}
		for index = 1, 8 do
			local button = CreateActionButton(set, index, parent)
			self.action[set][index] = button
			self.proxy[set][index] = CreateKeyButton(set, index, button)
			self.layerRole[set][index] = CreateRoleWidget(set, index, parent)
		end
	end
	if secureClickMissing then
		ns.Print("|cffff4040The secure click handler is missing from the buttons, so they cannot cast. Please report this with the output of /gpu status.|r")
	end
end

function Buttons:IsActionSlot(set, index)
	return Layout.GetRole(set, index, nil, Layout.GetActiveFormSpell()) == "action"
end

-- Attributes handed over last time, so that ones no longer wanted are taken away.
local handed = {}

-- The Warlock's demons as the header was last told them (Layout.GetDemonState)
local demonState

-- Out of combat. Hands the secure header (Bindings.lua) the slot of every button on every page
-- and in every stance version, which bars are off where, and has it point the buttons. From then
-- on the header moves the buttons by itself whenever the page or the stance changes, fight or
-- no fight.
function Buttons:Assign()
	Layout.Prepare()
	local header = ns.Bindings.header
	ns.Bindings:ClearPageHolds() -- a changed binding may never send the release
	for name in pairs(handed) do
		header:SetAttribute(name, nil)
	end
	wipe(handed)
	local function Hand(name, value)
		header:SetAttribute(name, value)
		handed[name] = true
	end
	local pages = Layout.GetPageCount()
	local forms = Layout.GetForms()
	for page = 1, pages do
		for _, set in ipairs(Layout.SETS) do
			Hand(("fc-off-%d-%d"):format(page, set), not Layout.IsBarOn(set, page) or nil)
			for index = 1, 8 do
				local slot = Layout.GetRole(set, index, page) == "action" and Layout.GetSlot(set, index, page) or nil
				Hand(("fc-slot-%d-%d-%d"):format(page, set, index), slot)
			end
			for _, form in ipairs(forms) do
				local version = Layout.GetVersion(page, set, form.spell)
				if version and Layout.IsBarOn(set, page) then
					Hand(("fc-ver-%d-%d-%d"):format(page, set, form.index), true)
					for index = 1, 8 do
						local slot = Layout.GetRole(set, index, page, form.spell) == "action" and Layout.GetVersionSlot(version, index) or nil
						Hand(("fc-slot-%d-%d-%d-%d"):format(page, set, form.index, index), slot)
					end
				end
			end
		end
	end
	header:SetAttribute("fc-pages", pages)
	header:SetAttribute("fc-page", Layout.GetPage())
	-- The driver tells the header which form the character is in, at once and from then on.
	demonState = Layout.HasDemons() and Layout.GetDemonState() or nil
	if #forms > 0 then
		RegisterStateDriver(header, "fc-form", Layout.GetFormCondition())
	else
		UnregisterStateDriver(header, "fc-form")
		header:SetAttribute("state-fc-form", 0)
	end
	header:Execute([[ self:RunAttribute("fc-assign") ]])
	self:UpdateRoleWidgets()

	-- The pictures follow the "action" attribute as it changes; this draws each one afresh for
	-- what did not change it (another controller style, a setting), and empties the hidden ones.
	for _, button in ipairs(all) do
		SetSlot(button, button:IsShown() and tonumber(button:GetAttribute("action")) or nil)
	end
	self:UpdateGlyphs()
	watchRoleKeys = IsKeyDown ~= nil
	if watchRoleKeys then
		animator:Show()
	end
end

-- A setting that changes only how the buttons are drawn: draw them again. In a fight too.
function Buttons:Redraw()
	UpdateAll()
	self:UpdateRoleWidgets()
end

-- Glyphs follow the controller style (Xbox letters, PlayStation shapes, ...).
function Buttons:UpdateGlyphs()
	for _, button in ipairs(all) do
		local file = ART .. Layout.GetGlyph(button.fc.index)
		button.fc.glyph:SetTexture(file)
		button.fc.badge:SetTexture(file)
	end
	for _, layer in pairs(self.layerRole) do
		for index, widget in ipairs(layer) do
			widget.fc.glyph:SetTexture(ART .. Layout.GetGlyph(index))
			widget.fc.badge:SetTexture(ART .. Layout.GetGlyph(index))
		end
	end
end

-- Called (in combat too) when a different set becomes the held one. Nothing protected in here.
function Buttons:OnSetChanged(set)
	activeSet = set
	for _, button in ipairs(all) do
		UpdateBadge(button)
	end
	for _, layer in pairs(self.layerRole) do
		for _, widget in ipairs(layer) do UpdateRoleBadge(widget) end
	end
	-- The keys now point at another set, so a release may never reach a button that was being
	-- held; do not leave it looking pressed.
	for frame in pairs(pressed) do
		Press(frame, "keyDown", false)
	end
end

-- Out of combat. Used when the bars are switched off: stops the stance driver and stops asking
-- the client for range updates. Assign puts both back.
function Buttons:Release()
	watchRoleKeys = false
	for frame in pairs(pressed) do
		frame.fc.mouseDown = nil
		Press(frame, "keyDown", false)
	end
	UnregisterStateDriver(ns.Bindings.header, "fc-form")
	for _, button in ipairs(all) do
		SetRangeSlot(button, nil)
	end
end

function Buttons:GetSlot(set, index)
	local button = self.action[set] and self.action[set][index]
	return button and button.fc.slot
end

-- For /gpu status: the names of the buttons that are glowing, or "nothing".
function Buttons:DescribeGlows()
	local names = {}
	for _, button in ipairs(all) do
		if button.fc.glowing then
			names[#names + 1] = Layout.GetButtonName(button.fc.set, button.fc.index)
		end
	end
	return #names > 0 and table.concat(names, ", ") or "nothing"
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
ns.On("ACTIONBAR_SLOT_CHANGED", function(_, slot)
	if slot == 0 then -- 0 means "all of them"
		UpdateAll()
	elseif bySlot[slot] then
		for button in pairs(bySlot[slot]) do
			Update(button)
		end
	end
end)

ns.On("UPDATE_MACROS", function()
	ForEachWithAction(function(button)
		if button.fc.isMacro then Update(button) end
	end)
end)

ns.On("UPDATE_SHAPESHIFT_FORMS", function()
	-- A form learned or lost can move the others in the game's list, which the header goes by.
	if ns.IsBuilt() and ns.IsActive() then
		ns.RunOutOfCombat("form-layout", function()
			if ns.IsActive() then ns.Buttons:Assign() end
		end)
	end
end)

-- A Warlock's demons: one learned or lost (the spell book also comes a moment after login), or
-- one seen for the first time, whose name the header goes by. Which demon is out is the state
-- driver's business, in a fight too; this only keeps what it was told up to date.
local function CheckDemons()
	if not (Layout.HasDemons() and ns.IsBuilt() and ns.IsActive()) then
		return
	end
	Layout.NoteDemon()
	if Layout.GetDemonState() ~= demonState then
		ns.RunOutOfCombat("refresh", ns.Refresh)
	end
end
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE", "PLAYER_REGEN_ENABLED" }) do
	ns.On(event, CheckDemons)
end
ns.On("UNIT_PET", function(_, unit)
	if unit == "player" and Layout.HasDemons() then
		CheckDemons()
		C_Timer.After(1, CheckDemons) -- the game may not know the new demon's family yet
	end
end)

-- A button that changes to a stance or form follows the game's own stance bar: which stances
-- there are, which one the character is in, which can be changed to. Pictures only, so in a
-- fight too.
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "UPDATE_SHAPESHIFT_FORM", "UPDATE_SHAPESHIFT_FORMS", "UPDATE_SHAPESHIFT_USABLE",
	"GROUP_ROSTER_UPDATE" }) do
	ns.On(event, function()
		for _, layer in pairs(Buttons.layerRole) do
			for _, widget in ipairs(layer) do UpdateRoleWidget(widget) end
		end
	end)
end

-- The last two are raised when the spell book changes: learning a new rank can change what a slot
-- holds without the slot itself being announced.
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "UPDATE_SHAPESHIFT_FORM", "SPELL_UPDATE_ICON", "PLAYER_EQUIPMENT_CHANGED",
	"SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE" }) do
	ns.On(event, UpdateAll)
end

-- The game announces a cooldown that starts, ends early or is reset with one or more of these,
-- depending on whether it belongs to the action bar as a whole, to one spell or to an item.
-- Every one of them redraws every filled slot; nothing is polled.
for _, event in ipairs({ "ACTIONBAR_UPDATE_COOLDOWN", "SPELL_UPDATE_COOLDOWN", "BAG_UPDATE_COOLDOWN" }) do
	ns.On(event, function() ForEachWithAction(UpdateCooldown) end)
end

for _, event in ipairs({ "ACTIONBAR_UPDATE_STATE", "PLAYER_ENTER_COMBAT", "PLAYER_LEAVE_COMBAT", "START_AUTOREPEAT_SPELL", "STOP_AUTOREPEAT_SPELL" }) do
	ns.On(event, function() ForEachWithAction(UpdateState) end)
end

for _, event in ipairs({ "ACTIONBAR_UPDATE_USABLE", "PLAYER_MOUNT_DISPLAY_CHANGED" }) do
	ns.On(event, function() ForEachWithAction(UpdateUsable) end)
end

ns.On("ACTION_USABLE_CHANGED", function(_, changes)
	for _, change in ipairs(changes) do
		if bySlot[change.slot] then
			for button in pairs(bySlot[change.slot]) do
				UpdateUsable(button)
			end
		end
	end
end)

ns.On("ACTION_RANGE_CHECK_UPDATE", function(_, slot, inRange, checksRange)
	if bySlot[slot] then
		for button in pairs(bySlot[slot]) do
			button.fc.outOfRange = checksRange and not inRange
			UpdateUsable(button)
		end
	end
end)

for _, event in ipairs({ "SPELL_UPDATE_CHARGES", "BAG_UPDATE" }) do
	ns.On(event, function() ForEachWithAction(UpdateCount) end)
end

-- A proc has begun or ended. The event names one spell; every button is asked again, which is
-- cheap and does not depend on the event naming the same rank of the spell as the slot holds.
for _, event in ipairs({ "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", "SPELL_ACTIVATION_OVERLAY_GLOW_HIDE" }) do
	ns.On(event, function() ForEachWithAction(UpdateGlow) end)
end

-- The game has loaded an item it could not describe before; a ring may be waiting for it.
ns.On("GET_ITEM_INFO_RECEIVED", function(_, item)
	for _, button in ipairs(all) do
		if button.fc.ringPending == item then
			UpdateRing(button)
		end
	end
end)
