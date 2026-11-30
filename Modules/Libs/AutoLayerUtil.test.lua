-- Run from the repo root: lua5.1 Modules/Libs/AutoLayerUtil.test.lua

local addonTable = {}
for _, name in ipairs({
	"Init.lua",
	"Text.lua",
	"Matching.lua",
	"Nwb.lua",
	"Maps.lua",
	"Protocol.lua",
	"Identity.lua",
	"Directory.lua",
}) do
	local chunk = assert(loadfile("Modules/Libs/AutoLayerUtil/" .. name))
	chunk("AutoLayer", addonTable)
end
local util = addonTable.util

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

local function assertLayers(actual, expected, label)
	assert(#actual == #expected, (label or "") .. " expected " .. #expected .. " layers, got " .. #actual)
	for i = 1, #expected do
		assert(actual[i] == expected[i], (label or "") .. " layer " .. i .. " expected " .. expected[i] .. ", got " .. tostring(actual[i]))
	end
end

test("NWB <= 3.41 flat layer data is numbered 1..N", function()
	local layers = {
		[1453] = {rendTimer = 0},
		[1454] = {rendTimer = 0},
		[1455] = {rendTimer = 0},
	}
	assertLayers(util.GetNWBLayerNumbers(layers, 1), {1, 2, 3})
end)

test("NWB 3.48 nested layer data counts only the requested world", function()
	local layers = {
		[1] = {
			[1453] = {rendTimer = 0},
			[1454] = {rendTimer = 0},
		},
		[2] = {
			[1948] = {rendTimer = 0},
		},
	}
	assertLayers(util.GetNWBLayerNumbers(layers, 1), {1, 2}, "Azeroth")
	assertLayers(util.GetNWBLayerNumbers(layers, 2), {1}, "Outland")
	assertLayers(util.GetNWBLayerNumbers(layers, 3), {}, "unknown world")
	assertLayers(util.GetNWBLayerNumbers(layers, nil), {}, "no world")
end)

test("empty or missing NWB layer data yields no layers", function()
	assertLayers(util.GetNWBLayerNumbers(nil), {})
	assertLayers(util.GetNWBLayerNumbers({}), {})
	assertLayers(util.GetNWBLayerNumbers({[1] = {}, [2] = {}}, 1), {})
end)

test("NWB storage resolves from the current segment", function()
	local nested = {
		[1] = {[1454] = {}},
		[2] = {[1955] = {}},
	}
	assert(util.GetNWBStorageID(nested, nil, "AZ") == 1)
	assert(util.GetNWBStorageID(nested, nil, "OL") == 2)
end)

test("NWB storage falls back to NWB_CurrentLayerZoneID when the segment is unknown", function()
	local nested = {
		[1] = {[1454] = {}},
		[2] = {[1955] = {}},
	}
	assert(util.GetNWBStorageID(nested, 1955, nil) == 2)
	assert(util.GetNWBStorageID(nested, 1454, nil) == 1)
	assert(util.GetNWBStorageID(nested, 9999, nil) == 1)
	assert(util.GetNWBStorageID(nested, nil, nil) == 1)
end)

test("NWB segment wins over a stale NWB_CurrentLayerZoneID", function()
	local nested = {
		[1] = {[1454] = {}},
		[2] = {[1955] = {}},
	}
	assert(util.GetNWBStorageID(nested, 1955, "AZ") == 1)
end)

local SEGMENT_MAP_IDS = {AZ = 947, OL = 1945}

local function mapInfoGetter(parents)
	return function(mapID)
		local parent = parents[mapID]
		if parent == nil then
			return nil
		end
		return {mapID = mapID, parentMapID = parent}
	end
end

test("layer segment matches a zone nested under a continent", function()
	local parents = {[1420] = 1415, [1415] = 947, [947] = 0}
	assert(util.ResolveLayerSegment(1420, mapInfoGetter(parents), SEGMENT_MAP_IDS, {}) == "AZ")
end)

test("layer segment matches a segment root with no parent", function()
	local getMapInfo = function()
		error("the segment root must match before asking for map info")
	end
	assert(util.ResolveLayerSegment(947, getMapInfo, SEGMENT_MAP_IDS, {}) == "AZ")
	assert(util.ResolveLayerSegment(1945, getMapInfo, SEGMENT_MAP_IDS, {}) == "OL")
end)

test("layer segment uses the nearest override on the parent chain", function()
	local parents = {[1941] = 1415, [1415] = 947, [947] = 0}
	assert(util.ResolveLayerSegment(1941, mapInfoGetter(parents), SEGMENT_MAP_IDS, {[1941] = "OL"}) == "OL")
	assert(util.ResolveLayerSegment(1941, mapInfoGetter(parents), SEGMENT_MAP_IDS, {[1415] = "OL"}) == "OL")
end)

test("layer segment resolves a top-level Forever map through its override", function()
	assert(util.ResolveLayerSegment(2521, mapInfoGetter({[2521] = 947, [947] = 0}), SEGMENT_MAP_IDS, {[2521] = "ZI"}) == "ZI")
	assert(util.ResolveLayerSegment(2665, mapInfoGetter({[2665] = 0}), SEGMENT_MAP_IDS, {[2665] = "ZI"}) == "ZI")
end)

test("layer segment stops cleanly for nil, zero, missing maps and unclassified maps", function()
	local parents = {[1420] = 1415, [1415] = 947, [947] = 0}
	local getMapInfo = mapInfoGetter(parents)
	assert(util.ResolveLayerSegment(nil, getMapInfo, SEGMENT_MAP_IDS, {}) == nil)
	assert(util.ResolveLayerSegment(0, getMapInfo, SEGMENT_MAP_IDS, {}) == nil)
	assert(util.ResolveLayerSegment(2999, getMapInfo, SEGMENT_MAP_IDS, {}) == nil)
	assert(util.ResolveLayerSegment(1415, mapInfoGetter({[1415] = 0}), SEGMENT_MAP_IDS, {}) == nil)
end)

test("layer segment does not loop forever on a cyclic parent chain", function()
	local parents = {[100] = 101, [101] = 100}
	assert(util.ResolveLayerSegment(100, mapInfoGetter(parents), SEGMENT_MAP_IDS, {}) == nil)
end)

test("layer segment uses an override even when that map row is missing", function()
	-- Forever can ship a child row whose parent ID (e.g. the Ruins of Lordaeron orphan) has no
	-- GetMapInfo entry; the override must short-circuit the walk before map info is requested.
	local parents = {[998] = 908}
	assert(util.ResolveLayerSegment(998, mapInfoGetter(parents), SEGMENT_MAP_IDS, {[908] = "AZ"}) == "AZ")
end)

test("only world, continent and zone maps can report an unclassified segment", function()
	assert(util.IsOpenWorldMapType(1) == true, "world")
	assert(util.IsOpenWorldMapType(2) == true, "continent")
	assert(util.IsOpenWorldMapType(3) == true, "zone")
	assert(util.IsOpenWorldMapType(nil) == false, "nil")
	for _, mapType in ipairs({0, 4, 5, 6}) do
		assert(util.IsOpenWorldMapType(mapType) == false, "map type " .. mapType)
	end
end)

test("NWB database lookup uses realm and faction", function()
	local layers = {[1] = {[1454] = {}}}
	local db = {
		global = {
			["My Realm"] = {
				Horde = {layers = layers},
				Alliance = {},
			},
		},
	}
	assert(util.GetNWBLayerTable(db, "My Realm", "Horde") == layers)
	assert(util.GetNWBLayerTable(db, "My Realm", "Alliance") == nil)
	assert(util.GetNWBLayerTable(db, "Other Realm", "Horde") == nil)
	assert(util.GetNWBLayerTable(nil, "My Realm", "Horde") == nil)
end)

test("nested layout is detected regardless of key order or non-numeric keys", function()
	local layers = {
		version = "3.48",
		[1] = {[1453] = {}, [1454] = {}},
		[2] = {[1948] = {}},
	}
	for _ = 1, 20 do
		assertLayers(util.GetNWBLayerNumbers(layers, 1), {1, 2}, "Azeroth")
		assertLayers(util.GetNWBLayerNumbers(layers, 2), {1}, "Outland")
	end
end)

test("MessagePattern captures the name from a plain %s template", function()
	local pattern = util.MessagePattern("Cannot find player '%s'.")
	assert(("Cannot find player 'Bob'."):match(pattern) == "Bob")
	assert(("Cannot find player 'Bob-Azjol-Nerub'."):match(pattern) == "Bob-Azjol-Nerub")
	assert(("Cannot find player 'Bob'. extra"):match(pattern) == nil, "must be anchored")
	assert(("You cannot find player 'Bob'."):match(pattern) == nil, "must be anchored")
end)

test("MessagePattern matches template punctuation literally", function()
	local pattern = util.MessagePattern("Spieler (%s) nicht gefunden.")
	assert(("Spieler (Bob) nicht gefunden."):match(pattern) == "Bob")
	assert(("Spieler Bob nicht gefunden!"):match(pattern) == nil)
	assert(("Spieler (Bob) nicht gefundenX"):match(pattern) == nil, "'.' must not be a wildcard")
end)

test("ResolveZoneMapID returns a zone map unchanged", function()
	local getMapInfo = function(mapID)
		return ({ [1440] = { mapType = 3, parentMapID = 1414 } })[mapID]
	end
	assert(util.ResolveZoneMapID(1440, getMapInfo) == 1440)
end)

test("ResolveZoneMapID walks a town up to its zone", function()
	local maps = {
		[9001] = { mapType = 5, parentMapID = 1440 }, -- micro map, e.g. a town
		[1440] = { mapType = 3, parentMapID = 1414 }, -- Ashenvale
		[1414] = { mapType = 2, parentMapID = 947 }, -- Kalimdor
	}
	assert(util.ResolveZoneMapID(9001, function(mapID) return maps[mapID] end) == 1440)
end)

test("ResolveZoneMapID returns nil above zone level and for unreadable maps", function()
	local maps = {
		[1414] = { mapType = 2, parentMapID = 947 },
		[947] = { mapType = 1, parentMapID = 0 },
		[7777] = { mapType = 6 }, -- orphan with no parent
	}
	local getMapInfo = function(mapID) return maps[mapID] end
	assert(util.ResolveZoneMapID(1414, getMapInfo) == nil, "continent")
	assert(util.ResolveZoneMapID(7777, getMapInfo) == nil, "orphan without a zone")
	assert(util.ResolveZoneMapID(nil, getMapInfo) == nil, "no map")
	assert(util.ResolveZoneMapID(0, getMapInfo) == nil, "map 0")
	assert(util.ResolveZoneMapID(1234, getMapInfo) == nil, "unknown map")
end)

test("ResolveZoneMapID does not treat a dungeon or orphan as its parent zone", function()
	local maps = {
		[5001] = { mapType = 4, parentMapID = 1440 }, -- dungeon listed under a zone
		[6001] = { mapType = 6, parentMapID = 1440 }, -- orphan with a parent set
		[1440] = { mapType = 3, parentMapID = 1414 },
	}
	local getMapInfo = function(mapID) return maps[mapID] end
	assert(util.ResolveZoneMapID(5001, getMapInfo) == nil, "dungeon")
	assert(util.ResolveZoneMapID(6001, getMapInfo) == nil, "orphan")
end)

test("ResolveZoneMapID stops on a cyclic or truncated parent chain", function()
	local cyclic = {
		[7001] = { mapType = 5, parentMapID = 7002 },
		[7002] = { mapType = 5, parentMapID = 7001 },
	}
	assert(util.ResolveZoneMapID(7001, function(mapID) return cyclic[mapID] end) == nil, "cycle")

	local truncated = {
		[8001] = { mapType = 5 }, -- micro map without a parent
	}
	assert(util.ResolveZoneMapID(8001, function(mapID) return truncated[mapID] end) == nil, "missing parent")
end)

test("zone header encodes map IDs without digits", function()
	for _, zoneID in ipairs({1, 1440, 2521, 2524, 2665, 456975}) do
		local header = util.BuildZoneHeader(zoneID)
		assert(header ~= nil, "expected a header for " .. zoneID)
		assert(header:match("^<ALZ%u%u%u%u> $"), "unexpected header " .. header)
		assert(not header:find("%d"), "header must not contain digits")
		local parsed, body = util.ParseZoneHeader(header .. "inv layer 1")
		assert(parsed == zoneID, "round trip " .. zoneID)
		assert(body == "inv layer 1", "body")
	end
end)

test("zone header rejects unknown or out-of-range map IDs", function()
	assert(util.BuildZoneHeader(nil) == nil)
	assert(util.BuildZoneHeader(0) == nil)
	assert(util.BuildZoneHeader(456976) == nil)
	assert(util.DecodeZoneID("AAAA") == nil, "zero")
	assert(util.DecodeZoneID("ABC") == nil, "short")
	assert(util.DecodeZoneID("ABC1") == nil, "digit")
	assert(util.ParseZoneHeader("inv layer 1") == nil)
	assert(util.ParseZoneHeader("<ALZAAAA> inv layer 1") == nil)
end)

test("ResolveZoneMapID applies Forever zone overrides", function()
	local maps = {
		[2521] = { mapType = 4, parentMapID = 947 },
		[2665] = { mapType = 3, parentMapID = 0 },
	}
	local getMapInfo = function(mapID) return maps[mapID] end
	local overrides = { [2521] = 2521, [2524] = 2524, [2665] = 2521 }
	assert(util.ResolveZoneMapID(2521, getMapInfo, overrides) == 2521)
	assert(util.ResolveZoneMapID(2524, getMapInfo, overrides) == 2524, "missing row")
	assert(util.ResolveZoneMapID(2665, getMapInfo, overrides) == 2521, "duplicate row")
	assert(util.ResolveZoneMapID(2521, getMapInfo) == nil, "no override")
	assert(util.ResolveZoneMapID(0, getMapInfo, overrides) == nil)
end)

test("Forever group action only leaves correlated wrong-zone groups", function()
	local NIL = {}
	local function action(overrides)
		local opts = {
			forever = true,
			isLeader = false,
			inviteCorrelated = true,
			leaveWrongZone = true,
			warningsEnabled = true,
			playerZone = 1440,
			leaderZone = 1441,
		}
		for key, value in pairs(overrides or {}) do
			if value == NIL then
				opts[key] = nil
			else
				opts[key] = value
			end
		end
		return util.GetForeverGroupAction(opts)
	end

	assert(action() == "leave")
	assert(action({leaveWrongZone = false}) == "warn")
	assert(action({leaveWrongZone = false, warningsEnabled = false}) == "none")
	assert(action({warningsEnabled = false}) == "leave")
	assert(action({isLeader = true}) == "none")
	assert(action({inviteCorrelated = false}) == "none")
	assert(action({leaderZone = NIL}) == "retry")
	assert(action({playerZone = NIL}) == "retry")
	assert(action({playerZone = 1440, leaderZone = 1440}) == "warn")
	assert(action({playerZone = 1440, leaderZone = 1440, warningsEnabled = false}) == "none")
	assert(action({forever = false}) == "none")
end)

test("LayerSwap route tag strips zone, avoid, rules and position", function()
	local body, meta = util.ParseLayerSwapRouteTag("inv layer <LS 1431 not 7088-2 r3 48.2,42.5>")
	assert(body == "inv layer", "body: " .. tostring(body))
	assert(not body:find("%d"), "body must not contain digits")
	assert(type(meta) == "table", "metadata must be a table")
	assert(meta.zoneID == 1431, "zoneID: " .. tostring(meta.zoneID))
end)

test("LayerSwap route tag with no content strips and returns empty metadata", function()
	local body, meta = util.ParseLayerSwapRouteTag("<LS>")
	assert(body == "", "body: " .. tostring(body))
	assert(type(meta) == "table", "metadata must be a table")
	assert(meta.zoneID == nil, "zoneID must be nil")
end)

test("LayerSwap route tag leaves untagged messages byte-identical", function()
	local message = "inv layer 1431 not 7088-2"
	local body, meta = util.ParseLayerSwapRouteTag(message)
	assert(body == message, "body: " .. tostring(body))
	assert(meta == nil, "metadata must be nil")
	local nilBody, nilMeta = util.ParseLayerSwapRouteTag(nil)
	assert(nilBody == nil and nilMeta == nil, "nil message")
	local numberBody, numberMeta = util.ParseLayerSwapRouteTag(42)
	assert(numberBody == 42 and numberMeta == nil, "non-string message")
end)

test("LayerSwap route tag leaves an <ALZ...> header untouched", function()
	local body, meta = util.ParseLayerSwapRouteTag("<ALZAAAA> inv layer <LS 1431>")
	assert(body == "<ALZAAAA> inv layer", "body: " .. tostring(body))
	assert(meta.zoneID == 1431, "zoneID: " .. tostring(meta.zoneID))
	local plainBody, plainMeta = util.ParseLayerSwapRouteTag("<ALZAAAA> inv layer 1431")
	assert(plainBody == "<ALZAAAA> inv layer 1431", "header-only body: " .. tostring(plainBody))
	assert(plainMeta == nil, "header-only metadata: " .. tostring(plainMeta))
end)

test("LayerSwap route tag with no zone strips without metadata", function()
	local body, meta = util.ParseLayerSwapRouteTag("inv <LS want 7088-2>")
	assert(body == "inv", "body: " .. tostring(body))
	assert(meta.zoneID == nil, "zoneID: " .. tostring(meta.zoneID))
end)

test("LayerSwap route tag is removed before zone headers are parsed", function()
	local body, meta = util.ParseLayerSwapRouteTag("<LS 1431> <ALZAAAA> inv layer")
	assert(body == "<ALZAAAA> inv layer", "body: " .. tostring(body))
	assert(meta.zoneID == 1431, "zoneID: " .. tostring(meta.zoneID))
end)

test("LayerSwap route tag removes only the tag and keeps surrounding words", function()
	local body, meta = util.ParseLayerSwapRouteTag("inv layer <LS 1431> please")
	assert(body == "inv layer please", "body: " .. tostring(body))
	assert(meta.zoneID == 1431, "zoneID: " .. tostring(meta.zoneID))
	local leadingBody = util.ParseLayerSwapRouteTag("<LS 1431> inv layer")
	assert(leadingBody == "inv layer", "leading body: " .. tostring(leadingBody))
end)

test("LayerSwap route tag removes only the first duplicate tag", function()
	local body, meta = util.ParseLayerSwapRouteTag("inv layer <LS 1431> then <LS 1440>")
	assert(body == "inv layer then <LS 1440>", "body: " .. tostring(body))
	assert(meta.zoneID == 1431, "zoneID: " .. tostring(meta.zoneID))
end)

test("the first readable creature pins the layer sample until a reset", function()
	local decision = util.GetLayerIdentityDecision
	assert(decision({id = "1085744"}) == "set-provisional")
	assert(decision({id = "1085744", currentId = "1085744"}) == "stay")
	assert(decision({id = "14834636", currentId = "1085744"}) == "wait")
	assert(decision({id = "14834636", currentId = "1085744", matching = 5}) == "wait")
	assert(decision({id = nil}) == "wait")
	assert(decision(nil) == "wait")
end)

test("only a shard transfer after the invite proves a layer change", function()
	assert(util.DidLayerChange(100, 101) == true)
	assert(util.DidLayerChange(100, 99) == false)
	assert(util.DidLayerChange(100, nil) == false)
	assert(util.DidLayerChange(nil, 101) == false)
end)

test("shared observed unit ids show the same layer environment", function()
	assert(util.SharesObservedLayerId({ids = {["1085744"] = true}}, {ids = {["1085744"] = true}}) == true)
	assert(util.SharesObservedLayerId({ids = {["a"] = true, ["b"] = true}}, {ids = {["b"] = true}}) == true)
	assert(util.SharesObservedLayerId({ids = {["1085744"] = true}}, {ids = {["14834636"] = true}}) == false)
	assert(util.SharesObservedLayerId({ids = {}}, {ids = {}}) == false)
	assert(util.SharesObservedLayerId({}, {}) == false)
	assert(util.SharesObservedLayerId(nil, {ids = {}}) == false)
end)

test("creature GUID parses the raw layer id from component 5", function()
	local id, server, zoneUID = util.ParseCreatureLayerID("Creature-0-6843-0-8-12345-67890")
	assert(id == "8", "id: " .. tostring(id))
	assert(server == "6843", "server: " .. tostring(server))
	assert(zoneUID == "8", "zoneUID: " .. tostring(zoneUID))
end)

test("hexadecimal spawn ids from the live Forever client parse", function()
	local id, server, zoneUID = util.ParseCreatureLayerID("Creature-0-6868-0-11-1778-93B8CB1C46")
	assert(id == "11", "id: " .. tostring(id))
	assert(server == "6868", "server: " .. tostring(server))
	assert(zoneUID == "11", "zoneUID: " .. tostring(zoneUID))
	assert(util.ParseCreatureLayerID("Creature-0-6868-0-11-1766-FA3C5CE9C0") ~= nil, "hex spawn")
	assert(util.ParseCreatureLayerID("Vehicle-0-6868-0-11-1773-DDDB613D94") ~= nil, "vehicle hex spawn")
	local trailing = util.ParseCreatureLayerID("Creature-0-6868-0-11-1778-C72FD60DF5-123-456")
	assert(trailing == "11", "trailing fields: " .. tostring(trailing))
	assert(util.ParseCreatureLayerID("Creature-0-6868-0-11-1778-93B8CB1C46x") == nil, "trailing garbage after spawn")
end)

test("same raw layer on different backend servers shares one id", function()
	local grunt = util.ParseCreatureLayerID("Creature-0-57138-1-1085744-3296-3D35DCD8D0")
	local emissary = util.ParseCreatureLayerID("Creature-0-54986-1-1085744-15188-32C106A314")
	assert(grunt == "1085744", "grunt id: " .. tostring(grunt))
	assert(emissary == "1085744", "emissary id: " .. tostring(emissary))
end)

test("vehicle GUID parses the raw layer id from component 5", function()
	local id, server, zoneUID = util.ParseCreatureLayerID("Vehicle-0-6843-0-8-12345-67890")
	assert(id == "8", "id: " .. tostring(id))
	assert(server == "6843", "server: " .. tostring(server))
	assert(zoneUID == "8", "zoneUID: " .. tostring(zoneUID))
end)

test("a zero layer id is rejected", function()
	assert(util.ParseCreatureLayerID("Creature-0-6843-0-0-12345-67890") == nil)
	assert(util.ParseCreatureLayerID("Vehicle-0-6843-0-0-12345-67890") == nil)
end)

test("player and pet GUIDs are rejected", function()
	assert(util.ParseCreatureLayerID("Player-0-6843-0-8-12345-67890") == nil, "player")
	assert(util.ParseCreatureLayerID("Pet-0-6843-0-8-12345-67890") == nil, "pet")
	assert(util.ParseCreatureLayerID("CreatureX-0-6843-0-8-12345-67890") == nil, "other kind")
end)

test("GUID with a nonzero type field is rejected", function()
	assert(util.ParseCreatureLayerID("Creature-1-6843-0-8-12345-67890") == nil)
	assert(util.ParseCreatureLayerID("Vehicle-1-6843-0-8-12345-67890") == nil)
end)

test("truncated or malformed GUIDs are rejected", function()
	assert(util.ParseCreatureLayerID("Creature-0-6843-0-8-12345") == nil, "missing spawn")
	assert(util.ParseCreatureLayerID("Creature-0-6843-0-8-") == nil, "empty fields")
	assert(util.ParseCreatureLayerID("Creature-0-6843-0-8-12345-67890x") == nil, "trailing garbage")
	assert(util.ParseCreatureLayerID("Creature-0-a-b-c-d-e") == nil, "non-numeric fields")
	assert(util.ParseCreatureLayerID("") == nil, "empty string")
end)

test("nil and non-string GUIDs are rejected", function()
	assert(util.ParseCreatureLayerID(nil) == nil, "nil")
	assert(util.ParseCreatureLayerID(0) == nil, "number")
	assert(util.ParseCreatureLayerID({}) == nil, "table")
	assert(util.ParseCreatureLayerID(false) == nil, "boolean")
end)

test("extra trailing GUID fields still parse the same layer id", function()
	local id, server, zoneUID = util.ParseCreatureLayerID("Creature-0-6843-0-8-12345-67890-123-456")
	assert(id == "8", "id: " .. tostring(id))
	assert(server == "6843", "server: " .. tostring(server))
	assert(zoneUID == "8", "zoneUID: " .. tostring(zoneUID))
end)

test("parsed server and zone values are strings, not numbers", function()
	local _, server, zoneUID = util.ParseCreatureLayerID("Creature-0-6843-0-8-12345-67890")
	assert(type(server) == "string", "server type: " .. type(server))
	assert(type(zoneUID) == "string", "zoneUID type: " .. type(zoneUID))
end)

test("player GUID server component is parsed", function()
	assert(util.ParsePlayerServer("Player-6843-0000000000") == "6843")
	assert(util.ParsePlayerServer("Player-123-ABCDEF") == "123")
	assert(util.ParsePlayerServer("Creature-0-6843-0-8-12345-67890") == nil, "creature")
	assert(util.ParsePlayerServer("Player-6843") == nil, "truncated")
	assert(util.ParsePlayerServer("Player--6843") == nil, "empty server")
	assert(util.ParsePlayerServer(nil) == nil, "nil")
	assert(util.ParsePlayerServer(42) == nil, "number")
end)

test("layer tokens parse, dedupe and sort numerically", function()
	assertLayers(util.ParseLayerTokens("inv layer 30,4,100"), {"4", "30", "100"})
	assertLayers(util.ParseLayerTokens("layer 5,5,5"), {"5"})
	assertLayers(util.ParseLayerTokens("layer 0,00,000,7"), {"7"})
	assertLayers(util.ParseLayerTokens(""), {})
	assertLayers(util.ParseLayerTokens(nil), {})
end)

test("thirteen-digit runs are not layer tokens", function()
	assertLayers(util.ParseLayerTokens("layer 1234567890123,42"), {"42"})
end)

test("layer token parsing caps a request at twenty tokens", function()
	local parts = {}
	for i = 25, 1, -1 do
		parts[#parts + 1] = tostring(i)
	end
	local tokens = util.ParseLayerTokens("inv layer " .. table.concat(parts, ","))
	assert(#tokens == 20, "token count: " .. #tokens)
	assert(tokens[1] == "6", "first: " .. tostring(tokens[1]))
	assert(tokens[20] == "25", "last: " .. tostring(tokens[20]))
end)

test("known layer values are positive numbers or decimal strings", function()
	assert(util.IsKnownLayer(3))
	assert(util.IsKnownLayer("3"))
	assert(util.IsKnownLayer("1085744"))
	assert(not util.IsKnownLayer(nil))
	assert(not util.IsKnownLayer(false))
	assert(not util.IsKnownLayer(0))
	assert(not util.IsKnownLayer("0"))
	assert(not util.IsKnownLayer(""))
	assert(not util.IsKnownLayer("12a"))
	assert(not util.IsKnownLayer(" 3"))
end)

test("same layer tokens bridge NWB numbers and raw strings", function()
	assert(util.SameLayerToken(3, "3"))
	assert(util.SameLayerToken("1085744", "1085744"))
	assert(not util.SameLayerToken("1085744", "1085745"))
	assert(not util.SameLayerToken(nil, nil))
	assert(not util.SameLayerToken(0, "0"))
	assert(not util.SameLayerToken("03", 3), "raw tokens keep their exact spelling")
end)

test("layer token list membership is exact", function()
	assert(util.LayerTokenInList("33", {"4", "33"}))
	assert(not util.LayerTokenInList("3", {"33"}))
	assert(not util.LayerTokenInList(nil, {"3"}))
	assert(not util.LayerTokenInList("3", nil))
end)

test("layer keys sort numerically with mixed value types", function()
	local numeric = {10, 2, 33}
	util.SortLayerKeys(numeric)
	assertLayers(numeric, {2, 10, 33})

	local strings = {"100", "9", "20"}
	util.SortLayerKeys(strings)
	assertLayers(strings, {"9", "20", "100"})

	local mixed = {"33", 4, "100", 20}
	util.SortLayerKeys(mixed)
	assertLayers(mixed, {4, 20, "33", "100"})
end)

test("directory message round trip", function()
	local payload = util.BuildLayerDirectoryMessage(1420, "6843", "1085744", true)
	assert(payload == "ALID1|1420|6843|1085744|1", tostring(payload))
	local parsed = assert(util.ParseLayerDirectoryMessage(payload))
	assert(parsed.zoneID == 1420)
	assert(parsed.server == "6843")
	assert(parsed.layerKey == "1085744")
	assert(parsed.canInvite == true)

	local noServer = util.BuildLayerDirectoryMessage(1420, nil, "42", false)
	assert(noServer == "ALID1|1420|0|42|0", tostring(noServer))
	local parsedNoServer = assert(util.ParseLayerDirectoryMessage(noServer))
	assert(parsedNoServer.server == "0")
	assert(parsedNoServer.canInvite == false)
	assert(util.ParseLayerDirectoryMessage("ALID1|456975|0|1|1") ~= nil, "maximum zone")
end)

test("directory messages reject malformed fields", function()
	assert(util.BuildLayerDirectoryMessage(nil, "1", "2", true) == nil, "nil zone")
	assert(util.BuildLayerDirectoryMessage(0, "1", "2", true) == nil, "zero zone")
	assert(util.BuildLayerDirectoryMessage(456976, "1", "2", true) == nil, "zone too large")
	assert(util.BuildLayerDirectoryMessage(1420.5, "1", "2", true) == nil, "fractional zone")
	assert(util.BuildLayerDirectoryMessage(1420, "1x", "2", true) == nil, "non-numeric server")
	assert(util.BuildLayerDirectoryMessage(1420, "1234567890123", "2", true) == nil, "13-digit server")
	assert(util.BuildLayerDirectoryMessage(1420, "1", "0", true) == nil, "zero key")
	assert(util.BuildLayerDirectoryMessage(1420, "1", "1234567890123", true) == nil, "13-digit key")

	assert(util.ParseLayerDirectoryMessage("ALID1|1420|6843|1085744") == nil, "missing field")
	assert(util.ParseLayerDirectoryMessage("ALID1|1420|6843|1085744|1|2") == nil, "extra field")
	assert(util.ParseLayerDirectoryMessage("ALID1|1420|6843|1085744|2") == nil, "bad invite flag")
	assert(util.ParseLayerDirectoryMessage("ALID1|0|6843|1085744|1") == nil, "zero zone")
	assert(util.ParseLayerDirectoryMessage("ALID1|456976|6843|1085744|1") == nil, "zone too large")
	assert(util.ParseLayerDirectoryMessage("ALID1|1420|6843|0|1") == nil, "zero key")
	assert(util.ParseLayerDirectoryMessage("ALID1|1420|6843|1234567890123|1") == nil, "13-digit key")
	assert(util.ParseLayerDirectoryMessage("ALID1|1420|abc|1085744|1") == nil, "non-numeric server")
	assert(util.ParseLayerDirectoryMessage("ALID1|1420|1234567890123|1085744|1") == nil, "13-digit server")
	assert(util.ParseLayerDirectoryMessage(nil) == nil, "nil")
end)

test("directory merges replace a sender in place", function()
	local entries = {}
	util.MergeLayerDirectoryEntry(entries, "Ann", {layerKey = "1", lastSeen = 10}, 10)
	util.MergeLayerDirectoryEntry(entries, "Ann", {layerKey = "2", lastSeen = 20}, 10)
	local count = 0
	for _ in pairs(entries) do
		count = count + 1
	end
	assert(count == 1, "count: " .. count)
	assert(entries.Ann.layerKey == "2")
end)

test("directory eviction drops the oldest entry", function()
	local entries = {}
	util.MergeLayerDirectoryEntry(entries, "old", {layerKey = "1", lastSeen = 1}, 2)
	util.MergeLayerDirectoryEntry(entries, "new", {layerKey = "2", lastSeen = 2}, 2)
	util.MergeLayerDirectoryEntry(entries, "newest", {layerKey = "3", lastSeen = 3}, 2)
	assert(entries.old == nil, "old entry must be evicted")
	assert(entries.new.layerKey == "2")
	assert(entries.newest.layerKey == "3")

	util.MergeLayerDirectoryEntry(entries, "untimed", {layerKey = "4"}, 2)
	assert(entries.untimed == nil, "nil timestamp counts as oldest")
end)

test("pruning drops stale and untimestamped entries", function()
	local entries = {
		fresh = {lastSeen = 90},
		stale = {lastSeen = 20},
		unknown = {lastSeen = "x"},
	}
	local removed = util.PruneLayerDirectory(entries, 100, 75)
	assert(removed == 2, "removed: " .. removed)
	assert(entries.fresh ~= nil, "fresh entry kept")
	assert(entries.stale == nil, "stale entry removed")
	assert(entries.unknown == nil, "untimestamped entry removed")
	assert(util.PruneLayerDirectory({edge = {lastSeen = 25}}, 100, 75) == 0, "ttl boundary kept")
end)

test("directory collection filters by host, zone and freshness", function()
	local entries = {
		host = {zoneID = 1420, server = "6843", layerKey = "1085744", canInvite = true, lastSeen = 95},
		duplicateHost = {zoneID = 1420, server = "6843", layerKey = "1085744", canInvite = true, lastSeen = 95},
		observer = {zoneID = 1420, server = "6843", layerKey = "222", canInvite = false, lastSeen = 95},
		otherZone = {zoneID = 1519, server = "6843", layerKey = "333", canInvite = true, lastSeen = 95},
		stale = {zoneID = 1420, server = "6843", layerKey = "444", canInvite = true, lastSeen = 10},
		foreign = {zoneID = 1420, server = "9999", layerKey = "555", canInvite = true, lastSeen = 95},
		unknownServer = {zoneID = 1420, server = "0", layerKey = "666", canInvite = true, lastSeen = 95},
	}
	local base = {zoneID = 1420, server = "6843", ownKey = "42", now = 100, ttl = 75}

	assertLayers(util.CollectLayerKeys(entries, base), {"42", "666", "1085744"})

	local withObservers = {zoneID = 1420, server = "6843", ownKey = "42", now = 100, ttl = 75, hostOnly = false}
	assertLayers(util.CollectLayerKeys(entries, withObservers), {"42", "222", "666", "1085744"})

	assertLayers(util.CollectLayerKeys({}, {zoneID = 1420, ownKey = "7", now = 100, ttl = 75}), {"7"})
	assertLayers(util.CollectLayerKeys(nil, {zoneID = 1420, now = 100}), {})
end)

print(string.format("autolayer_util_test: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
