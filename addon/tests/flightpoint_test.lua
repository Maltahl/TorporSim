-- flightpoint_test.lua (F281, spec naowh-travel-small.md s2): the unlearned flight point reminder in Travel.lua.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- nodes: id = { name, continent, x, y, side, noDiscovery? } world yards
local function graph()
    return {
        nodes = {
            [2] = { "Stormwind, Elwynn", 0, -8800, 500, "A" },
            [7] = { "Goldshire, Elwynn", 0, -9400, 100, "A" },
            [8] = { "Lakeshire, Redridge", 0, -9200, -2500, "A" },
            [9] = { "Razor Hill, Durotar", 0, -9420, 120, "H" },
            [10] = { "Battleground tower, Elwynn", 0, -9410, 110, "N", 1 },
            [99] = { "Orgrimmar, Durotar", 1, 1000, -4000, "H" },
            [98] = { "Thunder Bluff, Mulgore", 1, -1200, -100, "N" },
        },
        zones = { [1429] = { "Elwynn Forest", 0, -10000, -8000, -1000, 1000 }, [1433] = { "Redridge Mountains", 0, -9800, -8800, -3500, -2000 },
            [1411] = { "Durotar", 1, 0, 2000, -5000, -3000 }, [1456] = { "Thunder Bluff", 1, -1500, -1000, -300, 100 } },
        hops = {}, docks = {}, boats = {}, links = {}, land = {}, walks = {}, tele = {},
    }
end
local function load()
    Mock.reset()
    _G.print = function() end
    _G.TorporSimCharDB = {}
    _G.InCombatLockdown = function() return false end
    _G.UnitOnTaxi = function() return false end
    local ns = Mock.load("Json", "Settings", "Tools", "Travel")
    ns.Travel.Graph = function() return graph() end
    return ns, ns.Travel
end
local function opts(over)
    local o = { side = "A", known = { ids = { [2] = true }, maps = { [0] = true } }, pos = { map = 0, x = -9380, y = 120 }, zone = "Elwynn Forest" }
    for k, v in pairs(over or {}) do o[k] = v end
    return o
end
local function ids(r) local t = {}; for _, n in ipairs(r.near or {}) do t[#t + 1] = n.id end; table.sort(t); return table.concat(t, ",") end

function T.test_near_unlearned_point_found()
    local _, TR = load()
    local r = TR.FlightPoints(graph(), opts())
    eq(ids(r), "7", "Goldshire is unlearned and within 400 yd; Stormwind is known; Lakeshire is far")
end

function T.test_enemy_faction_node_never_reminded()
    local _, TR = load()
    local r = TR.FlightPoints(graph(), opts()) -- the Horde node 9 sits 20 yd away
    assert(not ids(r):find("9"), "Horde node must not be reminded to an Alliance player")
    eq(ids(TR.FlightPoints(graph(), opts({ side = "H" }))), "9", "a Horde player is reminded of it (node 10 has no discovery)")
end

function T.test_no_discovery_nodes_skipped()
    local _, TR = load()
    assert(not ids(TR.FlightPoints(graph(), opts())):find("10"), "node 10 has no discovery bit")
end

function T.test_capital_reminds_only_own_point()
    local _, TR = load()
    -- standing in Thunder Bluff's city zone: its own point yes, a neutral point 300 yd away outside the city no
    local G = graph()
    G.nodes[97] = { "Camp Taurajo, Mulgore", 1, -1100, -100, "N" }
    TR.Graph = function() return G end
    local o = opts({ known = { ids = {}, maps = { [1] = true } }, pos = { map = 1, x = -1150, y = -100 }, zone = "Thunder Bluff" })
    eq(ids(TR.FlightPoints(G, o)), "98", "only the city's own point")
    -- outside the city the capital's point is reminded by distance like any other
    o.zone, o.pos = "Mulgore", { map = 1, x = -1100, y = -50 }
    eq(ids(TR.FlightPoints(G, o)), "97,98")
end

function T.test_capital_uses_real_zone_text_stormwind_city()
    local _, TR = load()
    local G = graph()
    G.nodes[96] = { "Goldshire Annex, Elwynn", 0, -8790, 520, "A" } -- 20 yd away but not the city's own point
    local o = opts({ known = { ids = {}, maps = { [0] = true } }, pos = { map = 0, x = -8800, y = 500 }, zone = "Stormwind City" })
    eq(ids(TR.FlightPoints(G, o)), "2", "city rule applies with the real zone name")
    eq(ids(TR.ZonePoints(G, o)), "2", "zone entry too")
end

function T.test_snapshot_needed_before_guessing()
    local _, TR = load()
    local r = TR.FlightPoints(graph(), opts({ known = { ids = {}, maps = {} } }))
    eq(r.need, "Eastern Kingdoms", "ask for a flight map on this continent")
    assert(not r.near or #r.near == 0, "no guessing without a snapshot")
    -- nothing unlearned nearby: no need to ask
    eq(TR.FlightPoints(graph(), opts({ known = { ids = {}, maps = {} }, pos = { map = 0, x = -5000, y = 5000 } })).need, nil)
end

function T.test_gossip_near_master_marks_known()
    local _, TR = load()
    _G.C_GossipInfo = { GetOptions = function() return { { name = "Fly", type = "taxi" } } end }
    TR.PlayerWorld = function() return { map = 0, x = -9420, y = 110 } end -- 20 yd from Goldshire
    TR.OnEvent("GOSSIP_SHOW")
    assert(TR.Known().ids[7], "Goldshire learned by talking to its master")
    assert(not TR.Known().ids[8], "Lakeshire untouched")
    -- far from every node, or no taxi option: nothing marked
    TR.PlayerWorld = function() return { map = 0, x = -9000, y = 3000 } end
    TR.OnEvent("GOSSIP_SHOW")
    assert(not TR.Known().ids[8])
end

function T.test_zone_entry_alert_once_and_deferred_in_combat()
    local ns, TR = load()
    TR.PlayerWorld = function() return { map = 0, x = -9380, y = 120 } end
    TR.Known().ids[2] = true; TR.Known().maps[0] = true
    TR.ZoneName = function() return "Elwynn Forest" end
    _G.InCombatLockdown = function() return true end
    eq(TR.Remind(), nil, "deferred in combat")
    _G.InCombatLockdown = function() return false end
    local a = TR.Remind()
    assert(a and a.text:find("Goldshire", 1, true), tostring(a and a.text))
    eq(a.secs, 10, "zone entry alert lasts 10 s")
    local b = TR.Remind()
    assert(b and b.text:find("Goldshire", 1, true) and b.secs ~= 10, "steady reminder while near")
    _G.UnitOnTaxi = function() return true end
    eq(TR.Remind(), nil, "not on a taxi")
    TorporSimCharDB.travel.remind = { on = false }
    _G.UnitOnTaxi = function() return false end
    eq(TR.Remind(), nil, "switched off")
end

function T.test_john_tools_registered()
    local ns = load()
    local TL = ns.Tools
    assert(TL.reg["travel.flight_points"] and TL.reg["travel.flight_points"].kind == "read")
    assert(TL.reg["travel.flight_reminder"] and TL.reg["travel.flight_reminder"].kind == "action")
    local c = TL.Call("travel.flight_reminder", { on = false })
    assert(c.ok, tostring(c.err)); eq(_G.TorporSimCharDB.travel.remind.on, false)
end

function T.test_classhelp_alert_row_shows_and_expires()
    Mock.reset()
    local now = 100
    local fs, fr = { shown = false }, nil
    local function obj() return setmetatable({ shown = false }, { __index = function(o, k)
        if k == "SetText" then return function(self, t) self.text = t end end
        if k == "Show" then return function(self) self.shown = true end end
        if k == "Hide" then return function(self) self.shown = false end end
        if k == "CreateFontString" then return function() fs = obj(); return fs end end
        return function() end end }) end
    _G.CreateFrame = function(_, name) local o = obj(); if name == "TorporSimFlightPointAlert" then fr = o end return o end
    _G.UIParent, _G.Minimap = obj(), obj()
    _G.GetTime = function() return now end
    _G.TorporSimCharDB = {}
    local timers = {}
    _G.C_Timer = { After = function(sec, fn) timers[#timers + 1] = { sec, fn } end }
    local ns = Mock.load("ClassHelp")
    ns.ClassHelp.FlightAlert("Unlearned flight point in Elwynn Forest: Goldshire", 10)
    eq(fs.text, "Unlearned flight point in Elwynn Forest: Goldshire"); assert(fr.shown, "shown")
    now = 111; timers[#timers][2]()
    assert(not fr.shown, "hidden after its seconds")
end

return T
