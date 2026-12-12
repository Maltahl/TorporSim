-- F161: zone exploration guide. Where.Explore* turns the zone's overlay list (ns.ExploreData, generated data: not shipped yet) and the
-- client's explored textures (C_MapExplorationInfo.GetExploredMapTextures) into "x of y explored" and the nearest unexplored areas;
-- John tools where.explore (read) and where.explore_pin (action, puts the arrow on the nearest one).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local AREAS = { { n = "Goldshire", x = 40, y = 60, k = "100:200" }, { n = "Fargodeep Mine", x = 40, y = 80, k = "300:400" },
    { n = "Jasperlode Mine", x = 70, y = 70, k = "500:600" }, { n = "Stone Cairn Lake", x = 75, y = 20, k = "700:800" } }

local function setup(o)
    o = o or {}
    Mock.reset()
    _G.CreateFrame = nil
    _G.TorporSimDB = {}
    _G.InCombatLockdown = function() return false end
    _G.C_Map = { GetBestMapForUnit = function() return 37 end,
        GetMapInfo = function(id) return { name = "Elwynn Forest", mapType = 3 } end,
        GetPlayerMapPosition = function() return { GetXY = function() return 0.42, 0.62 end } end }
    _G.C_MapExplorationInfo = { GetExploredMapTextures = function(map)
        if map ~= 37 then return nil end
        return o.explored or { { offsetX = 100, offsetY = 200 }, { offsetX = 500, offsetY = 600 } } end }
    local ns = Mock.load("Json", "Settings", "Tools", "Where")
    if not o.nodata then ns.ExploreData = { ["Elwynn Forest"] = AREAS } end
    return ns, ns.Where
end

function T.test_status_counts_explored_and_lists_the_rest()
    local _, W = setup()
    local s = W.ExploreStatus(AREAS, { { offsetX = 100, offsetY = 200 }, { offsetX = 500, offsetY = 600 }, { offsetX = 9, offsetY = 9 } })
    eq(s.done, 2); eq(s.total, 4); eq(s.pct, 50); eq(#s.left, 2); eq(s.left[1].n, "Fargodeep Mine")
    local e = W.ExploreStatus(AREAS, nil)
    eq(e.done, 0); eq(#e.left, 4)
    local z = W.ExploreStatus(nil, {})
    eq(z.total, 0); eq(z.pct, 0)
    local all = W.ExploreStatus(AREAS, { { offsetX = 100, offsetY = 200 }, { offsetX = 300, offsetY = 400 }, { offsetX = 500, offsetY = 600 }, { offsetX = 700, offsetY = 800 } })
    eq(all.pct, 100); eq(#all.left, 0)
end

function T.test_nearest_sorts_by_distance_and_is_bounded()
    local _, W = setup()
    local left = W.ExploreStatus(AREAS, {}).left
    local n = W.ExploreNearest(left, 42, 62, 2)
    eq(#n, 2); eq(n[1].n, "Goldshire"); eq(n[2].n, "Fargodeep Mine")
    eq(W.ExploreNearest(left, nil, nil, 1)[1].n, "Goldshire", "no position: data order")
    eq(#W.ExploreNearest(left, 0, 0, 99), 4)
    eq(W.ExploreNearest({ { n = "NoSpot" }, left[1] }, 42, 62, 2)[1].n, "Goldshire", "an area without a spot sorts last, no error")
end

function T.test_zone_reads_the_client_and_says_why_when_it_cannot()
    local ns, W = setup()
    local r = W.ExploreZone("Elwynn Forest")
    eq(r.done, 2); eq(r.total, 4); eq(r.next[1].n, "Fargodeep Mine", "nearest to the player at 42/62 among the unexplored")
    local _, W2 = setup({ nodata = true })
    eq(W2.ExploreZone("Elwynn Forest").why, "no overlay list for this zone yet")
    local _, W3 = setup()
    _G.C_MapExplorationInfo = nil
    eq(W3.ExploreZone("Elwynn Forest").why, "the game gives no exploration data")
    eq(W3.ExploreZone("Nowhere").why, "unknown zone")
end

function T.test_tools_read_and_pin_without_protected_actions()
    local ns = setup()
    local Tl = ns.Tools
    assert(Tl.reg["where.explore"] and Tl.reg["where.explore"].kind == "read")
    assert(Tl.reg["where.explore_pin"] and Tl.reg["where.explore_pin"].kind == "action")
    local r = Tl.Call("where.explore", { zone = "Elwynn Forest" })
    assert(r.ok, tostring(r.err)); eq(r.r.done, 2); eq(r.r.total, 4); assert(#r.r.next <= 3)
    local d = Tl.Call("where.explore", {})
    assert(d.ok and d.r.zone == "Elwynn Forest", "default: the zone you are in")
    local set
    ns.Marks = { Set = function(l) set = l; return #l end }
    local p = Tl.Call("where.explore_pin", { zone = "Elwynn Forest" })
    assert(p.ok, tostring(p.err)); eq(set[1].zone, "Elwynn Forest"); eq(set[1].x, 40); eq(set[1].y, 80); eq(p.r.placed, "Fargodeep Mine")
    _G.InCombatLockdown = function() return true end
    eq(Tl.Call("where.explore_pin", {}).err, "in combat")
    _G.InCombatLockdown = function() return false end
    ns.ExploreData = { ["Elwynn Forest"] = { AREAS[1], AREAS[3] } }
    local none = Tl.Call("where.explore_pin", { zone = "Elwynn Forest" })
    assert(not none.ok or none.r.placed == false)
end

function T.test_no_excluded_raid_in_the_data()
    local ns = setup()
    for z in pairs(ns.ExploreData or {}) do
        for _, bad in ipairs({ "Molten Core", "Blackwing Lair", "Zul'Gurub", "Ruins of Ahn'Qiraj", "Temple of Ahn'Qiraj" }) do assert(z ~= bad, z) end
    end
end

return T
