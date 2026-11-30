local _, addonTable = ...
local layering = addonTable.layering or {}
addonTable.layering = layering

layering.HOST_INVITE_CAP = 6
layering.HOST_INVITE_WINDOW = 600
layering.HOST_INVITE_GUEST_TTL = 300
layering.HOST_INVITE_GUEST_PRE_TTL = 10

--- Epoch seconds from the server clock. Persisted invite-cap entries must not move when the
--- client wall clock is corrected mid-window.
---@return number
function layering.serverNow()
	return GetServerTime()
end

layering.playersInvitedRecently = {}
layering.pendingPlayerInvites = {}
layering.autoInviteInFlight = {}
layering.groupInviteTimes = {}
layering.recentLayerRequests = {}
layering.runtimeStats = {
	matchedRequests = 0,
	invitesSent = 0,
	joinsCompleted = 0,
	declinesReceived = 0,
	inviteTimeouts = 0,
	autoKicksExecuted = 0,
}
layering.send_queue = addonTable.send_queue or {}
addonTable.send_queue = layering.send_queue
addonTable.recentlyInvitedGuests = addonTable.recentlyInvitedGuests or {}
addonTable.activeLayerChannel = nil
addonTable.hasNWB = false
