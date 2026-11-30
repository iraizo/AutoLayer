local _, addonTable = ...
local layering = addonTable.layering
local compat = addonTable.compat
local util = addonTable.util
local normalizeCharacterName = util.NormalizeCharacterName

local joinCheckToken = 0

function AutoLayer:ProcessRosterUpdate()
	self:getCurrentLayer()
end

function AutoLayer:ProcessZoneChange()
	if addonTable.flavor == "bcc" then
		addonTable.currentLayerZone = self:GetLayerZone()
		self:DebugPrint("Current layer zone set to:", addonTable.currentLayerZone)
		return
	end

	if self.db.profile.layerSegments then
		local layer_segment, mapID = self:GetLayerSegment()

		if layer_segment then
			addonTable.currentLayerSegment = layer_segment
			self:DebugPrint("Current layer segment set to:", layer_segment)
		else
			addonTable.currentLayerSegment = nil
			-- Layers only exist in the open world. GetBestMapForUnit can briefly return no map
			-- while crossing zones or on a flight path, and instance/micro/orphan maps (e.g. the
			-- Ruins of Lordaeron orphan row) have no layer chain. Only report a real open-world
			-- map that we could not classify; anything else is an expected client state.
			local inInstance = select(2, IsInInstance()) ~= "none"
			local onTaxi = UnitOnTaxi and UnitOnTaxi("player")
			local mapInfo = mapID and C_Map.GetMapInfo(mapID)
			if util.IsOpenWorldMapType(mapInfo and mapInfo.mapType) and not inInstance and not onTaxi and not self:IsInMaplessInstance() then
				self:Print("|cffff0000ERROR:|r Could not determine layer segment for current zone. This is a bug, please consider reporting it at https://github.com/iraizo/AutoLayer/issues ! Include details about which zone you are in.")
			end
		end
	end
end

--- Warns when the party leader's layer segment differs from the player's. Callers delay this by
--- two seconds so the game can update group and zone information after a join.
function AutoLayer:WarnLayerSegmentMismatch()
	local playerSegment, leaderSegment = AutoLayer:CompareLayerSegments()
	if playerSegment ~= leaderSegment then
		self:Print("|cffffff00WARNING:|r You are in " .. (addonTable.layerSegments[playerSegment] or "an unknown segment") ..
					", while the party leader is in " .. (addonTable.layerSegments[leaderSegment] or "an unknown segment") ..
					". You will most likely not layer correctly. You can leave the party and try to layer again.")
	end
end

--- Records every player who invited us while a Forever layer request is pending. Group
--- membership later proves which invite was accepted, including raid-assist invites where the
--- inviter is not the group leader. The event's remaining arguments are client-specific and are
--- not used: PARTY_INVITE_REQUEST arg 6 is allowMultipleRoles, not a shard mark.
---@param _ string Event name supplied by AceEvent
---@param inviterName string|nil
function AutoLayer:ProcessPartyInviteRequest(_, inviterName)
	local pendingLayerHop = addonTable.pendingLayerHop
	if not compat.isForever or not pendingLayerHop or not inviterName then
		return
	end
	if not compat.CanAccess(inviterName) then
		return
	end
	local normalized = normalizeCharacterName(inviterName)
	if normalized == "" then
		return
	end
	pendingLayerHop.inviters = pendingLayerHop.inviters or {}
	pendingLayerHop.inviters[normalized] = true
	-- The transfer can arrive before GROUP_JOINED, so remember when the invite arrived and the
	-- identity before it. That makes the post-join verdict independent of event ordering.
	pendingLayerHop.lastInviteAt = GetTime()
	if not pendingLayerHop.identityAtInvite and self.GetLayerIdentitySnapshot then
		pendingLayerHop.identityAtInvite = self:GetLayerIdentitySnapshot()
	end
end

function AutoLayer:ProcessGroupJoined()
	-- A join means the wait for an answer to the player's own request is over on every flavor.
	addonTable.ownLayerRequestAt = nil
	if addonTable.flavor == "bcc" then
		if not self.db.profile.layerSegments or UnitIsGroupLeader("player") then
			return
		end

		local pendingLayerHop = addonTable.pendingLayerHop
		if pendingLayerHop and pendingLayerHop.sentAt + 300 < time() then
			addonTable.pendingLayerHop = nil
			pendingLayerHop = nil
		end

		if not pendingLayerHop and not self.db.profile.showLayerWarning then
			return
		end

		self:DebugPrint("Group joined, comparing layer zones with leader...")
		C_Timer.After(2, function()
			local activePendingHop = pendingLayerHop and addonTable.pendingLayerHop == pendingLayerHop
			local playerZone, leaderZone = AutoLayer:CompareLayerZones()
			local leaderUnit = util.FindGroupLeaderUnit()

			if activePendingHop and playerZone and leaderZone and playerZone ~= leaderZone then
				compat.LeaveParty()
				addonTable.pendingLayerHop = nil
				if leaderUnit then
					layering.sendCompatibilityNoticeOnce(UnitName(leaderUnit))
				end
				return
			end

			if activePendingHop and playerZone and leaderZone then
				addonTable.pendingLayerHop = nil
				return
			end

			if self.db.profile.showLayerWarning and leaderUnit then
				local currentZone = AutoLayer:GetLayerZone()
				local currentLeaderZone = AutoLayer:GetLayerZone(leaderUnit)
				self:Print("|cffffff00WARNING:|r You are in " .. AutoLayer:GetLayerZoneName(currentZone) ..
					", while the party leader is in " .. AutoLayer:GetLayerZoneName(currentLeaderZone) ..
					". You will most likely not layer correctly. You can leave the party and try to layer again.")
			end
		end)
		return
	end

	-- WoW Forever layers each zone separately, and a group invite cannot move a player to another
	-- layer unless the group leader is in the same zone (issue #143). New helpers filter requests
	-- by zone before inviting; this fallback covers requests answered by older helpers.
	if compat.isForever then
		-- Any later join invalidates a pending zone check, which could otherwise read the new group.
		joinCheckToken = joinCheckToken + 1
		local joinAt = GetTime()
		local pendingLayerHop = addonTable.pendingLayerHop
		if pendingLayerHop and pendingLayerHop.sentAt + 300 < time() then
			addonTable.pendingLayerHop = nil
			pendingLayerHop = nil
		end
		local identityBefore = pendingLayerHop
			and (pendingLayerHop.identityAtInvite or (self.GetLayerIdentitySnapshot and self:GetLayerIdentitySnapshot()))
		local layerCheckSince = pendingLayerHop and (pendingLayerHop.lastInviteAt or joinAt) or joinAt

		if pendingLayerHop then
			-- The first group joined after a request uses up the hop, whether or not the check
			-- below runs, so an old hop can never leak into a later, unrelated group.
			addonTable.pendingLayerHop = nil

			local inviters = pendingLayerHop.inviters or {}
			local warningsEnabled = self.db.profile.layerSegments and self.db.profile.showLayerWarning

			-- Group unit tokens can lag the GROUP_JOINED event, so check membership when the
			-- delayed check runs rather than reading the roster immediately.
			local function isInviteCorrelated()
				local memberPrefix = IsInRaid() and "raid" or "party"
				for i = 1, GetNumGroupMembers() do
					local memberName = UnitName(memberPrefix .. i)
					if memberName and compat.CanAccess(memberName) then
						local normalizedMember = normalizeCharacterName(memberName)
						if inviters[normalizedMember] then
							return true, memberName
						end
					end
				end
				return false
			end

			-- The invite-time arguments do not say whether an invite changes layers. Decide after
			-- joining: only a shard transfer at/after the join proves the layer moved and may
			-- trigger the leave fallback. A shared creature sample is evidence the layer stayed
			-- the same; otherwise the result is unobservable.
			if (self.db.profile.sameShardNotice or self.db.profile.autoLeaveHostGroup) and next(inviters) ~= nil then
				local token = joinCheckToken
				C_Timer.After(4, function()
					if joinCheckToken ~= token or (not IsInGroup() and not IsInRaid()) then
						return
					end
					if UnitIsGroupLeader("player") then
						return
					end
					local correlated, inviterName = isInviteCorrelated()
					if not correlated then
						return
					end
					local identityAfter = self.GetLayerIdentitySnapshot and self:GetLayerIdentitySnapshot()
					local idBefore = identityBefore and identityBefore.id
					local idAfter = identityAfter and identityAfter.id
					local changed = util.DidLayerChange(layerCheckSince, addonTable.lastShardTransferAt)
					local observedAfterJoin = identityAfter
						and type(identityAfter.updatedAt) == "number"
						and identityAfter.updatedAt >= joinAt
					local sameSample = idBefore ~= nil and idAfter ~= nil and idBefore == idAfter
					local sameObservedUnit = util.SharesObservedLayerId(identityBefore, identityAfter)
					local sameLayer = not changed
						and observedAfterJoin
						and (sameSample or sameObservedUnit)
					addonTable.lastHopVerdict = {
						at = time(),
						changedLayer = changed,
						sameLayer = sameLayer,
						inviter = inviterName,
						fromIdentity = idBefore,
						toIdentity = idAfter,
					}
					if changed then
						if self.db.profile.autoLeaveHostGroup then
							compat.LeaveParty()
							self:Print("|cffffd100AutoLayer:|r Left the host's group so the host is free.")
						end
						return
					end
					if self.db.profile.sameShardNotice and sameLayer then
						self:Print("|cffffd100Same-layer invite:|r " .. tostring(inviterName) ..
							" did not change your layer.")
					end
				end)
			end

			if next(inviters) ~= nil and (self.db.profile.foreverLeaveWrongZone or warningsEnabled) then
				local token = joinCheckToken
				local attempts = 0
				local function check()
					attempts = attempts + 1
					if joinCheckToken ~= token or (not IsInGroup() and not IsInRaid()) then
						return
					end
					if UnitIsGroupLeader("player") then
						return
					end

					local inviteCorrelated = isInviteCorrelated()
					local leaderUnit = util.FindGroupLeaderUnit()
					if not leaderUnit then
						if attempts < 3 then
							C_Timer.After(2, check)
						end
						return
					end

					local playerZone = self:GetLayerZoneID("player")
					local leaderZone = self:GetLayerZoneID(leaderUnit)
					local action = util.GetForeverGroupAction({
						forever = true,
						isLeader = false,
						inviteCorrelated = inviteCorrelated,
						leaveWrongZone = self.db.profile.foreverLeaveWrongZone,
						warningsEnabled = warningsEnabled,
						playerZone = playerZone,
						leaderZone = leaderZone,
					})

					if action == "retry" and attempts < 3 then
						C_Timer.After(2, check)
						return
					end
					if action == "leave" then
						compat.LeaveParty()
						local playerZoneInfo = C_Map.GetMapInfo(playerZone)
						local leaderZoneInfo = C_Map.GetMapInfo(leaderZone)
						self:Print("|cffffff00Left the group:|r the party leader is in " ..
							(leaderZoneInfo and leaderZoneInfo.name or "another zone") .. ", while you are in " ..
							(playerZoneInfo and playerZoneInfo.name or "a different zone") ..
							". On WoW Forever, layer invites only work within the same zone. You can request a layer again.")
						return
					end
					if action == "warn" or (action == "none" and not inviteCorrelated and warningsEnabled) then
						self:WarnLayerSegmentMismatch()
					elseif action == "retry" and warningsEnabled then
						self:WarnLayerSegmentMismatch()
					end
				end
				C_Timer.After(2, check)
				return
			end
		end
	end

	if self.db.profile.layerSegments and self.db.profile.showLayerWarning and not UnitIsGroupLeader("player") then
		self:DebugPrint("Group joined, comparing layer segments with leader...")
		-- Grant the game a little bit of time to process the group join and update any relevant information before we compare segments
		C_Timer.After(2, function()
			self:WarnLayerSegmentMismatch()
		end)
	end
end

AutoLayer:RegisterEvent("GROUP_ROSTER_UPDATE", "ProcessRosterUpdate")
AutoLayer:RegisterEvent("ZONE_CHANGED_NEW_AREA", "ProcessZoneChange")
AutoLayer:RegisterEvent("GROUP_JOINED", "ProcessGroupJoined")
AutoLayer:RegisterEvent("PARTY_INVITE_REQUEST", "ProcessPartyInviteRequest")
