local _, addonTable = ...

addonTable.options.args.loot = {
	type = "group",
	name = "Loot Settings",
	inline = true,
	order = 3,
	args = {
		overrideLootSettings = {
			type = "toggle",
			width = 1.4,
			name = "Override Loot Settings",
			desc = "Automatically set desired loot method and threshold when new players join the party.",
			set = function(info, val)
				AutoLayer.db.profile.overrideLootSettings = val
			end,
			get = function(info)
				return AutoLayer.db.profile.overrideLootSettings
			end,
			order = 1,
		},
		lootMethod = {
			type = "select",
			name = "Loot Method",
			desc = "Select the loot method to set when new players join the party.",
			values = {
				[0] = "Free For All",
				[1] = "Round Robin",
				[3] = "Group Loot",
				[4] = "Need Before Greed",
			},
			set = function(info, val)
				AutoLayer.db.profile.lootMethod = val
			end,
			get = function(info)
				return AutoLayer.db.profile.lootMethod
			end,
			order = 2,
		},
		lootThreshold = {
			type = "select",
			name = "Loot Threshold (for Group Loot)",
			desc = "Select the loot threshold to set when using group loot method.",
			values = {
				[2] = "|cff1EFF00Uncommon|r",
				[3] = "|cff0070DDRare|r",
				[4] = "|cffA335EEEpic|r",
			},
			set = function(info, val)
				AutoLayer.db.profile.lootThreshold = val
			end,
			get = function(info)
				return AutoLayer.db.profile.lootThreshold
			end,
			order = 3,
		},
	},
}
