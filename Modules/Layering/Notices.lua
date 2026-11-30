local _, addonTable = ...
local layering = addonTable.layering
local CTL = _G.ChatThrottleLib
local normalizeCharacterName = addonTable.util.NormalizeCharacterName

local compatibilityNoticeExpiry = {}
local pendingCompatibilityNotices = {}
local nextCompatibilityNoticeToken = 0
local zoneMismatchNoticeExpiry = {}

local function queueCompatibilityNoticeForInvite(target)
	local normalized = normalizeCharacterName(target)
	if normalized ~= "" then
		nextCompatibilityNoticeToken = nextCompatibilityNoticeToken + 1
		local token = nextCompatibilityNoticeToken
		pendingCompatibilityNotices[normalized] = token
		C_Timer.After(180, function()
			if pendingCompatibilityNotices[normalized] == token then
				pendingCompatibilityNotices[normalized] = nil
			end
		end)
	end
end

local function sendCompatibilityNoticeOnce(target)
	local normalized = normalizeCharacterName(target)
	if normalized == "" then
		return
	end

	local currentTime = time()
	if not compatibilityNoticeExpiry[normalized] or compatibilityNoticeExpiry[normalized] <= currentTime then
		compatibilityNoticeExpiry[normalized] = currentTime + 300
		AutoLayer:SendLayerCompatibilityWhisper(target)
	end
end

--- Consumes the pending compatibility notice for the given character, if one was queued for
--- their invite, and delivers it through sendCompatibilityNoticeOnce (which applies its own
--- throttle). Shared by accepted party (ERR_JOINED_GROUP_S) and raid (ERR_RAID_MEMBER_ADDED_S)
--- joins so the notice is delivered when either invite type is accepted.
--- @param characterName string The character name as it appeared in the join system message.
local function deliverPendingCompatibilityNotice(characterName)
	local normalizedPlayerName = normalizeCharacterName(characterName)
	local compatibilityNoticeToken = pendingCompatibilityNotices[normalizedPlayerName]
	pendingCompatibilityNotices[normalizedPlayerName] = nil
	if compatibilityNoticeToken then
		sendCompatibilityNoticeOnce(characterName)
	end
end

local function sendZoneMismatchNoticeOnce(target)
	if not AutoLayer.db.profile.zoneMismatchWhisper then
		return
	end

	local normalized = normalizeCharacterName(target)

	if normalized == "" then
		return
	end

	local currentTime = time()
	if not zoneMismatchNoticeExpiry[normalized] or zoneMismatchNoticeExpiry[normalized] <= currentTime then
		zoneMismatchNoticeExpiry[normalized] = currentTime + 300
		CTL:SendChatMessage(
			"NORMAL",
			target,
			"[AutoLayer] Layer invites only work within the same zone; no invite was sent.",
			"WHISPER",
			nil,
			target
		)
	end
end

--- Cancels a queued compatibility notice for a character who never joined.
---@param characterName string
local function cancelCompatibilityNotice(characterName)
	pendingCompatibilityNotices[normalizeCharacterName(characterName)] = nil
end

layering.queueCompatibilityNoticeForInvite = queueCompatibilityNoticeForInvite
layering.sendCompatibilityNoticeOnce = sendCompatibilityNoticeOnce
layering.deliverPendingCompatibilityNotice = deliverPendingCompatibilityNotice
layering.cancelCompatibilityNotice = cancelCompatibilityNotice
layering.sendZoneMismatchNoticeOnce = sendZoneMismatchNoticeOnce
