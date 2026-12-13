local _, ns = ...

-- The controller in the windows of a quest giver, a flight master and a mailbox. Those are the
-- windows a player meets every few minutes and could only work with a mouse pointer: accepting a
-- quest, choosing its reward, picking where to fly, emptying the mailbox. While one of them is open:
--
--   D-pad   moves a highlight over what can be pressed
--   A       presses it
--   B       closes the window
--
-- The mail window (Mail.lua) has more to do in it, and uses X, Y, LB and RB as well; a strip under
-- it says what each does.
--
-- Nothing else: this is not the Gamepad UI's navigation of every window. The game's own is
-- closed to addons (Blizzard_GamepadSmartNavigation refuses callers that are not its own code),
-- so each window here is described by hand, below: what can be pressed in it, and what scrolls.
--
-- The buttons are taken the way the chat keyboard takes them (Chat/Input.lua): override bindings
-- that click hidden buttons, with the bar letting go of its own for that long. Bindings cannot
-- change in a fight, so none of this works in one; a window open when a fight starts gives the
-- controller back to the bar, and has it again when the fight is over.
local Menus = {
	last = {}, -- [a window's part] = where the highlight was in it
}
ns.Menus = Menus

local KEYS = {
	PADDUP = "Up", PADDDOWN = "Down", PADDLEFT = "Left", PADDRIGHT = "Right",
	PAD1 = "Press", PAD2 = "Close",
}
-- Taken as well by a window that has a use for them (WINDOWS, below). What each does is the
-- window's to say: window.X, window.Y, window.LB, window.RB.
local MORE_KEYS = { PAD3 = "X", PAD4 = "Y", PADLSHOULDER = "LB", PADRSHOULDER = "RB" }
-- A button held may add a modifier to a key (a controller button can stand in for Shift, Ctrl or
-- Alt): pressed with one held, the key is still the window's.
local PREFIXES = { "", "SHIFT-", "CTRL-", "ALT-", "CTRL-SHIFT-", "ALT-SHIFT-", "ALT-CTRL-", "ALT-CTRL-SHIFT-" }
local SCROLL_STEP = 80 -- how far one press scrolls a text, in the window's own units
local LOOK_EVERY = 0.1 -- how often an open window is looked at again: its buttons change as the talk goes on

---------------------------------------------------------------------------
-- What can be pressed
---------------------------------------------------------------------------
local function Usable(frame)
	return frame ~= nil and frame.IsVisible ~= nil and frame:IsVisible() and (frame.IsEnabled == nil or frame:IsEnabled())
end

-- Where a frame is on the screen, whatever its scale: the middle of it, in screen units.
local function Place(frame)
	local x, y = frame:GetCenter()
	local scale = frame:GetEffectiveScale() or 1
	if not (x and y) then
		return nil
	end
	return x * scale, y * scale
end

-- Adds the frames that can be pressed right now to `out`.
local function Add(out, ...)
	for index = 1, select("#", ...) do
		local frame = select(index, ...)
		if Usable(frame) then
			out[#out + 1] = frame
		end
	end
	return out
end

-- Top to bottom, and left to right within a row.
local function InReadingOrder(frames)
	local places = {}
	for _, frame in ipairs(frames) do
		local x, y = Place(frame)
		places[frame] = { x or 0, y or 0 }
	end
	table.sort(frames, function(a, b)
		local pa, pb = places[a], places[b]
		if math.abs(pa[2] - pb[2]) > 4 then
			return pa[2] > pb[2]
		end
		return pa[1] < pb[1]
	end)
	return frames
end

local function Pressed(frame)
	return function()
		frame:Click("LeftButton")
	end
end

-- The quest window shows one of four panels. Each has the buttons under the text (`footer`), and
-- two have things to pick in the text itself (`list`): the quests an NPC offers, and the rewards
-- to choose from.
local function QuestWindow()
	local list, footer, scroll, advance = {}, {}, nil, false
	if Usable(QuestFrameRewardPanel) then
		for _, button in ipairs(QuestInfoRewardsFrame and QuestInfoRewardsFrame.RewardButtons or {}) do
			if button.type == "choice" then
				Add(list, button)
			end
		end
		Add(footer, QuestFrameCompleteQuestButton)
		-- A reward picked: the next press is Complete Quest.
		scroll, advance = QuestRewardScrollFrame, true
	elseif Usable(QuestFrameDetailPanel) then
		Add(footer, QuestFrameAcceptButton, QuestFrameDeclineButton)
		scroll = QuestDetailScrollFrame
	elseif Usable(QuestFrameProgressPanel) then
		Add(footer, QuestFrameCompleteButton, QuestFrameGoodbyeButton)
		scroll = QuestProgressScrollFrame
	elseif Usable(QuestFrameGreetingPanel) then
		local pool = QuestFrameGreetingPanel.titleButtonPool
		if pool and pool.EnumerateActive then
			for button in pool:EnumerateActive() do
				Add(list, button)
			end
		end
		Add(footer, QuestFrameGreetingGoodbyeButton)
		scroll = QuestGreetingScrollFrame
	end
	return { list = InReadingOrder(list), footer = footer, scroll = scroll, advance = advance }
end

-- An NPC's talk: the quests and the things to say are rows of a list that only makes the rows
-- in view (`virtual`), so the list is scrolled to reach the rest.
local function GossipWindow()
	local panel = GossipFrame.GreetingPanel
	local list, box = {}, panel and panel.ScrollBox
	if box and box.GetFrames then
		for _, row in ipairs(box:GetFrames() or {}) do
			if row.GetObjectType and row:GetObjectType() == "Button" then
				Add(list, row)
			end
		end
	end
	return { list = InReadingOrder(list), footer = Add({}, panel and panel.GoodbyeButton), scroll = box, virtual = true }
end

-- The flight master's map, the old one: a button for every place, of which some can be flown to.
local function TaxiWindow()
	local list, origin = {}, nil
	for index = 1, NumTaxiNodes and NumTaxiNodes() or 0 do
		local button, kind = _G["TaxiButton" .. index], TaxiNodeGetType(index)
		if kind == "REACHABLE" then
			Add(list, button)
		elseif kind == "CURRENT" then
			origin = button
		end
	end
	return { list = list, footer = {}, origin = origin, map = true }
end

-- The newer one: the places are pins on a map, and a pin is not a button. It is pressed the way
-- its own mouse click presses it.
local PIN = "FlightMap_FlightPointPinTemplate"
local function FlightWindow()
	local list, origin, press = {}, nil, {}
	if FlightMapFrame.EnumeratePinsByTemplate then
		for pin in FlightMapFrame:EnumeratePinsByTemplate(PIN) do
			local node = pin.taxiNodeData
			local state = node and node.state
			if Usable(pin) and state == Enum.FlightPathState.Reachable and not pin.isMapLayerTransition then
				list[#list + 1] = pin
				press[pin] = function()
					pin:OnClick("LeftButton")
				end
			elseif state == Enum.FlightPathState.Current then
				origin = pin
			end
		end
	end
	return { list = list, footer = {}, origin = origin, map = true, press = press }
end

-- { the window's name, what it holds right now, whether it uses MORE_KEYS too }. The first one that
-- is open is the one worked. Mail.lua adds its own.
--
-- What a window holds is a `list` and a `footer`, or, when it is laid out in lines, `rows`: then
-- up and down go from line to line and left and right along one (a line's `first` is where it is
-- entered), and `list` is everything in them. A window that is several in turn (the mailbox: the
-- list of mails, a letter, a new mail) gives each a `name`; with `remember`, coming back to it puts
-- the highlight back where it was.
local WINDOWS = {
	{ "QuestFrame", QuestWindow },
	{ "GossipFrame", GossipWindow },
	{ "TaxiFrame", TaxiWindow },
	{ "FlightMapFrame", FlightWindow },
}
Menus.WINDOWS, Menus.Usable, Menus.Add, Menus.Place, Menus.InReadingOrder = WINDOWS, Usable, Add, Place, InReadingOrder

---------------------------------------------------------------------------
-- The highlight
---------------------------------------------------------------------------
-- A gold frame round what A would press, and the thing itself told the pointer is over it, so
-- that it lights up and shows its tooltip: a reward's stats, a flight's name and price.
local function Hover(frame, over)
	if frame.LockHighlight then
		if over then frame:LockHighlight() else frame:UnlockHighlight() end
	end
	local script = frame.GetScript and frame:GetScript(over and "OnEnter" or "OnLeave")
	if script then
		ns.Try(script, frame)
	end
end

local function MakeRing()
	local ring = CreateFrame("Frame", "GamepadUnlockedMenuFocus", UIParent)
	ring:SetFrameStrata("FULLSCREEN_DIALOG")
	ring:Hide()
	local edges = {
		{ "TOPLEFT", "TOPRIGHT", nil, 2 }, { "BOTTOMLEFT", "BOTTOMRIGHT", nil, 2 },
		{ "TOPLEFT", "BOTTOMLEFT", 2, nil }, { "TOPRIGHT", "BOTTOMRIGHT", 2, nil },
	}
	for _, edge in ipairs(edges) do
		local line = ring:CreateTexture(nil, "OVERLAY")
		line:SetColorTexture(1, 0.82, 0, 1)
		line:SetPoint(edge[1])
		line:SetPoint(edge[2])
		if edge[3] then line:SetWidth(edge[3]) end
		if edge[4] then line:SetHeight(edge[4]) end
	end
	return ring
end

function Menus:SetFocus(frame)
	if frame == self.focus then
		return
	end
	if self.focus then
		Hover(self.focus, false)
	end
	self.focus = frame
	if not frame then
		self.ring:Hide()
		return
	end
	local window = self.window
	if window and window.remember then
		self.last[window.name] = frame
	end
	self:BringIntoView(frame)
	local around = window and window.around and window.around[frame] or frame
	self.ring:ClearAllPoints()
	self.ring:SetPoint("TOPLEFT", around, "TOPLEFT", -3, 3)
	self.ring:SetPoint("BOTTOMRIGHT", around, "BOTTOMRIGHT", 3, -3)
	self.ring:Show()
	Hover(frame, true)
end

---------------------------------------------------------------------------
-- Scrolling
---------------------------------------------------------------------------
-- A text that is longer than its window is scrolled by the D-pad when there is nothing further
-- that way to move the highlight to. Returns true when it moved.
local function Scroll(scroll, direction)
	if not scroll then
		return false
	end
	if scroll.ScrollIncrease and scroll.ScrollDecrease then -- the game's newer lists
		local before = scroll.GetScrollPercentage and scroll:GetScrollPercentage()
		if direction > 0 then scroll:ScrollIncrease() else scroll:ScrollDecrease() end
		return before == nil or scroll:GetScrollPercentage() ~= before
	end
	if not (scroll.GetVerticalScroll and scroll.SetVerticalScroll) then
		return false
	end
	local at, range = scroll:GetVerticalScroll() or 0, scroll:GetVerticalScrollRange() or 0
	local to = math.max(0, math.min(range, at + direction * SCROLL_STEP))
	if to == at then
		return false
	end
	scroll:SetVerticalScroll(to)
	return true
end

local function Edge(frame, name)
	local get = frame[name]
	return get and get(frame)
end

-- A reward at the bottom of a long text is out of sight when the window opens: the text is
-- scrolled until what is highlighted shows whole.
function Menus:BringIntoView(frame)
	local window = self.window
	local scroll = window and not window.virtual and not window.rows and window.scroll
	if not (scroll and scroll.SetVerticalScroll and scroll.GetVerticalScroll) or not self:InList(frame) then
		return
	end
	local top, bottom = Edge(frame, "GetTop"), Edge(frame, "GetBottom")
	local viewTop, viewBottom = Edge(scroll, "GetTop"), Edge(scroll, "GetBottom")
	if not (top and bottom and viewTop and viewBottom) then
		return
	end
	local by = 0
	if bottom < viewBottom then
		by = viewBottom - bottom
	elseif top > viewTop then
		by = viewTop - top
	end
	if by ~= 0 then
		local range = scroll:GetVerticalScrollRange() or 0
		scroll:SetVerticalScroll(math.max(0, math.min(range, (scroll:GetVerticalScroll() or 0) + by)))
	end
end

---------------------------------------------------------------------------
-- Moving
---------------------------------------------------------------------------
local STEPS = { Up = { 0, 1 }, Down = { 0, -1 }, Left = { -1, 0 }, Right = { 1, 0 } }

-- The nearest of `frames` that lies in a direction from `from`: nearest along the direction,
-- with what is off to the side counted twice as far.
local function Nearest(from, frames, direction)
	local step = STEPS[direction]
	local x, y = Place(from)
	if not x then
		return nil
	end
	local best, bestScore
	for _, frame in ipairs(frames) do
		local fx, fy = Place(frame)
		if frame ~= from and fx then
			local dx, dy = fx - x, fy - y
			local along = dx * step[1] + dy * step[2]
			local across = math.abs(dx * step[2]) + math.abs(dy * step[1])
			if along > 1 and (not bestScore or along + across * 2 < bestScore) then
				best, bestScore = frame, along + across * 2
			end
		end
	end
	return best
end

local function IndexOf(frames, frame)
	for index, other in ipairs(frames) do
		if other == frame then
			return index
		end
	end
	return nil
end

function Menus:InList(frame)
	return self.window ~= nil and IndexOf(self.window.list, frame) ~= nil
end

-- Where the highlight starts: on the first thing to pick, or on the window's main button. On a
-- flight map, on the place nearest to where the player stands.
local function First(window)
	if window.origin and #window.list > 0 then
		local x, y = Place(window.origin)
		local best, bestDistance
		for _, frame in ipairs(window.list) do
			local fx, fy = Place(frame)
			local distance = (x and fx) and (fx - x) ^ 2 + (fy - y) ^ 2 or 0
			if not bestDistance or distance < bestDistance then
				best, bestDistance = frame, distance
			end
		end
		return best
	end
	return window.first or window.list[1] or window.footer[1]
end

---------------------------------------------------------------------------
-- What the buttons do, under a window that uses more than A and B
---------------------------------------------------------------------------
local HINT_KEYS = { A = "Press", B = "Close", X = "X", Y = "Y", LB = "LB", RB = "RB" }
local HINT_SCALE, HINT_GAP, HINT_PAD = 0.7, 18, 10

function Menus:ShowHints(window)
	local strip = self.strip
	if not (window and window.hints) then
		if strip then strip:Hide() end
		return
	end
	local CK = ns.Chat
	local K = CK.ConfigKit
	if not strip then
		strip = CK.NewFrame("Frame", "GamepadUnlockedMenuHints", UIParent)
		strip:SetFrameStrata("FULLSCREEN_DIALOG")
		strip:SetScale(HINT_SCALE)
		strip:SetHeight(40)
		strip.box = K.Box(strip, 4, 1, "BACKGROUND")
		strip.box:SetColors(K.C.bg, 0.94, K.C.bronze, 1)
		strip.items = {}
		-- A hint clicked with the mouse is its button pressed
		strip.host = { Press = function(_, key) self:Do(HINT_KEYS[key]) end }
		self.strip = strip
	end
	local x = HINT_PAD
	for index, hint in ipairs(window.hints) do
		local item = strip.items[index]
		if not item then
			item = K.Hint(strip, strip.host)
			strip.items[index] = item
		end
		item:Set(hint)
		item:ClearAllPoints()
		item:SetPoint("LEFT", strip, "LEFT", x, 0)
		x = x + item:GetWidth() + HINT_GAP
	end
	for index = #window.hints + 1, #strip.items do
		strip.items[index]:Hide()
	end
	strip:SetWidth(x - HINT_GAP + HINT_PAD)
	strip:ClearAllPoints()
	strip:SetPoint("TOPLEFT", window.under, "BOTTOMLEFT", 0, -(window.underBy or 4) / HINT_SCALE)
	strip:Show()
end

-- Looks at the open window again: its buttons, and whether the highlight is still on one.
--
-- Until the player moves it, the highlight stays on the window's first choice as that changes.
-- It does change: the game keeps Accept switched off while a quest's text is still being written
-- out, so a window that has just opened has only Decline to offer, and Accept a moment later.
-- A highlight left where it first landed would sit on Decline.
function Menus:Look()
	local window = self.read()
	self.window = window
	if window.name ~= self.name then
		self.name = window.name
		local back = window.remember and self.last[window.name]
		self.moved = back ~= nil and IndexOf(window.list, back) ~= nil
		self:SetFocus(self.moved and back or First(window))
		self:ShowHints(window)
		return
	end
	local focus = self.focus
	if not (focus and (IndexOf(window.list, focus) or IndexOf(window.footer, focus))) then
		local edge = self.edge and window.list[self.edge > 0 and #window.list or 1]
		if not edge then
			self.moved = false
		end
		self:SetFocus(edge or First(window))
	elseif not self.moved then
		self:SetFocus(First(window))
	end
	self.edge = nil
end

-- Puts the highlight on something of the open window, if it is there to be pressed.
function Menus:Go(frame)
	if not self.active then
		return
	end
	self:Look()
	if self:InList(frame) then
		self.moved = true
		self:SetFocus(frame)
	end
end

-- Across is along the line, and past its end whatever the window does with that (a page turned).
-- Up and down is the next line, at the place nearest to this one.
function Menus:MoveInRows(direction)
	local window, focus, step = self.window, self.focus, STEPS[direction]
	local at, place
	for index, row in ipairs(window.rows) do
		place = IndexOf(row, focus)
		if place then
			at = index
			break
		end
	end
	if not at then
		return
	end
	if step[2] == 0 then
		local to = window.rows[at][place + step[1]]
		if to then
			self:SetFocus(to)
		elseif window.sideways then
			window.sideways(step[1])
			self:Look()
		end
		return
	end
	local row = window.rows[at - step[2]]
	if not row then
		Scroll(window.scroll, -step[2])
		return
	end
	local best, bestGap = row.first, nil
	if not best then
		local x = Place(focus) or 0
		for _, frame in ipairs(row) do
			local gap = math.abs((Place(frame) or 0) - x)
			if not bestGap or gap < bestGap then
				best, bestGap = frame, gap
			end
		end
	end
	self:SetFocus(best)
end

function Menus:Move(direction)
	self:Look()
	self.moved = true
	local window, focus = self.window, self.focus
	if not focus then
		-- Nothing to pick: the D-pad still reads the text.
		if direction == "Up" or direction == "Down" then
			Scroll(window.scroll, direction == "Down" and 1 or -1)
		end
		return
	end
	if window.rows then
		return self:MoveInRows(direction)
	end
	local vertical = direction == "Up" or direction == "Down"
	local sign = direction == "Down" and 1 or -1
	if IndexOf(window.footer, focus) then
		if not vertical then
			local to = window.footer[IndexOf(window.footer, focus) + (direction == "Right" and 1 or -1)]
			if to then self:SetFocus(to) end
		elseif direction == "Up" and #window.list > 0 then
			self:SetFocus(window.list[#window.list])
		else
			Scroll(window.scroll, sign)
		end
		return
	end
	local to = Nearest(focus, window.list, direction)
	if to then
		self:SetFocus(to)
	elseif vertical and window.virtual and Scroll(window.scroll, sign) then
		-- More rows came into view: the highlight goes to the one at that end.
		self.edge = sign
		self.focus = nil
		self:Look()
	elseif direction == "Down" and window.footer[1] then
		self:SetFocus(window.footer[1])
	elseif vertical and not window.map then
		Scroll(window.scroll, sign)
	end
end

function Menus:Press()
	self:Look()
	local window, focus = self.window, self.focus
	if not focus then
		return
	end
	local inList = IndexOf(window.list, focus) ~= nil
	local press = window.press and window.press[focus] or Pressed(focus)
	self.moved = true
	press()
	if not self.active then
		return -- the press closed the window
	end
	if inList and window.advance and Usable(window.footer[1]) then
		self:SetFocus(window.footer[1])
	else
		self:Look()
	end
end

function Menus:Close()
	self:Look()
	local frame, close = self.frameShown, self.window.close
	if close then
		-- Only a part of the window to leave: a letter, a question
		close()
		if self.active then self:Look() end
	elseif frame then
		if HideUIPanel then HideUIPanel(frame) else frame:Hide() end
	end
end

-- X, Y, LB and RB: what the window has for them right now, if anything.
for _, action in pairs(MORE_KEYS) do
	Menus[action] = function(self)
		self:Look()
		local run = self.window[action]
		if run then
			run()
			if self.active then self:Look() end
		end
	end
end

-- A button of the window's pressed: KEYS, MORE_KEYS.
function Menus:Do(action)
	if not self.active then
		return
	end
	if STEPS[action] then
		ns.Try(self.Move, self, action)
	else
		ns.Try(self[action], self)
	end
end

---------------------------------------------------------------------------
-- Taking the controller and giving it back
---------------------------------------------------------------------------
local function Create(self)
	local owner = CreateFrame("Frame", "GamepadUnlockedMenus", UIParent)
	owner:Hide()
	local since = 0
	owner:SetScript("OnUpdate", function(_, elapsed)
		since = since + (elapsed or 0)
		if since >= LOOK_EVERY then
			since = 0
			ns.Try(self.Update, self)
			if self.active then
				ns.Try(self.Look, self)
			end
		end
	end)
	self.owner = owner
	self.ring = MakeRing()
	for _, keys in ipairs({ KEYS, MORE_KEYS }) do
		for key, action in pairs(keys) do
			local button = CreateFrame("Button", "GamepadUnlockedMenuPad" .. key, owner)
			button:RegisterForClicks("AnyDown", "AnyUp")
			button:SetScript("OnClick", function(_, _, down)
				if down ~= false then
					self:Do(action)
				end
			end)
		end
	end
end

-- The window to work, if one is open: its frame and what reads it.
local function OpenWindow()
	for _, entry in ipairs(WINDOWS) do
		local frame = _G[entry[1]]
		if frame and frame:IsShown() then
			return frame, entry[2], entry[3]
		end
	end
	return nil
end

function Menus:IsActive()
	return self.active == true
end

-- A button the window is using right now (see Chat:HoldsKey): not to be held as a modifier.
function Menus:HoldsKey(button)
	return self.active == true and (KEYS[button] ~= nil or (self.more and MORE_KEYS[button] ~= nil)) or false
end

-- The window lets go of the controller while the game asks something only a mouse click can answer
-- (Mail.lua), and has it back once that is answered.
function Menus:HandOver(handed)
	self.handed = handed
	self:Update()
end

-- Takes the controller when one of the windows is open, and gives it back when none is, or a
-- fight starts, or the chat keyboard comes up (which has the same buttons). `self.fighting` is set
-- as a fight begins: the game still lets bindings change then, for the last time.
function Menus:Update()
	if InCombatLockdown() or not ns.db then
		return
	end
	local frame, read, more
	if not self.fighting and not self.handed and ns.IsActive() and ns.db.menuNav and not (ns.Chat and ns.Chat.HasController and ns.Chat:HasController())
		and not (ns.Console and ns.Console:HasController()) then
		frame, read, more = OpenWindow()
	end
	if frame == self.frameShown then
		return
	end
	if not self.owner then
		if not frame then
			return
		end
		Create(self)
	end
	ClearOverrideBindings(self.owner)
	self:SetFocus(nil)
	self:ShowHints(nil)
	self.frameShown, self.read, self.window, self.moved, self.name, self.more = frame, read, nil, false, nil, more
	self.active = frame ~= nil
	if frame then
		for _, keys in ipairs({ KEYS, more and MORE_KEYS or {} }) do
			for key in pairs(keys) do
				for _, prefix in ipairs(PREFIXES) do
					SetOverrideBindingClick(self.owner, true, prefix .. key, "GamepadUnlockedMenuPad" .. key)
				end
			end
		end
		self.owner:Show()
		self:Look()
	else
		self.owner:Hide()
	end
	-- The bar lets go of its buttons while the window has them, and takes them back after.
	if ns.Chat and ns.Chat.SyncInput then
		ns.Chat:SyncInput()
	elseif frame then
		ns.Bindings:Suspend()
	else
		ns.Bindings:Resume()
	end
end

-- The windows say when they open and close. The flight map is loaded by the game the first time
-- it is needed, so it is looked for again whenever something loads.
local hooked = {}
local function Watch()
	for _, entry in ipairs(WINDOWS) do
		local frame = _G[entry[1]]
		if frame and not hooked[frame] and frame.HookScript then
			hooked[frame] = true
			local function Changed()
				ns.Try(Menus.Update, Menus)
			end
			frame:HookScript("OnShow", Changed)
			frame:HookScript("OnHide", Changed)
		end
	end
end

ns.On("PLAYER_LOGIN", Watch)
ns.On("ADDON_LOADED", Watch)
ns.On("PLAYER_REGEN_DISABLED", function()
	Menus.fighting = true
	Menus:Update()
end)
ns.On("PLAYER_REGEN_ENABLED", function()
	Menus.fighting = false
	Menus:Update()
end)
