local _, addonTable = ...

local compat = addonTable.compat
local util = addonTable.util

local function formatOnOff(value)
	return value and "on" or "off"
end

function AutoLayer:GetCurrentLayerDisplay()
	if compat.isForever then
		local currentLayer = AutoLayer:getCurrentLayer()
		if util.IsKnownLayer(currentLayer) then
			return tostring(currentLayer) .. " (sample)"
		end
		return "unknown"
	end

	if not addonTable.hasNWB then
		return "unknown"
	end

	local currentLayer = AutoLayer:getCurrentLayer()
	if not currentLayer or currentLayer <= 0 then
		return "unknown"
	end

	return tostring(currentLayer)
end

function AutoLayer:GetCurrentSegmentDisplay()
	if not AutoLayer.db.profile.layerSegments then
		return "off"
	end

	if addonTable.flavor == "bcc" then
		local currentZone = addonTable.currentLayerZone or AutoLayer:GetLayerZone()
		if not currentZone or currentZone == "0" then
			return "unknown"
		end
		return AutoLayer:GetLayerZoneName(currentZone)
	end

	local currentSegment = addonTable.currentLayerSegment or AutoLayer:GetLayerSegment()
	if not currentSegment then
		return "unknown"
	end

	return addonTable.layerSegments[currentSegment] or currentSegment
end

local function getInviteAuthorityDisplay()
	if not IsInGroup() and not IsInRaid() then
		return "leader"
	end

	if UnitIsGroupLeader("player") then
		return "leader"
	end

	if IsInRaid() and UnitIsGroupAssistant("player") then
		return "raid assist"
	end

	return "no invite permissions"
end

function AutoLayer:SlashCommandStatus()
	local enabledState = self.db.profile.enabled and "enabled" or "disabled"
	local activeChannel = addonTable.activeLayerChannel or "unavailable"
	local primaryChannel = self:GetPrimaryLayerChannel() or "layer"

	self:Print("Status:")
	self:Print("Version: " .. tostring(addonTable.version))
	self:Print("State: " .. enabledState)
	self:Print("Current layer: " .. self:GetCurrentLayerDisplay())
	local identityLines = self.GetLayerIdentityStatusLines and self:GetLayerIdentityStatusLines()
	if identityLines then
		for _, line in ipairs(identityLines) do
			self:Print(line)
		end
	end
	local directoryLines = self.GetLayerDirectoryStatusLines and self:GetLayerDirectoryStatusLines()
	if directoryLines then
		for _, line in ipairs(directoryLines) do
			self:Print(line)
		end
	end
	self:Print((addonTable.flavor == "bcc" and "Layer zone: " or "Layer segment: ") .. self:GetCurrentSegmentDisplay())
	self:Print("Invite authority: " .. getInviteAuthorityDisplay())
	self:Print("Layer channel: " .. activeChannel)

	if addonTable.activeLayerChannel and addonTable.activeLayerChannel ~= primaryChannel then
		self:Print("Channel mode: fallback from " .. primaryChannel)
	end

	self:Print("Pending invites: " .. self:GetPendingInviteCount())

	if self.GetHostPauseReason then
		local reason = self:GetHostPauseReason()
		self:Print("Host: " .. (reason and ("paused - " .. reason) or "ready"))
	end

	self:Print("Queued requests: " .. #addonTable.send_queue)
	self:Print(
		"Flags: guild only "
			.. formatOnOff(self.db.profile.guildOnly)
			.. ", mute sounds "
			.. formatOnOff(self.db.profile.mutesounds)
	)
	self:Print(
		"Auto-kick: "
			.. formatOnOff(self.db.profile.autokick)
			.. " (one offline/oldest candidate queued when the group is full)"
	)
end

function AutoLayer:SlashCommandStats()
	local stats = self:GetRuntimeStats()

	self:Print("Stats:")
	self:Print("Lifetime layered: " .. self.db.profile.layered)
	self:Print("Session matched requests: " .. stats.matchedRequests)
	self:Print("Session invites sent: " .. stats.invitesSent)
	self:Print("Session joins completed: " .. stats.joinsCompleted)
	self:Print("Session declines: " .. stats.declinesReceived)
	self:Print("Session invite timeouts: " .. stats.inviteTimeouts)
	self:Print("Session auto-kicks: " .. stats.autoKicksExecuted)
end
