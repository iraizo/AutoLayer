local _, addonTable = ...
local util = addonTable.util

addonTable.options.args.messagingSettings = {
	type = "group",
	name = "Messaging Settings",
	inline = true,
	order = 1,
	args = {
		triggers = {
			type = "input",
			name = "Invite Triggers",
			desc = "Comma-separated phrases to trigger inviting a player. Case insensitive",
			set = "SetTriggers",
			get = "GetTriggers",
			order = 1,
		},
		blacklist = {
			type = "input",
			name = "Blacklist",
			desc = "Comma-separated words to ignore messages containing them.",
			set = "SetBlacklist",
			get = "GetBlacklist",
			order = 2,
		},
		invertKeywords = {
			type = "input",
			name = "Invert Keywords",
			desc = "Comma-separated words to exclude specific layers.",
			set = "SetInvertKeywords",
			get = "GetInvertKeywords",
			order = 3,
		},
		channelFiltering = {
			type = "select",
			width = 1.2,
			name = "Filter Chat Channels",
			desc = "Select an option to perform inclusive or exclusive chat channel filtering.",
			values = {
				["none"] = "None",
				["inclusive"] = "Trigger only these channels",
				["exclusive"] = "Trigger all channels except",
			},
			set = "SetChannelFiltering",
			get = function(info)
				return AutoLayer.db.profile.channelFiltering
			end,
			order = 4,
		},
		filteredChannels = {
			type = "input",
			width = 1.8,
			name = "Channels names for filtering",
			desc = "Comma-separated channel names for filtering. * can be used as a wildcard",
			set = "SetFilteredChannels",
			get = function(info)
				return AutoLayer.db.profile.filteredChannels
			end,
			disabled = function()
				return AutoLayer.db.profile.channelFiltering == "none"
			end,
			order = 5,
		},
		inviteWhisper = {
			type = "toggle",
			width = 1.4,
			name = "Whisper Invites",
			desc = "Send a whisper to players when inviting them.",
			set = function(info, val)
				AutoLayer.db.profile.inviteWhisper = val
			end,
			get = function(info)
				return AutoLayer.db.profile.inviteWhisper
			end,
			order = 6,
		},
		inviteWhisperTemplate = {
			type = "input",
			width = "double",
			name = "Whisper Template",
			desc = "Template for invite whispers. Use {layer} for layer number.",
			set = function(info, val)
				AutoLayer.db.profile.inviteWhisperTemplate = val
			end,
			get = function(info)
				return AutoLayer.db.profile.inviteWhisperTemplate
			end,
			validate = function(info, val)
				return util.CheckWhisperTemplateLength(val)
			end,
			order = 7,
		},
		inviteWhisperReminder = {
			type = "toggle",
			width = 1.4,
			name = "Whisper Reminder Text",
			desc = "Send a reminder text to Leave Party after layer switch.",
			set = function(info, val)
				AutoLayer.db.profile.inviteWhisperReminder = val
			end,
			get = function(info)
				return AutoLayer.db.profile.inviteWhisperReminder
			end,
			order = 8,
		},
		inviteWhisperTemplateReminder = {
			type = "input",
			width = "double",
			name = "Whisper Template Second Line",
			desc = "Reminder to Leave Party after layer switch.",
			set = function(info, val)
				AutoLayer.db.profile.inviteWhisperTemplateReminder = val
			end,
			get = function(info)
				return AutoLayer.db.profile.inviteWhisperTemplateReminder
			end,
			validate = function(info, val)
				return util.CheckWhisperTemplateLength(val)
			end,
			order = 9,
		},
		ignorePrefixes = {
			type = "input",
			name = "Ignored Prefixes",
			desc = "Comma-separated message prefixes to ignore (match only at the start). Example: [NWB]",
			set = "SetIgnorePrefixes",
			get = "GetIgnorePrefixes",
			width = 1,
			order = 10,
		},
	},
}
