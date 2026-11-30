local _, addonTable = ...
local util = addonTable.util

local MAX_LAYER = 20

--- Whole word, case insensitive matcher for one trigger.
---@param trigger string
---@return string
function util.TriggerPattern(trigger)
	return "%f[%w]" .. util.EscapePattern(string.lower(trigger)) .. "%f[%W]"
end

--- Anchored channel matcher where "*" is the only wildcard.
---@param channel string
---@return string
function util.ChannelPattern(channel)
	local escaped = util.EscapePattern(string.lower(channel))
	return "^" .. (escaped:gsub("%%%*", ".*")) .. "$"
end

---@param lowerMsg string
---@param triggers table<{word: string, pattern: string}>
---@return string|false @The matching trigger, or false.
function util.FindMatchingTrigger(lowerMsg, triggers)
	for i = 1, #triggers do
		local trigger = triggers[i]
		if string.find(lowerMsg, trigger.pattern) then
			return trigger.word
		end
	end
	return false
end

--- Plain substring match (no Lua patterns) against lowercased entries.
---@param lowerMsg string
---@param words table<{word: string}>
---@return string|false @The matching word, or false.
function util.FindMatchingWord(lowerMsg, words)
	for i = 1, #words do
		local word = words[i].word
		if string.find(lowerMsg, word, 1, true) then
			return word
		end
	end
	return false
end

---@param lowerChannelName string
---@param channels table<{name: string, pattern: string}>
---@return string|nil @The configured channel name, or nil.
function util.FindMatchingChannel(lowerChannelName, channels)
	for i = 1, #channels do
		local channel = channels[i]
		if string.match(lowerChannelName, channel.pattern) then
			return channel.name
		end
	end
	return nil
end

--- Extracts unique, sorted layer numbers from a message, expanding "1-3" ranges.
---@param message string
---@return table<number>
function util.ParseLayers(message)
	local layers = {}

	for num in string.gmatch(message, "%d+") do
		local n = tonumber(num)
		if n and n >= 1 and n <= MAX_LAYER then
			layers[#layers + 1] = n
		end
	end

	-- Expand ranges, e.g. "layer 1-3" is the same as "layer 1,2,3"
	for rangeStart, rangeEnd in string.gmatch(message, "(%d+)%-(%d+)") do
		local startNum = tonumber(rangeStart)
		local endNum = tonumber(rangeEnd)
		-- but what if someone is a freak and says "layer 3-1" instead of "layer 1-3"?
		if startNum > endNum then
			startNum, endNum = endNum, startNum
		end

		-- Skip ranges entirely outside the valid layer range
		if startNum <= MAX_LAYER and endNum >= 1 then
			startNum = math.max(1, math.min(startNum, MAX_LAYER))
			endNum = math.max(1, math.min(endNum, MAX_LAYER))
			for i = startNum, endNum do
				layers[#layers + 1] = i
			end
		end
	end

	table.sort(layers)

	local uniqueLayers = {}
	for i = 1, #layers do
		if layers[i] ~= layers[i - 1] then
			uniqueLayers[#uniqueLayers + 1] = layers[i]
		end
	end

	return uniqueLayers
end
---@param number number
---@param list table<number>
---@return boolean
function util.IsNumberInList(number, list)
	for i = 1, #list do
		if list[i] == number then
			return true
		end
	end
	return false
end
