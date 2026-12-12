-- Pin.lua: the one-pin arbiter (F048, clean-room spec waypoint-step-handoff.md + naowh-core-small.md C): priority and handoff,
-- polite clear, read-back, toggle, combat and map-open deferral, ghost corpse, wrong continent, instances, TomTom single mirror,
-- /way parser, arrival rules and the guide-marker feed.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local c -- the fake client: c.pin = { m, x, y } (0-1), c.sets, c.clears, c.snap, c.combat, c.quest
local printed, timers
local function setup(o)
    o = o or {}
    Mock.reset()
    printed, timers = {}, {}
    c = { pin = nil, sets = 0, clears = 0, super = 0, questST = 0, tt = {}, ttRemoved = 0 }
    _G.print = function(s) printed[#printed + 1] = tostring(s) end
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function() return false end }
    _G.GetItemCount = function() return 0 end
    _G.UnitFactionGroup = function() return "Alliance", "Alliance" end
    _G.InCombatLockdown = function() return c.combat or false end
    _G.IsInInstance = function() if c.instance then return true, c.instance end return false, "none" end
    _G.UnitIsGhost = function() return c.ghost or false end
    _G.UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { uiMapID = m, position = { x = x, y = y } } end }
    local function snap(v) return c.snap and math.floor(v * 1000) / 1000 or v end
    _G.C_Map = {
        SetUserWaypoint = function(p) c.sets = c.sets + 1; c.pin = { m = p.uiMapID, x = snap(p.position.x), y = snap(p.position.y) } end,
        ClearUserWaypoint = function() c.clears = c.clears + 1; c.pin = nil end,
        HasUserWaypoint = function() return c.pin ~= nil end,
        GetUserWaypoint = function() if c.pin then return { uiMapID = c.pin.m, position = { x = c.pin.x, y = c.pin.y } } end end,
        GetBestMapForUnit = function() return c.map or 1429 end,
        GetPlayerMapPosition = function() return { GetXY = function() return 0.5, 0.5 end } end,
        GetMapInfo = function(id)
            local t = { [1429] = { name = "Elwynn Forest", mapType = 3, parentMapID = 1415 }, [1453] = { name = "Stormwind City", mapType = 3, parentMapID = 1415 },
                [1415] = { name = "Eastern Kingdoms", mapType = 2, parentMapID = 947 }, [1414] = { name = "Kalimdor", mapType = 2, parentMapID = 947 },
                [1440] = { name = "Ashenvale", mapType = 3, parentMapID = 1414 }, [1437] = { name = "Wetlands", mapType = 3, parentMapID = 1415 },
                [1439] = { name = "Darkshore", mapType = 3, parentMapID = 1414 } }
            return t[id]
        end,
    }
    _G.C_SuperTrack = { SetSuperTrackedUserWaypoint = function() c.super = c.super + 1 end, SetSuperTrackedQuestID = function() c.questST = c.questST + 1 end }
    _G.C_DeathInfo = { GetCorpseMapPosition = function(m) if m == (c.map or 1429) and c.corpse then return { x = c.corpse[1], y = c.corpse[2] } end end }
    _G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end, NewTicker = function() return { Cancel = function() end } end }
    _G.WorldMapFrame = { shown = false, IsShown = function(s) return s.shown end, Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end,
        HookScript = function() end }
    _G.TomTom = nil
    if o.tomtom then
        _G.TomTom = { AddWaypoint = function(_, m, x, y, opt) c.tt[#c.tt + 1] = { m = m, x = x, y = y, title = opt and opt.title }; return #c.tt end,
            RemoveWaypoint = function() c.ttRemoved = c.ttRemoved + 1 end }
    end
    local ns = Mock.load("Json", "Export", "Settings", "Attune", "Way", "Pin", unpack(o.more or {}))
    return ns, ns.Pin
end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function near(a, b, what) assert(math.abs(a - b) < 1e-6, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function runTimers() local t = timers; timers = {}; for _, f in ipairs(t) do f() end end
local function wrap(f) return function()
    local p = _G.print
    local ok, err = pcall(f)
    _G.print = p
    for _, k in ipairs({ "TomTom", "UiMapPoint", "C_Map", "C_SuperTrack", "C_DeathInfo", "C_Timer", "InCombatLockdown", "IsInInstance", "UnitIsGhost", "C_QuestLog", "WorldMapFrame" }) do _G[k] = nil end
    assert(ok, err)
    eq(c.questST, 0, "never super-tracks a quest")
end end

local A = { map = 1429, x = 40, y = 60, title = "A" }
local B = { map = 1453, x = 70, y = 20, title = "B" }

T.test_arbiter_priority = wrap(function()
    local _, P = setup()
    P.Request("route", A)
    eq(c.pin.m, 1429); eq(P.Owner(), "route")
    P.Request("guide", B) -- higher: applied, route's request kept
    eq(c.pin.m, 1453); eq(P.Owner(), "guide")
    P.Request("attune", A) -- lower: stored only
    eq(c.pin.m, 1453); eq(c.sets, 2)
    P.Release("guide") -- route comes back
    eq(c.pin.m, 1429); eq(P.Owner(), "route")
    P.Release("route"); eq(P.Owner(), "attune")
    P.Release("attune"); eq(c.pin, nil, "last release clears"); eq(P.Owner(), nil)
end)

T.test_polite_clear = wrap(function()
    local _, P = setup()
    P.Request("route", { map = 1429, x = 10, y = 10 })
    c.pin = { m = 1429, x = 0.5, y = 0.5 } -- someone else moved the pin
    P.Release("route")
    eq(c.clears, 0, "not our pin: left alone"); eq(P.state.ours, false)
end)

T.test_drift_not_replaced_until_step_changes = wrap(function()
    local _, P = setup()
    P.Request("route", { map = 1429, x = 10, y = 10, key = 1 })
    c.pin = { m = 1429, x = 0.5, y = 0.5 }
    P.Check() -- per-tick compare sees the move
    eq(P.state.ours, false)
    P.Request("route", { map = 1429, x = 10, y = 10, key = 1 }) -- same step again: not re-placed
    eq(c.pin.x, 0.5)
    P.Request("route", { map = 1429, x = 20, y = 20, key = 2 }) -- next step: placed
    near(c.pin.x, 0.2); eq(P.state.ours, true)
end)

T.test_read_back_snap = wrap(function()
    local _, P = setup()
    c.snap = true
    P.Request("route", { map = 1429, x = 33.33, y = 66.67 })
    near(P.state.gotX, 33.3); near(P.state.gotY, 66.6)
    P.Release("route")
    eq(c.clears, 1, "client still at the read-back spot: cleared")
end)

T.test_toggle_same_point = wrap(function()
    local _, P = setup()
    P.Toggle("paste", A)
    eq(c.pin.m, 1429)
    P.Toggle("paste", A)
    eq(c.pin, nil); eq(P.Owner(), nil)
    -- a hand-placed pin on that spot is not ours: the click places ours
    c.pin = { m = 1429, x = 0.4, y = 0.6 }
    P.Toggle("paste", A)
    eq(P.Owner(), "paste"); eq(c.sets, 2)
end)

T.test_combat_defer = wrap(function()
    local _, P = setup()
    c.combat = true
    P.Request("route", A); P.Request("route", B)
    eq(c.sets, 0, "nothing in combat")
    c.combat = false
    P.OnEvent("PLAYER_REGEN_ENABLED")
    eq(c.sets, 1, "once"); eq(c.pin.m, 1453, "the last request")
end)

T.test_map_open_defers_and_reopen_keeps_waiting = wrap(function()
    local _, P = setup()
    local WM = _G.WorldMapFrame
    WM:Show()
    P.Request("route", A)
    eq(c.sets, 0, "map open: held")
    WM:Hide(); P.MapHidden()
    eq(c.sets, 0, "not inside the hide handler")
    WM:Show() -- reopened within that frame
    runTimers()
    eq(c.sets, 0, "still waiting")
    WM:Hide(); P.MapHidden(); runTimers()
    eq(c.sets, 1); eq(c.pin.m, 1429)
end)

T.test_ghost_corpse_priority = wrap(function()
    local _, P = setup()
    P.Request("guide", B)
    c.corpse = { 0.3, 0.4 }; c.map = 1429
    P.OnEvent("PLAYER_DEAD")
    eq(P.Owner(), "corpse"); near(c.pin.x, 0.3)
    P.OnEvent("PLAYER_UNGHOST")
    eq(P.Owner(), "guide"); eq(c.pin.m, 1453)
    -- released spirit (PLAYER_ALIVE as a ghost) keeps the corpse pin; alive again drops it
    P.OnEvent("PLAYER_DEAD"); c.ghost = true; P.OnEvent("PLAYER_ALIVE")
    eq(P.Owner(), "corpse")
    c.ghost = false; P.OnEvent("PLAYER_ALIVE")
    eq(P.Owner(), "guide")
end)

T.test_wrong_continent = wrap(function()
    local _, P = setup()
    c.map = 1429 -- Eastern Kingdoms
    local K = { map = 1439, zone = "Darkshore", x = 50, y = 50, title = "Kal", key = "k1" }
    for _ = 1, 5 do P.Request("route", K); P.Check() end
    local n = 0
    for _, l in ipairs(printed) do if l:find("other continent", 1, true) then n = n + 1 end end
    eq(n, 1, "notice once per step")
    assert(c.pin and c.pin.m ~= 1439, "no pin on the other continent")
    eq(P.state.cross, true, "the crossing dock is pinned instead")
    eq(P.Arrow(), "~ other continent")
end)

T.test_instance_pause = wrap(function()
    local _, P = setup()
    c.instance = "party"
    P.Request("route", A)
    eq(c.sets, 0, "inside: nothing placed")
    eq(P.Arrow(), nil)
    c.instance = nil
    P.OnEvent("PLAYER_ENTERING_WORLD")
    eq(c.sets, 1, "resumes outside")
end)

T.test_tomtom_mirror_single = wrap(function()
    local _, P = setup({ tomtom = true })
    for i = 1, 5 do P.Request("route", { map = 1429, x = i * 10, y = 10, key = i }) end
    eq(#c.tt, 5, "one add per pin change"); eq(c.ttRemoved, 4, "the previous mirror removed before each later add")
    P.Release("route"); eq(c.ttRemoved, 5)
    -- the Settings box turns the mirror off
    _G.TorporSimDB.settings.pinTomTom = false
    P.Request("route", A); eq(#c.tt, 5)
end)

T.test_tomtom_is_the_fallback_without_native = wrap(function()
    local _, P = setup({ tomtom = true })
    _G.C_Map.SetUserWaypoint = nil
    local placed, mirrored = P.Request("attune", A)
    eq(placed, false); eq(mirrored, true); eq(#c.tt, 1)
end)

T.test_navigation_reached_then_clear_is_arrival = wrap(function()
    local _, P = setup()
    local arrived = 0
    P.OnArrive("route", function() arrived = arrived + 1 end)
    P.Request("route", A)
    P.OnEvent("NAVIGATION_DESTINATION_REACHED")
    c.pin = nil; P.OnEvent("USER_WAYPOINT_UPDATED")
    eq(arrived, 1)
    -- a clear without the reached event is the player's: not arrival, ours = false
    P.Request("route", B)
    c.pin = nil; P.OnEvent("USER_WAYPOINT_UPDATED")
    eq(arrived, 1); eq(P.state.ours, false)
end)

T.test_way_parse_forms = wrap(function()
    local _, P = setup()
    local s = assert(P.Parse("/way 45.2 67.8 Inn", 1429))
    eq(#s, 1); eq(s[1].map, 1429); near(s[1].x, 45.2); near(s[1].y, 67.8); eq(s[1].title, "Inn")
    s = assert(P.Parse("/way Elwynn Forest 45,67", 1453)); eq(s[1].map, 1429); eq(s[1].x, 45); eq(s[1].y, 67)
    s = assert(P.Parse("/way #1453 78.2 18.1 Keep")); eq(s[1].map, 1453); eq(s[1].title, "Keep")
    s = assert(P.Parse("/way elwynn 45,2 67,8")); eq(s[1].map, 1429, "unique prefix, any case"); near(s[1].x, 45.2); near(s[1].y, 67.8)
    s = assert(P.Parse("/way 10 20 |cffff0000Red|r " .. string.rep("x", 80), 1429)); eq(s[1].title:sub(1, 3), "Red"); eq(#s[1].title, 60)
end)

T.test_way_parse_rejects = wrap(function()
    local _, P = setup()
    local s, err = P.Parse("/way 145 20", 1429)
    eq(s, nil); assert(err:find("coordinate out of range"), err)
    s, err = P.Parse("/way Ash 10 10", 1429, { "Ashenvale", "Ashfall Hollow" })
    eq(s, nil); assert(err:find("Ashenvale") and err:find("Ashfall Hollow"), err)
    eq(P.Parse("", 1429), nil); eq(P.Parse(nil), nil)
    s, err = P.Parse("/way 10 10\n/way 200 3", 1429); eq(s, nil, "a bad line places none"); assert(err)
end)

T.test_way_parse_multiline = wrap(function()
    local _, P = setup()
    local s = assert(P.Parse("/way 10 10 one\n/way 20 20 two\r\n/way #1453 30 30 three", 1429))
    eq(#s, 3); eq(s[1].title, "one"); eq(s[3].map, 1453)
end)

T.test_paste_steps_advance = wrap(function()
    local _, P = setup()
    eq(P.Paste("/way 10 10 one\n/way 20 20 two", 1429), 2)
    eq(P.Owner(), "paste"); near(c.pin.x, 0.1)
    P.PasteNext(); near(c.pin.x, 0.2)
    P.PasteNext(); eq(P.Owner(), nil, "done: released")
end)

T.test_way_not_registered_when_taken = wrap(function()
    local _, P = setup()
    _G.SlashCmdList = {}
    _G.SLASH_TOMTOM_WAY1 = "/way"
    eq(P.RegisterWay(), false)
    _G.SLASH_TOMTOM_WAY1 = nil
    eq(P.RegisterWay(), true); eq(_G.SLASH_TORPORSIMWAY1, "/way")
    _G.SlashCmdList.TORPORSIMWAY("10 20 here")
    eq(P.Owner(), "paste")
    _G.SLASH_TORPORSIMWAY1, _G.SlashCmdList = nil, nil
end)

T.test_arrival_yards_and_negative_radius = wrap(function()
    local _, P = setup()
    eq(P.Arrived(9, 10), true); eq(P.Arrived(11, 10), false)
    eq(P.Arrived(25, -30), false); eq(P.Arrived(31, -30), true)
end)

T.test_objective_guard = wrap(function()
    local _, P = setup()
    eq(P.Progress("camp", 2), false); eq(P.Progress("camp", 2), false)
    eq(P.Progress("camp", 3), true)
end)

T.test_nearest_hysteresis = wrap(function()
    local _, P = setup()
    eq(P.Pick({ { d = 100 }, { d = 95 } }, 1), 1, "5 yd closer: stay")
    eq(P.Pick({ { d = 100 }, { d = 80 } }, 1), 2, "20 yd closer: switch")
    eq(P.Pick({ { d = 100 }, { d = 95 } }, nil), 2, "no current: nearest")
end)

T.test_guide_markers_feed = wrap(function()
    local _, P = setup()
    -- levelling-torpor pack markers: goto/path/npc/object take the pin; danger/escape are warnings, never the pin
    local pts = P.FromMarkers({ { type = "danger", map = 1429, x = 1, y = 1 }, { type = "npc", map = 1429, x = 48.2, y = 42.9, label = "Deputy Willem" },
        { type = "escape", map = 1429, x = 2, y = 2 }, { type = "goto", map = 1429, x = 50, y = 50 }, { type = "bogus", map = 1429, x = 3, y = 3 } })
    eq(#pts, 2); eq(pts[1].title, "Deputy Willem"); eq(pts[2].x, 50)
end)

T.test_paste_from_import_box_and_tsim_way = wrap(function()
    local ns, P = setup({ more = { "Import" } })
    local ok, msg = ns.ImportPlan("/way 10 10 one\n/way 20 20 two")
    eq(ok, true); assert(msg:find("2"), msg); eq(P.Owner(), "paste")
    ok, msg = ns.ImportPlan("/way 300 10")
    eq(ok, false); assert(msg:find("out of range"), msg)
    P.Release("paste")
    ns.Way.Command("#1453 78.2 18.1 Keep") -- /tsim way with coordinates: a paste step, the attunement names still work
    eq(P.Owner(), "paste"); eq(c.pin.m, 1453)
end)

T.test_owners_from_way_marks_and_route = wrap(function()
    local ns, P = setup({ more = { "Zones", "Marks" }, tomtom = true })
    local W, M = ns.Way, ns.Marks
    W.Set({ { map = 1429, x = 40, y = 60, text = "Goldshire" } })
    eq(P.Owner(), "attune"); eq(#c.tt, 1, "one TomTom mirror")
    M.Set({ { zone = "Elwynn Forest", map = 1429, x = 10, y = 20, label = "John" } })
    eq(P.Owner(), "marks"); near(c.pin.x, 0.1)
    W.RouteStart({ { n = 1, map = 1453, zone = "Stormwind City", x = 70, y = 20, label = "Keep", kind = "travel" } }, 1, "R")
    eq(P.Owner(), "route"); eq(c.pin.m, 1453)
    eq(#c.tt, 3, "the mirror follows the pin"); eq(c.ttRemoved, 2)
    eq(M.Mirrored and M.Mirrored() or P.Mirrored(), true)
    W.RouteClear()
    eq(P.Owner(), "attune", "the attunement pin comes back after the route"); near(c.pin.x, 0.4)
    W.Clear()
    eq(P.Owner(), nil); eq(c.pin, nil)
    -- the pin's arrival moves the attunement queue
    W.Set({ { map = 1429, x = 40, y = 60, text = "one" }, { map = 1429, x = 50, y = 60, text = "two" } })
    P.OnEvent("NAVIGATION_DESTINATION_REACHED"); c.pin = nil; P.OnEvent("USER_WAYPOINT_UPDATED")
    eq(W.cur.text, "two"); near(c.pin.x, 0.5)
end)

-- review r1: a step we cannot pin (other continent, no crossing) must not leave our previous pin behind
T.test_unpinnable_step_clears_our_old_pin = wrap(function()
    local ns, P = setup()
    c.map = 1429
    P.Request("guide", A); eq(c.pin.m, 1429)
    ns.Way.CrossLeg = function() return nil end
    P.Request("guide", { map = 1439, zone = "Darkshore", x = 50, y = 50, title = "Kal", key = "k2" })
    eq(P.state.far, true)
    eq(c.pin, nil, "the old step's pin is gone")
    -- a hand-placed pin is still never touched
    P.Release("guide"); P.Request("guide", A); c.pin = { m = 1429, x = 0.9, y = 0.9 }; P.Check()
    P.Request("guide", { map = 1439, zone = "Darkshore", x = 50, y = 50, title = "Kal", key = "k3" })
    eq(c.pin and c.pin.x, 0.9, "player's pin left alone")
end)

-- review r1: a find-nearest pin (owner paste) that is reached does not come back, and does not advance an old /way list
T.test_find_pin_arrival_is_final = wrap(function()
    local ns, P = setup({ more = { "MapLayer" } })
    P.Paste("/way 10 10 one\n/way 20 20 two", 1429)
    ns.MapLayer.Go({ map = 1429, x = 70, y = 70, kind = "mailbox", name = "Mailbox", zone = "Elwynn Forest" })
    near(c.pin.x, 0.7)
    P.OnEvent("NAVIGATION_DESTINATION_REACHED"); c.pin = nil; P.OnEvent("USER_WAYPOINT_UPDATED")
    eq(c.pin, nil, "the old /way list is not resumed"); eq(P.Owner(), nil)
    P.OnEvent("PLAYER_ENTERING_WORLD")
    eq(c.pin, nil, "a reached pin is not placed again"); eq(P.Owner(), nil)
end)

return T
