local _, addonTable = ...
local util = addonTable.util
local hop = addonTable.hopping

local lockdownWatcher

-- A layer request cannot work during a chat lockdown, so tell the player why. Both messages are local only.
function AutoLayer:NotifyChatLockdownBlockedRequest()
	if self.db.profile.lockdownRequestWarning and UIErrorsFrame then
		UIErrorsFrame:AddMessage(
			"AutoLayer: layer requests are unavailable during a chat lockdown (dungeon, raid, PvP or encounter).",
			1, 0.1, 0.1
		)
	end

	if self.db.profile.lockdownEndedMessage and not lockdownWatcher then
		lockdownWatcher = C_Timer.NewTicker(1, function(ticker)
			if addonTable.compat.InChatLockdown() then
				return
			end
			ticker:Cancel()
			lockdownWatcher = nil
			if AutoLayer.db.profile.lockdownEndedMessage then
				AutoLayer:Print("The chat lockdown is over, you can request a layer again.")
			end
		end)
	end
end

function AutoLayer:SendLayerRequest()
	if addonTable.compat.InChatLockdown() then
		self:DebugPrint("Chat messaging lockdown: layer request blocked")
		self:NotifyChatLockdownBlockedRequest()
		return
	end

	local res = ""
	local bccScopeID

	if addonTable.flavor == "bcc" then
		bccScopeID = self:GetLayerZone()
		res = self:BuildLayerRequestHeader(bccScopeID) .. " "
	elseif self.db.profile.layerSegments and addonTable.currentLayerSegment then
		self:DebugPrint("Using layer segment:", addonTable.currentLayerSegment)
		res = "<" .. addonTable.currentLayerSegment .. "> "
	end

	-- Forever helpers can only invite usefully from the requester's zone. The zone header lets
	-- them filter before inviting; it is letters-only so older Forever clients never read its
	-- contents as layer numbers. It must follow the segment prefix: an older client would treat
	-- a leading zone header as the segment prefix and drop the request. Without a known segment,
	-- omit the zone header and let the requester-side fallback handle older helpers.
	if addonTable.compat.isForever and self.db.profile.layerSegments and addonTable.currentLayerSegment then
		local zoneHeader = util.BuildZoneHeader(self:GetLayerZoneID())
		if zoneHeader then
			res = res .. zoneHeader
		end
	end

	res = res .. "inv layer "
	res = res .. table.concat(hop.selected_layers, ",")

	-- A raw token request can name up to 20 layers; keep the chat line within one channel message.
	if #res > 240 then
		self:Print("Too many layers selected for one request; select fewer layers.")
		return
	end

	if addonTable.compat.OutgoingAddonChatRestricted() then
		hop.prepareManualLayerRequest(self, res)
		return
	end

	-- Commit the payload before leaving: the request must survive even if leaving the party fails.
	table.insert(addonTable.send_queue, res)
	addonTable.compat.LeaveParty()
	local now = time()
	addonTable.ownLayerRequestAt = now
	-- On WoW Forever a group invite only changes the layer of the zone both players are in, so
	-- remember this hop to check the inviting leader's zone once the group is joined. BCC keeps its
	-- scope-carrying record, and other clients never get one.
	if addonTable.flavor == "bcc" then
		hop.rememberPendingLayerHop({
			scopeID = bccScopeID,
			sentAt = now,
		})
	elseif addonTable.compat.isForever then
		hop.rememberPendingLayerHop({
			sentAt = now,
			inviters = {},
		})
	end
	AutoLayer:DebugPrint("Sending layer request: " .. res)
	-- Auto-kick stays a manual action: it drains when the player sends a request, never on a timer.
	AutoLayer:HandleAutoKick()
	addonTable.ProcessQueue()

	-- Disable the send button to avoid the user from spam clicking it while the request is being processed.
	-- The button only exists while the hopper GUI is open, so /autolayer req must work without it.
	hop.setSendButtonDisabled(true)
	C_Timer.After(10, function()
		hop.setSendButtonDisabled(false)
	end)
end

function AutoLayer:SlashCommandRequest(input)
	if not hop.is_closed then
		return self:Print("Hopper GUI is already open. Use either the GUI or slash commands, not both.")
	end

	hop.selected_layers = {}
	local slash_layers = self:GetArgs(input, 1, 5)

	if slash_layers and slash_layers ~= "" then
		self:DebugPrint("Received slash command request for layers:", slash_layers)

		for layer in string.gmatch(slash_layers, '(%d+)') do
			table.insert(hop.selected_layers, layer)
		end

		if #hop.selected_layers == 0 then
			self:Print("No valid layers specified in the request. Use a comma-separated list of layer numbers. For example: /autolayer req 1,2,3")
			return
		end
	else
		local currentLayer = AutoLayer:getCurrentLayer()
		local layerNumbers = AutoLayer:GetAvailableLayers()

		if util.IsKnownLayer(currentLayer) and #layerNumbers > 0 then
			self:DebugPrint("Received slash command request for all layers except current ( layer", currentLayer, ").")
			for _, layerNumber in ipairs(layerNumbers) do
				if not util.SameLayerToken(layerNumber, currentLayer) then
					table.insert(hop.selected_layers, tostring(layerNumber))
				end
			end
		else
			self:DebugPrint("Received slash command request for all layers except current, but current layer is unknown. Requesting any layer.")
		end
	end

	AutoLayer:SendLayerRequest()
end
