-- P3A.3: live ships on the unified map. ShipsData.lua (tools/build-ship-data.mjs) must carry boats, zeppelins, Zephras Isle
-- airships AND Deeprun Tram cars with real dock names (name -> site -> nearest taxi node -> landmass -> "Dock <id>"); Ships.lua
-- interpolates every ship between its stops (S.Live), answers countdown tooltips (S.ShipTip), draws one clickable pin per live
-- ship on our map canvas (S.DrawMap) and jumps dock-to-dock on click (S.PinClick -> Map.Focus). MapLayer gains a 2-click Flight
-- Master route preview (ML.FMClick x2 -> ML.Preview + a dashed preview line on the canvas).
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
local function near(a, b, what) assert(type(a) == "number" and math.abs(a - b) < 0.01, (what or "") .. ": " .. tostring(a) .. " !~ " .. tostring(b)) end

local MAPS = {
    [1429] = { name = "Elwynn Forest", mapID = 1429 },
    [1415] = { name = "Dun Morogh", mapID = 1415 },
}

local function setup()
    Mock.reset()
    W.install({})
    Mock.client(W)
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.print = function() end
    _G.UnitFactionGroup = function() return "Alliance", "Alliance" end
    _G.CreateVector2D = function(x, y) return { x = x, y = y } end
    _G.C_Map = {
        GetMapInfo = function(id) return MAPS[id] end,
        GetBestMapForUnit = function() return 1429 end,
        GetPlayerMapPosition = function() return { GetXY = function() return 0.42, 0.65 end } end,
        GetMapArtLayers = function(id) if MAPS[id] then return { { file = "a" } } end end,
        GetMapArtLayerTextures = function(id) local t = {}; for i = 1, 4 do t[i] = id * 10 + i end return t end,
        GetMapChildrenInfo = function(id) if id == 1415 then return { MAPS[1429] } end return {} end,
        GetMapRectOnMap = function(id, parent) if parent == 1415 and id == 1429 then return 0.4, 0.6, 0.7, 0.9 end end,
        GetMapInfoAtPosition = function(id) return MAPS[id] end,
        GetMapPosFromWorldPos = function(map) return true, 1, { x = 0.5, y = 0.5 } end,
    }
    -- the game's map window stands in for our own (unopened) map window: the layer canvas lives there
    _G.WorldMapFrame = { IsShown = function() return true end, GetMapID = function() return 1429 end }
    _G.WorldMapFrame.ScrollContainer = { Child = _G.CreateFrame("Frame") }
    local ns = Mock.load("Json", "Settings", "Swap", "Zones", "Way", "Pin", "Marks", "MapLayer", "Tools", "Map", "Ships")
    return ns, ns.Map, ns.Ships, ns.MapLayer
end

-- one round trip: dock 1 (1429) <-> dock 2 (1415), 100 s cycle
local function stub()
    return {
        routes = {
            [1] = { name = "boat Ratchet - Booty Bay", kind = "boat", side = "N", period = 100, stops = {
                { dock = 1, map = 1429, x = 0, y = 0, arr = 10, dep = 30 },
                { dock = 2, map = 1415, x = 100, y = 0, arr = 60, dep = 80 },
            } },
        },
        segments = {}, callers = {}, zones = {},
    }
end

---------------------------------------------------------------- the generated data carries every craft
function T.test_ship_data_kinds_and_names()
    local d = assert(loadfile(here .. "/../TorporSim/ShipsData.lua"))()
    d = (_G.TorporSim and _G.TorporSim.ShipData) or d -- the generated file writes into the namespace, it has no return
    local sd = d.ShipData or d
    local n, trams, zep = 0, 0, 0
    for id, r in pairs(sd.routes) do
        n = n + 1
        assert(type(r.name) == "string" and #r.name > 4, "route " .. tostring(id) .. " has no real name: " .. tostring(r.name))
        assert(not r.name:find("^%a+%s+%-%s*$"), "route " .. tostring(id) .. " name is bare: " .. r.name)
        if r.kind == "tram" then trams = trams + 1 end
        for _, s in ipairs(r.stops) do if s.map == 2991 then zep = zep + 1 end end
    end
    eq(n, 15, "route count (8 boats + 5 zeppelins + 2 trams)")
    eq(trams, 2, "Deeprun Tram cars")
    assert(zep >= 2, "Zephras Isle airship stops on map 2991: " .. zep)
end

---------------------------------------------------------------- live interpolation + countdown
function T.test_ship_live_interpolation()
    local _, _, S = setup()
    S.SetData(stub())
    local t = 0
    -- docked at dock 1 while it waits (phase 20 is between arr 10 and dep 30)
    local a = S.Live(20)
    eq(#a, 1, "one live ship")
    eq(a[1].state, "docked", "docked state")
    eq(a[1].dock, 1, "docked at dock 1")
    near(a[1].x, 0, "docked x"); near(a[1].y, 0, "docked y")
    near(a[1].depIn, 10, "departs in 10 s")
    -- halfway underway (phase 45 is between dep 30 and arr 60)
    local b = S.Live(45)
    eq(b[1].state, "underway", "underway state")
    near(b[1].x, 50, "underway x"); near(b[1].y, 0, "underway y")
    near(b[1].depIn, 35, "next departure 35 s away")
    -- wrapped around the cycle (phase 90: leaving dock 2 towards dock 1)
    local c = S.Live(90)
    eq(c[1].state, "underway", "wrapped underway")
    eq(c[1].dock, 2, "left dock 2")
    near(c[1].x, 100 - 100 / 3, "wrapped x")
    eq(c[1].map, 1415, "wrapped pin stays on the departing map")
end

function T.test_ship_tip_countdown()
    local _, _, S = setup()
    S.SetData(stub())
    local live = S.Live(20)[1]
    local tip = S.ShipTip(live)
    assert(tip:find("departs in", 1, true), "tip counts down: " .. tostring(tip))
    assert(tip:find("0:10", 1, true), "tip shows 0:10: " .. tostring(tip))
    assert(tip:find("Ratchet", 1, true) or tip:find("boat", 1, true), "tip names the ship: " .. tostring(tip))
    local away = S.ShipTip(S.Live(45)[1])
    assert(away:find("0:35", 1, true), "underway tip counts to next departure: " .. tostring(away))
end

---------------------------------------------------------------- pins on the canvas + dock-to-dock jump
function T.test_ship_pin_jump()
    local _, M, S, ML = setup()
    S.SetData(stub())
    assert(M.Open(1429), "our map window opens (that is what builds the canvas)")
    local n = S.DrawMap(20) -- the stub ship is docked at map 1429 then
    assert(n >= 1, "a pin is drawn for the live ship: " .. tostring(n))
    local canvas = (M.Canvas and M.Canvas()) or (ML.Canvas and ML.Canvas()) or nil
    local found = 0
    local kids = {}
    for _, f in ipairs(canvas and canvas._children or {}) do kids[#kids + 1] = f end
    for _, f in ipairs(kids) do if f.shipTag then found = found + 1 end end
    eq(found, 1, "exactly one ship pin frame")
    -- click it: the ship sits at dock 1 (1429); the jump lands on dock 2 (1415)
    local pin = nil
    for _, f in ipairs(kids) do if f.shipTag then pin = f end end
    S.PinClick(pin.shipTag, 20)
    eq(M.State().map, 1415, "dock-to-dock jump switches the map")
    assert(M.State().zoom > 1, "jump zooms in on the destination dock")
end

---------------------------------------------------------------- 2-click Flight Master route preview
function T.test_fm_two_click_preview()
    local _, _, _, ML = setup()
    local a = { name = "Dungar Longdrink", kind = "flight", x = 71.3, y = 72.2, zone = "Stormwind City" }
    local b = { name = "Gryth Thurden", kind = "flight", x = 55.5, y = 47.7, zone = "Ironforge" }
    eq(ML.Preview(), nil, "no preview at first")
    ML.FMClick(a)
    eq(ML.Preview(), nil, "first click only selects")
    ML.FMClick(b)
    local p = ML.Preview()
    assert(type(p) == "table" and p.a == a and p.b == b, "second click previews the route")
    ML.FMClick(a)
    eq(ML.Preview(), nil, "a third click clears the preview")
    ML.FMClick(a); ML.FMClick(b)
    assert(ML.Preview(), "preview again")
    ML.FMClick({ name = "not flight", kind = "inn", x = 1, y = 1 })
    assert(ML.Preview(), "non-flight pins ignore the preview state")
end

for k, f in pairs(T) do T[k] = function() local ok, err = pcall(f); clean(); assert(ok, err) end end
return T