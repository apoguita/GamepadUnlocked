local _, ns = ...
local CK = ns.Chat
local Menus = ns.Menus
local K = CK.ConfigKit
local Usable, Add, Place = Menus.Usable, Menus.Add, Menus.Place

-- The mailbox, worked with the controller. Menus.lua moves the highlight and takes the buttons;
-- here is what there is to press in each part of the window, and what X, Y, LB and RB do in it:
--
--             the inbox              a letter               a new mail
--   A         opens the mail         takes the item, ...    writes in the field, attaches, ...
--   X         takes what is in it    takes all it holds     attaches something from the bags
--   Y         Open All               Reply                  Send
--   B         closes the mailbox     closes the letter      back to the inbox (nothing is lost)
--   LB / RB   the Inbox and Send Mail tabs, from anywhere
--
-- Left and right go through the inbox's pages. Deleting a letter or sending it back is a button of
-- the letter's and none of the controller's: it has to be gone to. The game's own questions (delete
-- a mail with something in it, pay for a C.O.D.) come up with the highlight on No.
--
-- It is the game's own window that is worked, through its own buttons, so what they refuse or ask
-- they still do. Two things are ours: the fields are written with the chat keyboard, and things to
-- attach are picked in a window of their own, with only what can be mailed in it.
local Mail = {}
ns.Mail = Mail

local H = K.H
local HINTS = {
	inbox = { H({ "A" }, "Open"), H({ "X" }, "Take"), H({ "Y" }, "Open all"), H({ "LB", "RB" }, "Inbox / Send"), H({ "B" }, "Close") },
	letter = { H({ "A" }, "Press"), H({ "X" }, "Take all"), H({ "Y" }, "Reply"), H({ "B" }, "Back") },
	send = { H({ "A" }, "Write"), H({ "X" }, "Attach"), H({ "Y" }, "Send"), H({ "LB", "RB" }, "Inbox / Send"), H({ "B" }, "Back") },
	bags = { H({ "A" }, "Attach"), H({ "LB", "RB" }, "Page"), H({ "B" }, "Done") },
	question = { H({ "A" }, "Choose"), H({ "B" }, "No") },
}
local TABS_HEIGHT = 34 -- the window's tabs hang under it

-- A red line in the middle of the screen, like the game's own errors.
local function Say(text)
	if UIErrorsFrame then
		UIErrorsFrame:AddMessage(text, 1, 0.1, 0.1, 1)
	else
		ns.Print(text)
	end
end

local function PressButton(button)
	if Usable(button) then
		button:Click("LeftButton")
		return true
	end
	return false
end

-- The frames in lines, top to bottom.
local function Lines(frames)
	local rows, y = {}, nil
	for _, frame in ipairs(Menus.InReadingOrder(frames)) do
		local _, at = Place(frame)
		if not y or math.abs((at or y) - y) > 4 then
			rows[#rows + 1] = {}
			y = at or 0
		end
		table.insert(rows[#rows], frame)
	end
	return rows
end

-- What Menus.lua wants of a window laid out in lines; the empty ones are left out.
local function Window(name, rows, more)
	more.name, more.rows, more.list, more.footer = name, {}, {}, {}
	for _, row in ipairs(rows) do
		if #row > 0 then
			more.rows[#more.rows + 1] = row
			for _, frame in ipairs(row) do
				more.list[#more.list + 1] = frame
			end
		end
	end
	more.hints = HINTS[name]
	more.under = more.under or MailFrame
	return more
end

local function ShowTab(index)
	return function()
		PressButton(_G["MailFrameTab" .. index])
	end
end

---------------------------------------------------------------------------
-- The inbox
---------------------------------------------------------------------------
-- Everything a mail holds, in one press. One that has to be paid for is left for the player to
-- open: paying is asked there.
local function TakeFrom(index)
	local _, _, _, _, money, cod, _, items = GetInboxHeaderInfo(index)
	if cod and cod > 0 then
		Say("This mail has to be paid for: open it and take the item")
		return false
	end
	if (money and money > 0) or (items and items > 0) then
		AutoLootMailItem(index)
		return true
	end
	return false
end

local function InboxWindow()
	local rows, around = {}, {}
	for index = 1, INBOXITEMS_TO_DISPLAY or 7 do
		local button = _G["MailItem" .. index .. "Button"]
		if Usable(button) then
			rows[#rows + 1] = { button }
			around[button] = _G["MailItem" .. index]
		end
	end
	local previous, openAll, next = InboxFrame.PrevPageButton, InboxFrame.OpenAllMail, InboxFrame.NextPageButton
	local bottom = Add({}, previous, openAll, next)
	bottom.first = Usable(openAll) and openAll or nil
	rows[#rows + 1] = bottom
	return Window("inbox", rows, {
		remember = true,
		around = around,
		underBy = TABS_HEIGHT,
		sideways = function(step)
			PressButton(step > 0 and next or previous)
		end,
		X = function()
			local focus = Menus.focus
			if focus and around[focus] then
				TakeFrom(focus.index)
			end
		end,
		Y = function()
			PressButton(openAll)
		end,
		RB = ShowTab(2),
	})
end

---------------------------------------------------------------------------
-- A letter
---------------------------------------------------------------------------
local function Reply()
	-- The new mail has its name and subject: the highlight goes to the text
	Menus.last.send = nil
	PressButton(OpenMailReplyButton)
end

local function LetterWindow()
	local held = Add({}, OpenMailLetterButton, OpenMailMoneyButton)
	for _, button in ipairs(OpenMailFrame.OpenMailAttachments or {}) do
		Add(held, button)
	end
	local rows = Lines(held)
	local bottom = Add({}, OpenMailReplyButton, OpenMailDeleteButton, OpenMailCancelButton)
	bottom.first = Usable(OpenMailReplyButton) and OpenMailReplyButton or OpenMailCancelButton
	rows[#rows + 1] = bottom
	return Window("letter", rows, {
		-- With nothing (left) to take, on Close: never on Delete, where one more A would be too many
		first = held[1] or OpenMailCancelButton,
		under = OpenMailFrame,
		scroll = OpenMailScrollFrame,
		press = { [OpenMailReplyButton] = Reply },
		close = function()
			HideUIPanel(OpenMailFrame)
		end,
		X = function()
			-- As the game does before it takes one: what is left stays where it is
			OpenMailFrame.updateButtonPositions = false
			TakeFrom(InboxFrame.openMailID)
		end,
		Y = Reply,
		LB = ShowTab(1),
		RB = ShowTab(2),
	})
end

---------------------------------------------------------------------------
-- A new mail
---------------------------------------------------------------------------
-- People to suggest for what is typed: those the game's own field would (friends, guild, the
-- player's other characters), then those the chat keyboard knows.
local function People(text, count)
	local typed = strtrim(text)
	local out, seen = {}, {}
	local function Offer(name)
		if #out < count and name and name ~= "" and name ~= typed and not seen[name] then
			seen[name] = true
			out[#out + 1] = name
		end
	end
	local flags = AUTOCOMPLETE_LIST and AUTOCOMPLETE_LIST.MAIL
	if typed ~= "" and flags and C_AutoComplete and C_AutoComplete.GetAutoCompleteResults then
		local results = C_AutoComplete.GetAutoCompleteResults(typed, count, #typed, true, flags.include, flags.exclude)
		for _, result in ipairs(results or {}) do
			Offer(result.name)
		end
	end
	for _, name in ipairs(CK:QueryNames(typed, count + 1)) do
		Offer(name)
	end
	return out
end

local function Digits(text)
	return (text:gsub("%D", ""))
end

-- Writes in one of the window's fields with the chat keyboard: the field follows what is typed, Y
-- keeps it and B puts back what was there. The highlight then goes on to `after`. With the
-- keyboard switched off the field is left to a real one.
local function Write(box, title, after, options)
	local before = box:GetText() or ""
	for _, other in ipairs({ SendMailNameEditBox, SendMailSubjectEditBox, SendMailBodyEditBox }) do
		other:ClearFocus()
	end
	local opened = CK:OpenPrompt(title, before, function(text)
		Mail.writing = nil
		if not MailFrame:IsShown() then
			return -- closed meanwhile: the game has emptied its fields
		end
		if text and options and options.clean then
			text = options.clean(text)
		end
		box:SetText(text or before)
		if after and text and text ~= "" then
			Menus:Go(after)
		end
	end, box, options)
	Mail.writing = opened and CK.prompt or nil
	if not opened and not InCombatLockdown() then
		CK:Print(CK.L.KEYBOARD_OFF)
		box:SetFocus()
	end
end

local function Send()
	if not PressButton(SendMailMailButton) then
		Say("A mail needs a name and a subject")
	end
end

local function SendWindow()
	local slots = {}
	for _, slot in ipairs(SendMailFrame.SendMailAttachments or {}) do
		Add(slots, slot)
	end
	local rows = { Add({}, SendMailNameEditBox), Add({}, SendMailSubjectEditBox), Add({}, SendMailScrollFrame) }
	local press = {
		[SendMailNameEditBox] = function()
			Write(SendMailNameEditBox, "To", SendMailSubjectEditBox, { names = People })
		end,
		[SendMailSubjectEditBox] = function()
			Write(SendMailSubjectEditBox, "Subject", SendMailScrollFrame)
		end,
		[SendMailScrollFrame] = function()
			Write(SendMailBodyEditBox, "Message", SendMailMailButton)
		end,
		[SendMailMailButton] = Send,
	}
	for _, row in ipairs(Lines(slots)) do
		rows[#rows + 1] = row
	end
	for _, slot in ipairs(slots) do
		press[slot] = function()
			if HasSendMailItem(slot:GetID()) then
				slot:Click("RightButton") -- back to the bags
			else
				Mail:ShowBags()
			end
		end
	end
	local money = {}
	for _, coin in ipairs({ "Gold", "Silver", "Copper" }) do
		local box = _G["SendMailMoney" .. coin]
		if Usable(box) then
			money[#money + 1] = box
			press[box] = function()
				Write(box, coin, nil, { clean = Digits, digits = true })
			end
		end
	end
	rows[#rows + 1] = Add(money, SendMailSendMoneyButton, SendMailCODButton)
	local bottom = Add({}, SendMailMailButton, SendMailCancelButton)
	bottom.first = bottom[1]
	rows[#rows + 1] = bottom

	-- The first field that is still empty
	local first = SendMailScrollFrame
	if (SendMailNameEditBox:GetText() or "") == "" then
		first = SendMailNameEditBox
	elseif (SendMailSubjectEditBox:GetText() or "") == "" then
		first = SendMailSubjectEditBox
	end
	return Window("send", rows, {
		remember = true,
		first = first,
		underBy = TABS_HEIGHT,
		press = press,
		close = ShowTab(1),
		X = function()
			Mail:ShowBags()
		end,
		Y = Send,
		LB = ShowTab(1),
	})
end

---------------------------------------------------------------------------
-- Something to attach: the bags, with only what can be mailed
---------------------------------------------------------------------------
local COLUMNS, LINES, CELL, GAP = 8, 5, 40, 6
local EDGE, HEAD = 14, 40

-- What can be mailed: not bound to this character, and not already attached (the game locks it).
local function Mailable()
	local items = {}
	for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
		for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and not info.isLocked
				and (not info.isBound or (C_Item.IsItemBindToAccount and C_Item.IsItemBindToAccount(info.hyperlink))) then
				items[#items + 1] = { bag = bag, slot = slot, icon = info.iconFileID, count = info.stackCount, quality = info.quality }
			end
		end
	end
	return items
end

local function IsFull()
	for index = 1, ATTACHMENTS_MAX_SEND or 12 do
		if not HasSendMailItem(index) then
			return false
		end
	end
	return true
end

local function MakeBags()
	local frame = CK.NewFrame("Frame", "GamepadUnlockedMailBags", UIParent)
	frame:Hide()
	frame:SetFrameStrata("DIALOG")
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:SetSize(EDGE * 2 + COLUMNS * (CELL + GAP) - GAP, HEAD + EDGE + LINES * (CELL + GAP) - GAP)
	K.Panel(frame)
	local title = K.Text(frame, 15, K.C.title)
	title:SetPoint("TOPLEFT", EDGE, -13)
	title:SetText("Attach from your bags")
	frame.pageText = K.Text(frame, 13, K.C.cream)
	frame.pageText:SetPoint("TOPRIGHT", -EDGE, -14)
	frame.empty = K.Text(frame, 14, K.C.grey)
	frame.empty:SetPoint("CENTER")
	frame.empty:SetText("Nothing here can be mailed")
	frame.page, frame.cells = 1, {}
	for index = 1, COLUMNS * LINES do
		local cell = CK.NewFrame("Button", nil, frame)
		cell:SetSize(CELL, CELL)
		cell:SetPoint("TOPLEFT", EDGE + ((index - 1) % COLUMNS) * (CELL + GAP),
			-HEAD - math.floor((index - 1) / COLUMNS) * (CELL + GAP))
		cell.edge = cell:CreateTexture(nil, "BACKGROUND")
		cell.edge:SetAllPoints()
		cell.icon = cell:CreateTexture(nil, "ARTWORK")
		cell.icon:SetPoint("TOPLEFT", 2, -2)
		cell.icon:SetPoint("BOTTOMRIGHT", -2, 2)
		cell.count = K.Text(cell, 13, K.C.white)
		cell.count:SetPoint("BOTTOMRIGHT", -3, 3)
		cell:SetScript("OnClick", function() Mail:Attach(cell) end)
		cell:SetScript("OnEnter", function()
			if cell.item then
				GameTooltip:SetOwner(cell, "ANCHOR_RIGHT")
				GameTooltip:SetBagItem(cell.item.bag, cell.item.slot)
				GameTooltip:Show()
			end
		end)
		cell:SetScript("OnLeave", function() GameTooltip:Hide() end)
		frame.cells[index] = cell
	end
	return frame
end

-- The bags change as things are attached: what is after one moves up into its place.
function Mail:RefreshBags()
	local frame = self.bags
	if not (frame and frame:IsShown()) then
		return
	end
	local items, size = Mailable(), #frame.cells
	frame.pages = math.max(1, math.ceil(#items / size))
	frame.page = math.min(frame.page, frame.pages)
	frame.shown = 0
	for index, cell in ipairs(frame.cells) do
		local item = items[(frame.page - 1) * size + index]
		cell.item = item
		cell:SetShown(item ~= nil)
		if item then
			frame.shown = index
			cell.icon:SetTexture(item.icon)
			cell.count:SetText((item.count or 1) > 1 and tostring(item.count) or "")
			local r, g, b = 0.35, 0.3, 0.22
			if (item.quality or 1) > 1 then
				r, g, b = C_Item.GetItemQualityColor(item.quality)
			end
			cell.edge:SetColorTexture(r, g, b, 1)
		end
	end
	frame.empty:SetShown(#items == 0)
	frame.pageText:SetText(frame.pages > 1 and ("%d / %d"):format(frame.page, frame.pages) or "")
	-- The tooltip is of what the highlight is on now
	local focus = Menus.focus
	if focus and focus.item and Menus.active and focus:GetParent() == frame then
		focus:GetScript("OnEnter")(focus)
	end
end

function Mail:ShowBags()
	if IsFull() then
		Say("No more can be attached to this mail")
		return
	end
	self.bags = self.bags or MakeBags()
	self.bags.page, self.bags.at = 1, 1
	self.bags:ClearAllPoints()
	self.bags:SetPoint("TOPLEFT", MailFrame, "TOPRIGHT", 8, 0)
	self.bags:Show()
	self:RefreshBags()
end

function Mail:HideBags()
	if self.bags and self.bags:IsShown() then
		self.bags:Hide()
	end
end

function Mail:Attach(cell)
	local item = cell.item
	if not item then
		return
	end
	for index, other in ipairs(self.bags.cells) do
		if other == cell then self.bags.at = index end
	end
	ClearCursor()
	C_Container.PickupContainerItem(item.bag, item.slot)
	ClickSendMailItemButton()
	-- One the game would not take (it says why itself) is still on the cursor: put back
	C_Timer.After(0, function()
		if CursorHasItem() then ClearCursor() end
	end)
	self:RefreshBags()
	if IsFull() then
		self:HideBags()
	end
end

local function TurnBags(step)
	return function()
		local frame = Mail.bags
		local page = math.max(1, math.min(frame.pages, frame.page + step))
		if page ~= frame.page then
			frame.page = page
			Mail:RefreshBags()
		end
	end
end

local function BagsWindow()
	local frame = Mail.bags
	local rows = {}
	for index, cell in ipairs(frame.cells) do
		if Usable(cell) then
			local line = math.floor((index - 1) / COLUMNS) + 1
			rows[line] = rows[line] or {}
			table.insert(rows[line], cell)
		end
	end
	return Window("bags", rows, {
		first = frame.cells[math.min(frame.at or 1, frame.shown)],
		under = frame,
		close = function()
			Mail:HideBags()
		end,
		sideways = function(step)
			TurnBags(step)()
		end,
		LB = TurnBags(-1),
		RB = TurnBags(1),
	})
end

---------------------------------------------------------------------------
-- What the game asks
---------------------------------------------------------------------------
-- Only the mailbox's own questions: any other that happens to be on screen is not answered here.
local QUESTIONS = { "CONFIRM_MAIL_ITEM_UNREFUNDABLE", "COD_CONFIRMATION", "COD_ALERT", "DELETE_MAIL", "DELETE_MONEY" }

local function QuestionWindow()
	for _, which in ipairs(QUESTIONS) do
		local dialog = StaticPopup_FindVisible and StaticPopup_FindVisible(which)
		if dialog and dialog.GetButton then
			local yes, no = dialog:GetButton(1), dialog:GetButton(2)
			local function Answer(index)
				return function()
					StaticPopup_OnClick(dialog, index)
				end
			end
			local asks = Usable(no)
			local press = { [yes] = Answer(1) }
			if asks then press[no] = Answer(2) end
			return Window("question", { Add({}, yes, no) }, {
				first = asks and no or yes,
				under = dialog,
				press = press,
				close = Answer(asks and 2 or 1),
			})
		end
	end
	return nil
end

-- Money or items for someone the player does not know, and money from them: the game asks in a
-- window closed to addons, which only a click of the mouse answers. The controller goes back to
-- the bar for that long, with the mouse pointer out.
local waiting = CreateFrame("Frame")
waiting:Hide()

local function Answered()
	if not waiting:IsShown() then
		return
	end
	waiting:Hide()
	if waiting.ours and ns.Mouse:IsOut() then
		ns.Mouse:PutAway(true)
	end
	Menus:HandOver(false)
end

local function Asked()
	if not (Menus:IsActive() and Menus.frameShown == MailFrame) then
		return
	end
	waiting.ours, waiting.seen = not ns.Mouse:IsOut(), false
	waiting:Show()
	Menus:HandOver(true)
	if waiting.ours and ns.Mouse:IsAvailable() and ns.Mouse:IsEnabled() then
		ns.Mouse:BringOut()
	end
	ns.Print("The game asks you to confirm this yourself: answer with the mouse pointer.")
end

-- Nothing says the question is gone when it is answered No in every case: the pointer put away
-- again is taken for that.
waiting:SetScript("OnUpdate", function()
	if ns.Mouse:IsOut() then
		waiting.seen = true
	elseif waiting.seen then
		ns.Try(Answered)
	end
end)

ns.On("SECURE_TRANSFER_CONFIRM_SEND_MAIL", Asked)
ns.On("SECURE_TRANSFER_CONFIRM_TAKE_MAIL_MONEY", Asked)
for _, event in ipairs({ "SECURE_TRANSFER_CANCEL", "MAIL_SEND_SUCCESS", "MAIL_SUCCESS", "MAIL_FAILED" }) do
	ns.On(event, Answered)
end

---------------------------------------------------------------------------
-- The window as a whole
---------------------------------------------------------------------------
local function MailWindow()
	local sending = Usable(SendMailFrame)
	if not sending then
		Mail:HideBags()
	end
	local question = QuestionWindow()
	if question then
		return question
	elseif Mail.bags and Mail.bags:IsShown() then
		return BagsWindow()
	elseif sending then
		return SendWindow() -- over a letter still open beside it, when it is a reply
	elseif Usable(OpenMailFrame) then
		return LetterWindow()
	end
	return InboxWindow()
end

table.insert(Menus.WINDOWS, { "MailFrame", MailWindow, true })

-- The mailbox closed, by whatever closed it: nothing of it is left open or remembered.
local function Closed()
	Menus.last = {}
	Mail:HideBags()
	if Mail.writing and CK.prompt == Mail.writing then
		CK:Close("mail closed")
	end
	Answered()
end

local hooked = false
local function Watch()
	if not hooked and MailFrame and MailFrame.HookScript then
		hooked = true
		MailFrame:HookScript("OnHide", function() ns.Try(Closed) end)
	end
end
ns.On("PLAYER_LOGIN", Watch)
ns.On("ADDON_LOADED", Watch)

local function BagsChanged()
	Mail:RefreshBags()
end
for _, event in ipairs({ "BAG_UPDATE_DELAYED", "ITEM_LOCK_CHANGED", "MAIL_SEND_INFO_UPDATE" }) do
	ns.On(event, BagsChanged)
end
