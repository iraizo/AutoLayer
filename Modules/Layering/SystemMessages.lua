local _, addonTable = ...
local layering = addonTable.layering
local compat = addonTable.compat
local util = addonTable.util
local CTL = _G.ChatThrottleLib
local removeRealmName = util.RemoveRealmName
local normalizeCharacterName = util.NormalizeCharacterName
local formatWhisperMessage = util.FormatWhisperMessage

local function clearGroupInviteTimes()
	for name in pairs(layering.groupInviteTimes) do
		layering.groupInviteTimes[name] = nil
	end
end

---@diagnostic disable-next-line: inject-field
function AutoLayer:ProcessSystemMessages(_, SystemMessages)
	if not compat.CanAccess(SystemMessages) then
		return
	end
	if SystemMessages == ERR_GROUP_DISBANDED or SystemMessages == ERR_LEFT_GROUP_YOU then
		clearGroupInviteTimes()
	elseif SystemMessages:match("^" .. ERR_LEFT_GROUP_S:format("(.+)")) then
		clearGroupInviteTimes()
	end
	if not self.db.profile.enabled then
		return
	end

	-- "Cannot find player" for someone who just asked for a layer: on WoW Forever, a player on a PvP realm
	-- can't be found from a PvE realm, so each new request would bring another failed invite.
	-- (The message is also printed for failed whispers; caching a recent requester is harmless then.)
	-- Cache the player as for a decline.
	local notFoundName = SystemMessages:match(util.MessagePattern(ERR_BAD_PLAYER_NAME_S))
	if notFoundName and self:IsRecentLayerRequest(notFoundName) then
		local playerNameWithoutRealm = removeRealmName(notFoundName)
		table.insert(layering.playersInvitedRecently, { name = playerNameWithoutRealm, time = time() })
		self:DebugPrint("Adding ", playerNameWithoutRealm, " to cache, reason: player not found")
		return
	end

	local characterName = SystemMessages:match("^" .. ERR_JOINED_GROUP_S:format("(.+)"))
	-- X joins the party
	if characterName then
		local playerNameWithoutRealm = removeRealmName(characterName)
		self:DebugPrint("ERR_JOINED_GROUP_S", playerNameWithoutRealm, "found !")
		-- Do AutoLayer stuff only if they actually asked for a layer
		-- (this may be a normal player we're inviting for different reasons)
		for i, entry in ipairs(layering.recentLayerRequests) do
			if entry.name == playerNameWithoutRealm then
				self.db.profile.layered = self.db.profile.layered + 1
				layering.runtimeStats.joinsCompleted = layering.runtimeStats.joinsCompleted + 1
				table.insert(layering.playersInvitedRecently, { name = playerNameWithoutRealm, time = time() - 100 })
				break -- Found the player, no need to continue checking
			end
		end
		-- Player accepted invite, transfer its timestamp and remove it from pending invites.
		local inviteTimestamp = time()
		for i, entry in ipairs(layering.pendingPlayerInvites) do
			if entry.name == playerNameWithoutRealm then
				inviteTimestamp = entry.time or inviteTimestamp
				self:DebugPrint("Removing ", playerNameWithoutRealm, " from pending invites, reason: accepted invite")
				table.remove(layering.pendingPlayerInvites, i)
				break -- Found the player, no need to continue checking
			end
		end
		layering.groupInviteTimes[normalizeCharacterName(playerNameWithoutRealm)] = inviteTimestamp
		layering.deliverPendingCompatibilityNotice(characterName)
		-- Ensure group loot is set as desired
		if self.db.profile.overrideLootSettings and UnitIsGroupLeader("player") then
			local lootMethod, _, _ = C_PartyInfo.GetLootMethod()

			if lootMethod ~= self.db.profile.lootMethod then
				self:DebugPrint("Setting loot method to", self.db.profile.lootMethod)
				C_PartyInfo.SetLootMethod(self.db.profile.lootMethod)
			end

			if GetLootThreshold and SetLootThreshold then
				if self.db.profile.lootMethod == 3 and GetLootThreshold() ~= self.db.profile.lootThreshold then
					self:DebugPrint("Setting loot threshold to", self.db.profile.lootThreshold)
					SetLootThreshold(self.db.profile.lootThreshold)
				end
			end
		end
	end

	characterName = SystemMessages:match("^" .. ERR_RAID_MEMBER_ADDED_S:format("(.+)"))
	-- X joins the raid
	if characterName then
		local playerNameWithoutRealm = removeRealmName(characterName)
		self:DebugPrint("ERR_RAID_MEMBER_ADDED_S", playerNameWithoutRealm, "found !")
		layering.deliverPendingCompatibilityNotice(characterName)
	end

	characterName = SystemMessages:match("^" .. ERR_DECLINE_GROUP_S:format("(.+)"))
	-- X declines your invite
	if characterName then
		local playerNameWithoutRealm = removeRealmName(characterName)
		self:DebugPrint("ERR_DECLINE_GROUP_S", playerNameWithoutRealm, "found !")
		layering.runtimeStats.declinesReceived = layering.runtimeStats.declinesReceived + 1
		table.insert(layering.playersInvitedRecently, { name = playerNameWithoutRealm, time = time() }) --Extend this timer, they don't want in right now
		self:DebugPrint("Adding ", playerNameWithoutRealm, " to cache, reason: declined invite")

		-- Player declined invite, remove from pending invites
		for i, entry in ipairs(layering.pendingPlayerInvites) do
			if entry.name == playerNameWithoutRealm then
				self:DebugPrint("Removing ", playerNameWithoutRealm, " from pending invites, reason: declined invite")
				table.remove(layering.pendingPlayerInvites, i)
				break -- Found the player, no need to continue checking
			end
		end
		layering.cancelCompatibilityNotice(playerNameWithoutRealm)
	end

	characterName = SystemMessages:match("^" .. ERR_INVITE_PLAYER_S:format("(.+)"))
	if characterName then
		local playerNameWithoutRealm = removeRealmName(characterName)
		self:DebugPrint("ERR_INVITE_PLAYER_S", playerNameWithoutRealm, "found !")
		layering.runtimeStats.invitesSent = layering.runtimeStats.invitesSent + 1

		local normalizedGuest = normalizeCharacterName(playerNameWithoutRealm)
		local autoMarker = normalizedGuest ~= "" and layering.autoInviteInFlight[normalizedGuest] or nil
		if autoMarker then
			layering.autoInviteInFlight[normalizedGuest] = nil
			addonTable.recentlyInvitedGuests[normalizedGuest] = time() + layering.HOST_INVITE_GUEST_TTL
			if autoMarker.capEligible then
				local inviteTimes = self.db.profile.hostInviteTimes
				if type(inviteTimes) ~= "table" then
					inviteTimes = {}
					self.db.profile.hostInviteTimes = inviteTimes
				end
				layering.pruneHostInviteTimes(inviteTimes)
				table.insert(inviteTimes, autoMarker.at or layering.serverNow())
			end
		end

		-- Player was invited, add to pending invites
		table.insert(layering.pendingPlayerInvites, { name = playerNameWithoutRealm, time = time() })
		self:DebugPrint("Adding ", playerNameWithoutRealm, " to pending invites")
		-- Set a timer for 3 minutes, if after that time they are still in pending invites, remove them and consider the invite timed out
		C_Timer.After(180, function()
			for i, entry in ipairs(layering.pendingPlayerInvites) do
				if entry.name == playerNameWithoutRealm then
					self:DebugPrint("Removing ", playerNameWithoutRealm, " from pending invites, reason: invite timed out")
					layering.runtimeStats.inviteTimeouts = layering.runtimeStats.inviteTimeouts + 1
					table.remove(layering.pendingPlayerInvites, i)
					break -- Found the player, no need to continue checking
				end
			end
		end)

		if self.db.profile.inviteWhisper then
			local currentLayer = AutoLayer:getCurrentLayer()

			-- I guess don't whisper people if we don't know what layer we're in?
			if not util.IsKnownLayer(currentLayer) then
				self:DebugPrint("Not whispering since we don't know what layer we're in! (", currentLayer, ")")
				return
			end

			-- Don't whisper the player unless they specifically asked for a layer
			-- (this may be a normal player we're inviting for different reasons)
			local isPlayerInvited = false
			for i, entry in ipairs(layering.recentLayerRequests) do
				if entry.name == playerNameWithoutRealm then
					isPlayerInvited = true
					break -- Found the player, no need to continue checking
				end
			end

			if not isPlayerInvited then
				return
			end

			-- Continue with the rest of the function if the player is in the list

			local finalMessage = "[AutoLayer] "
				.. formatWhisperMessage(self.db.profile.inviteWhisperTemplate, currentLayer)
			CTL:SendChatMessage("NORMAL", characterName, finalMessage, "WHISPER", nil, characterName)
		end

		if self.db.profile.inviteWhisperReminder then
			-- No string.format here: a "%" typed into the template must not throw.
			local finalMessage2 = "[AutoLayer] " .. self.db.profile.inviteWhisperTemplateReminder
			CTL:SendChatMessage("NORMAL", characterName, finalMessage2, "WHISPER", nil, characterName)
		end
	end
end

AutoLayer:RegisterEvent("CHAT_MSG_SYSTEM", "ProcessSystemMessages")
