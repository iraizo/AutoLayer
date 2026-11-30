local _, addonTable = ...
local util = addonTable.util

-- A whisper is capped at 255 characters; the "[AutoLayer] " prefix takes 12 of them.
util.MAX_WHISPER_TEMPLATE_LENGTH = 243

local PATTERN_MAGIC = "([%^%$%(%)%%%.%[%]%*%+%-%?])"

--- Escapes Lua pattern magic characters so arbitrary user text can be matched literally.
---@param text string
---@return string
function util.EscapePattern(text)
	return (text:gsub(PATTERN_MAGIC, "%%%1"))
end

--- Anchored pattern for a WoW global string such as ERR_BAD_PLAYER_NAME_S ("Cannot find player '%s'."),
--- with the first "%s" captured as "(.+)". The rest of the string is matched literally.
---@param globalString string
---@return string
function util.MessagePattern(globalString)
	return "^" .. (util.EscapePattern(globalString):gsub("%%%%s", "(.+)", 1)) .. "$"
end

--- Trims leading and trailing whitespace.
---@param text string
---@return string
function util.Trim(text)
	return (text:match("^%s*(.-)%s*$"))
end

--- Splits a comma separated setting into trimmed, non-empty entries.
---@param raw string|nil
---@return table<string>
function util.SplitConfigList(raw)
	local entries = {}
	for entry in string.gmatch(raw or "", "[^,]+") do
		local trimmed = util.Trim(entry)
		if trimmed ~= "" then
			entries[#entries + 1] = trimmed
		end
	end
	return entries
end

--- "Name-Realm" -> "Name" without allocating a strsplit table.
---@param name string|nil
---@return string|nil
function util.RemoveRealmName(name)
	return name and name:match("^[^-]+") or name
end

---@param name string|nil
---@return string
function util.NormalizeCharacterName(name)
	return string.lower(util.RemoveRealmName(name or ""))
end

--- Removes chat color codes so addon prefixes like "[NWB]" still match.
---@param msg string|nil
---@return string|nil
function util.StripColorCodes(msg)
	if not msg then
		return msg
	end
	msg = msg:gsub("|c%x%x%x%x%x%x%x%x", "")
	msg = msg:gsub("|r", "")
	return msg
end
--- Fills {layer} and %s placeholders without treating any other "%" as a format specifier.
---@param template string
---@param currentLayer number|string
---@return string
function util.FormatWhisperMessage(template, currentLayer)
	local layerText = tostring(currentLayer)
	template = template:gsub("{layer}", function()
		return layerText
	end)
	template = template:gsub("%%s", function()
		return layerText
	end)
	return template
end

---@param template string
---@return true|string @True when valid, otherwise the error message AceConfig shows.
function util.CheckWhisperTemplateLength(template)
	local length = #util.FormatWhisperMessage(template, "99")
	if length > util.MAX_WHISPER_TEMPLATE_LENGTH then
		return "Value is too long. Maximum length is " .. util.MAX_WHISPER_TEMPLATE_LENGTH .. " characters."
	end
	return true
end
