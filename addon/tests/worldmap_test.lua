-- F308: Map.lua, our world map window replaces WorldMapFrame (swap F306, hide mode, Blizzard's map in combat). Continent view
-- stitched from zone art layers (C_Map art layers + child rects), zoom at cursor, pan, click into a zone / right-click up, our layers
-- (F253 town pins, Marks pins, F293 route badges, F254 zone level line) re-hosted on our canvas, John tools (F300).
local here = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")
local Mock = dofile(here .. "/wow_mock.lua")
local W = dofile(here .. "/wow_frames.lua")
local T = {}
-- the widget layer installs a whole fake client into _G: put _G (and string.format) back after each test
local G0, fmt0 = {}, string.format
for k, v in pairs(_G) do G0[k] = v end
local function clean()
    for k in pairs(_G) do if G0[k] == nil then _G[k] = nil end end
    for k, v in pairs(G0) do _G[k] = v end
    string.format = fmt0
end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function near(a, b, what) assert(math.abs(a - b) < 1e-6, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local MAPS = { [1429] = { mapID = 1429, name = "Elwynn Forest", mapType = 3, parentMapID = 1415 },
    [1453] = { mapID = 1453, name = "Stormwind City", mapType = 3, parentMapID = 1415 },
    [1415] = { mapID = 1415, name = "Eastern Kingdoms", mapType = 2, parentMapID = 947 },
    [947] = { mapID = 947, name = "Azeroth", mapType = 1, parentMapID = 0 } }
-- art: 1002x668 in 256px tiles -> 4 cols x 3 rows
local LAYER = { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 }
local RECTS = { [1429] = { 0.4, 0.6, 0.7, 0.9 }, [1453] = { 0.42, 0.48, 0.68, 0.74 } } -- minX, maxX, minY, maxY on 1415

local function setup(o)
    o = o or {}
    Mock.reset()
    W.install({})
    Mock.client(W)
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.print = function() end
    _G.UnitFactionGroup = function() return "Alliance", "Alliance" end
    _G.UnitClass = function() return "x", "PRIEST" end
    _G.UnitLevel = function() return 20 end
    _G.CreateVector2D = function(x, y) return { x = x, y = y } end
    _G.C_Map = {
        GetMapInfo = function(id) return MAPS[id] end,
        GetBestMapForUnit = function() return 1429 end,
        GetPlayerMapPosition = function() return { GetXY = function() return 0.42, 0.65 end } end,
        GetMapArtLayers = function(id) if MAPS[id] then return { LAYER } end end,
        GetMapArtLayerTextures = function(id) local t = {}; for i = 1, 12 do t[i] = id * 100 + i end return t end,
        GetMapChildrenInfo = function(id) if id == 1415 then return { MAPS[1429], MAPS[1453] } end return {} end,
        GetMapRectOnMap = function(id, parent) local r = parent == 1415 and RECTS[id]; if r then return r[1], r[2], r[3], r[4] end end,
        GetMapInfoAtPosition = function(id, x, y)
            if id ~= 1415 then return MAPS[id] end
            for cid, r in pairs(RECTS) do if cid ~= 1453 and x >= r[1] and x <= r[2] and y >= r[3] and y <= r[4] then return MAPS[cid] end end
            return MAPS[1415]
        end,
        GetWorldPosFromMapPos = function(id, v) if id == 1429 then return 0, { x = v.x * 1000, y = v.y * 1000 } end end,
        GetMapPosFromWorldPos = function(_, v, id) if id == 1429 then return 0, { x = v.x / 1000, y = v.y / 1000 } end end,
    }
    local WM = _G.WorldMapFrame
    local wmMap = 1429
    WM.GetMapID = function() return wmMap end
    WM.OnMapChanged = function() end
    WM.SetMapID = function(self, id) wmMap = id; self:OnMapChanged() end
    _G.ToggleWorldMap = function() if WM:IsShown() then _G.HideUIPanel(WM) else _G.ShowUIPanel(WM) end end
    local ns = Mock.load("Json", "Settings", "Swap", "Zones", "Way", "Pin", "Marks", "MapLayer", "Tools", "Map")
    ns.MapData = { ["Elwynn Forest"] = { m = { 42, 65 }, s = {}, v = {} } }
    return ns, ns.Map, WM
end

function T.test_tiles_grid_fractions()
    local ns = setup()
    local t = ns.Map.Tiles(LAYER)
    eq(#t, 12, "4x3 tiles")
    near(t[2].x, 256 / 1002, "col 2 x"); near(t[5].y, 256 / 668, "row 2 y"); near(t[1].w, 256 / 1002); near(t[1].h, 256 / 668)
end

function T.test_zoom_at_cursor_keeps_point_and_clamps()
    local ns = setup()
    local MP = ns.Map
    -- zoom 1 -> 2 at the viewport centre: the canvas point under the cursor stays put
    local ox, oy = MP.ZoomAt(1, 0, 0, 501, 334, 2, 1002, 668)
    near(ox, -501); near(oy, -334)
    -- pan never shows past the canvas edge
    ox, oy = MP.Clamp(2, 100, -2000, 1002, 668)
    near(ox, 0); near(oy, -668)
    ox, oy = MP.ZoomAt(2, -501, -334, 0, 0, 1, 1002, 668)
    near(ox, 0); near(oy, 0)
end

function T.test_swap_opens_ours_and_hides_theirs()
    local ns, MP, WM = setup()
    local r = ns.Swap.regs.map
    assert(r, "registered with Swap"); eq(r.frame, "WorldMapFrame"); eq(r.mode, "hide")
    WM:Show()
    assert(MP.IsShown(), "ours open"); assert(not WM:IsShown(), "theirs hidden from its OnShow hook")
    eq(MP.State().map, 1429, "opens on the game's map")
    eq(ns.MapHost(), MP.frame, "layers draw on ours")
    MP.Close()
    eq(ns.MapHost(), WM, "closed: layers back on Blizzard's")
end

function T.test_combat_keeps_blizzards_map()
    local ns, MP, WM = setup()
    Mock.combat = true
    WM:Show()
    assert(WM:IsShown(), "Blizzard's map in combat"); assert(not MP.IsShown(), "ours stays shut")
    Mock.combat = false
end

function T.test_use_blizzard_toggle_and_switch()
    local ns, MP, WM = setup()
    ns.Swap.SetUseBlizzard("map", true)
    WM:Show()
    assert(WM:IsShown() and not MP.IsShown(), "setting on: theirs")
    eq(MP.Open(1429), false, "Open defers to Blizzard's")
    WM:Hide(); ns.Swap.SetUseBlizzard("map", false)
    WM:Show(); assert(MP.IsShown())
    MP.Switch()
    assert(WM:IsShown() and not MP.IsShown(), "switch button: Blizzard's this visit")
end

-- review r1: ours opened by Where / John / Me (not through the swap): the switch button still hands over, no two maps at once
function T.test_switch_from_direct_open_closes_ours()
    local ns, MP, WM = setup()
    _G.C_Map.OpenWorldMap = function(id) _G.ShowUIPanel(WM); WM:SetMapID(id) end
    MP.Open(1415)
    MP.Switch()
    assert(WM:IsShown(), "Blizzard's map open"); assert(not MP.IsShown(), "ours closed")
    eq(ns.MapHost(), WM, "layers back on Blizzard's")
    eq(WM:GetMapID(), 1415, "on the map we were showing")
end

function T.test_toggle_key_closes_ours()
    local ns, MP, WM = setup()
    _G.ToggleWorldMap(); assert(MP.IsShown(), "M opens ours")
    W.Advance(0.1)
    _G.ToggleWorldMap(); assert(not MP.IsShown(), "M again closes ours"); assert(not WM:IsShown())
end

function T.test_follows_blizzard_map_changes()
    local ns, MP, WM = setup()
    WM:Show()
    WM:SetMapID(1415) -- C_Map.OpenWorldMap / a quest link on the hidden Blizzard map
    eq(MP.State().map, 1415, "ours follows")
end

function T.test_continent_is_stitched_from_zone_art()
    local ns, MP = setup()
    MP.Open(1415)
    local d = MP.Drawn()
    eq(#d, 36, "continent 12 + Elwynn 12 + Stormwind 12 tiles")
    local first = d[13] -- Elwynn tile 1 sits at its rect on the continent
    eq(first.file, 1429 * 100 + 1); near(first.x, 0.4); near(first.y, 0.7); near(first.w, 0.2 * 256 / 1002); near(first.h, 0.2 * 256 / 668)
    eq(d[1].file, 1415 * 100 + 1, "continent art first, under the zones")
    MP.Open(1429)
    eq(#MP.Drawn(), 12, "a zone: its own art only")
end

function T.test_click_into_zone_and_right_click_up()
    local ns, MP = setup()
    MP.Open(1415)
    MP.ClickAt(0.5, 0.8, "LeftButton"); eq(MP.State().map, 1429, "zone under the cursor")
    MP.ClickAt(0.5, 0.5, "RightButton"); eq(MP.State().map, 1415, "up to the continent")
end

function T.test_zoom_resizes_canvas_and_pins_follow()
    local ns, MP = setup()
    MP.Open(1429)
    local c = MP.frame:GetCanvas()
    local w1 = c:GetWidth()
    MP.SetZoom(2)
    near(c:GetWidth(), w1 * 2, "canvas doubles")
    eq(MP.State().zoom, 2)
    MP.SetZoom(99); eq(MP.State().zoom, MP.ZOOM_MAX, "clamped")
end

function T.test_layers_draw_on_our_canvas()
    local ns, MP = setup()
    MP.Open(1429)
    local c = MP.frame:GetCanvas()
    local n = ns.MapLayer.Draw()
    assert(n >= 1, "town pins drawn: " .. tostring(n))
    ns.Marks.Set({ { zone = "Elwynn Forest", x = 50, y = 50, label = "here" } }, false, true)
    ns.Marks.RefreshWorld()
    local onOurs = 0
    for _, ch in ipairs({ c:GetChildren() }) do if ch:IsShown() then onOurs = onOurs + 1 end end
    assert(onOurs >= 2, "town + marks pins on our canvas: " .. onOurs)
end

function T.test_hover_shows_zone_level()
    local ns, MP = setup()
    MP.Open(1415)
    local l1 = MP.HoverAt(0.5, 0.8)
    assert(l1 and l1:find("Elwynn Forest", 1, true), "zone name + level under cursor: " .. tostring(l1))
end

function T.test_john_tools()
    local ns, MP = setup()
    local TL = ns.Tools
    for _, n in ipairs({ "map.open", "map.view", "map.switch" }) do assert(TL.reg[n], n) end
    local res = TL.Call("map.open", { zone = "Eastern Kingdoms" })
    eq(res.ok, true, tostring(res.err)); eq(MP.State().map, 1415)
    res = TL.Call("map.view", {})
    eq(res.ok, true); eq(res.r.name, "Eastern Kingdoms")
    eq(TL.Call("map.open", { zone = "Nowhere" }).ok, false)
end

for k, f in pairs(T) do T[k] = function() local ok, err = pcall(f); clean(); assert(ok, err) end end
return T
