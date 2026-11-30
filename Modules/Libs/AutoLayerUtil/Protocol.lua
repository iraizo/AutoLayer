local _, addonTable = ...
local util = addonTable.util

-- Forever zone header: <ALZ + four base-26 letters>. Letters only, so older AutoLayer
-- versions that do not know the header strip it as an unknown chat prefix instead of
-- reading its digits as layer numbers. The addon version stays out of the header: helpers
-- without header support simply keep their previous behaviour.
local ZONE_HEADER_PREFIX = "ALZ"
local ZONE_HEADER_LENGTH = 4
local ZONE_HEADER_BASE = 26
local ZONE_HEADER_MAX = ZONE_HEADER_BASE ^ ZONE_HEADER_LENGTH - 1

---@param zoneID number|nil
---@return string|nil token
function util.EncodeZoneID(zoneID)
	if type(zoneID) ~= "number" or zoneID ~= math.floor(zoneID) or zoneID < 1 or zoneID > ZONE_HEADER_MAX then
		return nil
	end

	local chars = {}
	for i = ZONE_HEADER_LENGTH, 1, -1 do
		local remainder = zoneID % ZONE_HEADER_BASE
		chars[i] = string.char(65 + remainder)
		zoneID = (zoneID - remainder) / ZONE_HEADER_BASE
	end
	return table.concat(chars)
end

---@param token string|nil
---@return number|nil zoneID
function util.DecodeZoneID(token)
	if type(token) ~= "string" or #token ~= ZONE_HEADER_LENGTH or token:find("[^A-Z]") then
		return nil
	end

	local zoneID = 0
	for i = 1, ZONE_HEADER_LENGTH do
		zoneID = zoneID * ZONE_HEADER_BASE + (string.byte(token, i) - 65)
	end
	if zoneID < 1 then
		return nil
	end
	return zoneID
end

---@param zoneID number|nil
---@return string|nil header including its trailing space
function util.BuildZoneHeader(zoneID)
	local token = util.EncodeZoneID(zoneID)
	if not token then
		return nil
	end
	return "<" .. ZONE_HEADER_PREFIX .. token .. "> "
end

--- Removes a leading Forever zone header. Returns nil when the message has no valid header.
---@param message string|nil
---@return number|nil zoneID
---@return string|nil body
function util.ParseZoneHeader(message)
	local token, body = tostring(message or ""):match("^<" .. ZONE_HEADER_PREFIX .. "([A-Z]+)>%s+(.*)$")
	if not token then
		return nil
	end
	local zoneID = util.DecodeZoneID(token)
	if not zoneID then
		return nil
	end
	return zoneID, body
end

--- Removes the first LayerSwap route tag ("<LS ...>") and returns the zone id it carries.
--- Only the zone is consumed by AutoLayer; the rest of the tag is stripped so its layer ids and
--- coordinates can never be matched as a request. Only whitespace around the removed tag is
--- collapsed; the rest of the message is kept.
---@param message string|nil
---@return string|nil body
---@return table|nil metadata
function util.ParseLayerSwapRouteTag(message)
	if type(message) ~= "string" then
		return message, nil
	end
	local prefix, inner, suffix = message:match("^(.-)<LS([^<>]*)>(.*)$")
	if not inner then
		return message, nil
	end

	local zoneText = inner:match("^%s*(%d+)%s") or inner:match("^%s*(%d+)$")
	local zoneID = zoneText and tonumber(zoneText)
	if zoneID and zoneID < 1 then
		zoneID = nil
	end

	local left = prefix:gsub("%s+$", "")
	local right = suffix:gsub("^%s+", "")
	local body
	if left ~= "" and right ~= "" and (prefix:find("%s$") or suffix:find("^%s")) then
		body = left .. " " .. right
	else
		body = left .. right
	end

	return body, { zoneID = zoneID }
end
