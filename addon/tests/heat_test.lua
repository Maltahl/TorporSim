-- Heat.lua (F385): own kill cells per map (100x100 grid), filter by mob, off by default, John tools heat.show / heat.cells.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function setup(o)
    o = o or {}
    Mock.reset({ name = "Me" })
    _G.TorporSimDB = {}
    _G.InCombatLockdown = function() return false end
    _G.C_Map = { GetBestMapForUnit = function() return o.map or 1429 end,
        GetPlayerMapPosition = function() return { x = o.x or 0.5, y = o.y or 0.25 } end }
    local ns = Mock.load("Json", "Settings", "Tools", "Farms", "Heat")
    return ns.Heat, ns
end

function T.test_cell_math_and_edges()
    local H = setup()
    local cx, cy = H.Cell(0, 0); assert(cx == 0 and cy == 0)
    cx, cy = H.Cell(1, 1); assert(cx == 99 and cy == 99, "x=1 stays in the last cell")
    cx, cy = H.Cell(0.505, 0.256); assert(cx == 50 and cy == 25)
    assert(H.Cell(-0.01, 0.5) == nil and H.Cell(0.5, 1.2) == nil and H.Cell("a", 0.5) == nil and H.Cell(0 / 0, 0.5) == nil)
end

function T.test_off_by_default_but_kills_still_recorded()
    local H, ns = setup()
    assert(ns.Settings.Get("heatMap") == false)
    assert(H.Record("Boar", 1429, 0.5, 0.25) == true)
    assert(H.Record("Boar", 1429, 0.5, 0.25) == true)
    local c = H.Cells(1429)
    assert(#c == 1 and c[1].n == 2 and c[1].cx == 50 and c[1].cy == 25)
end

function T.test_filter_by_mob()
    local H = setup()
    H.Record("Boar", 1429, 0.1, 0.1); H.Record("Boar", 1429, 0.1, 0.1); H.Record("Wolf", 1429, 0.9, 0.9)
    assert(#H.Cells(1429) == 2)
    local c = H.Cells(1429, "Boar"); assert(#c == 1 and c[1].n == 2)
    assert(#H.Cells(1429, "Nobody") == 0 and #H.Cells(1500) == 0)
end

function T.test_cap_drops_lowest_cells()
    local H = setup()
    H.CAP = 5
    for i = 0, 4 do for _ = 1, i + 2 do H.Record("Boar", 1, i / 100 + 0.001, 0.5) end end
    H.Record("Boar", 1, 0.9, 0.5) -- sixth cell: the lowest (2 kills) goes
    local c = H.Cells(1)
    assert(#c == 5, #c)
    for _, x in ipairs(c) do assert(not (x.cx == 0), "lowest cell dropped") end
end

function T.test_per_mob_cells_are_capped_tighter_than_the_map()
    local H = setup()
    H.MOB_CELL_CAP = 3
    for i = 0, 5 do H.Record("Boar", 1, i / 100 + 0.001, 0.5) end
    assert(#H.Cells(1, "Boar") == 3, #H.Cells(1, "Boar"))
    assert(#H.Cells(1) == 6, "the all-mobs layer keeps its own cap")
end

function T.test_shade_scales_with_count()
    local H = setup()
    for _ = 1, 10 do H.Record("Boar", 1, 0.1, 0.1) end
    H.Record("Boar", 1, 0.8, 0.8)
    local c = H.Cells(1)
    table.sort(c, function(a, b) return a.n > b.n end)
    assert(c[1].a > c[2].a and c[1].a <= 0.8 and c[2].a >= 0.2)
end

function T.test_record_here_uses_player_position_and_skips_secret_or_missing()
    local H = setup({ map = 1429, x = 0.3, y = 0.7 })
    assert(H.RecordHere("Boar") == true)
    local c = H.Cells(1429); assert(#c == 1 and c[1].cx == 30 and c[1].cy == 70)
    _G.C_Map.GetPlayerMapPosition = function() return nil end
    assert(H.RecordHere("Boar") == false)
    _G.C_Map = nil
    assert(H.RecordHere("Boar") == false)
end

function T.test_tools_toggle_and_query()
    local H, ns = setup()
    H.Record("Boar", 1429, 0.5, 0.5)
    local r = ns.Tools.Call("heat.show", { on = true, mob = "Boar" })
    assert(r.ok, r.err); assert(ns.Settings.Get("heatMap") == true and H.Filter() == "Boar")
    ns.Tools.Call("heat.show", { on = false })
    assert(ns.Settings.Get("heatMap") == false)
    local q = ns.Tools.Call("heat.cells", { map = 1429 })
    assert(q.ok and q.r.total == 1 and q.r.cells[1].n == 1, q.err)
end

function T.test_a_looted_kill_records_one_cell_and_a_reloot_does_not()
    local H, ns = setup({ map = 1429, x = 0.5, y = 0.25 })
    local F = ns.Farms
    F.ReadLoot = function() return { { money = true, qty = 5, sources = { { guid = "Creature-0-1-2-3-100-0001", qty = 5 } } } } end
    F.OnLoot({ [100] = "Boar" })
    F.OnLoot({ [100] = "Boar" }) -- same corpse again
    local c = H.Cells(1429, "Boar")
    assert(#c == 1 and c[1].n == 1, "one kill, one count: " .. #c .. "/" .. tostring(c[1] and c[1].n))
end

function T.test_world_map_draws_only_when_on()
    local H, ns = setup({ map = 1429 })
    H.Record("Boar", 1429, 0.5, 0.5)
    local function frame()
        return setmetatable({ shown = false }, { __index = function(_, k)
            if k == "Show" then return function(s) s.shown = true end end
            if k == "Hide" then return function(s) s.shown = false end end
            if k == "CreateTexture" then return function() return frame() end end
            if k == "GetWidth" then return function() return 1000 end end
            if k == "GetHeight" then return function() return 500 end end
            return function() end
        end })
    end
    local made, canvas = {}, frame()
    _G.CreateFrame = function() local f = frame(); made[#made + 1] = f; return f end
    _G.WorldMapFrame = { GetCanvas = function() return canvas end, GetMapID = function() return 1429 end }
    H.RefreshWorld(); assert(#made == 0, "off by default: nothing drawn")
    ns.Settings.Set("heatMap", true)
    H.RefreshWorld(); assert(#made == 1 and made[1].shown, "one cell drawn")
    ns.Settings.Set("heatMap", false)
    H.RefreshWorld(); assert(not made[1].shown, "hidden again when switched off")
    _G.CreateFrame, _G.WorldMapFrame = nil
end

local function fakeframe()
    local function frame()
        return setmetatable({ shown = false }, { __index = function(_, k)
            if k == "Show" then return function(s) s.shown = true end end
            if k == "Hide" then return function(s) s.shown = false end end
            if k == "CreateTexture" then return function() return frame() end end
            if k == "GetWidth" then return function() return 1000 end end
            if k == "GetHeight" then return function() return 500 end end
            if k == "GetZoom" then return function() return 0 end end
            return function() end
        end })
    end
    return frame
end

local function fill(H, n)
    H.CAP = 10000
    for i = 0, n - 1 do H.Record("Boar", 1429, ((i % 100) + 0.5) / 100, (math.floor(i / 100) + 0.5) / 100) end
end

function T.test_draw_counts_stay_within_the_cap_when_the_map_holds_more()
    local H, ns = setup({ map = 1429, x = 0.5, y = 0.05 })
    fill(H, 1000)
    assert(#H.Cells(1429) == 1000)
    local frame = fakeframe()
    local made, calls = {}, 0
    _G.CreateFrame = function() local f = frame(); made[#made + 1] = f; return f end
    _G.WorldMapFrame = { GetCanvas = function() return frame() end, GetMapID = function() return 1429 end }
    _G.Minimap = frame()
    _G.CreateVector2D = function(x, y) return { x = x, y = y } end
    _G.C_Map.GetWorldPosFromMapPos = function(_, v) calls = calls + 1; return 1, { x = v.x * 10000, y = v.y * 10000 } end
    ns.Marks = { MINIMAP_YARDS = { [0] = 466 }, Rel = function(P, E, S, T) return T.x - P.x, T.y - P.y end,
        MinimapXY = function(e, s) return e, -s, true end }
    ns.Settings.Set("heatMap", true)
    H.RefreshWorld()
    assert(#made == H.DRAW_MAX, "world frames " .. #made)
    local shown = 0; for _, f in ipairs(made) do if f.shown then shown = shown + 1 end end
    assert(shown == H.DRAW_MAX, shown)
    local before = #made
    calls = 0
    H.RefreshMini(true)
    local mini = #made - before
    assert(mini <= H.DRAW_MAX and mini > 0, "mini frames " .. mini)
    assert(calls < 1000, "world pos calls bounded by the box prefilter: " .. calls)
    -- the player has not moved: the ticker refresh does nothing
    calls = 0; H.RefreshMini()
    assert(calls == 0, "no recompute when not moved: " .. calls)
    _G.CreateFrame, _G.WorldMapFrame, _G.Minimap, _G.CreateVector2D = nil
end

return T
