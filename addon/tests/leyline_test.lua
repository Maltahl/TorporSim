-- F167 Leyline.lua: Skyborne ley line / convergence spots (shipped + own finds), 40-yard match, buff confirm, combat wait, pins, John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local clock, timers, buffs, pos
local function setup()
    Mock.reset()
    _G.print = function() end
    _G.CreateFrame = nil
    _G.TorporSimDB = {}
    clock, timers, buffs, pos = 1000, {}, {}, { map = 10, x = 50, y = 50, wx = 1000, wy = 2000 }
    _G.time = function() return clock end
    _G.GetTime = function() return clock end
    _G.InCombatLockdown = function() return Mock.combat end
    _G.C_Timer = { After = function(s, f) timers[#timers + 1] = { s = s, f = f } end }
    local ns = Mock.load("Json", "Settings", "Tools", "Leyline")
    ns.Leyline.readBuffs = function() return buffs end
    ns.Leyline.here = function() return pos end
    return ns
end
local function fire() local t = table.remove(timers, 1); if t then t.f() end return t end

T.test_shipped_data_kinds_are_known = function()
    local L = setup().Leyline
    for _, s in ipairs(L.Spots()) do assert(s.kind == "ley" or s.kind == "conv", "kind") end
end

T.test_match_within_40_yards_is_the_same_spot = function()
    local L = setup().Leyline
    local list = { { map = 10, wx = 1000, wy = 2000, kind = "ley" } }
    eq(L.Match(list, 10, 1030, 2020), 1, "36 yards")
    eq(L.Match(list, 10, 1040, 2010), nil, "41 yards")
    eq(L.Match(list, 11, 1000, 2000), nil, "other map")
end

T.test_new_buff_of_60s_confirms_and_saves_a_find = function()
    local ns = setup(); local L = ns.Leyline
    buffs = { { id = 1, duration = 3600 } } -- an old long buff stays old
    L.OnCast()
    eq(#timers, 1, "first look queued"); eq(timers[1].s, 0.5)
    buffs = { { id = 1, duration = 3600 }, { id = 99, duration = 90 } }
    fire()
    eq(#L.Found(), 1, "found"); eq(L.Found()[1].map, 10)
    eq(#timers, 0, "stops after confirm")
end

T.test_short_or_old_buff_does_not_confirm_and_looks_four_more_times = function()
    local L = setup().Leyline
    buffs = { { id = 5, duration = 3600 } }
    L.OnCast()
    local n = 0
    while fire() do n = n + 1 end
    eq(n, 5, "first + 4 retries"); eq(#L.Found(), 0)
    buffs = {}; L.OnCast()
    buffs = { { id = 7, duration = 30 } }
    while fire() do end
    eq(#L.Found(), 0, "30 s buff")
end

T.test_find_near_known_spot_is_not_added_twice = function()
    local L = setup().Leyline
    L.OnCast(); buffs = { { id = 9, duration = 60 } }; fire()
    clock = 2000; pos.wx = 1010; L.OnCast(); buffs = { { id = 9, duration = 60 }, { id = 10, duration = 60 } }; fire()
    eq(#L.Found(), 1, "same spot")
end

T.test_combat_at_cast_takes_no_baseline_and_finds_nothing = function()
    local L = setup().Leyline
    Mock.combat = true
    buffs = { { id = 9, duration = 60 } } -- the cast's own buff, already there
    L.OnCast(); eq(#timers, 0, "no look in combat")
    Mock.combat = false
    L.OnRegen(); while fire() do end
    eq(#L.Found(), 0, "stale baseline cannot make a find")
end

T.test_combat_mid_chain_waits_for_combat_end = function()
    local L = setup().Leyline
    L.OnCast(); buffs = { { id = 9, duration = 60 } }
    Mock.combat = true; fire(); eq(#L.Found(), 0)
    Mock.combat = false; L.OnRegen(); eq(#timers, 1); fire(); eq(#L.Found(), 1)
end

T.test_second_cast_cancels_the_first_chain = function()
    local L = setup().Leyline
    L.OnCast(); L.OnCast()
    local n = 0
    while fire() do n = n + 1 end
    eq(n, 6, "one first look of the stale chain is a no-op, new chain has 5") -- 1 stale + 5
end

T.test_found_is_capped_and_bad_entries_are_dropped = function()
    local L = setup().Leyline
    local f = L.Found()
    for i = 1, 250 do f[#f + 1] = { map = 10, x = i % 100, y = 5, wx = i * 100, wy = 0, kind = "ley" } end
    f[#f + 1] = { map = 10, x = "evil", y = 1 }
    f[#f + 1] = "junk"
    L.Prune()
    eq(#L.Found(), L.MAX, "cap")
    eq(L.Found()[#L.Found()].wx, 25000, "newest kept")
    for _, s in ipairs(L.Spots()) do assert(type(s.x) == "number" and type(s.y) == "number") end
    local bad = { { map = 10, x = "a", y = 1 }, { map = 10, x = 1, y = 2, junk = {} } }
    _G.TorporSimDB.leyline.found = bad
    eq(#L.Spots(), 1); eq(L.Spots()[1].junk, nil, "unknown field dropped")
end

T.test_show_replaces_earlier_leyline_pins = function()
    local ns = setup(); local L = ns.Leyline
    local sets = {}
    ns.Marks = { points = { { kind = "ley", x = 1, y = 1, map = 10 }, { kind = nil, x = 2, y = 2, map = 10 } },
        Set = function(pts) sets[#sets + 1] = pts; return #pts end }
    L.SHIPPED = { { map = 10, x = 5, y = 5, kind = "conv" } }
    eq(L.Show(10), 1); eq(L.Show(10), 1)
    eq(#ns.Marks.points, 1, "old ley pin dropped, John's pin kept"); eq(ns.Marks.points[1].x, 2)
end

T.test_pins_for_map_and_marks_points = function()
    local ns = setup(); local L = ns.Leyline
    L.OnCast(); buffs = { { id = 9, duration = 60 } }; fire()
    local pts = L.Points(10)
    eq(#pts, 1); eq(pts[1].map, 10); eq(pts[1].x, 50)
    eq(#L.Points(99), 0)
end

T.test_john_tool_registered_and_safe = function()
    local ns = setup()
    assert(ns.Tools.reg["leyline.spots"], "tool"); eq(ns.Tools.reg["leyline.spots"].kind, "read")
    assert(not ns.Tools.ProtectedName("leyline.show"))
end

return T
