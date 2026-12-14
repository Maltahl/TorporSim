-- P3A.2: undiscovered-subzone cartography. tools/build-map-overlays.mjs fills TorporSim_Data/MapOverlays.lua (Explore.lua's
-- "Explore <zone>" achievement criteria: per-area outline loops in 0..1 of the zone map); Map.lua styles every undiscovered
-- subzone on our canvas: 1.5px dashed outline + one of 9 tints (default darkened 45%) + "Undiscovered: <Subzone>" hover label,
-- combined at runtime with C_MapExplorationInfo.GetExploredMapTextures (explored areas stay clean).
local here = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")
local Mock = dofile(here .. "/wow_mock.lua")
local W = dofile(here .. "/wow_frames.lua")
local T = {}
local G0, fmt0 = {}, string.format
for k, v in pairs(_G) do G0[k] = v end
local function clean()
    for k in pairs(_G) do if G0[k] == nil then _G[k] = nil end end
    for k, v in pairs(G0) do _G[k] = v end
    string.format = fmt0
end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

---------------------------------------------------------------- the generated data
local function data()
    assert(loadfile(here .. "/../TorporSim_Data/MapOverlays.lua"))()
    return _G.TorporSimData
end

function T.test_overlay_data()
    local d = data()
    local MO = d.MapOverlays
    assert(type(MO) == "table", "MapOverlays missing")
    local ach, pieces = MO.achievements, MO.pieces
    assert(type(ach) == "table" and next(ach) ~= nil, "achievements missing")
    assert(type(pieces) == "table" and next(pieces) ~= nil, "pieces missing")
    local n = 0
    for id, map in pairs(ach) do
        n = n + 1
        assert(type(id) == "number" and type(map) == "number", "achievement id/map not numbers")
    end
    assert(n >= 10, "too few achievements: " .. n)
    local checked = 0
    for mapID, list in pairs(pieces) do
        assert(type(mapID) == "number" and type(list) == "table", "pieces key")
        for _, p in ipairs(list) do
            checked = checked + 1
            assert(type(p.area) == "number" and type(p.ach) == "number", "piece area/ach")
            assert(type(p.loops) == "table" and #p.loops >= 1, "piece loops")
            for _, loop in ipairs(p.loops) do
                assert(#loop >= 6 and #loop % 2 == 0, "loop needs >= 3 points")
                for _, v in ipairs(loop) do assert(v >= -0.2 and v <= 1.2, "loop point out of map: " .. tostring(v)) end
            end
        end
    end
    assert(checked >= 50, "too few pieces: " .. checked)
end

---------------------------------------------------------------- runtime: mock client
local MAPS = { [1429] = { mapID = 1429, name = "Elwynn Forest", mapType = 3, parentMapID = 1415 },
    [1415] = { mapID = 1415, name = "Eastern Kingdoms", mapType = 2, parentMapID = 947 },
    [947] = { mapID = 947, name = "Azeroth", mapType = 1, parentMapID = 0 },
    [901] = { mapID = 901, name = "Test Subzone", mapType = 3, parentMapID = 1429 },
    [902] = { mapID = 902, name = "Known Subzone", mapType = 3, parentMapID = 1429 } }
local LAYER = { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 }
local EXPLORED -- area id -> textures, set per test

local function setup()
    Mock.reset()
    W.install({})
    Mock.client(W)
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.print = function() end
    _G.UnitFactionGroup = function() return "Alliance", "Alliance" end
    _G.C_Map = {
        GetMapInfo = function(id) return MAPS[id] end,
        GetBestMapForUnit = function() return 1429 end,
        GetPlayerMapPosition = function() return { GetXY = function() return 0.42, 0.65 end } end,
        GetMapArtLayers = function(id) if MAPS[id] then return { LAYER } end end,
        GetMapArtLayerTextures = function(id) local t = {}; for i = 1, 12 do t[i] = id * 100 + i end return t end,
        GetMapChildrenInfo = function(id) if id == 1415 then return { MAPS[1429] } end return {} end,
        GetMapRectOnMap = function(id, parent) if parent == 1415 and id == 1429 then return 0.4, 0.6, 0.7, 0.9 end end,
        GetMapInfoAtPosition = function(id) return MAPS[id] end,
    }
    _G.C_MapExplorationInfo = {
        GetExploredMapTextures = function(_, area) return EXPLORED[area] end,
    }
    local ns = Mock.load("Json", "Settings", "Swap", "Zones", "Way", "Pin", "Marks", "MapLayer", "Tools", "Map")
    return ns, ns.Map
end

-- two pieces on 1429: 901 unexplored (three-point open loop), 902 explored
local function stubPieces(ns)
    rawset(ns, "MapOverlays", { achievements = { [627] = 1429 }, pieces = { [1429] = {
        { area = 901, ach = 627, x = 0.3, y = 0.25, indoor = false, loops = { { 0.2, 0.2, 0.4, 0.2, 0.4, 0.3 } } },
        { area = 902, ach = 627, x = 0.6, y = 0.6, indoor = false, loops = { { 0.55, 0.55, 0.7, 0.55, 0.7, 0.7 } } },
    } } })
end

function T.test_tints()
    local ns, MP = setup()
    local names = {}
    for k in pairs(MP.TINTS or {}) do names[#names + 1] = k end
    table.sort(names)
    eq(#names, 9, "tint count")
    eq(names[1], "blue") eq(names[2], "darkened") eq(names[3], "faded") eq(names[4], "gold")
    eq(names[5], "gray") eq(names[6], "green") eq(names[7], "original") eq(names[8], "purple") eq(names[9], "red")
    eq(MP.Tint(), "darkened", "default tint")
    local d = MP.TINTS.darkened
    eq(d[1], 0) eq(d[2], 0) eq(d[3], 0)
    assert(math.abs(d[4] - 0.45) < 1e-9, "darkened alpha")
    eq(MP.SetTint("gold"), true, "set gold")
    eq(MP.Tint(), "gold")
    eq(_G.TorporSimDB.map.overlayTint, "gold", "tint persisted")
    eq(MP.SetTint("nope"), false, "bad tint")
    eq(MP.Tint(), "gold", "bad tint keeps the old one")
end

function T.test_undiscovered_outlines()
    local ns, MP = setup()
    stubPieces(ns)
    EXPLORED = { [902] = { 1, 2 } } -- 902 explored, 901 not
    local WM = _G.WorldMapFrame
    _G.ShowUIPanel(WM)
    MP.SetMap(1429)
    MP.Refresh()
    local canvas = MP.Canvas and MP.Canvas() or nil
    assert(canvas, "MP.Canvas()")
    local st = MP.OverlayState()
    eq(st.map, 1429) eq(st.tint, "darkened") eq(st.explored, 1) eq(st.shown >= 2, true, "overlays shown")
    local ovs = {}
    for _, c in ipairs({ canvas:GetChildren() }) do if c.ov then ovs[#ovs + 1] = c end end
    local tint, dashes = 0, 0
    local hover
    for _, f in ipairs(ovs) do
        if f.ovArea == 901 then
            if f.ovTint then tint = tint + 1 else dashes = dashes + 1; hover = hover or f end
        elseif f.ovArea == 902 then
            assert(false, "explored subzone drawn: 902")
        end
    end
    eq(tint, 1, "one tint quad")
    assert(dashes >= 4, "dashed outline segments: " .. dashes)
    local G = _G.GameTooltip
    local sc = hover:GetScript("OnEnter")
    assert(sc, "hover label script")
    sc(hover)
    eq(G._lines and G._lines[1], "Undiscovered: Test Subzone", "hover label")
    clean()
end

for k, f in pairs(T) do T[k] = function() local ok, err = pcall(f); clean(); assert(ok, err) end end
return T