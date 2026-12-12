-- MapLayer.lua (F253 town and travel pins, find-nearest; F254 zone level + fishing on map hover). Clean-room spec
-- wow-forever-cleanroom/specs/naowh-map-and-town.md section 9, with a fake map and a fake player.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local MAPS = { [1429] = { name = "Elwynn Forest", mapType = 3, parentMapID = 1415, cont = 0, ox = 0, oy = 0 },
    [1453] = { name = "Stormwind City", mapType = 3, parentMapID = 1415, cont = 0, ox = 1000, oy = 0 },
    [1440] = { name = "Ashenvale", mapType = 3, parentMapID = 1414, cont = 1, ox = 0, oy = 0 },
    [1415] = { name = "Eastern Kingdoms", mapType = 2, parentMapID = 947 }, [1414] = { name = "Kalimdor", mapType = 2, parentMapID = 947 } }
local DATA = {
    ["Elwynn Forest"] = { fish = -70, m = { 42, 65, 80, 80 }, s = { 50, 60, "AH" },
        v = { { 43.8, 65.8, "inn", "A", "Innkeeper Farley" }, { 40, 60, "inn", "H", "Horde Innkeeper" }, { 49.8, 39.5, "trainer", "A", "Priestess Anetta", "PRIEST" },
            { 41, 66, "trainer", "A", "Mage Trainer", "MAGE" }, { 42, 67, "trainer", "A", "Herb Trainer", "prof" }, { 44, 66, "stable", "A", "Stable Master" },
            { 41.7, 65.9, "repair", "A", "Andrew Krighton" }, { 42.1, 67.3, "vendor", "A", "Brog Hamfist" } } },
    ["Stormwind City"] = { fish = -20, m = { 60, 70 }, s = {}, v = { { 64.3, 80.7, "bank", "A", "Olivia Burnside" }, { 62.8, 75.0, "vendor", "A", "Trade Vendor" } } },
    ["Ashenvale"] = { fish = 55, m = { 35, 48 }, s = {}, v = {} },
}

local function setup(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    _G.UnitFactionGroup = function() return o.faction or "Alliance", o.faction or "Alliance" end
    _G.UnitClass = function() return "x", o.class or "PRIEST" end
    _G.UnitLevel = function() return o.level or 20 end
    _G.InCombatLockdown = function() return o.combat or false end
    _G.IsInInstance = function() if o.instance then return true, "party" end return false, "none" end
    _G.CreateVector2D = function(x, y) return { x = x, y = y } end
    _G.C_Map = {
        GetMapInfo = function(id) return MAPS[id] end,
        GetBestMapForUnit = function() return o.map or 1429 end,
        GetPlayerMapPosition = function() return { GetXY = function() return (o.px or 42) / 100, (o.py or 65) / 100 end } end,
        GetWorldPosFromMapPos = function(id, v) local m = MAPS[id]; if not (m and m.cont) then return nil end return m.cont, { x = m.ox + v.x * 1000, y = m.oy + v.y * 1000 } end,
    }
    local ns = Mock.load("Json", "Settings", "Zones", "Way", "Pin", "MapLayer")
    ns.MapData = DATA
    return ns, ns.MapLayer
end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function names(pins) local t = {}; for _, p in ipairs(pins) do t[p.name] = p end return t end
local function wrap(f) return function()
    local p = _G.print
    local ok, err = pcall(f)
    _G.print = p
    for _, k in ipairs({ "C_Map", "CreateVector2D", "InCombatLockdown", "IsInInstance" }) do _G[k] = nil end
    assert(ok, err)
end end
local ALL = { mailbox = true, spirit = true, flight = true, inn = true, bank = true, auction = true, stable = true, repair = true, trainer = true, vendor = true, dock = true }

T.test_faction_filter_hides_other_side = wrap(function()
    local _, ML = setup()
    local n = names(ML.Pins("Elwynn Forest", { side = "A", class = "PRIEST", kinds = ALL }))
    assert(n["Innkeeper Farley"], "own side"); eq(n["Horde Innkeeper"], nil, "other side hidden")
    n = names(ML.Pins("Elwynn Forest", { side = "H", class = "PRIEST", kinds = ALL }))
    assert(n["Horde Innkeeper"]); eq(n["Innkeeper Farley"], nil)
end)

T.test_trainer_only_own_class = wrap(function()
    local _, ML = setup()
    local n = names(ML.Pins("Elwynn Forest", { side = "A", class = "PRIEST", kinds = ALL }))
    assert(n["Priestess Anetta"]); eq(n["Mage Trainer"], nil); assert(n["Herb Trainer"], "profession trainers for everyone")
end)

T.test_stable_only_for_hunters = wrap(function()
    local _, ML = setup()
    eq(names(ML.Pins("Elwynn Forest", { side = "A", class = "PRIEST", kinds = ALL }))["Stable Master"], nil)
    assert(names(ML.Pins("Elwynn Forest", { side = "A", class = "HUNTER", kinds = ALL }))["Stable Master"])
end)

T.test_cities_only_keeps_mailbox_on_questing_map = wrap(function()
    local _, ML = setup()
    local pins = ML.Pins("Elwynn Forest", { side = "A", class = "PRIEST", kinds = ALL, citiesOnly = true })
    local kinds = {}
    for _, p in ipairs(pins) do kinds[p.kind] = (kinds[p.kind] or 0) + 1 end
    eq(kinds.mailbox, 2); eq(kinds.spirit, 1); eq(kinds.inn, 1); eq(kinds.repair, 1, "repair stays: questing players need it")
    eq(kinds.vendor, nil); eq(kinds.trainer, nil)
    kinds = {}
    for _, p in ipairs(ML.Pins("Stormwind City", { side = "A", class = "PRIEST", kinds = ALL, citiesOnly = true })) do kinds[p.kind] = true end
    assert(kinds.bank and kinds.vendor, "capitals keep everything")
    -- a kind switched off in the drawer is gone
    local k2 = {}; for k in pairs(ALL) do k2[k] = true end; k2.mailbox = false
    for _, p in ipairs(ML.Pins("Elwynn Forest", { side = "A", class = "PRIEST", kinds = k2 })) do assert(p.kind ~= "mailbox") end
end)

T.test_docks_from_the_crossings = wrap(function()
    local _, ML = setup()
    local docks = {}
    for _, p in ipairs(ML.Pins("Wetlands", { side = "A", class = "PRIEST", kinds = ALL })) do if p.kind == "dock" then docks[#docks + 1] = p end end
    eq(#docks, 2, "Menethil: to Auberdine and to Theramore"); assert(docks[1].name:find("Auberdine"), docks[1].name); eq(docks[1].dest, "Darkshore")
    for _, p in ipairs(ML.Pins("Wetlands", { side = "H", class = "PRIEST", kinds = ALL })) do assert(p.kind ~= "dock", "Alliance boats are not Horde pins") end
end)

T.test_find_sorts_by_distance_other_continent_last = wrap(function()
    local _, ML = setup({ map = 1429, px = 42, py = 65 })
    local r = ML.Find("mailbox", { side = "A", class = "PRIEST" })
    eq(#r, 4)
    eq(r[1].zone, "Elwynn Forest"); eq(r[1].x, 42, "nearest first")
    assert(r[1].d < r[2].d and r[2].d < r[3].d, "sorted")
    eq(r[4].zone, "Ashenvale", "other continent last"); eq(r[4].d, nil, "no distance across continents")
    -- by name, any case
    r = ML.Find("farley", { side = "A", class = "PRIEST" })
    eq(#r, 1); eq(r[1].name, "Innkeeper Farley")
    -- the other side's NPCs are not offered
    eq(#ML.Find("horde innkeeper", { side = "A", class = "PRIEST" }), 0)
end)

T.test_find_in_instance_shows_hint_only = wrap(function()
    local _, ML = setup({ instance = true })
    local r = ML.Find("mailbox", { side = "A", class = "PRIEST" })
    eq(#r, 0); assert(r.hint and r.hint:find("instance"), tostring(r.hint))
end)

T.test_find_click_pins_the_place = wrap(function()
    local ns, ML = setup()
    local r = ML.Find("bank", { side = "A", class = "PRIEST" })
    ML.Go(r[1])
    eq(ns.Pin.Owner(), "paste"); eq(ns.Pin.req.paste.title, "Olivia Burnside (banker)")
end)

T.test_zone_level_colour_rules = wrap(function()
    local _, ML = setup()
    eq(select(4, ML.LevelColour(10, 15, 25)), "low"); eq(select(4, ML.LevelColour(30, 15, 25)), "grey"); eq(select(4, ML.LevelColour(20, 15, 25)), "yellow")
    eq(select(4, ML.LevelColour(27, 15, 25)), "green", "just above the zone, not grey yet")
    local r, g = ML.LevelColour(10, 15, 25); eq(r, 1); eq(g < 0.2, true, "five or more below the zone: red")
    r, g = ML.LevelColour(12, 15, 25); eq(r, 1); eq(g > 0.4 and g < 0.7, true, "three below: orange")
end)

T.test_fishing_colour_with_modifier = wrap(function()
    local _, ML = setup()
    local lo, hi = ML.FishRange(130); eq(lo, 130); eq(hi, 225)
    eq(ML.FishColour(120 + 25, 130), "yellow"); eq(ML.FishColour(100, 130), "red"); eq(ML.FishColour(225, 130), "green"); eq(ML.FishColour(nil, 130), "grey")
    eq(select(1, ML.FishRange(-70)), 1, "never below 1")
end)

T.test_zone_lines_on_hover = wrap(function()
    local _, ML = setup({ level = 14 })
    local l1, l2 = ML.ZoneLines("Elwynn Forest", 14, nil)
    assert(l1:find("Level 1%-10"), l1); assert(l2:find("Fishing 1%-25"), l2)
    eq(select(1, ML.ZoneLines("Nowhere", 14, nil)), nil, "no data: no line")
    for _, s in ipairs({ l1, l2 }) do assert(not s:find("[\128-\255]"), "ASCII only (the font lacks arrows)") end
end)

T.test_redraw_in_combat_deferred = wrap(function()
    local ns, ML = setup()
    _G.WorldMapFrame = { shown = true, IsShown = function(s) return s.shown end, GetMapID = function() return 1429 end }
    local drew = 0
    ML.Draw = function() drew = drew + 1 end
    _G.InCombatLockdown = function() return true end
    ML.Refresh()
    eq(drew, 0, "no pin redraw in combat")
    _G.InCombatLockdown = function() return false end
    ML.OnEvent("PLAYER_REGEN_ENABLED")
    eq(drew, 1, "after combat")
    _G.WorldMapFrame = nil
end)

T.test_generated_map_data_loads = wrap(function()
    local ns = Mock.load("MapData")
    local e = ns.MapData["Elwynn Forest"]
    assert(e and #e.m >= 2 and #e.m % 2 == 0, "Elwynn mailboxes as x, y pairs")
    eq(e.fish, -70, "classic fishing base")
    assert(#e.s % 3 == 0 and #e.v > 0)
    local kinds = {}
    for _, d in pairs(ns.MapData) do for _, v in ipairs(d.v) do kinds[v[3]] = true; assert(v[1] >= 0 and v[1] <= 100 and v[2] >= 0 and v[2] <= 100) end end
    for _, k in ipairs({ "flight", "inn", "bank", "repair", "trainer", "vendor", "stable", "auction" }) do assert(kinds[k], k) end
end)

return T
