local _, addonTable = ...
local compat = addonTable.compat
local isZoneFiltering = addonTable.flavor == "bcc" or compat.isForever

addonTable.options.args.soundAndBehavior = {
	type = "group",
	name = "Sound and Behavior",
	inline = true,
	order = 2,
	args = {
		mutesounds = {
			type = "toggle",
			width = 1.4,
			name = "Mute Sounds",
			desc = "Mute party-related sounds while AutoLayer is active.",
			set = function(info, val)
				AutoLayer.db.profile.mutesounds = val
				AutoLayer:SyncRuntimeState()
			end,
			get = function(info)
				return AutoLayer.db.profile.mutesounds
			end,
			order = 1,
		},
		turnOffWhileRaidAssist = {
			type = "toggle",
			width = 1.4,
			name = "Disable in Raid Assist",
			desc = "Turn off AutoLayer functionality when you are raid assist.",
			set = function(info, val)
				AutoLayer.db.profile.turnOffWhileRaidAssist = val
			end,
			get = function(info)
				return AutoLayer.db.profile.turnOffWhileRaidAssist
			end,
			order = 2,
		},
		autokick = {
			type = "toggle",
			width = 1.4,
			name = "Auto-Kick on Full",
			desc = "|cffFF0000Requires manual interaction.|r Queues one offline/oldest candidate when the group is full.",
			set = function(info, val)
				AutoLayer.db.profile.autokick = val
			end,
			get = function(info)
				return AutoLayer.db.profile.autokick
			end,
			order = 3,
		},
		hideAutoWhispers = {
			type = "toggle",
			width = 1.4,
			name = "Hide AddOn Whispers",
			desc = "Silence auto whispers sent out by AutoLayer",
			set = function(info, val)
				AutoLayer.db.profile.hideAutoWhispers = val
				AutoLayer:SyncRuntimeState()
			end,
			get = function(info)
				return AutoLayer.db.profile.hideAutoWhispers
			end,
			order = 4,
		},
		hideSystemGroupMessages = {
			type = "toggle",
			width = 1.4,
			name = "Hide Group Notices",
			desc = 'Silence system group notices eg. "X has left the party"',
			set = function(info, val)
				AutoLayer.db.profile.hideSystemGroupMessages = val
				AutoLayer:SyncRuntimeState()
			end,
			get = function(info)
				return AutoLayer.db.profile.hideSystemGroupMessages
			end,
			order = 5,
		},
		layerSegments = {
			type = "toggle",
			width = 1.4,
			name = isZoneFiltering and "Use Zone Filtering" or "Use Layer Segments",
			desc = addonTable.flavor == "bcc"
				and "Only invite players in the same zone."
				or (compat.isForever
					and "Only invite players in the same zone. This avoids invites that cannot change your layer on WoW Forever."
					or "Only invite players in the same layer segment. (e.g. Azeroth, Outland). This avoids party members not layering due to being in a different area of the world that uses different layers."),
			set = function(info, val)
				AutoLayer.db.profile.layerSegments = val
			end,
			get = function(info)
				return AutoLayer.db.profile.layerSegments
			end,
			order = 6,
		},
		showLayerWarning = {
			type = "toggle",
			width = 1.4,
			name = addonTable.flavor == "bcc" and "Layer Zone Warning" or "Layer Segment Warning",
			desc = addonTable.flavor == "bcc"
				and "Show a warning when joining a party in a different zone, while zone filtering is enabled."
				or "Show a warning when joining a party with a different layer segment, while the layer segment feature is enabled.",
			set = function(info, val)
				AutoLayer.db.profile.showLayerWarning = val
			end,
			get = function(info)
				return AutoLayer.db.profile.showLayerWarning
			end,
			disabled = function()
				return not AutoLayer.db.profile.layerSegments
			end,
			order = 7,
		},
		zoneMismatchWhisper = {
			type = "toggle",
			width = 1.4,
			name = "Whisper on Zone Mismatch",
			desc = "Whisper a requester when zone filtering prevents an invite.",
			set = function(info, val)
				AutoLayer.db.profile.zoneMismatchWhisper = val
			end,
			get = function(info)
				return AutoLayer.db.profile.zoneMismatchWhisper
			end,
			order = 8,
			hidden = function()
				return addonTable.flavor ~= "bcc" and not compat.isForever
			end,
			disabled = function()
				return not AutoLayer.db.profile.layerSegments
			end,
		},
		foreverLeaveWrongZone = {
			type = "toggle",
			width = 1.4,
			name = "Leave Wrong-Zone Groups",
			desc = "On WoW Forever, leave a group joined from your layer request when its leader is in another zone. Disable this if you accept unrelated invites while waiting.",
			set = function(info, val)
				AutoLayer.db.profile.foreverLeaveWrongZone = val
			end,
			get = function(info)
				return AutoLayer.db.profile.foreverLeaveWrongZone
			end,
			order = 11,
			hidden = function()
				return not compat.isForever
			end,
		},
		sameShardNotice = {
			type = "toggle",
			width = 1.4,
			name = "Same-Layer Invite Notice",
			desc = "On WoW Forever, after joining a group from a layer request, show a local notice when the invite did not change your layer.",
			set = function(info, val)
				AutoLayer.db.profile.sameShardNotice = val
			end,
			get = function(info)
				return AutoLayer.db.profile.sameShardNotice
			end,
			order = 12,
			hidden = function()
				return not compat.isForever
			end,
		},
		shareLayerSample = {
			type = "toggle",
			width = 1.4,
			name = "Share Layer Sample",
			desc = "On WoW Forever, broadcast your raw layer sample to other AutoLayer users so the hopper can list layers. The sample is a creature GUID field, not your character name.",
			set = function(_, val)
				AutoLayer.db.profile.shareLayerSample = val
			end,
			get = function()
				return AutoLayer.db.profile.shareLayerSample
			end,
			order = 16,
			hidden = function()
				return not compat.isForever
			end,
		},
		hostInviteCap = {
			type = "toggle",
			width = 1.4,
			name = "Host Invite Cap",
			desc = "Pause inviting after 6 invites in 10 minutes on realms that block addon chat. The count is saved across reloads.",
			set = function(info, val)
				AutoLayer.db.profile.hostInviteCap = val
			end,
			get = function(info)
				return AutoLayer.db.profile.hostInviteCap
			end,
			order = 13,
			hidden = function()
				return not compat.isForever
			end,
		},
		autoLeaveHostGroup = {
			type = "toggle",
			width = 1.4,
			name = "Auto-Leave Host Group",
			desc = "4 seconds after joining a group from a layer request that actually changed your layer, leave it so the host is free. Off by default because it also affects hand invites accepted during the request.",
			set = function(info, val)
				AutoLayer.db.profile.autoLeaveHostGroup = val
			end,
			get = function(info)
				return AutoLayer.db.profile.autoLeaveHostGroup
			end,
			order = 14,
			hidden = function()
				return not compat.isForever
			end,
		},
		pauseAtCamp = {
			type = "toggle",
			width = 1.4,
			name = "Pause at Camp",
			desc = "Do not invite while at a Forever campfire or building a sleeping-bag bonus.",
			set = function(info, val)
				AutoLayer.db.profile.pauseAtCamp = val
			end,
			get = function(info)
				return AutoLayer.db.profile.pauseAtCamp
			end,
			order = 15,
			hidden = function()
				return not compat.isForever
			end,
		},
		lockdownRequestWarning = {
			type = "toggle",
			width = 1.4,
			name = "Chat Lockdown Warning",
			desc = "Show an on-screen message (only visible to you) when a layer request is blocked because of a chat lockdown (e.g. in dungeons, raids, PvP or boss encounters).",
			set = function(info, val)
				AutoLayer.db.profile.lockdownRequestWarning = val
			end,
			get = function(info)
				return AutoLayer.db.profile.lockdownRequestWarning
			end,
			order = 9,
			hidden = function()
				return not compat.isForever
			end,
		},
		lockdownEndedMessage = {
			type = "toggle",
			width = 1.4,
			name = "Chat Lockdown Over Message",
			desc = "Print a message in your chat (only visible to you) when a chat lockdown ends after a layer request was blocked by it.",
			set = function(info, val)
				AutoLayer.db.profile.lockdownEndedMessage = val
			end,
			get = function(info)
				return AutoLayer.db.profile.lockdownEndedMessage
			end,
			order = 10,
			hidden = function()
				return not compat.isForever
			end,
		},
	},
}
