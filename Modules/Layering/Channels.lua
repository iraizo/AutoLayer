local _, addonTable = ...
local CTL = _G.ChatThrottleLib

addonTable.LibDeflate = LibStub("LibDeflate")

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

-- The client keeps a sparse numbered channel list; scan a fixed bound instead of
-- Constants.ChatFrameConstants.MaxChatChannels, which Forever may not expose.
local MAX_CHANNEL_SCAN = 64

-- Channels this addon owns: the static primary plus the date-hashed names, including previous days'.
local function IsLayerChannelName(name)
	local lower = string.lower(name)
	return lower == "layer" or string.match(lower, "^layer%x%x%x%x%x%x%x%x$") ~= nil
end

--- Name of the channel joined in a numbered slot, or nil. Secrets are treated as "not joined".
local function ChannelNameAt(slot)
	local id, name = GetChannelName(slot)
	if not addonTable.compat.CanAccess(id, name) then
		return nil
	end
	if type(id) ~= "number" or id <= 0 then
		return nil
	end
	if type(name) ~= "string" or name == "" then
		return nil
	end
	return name
end

-- Numeric slot of a joined channel, or 0. A nil or secret result means "not joined".
local function GetChannelSlot(name)
	local slot = GetChannelName(name)
	if not addonTable.compat.CanAccess(slot) then
		return 0
	end
	if type(slot) ~= "number" or slot <= 0 then
		return 0
	end
	return slot
end

-- Joined channels in ascending slot order, in one pass. GetChannelName is queried per numeric slot
-- because GetChannelList's stride differs between client builds.
local function GetJoinedChannels()
	local channels = {}
	for slot = 1, MAX_CHANNEL_SCAN do
		local name = ChannelNameAt(slot)
		if name then
			channels[#channels + 1] = { slot = slot, name = name }
		end
	end
	return channels
end

local function CountNonLayerChannels()
	local count = 0
	for slot = 1, MAX_CHANNEL_SCAN do
		local name = ChannelNameAt(slot)
		if name and not IsLayerChannelName(name) then
			count = count + 1
		end
	end
	return count
end

local SETTLE_MIN_ELAPSED = 3
local SETTLE_MAX_ELAPSED = 10
local enteredWorldAt = GetTime()

-- Wait for the client's own channels (General, Trade, LocalDefense, LookingForGroup) to be
-- established so joins append behind them instead of claiming the first slots.
local function ChannelsSettled()
	local elapsed = GetTime() - enteredWorldAt
	if elapsed >= SETTLE_MAX_ELAPSED then
		return true
	end
	return elapsed >= SETTLE_MIN_ELAPSED and CountNonLayerChannels() > 0
end

--- True while a layer channel that should be joined is neither joined nor known to fail.
local function HasMissingLayerChannel()
	for _, channelName in ipairs(LAYER_CHANNELS) do
		if not failedChannels[channelName] and GetChannelSlot(channelName) == 0 then
			return true
		end
	end
	return false
end

local temporaryJoins = {} -- lower(name) -> true after our own JoinTemporaryChannel call
local purgeAttempted = {} -- lower(name) -> true after we issued a leave
local pendingPurge = {} -- lower(name) -> true while a leave is in flight
local migratedThisSession = false

-- The client writes permanent channels to chat-cache.txt and rejoins them at login before the zone
-- channels, so cached layer channels would claim the first slots (/1../N). Leaving them is not enough:
-- the Blizzard chat UI keeps the empty slots ("Leave empty entries for missing channels to allow for
-- re-ordering"). They are therefore left here and rejoined as temporary channels, which the client
-- never caches, so later logins start with the defaults in front.
local function PurgeCachedLayerChannels()
	local purged = false
	for slot = 1, MAX_CHANNEL_SCAN do
		local name = ChannelNameAt(slot)
		if name and IsLayerChannelName(name) then
			local key = string.lower(name)
			if not temporaryJoins[key] and not purgeAttempted[key] then
				purgeAttempted[key] = true
				pendingPurge[key] = true
				migratedThisSession = true
				purged = true
				AutoLayer:DebugPrint("Leaving cached layer channel '" .. name .. "' so it can rejoin at the back")
				LeaveChannelByName(name)
			end
		end
	end
	return purged
end

-- Puts every other channel before the layer channels and compacts the list into 1..#channels. The
-- compaction repairs the one-time migration state (defaults behind empty front slots); it only runs
-- under the conditions below, so a deliberate empty slot is left alone in an ordered list.
-- Forever is skipped: swapping there permanently wedges custom channels (InvalidChannel).
local function ReorderLayerChannels()
	if addonTable.compat.isForever then
		return 0
	end
	local swap = C_ChatInfo and C_ChatInfo.SwapChatChannelsByChannelIndex
	if not swap then
		return 0
	end

	local channels = GetJoinedChannels()
	if #channels < 2 then
		return 0
	end

	local maxNonLayerSlot, hasLayer = 0, false
	for _, entry in ipairs(channels) do
		if IsLayerChannelName(entry.name) then
			hasLayer = true
		elseif entry.slot > maxNonLayerSlot then
			maxNonLayerSlot = entry.slot
		end
	end
	if not hasLayer or maxNonLayerSlot == 0 then
		return 0
	end

	local misordered = false
	for _, entry in ipairs(channels) do
		if IsLayerChannelName(entry.name) and entry.slot < maxNonLayerSlot then
			misordered = true
			break
		end
	end
	local frontHoles = migratedThisSession and channels[1].slot > 1
	if not (misordered or frontHoles) then
		return 0
	end

	local desired = {}
	for _, entry in ipairs(channels) do
		if not IsLayerChannelName(entry.name) then
			desired[#desired + 1] = entry.name
		end
	end
	for _, entry in ipairs(channels) do
		if IsLayerChannelName(entry.name) then
			desired[#desired + 1] = entry.name
		end
	end

	local nameAt, slotOf = {}, {}
	for _, entry in ipairs(channels) do
		nameAt[entry.slot] = entry.name
		slotOf[entry.name] = entry.slot
	end

	local swaps = 0
	for target = 1, #channels do
		local wanted = desired[target]
		local from = slotOf[wanted]
		if from and from ~= target then
			-- Colours are stored per numeric slot; move them with the name, as the Blizzard channel
			-- settings do in ChatConfigChannelSettings_SwapChannelsByIndex.
			if ChatTypeInfo then
				ChatTypeInfo["CHANNEL" .. target], ChatTypeInfo["CHANNEL" .. from] =
					ChatTypeInfo["CHANNEL" .. from], ChatTypeInfo["CHANNEL" .. target]
			end
			swap(target, from) -- target may be an empty slot; the Blizzard UI swaps into blanks too
			local current = nameAt[target]
			nameAt[target] = wanted
			nameAt[from] = current
			slotOf[wanted] = target
			if current then
				slotOf[current] = from
			end
			swaps = swaps + 1
		end
	end

	AutoLayer:DebugPrint("Moved layer channels behind other channels (" .. swaps .. " swaps)")
	return swaps
end

local reorderGeneration = 0
local function ScheduleReorder()
	reorderGeneration = reorderGeneration + 1
	local generation = reorderGeneration
	C_Timer.After(2, function()
		if generation ~= reorderGeneration then
			return
		end
		ReorderLayerChannels()
	end)
end

function AutoLayer:GetPrimaryLayerChannel()
	return LAYER_CHANNELS[1]
end

--- Returns every layer channel that is currently joined, in send-priority order.
---@return table<string>
function AutoLayer:GetJoinedLayerChannels()
	local joined = {}
	for _, channelName in ipairs(LAYER_CHANNELS) do
		if GetChannelSlot(channelName) > 0 then
			joined[#joined + 1] = channelName
		end
	end
	return joined
end

local JOIN_ATTEMPT_INTERVAL = 2
local lastJoinAttempt = 0

-- Join ALL channels to prevent griefing (so griefers can't become admin in empty channels).
-- Only try each channel once - if it fails (e.g. password protected), don't retry.
-- Joins are temporary so the client never writes them to chat-cache.txt: a cached channel rejoins
-- ahead of the zone channels at login and would take the default slots (/1../N).
local function JoinLayerChannel()
	if #LAYER_CHANNELS == 0 then
		return
	end

	-- A leave requested in this pass must complete before a temporary join can use the freed slot.
	if PurgeCachedLayerChannels() then
		addonTable.activeLayerChannel = nil
		lastJoinAttempt = 0
		return
	end

	-- Zone channels must be established first so ours append behind them.
	if not ChannelsSettled() then
		return
	end

	local currentTime = time()
	if currentTime - lastJoinAttempt < JOIN_ATTEMPT_INTERVAL then
		return
	end
	lastJoinAttempt = currentTime

	-- Step 1: Attempt to join all channels that are not marked as failed
	for _, channelName in ipairs(LAYER_CHANNELS) do
		if failedChannels[channelName] then
			AutoLayer:DebugPrint("Channel '" .. channelName .. "' skipped (previously failed to join)")
		else
			if GetChannelSlot(channelName) == 0 then
				local key = string.lower(channelName)
				pendingPurge[key] = nil -- the leave completed: the slot is free for the temporary join
				AutoLayer:DebugPrint("Joining temporary layer channel '" .. channelName .. "'")
				if JoinTemporaryChannel then
					temporaryJoins[key] = true -- set before the call so the resulting event cannot purge it
					JoinTemporaryChannel(channelName)
				elseif JoinChannelByName then
					JoinChannelByName(channelName)
				else
					JoinPermanentChannel(channelName, nil, DEFAULT_CHAT_FRAME:GetID(), 1)
				end
			end
		end
	end

	-- Step 2: After a short delay, check which channels were actually joined
	C_Timer.After(1, function()
		-- Check which channels could not be joined and mark them as failed. A channel whose leave is
		-- still in flight is not a failure: that leave is judged by this check.
		for _, channelName in ipairs(LAYER_CHANNELS) do
			if
				not failedChannels[channelName]
				and GetChannelSlot(channelName) == 0
				and not pendingPurge[string.lower(channelName)]
			then
				failedChannels[channelName] = true
				AutoLayer:DebugPrint("Channel '" .. channelName .. "' marked as failed (could not join)")
			end
		end

		-- Determine which channel to use for sending (priority order matches LAYER_CHANNELS)
		addonTable.activeLayerChannel = nil
		local anyPendingPurge = false
		for _, channelName in ipairs(LAYER_CHANNELS) do
			local pending = pendingPurge[string.lower(channelName)]
			if pending then
				anyPendingPurge = true
			elseif GetChannelSlot(channelName) > 0 and not addonTable.activeLayerChannel then
				addonTable.activeLayerChannel = channelName
				AutoLayer:DebugPrint("Active layer channel set to: " .. channelName)
			end
		end

		-- Inform user if we had to use a fallback (first channel in list is primary). A pending leave
		-- is a transient migration state; reporting it would alarm the player for nothing.
		if not anyPendingPurge then
			local primaryChannel = LAYER_CHANNELS[1]
			if addonTable.activeLayerChannel and addonTable.activeLayerChannel ~= primaryChannel then
				AutoLayer:Print("Primary channel unavailable, using fallback: " .. addonTable.activeLayerChannel)
			elseif not addonTable.activeLayerChannel then
				AutoLayer:Print("All layer channels unavailable")
			end
		end

		-- A leave is near-instant: if it did not take by now, keep the channel for this session.
		for key in pairs(pendingPurge) do
			pendingPurge[key] = nil
		end

		-- Remove all layer channels from chat frames (so they don't clutter the chat)
		for i = 1, 10 do
			if _G["ChatFrame" .. i] then
				for _, ch in ipairs(LAYER_CHANNELS) do
					_G["ChatFrame" .. i]:RemoveChannel(ch)
				end
			end
		end

		if not addonTable.compat.isForever then
			ScheduleReorder()
		end
	end)
end

local function ProcessQueue()
	if #addonTable.send_queue > 0 then
		local payload = table.remove(addonTable.send_queue, 1)
		local sentToAny = false

		-- Send to ALL available layer channels for maximum reach
		for _, channelName in ipairs(LAYER_CHANNELS) do
			local channel_num = GetChannelSlot(channelName)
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
		-- Also repairs a channel that went missing after a purge or a failed join while another one is
		-- still active; JoinLayerChannel is gated and rate-limited, so this stays cheap.
		if not addonTable.activeLayerChannel or HasMissingLayerChannel() then
			JoinLayerChannel()
		end
		ProcessQueue()
	end)
end

--- Channel membership events: purge cached layer channels, then restore their order.
function AutoLayer:OnLayerChannelEvent(event)
	if event == "PLAYER_ENTERING_WORLD" then
		enteredWorldAt = GetTime()
	end
	if #LAYER_CHANNELS == 0 then
		return
	end
	if PurgeCachedLayerChannels() then
		addonTable.activeLayerChannel = nil
		lastJoinAttempt = 0
	end
	if not addonTable.compat.isForever then
		ScheduleReorder()
	end
end

addonTable.layerChannels = {
	list = function()
		return LAYER_CHANNELS
	end,
	reorder = ReorderLayerChannels,
	purgeCached = PurgeCachedLayerChannels,
	join = JoinLayerChannel,
	isLayerName = IsLayerChannelName,
}

AutoLayer:RegisterEvent("PLAYER_ENTERING_WORLD", "OnLayerChannelEvent")
AutoLayer:RegisterEvent("CHANNEL_UI_UPDATE", "OnLayerChannelEvent")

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

	-- Leave layer channels cached by an older version or a previous day, and rejoin them temporarily.
	if PurgeCachedLayerChannels() then
		addonTable.activeLayerChannel = nil
		lastJoinAttempt = 0
	end
end)
