local _, addonTable = ...
local util = addonTable.util
local compat = addonTable.compat

--- Detects NovaWorldBuffs. NWB <= 3.41 registers itself with AceAddon, while NWB 3.48 keeps
--- its addon table local and only publishes NWB_CurrentLayer, NWB_CurrentLayerZoneID and the
--- NWB_LayerUpdated() hook. addonTable.NWB therefore stays nil on modern NWB.
function AutoLayer:addNWBToAddonTable()
	addonTable.NWB = LibStub("AceAddon-3.0"):GetAddon("NovaWorldBuffs", true)
	local loaded = false
	if C_AddOns and C_AddOns.IsAddOnLoaded then
		loaded = C_AddOns.IsAddOnLoaded("NovaWorldBuffs")
	elseif IsAddOnLoaded then
		loaded = IsAddOnLoaded("NovaWorldBuffs")
	end
	addonTable.hasNWB = addonTable.NWB ~= nil or NWB_CurrentLayer ~= nil or loaded == true
end

--- Returns the live NWB layer table. NWB 3.48 does not expose its addon table, but the live
--- table still lives in the NWBdatabase saved variable:
--- NWBdatabase.global[realm][faction].layers.
--- @return table|nil
local function getNWBLayerTable()
	local nwb = addonTable.NWB
	if nwb and nwb.data and type(nwb.data.layers) == "table" then
		return nwb.data.layers
	end

	return util.GetNWBLayerTable(_G.NWBdatabase, GetRealmName(), UnitFactionGroup("player"))
end

--- Lists the layer numbers NovaWorldBuffs currently tracks for the player's world, or the raw
--- layer samples the peer directory advertises on Forever.
--- @return table<number|string>
function AutoLayer:GetAvailableLayers()
	if compat.isForever then
		return self.GetLayerDirectoryLayerKeys and self:GetLayerDirectoryLayerKeys() or {}
	end

	if not addonTable.hasNWB then
		return {}
	end

	local layers = getNWBLayerTable()
	if not layers then
		return {}
	end

	local segment = addonTable.currentLayerSegment or AutoLayer:GetLayerSegment()
	local storageID = util.GetNWBStorageID(layers, tonumber(NWB_CurrentLayerZoneID), segment)
	return util.GetNWBLayerNumbers(layers, storageID)
end

--- Finds the current layer from NovaWorldBuffs, or the raw layer sample on Forever.
--- @return number|string|nil layer The current layer number or raw token, nil when unknown.
function AutoLayer:getCurrentLayer()
	if compat.isForever then
		return self.GetCurrentLayerKey and self:GetCurrentLayerKey() or nil
	end

	if not addonTable.hasNWB then
		return
	end -- No NWB, nothing to do here

	local currentLayer = tonumber(NWB_CurrentLayer)
	if not currentLayer or currentLayer <= 0 then
		return 0
	end
	return currentLayer
end
