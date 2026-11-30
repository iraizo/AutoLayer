local _, addonTable = ...
local util = addonTable.util

--- Raw layer tokens and the peer layer directory. Everything here is a pure function over plain
--- values and tables, so the chat protocol and the hopper filtering can be tested without a client.

--- Component 5 is a zoneUID field, so a token never exceeds its decimal width.
util.LAYER_TOKEN_MAX_DIGITS = 12
--- A single request can name at most this many raw tokens.
util.LAYER_TOKEN_LIMIT = 20
--- A peer advertisement stays valid for this many seconds.
util.LAYER_DIRECTORY_TTL = 75
util.LAYER_DIRECTORY_MAX_ENTRIES = 100
--- Same maximum as the <ALZ...> zone header.
util.LAYER_DIRECTORY_ZONE_MAX = 456975

---@param value any
---@return boolean
local function isDigits(value)
	return type(value) == "string" and value ~= "" and value:match("^%d+$") ~= nil
end

--- A server component is only usable as a filter when it is present and not the unknown marker.
---@param value string|number|nil
---@return string|nil
local function knownServer(value)
	if value == nil then
		return nil
	end
	local text = tostring(value)
	if text == "" or text == "0" then
		return nil
	end
	return text
end

--- Returns the backend server component of a player GUID ("Player-<serverID>-<uid>").
--- Players keep their unobfuscated GUID on Forever, unlike creatures.
---@param guid string|nil
---@return string|nil
function util.ParsePlayerServer(guid)
	if type(guid) ~= "string" then
		return nil
	end
	return guid:match("^Player%-(%d+)%-")
end

--- Sorts raw layer tokens ascending by numeric value, in place. Numeric values come first so a
--- mixed list never compares a number with a string. Non-numeric values sort as strings.
---@param layers table
---@return table
function util.SortLayerKeys(layers)
	if type(layers) ~= "table" then
		return layers
	end
	table.sort(layers, function(a, b)
		local numericA, numericB = tonumber(a), tonumber(b)
		if numericA and numericB then
			return numericA < numericB
		end
		if numericA then
			return true
		end
		if numericB then
			return false
		end
		return tostring(a) < tostring(b)
	end)
	return layers
end

--- True when the value can name a layer: a positive number or a positive decimal string.
---@param layer any
---@return boolean
function util.IsKnownLayer(layer)
	local kind = type(layer)
	if kind == "number" then
		return layer > 0
	end
	if kind == "string" and layer:match("^%d+$") then
		return (tonumber(layer) or 0) > 0
	end
	return false
end

--- Compares two layer names. NWB reports numbers and Forever reports decimal strings, so "3" and
--- the number 3 are the same layer; raw tokens only match their exact decimal spelling.
---@param a any
---@param b any
---@return boolean
function util.SameLayerToken(a, b)
	if not util.IsKnownLayer(a) or not util.IsKnownLayer(b) then
		return false
	end
	return tostring(a) == tostring(b)
end

---@param layer any
---@param list table|nil
---@return boolean
function util.LayerTokenInList(layer, list)
	if type(list) ~= "table" then
		return false
	end
	for _, candidate in ipairs(list) do
		if util.SameLayerToken(layer, candidate) then
			return true
		end
	end
	return false
end

--- Two known servers that differ mean the peers are on different backends, so their raw samples
--- describe different worlds. Unknown servers can never conflict.
---@param a string|number|nil
---@param b string|number|nil
---@return boolean
function util.LayerServerConflicts(a, b)
	local left, right = knownServer(a), knownServer(b)
	return left ~= nil and right ~= nil and left ~= right
end

--- A decimal run is a layer token when it is short enough and not zero. Zero is rejected through
--- its numeric value so "0", "00" and "000" all fall out.
---@param message string|nil
---@return table<string>
function util.ParseLayerTokens(message)
	local text = tostring(message or "")
	local seen, tokens = {}, {}
	for token in text:gmatch("%d+") do
		if #token <= util.LAYER_TOKEN_MAX_DIGITS and (tonumber(token) or 0) > 0 and not seen[token] then
			seen[token] = true
			tokens[#tokens + 1] = token
			if #tokens >= util.LAYER_TOKEN_LIMIT then
				break
			end
		end
	end
	util.SortLayerKeys(tokens)
	return tokens
end

--- Builds the directory advertisement. Returns nil for anything that would not parse back.
---@param zoneID number|nil
---@param server string|nil
---@param layerKey string|nil
---@param canInvite boolean|nil
---@return string|nil
function util.BuildLayerDirectoryMessage(zoneID, server, layerKey, canInvite)
	if type(zoneID) ~= "number" or zoneID % 1 ~= 0 then
		return nil
	end
	if zoneID < 1 or zoneID > util.LAYER_DIRECTORY_ZONE_MAX then
		return nil
	end
	if server ~= nil and (not isDigits(server) or #server > util.LAYER_TOKEN_MAX_DIGITS) then
		return nil
	end
	if not isDigits(layerKey) or #layerKey > util.LAYER_TOKEN_MAX_DIGITS or (tonumber(layerKey) or 0) <= 0 then
		return nil
	end
	return "ALID1|" .. zoneID .. "|" .. (server or "0") .. "|" .. layerKey .. "|" .. (canInvite and "1" or "0")
end

--- Parses an advertisement. The full match keeps ALID1 chatter in other channels from ever being
--- confused with a request.
---@param message string|nil
---@return table|nil
function util.ParseLayerDirectoryMessage(message)
	if type(message) ~= "string" then
		return nil
	end
	local zone, server, key, invite = message:match("^ALID1|(%d+)|(%d+)|(%d+)|([01])$")
	if not zone then
		return nil
	end
	local zoneID = tonumber(zone)
	if not zoneID or zoneID % 1 ~= 0 or zoneID < 1 or zoneID > util.LAYER_DIRECTORY_ZONE_MAX then
		return nil
	end
	if #server > util.LAYER_TOKEN_MAX_DIGITS then
		return nil
	end
	if #key > util.LAYER_TOKEN_MAX_DIGITS or (tonumber(key) or 0) <= 0 then
		return nil
	end
	return {
		zoneID = zoneID,
		server = server,
		layerKey = key,
		canInvite = invite == "1",
	}
end

--- Stores one peer advertisement keyed by the full sender string. When the directory exceeds its
--- cap, the entry with the oldest numeric timestamp is dropped first, so nil timestamps fall out
--- before any observed entry.
---@param entries table
---@param sender string
---@param entry table
---@param maxEntries number|nil
---@return table|nil
function util.MergeLayerDirectoryEntry(entries, sender, entry, maxEntries)
	if type(entries) ~= "table" or type(sender) ~= "string" or type(entry) ~= "table" then
		return nil
	end

	entries[sender] = entry

	local limit = tonumber(maxEntries)
	if not limit then
		limit = util.LAYER_DIRECTORY_MAX_ENTRIES
	end

	local count = 0
	for _ in pairs(entries) do
		count = count + 1
	end

	while count > limit do
		local oldestSender, oldestSeen
		for candidateSender, candidate in pairs(entries) do
			local seen = type(candidate) == "table" and candidate.lastSeen or nil
			if type(seen) ~= "number" then
				seen = -math.huge
			end
			if oldestSender == nil or seen < oldestSeen then
				oldestSender, oldestSeen = candidateSender, seen
			end
		end
		if oldestSender == nil then
			break
		end
		entries[oldestSender] = nil
		count = count - 1
	end

	return entry
end

--- Drops entries without a numeric timestamp and entries older than the TTL.
---@param entries table
---@param now number|nil
---@param ttl number|nil
---@return number removed
function util.PruneLayerDirectory(entries, now, ttl)
	if type(entries) ~= "table" then
		return 0
	end
	now = tonumber(now) or 0
	ttl = tonumber(ttl) or util.LAYER_DIRECTORY_TTL
	local cutoff = now - ttl
	local removed = 0
	for sender, entry in pairs(entries) do
		local seen = type(entry) == "table" and entry.lastSeen or nil
		if type(seen) ~= "number" or seen < cutoff then
			entries[sender] = nil
			removed = removed + 1
		end
	end
	return removed
end

--- Collects the layer keys advertised for one zone. The local sample is always included, even
--- with no peer entries, and peer entries are filtered by freshness, zone, invite capability and
--- server hint.
---@param entries table|nil
---@param opts table
---@return table<string>
function util.CollectLayerKeys(entries, opts)
	opts = opts or {}
	local hostOnly = opts.hostOnly
	if hostOnly == nil then
		hostOnly = true
	end
	local now = tonumber(opts.now) or 0
	local ttl = tonumber(opts.ttl) or util.LAYER_DIRECTORY_TTL
	local cutoff = now - ttl
	local ownServer = opts.server

	local keys, seen = {}, {}
	local function add(layer)
		if not util.IsKnownLayer(layer) then
			return
		end
		local key = tostring(layer)
		if seen[key] then
			return
		end
		seen[key] = true
		keys[#keys + 1] = key
	end

	add(opts.ownKey)

	if type(entries) == "table" then
		for _, entry in pairs(entries) do
			if type(entry) == "table" then
				local fresh = type(entry.lastSeen) == "number" and entry.lastSeen >= cutoff
				if
					fresh
					and (not hostOnly or entry.canInvite)
					and entry.zoneID == opts.zoneID
					and not util.LayerServerConflicts(ownServer, entry.server)
				then
					add(entry.layerKey)
				end
			end
		end
	end

	util.SortLayerKeys(keys)
	return keys
end
