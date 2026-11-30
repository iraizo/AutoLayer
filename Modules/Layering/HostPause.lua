local _, addonTable = ...
local layering = addonTable.layering
local compat = addonTable.compat

local hostCombatRestUntil = 0
local campScanAt = 0
local campScanValid = false
local campScanResult
local bagAuraState

--- @return boolean
local function isSecret(value)
	return issecretvalue ~= nil and issecretvalue(value)
end

--- Removes timestamps older than the invite-cap window from the persisted log.
---@param times table<number>
local function pruneHostInviteTimes(times)
	local currentTime = layering.serverNow()
	for i = #times, 1, -1 do
		local invitedAt = times[i]
		if type(invitedAt) ~= "number" or invitedAt + layering.HOST_INVITE_WINDOW < currentTime then
			table.remove(times, i)
		end
	end
end

layering.pruneHostInviteTimes = pruneHostInviteTimes

--- @return string|nil kind "finder", "battleground", or nil when not queued.
local function inGroupFinderOrBGQueue()
	local lfgList = C_LFGList
	if type(lfgList) == "table" and type(lfgList.HasActiveEntryInfo) == "function" then
		local ok, hasEntry = pcall(lfgList.HasActiveEntryInfo)
		if ok and not isSecret(hasEntry) and hasEntry == true then
			return "finder"
		end
	end

	local getLFGMode = GetLFGMode
	if type(getLFGMode) == "function" then
		local categoryCount = NUM_LE_LFG_CATEGORYS
		if type(categoryCount) ~= "number" then
			categoryCount = 3
		end
		for category = 1, categoryCount do
			local ok, mode = pcall(getLFGMode, category)
			if ok and not isSecret(mode) and type(mode) == "string" then
				if mode == "queued" or mode == "listed" or mode == "rolecheck" or mode == "proposal" then
					return "finder"
				end
			end
		end
	end

	local getBattlefieldStatus = GetBattlefieldStatus
	if type(getBattlefieldStatus) == "function" then
		local maxCount
		local getMaxBattlefieldID = GetMaxBattlefieldID
		if type(getMaxBattlefieldID) == "function" then
			local ok, value = pcall(getMaxBattlefieldID)
			if ok and not isSecret(value) and type(value) == "number" then
				maxCount = value
			end
		end
		if not maxCount then
			local maxQueues = MAX_BATTLEFIELD_QUEUES
			if type(maxQueues) == "number" then
				maxCount = maxQueues
			end
		end
		maxCount = maxCount or 3
		for i = 1, maxCount do
			local ok, status = pcall(getBattlefieldStatus, i)
			if ok and not isSecret(status) and type(status) == "string" then
				if status == "queued" or status == "confirm" then
					return "battleground"
				end
			end
		end
	end

	return nil
end

local CAMP_SCAN_INTERVAL = 2
local CAMPFIRE_SPELL_ID = 1229739
local CAMP_BAG_SPELL_ID = 429959
local CAMP_BAG_FRESHNESS = 240

--- Reads a field off an aura table without letting a secret value throw.
local function readAuraField(aura, field)
	return aura[field]
end

--- Scans helpful auras for a Forever campfire or a still-stacking sleeping-bag bonus.
---@return string|nil reason "at a camp", "building a sleeping-bag bonus", or nil.
local function scanCampPauseReason()
	local unitAuras = C_UnitAuras
	local getAuraDataByIndex = unitAuras and unitAuras.GetAuraDataByIndex
	if type(getAuraDataByIndex) ~= "function" then
		return nil
	end

	local now = time()
	local foundCampfire = false
	local bagSeen = false
	local bagReason

	for i = 1, 40 do
		local ok, aura = pcall(getAuraDataByIndex, "player", i, "HELPFUL")
		if not ok or aura == nil then
			break
		end
		if not isSecret(aura) then
			local spellIdOk, spellId = pcall(readAuraField, aura, "spellId")
			if spellIdOk and not isSecret(spellId) then
				if spellId == CAMPFIRE_SPELL_ID then
					foundCampfire = true
				elseif spellId == CAMP_BAG_SPELL_ID then
					bagSeen = true
					local applicationsOk, applications = pcall(readAuraField, aura, "applications")
					local stacks = 1
					if applicationsOk and not isSecret(applications) and type(applications) == "number" then
						stacks = applications
					end
					-- The aura clock survives a reload, so prefer it over the in-memory first-seen
					-- time, which resets on every login and /reload.
					local auraAge
					local expirationOk, expirationTime = pcall(readAuraField, aura, "expirationTime")
					local durationOk, duration = pcall(readAuraField, aura, "duration")
					if
						expirationOk
						and durationOk
						and not isSecret(expirationTime)
						and not isSecret(duration)
						and type(expirationTime) == "number"
						and type(duration) == "number"
						and expirationTime > 0
						and duration > 0
					then
						auraAge = GetTime() - (expirationTime - duration)
					end
					if not bagAuraState then
						bagAuraState = { stacks = stacks, firstSeen = now, stacksChangedAt = now }
					elseif bagAuraState.stacks ~= stacks then
						bagAuraState.stacks = stacks
						bagAuraState.stacksChangedAt = now
					end
					local fresh = now - bagAuraState.stacksChangedAt < CAMP_BAG_FRESHNESS
					if type(auraAge) == "number" then
						fresh = fresh or auraAge < CAMP_BAG_FRESHNESS
					else
						fresh = fresh or now - bagAuraState.firstSeen < CAMP_BAG_FRESHNESS
					end
					if stacks < 3 and fresh then
						bagReason = "building a sleeping-bag bonus"
					end
				end
			end
		end
	end

	if not bagSeen then
		bagAuraState = nil
	end

	if foundCampfire then
		return "at a camp"
	end
	return bagReason
end

--- Cached camp/bag scan so a burst of chat cannot cause repeated aura scans.
local function getCampPauseReason()
	if not compat.isForever then
		return nil
	end
	local now = time()
	if campScanValid and now - campScanAt < CAMP_SCAN_INTERVAL then
		return campScanResult
	end
	campScanValid = true
	campScanAt = now
	campScanResult = scanCampPauseReason()
	return campScanResult
end

--- Pauses that only matter where addon chat is restricted: the host cannot deliver an invite
--- while unavailable, and a layer request may still be waiting in another player's chat box.
---@return string|nil
local function restrictedHostPauseReason()
	local currentTime = time()

	local ownLayerRequestAt = addonTable.ownLayerRequestAt
	if type(ownLayerRequestAt) == "number" and currentTime - ownLayerRequestAt < 300 then
		return "your own layer request is waiting"
	end

	local isInInstance = IsInInstance
	if type(isInInstance) == "function" then
		local ok, inInstance = pcall(isInInstance)
		if ok and not isSecret(inInstance) and inInstance then
			return "in an instance"
		end
	end

	local queueKind = inGroupFinderOrBGQueue()
	if queueKind == "finder" then
		return "in the group finder"
	elseif queueKind == "battleground" then
		return "in a battleground queue"
	end

	local unitOnTaxi = UnitOnTaxi
	if type(unitOnTaxi) == "function" then
		local ok, onTaxi = pcall(unitOnTaxi, "player")
		if ok and not isSecret(onTaxi) and onTaxi then
			return "on a taxi"
		end
	end

	local unitIsDeadOrGhost = UnitIsDeadOrGhost
	if type(unitIsDeadOrGhost) == "function" then
		local ok, deadOrGhost = pcall(unitIsDeadOrGhost, "player")
		if ok and not isSecret(deadOrGhost) and deadOrGhost then
			return "dead or a ghost"
		end
	end

	local inCombatLockdown = InCombatLockdown
	if type(inCombatLockdown) == "function" then
		local ok, lockdown = pcall(inCombatLockdown)
		if ok and not isSecret(lockdown) and lockdown then
			return "in combat"
		end
	end

	local unitAffectingCombat = UnitAffectingCombat
	if type(unitAffectingCombat) == "function" then
		local ok, inCombat = pcall(unitAffectingCombat, "player")
		if ok and not isSecret(inCombat) and inCombat then
			return "in combat"
		end
	end

	local getTime = GetTime
	if type(getTime) == "function" then
		local ok, now = pcall(getTime)
		if ok and not isSecret(now) and type(now) == "number" and now < hostCombatRestUntil then
			return "just after combat"
		end
	end

	return nil
end

--- @param self table
--- @return string|nil
local function computeHostPauseReason(self)
	local profile = self.db and self.db.profile
	local restricted = compat.OutgoingAddonChatRestricted()

	if restricted then
		local reason = restrictedHostPauseReason()
		if reason then
			return reason
		end
	end

	if compat.isForever and profile and profile.pauseAtCamp then
		local campReason = getCampPauseReason()
		if campReason then
			return campReason
		end
	end

	if restricted then
		local getEvictionTimeRemaining = GetEvictionTimeRemaining
		if type(getEvictionTimeRemaining) == "function" then
			local ok, remaining = pcall(getEvictionTimeRemaining)
			if
				ok
				and not isSecret(remaining)
				and type(remaining) == "number"
				and remaining > 0
				and remaining <= 60
			then
				return "world refresh imminent"
			end
		end

		if profile and profile.hostInviteCap then
			local inviteTimes = profile.hostInviteTimes
			if type(inviteTimes) == "table" then
				pruneHostInviteTimes(inviteTimes)
				if #inviteTimes >= layering.HOST_INVITE_CAP then
					return "6 invites in 10 minutes"
				end
			end
		end
	end

	return nil
end

--- Returns a short human-readable reason why hosting is paused, or nil when it is safe.
--- Never prints and never throws.

function AutoLayer:GetHostPauseReason()
	local ok, reason = pcall(computeHostPauseReason, self)
	if ok and type(reason) == "string" then
		return reason
	end
	return nil
end

function AutoLayer:ProcessHostCombatEnd()
	hostCombatRestUntil = GetTime() + 2
end

AutoLayer:RegisterEvent("PLAYER_REGEN_ENABLED", "ProcessHostCombatEnd")
