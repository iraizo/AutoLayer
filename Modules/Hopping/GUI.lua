local _, addonTable = ...
local hop = addonTable.hopping
local compat = addonTable.compat
local util = addonTable.util

local HOPPER_FRAME_GLOBAL = "AutoLayerHopperFrame"
local hopperFrameListed = false

local activeGeneration = 0
local REFRESH_SECONDS = 0.5
local LAYER_BUTTON_WIDTH = 52
local LAYER_SPACER_WIDTH = 6

function AutoLayer:SlashCommandHop()
	if not hop.is_closed then
		return self:Print("Hopper window is already open.")
	end

	self:HopGUI()
end

function AutoLayer:HopGUI()
	if not hop.is_closed then
		return
	end

	hop.is_closed = false
	activeGeneration = activeGeneration + 1
	local generation = activeGeneration

	-- A refresh scheduled by a closed window must never touch the widgets of a later one.
	local function isCurrent()
		return not hop.is_closed and generation == activeGeneration
	end

	-- Kept in memory for the session so the window reopens where the player left it.
	hop.windowStatus = hop.windowStatus or { width = 420, height = 380 }

	local frame = addonTable.AceGUI:Create("Frame")
	frame:SetTitle("AutoLayer Hopper")
	frame:SetStatusTable(hop.windowStatus)
	frame:SetLayout("Flow")
	frame:SetStatusText("Blizzard enforces an increasing layering cooldown.")

	-- Register the frame so it closes when pressing ESC. The global alias is re-pointed on
	-- every open, but the UISpecialFrames entry itself is only added once.
	_G[HOPPER_FRAME_GLOBAL] = frame.frame
	if not hopperFrameListed then
		tinsert(UISpecialFrames, HOPPER_FRAME_GLOBAL)
		hopperFrameListed = true
	end

	frame:SetCallback("OnClose", function(widget)
		hop.is_closed = true
		hop.selected_layers = {}
		hop.send = nil
		if _G[HOPPER_FRAME_GLOBAL] == widget.frame then
			_G[HOPPER_FRAME_GLOBAL] = nil
		end
		-- Release the widget instead of leaking a new AceGUI frame on every open
		widget:Release()
	end)

	-- State shared by the builders below. They are upvalues, so the click handlers always see
	-- the values of the window that created them.
	local seededSelection = false
	local lastSignature = nil
	local lastCurrent = false
	local lastSegment = nil
	local currentLayerRef
	local currentLayers = {}
	local layerButtons = {}

	local currentLabel
	local segmentLabel
	local layerGroup
	local feedbackLabel

	if not (compat.isForever or addonTable.hasNWB) then
		local notice = addonTable.AceGUI:Create("Label")
		notice:SetText(
			"NovaWorldBuffs is not installed. Install it to see and choose layers. Without it you can still request any layer."
		)
		notice:SetColor(1, 0, 0)
		notice:SetFullWidth(true)
		frame:AddChild(notice)
	else
		currentLabel = addonTable.AceGUI:Create("Label")
		currentLabel:SetFontObject(GameFontHighlightSmall)
		currentLabel:SetFullWidth(true)
		frame:AddChild(currentLabel)

		segmentLabel = addonTable.AceGUI:Create("Label")
		segmentLabel:SetFontObject(GameFontHighlightSmall)
		segmentLabel:SetColor(0.7, 0.7, 0.7)
		segmentLabel:SetFullWidth(true)
		frame:AddChild(segmentLabel)

		layerGroup = addonTable.AceGUI:Create("InlineGroup")
		layerGroup:SetTitle("Request layers")
		layerGroup:SetFullWidth(true)
		layerGroup:SetLayout("Flow")
		frame:AddChild(layerGroup)
	end

	feedbackLabel = addonTable.AceGUI:Create("Label")
	feedbackLabel:SetFontObject(GameFontHighlightSmall)
	feedbackLabel:SetFullWidth(true)
	frame:AddChild(feedbackLabel)

	hop.send = addonTable.AceGUI:Create("Button")
	hop.send:SetText(hop.getSendButtonText())
	hop.send:SetFullWidth(true)
	hop.send:SetCallback("OnClick", function()
		AutoLayer:SendLayerRequest()
	end)
	frame:AddChild(hop.send)
	-- A send cooldown or a restricted request may still be running when the window is reopened.
	hop.setSendButtonDisabled(hop.sendDisabled or addonTable.pendingManualLayerRequest ~= nil)

	local settingsButton = addonTable.AceGUI:Create("Button")
	settingsButton:SetText("Settings")
	settingsButton:SetWidth(110)
	settingsButton:SetCallback("OnClick", function()
		LibStub("AceConfigDialog-3.0"):Open("AutoLayer")
	end)
	frame:AddChild(settingsButton)

	local function updateLayerVisuals()
		for layerKey, button in pairs(layerButtons) do
			if util.SameLayerToken(layerKey, currentLayerRef) then
				button:SetText("|cff808080" .. layerKey .. "|r")
				button:SetDisabled(true)
			elseif hop.isLayerSelected(layerKey) then
				button:SetText("|cff00ff00" .. layerKey .. "|r")
				button:SetDisabled(false)
			else
				button:SetText(layerKey)
				button:SetDisabled(false)
			end
		end
	end

	local function updateFeedbackLabel()
		if not feedbackLabel then
			return
		end

		if addonTable.pendingManualLayerRequest then
			feedbackLabel:SetText("A layer request is waiting in chat. Press Enter to send it.")
			feedbackLabel:SetColor(1, 0.82, 0)
		elseif hop.sendDisabled then
			feedbackLabel:SetText("Request sent. Waiting for a layer invite.")
			feedbackLabel:SetColor(0, 1, 0)
		else
			feedbackLabel:SetText("")
		end
	end

	local function rebuildLayerControls(layers)
		if not layerGroup then
			return
		end

		layerGroup:PauseLayout()
		-- ReleaseChildren drops the old widgets from the group's child list as well as the pool;
		-- releasing each child by hand would leave the group re-showing stale entries.
		layerGroup:ReleaseChildren()
		layerButtons = {}
		currentLayers = layers

		if #layers == 0 then
			local emptyLabel = addonTable.AceGUI:Create("Label")
			if compat.isForever then
				emptyLabel:SetText(
					"No layer samples yet. Target a creature, or wait for another AutoLayer host in this zone to share its layer."
				)
			else
				emptyLabel:SetText(
					"No layer data yet. Enter a capital city or target an NPC so NovaWorldBuffs can detect the layer."
				)
			end
			emptyLabel:SetColor(1, 0, 0)
			emptyLabel:SetFullWidth(true)
			layerGroup:AddChild(emptyLabel)
			layerGroup:ResumeLayout()
			layerGroup:DoLayout()
			return
		end

		for index = 1, #layers do
			-- Captured per iteration: Lua 5.1 loop variables are shared across closures.
			local layerNumber = layers[index]
			local layerKey = tostring(layerNumber)

			local button = addonTable.AceGUI:Create("Button")
			button:SetWidth(math.max(LAYER_BUTTON_WIDTH, 16 + #layerKey * 7))
			button:SetText(layerKey)
			button:SetCallback("OnClick", function()
				if util.SameLayerToken(layerNumber, currentLayerRef) then
					return
				end

				hop.setLayerSelected(layerNumber, not hop.isLayerSelected(layerNumber))
				updateLayerVisuals()
				updateFeedbackLabel()
			end)
			layerGroup:AddChild(button)
			layerButtons[layerKey] = button

			if index < #layers then
				local spacer = addonTable.AceGUI:Create("Label")
				spacer:SetWidth(LAYER_SPACER_WIDTH)
				layerGroup:AddChild(spacer)
			end
		end

		-- An empty full width label forces the action row onto its own line.
		local rowBreak = addonTable.AceGUI:Create("Label")
		rowBreak:SetText("")
		rowBreak:SetFullWidth(true)
		layerGroup:AddChild(rowBreak)

		local allButton = addonTable.AceGUI:Create("Button")
		allButton:SetText("All But Current")
		allButton:SetWidth(150)
		allButton:SetCallback("OnClick", function()
			hop.clearLayerSelection()
			for _, layerNumber in ipairs(currentLayers) do
				if not util.SameLayerToken(layerNumber, currentLayerRef) then
					hop.setLayerSelected(layerNumber, true)
				end
			end
			updateLayerVisuals()
			updateFeedbackLabel()
		end)
		layerGroup:AddChild(allButton)

		local actionSpacer = addonTable.AceGUI:Create("Label")
		actionSpacer:SetWidth(LAYER_SPACER_WIDTH)
		layerGroup:AddChild(actionSpacer)

		local clearButton = addonTable.AceGUI:Create("Button")
		clearButton:SetText("Clear")
		clearButton:SetWidth(80)
		clearButton:SetCallback("OnClick", function()
			hop.clearLayerSelection()
			updateLayerVisuals()
			updateFeedbackLabel()
		end)
		layerGroup:AddChild(clearButton)

		updateLayerVisuals()
		layerGroup:ResumeLayout()
		layerGroup:DoLayout()
	end

	local function refresh()
		if not isCurrent() then
			return
		end

		local layers = AutoLayer:GetAvailableLayers() or {}
		util.SortLayerKeys(layers)

		local current = AutoLayer:getCurrentLayer()
		currentLayerRef = util.IsKnownLayer(current) and tostring(current) or nil

		-- Keep the old "request every layer except this one" default on the first data we see.
		if not seededSelection and #layers > 0 then
			if currentLayerRef then
				for _, layerNumber in ipairs(layers) do
					if not util.SameLayerToken(layerNumber, currentLayerRef) then
						hop.setLayerSelected(layerNumber, true)
					end
				end
			end
			seededSelection = true
		end

		local signature = table.concat(layers, ",")
		if signature ~= lastSignature then
			if #layers > 0 then
				hop.pruneLayerSelection(layers)
			end
			rebuildLayerControls(layers)
			lastSignature = signature
		end

		if current ~= lastCurrent then
			if currentLayerRef then
				hop.setLayerSelected(currentLayerRef, false)
			end
			if currentLabel then
				if currentLayerRef then
					currentLabel:SetText("Current layer: " .. AutoLayer:GetCurrentLayerDisplay())
					currentLabel:SetColor(0, 1, 0)
				else
					currentLabel:SetText(
						compat.isForever and "Current layer: unknown (target a creature)"
							or "Current layer: unknown (target an NPC)"
					)
					currentLabel:SetColor(1, 0.3, 0.3)
				end
			end
			updateLayerVisuals()
			lastCurrent = current
		end

		local segment = AutoLayer:GetCurrentSegmentDisplay()
		if segment ~= lastSegment then
			if segmentLabel then
				segmentLabel:SetText((addonTable.flavor == "bcc" and "Layer zone: " or "Layer segment: ") .. segment)
			end
			lastSegment = segment
		end

		updateFeedbackLabel()
		hop.refreshSendButton()
		C_Timer.After(REFRESH_SECONDS, refresh)
	end

	refresh()
end
