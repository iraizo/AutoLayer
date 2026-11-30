local _, addonTable = ...
local util = addonTable.util

--- Resolves the layer segment for a UiMap by walking up its parent chain.
--- The starting map is checked as well: C_Map.GetBestMapForUnit can return a map that has
--- no parent (a continent/world map while flying, or an instance map), so a lookup that only
--- inspects ancestors misses valid segments and always fails for top-level maps.
---@param mapID number|nil
---@param getMapInfo fun(mapID: number): table|nil C_Map.GetMapInfo
---@param segmentMapIDs table<string, number>
---@param overrides table<number, string>|nil
---@return string|nil segment
function util.ResolveLayerSegment(mapID, getMapInfo, segmentMapIDs, overrides)
	for _ = 1, 32 do
		if not mapID or mapID == 0 then
			return nil
		end
		if overrides and overrides[mapID] then
			return overrides[mapID]
		end
		for segment, segmentMapID in pairs(segmentMapIDs) do
			if mapID == segmentMapID then
				return segment
			end
		end

		local mapInfo = getMapInfo(mapID)
		if not mapInfo then
			return nil
		end
		mapID = mapInfo.parentMapID
	end
	return nil
end

--- Map types that own a UiMap in the layered open world.
--- Enum.UIMapType: Cosmic=0, World=1, Continent=2, Zone=3, Dungeon=4, Micro=5, Orphan=6.
--- Micro, orphan and dungeon maps are not layer-owned (e.g. Ruins of Lordaeron is an orphan row
--- on clients that ship it), so a missing segment there must not be reported as a bug.
---@param mapType number|nil
---@return boolean
function util.IsOpenWorldMapType(mapType)
	return mapType == 1 or mapType == 2 or mapType == 3
end

--- Resolves a UiMap to the zone-level map that owns it by walking up its parent chain, so a
--- town or other micro map inside a zone counts as that zone. Returns nil for maps with no
--- layerable zone above them (continents, the world map, dungeons, orphans) or when the chain
--- cannot be read.
---@param mapID number|nil
---@param getMapInfo fun(mapID: number): table|nil C_Map.GetMapInfo
---@param overrides table<number, number>|nil Known layer zones, mapped to themselves or to a canonical row.
---@return number|nil zoneMapID
function util.ResolveZoneMapID(mapID, getMapInfo, overrides)
	for _ = 1, 32 do
		-- WoW Forever can return secret values, which cannot be compared.
		if (issecretvalue and issecretvalue(mapID)) or type(mapID) ~= "number" or mapID == 0 then
			return nil
		end

		local override = overrides and overrides[mapID]
		if type(override) == "number" and override > 0 then
			return override
		end

		local mapInfo = getMapInfo(mapID)
		if not mapInfo or type(mapInfo.mapType) ~= "number"
			or (issecretvalue and issecretvalue(mapInfo.mapType)) then
			return nil
		end

		if mapInfo.mapType == 3 then
			return mapID
		end
		-- Only micro maps belong to the zone they sit in. Continents, the world map, dungeons and
		-- orphan maps have no layerable zone above them.
		if mapInfo.mapType ~= 5 then
			return nil
		end
		mapID = mapInfo.parentMapID
	end
	return nil
end
