local _, addonTable = ...

local compat = addonTable.compat

-- Layer identity is only observable on Forever, where creature GUIDs carry the raw layer id in
-- component 5. Era/Anniversary keep the empty status implementation so no frame, events or WoW API
-- reads happen there.
if not compat.isForever then
	function AutoLayer:GetLayerIdentityStatusLines()
		return {}
	end
	function AutoLayer:GetLayerIdentitySnapshot()
		return nil
	end
	function AutoLayer:GetCurrentLayerKey()
		return nil
	end
	function AutoLayer:GetPlayerServerHint()
		return nil
	end
	function AutoLayer:GetLayerIdentityDirectoryContext()
		return nil
	end
	return
end

local util = addonTable.util

local MAX_VOTES = 5
local MAX_SHARD_EVENTS = 20
local ZONE_STALE_SECONDS = 5
local SHARD_STALE_SECONDS = 10
local GROUP_STALE_SECONDS = 2
local JOIN_HORIZON_SECONDS = 300

local state = {
	currentId = nil,
	currentServer = nil,
	confidence = nil,
	votes = {},
	reads = 0,
	source = nil,
	lastReadAt = nil,
	lastShardAt = nil,
	lastZoneAt = nil,
	lastJoinAt = nil,
	staleUntil = 0,
	shardEvents = {},
	shardCount = 0,
	zoneID = nil,
	playerServer = nil,
}
addonTable.layerIdentity = state
addonTable.lastShardTransferAt = nil

local function recordVote(id, server, now, guid)
	local votes = state.votes
	-- One creature can be read through several events (target, mouseover, nameplate); keep one
	-- sample per creature so the recent-id diagnostic never repeats the same unit.
	for _, vote in ipairs(votes) do
		if vote.guid == guid then
			vote.id = id
			vote.server = server
			vote.at = now
			state.reads = state.reads + 1
			return
		end
	end
	votes[#votes + 1] = { id = id, server = server, at = now, guid = guid }
	if #votes > MAX_VOTES then
		table.remove(votes, 1)
	end
	state.reads = state.reads + 1
end

local function debugIdentityChange(previousId, previousServer)
	if previousServer == nil then
		AutoLayer:DebugPrint("Raw layer id:", state.currentId, "(realm hint", state.currentServer .. ")",
			"(" .. (state.confidence or "sample") .. ", source " .. (state.source or "unknown") .. ")")
	else
		AutoLayer:DebugPrint("Raw layer id changed:", previousId, "->", state.currentId,
			"(realm hint", previousServer, "->", state.currentServer .. ")")
	end
end

local clearIdentity

local function readUnit(unit)
	if not unit or not UnitExists(unit) then
		return
	end
	if UnitIsPlayer(unit) then
		return
	end
	local controlled, isControlled = pcall(UnitPlayerControlled, unit)
	if controlled and isControlled then
		return
	end
	local guidOk, guid = pcall(UnitGUID, unit)
	if not guidOk or not guid then
		return
	end
	if not compat.CanAccess(guid) then
		return
	end
	local parse = util and util.ParseCreatureLayerID
	if not parse then
		return
	end
	local id, server = parse(guid)
	if not id or not server then
		return
	end

	-- Forever returns no map for non-player units (GetBestMapForUnit("target") is nil), so the
	-- unit's zone is only a negative check: a readable unit zone that differs from the player's
	-- means the unit is across a border and must not label this zone. A nil unit zone cannot be
	-- verified; the player's zone still qualifies the sample.
	local playerZone = AutoLayer:GetLayerZoneID("player")
	if type(playerZone) ~= "number" then
		return
	end
	local unitZone = AutoLayer:GetLayerZoneID(unit)
	if type(unitZone) == "number" and unitZone ~= playerZone then
		return
	end

	local now = GetTime()
	if now < state.staleUntil then
		return
	end

	-- The zone changed while a sample was held, so the old token no longer describes the player's
	-- layer. Re-read the sample under the new zone.
	if state.currentId and state.zoneID ~= playerZone then
		clearIdentity()
	end

	recordVote(id, server, now, guid)

	local decision = util.GetLayerIdentityDecision({
		currentId = state.currentId,
		id = id,
	})
	if decision == "set-provisional" then
		local previousId, previousServer = state.currentId, state.currentServer
		state.currentId = id
		state.currentServer = server
		state.confidence = "sample"
		state.source = unit
		state.zoneID = playerZone
		state.lastReadAt = now
		debugIdentityChange(previousId, previousServer)
	elseif decision == "stay" then
		state.source = unit
		state.lastReadAt = now
	end
end

local function recordShardEvent(kind, now)
	local event = { kind = kind, at = now }
	if state.lastJoinAt and now - state.lastJoinAt <= JOIN_HORIZON_SECONDS then
		event.sinceJoin = now - state.lastJoinAt
	end
	local events = state.shardEvents
	events[#events + 1] = event
	if #events > MAX_SHARD_EVENTS then
		table.remove(events, 1)
	end
	return event
end

clearIdentity = function()
	state.currentId = nil
	state.currentServer = nil
	state.confidence = nil
	state.zoneID = nil
	state.votes = {}
end

-- A reset can happen while the player keeps the same target, so no unit event fires afterwards.
-- Re-read the visible units once the stale window has passed so the new identity is established
-- without requiring the player to re-target anything.
local function scheduleSettleReads(staleSeconds)
	if not (C_Timer and C_Timer.After) then
		return
	end
	local function readVisibleUnits()
		readUnit("target")
		readUnit("mouseover")
	end
	local delay = staleSeconds + 0.5
	C_Timer.After(delay, readVisibleUnits)
	C_Timer.After(delay + 1.5, readVisibleUnits)
end

-- Group membership changes can move a Forever character to another layer (and leaving a helper can
-- move it back) without a shard event. Drop the old identity so the next accepted read describes
-- the new group environment.
local function resetIdentityForGroupChange(now)
	clearIdentity()
	state.staleUntil = now + GROUP_STALE_SECONDS
	scheduleSettleReads(GROUP_STALE_SECONDS)
	AutoLayer:DebugPrint("Group membership changed; raw layer id reset")
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_TARGET_CHANGED")
frame:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
frame:RegisterEvent("NAME_PLATE_UNIT_ADDED")
frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
frame:RegisterEvent("SHARD_TRANSFER_IMMINENT")
frame:RegisterEvent("SHARD_TRANSFER")
frame:RegisterEvent("GROUP_JOINED")
frame:RegisterEvent("GROUP_LEFT")

frame:SetScript("OnEvent", function(_, event, ...)
	if event == "PLAYER_TARGET_CHANGED" then
		readUnit("target")
	elseif event == "UPDATE_MOUSEOVER_UNIT" then
		readUnit("mouseover")
	elseif event == "NAME_PLATE_UNIT_ADDED" then
		readUnit((...))
	elseif event == "ZONE_CHANGED_NEW_AREA" then
		local now = GetTime()
		state.lastZoneAt = now
		clearIdentity()
		state.staleUntil = now + ZONE_STALE_SECONDS
		scheduleSettleReads(ZONE_STALE_SECONDS)
	elseif event == "SHARD_TRANSFER_IMMINENT" then
		local now = GetTime()
		recordShardEvent("imminent", now)
		AutoLayer:DebugPrint("Shard transfer imminent")
	elseif event == "SHARD_TRANSFER" then
		local now = GetTime()
		addonTable.lastShardTransferAt = now
		recordShardEvent("transfer", now)
		state.lastShardAt = now
		state.shardCount = state.shardCount + 1
		clearIdentity()
		state.staleUntil = now + SHARD_STALE_SECONDS
		scheduleSettleReads(SHARD_STALE_SECONDS)
		AutoLayer:DebugPrint("Shard transfer detected; layer identity reset")
	elseif event == "GROUP_JOINED" then
		local now = GetTime()
		state.lastJoinAt = now
		resetIdentityForGroupChange(now)
	elseif event == "GROUP_LEFT" then
		resetIdentityForGroupChange(GetTime())
	end
end)

-- Compresses the sample window into "id xN" groups so a status dump shows whether the creatures
-- being read share an id or every unit reports its own.
local function recentVoteSummary()
	if type(state.votes) ~= "table" then
		return "none"
	end
	local counts, order = {}, {}
	for _, vote in ipairs(state.votes) do
		if type(vote) == "table" and vote.id then
			local id = tostring(vote.id)
			if not counts[id] then
				counts[id] = 0
				order[#order + 1] = id
			end
			counts[id] = counts[id] + 1
		end
	end
	if #order == 0 then
		return "none"
	end
	local parts = {}
	for _, id in ipairs(order) do
		parts[#parts + 1] = id .. " x" .. counts[id]
	end
	return table.concat(parts, ", ")
end

--- The raw layer sample of the player's current zone, or nil when no valid sample is held.
---@return string|nil
function AutoLayer:GetCurrentLayerKey()
	if not state.currentId then
		return nil
	end
	local zoneID = self.GetLayerZoneID and self:GetLayerZoneID("player")
	if not zoneID or state.zoneID ~= zoneID then
		return nil
	end
	return state.currentId
end

--- The player's backend server component, cached once the GUID is readable.
---@return string|nil
function AutoLayer:GetPlayerServerHint()
	if state.playerServer ~= nil then
		return state.playerServer
	end
	local ok, guid = pcall(UnitGUID, "player")
	if not ok or not guid or not compat.CanAccess(guid) then
		return nil
	end
	local server = util.ParsePlayerServer(guid)
	if server then
		state.playerServer = server
	end
	return server
end

--- Everything the directory advertisement needs, or nil without a valid sample for this zone.
---@return table|nil
function AutoLayer:GetLayerIdentityDirectoryContext()
	local key = self:GetCurrentLayerKey()
	if not key then
		return nil
	end
	return {
		key = key,
		zoneID = state.zoneID,
		server = self:GetPlayerServerHint(),
		updatedAt = state.lastReadAt,
	}
end

--- Returns the current raw layer id and when it was last observed. Used to decide whether a group
--- join actually changed the layer.
---@return table|nil
function AutoLayer:GetLayerIdentitySnapshot()
	local ids = {}
	for _, vote in ipairs(state.votes) do
		if type(vote) == "table" and vote.id then
			ids[tostring(vote.id)] = true
		end
	end
	return {
		id = state.currentId,
		server = state.currentServer,
		confidence = state.confidence,
		zoneID = state.zoneID,
		updatedAt = state.lastReadAt,
		ids = ids,
	}
end

function AutoLayer:GetLayerIdentityStatusLines()
	local lines = {}

	if state.currentId and state.currentServer then
		local line = string.format(
			"Layer identity: %s (raw sample, source %s",
			tostring(state.currentId),
			tostring(state.source or "unknown")
		)
		if state.zoneID then
			line = line .. ", zone " .. tostring(state.zoneID)
		end
		lines[#lines + 1] = line .. ")"
	else
		lines[#lines + 1] = "Layer identity: unknown (target or mouseover a creature)"
	end

	lines[#lines + 1] = "Layer reads: " .. tostring(state.reads or 0) .. " this session"
	lines[#lines + 1] = string.format(
		"Recent layer ids (%d distinct units): %s",
		type(state.votes) == "table" and #state.votes or 0,
		recentVoteSummary()
	)

	local shardLine = "Shard transfers: " .. tostring(state.shardCount or 0) .. " this session"
	if type(state.shardEvents) == "table" and #state.shardEvents > 0 then
		local lastEvent = state.shardEvents[#state.shardEvents]
		if type(lastEvent) == "table" and type(lastEvent.at) == "number" then
			shardLine = shardLine .. string.format(" (last event %ds ago", math.max(0, math.floor(GetTime() - lastEvent.at)))
			if type(lastEvent.sinceJoin) == "number" then
				shardLine = shardLine .. string.format(", %ds after last group join", math.max(0, math.floor(lastEvent.sinceJoin)))
			end
			shardLine = shardLine .. ")"
		end
	end
	lines[#lines + 1] = shardLine

	local verdict = addonTable.lastHopVerdict
	if type(verdict) == "table" then
		local at = verdict.at
		if type(at) ~= "number" or time() - at > JOIN_HORIZON_SECONDS then
			addonTable.lastHopVerdict = nil
			verdict = nil
		end
	end
	if type(verdict) == "table" then
		local line = "Last hop: " .. tostring(verdict.inviter or "unknown")
		if verdict.changedLayer then
			line = line .. " changed your layer"
			if verdict.fromIdentity and verdict.toIdentity then
				line = line .. " (" .. tostring(verdict.fromIdentity) .. " -> " .. tostring(verdict.toIdentity) .. ")"
			end
		elseif verdict.sameLayer then
			line = line .. " did not change your layer"
			if verdict.toIdentity then
				line = line .. " (" .. tostring(verdict.toIdentity) .. ")"
			end
		else
			line = line .. " left the layer unchanged or unobservable"
		end
		lines[#lines + 1] = line
	end

	return lines
end
