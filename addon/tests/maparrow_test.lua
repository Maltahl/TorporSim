-- 4.21 P3A.1: the "you are here" arrow must never be invisible. The legacy "Interface\Minimap\MinimapArrow" path renders blank
-- inside CreateTexture on 16001, so the arrow is a dedicated top-level child Frame above every pin/overlay frame using
-- Media\map_me.tga plus a pulsing locator ring; and when the player's map differs from the one on screen (parent/continent
-- view, or an instance while the overworld is open) the arrow is projected across maps, or pinned at the instance's
-- overworld entrance with a "You (inside <Instance>)" tooltip instead of vanishing.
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
local function near(a, b, what) assert(math.abs(a - b) < 1e-6, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local MAPS = { [1429] = { mapID = 1429, name = "Elwynn Forest", mapType = 3, parentMapID = 1415 },
    [1415] = { mapID = 1415, name = "Eastern Kingdoms", mapType = 2, parentMapID = 947 },
    [947] = { mapID = 947, name = "Azeroth", mapType = 1, parentMapID = 0 },
    [43] = { mapID = 43, name = "Deadmines", mapType = 4, parentMapID = 1429 } }
local LAYER = { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 }
local RECTS = { [1429] = { 0.4, 0.6, 0.7, 0.9 }, [43] = { 0.3, 0.5, 0.4, 0.6 } } -- minX, maxX, minY, maxY on the parent

-- o.player: the map the player stands on (nil = nowhere); o.view: the map opened on screen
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
        GetBestMapForUnit = function() return o.player or 1429 end,
        GetPlayerMapPosition = function(m)
            if m ~= (o.player or 1429) then return nil end
            return { GetXY = function() return 0.42, 0.65 end }
        end,
        GetMapArtLayers = function(id) if MAPS[id] then return { LAYER } end end,
        GetMapArtLayerTextures = function(id) local t = {}; for i = 1, 12 do t[i] = id * 100 + i end return t end,
        GetMapChildrenInfo = function(id)
            local out = {}
            for _, m in pairs(MAPS) do if m.parentMapID == id then out[#out + 1] = m end end
            return out
        end,
        GetMapRectOnMap = function(id, parent) local r = RECTS[id]; if r and parent == MAPS[id].parentMapID then return r[1], r[2], r[3], r[4] end end,
        GetMapInfoAtPosition = function(id, x, y) return MAPS[id] end,
        GetWorldPosFromMapPos = function(id, v) if id == 1429 then return { x = v.x * 1000, y = v.y * 1000 } end end,
        GetMapPosFromWorldPos = function(v, id) if id == 1415 then return { x = v.x / 10000, y = v.y / 10000 } end end,
    }
    local WM = _G.WorldMapFrame
    local wmMap = 1429
    WM.GetMapID = function() return wmMap end
    WM.OnMapChanged = function() end
    WM.SetMapID = function(self, id) wmMap = id; self:OnMapChanged() end
    _G.ToggleWorldMap = function() if WM:IsShown() then _G.HideUIPanel(WM) else _G.ShowUIPanel(WM) end end
    local ns = Mock.load("Json", "Settings", "Swap", "Zones", "Way", "Pin", "Marks", "MapLayer", "Tools", "Map")
    return ns, ns.Map, WM
end

-- the arrow: a child Frame of the canvas (not a bare texture) carrying Media\map_me.tga and a coloured locator ring
local function arrowFrame(canvas)
    local kids = { canvas:GetChildren() }
    for i = 1, #kids do
        local c = kids[i]
        if c._kind == "Frame" then
            for _, r in ipairs(c._regions or {}) do
                if r._tex and r._tex:find("map_me", 1, true) then return c end
            end
        end
    end
end

function T.test_arrow_is_a_top_level_frame_with_the_map_me_texture_and_a_ring()
    local ns, MP, WM = setup()
    WM:Show()
    assert(MP.IsShown())
    local canvas = _G.TorporSimWorldMap.GetCanvas()
    local af = arrowFrame(canvas)
    assert(af, "the arrow is a dedicated child Frame of the canvas, not a bare MinimapArrow texture")
    assert(af:GetFrameLevel() >= canvas:GetFrameLevel() + 95, "above every pin/overlay frame (canvas + 95)")
    local ring
    for _, r in ipairs(af._regions or {}) do if r._color then ring = r end end
    assert(ring, "a locator ring texture rides the arrow")
    for _, r in ipairs(canvas._regions or {}) do
        assert(not (r._tex == "Interface\\Minimap\\MinimapArrow"), "the legacy blank-prone texture is gone")
    end
    local a = MP.ArrowInfo()
    eq(a.mode, "direct"); near(a.x, 0.42); near(a.y, 0.65); assert(a.shown)
    clean()
end

function T.test_arrow_projects_across_a_parent_view()
    local ns, MP, WM = setup({ player = 1429 })
    WM:Show()
    MP.SetMap(1415) -- the continent view while the player is in Elwynn: GetPlayerMapPosition(1415) is nil
    local a = MP.ArrowInfo()
    eq(a.mode, "projected", "the arrow projects the player map onto the continent view")
    near(a.x, 0.042); near(a.y, 0.065)
    assert(a.shown, "the arrow never vanishes on a parent view")
    clean()
end

function T.test_arrow_pins_the_instance_entrance_with_a_tooltip()
    local ns, MP, WM = setup({ player = 43 })
    WM:Show()
    MP.SetMap(1415) -- overworld while inside Deadmines
    local a = MP.ArrowInfo()
    eq(a.mode, "entrance", "inside an instance on the overworld the arrow pins the entrance")
    eq(a.tip, "You (inside Deadmines)")
    near(a.x, 0.04); near(a.y, 0.05) -- entrance centre on Elwynn (0.4, 0.5) projected onto EK
    assert(a.shown)
    clean()
end

for k, f in pairs(T) do T[k] = function() local ok, err = pcall(f); clean(); assert(ok, err) end end
return T