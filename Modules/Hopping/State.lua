local _, addonTable = ...
local hop = addonTable.hopping or {}
addonTable.hopping = hop

hop.selected_layers = {}
hop.is_closed = true
hop.send = nil
hop.sendDisabled = false

-- Selections are always decimal strings, so a numeric layer number from NWB and the same
-- number coming back from a UI callback can never be stored twice.
local function normalizeLayer(layer)
	if layer == nil then
		return nil
	end

	return tostring(layer)
end

function hop.isLayerSelected(layer)
	local normalized = normalizeLayer(layer)
	if not normalized then
		return false
	end

	for _, selected in ipairs(hop.selected_layers) do
		if normalizeLayer(selected) == normalized then
			return true
		end
	end

	return false
end

function hop.setLayerSelected(layer, selected)
	local normalized = normalizeLayer(layer)
	if not normalized then
		return
	end

	for index, entry in ipairs(hop.selected_layers) do
		if normalizeLayer(entry) == normalized then
			if selected then
				return
			end
			table.remove(hop.selected_layers, index)
			hop.refreshSendButton()
			return
		end
	end

	if selected then
		table.insert(hop.selected_layers, normalized)
		hop.refreshSendButton()
	end
end

function hop.clearLayerSelection()
	hop.selected_layers = {}
	hop.refreshSendButton()
end

function hop.pruneLayerSelection(availableLayers)
	if not availableLayers or #availableLayers == 0 then
		return
	end

	local available = {}
	for _, layer in ipairs(availableLayers) do
		available[normalizeLayer(layer)] = true
	end

	local kept = {}
	for _, layer in ipairs(hop.selected_layers) do
		local normalized = normalizeLayer(layer)
		if available[normalized] then
			kept[#kept + 1] = normalized
		end
	end

	hop.selected_layers = kept
end

function hop.getSendButtonText()
	if addonTable.pendingManualLayerRequest then
		return "Waiting for Chat..."
	end

	if hop.sendDisabled then
		return "Request Sent"
	end

	if #hop.selected_layers == 0 then
		return "Request Any Layer"
	end

	return "Send Layer Request (" .. #hop.selected_layers .. ")"
end

function hop.refreshSendButton()
	if not hop.send then
		return
	end

	hop.send:SetText(hop.getSendButtonText())
end

-- The send button only exists while the hopper GUI is open; slash commands must work without it.
-- The disabled state is remembered so reopening the window during the send cooldown keeps it.
function hop.setSendButtonDisabled(disabled)
	hop.sendDisabled = disabled and true or false
	if hop.send then
		hop.send:SetDisabled(hop.sendDisabled)
		hop.refreshSendButton()
	end
end

-- A hop record expires after the same 300 seconds a direct request's does, whichever path created it.
function hop.rememberPendingLayerHop(pending)
	addonTable.pendingLayerHop = pending
	C_Timer.After(300, function()
		if addonTable.pendingLayerHop == pending then
			addonTable.pendingLayerHop = nil
		end
	end)
end
