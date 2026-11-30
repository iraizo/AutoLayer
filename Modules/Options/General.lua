local _, addonTable = ...

addonTable.options.args.generalSettings = {
	type = "group",
	name = "General Settings",
	inline = true,
	order = 0,
	args = {
		enabled = {
			type = "toggle",
			width = 1.4,
			name = "Enabled",
			desc = "Enable or disable AutoLayer.",
			set = "SetEnabled",
			get = "GetEnabled",
			order = 1,
		},
		debug = {
			type = "toggle",
			width = 1.4,
			name = "Debug Mode",
			desc = "Enable or disable debug messages.",
			set = "SetDebug",
			get = "GetDebug",
			order = 2,
		},
		minimap = {
			type = "toggle",
			width = 1.4,
			name = "Hide Minimap Icon",
			desc = "Show or hide the minimap icon.",
			set = "SetMinimapHidden",
			get = "GetMinimapHidden",
			order = 3,
		},
		guildOnly = {
			type = "toggle",
			width = 1.4,
			name = "Guild Only",
			desc = "Only invite players from your guild.",
			set = function(info, val)
				AutoLayer.db.profile.guildOnly = val
			end,
			get = function(info)
				return AutoLayer.db.profile.guildOnly
			end,
			order = 4,
		},
	},
}
