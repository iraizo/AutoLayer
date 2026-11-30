local _, addonTable = ...
local util = addonTable.util
local ChatFrameAddMessageEventFilter = ChatFrameUtil.AddMessageEventFilter
local ChatFrameRemoveMessageEventFilter = ChatFrameUtil.RemoveMessageEventFilter

-- Player-named notices are only hidden for players AutoLayer invited itself, so errors from a
-- manual invite or whisper still surface. State notices never name a player and are always hidden.
local namedSystemMessages = {
	ERR_INVITE_PLAYER_S,
	ERR_JOINED_GROUP_S,
	ERR_DECLINE_GROUP_S,
	ERR_LEFT_GROUP_S,
	ERR_ALREADY_IN_GROUP_S,
}

local stateSystemMessages = {
	ERR_GROUP_DISBANDED,
	ERR_LEFT_GROUP_YOU,
	ERR_DUNGEON_DIFFICULTY_CHANGED_S,
	ERR_GROUP_FULL,
	ERR_NOT_IN_GROUP,
	ERR_SET_LOOT_FREEFORALL,
	ERR_SET_LOOT_GROUP,
	ERR_SET_LOOT_ROUNDROBIN,
	ERR_SET_LOOT_NBG,
	ERR_SET_LOOT_THRESHOLD_S,
}

local notFoundMessages = {
	ERR_BAD_PLAYER_NAME_S,
	ERR_CHAT_PLAYER_NOT_FOUND_S,
}

local function matchesAnySystemMessage(msg)
	-- Named notices are only hidden for players AutoLayer invited itself, so
	-- errors from a manual invite or whisper are still reported to the user
	local guests = addonTable.recentlyInvitedGuests
	if guests then
		local now = time()
		for _, systemMessage in ipairs(namedSystemMessages) do
			local name = msg:match(util.MessagePattern(systemMessage))
			if name then
				local expiry = guests[util.NormalizeCharacterName(name)]
				if expiry and expiry >= now then
					return true
				end
			end
		end
	end

	-- Group and loot state notices do not name a player
	for _, systemMessage in ipairs(stateSystemMessages) do
		if msg:match(util.MessagePattern(systemMessage)) then
			return true
		end
	end

	return false
end

-- Only for players AutoLayer just invited for a layer, so a name mistyped in a manual invite or whisper is still reported
local function matchesNotFoundForLayerRequest(msg)
	for _, notFoundMessage in ipairs(notFoundMessages) do
		local name = msg:match("^" .. util.EscapePattern(notFoundMessage):gsub("%%%%s", "(.+)") .. "$")
		if name and AutoLayer:IsRecentLayerRequest(name) then
			return true
		end
	end
	return false
end

--For hiding outgoing automatic whispers
local whisperInformFilterActive = false

local function whisperInformFilter(_, _, msg, author, ...)
	local filtered = string.sub(msg, 1, 11) == "[AutoLayer]"
	return filtered, msg, author, ...
end

function AutoLayer:filterChatEventAutoLayerWhisperMessages()
	if whisperInformFilterActive then
		return
	end
	whisperInformFilterActive = true
	ChatFrameAddMessageEventFilter("CHAT_MSG_WHISPER_INFORM", whisperInformFilter)
end

function AutoLayer:unfilterChatEventAutoLayerWhisperMessages()
	if not whisperInformFilterActive then
		return
	end
	whisperInformFilterActive = false
	ChatFrameRemoveMessageEventFilter("CHAT_MSG_WHISPER_INFORM", whisperInformFilter)
end

--For hiding group system messages
local systemGroupFilterActive = false

local function systemFilter(_, _, msg, author, ...)
	local filtered = AutoLayer:GetEnabled() and (matchesAnySystemMessage(msg) or matchesNotFoundForLayerRequest(msg))
	return filtered, msg, author, ...
end

function AutoLayer:filterChatEventSystemGroupMessages()
	if systemGroupFilterActive then
		return
	end
	systemGroupFilterActive = true
	ChatFrameAddMessageEventFilter("CHAT_MSG_SYSTEM", systemFilter)
end

function AutoLayer:unfilterChatEventSystemGroupMessages()
	if not systemGroupFilterActive then
		return
	end
	systemGroupFilterActive = false
	ChatFrameRemoveMessageEventFilter("CHAT_MSG_SYSTEM", systemFilter)
end
