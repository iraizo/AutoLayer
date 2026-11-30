local _, addonTable = ...
local util = addonTable.util
local compat = addonTable.compat
local hop = addonTable.hopping

-- Fills the chat edit box with the channel line and focuses it so the player only has to press Enter.
-- Every Blizzard call is guarded and the text is read back: a call that silently leaves the box
-- empty must not be reported as success.
local function setEditBoxLine(box, line)
	if not box or not box.SetText then
		return false
	end
	if not pcall(box.SetText, box, line) then
		return false
	end
	if box.GetText then
		local ok, text = pcall(box.GetText, box)
		if not ok or text ~= line then
			return false
		end
	end
	return true
end

local function focusAndSetCursor(box, line)
	if ChatEdit_ActivateChat then
		pcall(ChatEdit_ActivateChat, box)
	end
	if box.SetCursorPosition then
		pcall(box.SetCursorPosition, box, #line)
	end
	return true
end

local function placeLineInChatBox(line)
	local chatFrame = _G.ChatFrame1
	local editBox = chatFrame and chatFrame.editBox

	if ChatFrame_OpenChat then
		local opened = pcall(ChatFrame_OpenChat, line, chatFrame)
		if opened then
			editBox = editBox or (chatFrame and chatFrame.editBox)
			if editBox and setEditBoxLine(editBox, line) then
				return focusAndSetCursor(editBox, line)
			end
		end
	end

	if ChatEdit_GetActiveWindow then
		local ok, active = pcall(ChatEdit_GetActiveWindow)
		if ok and active and setEditBoxLine(active, line) then
			return focusAndSetCursor(active, line)
		end
	end

	if editBox and setEditBoxLine(editBox, line) then
		return focusAndSetCursor(editBox, line)
	end

	return false
end

local function clearChatBoxLine(line)
	local chatFrame = _G.ChatFrame1
	local editBox = chatFrame and chatFrame.editBox
	if not editBox or not editBox.GetText or not editBox.SetText then
		return
	end
	local ok, text = pcall(editBox.GetText, editBox)
	if ok and text == line then
		pcall(editBox.SetText, editBox, "")
	end
end

local function getChannelSlot(channelName)
	if not GetChannelName then
		return nil
	end
	local ok, slot = pcall(GetChannelName, channelName)
	if ok and type(slot) == "number" and slot > 0 then
		return slot
	end
	return nil
end

-- arg4 arrives as "2. layer" while the joined name is "layer"; keep the base name either way.
local function normalizeChannelName(name)
	if type(name) ~= "string" then
		return nil
	end
	local base = name:match("^%d+%.%s*(.+)$") or name
	return string.lower(base)
end

local manualRequestToken = 0
local MANUAL_REQUEST_TIMEOUT = 120

-- Channel notices that mean the server refused the request rather than simply echoing it.
-- NOT_MEMBER is the client's not-on-channel notice; THROTTLED is the usual busy-channel refusal.
local MANUAL_CHANNEL_REFUSALS = {
	NOT_MEMBER = true,
	NOT_ALLOWED_IN_CHANNEL = true,
	THROTTLED = true,
	MUTED = true,
	BANNED = true,
	SUSPENDED = true,
	WRONG_PASSWORD = true,
	INVALID_NAME = true,
}

local function finishManualRequest(request)
	request.token = nil
	request.stepToken = nil
	if addonTable.pendingManualLayerRequest == request then
		addonTable.pendingManualLayerRequest = nil
	end
	hop.setSendButtonDisabled(false)
	clearChatBoxLine(request.line)
end

local function startManualStep(request)
	request.stepToken = (request.stepToken or 0) + 1
	local stepToken = request.stepToken

	while request.index <= #request.channels do
		local channelName = request.channels[request.index]
		local slot = getChannelSlot(channelName)
		if slot then
			request.channelName = channelName
			request.line = "/" .. slot .. " " .. request.payload
			break
		end
		request.index = request.index + 1
	end

	if request.index > #request.channels then
		local wasFinalized = request.finalized
		finishManualRequest(request)
		if wasFinalized then
			AutoLayer:Print("Layer request sent; no other layer channel is available.")
		else
			AutoLayer:Print(
				"No layer channel is joined yet. AutoLayer is trying to join one; please wait a moment and request the layer again."
			)
		end
		return
	end

	local line = request.line
	local channelName = request.channelName

	-- Filling the box synchronously from a slash command does not work: Blizzard clears the edit
	-- box when the command handler returns, so the deferred callback is what survives.
	C_Timer.After(0, function()
		if addonTable.pendingManualLayerRequest ~= request or request.stepToken ~= stepToken then
			return
		end
		if not placeLineInChatBox(line) then
			AutoLayer:Print("AutoLayer could not fill the chat box. Type this line and press Enter: " .. line)
			return
		end
		if request.index == 1 and not request.finalized then
			AutoLayer:Print(
				"Addon chat is restricted on this realm. The layer request is in your chat box; press Enter to send it (1/"
					.. #request.channels .. ")."
			)
		end
	end)

	C_Timer.After(MANUAL_REQUEST_TIMEOUT, function()
		if addonTable.pendingManualLayerRequest ~= request or request.stepToken ~= stepToken then
			return
		end
		local wasFinalized = request.finalized
		finishManualRequest(request)
		if wasFinalized then
			AutoLayer:Print("Layer request sent; stopped before the remaining channels.")
		else
			AutoLayer:Print("The layer request was not sent. Press the send button again to retry.")
		end
	end)
end

-- Restricted realms cannot carry addon chat lines, so the request is handed to the player through the
-- chat edit box. Every joined layer channel gets one line, preserving the direct path's reach; after
-- the first confirmed line the request is considered sent and the group is left.
local function prepareManualLayerRequest(self, payload)
	if addonTable.pendingManualLayerRequest then
		self:Print("A layer request is already waiting in your chat box; press Enter to send it first.")
		return
	end

	local channels = self.GetJoinedLayerChannels and self:GetJoinedLayerChannels() or {}
	if #channels == 0 then
		-- Drop a stale name so the send pump's join retry runs again on its next tick.
		addonTable.activeLayerChannel = nil
		self:Print(
			"No layer channel is joined yet. AutoLayer is trying to join one; please wait a moment and request the layer again."
		)
		return
	end

	manualRequestToken = manualRequestToken + 1
	local request = {
		payload = payload,
		channels = channels,
		index = 1,
		sent = 0,
		finalized = false,
		token = manualRequestToken,
		createdAt = time(),
	}
	addonTable.pendingManualLayerRequest = request
	hop.setSendButtonDisabled(true)
	startManualStep(request)
end

-- Called from Layering.ProcessMessage immediately after compat.CanAccess. The player's own line in
-- the pending layer channel is the only proof a restricted request left the client, so it drives the
-- same post-send state as the direct path without queueing or sending anything again.
function AutoLayer:ObserveManualRequestEcho(msg, name, event, channelBaseName)
	local request = addonTable.pendingManualLayerRequest
	if not request then
		return false
	end
	-- Guild and whisper chatter can contain the same words; only the current request channel counts.
	if event ~= "CHAT_MSG_CHANNEL" then
		return false
	end
	local echoChannel = normalizeChannelName(channelBaseName)
	if not echoChannel or echoChannel ~= normalizeChannelName(request.channelName) then
		return false
	end
	if type(UnitName) ~= "function" then
		return false
	end
	local ok, playerName = pcall(UnitName, "player")
	if not ok or type(playerName) ~= "string" or playerName == "" then
		return false
	end
	if util.NormalizeCharacterName(name) ~= util.NormalizeCharacterName(playerName) then
		return false
	end
	if type(msg) ~= "string" then
		return false
	end

	-- The echo must be exactly the line AutoLayer placed in the box. A different "inv layer" line
	-- may target other layers and must not mark this request as sent.
	local clean = util.Trim(util.StripColorCodes(msg))
	if clean ~= util.Trim(request.payload) then
		return false
	end

	request.sent = request.sent + 1
	if not request.finalized then
		request.finalized = true
		if compat.LeaveParty then
			pcall(compat.LeaveParty)
		end
		local now = time()
		addonTable.ownLayerRequestAt = now
		if compat.isForever then
			hop.rememberPendingLayerHop({
				sentAt = now,
				inviters = {},
			})
		end
		self:HandleAutoKick()
		self:Print("Your layer request was sent.")
	end

	-- Continue with the next joined channel; the request already counts as sent.
	request.index = request.index + 1
	if request.index <= #request.channels then
		startManualStep(request)
	else
		finishManualRequest(request)
	end
	return true
end

-- A channel notice can reject the manually sent request before its echo arrives; only notices for
-- the pending request's own channel count, and only refusal types, so unrelated chatter is ignored.
-- CHAT_MSG_CHANNEL_NOTICE carries text, playerName, languageName, channelName, ... channelBaseName,
-- so the notice type is arg1, the channel is arg4 and the base name arg9. arg2 is the player name.
function AutoLayer:ProcessManualChannelNotice(
	_,
	noticeType,
	_,
	_,
	channelName,
	_,
	_,
	_,
	_,
	channelBaseName
)
	local pending = addonTable.pendingManualLayerRequest
	if not pending or type(pending) ~= "table" then
		return
	end
	-- Arguments for a notice inside a chat lockdown can be secret; comparing them would throw.
	if not compat.CanAccess(noticeType, channelBaseName, channelName) then
		return
	end
	local noticeChannel = normalizeChannelName(channelBaseName) or normalizeChannelName(channelName)
	if not noticeChannel or noticeChannel ~= normalizeChannelName(pending.channelName) then
		return
	end
	if type(noticeType) ~= "string" or not MANUAL_CHANNEL_REFUSALS[string.upper(noticeType)] then
		return
	end

	local wasFinalized = pending.finalized
	local sentChannels = pending.sent
	finishManualRequest(pending)
	if wasFinalized then
		self:Print(
			"The layer channel refused the request. The request was already sent to "
				.. sentChannels .. " channel(s)."
		)
	else
		self:Print("The layer channel refused the request. Your group was not left; try again.")
	end
end

hop.prepareManualLayerRequest = prepareManualLayerRequest

AutoLayer:RegisterEvent("CHAT_MSG_CHANNEL_NOTICE", "ProcessManualChannelNotice")
