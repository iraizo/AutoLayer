local _, addonTable = ...
local util = addonTable.util

--- Chooses how a creature read affects the observed layer sample.
--- GUID component 5 labels the individual creature, not the layer: nearby units on the same layer
--- can report different ids. The first readable creature after a reset is pinned as the sample and
--- later ids are ignored until an event (zone, group, shard) clears it.
---@param opts table
---@return "set-provisional"|"stay"|"wait"
function util.GetLayerIdentityDecision(opts)
	if not opts or not opts.id then
		return "wait"
	end
	if not opts.currentId then
		return "set-provisional"
	end
	if opts.id == opts.currentId then
		return "stay"
	end
	return "wait"
end

--- True when a shard transfer at or after the invite proves the layer moved. A different raw id is
--- not proof: component 5 labels the individual creature and two units on the same layer can report
--- different ids. SharesObservedLayerId spots the same unit before and after a join instead.
---@param sinceAt number|nil
---@param transferAt number|nil
---@return boolean
function util.DidLayerChange(sinceAt, transferAt)
	return type(sinceAt) == "number" and type(transferAt) == "number" and transferAt >= sinceAt
end

--- True when the same creature id appears in both observed-id sets. Raw ids are per-unit samples,
--- so an overlap is evidence both snapshots describe the same environment. No overlap is not
--- evidence of a layer change.
---@param before table|nil
---@param after table|nil
---@return boolean
function util.SharesObservedLayerId(before, after)
	if type(before) ~= "table" or type(after) ~= "table" then
		return false
	end
	local beforeIds, afterIds = before.ids, after.ids
	if type(beforeIds) ~= "table" or type(afterIds) ~= "table" then
		return false
	end
	for id in pairs(afterIds) do
		if beforeIds[id] then
			return true
		end
	end
	return false
end

--- Decides what to do after joining a group on Forever. A group is only considered for
--- the leave fallback when one of its members sent one of the pending layer invites.
---@param opts table
---@return "leave"|"warn"|"retry"|"none"
function util.GetForeverGroupAction(opts)
	if not opts.forever or opts.isLeader or not opts.inviteCorrelated then
		return "none"
	end
	if not opts.playerZone or not opts.leaderZone then
		return "retry"
	end
	if opts.playerZone ~= opts.leaderZone then
		if opts.leaveWrongZone then
			return "leave"
		end
		if opts.warningsEnabled then
			return "warn"
		end
		return "none"
	end
	if opts.warningsEnabled then
		return "warn"
	end
	return "none"
end

--- Finds the group leader unit token for both parties ("partyN") and raids ("raidN").
---@return string|nil
function util.FindGroupLeaderUnit()
	local unitPrefix = IsInRaid() and "raid" or "party"
	for i = 1, GetNumGroupMembers() do
		local unitID = unitPrefix .. i
		if UnitIsGroupLeader(unitID) then
			return unitID
		end
	end
	return nil
end

--- Extracts the raw layer id from a Creature or Vehicle GUID.
--- Standard form: <kind>-0-<server>-<mapID>-<zoneUID>-<npcID>-<spawnUID>.
--- The raw layer is the zoneUID field (component 5). The server field is a backend realm hint:
--- units on the same layer can report different servers, so it must not be folded into the id.
--- Raw ids are ephemeral: a client/server build can renumber them without a layer change.
--- The live Forever client sends the spawn UID in hexadecimal (93B8CB1C46), so that field is
--- matched as %x. Fields stay strings so large identifiers are never rounded; extra trailing
--- fields are ignored.
---@param guid string|nil
---@return string|nil id @zoneUID
---@return string|nil server
---@return string|nil zoneUID
function util.ParseCreatureLayerID(guid)
	if type(guid) ~= "string" then
		return nil
	end
	local kind, server, zoneUID, rest = guid:match("^(%a+)%-0%-(%d+)%-%d+%-(%d+)%-%d+%-%x+(.*)$")
	if kind ~= "Creature" and kind ~= "Vehicle" then
		return nil
	end
	if zoneUID == "0" then
		return nil
	end
	if rest ~= "" and rest:sub(1, 1) ~= "-" then
		return nil
	end
	return zoneUID, server, zoneUID
end
