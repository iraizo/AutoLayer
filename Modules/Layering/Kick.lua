local _, addonTable = ...
local layering = addonTable.layering
local normalizeCharacterName = addonTable.util.NormalizeCharacterName

local kicked_player_queue = {}
local queuedKickNames = {}

function AutoLayer:SelectKickCandidate()
	local playerName = normalizeCharacterName(UnitName("player"))
	local oldestName
	local oldestTime
	local oldestIndex

	for i = 1, GetNumGroupMembers() do
		local name, _, _, _, _, _, _, online = GetRaidRosterInfo(i)
		local normalizedName = name and normalizeCharacterName(name)

		if name and normalizedName ~= playerName then
			if online == false then
				return name
			end

			local inviteTime = layering.groupInviteTimes[normalizedName]
			if not oldestName
				or (inviteTime and not oldestTime)
				or (inviteTime and oldestTime and inviteTime < oldestTime)
				or ((not inviteTime and not oldestTime) or (inviteTime and oldestTime and inviteTime == oldestTime))
					and i < oldestIndex
			then
				oldestName = name
				oldestTime = inviteTime
				oldestIndex = i
			end
		end
	end

	return oldestName
end

local function queueKickCandidate(name)
	local normalizedName = normalizeCharacterName(name)
	if normalizedName == "" or queuedKickNames[normalizedName] then
		return
	end

	queuedKickNames[normalizedName] = true
	layering.groupInviteTimes[normalizedName] = nil
	table.insert(kicked_player_queue, name)
end

layering.queueKickCandidate = queueKickCandidate

function AutoLayer:HandleAutoKick()
	if not self.db.profile.enabled then
		return
	end

	if self.db.profile.autokick and #kicked_player_queue > 0 then
		local name = table.remove(kicked_player_queue, 1)

		if name == nil then
			return
		end
		queuedKickNames[normalizeCharacterName(name)] = nil

		if not UnitInRaid(name) and not UnitInParty(name) then
			return
		end

		self:DebugPrint("Kicking ", name)
		layering.runtimeStats.autoKicksExecuted = layering.runtimeStats.autoKicksExecuted + 1
		C_PartyInfo.UninviteUnit(name)
	end
end
