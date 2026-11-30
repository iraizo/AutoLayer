local _, addonTable = ...
local CTL = _G.ChatThrottleLib

addonTable.LibDeflate = LibStub("LibDeflate")

local JoinLayerChannel

-- Dynamic channel name system with date-based hashing
local failedChannels = {} -- Track channels that failed to join (no retries)

-- Channel list - will be populated after all addons load
local LAYER_CHANNELS = {}

-- Generate dynamic channel names based on server date and realm name
local function GenerateLayerChannels()
	local channels = {}

	-- Always include the static "layer" channel first as primary/fallback
	table.insert(channels, "layer")

    local t = C_DateAndTime.GetCurrentCalendarTime()
	local realmName = GetRealmName() or "Unknown"

	-- Need LibDeflate for hashing
	local LibDeflate = addonTable.LibDeflate or LibStub and LibStub("LibDeflate")
	if not LibDeflate then
		AutoLayer:Print("Error: LibDeflate not found, using fallback channel names")
		return {"layer", "layer2", "layer3"}
	end

	-- Three date formats for three different channel names
	local dateFormats = {
		string.format("%02d-%02d-%04d", t.monthDay, t.month, t.year),  -- dd-mm-yyyy
		string.format("%04d-%02d-%02d", t.year, t.month, t.monthDay),  -- yyyy-mm-dd
		string.format("%02d-%02d-%04d", t.month, t.monthDay, t.year),  -- mm-dd-yyyy
	}

	for i, dateStr in ipairs(dateFormats) do
		local saltedInput = realmName .. "-" .. dateStr
		local hash = LibDeflate:Adler32(saltedInput)
		-- Convert hash to hex string and take first 8 characters
		local hashStr = string.format("%08x", hash)
		table.insert(channels, "layer" .. hashStr)
	end

	return channels
end

-- Leave all old layer_* channels that are not in today's channel list
local function CleanupOldLayerChannels()
	-- Build a lookup table for today's valid channels
	local validChannels = {}
	for _, channelName in ipairs(LAYER_CHANNELS) do
		validChannels[channelName] = true
	end

	AutoLayer:DebugPrint("CleanupOldLayerChannels: Checking for old channels to leave...")

	-- Check all joined channels and leave old layer_* ones
	for i = 1, Constants.ChatFrameConstants.MaxChatChannels do
		local _, channelName = GetChannelName(i)
		if channelName then
			AutoLayer:DebugPrint("  Found channel: " .. channelName)
		end
		if channelName and string.match(channelName, "^layer%x%x%x%x%x%x%x%x$") then
			if not validChannels[channelName] then
				AutoLayer:DebugPrint("  LEAVING old layer channel: " .. channelName)
				LeaveChannelByName(channelName)
			else
				AutoLayer:DebugPrint("  KEEPING valid layer channel: " .. channelName)
			end
		end
	end
end

-- Fix layer channels that displaced default Blizzard channels (General, Trade, etc.)
-- WoW's chat cache can rejoin layer channels before defaults on next login,
-- causing /1 to land in a layer channel instead of General.
local MAX_DEFAULT_CHANNEL_SLOT = 5
local function FixMisplacedChannels()
	local channelsLeft = false

	for _, channelName in ipairs(LAYER_CHANNELS) do
		local slot = GetChannelName(channelName)
		if slot > 0 and slot <= MAX_DEFAULT_CHANNEL_SLOT then
			AutoLayer:DebugPrint("FixMisplacedChannels: Layer channel '" .. channelName .. "' in slot " .. slot .. " - leaving to free default slot")
			LeaveChannelByName(channelName)
			channelsLeft = true
		end
	end

	if channelsLeft then
		AutoLayer:DebugPrint("FixMisplacedChannels: Scheduling rejoin in 30 seconds for default channels to establish")
		C_Timer.After(30, JoinLayerChannel)
	end
end

function AutoLayer:GetPrimaryLayerChannel()
	return LAYER_CHANNELS[1]
end

--- Returns every layer channel that is currently joined, in send-priority order.
---@return table<string>
function AutoLayer:GetJoinedLayerChannels()
	local joined = {}
	for _, channelName in ipairs(LAYER_CHANNELS) do
		local channelNumber = GetChannelName and GetChannelName(channelName)
		if type(channelNumber) == "number" and channelNumber > 0 then
			joined[#joined + 1] = channelName
		end
	end
	return joined
end

local JOIN_ATTEMPT_INTERVAL = 10
local lastJoinAttempt = 0

JoinLayerChannel = function()
	-- Join ALL channels to prevent griefing (so griefers can't become admin in empty channels)
	-- Only try each channel once - if it fails (e.g. password protected), don't retry
	local currentTime = time()
	if currentTime - lastJoinAttempt < JOIN_ATTEMPT_INTERVAL then
		return
	end
	lastJoinAttempt = currentTime

	-- Step 1: Attempt to join all channels that are not marked as failed
	for _, channelName in ipairs(LAYER_CHANNELS) do
		if not failedChannels[channelName] then
			local channel_num = GetChannelName(channelName)
			if channel_num == 0 then
				AutoLayer:DebugPrint("Attempting to join '" .. channelName .. "'")
				if JoinChannelByName then
					JoinChannelByName(channelName)
				else
					JoinPermanentChannel(channelName, nil, DEFAULT_CHAT_FRAME:GetID(), 1)
				end
			end
		else
			AutoLayer:DebugPrint("Channel '" .. channelName .. "' skipped (previously failed to join)")
		end
	end

	-- Step 2: After a short delay, check which channels were actually joined
	C_Timer.After(1, function()
		-- Check which channels could not be joined and mark them as failed
		for _, channelName in ipairs(LAYER_CHANNELS) do
			local channel_num = GetChannelName(channelName)
			if channel_num == 0 and not failedChannels[channelName] then
				failedChannels[channelName] = true
				AutoLayer:DebugPrint("Channel '" .. channelName .. "' marked as failed (could not join)")
			end
		end

		-- Determine which channel to use for sending (priority order matches LAYER_CHANNELS)
		addonTable.activeLayerChannel = nil
		for _, channelName in ipairs(LAYER_CHANNELS) do
			local channel_num = GetChannelName(channelName)
			if channel_num > 0 then
				if not addonTable.activeLayerChannel then
					addonTable.activeLayerChannel = channelName
					AutoLayer:DebugPrint("Active layer channel set to: " .. channelName)
				end
			end
		end

		-- Inform user if we had to use a fallback (first channel in list is primary)
		local primaryChannel = LAYER_CHANNELS[1]
		if addonTable.activeLayerChannel and addonTable.activeLayerChannel ~= primaryChannel then
			AutoLayer:Print("Primary channel unavailable, using fallback: " .. addonTable.activeLayerChannel)
		elseif not addonTable.activeLayerChannel then
			AutoLayer:Print("All layer channels unavailable")
		end

		-- Remove all layer channels from chat frames (so they don't clutter the chat)
		for i = 1, 10 do
			if _G["ChatFrame" .. i] then
				for _, ch in ipairs(LAYER_CHANNELS) do
					_G["ChatFrame" .. i]:RemoveChannel(ch)
				end
			end
		end
	end)
end

local function ProcessQueue()
	if #addonTable.send_queue > 0 then
		local payload = table.remove(addonTable.send_queue, 1)
		local sentToAny = false

		-- Send to ALL available layer channels for maximum reach
		for _, channelName in ipairs(LAYER_CHANNELS) do
			local channel_num = GetChannelName(channelName)
			if channel_num > 0 then
				CTL:SendChatMessage("BULK", channelName, payload, "CHANNEL", nil, channel_num)
				AutoLayer:DebugPrint("Sent message to channel: " .. channelName)
				sentToAny = true
			end
		end

		if not sentToAny then
			JoinLayerChannel()
		end
	end
end

addonTable.ProcessQueue = ProcessQueue

-- One low-frequency pump replaces the WorldFrame mouse hook and the key-hook frame:
-- queued requests are sent within a second without reacting to every click and keypress.
local sendPump

function AutoLayer:StartSendPump()
	if sendPump then
		return
	end
	sendPump = C_Timer.NewTicker(1, function()
		if not AutoLayer.db.profile.enabled then
			return
		end
		if not addonTable.activeLayerChannel then
			JoinLayerChannel()
		end
		ProcessQueue()
	end)
end

-- Autoexec?
C_Timer.After(0.1, function()
	AutoLayer:addNWBToAddonTable()
	if not addonTable.hasNWB then
		AutoLayer:Print("Could not find NovaWorldBuffs, disabling NovaWorldBuffs integration")
	end

	-- Generate dynamic channel names now that LibDeflate is loaded
	local generatedChannels = GenerateLayerChannels()
	for i, ch in ipairs(generatedChannels) do
		LAYER_CHANNELS[i] = ch
	end

	-- Debug: Show generated channel names
	AutoLayer:DebugPrint("Dynamic layer channels for today:")
	for i, channelName in ipairs(LAYER_CHANNELS) do
		AutoLayer:DebugPrint("  " .. i .. ": " .. channelName)
	end
	-- Cleanup old layer channels from previous days
	CleanupOldLayerChannels()
	FixMisplacedChannels()
end)
