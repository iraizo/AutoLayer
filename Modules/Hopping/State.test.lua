-- Run from the repo root: lua5.1 Modules/Hopping/State.test.lua

local addonTable = { hopping = {} }
local chunk = assert(loadfile("Modules/Hopping/State.lua"))
chunk("AutoLayer", addonTable)
local hop = addonTable.hopping

local passed, failed = 0, 0

local function reset()
	hop.selected_layers = {}
	hop.send = nil
	hop.sendDisabled = false
	addonTable.pendingManualLayerRequest = nil
end

local function test(name, fn)
	reset()
	local ok, err = pcall(fn)
	if ok then
		passed = passed + 1
		print("PASS " .. name)
	else
		failed = failed + 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end

test("setLayerSelected stores one entry for the numeric and string form of a layer", function()
	hop.setLayerSelected(3, true)
	hop.setLayerSelected("3", true)
	assert(#hop.selected_layers == 1, "expected 1 entry, got " .. #hop.selected_layers)
	assert(hop.selected_layers[1] == "3", "expected \"3\", got " .. tostring(hop.selected_layers[1]))
	assert(hop.isLayerSelected(3) and hop.isLayerSelected("3"))
end)

test("setLayerSelected removes a layer whether it was added as a number or a string", function()
	hop.setLayerSelected(2, true)
	hop.setLayerSelected("2", false)
	assert(#hop.selected_layers == 0 and not hop.isLayerSelected(2), "numeric add, string remove")

	hop.setLayerSelected("2", true)
	hop.setLayerSelected(2, false)
	assert(#hop.selected_layers == 0 and not hop.isLayerSelected("2"), "string add, numeric remove")
end)

test("getSendButtonText follows pending, disabled, empty, and count priority", function()
	assert(hop.getSendButtonText() == "Request Any Layer")
	hop.setLayerSelected(1, true)
	hop.setLayerSelected(2, true)
	assert(hop.getSendButtonText() == "Send Layer Request (2)")
	hop.sendDisabled = true
	assert(hop.getSendButtonText() == "Request Sent")
	addonTable.pendingManualLayerRequest = {}
	assert(hop.getSendButtonText() == "Waiting for Chat...")
end)

test("pruneLayerSelection drops unavailable layers and keeps the rest", function()
	for _, layer in ipairs({1, 2, 3}) do
		hop.setLayerSelected(layer, true)
	end
	hop.pruneLayerSelection({1, 3})
	assert(#hop.selected_layers == 2, "expected 2 entries, got " .. #hop.selected_layers)
	assert(hop.selected_layers[1] == "1" and hop.selected_layers[2] == "3")
	assert(not hop.isLayerSelected(2))

	-- An empty layer list means "no data yet", not "nothing is available".
	hop.pruneLayerSelection({})
	assert(#hop.selected_layers == 2 and hop.isLayerSelected(1) and hop.isLayerSelected(3))
end)

test("clearLayerSelection empties the selection for both layer forms", function()
	hop.setLayerSelected(1, true)
	hop.setLayerSelected("4", true)
	hop.clearLayerSelection()
	assert(#hop.selected_layers == 0)
	assert(not hop.isLayerSelected(1) and not hop.isLayerSelected("4"))
end)

test("setSendButtonDisabled updates the remembered state, the widget, and its text", function()
	local button = {
		SetText = function(self, text)
			self.text = text
		end,
		SetDisabled = function(self, disabled)
			self.disabled = disabled
		end,
	}
	hop.send = button
	hop.setLayerSelected(1, true)

	hop.setSendButtonDisabled(true)
	assert(hop.sendDisabled == true and button.disabled == true)
	assert(button.text == "Request Sent")

	hop.setSendButtonDisabled(false)
	assert(hop.sendDisabled == false and button.disabled == false)
	assert(button.text == "Send Layer Request (1)")
end)

print(string.format("state_test: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
