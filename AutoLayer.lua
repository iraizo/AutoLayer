---@diagnostic disable: inject-field

local addonName, addonTable = ...
local GetAddOnMetadata = C_AddOns.GetAddOnMetadata

local isBurningCrusade = WOW_PROJECT_ID == WOW_PROJECT_BURNING_CRUSADE_CLASSIC
addonTable.flavor = isBurningCrusade and "bcc" or "classic"
-- On Forever the WOW_PROJECT_BURNING_CRUSADE_CLASSIC comparison is false (WOW_PROJECT_ID is WOW_PROJECT_CAMELOT = 18
-- on current builds), so Forever intentionally falls into flavor == "classic" (segment protocol).
-- Do not add a third flavor.

local ADDON_VERSION_FALLBACK = "1.10.0"
local addonVersion = GetAddOnMetadata(addonName, "Version") or ADDON_VERSION_FALLBACK
addonTable.version = addonVersion
addonTable.versionFallback = ADDON_VERSION_FALLBACK

AutoLayer = LibStub("AceAddon-3.0"):NewAddon("AutoLayer", "AceConsole-3.0", "AceEvent-3.0")
addonTable.AceGUI = LibStub("AceGUI-3.0")
local minimap_icon = LibStub("LibDBIcon-1.0")

addonTable.icons = {
	enabled = [[Interface\AddOns\AutoLayer\Textures\AutoLayer_enabled_icon]],
	disabled = [[Interface\AddOns\AutoLayer\Textures\AutoLayer_disabled_icon]],
}

---@diagnostic disable-next-line: duplicate-set-field
function AutoLayer:OnInitialize()
	LibStub("AceConfig-3.0"):RegisterOptionsTable("AutoLayer", addonTable.options)
	LibStub("AceConfigDialog-3.0"):AddToBlizOptions("AutoLayer")
	self.db = LibStub("AceDB-3.0"):New("AutoLayerDB", addonTable.defaults)
	self:RunMigrations()

	-- Modern API for adding options
	local AceConfigDialog = LibStub("AceConfigDialog-3.0")
	AceConfigDialog:SetDefaultSize("AutoLayer", 600, 500)

	-- Register slash commands
	self:RegisterChatCommand("autolayer", function(input)
		if input == "" then
			AceConfigDialog:Open("AutoLayer")
		else
			AutoLayer:SlashCommand(input)
		end
	end)

	if self.db.profile.layerSegments then
		if addonTable.flavor == "bcc" then
			addonTable.currentLayerZone = self:GetLayerZone()
		else
			addonTable.currentLayerSegment = self:GetLayerSegment()
		end
	elseif addonTable.flavor == "bcc" then
		addonTable.currentLayerZone = self:GetLayerZone()
	end

	---@diagnostic disable-next-line: missing-fields
	local bunnyLDB = LibStub("LibDataBroker-1.1"):NewDataObject("AutoLayer", {
		type = "data source",
		text = "AutoLayer",
		icon = addonTable.icons.enabled,

		-- listen for right click
		OnClick = function(_, button)
			if button == "LeftButton" then
				AutoLayer:Toggle()
			elseif button == "RightButton" then
				AutoLayer:HopGUI()
			end
		end,

		OnTooltipShow = function(tooltip)
			tooltip:AddLine("AutoLayer")
			tooltip:AddLine("Left-click to toggle AutoLayer")
			tooltip:AddLine("Right-click to hop layers")
			tooltip:AddLine("Layered " .. self.db.profile.layered .. " times")

			if addonTable.compat.isForever then
				local currentLayer = AutoLayer:getCurrentLayer()
				if addonTable.util.IsKnownLayer(currentLayer) then
					tooltip:AddLine("Layer sample: " .. tostring(currentLayer))
				else
					tooltip:AddLine("Layer sample: unknown, target a creature")
				end
			elseif addonTable.hasNWB then
				local currentLayer = AutoLayer:getCurrentLayer()
				if not addonTable.util.IsKnownLayer(currentLayer) then
					tooltip:AddLine("Current layer: unknown, target an NPC")
				else
					tooltip:AddLine("Current layer: " .. tostring(currentLayer))
				end
			end

			if addonTable.flavor == "bcc" then
				local currentZone = addonTable.currentLayerZone
				if currentZone and currentZone ~= "0" then
					tooltip:AddLine("Layer zone: " .. AutoLayer:GetLayerZoneName(currentZone))
				end
			elseif addonTable.currentLayerSegment then
				tooltip:AddLine("Layer segment: " .. addonTable.layerSegments[addonTable.currentLayerSegment])
			end
		end,
	})

	addonTable.bunnyLDB = bunnyLDB
	minimap_icon:Register("AutoLayer", bunnyLDB, self.db.profile.minimap)

	self:SyncRuntimeState()
	self:StartSendPump()
	self:StartLayerDirectory()
end

function AutoLayer:SlashCommand(input)
	local command = self:GetArgs(input, 1)

	if command == "help" then
		return AutoLayer:SlashCommandHelp()
	elseif command == "req" then
		return AutoLayer:SlashCommandRequest(input)
	elseif command == "hop" then
		return AutoLayer:SlashCommandHop()
	elseif command == "status" then
		return AutoLayer:SlashCommandStatus()
	elseif command == "stats" then
		return AutoLayer:SlashCommandStats()
	else
		return self:Print("Unknown command " .. command .. ". Type /autolayer help for a list of commands.")
	end
end

function AutoLayer:SlashCommandHelp()
	self:Print("AutoLayer Slash Commands:")
	self:Print("/autolayer - Open the AutoLayer settings GUI.")
	self:Print("/autolayer hop - Open the Layer Hopper window.")
	self:Print("/autolayer status - Show runtime addon status and queue state.")
	self:Print("/autolayer stats - Show lifetime and session activity counters.")
	self:Print("/autolayer req [layers] - Send a layer hop request via chat. '[layers]' is a comma-separated list of layer numbers to request. If omitted, requests all layers except the current one.")
end

function AutoLayer:DebugPrint(...)
	if self.db.profile.debug then
		self:Print(...)
	end
end
