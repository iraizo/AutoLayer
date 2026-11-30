local _, addonTable = ...

local annoyingSounds = {
	567490, -- invite sent
	567451, -- invite accepted
	539839,
	540356,
	540778,
	540941,
	540984,
	542585,
	542862,
	540287,
	540579,
	541222,
	542952,
	542659,
	539901,
	541298,
	543146,
	543174, -- "they can't join our group"
	539218, -- BloodElfMale_AlreadyInGroup
	539307, -- BloodElfFemale_AlreadyInGroup
	539481, -- DraeneiMale_AlreadyInGroup
	539729, -- DraeneiFemale_AlreadyInGroup
	-- When the group is full, mute the sound that plays for the failed invitation, this can happen on busy realms
	539272, -- BloodElfFemale_CantInvite
	539274, -- BloodElfMale_CantInvite
	539663, -- DraeneiFemale_CantInvite
	539503, -- DraeneiMale_CantInvite
	539844, -- DwarfFemale_CantInvite
	539947, -- DwarfMale_CantInvite
	540320, -- GnomeFemale_CantInvite
	540404, -- GnomeMale_CantInvite
	540798, -- HumanMale_CantInvite
	540559, -- HumanFemale_CantInvite
	540933, -- NightElfFemale_CantInvite
	540967, -- NightElfMale_CantInvite
	541188, -- OrcFemale_CantInvite
	541258, -- OrcMale_CantInvite
	542828, -- TaurenFemale_CantInvite
	542912, -- TaurenMale_CantInvite
	543102, -- TrollFemale_CantInvite
	542912, -- TrollMale_CantInvite
}

function AutoLayer:MuteAnnoyingSounds()
	if not MuteSoundFile then return end -- missing on Forever
	for _, soundFileId in ipairs(annoyingSounds) do
		MuteSoundFile(soundFileId)
	end
end

function AutoLayer:UnmuteAnnoyingSounds()
	if not UnmuteSoundFile then return end -- missing on Forever
	for _, soundFileId in ipairs(annoyingSounds) do
		UnmuteSoundFile(soundFileId)
	end
end
