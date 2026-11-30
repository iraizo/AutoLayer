local _, addonTable = ...
local layering = addonTable.layering
local compat = addonTable.compat
local normalizeCharacterName = addonTable.util.NormalizeCharacterName

local nextHostInviteAt = 0

--- Runs fn at least one second after the previous host invite on restricted realms.
---@param fn function
---@param extraDelay number|nil
local function scheduleHostInvite(fn, extraDelay)
	local now = GetTime()
	local startAt = now + (extraDelay or 0)
	if compat.OutgoingAddonChatRestricted() then
		startAt = math.max(startAt, nextHostInviteAt)
		nextHostInviteAt = startAt + 1
	end
	local delay = startAt - now
	if delay > 0 then
		C_Timer.After(delay, fn)
	else
		fn()
	end
end

--- Sends the host invite for an accepted layer request.
---@param ctx table
---@param extraDelay number|nil
local function doInvite(ctx)
	local pauseReason = ctx.self:GetHostPauseReason()
	if pauseReason then
		ctx.self:DebugPrint("Not inviting", ctx.nameWithoutRealm, "because the host is paused:", pauseReason)
		return
	end
	if (GetNumGroupMembers() + #layering.pendingPlayerInvites) > ctx.maxGroupSize then
		ctx.self:DebugPrint("Group is already full. Cannot invite", ctx.nameWithoutRealm)
		return
	end

	local capEligible = ctx.self.db.profile.hostInviteCap and compat.OutgoingAddonChatRestricted() == true
	if capEligible then
		local inviteTimes = ctx.self.db.profile.hostInviteTimes
		if type(inviteTimes) ~= "table" then
			inviteTimes = {}
			ctx.self.db.profile.hostInviteTimes = inviteTimes
		end
		layering.pruneHostInviteTimes(inviteTimes)
		local inFlight = 0
		for _, marker in pairs(layering.autoInviteInFlight) do
			if marker.capEligible then
				inFlight = inFlight + 1
			end
		end
		if #inviteTimes + inFlight >= layering.HOST_INVITE_CAP then
			ctx.self:DebugPrint("Not inviting", ctx.nameWithoutRealm, "because 6 invites were already sent in 10 minutes")
			return
		end
	end

	-- Delivered invites are counted and suppress their system messages later, when the client
	-- confirms ERR_INVITE_PLAYER_S. A failed or offline invite must not consume the cap or hide
	-- messages for five minutes.
	local normalizedGuest = normalizeCharacterName(ctx.name)
	if normalizedGuest ~= "" then
		local guestUntil = time() + layering.HOST_INVITE_GUEST_PRE_TTL
		addonTable.recentlyInvitedGuests[normalizedGuest] = guestUntil
		local marker = { at = layering.serverNow(), capEligible = capEligible, guestUntil = guestUntil }
		layering.autoInviteInFlight[normalizedGuest] = marker
		C_Timer.After(15, function()
			if layering.autoInviteInFlight[normalizedGuest] == marker then
				layering.autoInviteInFlight[normalizedGuest] = nil
				if addonTable.recentlyInvitedGuests[normalizedGuest] == guestUntil then
					addonTable.recentlyInvitedGuests[normalizedGuest] = nil
				end
			end
		end)
	end

	if ctx.notifyCompatibility then
		layering.queueCompatibilityNoticeForInvite(ctx.name)
	end
	if ctx.isSeasonal then
		C_PartyInfo.InviteUnit(ctx.nameWithoutRealm)
	else
		C_PartyInfo.InviteUnit(ctx.name)
	end
end

function layering.sendHostInvite(ctx, extraDelay)
	scheduleHostInvite(function()
		doInvite(ctx)
	end, extraDelay)
end
