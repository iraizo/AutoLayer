local _, addonTable = ...
local compat = addonTable.compat
local util = addonTable.util

addonTable.layerSegments = {
	["AZ"] = "Azeroth",
	["OL"] = "Outland",
}

-- Zone names can be localized in the game client, so sometimes we need to match against their mapID instead of name
addonTable.layerSegmentMapIDs = {
	["AZ"] = 947,
	["OL"] = 1945,
}

-- Some zones are not in the same layer segment as the rest of their continent (e.g. they are technically in Azeroth, but part of the Outland layer segment).
-- Since the regular checks won't work for them, we need to override them to ensure players in those zones get invited correctly.
addonTable.layerSegmentOverrides = {
	[1941] = "OL", -- Eversong Woods, Eastern Kingdoms
	[1942] = "OL", -- Ghostlands, Eastern Kingdoms
	[1943] = "OL", -- Azuremyst Isle, Kalimdor
	[1947] = "OL", -- The Exodar, Kalimdor
	[1950] = "OL", -- Bloodmyst Isle, Kalimdor
	[1954] = "OL", -- Silvermoon City, Eastern Kingdoms
	[1957] = "OL", -- Isle of Quel'Danas, Eastern Kingdoms
}

-- The Undercity courtyard can be its own orphan world-map row (Ruins of Lordaeron). Its chain can
-- stop before Azeroth, and some clients ship the row without the parent map it points at.
addonTable.layerSegmentOverrides[908] = "AZ"

-- Forever's starter islands are separate instance maps directly under Azeroth (947), so players there
-- cannot share a layer with the continents (map IDs from Questie docs/forever-development.md).
if compat.isForever then
	addonTable.layerSegments["ZI"] = "Zephras Isle"
	addonTable.layerSegments["DI"] = "Darkspear Islands"
	addonTable.layerSegmentOverrides[2521] = "ZI"
	addonTable.layerSegmentOverrides[2524] = "DI"
	-- Zephras Isle also has a second, parentless world-map row for the same zone.
	addonTable.layerSegmentOverrides[2665] = "ZI"

	-- Some Forever layer zones are not type-3 UiMap rows (the starter islands are separate
	-- instance maps) and Zephras has two rows for one zone. ResolveZoneMapID uses this table so
	-- same-zone checks treat them as zones and fold the duplicate row onto the canonical map.
	addonTable.layerZoneOverrides = {
		[2521] = 2521,
		[2524] = 2524,
		[2665] = 2521,
	}
end
-- Determine in which layer segment the given unitID is. Defaults to the player if no unitID is given.
-- This is necessary for the addon to work correctly in different segments (e.g. Azeroth vs Outland), as layers are specific to them.
---@return string|nil segment
---@return number|nil mapID The best map for the unit, returned even when no segment matched.
function AutoLayer:GetLayerSegment(unitID)
	unitID = unitID or "player"
	self:DebugPrint("Determining layer segment for", unitID, "(", UnitName(unitID), ")")
	local mapID = C_Map.GetBestMapForUnit(unitID)
	if not mapID then return nil end

	local segment = util.ResolveLayerSegment(
		mapID,
		C_Map.GetMapInfo,
		addonTable.layerSegmentMapIDs,
		addonTable.layerSegmentOverrides
	)
	if segment then
		self:DebugPrint(UnitName(unitID), "is in segment:", addonTable.layerSegments[segment] or segment, "( mapID", mapID, ")")
		return segment, mapID
	end

	if unitID == "player" and not IsActiveBattlefieldArena() and not self:IsInMaplessInstance() then
		-- Arenas and instances that lack a UiMap get no segment. Otherwise this is probably a new zone.
		local mapInfo = C_Map.GetMapInfo(mapID)
		self:DebugPrint("Layer segment could not be determined for mapID", mapID, "map name", mapInfo and mapInfo.name or "unknown")
	end

	return nil, mapID
end

-- Determine the zone-level map for a unit. Towns resolve to their zone, and Forever's known
-- starter/duplicate rows resolve through addonTable.layerZoneOverrides.
---@param unitID string|nil
---@return number|nil
function AutoLayer:GetLayerZoneID(unitID)
	return util.ResolveZoneMapID(
		C_Map.GetBestMapForUnit(unitID or "player"),
		C_Map.GetMapInfo,
		addonTable.layerZoneOverrides
	)
end

-- Determine if the party leader is in the same layer segment as the player, if layer segments are enabled.
function AutoLayer:CompareLayerSegments()
	if not self.db.profile.layerSegments then
		return nil, nil -- Layer segments not enabled, so we don't care about the party leader's segment
	end

	if GetNumGroupMembers() == 0 then
		self:DebugPrint("Player is not in a party, so no party leader segment to compare to")
		return nil, nil
	end

	-- Works for parties ("partyN") and raids ("raidN")
	local partyLeaderUnit = util.FindGroupLeaderUnit()
	if not partyLeaderUnit then
		self:DebugPrint("Could not find party leader unitID")
		return nil, nil
	end
	self:DebugPrint("Found party leader unitID:", partyLeaderUnit)

	local playerSegment = addonTable.currentLayerSegment or self:GetLayerSegment("player")
	local leaderSegment = self:GetLayerSegment(partyLeaderUnit)

	if not playerSegment or not leaderSegment then
		self:DebugPrint("Could not determine layer segment for player or party leader, cannot compare segments")
		return nil, nil
	end

	self:DebugPrint("Player segment:", playerSegment, "Leader segment:", leaderSegment)

	return playerSegment, leaderSegment
end
function AutoLayer:IsInMaplessInstance()
	-- Determine if the player is in a "mapless" instance, which is an instance that does not return a mapID
	local maplessInstances = {
		369, -- Deeprun Tram
		449, -- Champions' Hall in Stormwind (Alliance PVP Barracks)
		450, -- Hall of Legends in Orgrimmar (Horde PVP Barracks)
	}

	local _, _, _, _, _, _, _, instanceID = GetInstanceInfo()
	self:DebugPrint("Current instance ID:", instanceID)

	for _, id in ipairs(maplessInstances) do
		if instanceID == id then
			self:DebugPrint("Player is in a mapless instance with ID:", instanceID)
			return true
		end
	end

	return false
end
