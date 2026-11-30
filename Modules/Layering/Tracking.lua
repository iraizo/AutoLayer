local _, addonTable = ...
local layering = addonTable.layering
local removeRealmName = addonTable.util.RemoveRealmName

function AutoLayer:pruneCache()
	local currentTime = time()
	-- Iterate backwards: table.remove shifts every later entry, so a forward loop skips entries.
	for i = #layering.playersInvitedRecently, 1, -1 do
		local cachedPlayer = layering.playersInvitedRecently[i]
		-- delete players that are over 5 minutes old
		if cachedPlayer.time + 300 < currentTime then
			self:DebugPrint("Removing", cachedPlayer.name, "from players invited recently")
			table.remove(layering.playersInvitedRecently, i)
		end
	end
	for i = #layering.recentLayerRequests, 1, -1 do
		local cachedPlayer = layering.recentLayerRequests[i]
		-- delete players that are over 1 minute old
		if cachedPlayer.time + 60 < currentTime then
			self:DebugPrint("Removing", cachedPlayer.name, "from recent layer requests")
			table.remove(layering.recentLayerRequests, i)
		end
	end
	for i = #layering.pendingPlayerInvites, 1, -1 do
		local cachedPlayer = layering.pendingPlayerInvites[i]
		-- delete pending invites for players that are over 3 minutes old
		-- The per-invite timer counts the timeout, so it is not counted again here.
		if cachedPlayer.time + 180 < currentTime then
			self:DebugPrint("Removing", cachedPlayer.name, "from pending player invites")
			table.remove(layering.pendingPlayerInvites, i)
		end
	end
	local recentlyInvitedGuests = addonTable.recentlyInvitedGuests
	if recentlyInvitedGuests then
		for guestName, expiresAt in pairs(recentlyInvitedGuests) do
			if type(expiresAt) ~= "number" or expiresAt <= currentTime then
				recentlyInvitedGuests[guestName] = nil
			end
		end
	end
end

-- Whether AutoLayer invited this player for a layer in the last minute.
-- pruneCache only runs on the next request, so the age is checked here too.
function AutoLayer:IsRecentLayerRequest(name)
	local playerNameWithoutRealm = removeRealmName(name)
	local now = time()
	for _, entry in ipairs(layering.recentLayerRequests) do
		if entry.name == playerNameWithoutRealm and entry.time + 60 >= now then
			return true
		end
	end
	return false
end

function AutoLayer:GetRuntimeStats()
	return layering.runtimeStats
end

function AutoLayer:GetPendingInviteCount()
	return #layering.pendingPlayerInvites
end
