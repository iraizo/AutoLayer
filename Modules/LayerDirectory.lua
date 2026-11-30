local _, addonTable = ...
local compat = addonTable.compat
local util = addonTable.util

-- Layer directory: Forever has no usable realm layer data, so hosts advertise their raw layer
-- sample (creature GUID component 5) over the layer channel and every client keeps a small
-- in-memory directory of the samples seen for its own zone. Era/Anniversary keep the stubs below
-- and never parse or send ALID1 traffic.

function AutoLayer:StartLayerDirectory() end
function AutoLayer:CanShareLayerSample()
	return false
end
function AutoLayer:BroadcastLayerSample() end
function AutoLayer:ProcessLayerDirectoryMessage()
	return false
end
function AutoLayer:GetLayerDirectoryLayerKeys()
	return {}
end
function AutoLayer:GetLayerDirectoryStatusLines()
	return {}
end

if not compat.isForever then
	return
end

local TICK_SECONDS = 5
local BROADCAST_SECONDS = 30
local RETRY_SECONDS = 5
local SENDER_RATE_LIMIT_SECONDS = 2
local SENDER_MEMORY_SECONDS = 60

local directory = {
	entries = {}, -- [fullSenderString] = { zoneID, server, layerKey, canInvite, lastSeen }
	lastAcceptedAt = {}, -- [fullSenderString] = GetTime()
	nextBroadcastAt = 0,
	ticker = nil,
}
addonTable.layerDirectory = directory

--- Resolves the zone the inviting group is actually in: a raid assistant can invite for a leader
--- in another zone, and only the leader's zone determines the requester's layer.
---@return number|nil
local function invitingGroupZone(self)
	local playerZone = self:GetLayerZoneID("player")
	local targetZone = playerZone
	local leaderUnit = util.FindGroupLeaderUnit()
	if leaderUnit then
		targetZone = self:GetLayerZoneID(leaderUnit)
	end
	if type(playerZone) ~= "number" or type(targetZone) ~= "number" or playerZone ~= targetZone then
		return nil
	end
	return playerZone
end

function AutoLayer:StartLayerDirectory()
	if directory.ticker then
		return
	end
	if not (C_Timer and C_Timer.NewTicker) then
		return
	end

	local function tick()
		local now = GetTime()
		util.PruneLayerDirectory(directory.entries, now, util.LAYER_DIRECTORY_TTL)
		for sender, acceptedAt in pairs(directory.lastAcceptedAt) do
			if type(acceptedAt) ~= "number" or acceptedAt < now - SENDER_MEMORY_SECONDS then
				directory.lastAcceptedAt[sender] = nil
			end
		end
		if now < directory.nextBroadcastAt then
			return
		end
		if not self:CanShareLayerSample() then
			directory.nextBroadcastAt = now + RETRY_SECONDS
			return
		end
		self:BroadcastLayerSample(now)
	end

	directory.ticker = C_Timer.NewTicker(TICK_SECONDS, tick)
end

function AutoLayer:CanShareLayerSample()
	if not (compat.isForever and self.db and self.db.profile.enabled and self.db.profile.shareLayerSample) then
		return false
	end
	if compat.InChatLockdown() or compat.OutgoingAddonChatRestricted() then
		return false
	end
	if self.GetHostPauseReason then
		local reason = self:GetHostPauseReason()
		if reason then
			return false
		end
	end
	if not (self.CanInviteForLayer and self:CanInviteForLayer()) then
		return false
	end
	if not self.GetLayerIdentityDirectoryContext then
		return false
	end
	-- Resolve the context once: building it reads the map API and the player GUID.
	local ctx = self:GetLayerIdentityDirectoryContext()
	if type(ctx) ~= "table" then
		return false
	end
	local groupZone = invitingGroupZone(self)
	if not groupZone or ctx.zoneID ~= groupZone then
		return false
	end
	return true
end

function AutoLayer:BroadcastLayerSample(now)
	now = tonumber(now) or GetTime()
	local ctx = self.GetLayerIdentityDirectoryContext and self:GetLayerIdentityDirectoryContext()
	if type(ctx) ~= "table" then
		directory.nextBroadcastAt = now + RETRY_SECONDS
		return
	end

	local payload = util.BuildLayerDirectoryMessage(ctx.zoneID, ctx.server, ctx.key, true)
	if not payload then
		directory.nextBroadcastAt = now + RETRY_SECONDS
		return
	end

	local channels = self.GetJoinedLayerChannels and self:GetJoinedLayerChannels() or {}
	if #channels == 0 then
		directory.nextBroadcastAt = now + RETRY_SECONDS
		return
	end

	local throttle = _G.ChatThrottleLib
	if not throttle then
		directory.nextBroadcastAt = now + RETRY_SECONDS
		return
	end

	local sent = false
	for _, channelName in ipairs(channels) do
		local slot = GetChannelName and GetChannelName(channelName)
		if type(slot) == "number" and slot > 0 then
			throttle:SendChatMessage("BULK", channelName, payload, "CHANNEL", nil, slot)
			sent = true
		end
	end

	if not sent then
		directory.nextBroadcastAt = now + RETRY_SECONDS
		return
	end

	self:DebugPrint("Broadcasting layer sample", ctx.key, "for zone", ctx.zoneID)
	directory.nextBroadcastAt = now + BROADCAST_SECONDS
end

function AutoLayer:ProcessLayerDirectoryMessage(msg, name, event, channelBaseName)
	if not compat.isForever or event ~= "CHAT_MSG_CHANNEL" then
		return false
	end
	if type(channelBaseName) ~= "string" or channelBaseName:lower():sub(1, 5) ~= "layer" then
		return false
	end

	local parsed = util.ParseLayerDirectoryMessage(msg)
	if not parsed then
		return false
	end

	local sender = tostring(name or "")
	if sender == "" then
		return true
	end
	if util.NormalizeCharacterName(sender) == util.NormalizeCharacterName(UnitName("player")) then
		return true
	end

	local now = GetTime()
	local lastAccepted = directory.lastAcceptedAt[sender]
	if type(lastAccepted) == "number" and now - lastAccepted < SENDER_RATE_LIMIT_SECONDS then
		return true
	end
	directory.lastAcceptedAt[sender] = now

	local entry = {
		zoneID = parsed.zoneID,
		server = parsed.server,
		layerKey = parsed.layerKey,
		canInvite = parsed.canInvite,
		lastSeen = now,
	}
	util.MergeLayerDirectoryEntry(directory.entries, sender, entry, util.LAYER_DIRECTORY_MAX_ENTRIES)
	self:DebugPrint(
		"Layer directory:",
		sender,
		"zone",
		entry.zoneID,
		"server",
		entry.server,
		"sample",
		entry.layerKey,
		entry.canInvite and "host" or "observer"
	)
	return true
end

function AutoLayer:GetLayerDirectoryLayerKeys()
	if not compat.isForever then
		return {}
	end
	local zoneID = self.GetLayerZoneID and self:GetLayerZoneID("player")
	if type(zoneID) ~= "number" then
		return {}
	end

	local ownKey
	local ctx = self.GetLayerIdentityDirectoryContext and self:GetLayerIdentityDirectoryContext()
	if type(ctx) == "table" and ctx.zoneID == zoneID then
		ownKey = ctx.key
	end

	return util.CollectLayerKeys(directory.entries, {
		zoneID = zoneID,
		server = self.GetPlayerServerHint and self:GetPlayerServerHint(),
		ownKey = ownKey,
		now = GetTime(),
		ttl = util.LAYER_DIRECTORY_TTL,
		hostOnly = true,
	})
end

function AutoLayer:GetLayerDirectoryStatusLines()
	if not compat.isForever then
		return {}
	end

	local stateText = "on"
	if not (self.db and self.db.profile.shareLayerSample) then
		stateText = "off"
	elseif compat.OutgoingAddonChatRestricted() then
		stateText = "on (blocked by realm)"
	end

	local count = 0
	local zoneID = self.GetLayerZoneID and self:GetLayerZoneID("player")
	if type(zoneID) == "number" then
		local now = GetTime()
		local ownServer = self.GetPlayerServerHint and self:GetPlayerServerHint()
		for _, entry in pairs(directory.entries) do
			if type(entry) == "table" and entry.canInvite and entry.zoneID == zoneID then
				local fresh = type(entry.lastSeen) == "number" and entry.lastSeen >= now - util.LAYER_DIRECTORY_TTL
				if fresh and not util.LayerServerConflicts(ownServer, entry.server) then
					count = count + 1
				end
			end
		end
	end

	return { string.format("Layer sharing: %s, %d host(s) visible", stateText, count) }
end
