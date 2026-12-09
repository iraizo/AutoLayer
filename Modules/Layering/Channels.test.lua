-- Run from the repo root: lua5.1 Modules/Layering/Channels.test.lua

local DEFAULTS = { "General - Test", "Trade - Test", "LocalDefense - Test", "LookingForGroup" }

local function findSlot(channels, name)
	local lower = string.lower(name)
	for slot, joined in pairs(channels) do
		if string.lower(joined) == lower then
			return slot
		end
	end
	return 0
end

local function countChannels(channels)
	local count = 0
	for _ in pairs(channels) do
		count = count + 1
	end
	return count
end

local function assertSlots(channels, expected)
	for slot = 1, #expected do
		assert(
			channels[slot] == expected[slot],
			"slot " .. slot .. ": expected " .. tostring(expected[slot]) .. ", got " .. tostring(channels[slot])
		)
	end
	for slot in pairs(channels) do
		assert(slot <= #expected, "unexpected channel in slot " .. slot)
	end
end

-- Loads a fresh module instance against a fake client. Every test gets its own channel map, timer
-- queue and event handlers, so no state leaks between cases.
local function loadModule(opts)
	opts = opts or {}

	local ctx = {
		now = 1000,
		channels = {}, -- numeric slot -> channel name
		timers = {},
		handlers = {},
		leaveQueue = {},
		temporaryJoins = {},
		permanentJoins = {},
		leaves = {},
		swaps = {},
		prints = {},
		sent = {},
		hash = 0,
	}

	local env = setmetatable({}, { __index = _G })
	env._G = env

	env.GetChannelName = function(key)
		if type(key) == "number" then
			local name = ctx.channels[key]
			if name then
				return key, name
			end
			return 0, nil
		end
		local slot = findSlot(ctx.channels, key)
		if slot == 0 then
			return 0, nil
		end
		return slot, ctx.channels[slot]
	end

	env.GetTime = function()
		return ctx.now
	end
	env.time = function()
		return math.floor(ctx.now)
	end

	env.C_Timer = {
		After = function(delay, fn)
			ctx.timers[#ctx.timers + 1] = { at = ctx.now + delay, fn = fn }
		end,
		NewTicker = function(_, fn)
			return { cancel = function() end }
		end,
	}

	env.C_ChatInfo = {
		SwapChatChannelsByChannelIndex = function(a, b)
			ctx.swaps[#ctx.swaps + 1] = { a, b }
			ctx.channels[a], ctx.channels[b] = ctx.channels[b], ctx.channels[a]
		end,
	}

	-- Distinct table per numbered slot, so a colour can be traced back to its original channel.
	env.ChatTypeInfo = {}
	for i = 1, 64 do
		env.ChatTypeInfo["CHANNEL" .. i] = { id = i }
	end

	env.GetRealmName = function()
		return "Test"
	end
	env.C_DateAndTime = {
		GetCurrentCalendarTime = function()
			return { year = 2024, month = 6, monthDay = 15 }
		end,
	}

	env.JoinTemporaryChannel = function(name)
		ctx.temporaryJoins[#ctx.temporaryJoins + 1] = name
		local max = 0
		for slot in pairs(ctx.channels) do
			if slot > max then
				max = slot
			end
		end
		ctx.channels[max + 1] = name
	end
	env.JoinChannelByName = function(name)
		ctx.permanentJoins[#ctx.permanentJoins + 1] = name
	end
	env.JoinPermanentChannel = function(name)
		ctx.permanentJoins[#ctx.permanentJoins + 1] = name
	end
	env.LeaveChannelByName = function(name)
		ctx.leaves[#ctx.leaves + 1] = name
		ctx.leaveQueue[#ctx.leaveQueue + 1] = name
	end

	env.DEFAULT_CHAT_FRAME = { GetID = function() return 1 end }
	env.ChatThrottleLib = {
		SendChatMessage = function(_, _, _, _, _, _, channelNumber)
			ctx.sent[#ctx.sent + 1] = channelNumber
		end,
	}

	local libDeflate = {
		Adler32 = function(_, input)
			ctx.hash = ctx.hash + 1
			return ctx.hash * 0x00010001 + #input
		end,
	}
	env.LibStub = function()
		return libDeflate
	end

	local addonTable = {
		compat = {
			isForever = opts.isForever or false,
			CanAccess = function()
				return true
			end,
		},
		send_queue = {},
		hasNWB = true,
	}

	local AutoLayer = { db = { profile = { enabled = true, debug = false } } }
	function AutoLayer:Print(message)
		ctx.prints[#ctx.prints + 1] = message
	end
	function AutoLayer:DebugPrint(message)
		if self.db.profile.debug then
			ctx.prints[#ctx.prints + 1] = message
		end
	end
	function AutoLayer:addNWBToAddonTable() end
	function AutoLayer:RegisterEvent(event, method)
		ctx.handlers[event] = method
	end
	env.AutoLayer = AutoLayer

	local chunk = assert(loadfile("Modules/Layering/Channels.lua"))
	setfenv(chunk, env)
	chunk("AutoLayer", addonTable)

	ctx.addonTable = addonTable
	ctx.module = addonTable.layerChannels
	ctx.AutoLayer = AutoLayer
	ctx.env = env
	return ctx
end

-- Runs the load-time 0.1 s callback that generates the day's channel names.
local function initModule(ctx)
	assert(#ctx.timers == 1, "expected only the init timer at load")
	local timer = table.remove(ctx.timers, 1)
	ctx.now = timer.at
	timer.fn()
end

-- Advances the clock and runs every timer that comes due, including timers they schedule.
local function advance(ctx, delta)
	ctx.now = ctx.now + delta
	local guard = 0
	while true do
		local nextTimer, nextIndex
		for i, timer in ipairs(ctx.timers) do
			if timer.at <= ctx.now and (not nextTimer or timer.at < nextTimer.at) then
				nextTimer, nextIndex = timer, i
			end
		end
		if not nextTimer then
			return
		end
		table.remove(ctx.timers, nextIndex)
		guard = guard + 1
		assert(guard < 100, "timer cascade")
		nextTimer.fn()
	end
end

local fireEvent

-- Simulates the server completing the queued leaves, then the client's channel-list update.
local function flushLeaves(ctx)
	local queue = ctx.leaveQueue
	ctx.leaveQueue = {}
	for _, name in ipairs(queue) do
		local slot = findSlot(ctx.channels, name)
		if slot > 0 then
			ctx.channels[slot] = nil
		end
	end
	fireEvent(ctx, "CHANNEL_UI_UPDATE")
end

fireEvent = function(ctx, event)
	local method = ctx.handlers[event]
	assert(method, "no handler registered for " .. event)
	ctx.AutoLayer[method](ctx.AutoLayer, event)
end

local passed, failed = 0, 0

local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed = passed + 1
		print("PASS " .. name)
	else
		failed = failed + 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end

test("misordered login order: defaults keep 1-4 and layer channels move behind", function()
	local ctx = loadModule()
	initModule(ctx)
	local list = ctx.module.list()

	ctx.channels[1] = list[1]
	ctx.channels[2] = list[2]
	ctx.channels[3] = DEFAULTS[1]
	ctx.channels[4] = DEFAULTS[2]
	ctx.channels[5] = DEFAULTS[3]
	ctx.channels[6] = DEFAULTS[4]

	local swaps = ctx.module.reorder()
	assert(swaps == 4, "expected 4 swaps, got " .. tostring(swaps))
	assertSlots(ctx.channels, { DEFAULTS[1], DEFAULTS[2], DEFAULTS[3], DEFAULTS[4], list[1], list[2] })
	assert(#ctx.swaps == 4)
end)

test("already ordered list is left alone", function()
	local ctx = loadModule()
	initModule(ctx)
	local list = ctx.module.list()

	for i = 1, 4 do
		ctx.channels[i] = DEFAULTS[i]
	end
	ctx.channels[5] = list[1]
	ctx.channels[6] = list[2]

	assert(ctx.module.reorder() == 0)
	assert(#ctx.swaps == 0)
	assertSlots(ctx.channels, { DEFAULTS[1], DEFAULTS[2], DEFAULTS[3], DEFAULTS[4], list[1], list[2] })
end)

test("front-hole migration: cached layer channels are purged, rejoined temporarily, then compacted", function()
	local ctx = loadModule()
	initModule(ctx)
	local list = ctx.module.list()

	for i = 1, 4 do
		ctx.channels[i] = list[i]
	end
	for i = 1, 4 do
		ctx.channels[4 + i] = DEFAULTS[i]
	end

	assert(ctx.module.purgeCached() == true)
	assert(#ctx.leaves == 4, "expected 4 leaves, got " .. tostring(#ctx.leaves))
	flushLeaves(ctx)

	assert(countChannels(ctx.channels) == 4, "cached layer channels must be gone")
	assert(ctx.channels[1] == nil, "front slot should be empty after the purge")
	assert(ctx.channels[5] == DEFAULTS[1])

	advance(ctx, 4)
	ctx.module.join()
	assert(#ctx.temporaryJoins == 4, "expected 4 temporary joins, got " .. tostring(#ctx.temporaryJoins))
	assert(#ctx.permanentJoins == 0, "joins must not persist to chat-cache.txt")
	for _, name in ipairs(list) do
		assert(findSlot(ctx.channels, name) > 4, "layer channel not behind the defaults: " .. name)
	end

	local swaps = ctx.module.reorder()
	assert(swaps == 8, "expected 8 swaps, got " .. tostring(swaps))
	assertSlots(ctx.channels, { DEFAULTS[1], DEFAULTS[2], DEFAULTS[3], DEFAULTS[4], list[1], list[2], list[3], list[4] })
end)

test("Forever never swaps", function()
	local ctx = loadModule({ isForever = true })
	initModule(ctx)
	local list = ctx.module.list()

	ctx.channels[1] = list[1]
	ctx.channels[2] = list[2]
	ctx.channels[3] = DEFAULTS[1]
	ctx.channels[4] = DEFAULTS[2]
	ctx.channels[5] = DEFAULTS[3]
	ctx.channels[6] = DEFAULTS[4]

	assert(ctx.module.reorder() == 0)
	assert(#ctx.swaps == 0)
	assertSlots(ctx.channels, { list[1], list[2], DEFAULTS[1], DEFAULTS[2], DEFAULTS[3], DEFAULTS[4] })
end)

test("temporary joins are not purged by channel updates", function()
	local ctx = loadModule()
	initModule(ctx)
	local list = ctx.module.list()

	ctx.channels[1] = DEFAULTS[1]
	advance(ctx, 4)
	ctx.module.join()
	assert(#ctx.temporaryJoins == 4, "expected 4 temporary joins, got " .. tostring(#ctx.temporaryJoins))

	assert(ctx.module.purgeCached() == false)
	fireEvent(ctx, "CHANNEL_UI_UPDATE")
	fireEvent(ctx, "CHANNEL_UI_UPDATE")
	assert(#ctx.leaves == 0, "temporary joins must never be left")
	for _, name in ipairs(list) do
		assert(findSlot(ctx.channels, name) > 0, "temporary join was dropped: " .. name)
	end
end)

test("joins wait for the zone channels to settle", function()
	local ctx = loadModule()
	initModule(ctx)

	ctx.channels[1] = DEFAULTS[1]
	fireEvent(ctx, "PLAYER_ENTERING_WORLD")
	advance(ctx, 1)
	ctx.module.join()
	assert(#ctx.temporaryJoins == 0, "joined before the settle delay")

	advance(ctx, 2)
	ctx.module.join()
	assert(#ctx.temporaryJoins == 4, "expected 4 temporary joins, got " .. tostring(#ctx.temporaryJoins))
end)

test("old hashed layer channels are left", function()
	local ctx = loadModule()
	initModule(ctx)

	ctx.channels[1] = "layerdeadbeef"
	ctx.channels[2] = DEFAULTS[1]

	assert(ctx.module.purgeCached() == true)
	assert(#ctx.leaves == 1, "expected 1 leave, got " .. tostring(#ctx.leaves))
	assert(ctx.leaves[1] == "layerdeadbeef")
end)

test("colours follow the channel names", function()
	local ctx = loadModule()
	initModule(ctx)
	local list = ctx.module.list()

	ctx.channels[1] = list[1]
	ctx.channels[2] = list[2]
	ctx.channels[3] = DEFAULTS[1]
	ctx.channels[4] = DEFAULTS[2]
	ctx.channels[5] = DEFAULTS[3]
	ctx.channels[6] = DEFAULTS[4]

	ctx.module.reorder()
	assert(ctx.env.ChatTypeInfo["CHANNEL1"].id == 3, "General must keep its colour at /1")
	assert(ctx.env.ChatTypeInfo["CHANNEL2"].id == 4)
	assert(ctx.env.ChatTypeInfo["CHANNEL3"].id == 5)
	assert(ctx.env.ChatTypeInfo["CHANNEL4"].id == 6)
	assert(ctx.env.ChatTypeInfo["CHANNEL5"].id == 1, "the layer channel must keep its colour at /5")
	assert(ctx.env.ChatTypeInfo["CHANNEL6"].id == 2)
end)

test("channel events reorder after the join without re-purging", function()
	local ctx = loadModule()
	initModule(ctx)
	local list = ctx.module.list()

	for i = 1, 4 do
		ctx.channels[i] = list[i]
	end
	for i = 1, 4 do
		ctx.channels[4 + i] = DEFAULTS[i]
	end

	assert(ctx.module.purgeCached() == true)
	flushLeaves(ctx)
	advance(ctx, 4)
	ctx.module.join()
	assert(#ctx.temporaryJoins == 4, "expected 4 temporary joins, got " .. tostring(#ctx.temporaryJoins))

	advance(ctx, 1) -- let the join post-check run
	local leaves = #ctx.leaves
	fireEvent(ctx, "CHANNEL_UI_UPDATE")
	assert(#ctx.leaves == leaves, "the update re-purged a temporary join")

	advance(ctx, 2) -- the debounced reorder
	assertSlots(ctx.channels, { DEFAULTS[1], DEFAULTS[2], DEFAULTS[3], DEFAULTS[4], list[1], list[2], list[3], list[4] })
end)

print(string.format("channels_test: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
