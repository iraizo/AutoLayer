local _, addonTable = ...
local layering = addonTable.layering
local compat = addonTable.compat
local util = addonTable.util
local removeRealmName = util.RemoveRealmName

--- @return boolean is_logging_out Whether the current player is logging out
local function isPlayerLoggingOut()
	local isLoggingOut = false
	StaticPopup_ForEachShownDialog(function(frame)
		if frame and frame:IsShown() and frame.which == "CAMP" then
			isLoggingOut = true
			return true
		end
	end)
	return isLoggingOut
end

--- Removes leading <segment> prefix used by the segment protocol.
---@param message string
---@return string|nil prefix
---@return string body
local function stripSegmentPrefix(message)
	local prefix = message:match("^<(%w+)> ")
	if not prefix then
		return nil, message
	end
	return prefix, (message:gsub("^<" .. prefix .. "> ", ""))
end

--- Removes a leading Forever <ALZ...> zone header.
---@param message string
---@return number|nil zoneID
---@return string body
local function stripZoneHeader(message)
	local zoneID, body = util.ParseZoneHeader(message)
	if not zoneID then
		return nil, message
	end
	return zoneID, body
end

--- Shared invite authority rule: solo, party leader, or raid assistant with assist mode enabled.
---@return boolean
function AutoLayer:CanInviteForLayer()
	if not (IsInGroup() or IsInRaid()) then
		return true
	end
	if UnitIsGroupLeader("player") then
		return true
	end
	if IsInRaid() and UnitIsGroupAssistant("player") then
		return not self.db.profile.turnOffWhileRaidAssist
	end
	return false
end

---@diagnostic disable-next-line:inject-field
function AutoLayer:ProcessMessage(
	event,
	msg,
	name,
	languageName,
	channelName,
	playerName2,
	specialFlags,
	zoneChannelID,
	channelIndex,
	channelBaseName
)
	if not compat.CanAccess(msg, name, channelBaseName) then
		self:DebugPrint("Chat messaging lockdown: ignoring chat message")
		return
	end

	-- ALID1 advertisements are not requests; consume them before any echo or trigger parsing.
	if self:ProcessLayerDirectoryMessage(msg, name, event, channelBaseName) then
		return
	end

	if AutoLayer:ObserveManualRequestEcho(msg, name, event, channelBaseName) then
		return
	end

	if not self.db.profile.enabled or isPlayerLoggingOut() then
		return
	end

	if event ~= "CHAT_MSG_GUILD" and self.db.profile.guildOnly then
		return
	end

	-- Whispers and guild messages carry no channel name; channel filtering must not see nil.
	channelBaseName = channelBaseName or ""

	-- Ignore messages that start with configured prefixes (e.g. addon announcements like "[NWB]")
	local prefixes = self:ParseIgnorePrefixes()
	if #prefixes > 0 and msg then
		local cleanLowerMsg = string.lower(util.StripColorCodes(msg))
		for _, prefix in ipairs(prefixes) do
			if cleanLowerMsg:sub(1, #prefix) == prefix then
				return
			end
		end
	end

	-- LayerSwap appends a route tag with layer ids and coordinates. Strip it before any header or
	-- trigger parsing so its numbers can never be mistaken for a request and a tag placed before
	-- the headers cannot hide them.
	local layerSwapTag
	msg, layerSwapTag = util.ParseLayerSwapRouteTag(msg)

	local bccMetadata
	local bccRequiresCompatibilityHandling = false
	local bccShouldNotifyCompatibility = false
	local requesterZoneID = (compat.isForever and layerSwapTag and layerSwapTag.zoneID) or nil

	if addonTable.flavor == "bcc" then
		local bccBody
		bccMetadata, bccBody = self:ParseLayerRequestHeader(msg)
		if not bccMetadata then
			bccRequiresCompatibilityHandling = true
			local legacyPrefix = msg:match("^<(%w+)> ")
			if legacyPrefix then
				msg = msg:gsub("^<" .. legacyPrefix .. "> ", "")
			end
			bccShouldNotifyCompatibility = string.match(string.lower(msg), "^inv%s+layer%f[%W]") ~= nil
		else
			msg = bccBody
			bccRequiresCompatibilityHandling = self:IsVersionOlder(bccMetadata.addonVersion, "1.9.5")
			bccShouldNotifyCompatibility = bccRequiresCompatibilityHandling
		end
	else
		-- Forever may prefix the requester's zone before or after the segment prefix. Strip it
		-- before trigger/blacklist matching so its letters never affect either. A zone from the
		-- LayerSwap tag wins over an older-frame header only when the header exists.
		if compat.isForever then
			local headerZoneID
			headerZoneID, msg = stripZoneHeader(msg)
			requesterZoneID = requesterZoneID or headerZoneID
		end

		-- Check if the message has a layer segment prefix. If it does, it should match our layer segment.
		local segmentPrefix
		segmentPrefix, msg = stripSegmentPrefix(msg)

		if compat.isForever and not requesterZoneID then
			local headerZoneID
			headerZoneID, msg = stripZoneHeader(msg)
			requesterZoneID = requesterZoneID or headerZoneID
		end

		if self.db.profile.layerSegments and addonTable.currentLayerSegment and segmentPrefix then
			if segmentPrefix ~= addonTable.currentLayerSegment then
				self:DebugPrint("Message has segment prefix " .. segmentPrefix .. " but we are in segment '" .. addonTable.currentLayerSegment .. "', ignoring")
				return
			end

			self:DebugPrint("Message segment prefix " .. segmentPrefix .. " matches our segment")
		end
	end

	local name_without_realm = removeRealmName(name)
	if name_without_realm == UnitName("player") then
		return
	end

	local lowerMsg = string.lower(msg)

	local triggerMatch = util.FindMatchingTrigger(lowerMsg, self:ParseTriggers())
	if not triggerMatch then
		return
	end

	local blacklistMatch = util.FindMatchingWord(lowerMsg, self:ParseBlacklist())
	if blacklistMatch then
		self:DebugPrint(
			"Matched blacklist: '",
			blacklistMatch,
			"' in message: '",
			msg,
			"' from player '",
			name_without_realm,
			"'"
		)
		return
	end

	local channelFiltering = self.db.profile.channelFiltering
	if channelFiltering ~= "none" then
		local channelMatch = util.FindMatchingChannel(string.lower(channelBaseName), self:ParseFilteredChannels())
		if channelFiltering == "inclusive" and not channelMatch then
			self:DebugPrint(
				"Did not match an included channel. Request came from player: '",
				name,
				"' in channel: '",
				channelBaseName,
				"' but currently only allowing these channels: '",
				self:GetFilteredChannels(),
				"'"
			)
			return
		elseif channelFiltering == "exclusive" and channelMatch then
			self:DebugPrint(
				"Matched excluded request from player: '",
				name,
				"' in excluded channel: '",
				channelBaseName,
				"' from list of excluded channels: '",
				self:GetFilteredChannels(),
				"'"
			)
			return
		end
	end

	if addonTable.flavor == "bcc" then
		if bccRequiresCompatibilityHandling and self.db.profile.layerSegments then
			return
		end

		if bccMetadata and self.db.profile.layerSegments then
			local playerZone = addonTable.currentLayerZone or self:GetLayerZone()
			if playerZone ~= "0" and bccMetadata.scopeID ~= "0" and playerZone ~= bccMetadata.scopeID then
				layering.sendZoneMismatchNoticeOnce(name)
				return
			end
		end
	end

	-- Forever helpers filter by the inviting group's zone, not their own: a raid assistant can
	-- invite for a leader in another zone, and the leader's zone is the one that determines
	-- whether the invite changes the requester's layer. Old requesters carry no header, so
	-- helpers accept them as before.
	if compat.isForever and requesterZoneID and self.db.profile.layerSegments then
		local leaderUnit = util.FindGroupLeaderUnit()
		local targetZoneID = self:GetLayerZoneID("player")
		if leaderUnit then
			targetZoneID = self:GetLayerZoneID(leaderUnit)
		end
		if targetZoneID and requesterZoneID ~= targetZoneID then
			self:DebugPrint(
				"Request is from zone", requesterZoneID, "but the inviting group is in zone", targetZoneID, "ignoring"
			)
			layering.sendZoneMismatchNoticeOnce(name)
			return
		end
		self:DebugPrint("Request zone", requesterZoneID, "matches the inviting group's zone", targetZoneID or "unknown")
	end

	-- If we got this far, we have a valid match.
	self:DebugPrint(
		"Matched trigger: '",
		triggerMatch,
		"' in message: '",
		msg,
		"' from player '",
		name_without_realm,
		"' in channel: '",
		channelBaseName,
		"'"
	)

	-- Check if player has permission to invite (leader for party, leader or assist for raid)
	if not self:CanInviteForLayer() then
		if IsInRaid() and UnitIsGroupAssistant("player") then
			self:DebugPrint("Ignoring request because we are raid assist and turnOffWhileRaidAssist is enabled!")
		else
			self:DebugPrint("Ignoring request because we are not the group leader or raid assist!")
		end
		return
	end

	-- Host safety: a paused host must not count a match or send an invite.
	local hostPauseReason = self:GetHostPauseReason()
	if hostPauseReason then
		self:DebugPrint("Not inviting", name_without_realm, "because the host is paused:", hostPauseReason)
		return
	end

	local currentLayer = AutoLayer:getCurrentLayer()
	local isHighPriorityRequest = (event == "CHAT_MSG_WHISPER")

	if string.find(lowerMsg, "%d+") then -- Uh oh, this player is picky and wants a specific layer!
		local isKnown = util.IsKnownLayer(currentLayer)
		if not isKnown then
			self:DebugPrint(
				"Message requested a specific layer, but we don't know what layer we're in! NWB says: ",
				NWB_CurrentLayer
			)
			return
		end
		local requestedLayers = compat.isForever and util.ParseLayerTokens(lowerMsg) or util.ParseLayers(lowerMsg)
		if next(requestedLayers) == nil then
			self:DebugPrint("Message requested a specific layer, but we couldn't parse the message successfully!")
			return
		end

		local requestIsInverted = util.FindMatchingWord(lowerMsg, self:ParseInvertKeywords())
		local currLayerMatchesRequest
		if compat.isForever then
			currLayerMatchesRequest = util.LayerTokenInList(currentLayer, requestedLayers)
		else
			currLayerMatchesRequest = util.IsNumberInList(currentLayer, requestedLayers)
		end

		if requestIsInverted then
			self:DebugPrint("Message requested any layers except:", table.concat(requestedLayers, ", "))
		else
			self:DebugPrint("Message requested layers:", table.concat(requestedLayers, ", "))
		end

		if
			(requestIsInverted and currLayerMatchesRequest) or (not requestIsInverted and not currLayerMatchesRequest)
		then
			self:DebugPrint("Request not satisfied. We are in layer ", currentLayer)
			return
		end
	end
	--If we got this far, then the message is a valid layer request that we can fulfill.
	layering.runtimeStats.matchedRequests = layering.runtimeStats.matchedRequests + 1

	-- check if we've already invited this player in the last 5 minutes
	if not isHighPriorityRequest then
		AutoLayer:pruneCache()
		for _, cachedPlayer in ipairs(layering.playersInvitedRecently) do
			if cachedPlayer.name == name_without_realm and cachedPlayer.time + 300 > time() then
				self:DebugPrint("Already invited", name, "in the last 5 minutes")
				return
			end
		end
	end

	local max_group_size = 4

	if IsInRaid() then
		max_group_size = 39
	end

	-- used to check if we should invite with or without realm name below
	-- due to the fact that era has mega servers (multiple realms in one server)
	-- where we have to invite with the realm name
	-- since those do not exist on anniversary servers and where HasActiveSeason() is true
	-- we can validate it like this for now.
	-- On Forever there is no season API, so the full name (with realm) is used.
	local isSeasonal = compat.IsSeasonal()
	local shouldNotifyCompatibilityOnInvite = addonTable.flavor == "bcc"
		and bccRequiresCompatibilityHandling
		and bccShouldNotifyCompatibility

	---@diagnostic disable-next-line: undefined-global
	if (GetNumGroupMembers() + #layering.pendingPlayerInvites) <= max_group_size then
		self:DebugPrint("Group has room (", GetNumGroupMembers(), "in group +", #layering.pendingPlayerInvites, "pending invites). Inviting", name_without_realm, "to layer", currentLayer)
		local extraDelay = 0
		if not isHighPriorityRequest and (not self.db.profile.inviteWhisper or not util.IsKnownLayer(currentLayer)) then
			self:DebugPrint(
				"Auto-whisper is turned off or we can't provide a helpful whisper, delaying our invite by 500 miliseconds"
			)
			extraDelay = 0.5
		end
		layering.sendHostInvite({
			self = self,
			name = name,
			nameWithoutRealm = name_without_realm,
			maxGroupSize = max_group_size,
			currentLayer = currentLayer,
			isSeasonal = isSeasonal,
			notifyCompatibility = shouldNotifyCompatibilityOnInvite,
		}, extraDelay)
	else
		self:DebugPrint("Group is already full (", GetNumGroupMembers(), "in group +", #layering.pendingPlayerInvites, "pending invites). Cannot invite", name_without_realm)
	end

	table.insert(layering.recentLayerRequests, { name = name_without_realm, time = time() })
	self:DebugPrint("Added", name_without_realm, "to list of recent layer requests")

	-- Check if group is full
	if self.db.profile.autokick and GetNumGroupMembers() == max_group_size then
		local candidate = self:SelectKickCandidate()
		if candidate then
			self:DebugPrint("Group is full, queueing", candidate, "for manual kick")
			layering.queueKickCandidate(candidate)
		end
		return
	end
end

AutoLayer:RegisterEvent("CHAT_MSG_CHANNEL", "ProcessMessage")
AutoLayer:RegisterEvent("CHAT_MSG_WHISPER", "ProcessMessage")
AutoLayer:RegisterEvent("CHAT_MSG_GUILD", "ProcessMessage")
