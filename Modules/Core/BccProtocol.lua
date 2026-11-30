local _, addonTable = ...
local util = addonTable.util
local CTL = _G.ChatThrottleLib

local addonVersion = addonTable.version
local addonVersionFallback = addonTable.versionFallback

if addonTable.flavor == "bcc" then
	local function parseVersion(version)
		local major, minor, patch = tostring(version or ""):match("^(%d+)%.(%d+)%.(%d+)$")
		if not major then
			return nil
		end
		return tonumber(major), tonumber(minor), tonumber(patch)
	end

	function AutoLayer:GetLayerZone(unitID)
		return tostring(C_Map.GetBestMapForUnit(unitID or "player") or 0)
	end

	function AutoLayer:GetLayerZoneName(scopeID)
		local mapInfo = C_Map.GetMapInfo(tonumber(scopeID))
		if mapInfo and mapInfo.name then
			return mapInfo.name
		end
		return "Unknown zone (" .. tostring(scopeID) .. ")"
	end

	function AutoLayer:CompareLayerZones()
		if not self.db.profile.layerSegments then
			return nil, nil
		end

		if GetNumGroupMembers() == 0 then
			return nil, nil
		end

		local leaderUnit = util.FindGroupLeaderUnit()
		if not leaderUnit then
			return nil, nil
		end

		local playerZone = addonTable.currentLayerZone or self:GetLayerZone("player")
		local leaderZone = self:GetLayerZone(leaderUnit)
		if playerZone == "0" or leaderZone == "0" then
			return nil, nil
		end

		return playerZone, leaderZone
	end

	function AutoLayer:BuildLayerRequestHeader(scopeID)
		local major, minor, patch = parseVersion(addonVersion)
		if not major then
			major, minor, patch = parseVersion(addonVersionFallback)
		end
		return string.format("<AL2V%d_%d_%dZ%s>", major, minor, patch, tostring(scopeID or 0))
	end

	function AutoLayer:ParseLayerRequestHeader(message)
		local protocolVersion, major, minor, patch, scopeID, body = tostring(message or ""):match(
			"^<AL(%d+)V(%d+)_(%d+)_(%d+)Z(%d+)>(.*)$"
		)
		if not protocolVersion or tonumber(protocolVersion) ~= 2 then
			return nil
		end

		local metadata = {
			protocolVersion = tonumber(protocolVersion),
			addonVersion = string.format("%d.%d.%d", tonumber(major), tonumber(minor), tonumber(patch)),
			scopeID = tostring(tonumber(scopeID)),
		}
		local requestBody = body:gsub("^%s+", "")
		return metadata, requestBody
	end

	function AutoLayer:IsVersionOlder(left, right)
		local leftMajor, leftMinor, leftPatch = parseVersion(left)
		local rightMajor, rightMinor, rightPatch = parseVersion(right)
		if not leftMajor then
			return true
		end
		if not rightMajor then
			return false
		end
		if leftMajor ~= rightMajor then
			return leftMajor < rightMajor
		end
		if leftMinor ~= rightMinor then
			return leftMinor < rightMinor
		end
		return leftPatch < rightPatch
	end

	function AutoLayer:SendLayerCompatibilityWhisper(target)
		if target and target ~= "" then
			CTL:SendChatMessage(
				"NORMAL",
				target,
				"[AutoLayer] Please update to AutoLayer 1.9.5 or later to use zone-aware layer invites.",
				"WHISPER",
				nil,
				target
			)
		end
	end
end
