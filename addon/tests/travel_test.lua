-- travel_test.lua (F144): route chains over the guild travel graph: walk, fly (known flight points only), boat/zeppelin wait,
-- hearth and teleport legs, world <-> zone percent, the chain of route pins in front of a plan, taxi snapshot, John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function near(a, b, what) assert(math.abs(a - b) < 0.01, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- a tiny graph in the pack's shape: Elwynn and Wetlands on map 0, Darkshore on map 1, one Alliance boat
local function graph()
    return {
        nodes = { [2] = { "Stormwind, Elwynn", 0, -9000, 0, "A" }, [7] = { "Menethil Harbor, Wetlands", 0, -3000, -3000, "A" },
            [26] = { "Auberdine, Darkshore", 1, 6000, 1000, "A" }, [99] = { "Orgrimmar, Durotar", 1, 1000, -4000, "H" } },
        hops = { { 2, 7, 120 }, { 7, 2, 120 } },
        docks = { [1] = { 0, -3010, -3010, "the dock at Menethil Harbor" }, [2] = { 1, 6010, 1010, "the dock at Auberdine" } },
        boats = { { name = "boat Menethil - Auberdine", kind = "boat", side = "A", period = 300000, stops = { { 1, 0, 10000 }, { 2, 100000, 110000 } } } },
        links = {}, land = {}, walks = {},
        zones = { [1429] = { "Elwynn Forest", 0, -10000, -8000, -1000, 1000 }, [1437] = { "Wetlands", 0, -4000, -2000, -4000, -2000 },
            [1439] = { "Darkshore", 1, 5000, 7000, 0, 2000 } },
        tele = { { n = "Teleport: Stormwind", spell = 3561, reag = { "Rune of Teleportation" }, cast = 10, to = { map = 0, x = -9010, y = 10 } } },
    }
end
local function load()
    Mock.reset()
    _G.print = function() end
    _G.TorporSimCharDB = {}
    local ns = Mock.load("Json", "Settings", "Tools", "Travel")
    return ns, ns.Travel
end
local START = { map = 0, x = -9000, y = 10 }
local DEST = { map = 1, x = 6500, y = 1500, label = "Darkshore 25, 25" }
local function kinds(r) local k = {}; for i, l in ipairs(r.legs) do k[i] = l.kind end; return table.concat(k, ",") end

function T.test_fly_then_boat_then_walk()
    local _, TR = load()
    local r = TR.Plan(graph(), START, DEST, { side = "A" })
    eq(kinds(r), "fly,boat,walk", "legs") -- the short walks to the flight master and the dock are folded away (< 15 s)
    eq(r.legs[1].secs, 120, "flight seconds from the hops")
    eq(r.legs[2].secs, 240, "boat: half the period waiting + the ride")
    eq(r.legs[2].wait, 150, "wait")
    assert(r.total > 360 and r.total < 520, "total " .. r.total)
end

function T.test_unknown_flight_point_not_used()
    local _, TR = load()
    -- a flight map was opened on map 0 and Stormwind is not known: the flight is out, the walk to Menethil takes its place
    local r = TR.Plan(graph(), START, DEST, { side = "A", known = { ids = { [7] = true }, maps = { [0] = true } } })
    eq(kinds(r), "walk,boat,walk")
    -- no snapshot for a continent: its flight points count as known
    eq(kinds(TR.Plan(graph(), START, DEST, { side = "A", known = { ids = {}, maps = { [1] = true } } })), "fly,boat,walk")
end

function T.test_other_side_boat_is_not_used()
    local _, TR = load()
    local r = TR.Plan(graph(), START, DEST, { side = "H" })
    assert(r.none and r.none:find("Horde"), tostring(r.none))
end

function T.test_hearth_only_when_offered()
    local _, TR = load()
    local r = TR.Plan(graph(), START, DEST, { side = "A", hearth = { map = 1, x = 6400, y = 1400, label = "Auberdine" } })
    eq(r.legs[1].kind, "hearth"); eq(r.legs[1].secs, 10)
    eq(kinds(TR.Plan(graph(), START, DEST, { side = "A" })), "fly,boat,walk", "no hearth offered: none used")
end

function T.test_teleport_leg_when_castable()
    local _, TR = load()
    local far = { map = 0, x = -3100, y = -3100 } -- start in Wetlands, goal by Stormwind
    local r = TR.Plan(graph(), far, { map = 0, x = -9000, y = 50 }, { side = "A", teleports = { "Teleport: Stormwind" } })
    eq(r.legs[1].kind, "teleport"); eq(r.legs[1].name, "Teleport: Stormwind")
end

function T.test_world_and_zone_percent_round_trip()
    local _, TR = load()
    local G = graph()
    local w = TR.ToWorld(G, 1429, 50, 25)
    near(w.x, -8500, "x"); near(w.y, 0, "y"); eq(w.map, 0) -- world x grows north (map y up), world y grows west (map x left)
    local ui, zone, px, py = TR.ToZone(G, w)
    eq(ui, 1429); eq(zone, "Elwynn Forest"); near(px, 50, "px"); near(py, 25, "py")
    eq(TR.ToZone(G, { map = 0, x = 0, y = 0 }), nil, "outside every zone")
end

function T.test_text_lists_each_leg()
    local _, TR = load()
    local s = TR.Text(TR.Plan(graph(), START, DEST, { side = "A" }))
    assert(s:find("Fly Stormwind > Menethil Harbor (2:00)", 1, true), s)
    assert(s:find("Take the boat to the dock at Auberdine (~4:00 incl. ~2:30 wait)", 1, true), s)
    assert(s:find("Total about", 1, true), s)
    assert(not s:find("[\128-\255]"), "ASCII only: the game font lacks the arrow glyph")
    eq(TR.Text({ none = "no data" }), "No route: no data.")
end

function T.test_chain_puts_travel_legs_before_the_plan()
    local ns, TR = load()
    TR.Graph = function() return graph() end
    local pins = { { n = 1, zone = "Darkshore", map = 1439, x = 25, y = 25, kind = "pickup", label = "Pick up: X" } }
    local out = TR.Chain(pins, { ui = 1429, x = 49.5, y = 50 }, { side = "A" })
    eq(#out, 3, "fly pin, boat pin, the plan")
    eq(out[1].kind, "travel"); eq(out[1].zone, "Elwynn Forest"); eq(out[1].map, 1429); assert(out[1].label:find("Fly to Menethil Harbor", 1, true), out[1].label)
    eq(out[2].zone, "Wetlands"); eq(out[2].cross, "Kalimdor", "a sea leg is done on the far continent")
    eq(out[2].label, "Take the boat to the dock at Auberdine (~4:00)", "short enough for the 60-character pin label")
    eq(out[3].label, "Pick up: X"); eq(out[3].n, 3, "renumbered")
    -- no data, or nothing but walking: no chain (the caller keeps its own crossing logic)
    TR.Graph = function() return nil end
    eq(TR.Chain(pins, { ui = 1429, x = 49.5, y = 50 }, { side = "A" }), nil)
    TR.Graph = function() return graph() end
    eq(TR.Chain({ { n = 1, zone = "Elwynn Forest", map = 1429, x = 50, y = 52 } }, { ui = 1429, x = 50, y = 50 }, { side = "A" }), nil)
    assert(ns)
end

function T.test_summary_is_short()
    local ns, TR = load()
    TR.Graph = function() return graph() end
    ns.Way = { Side = function() return "A" end }
    eq(TR.Summary(1439, 25, 25, { ui = 1429, x = 49.5, y = 50 }), "Fastest: fly > boat > walk, about " .. TR.MMSS(TR.last.total))
    eq(TR.Summary(1439, 25, 25, { ui = 9999, x = 1, y = 1 }), nil, "unknown start")
end

function T.test_taxi_snapshot_only_with_the_map_open()
    local _, TR = load()
    TR.Graph = function() return graph() end
    _G.C_TaxiMap = { GetAllTaxiNodes = function() return { { nodeID = 2, state = 0 }, { nodeID = 7, state = 1 }, { nodeID = 26, state = 2 } } end }
    _G.GetTaxiMapID = function() return 1415 end
    TR.OnEvent("TAXI_NODE_STATUS_CHANGED") -- outside the open map: every node reads unreachable, ignored
    eq(TR.Known().maps[0], nil, "no snapshot before the map opens")
    TR.OnEvent("TAXIMAP_OPENED")
    local k = TR.Known()
    assert(k.ids[2] and k.ids[7] and not k.ids[26], "current + reachable are known")
    assert(k.maps[0] and k.maps[1], "continents seen in the snapshot")
end

function T.test_hearth_bind_spot_recorded()
    local ns, TR = load()
    ns.Way = { PlayerPos = function() return 1439, 25, 25 end }
    TR.OnEvent("HEARTHSTONE_BOUND")
    local h = _G.TorporSimCharDB.travel.hearth
    eq(h.ui, 1439); eq(h.x, 25)
end

function T.test_john_tools_registered()
    local ns, TR = load()
    TR.Graph = function() return graph() end
    ns.Way = { PlayerPos = function() return 1429, 49.5, 50 end, PlanStart = function(title, pins) ns.started = { title = title, pins = pins }; return #pins end }
    local TL = ns.Tools
    assert(TL.reg["travel.route"] and TL.reg["travel.route"].kind == "read")
    assert(TL.reg["travel.go"] and TL.reg["travel.go"].kind == "action")
    local c = TL.Call("travel.route", { zone = "Darkshore", x = 25, y = 25 })
    assert(c.ok and c.r.text:find("Fly Stormwind", 1, true), tostring(c.err or (c.r and c.r.text)))
    c = TL.Call("travel.go", { zone = "Darkshore", x = 25, y = 25, label = "Auberdine" })
    assert(c.ok, tostring(c.err)); eq(ns.started.pins[1].zone, "Darkshore"); eq(ns.started.title, "Auberdine")
end

return T
