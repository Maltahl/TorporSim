-- F405: follow a dungeon/raid route stop by stop (RouteFollow.lua): stops, next stop, arrival, floor from the client's floor id
-- with a probe fallback, marker request through the Pin.lua arbiter (owner "route", never inside an instance).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local DATA = { ["Stratholme"] = { f = { { n = "Crusader's Square", u = 317 }, { n = "The Gauntlet", u = 318 } },
    p = { { "Timmy the Cruel", 1, 0.5, 0.18 }, { "Baroness Anastari", 2, 0.75, 0.47 } },
    r = { { n = "Full (with quests)", k = "quests", s = {
        { k = "enter", f = 1, t = "Enter the dungeon" },
        { k = "boss", f = 1, x = 0.5, y = 0.18, t = "Timmy the Cruel" }, { k = "quest", f = 1, x = 0.5, y = 0.18, t = "Quest: Done One", q = 1 },
        { k = "floor", f = 2, t = "Change floor: go to The Gauntlet" },
        { k = "boss", f = 2, x = 0.75, y = 0.47, t = "Baroness Anastari" }, { k = "quest", f = 2, t = "Quest: Loose", q = 3 } } },
      { n = "Skip to Baroness Anastari", k = "skip", s = {
        { k = "boss", f = 2, x = 0.75, y = 0.47, t = "Baroness Anastari" } } } } } }

local inInst, uiMap, kills, req, released
local function setup()
    Mock.reset()
    inInst, uiMap, kills, req, released = true, 317, {}, {}, {}
    _G.print = function() end
    _G.IsInInstance = function() return inInst, "party" end
    _G.GetSubZoneText = function() return "" end
    _G.InCombatLockdown = function() return false end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, { log = { kills = kills } }
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(id) return id == 1 end, IsOnQuest = function() return false end }
    _G.C_Map = { GetBestMapForUnit = function() return uiMap end }
    local ns = Mock.load("Json", "Settings", "Tools", "GuildData", "Journal", "RouteFollow")
    ns.Pin = { Request = function(o, pt) req[#req + 1] = { o, pt }; return true end, Release = function(o) released[#released + 1] = o; return true end, req = {} }
    return ns, ns.RouteFollow, ns.Journal.DungeonMap("Stratholme", DATA, {})
end

function T.test_stops_skip_done_quests_and_keep_loose_last()
    local _, RF, dm = setup()
    local s = RF.Start(dm, 1)
    eq(#s.stops, 5, "enter, Timmy, floor change, Anastari, loose quest (the turned-in quest is dropped)")
    eq(s.stops[1].kind, "enter"); eq(s.stops[5].kind, "quest")
    eq(RF.Current(s).kind, "enter")
    eq(RF.Start(dm, 99), nil, "no such route")
    eq(RF.Start(nil, 1), nil)
end

function T.test_enter_and_floor_stops_complete_from_the_client_floor_id()
    local _, RF, dm = setup()
    local s = RF.Start(dm, 1)
    RF.Update(s, dm) -- inside the instance: the enter stop is done
    eq(RF.Current(s).text, "Timmy the Cruel")
    RF.Update(s, dm)
    eq(RF.Current(s).text, "Timmy the Cruel", "a boss stop waits for the kill")
    kills[1] = { zone = "Stratholme", name = "Timmy the Cruel", at = os.time() }
    RF.Update(s, dm)
    eq(RF.Current(s).kind, "floor")
    RF.Update(s, dm); eq(RF.Current(s).kind, "floor", "still on floor 1")
    uiMap = 318
    RF.Update(s, dm)
    eq(RF.Current(s).text, "Baroness Anastari", "uiMap 318 = floor 2")
    eq(s.floor, 2)
end

function T.test_unknown_floor_keeps_the_last_one_probe_fallback()
    local _, RF, dm = setup()
    local s = RF.Start(dm, 2)
    uiMap = 318; RF.Update(s, dm); eq(s.floor, 2)
    uiMap = 9999; RF.Update(s, dm); eq(s.floor, 2, "an unknown map id changes nothing")
    inInst = false; RF.Update(s, dm); eq(s.floor, 2, "outside: floor kept, no stop completes from it")
    eq(RF.Current(s).text, "Baroness Anastari")
end

function T.test_arrival_by_map_position_and_manual_next_back()
    local _, RF, dm = setup()
    local s = RF.Start(dm, 2)
    uiMap = 318
    RF.Update(s, dm, { x = 0.5, y = 0.5 }); eq(RF.Current(s).text, "Baroness Anastari", "far away")
    RF.Update(s, dm, { x = 0.76, y = 0.46 }); eq(RF.Current(s).text, "Baroness Anastari", "a boss stop is done by the kill only")
    s.stops[1] = { kind = "walk", floor = 2, x = 0.75, y = 0.47, text = "a plain spot" }
    s.hold = nil
    RF.Update(s, dm, { x = 0.76, y = 0.46 }); eq(RF.Current(s), nil, "a plain spot within the radius: done, route finished")
    eq(s.done, true)
    local s2 = RF.Start(dm, 1)
    RF.Next(s2); eq(RF.Current(s2).text, "Timmy the Cruel")
    RF.Back(s2); eq(RF.Current(s2).kind, "enter")
    RF.Back(s2); eq(s2.i, 1, "back stops at the first stop")
end

function T.test_marker_only_with_a_spot_and_pin_request_never_inside()
    local _, RF, dm = setup()
    local s = RF.Start(dm, 2)
    local m = RF.Marker(s, dm)
    eq(m.floor, 2); eq(m.uiMap, 318); eq(m.x, 75); eq(m.y, 47); eq(m.title, "Baroness Anastari")
    eq(RF.Place(s, dm), false, "inside an instance: no pin request, the Map tab marks the stop"); eq(#req, 0)
    inInst = false
    _G.C_Map.CanSetUserWaypointOnMap = function() return true end
    eq(RF.Place(s, dm), true); eq(#req, 1); eq(req[1][1], "follow"); eq(req[1][2].map, 318)
    RF.Stop(s); eq(released[1], "follow")
    local s3 = RF.Start(dm, 1); eq(RF.Marker(s3, dm), nil, "the enter stop has no spot")
end

local function real()
    local ns, RF, dm = setup()
    ns = Mock.load("Json", "Settings", "Tools", "GuildData", "Journal", "Pin", "RouteFollow")
    _G.C_Map.CanSetUserWaypointOnMap = function() return true end
    return ns, ns.RouteFollow, ns.Journal.DungeonMap("Stratholme", DATA, {})
end

function T.test_follow_owner_never_clobbers_johns_route_pin()
    local ns, RF, dm = real()
    inInst = false
    ns.Pin.Request("route", { map = 1429, x = 10, y = 10, title = "John" })
    local s = RF.Start(dm, 2)
    RF.Place(s, dm)
    assert(ns.Pin.req.route and ns.Pin.req.route.title == "John", "route request untouched")
    assert(ns.Pin.req.follow, "ours is its own owner")
    RF.Stop(s)
    assert(ns.Pin.req.route and ns.Pin.req.route.title == "John", "still John's after Stop")
    eq(ns.Pin.req.follow, nil)
end

function T.test_back_holds_against_the_next_update()
    local _, RF, dm = setup()
    local s = RF.Start(dm, 1)
    RF.Update(s, dm); eq(RF.Current(s).text, "Timmy the Cruel")
    RF.Back(s); eq(RF.Current(s).kind, "enter")
    RF.Update(s, dm); eq(RF.Current(s).kind, "enter", "held: a redraw does not advance it again")
    inInst = false; RF.Update(s, dm); inInst = true -- its condition changed
    RF.Update(s, dm); eq(RF.Current(s).text, "Timmy the Cruel", "free again")
end

function T.test_position_never_completes_boss_or_quest_stops()
    local _, RF, dm = setup()
    local s = RF.Start(dm, 2); uiMap = 318
    RF.Update(s, dm, { x = 0.75, y = 0.47 })
    eq(RF.Current(s).text, "Baroness Anastari", "standing on the boss does not kill it")
end

function T.test_no_pin_when_the_client_cannot_set_one_on_that_map()
    local _, RF, dm = setup()
    inInst = false
    local s = RF.Start(dm, 2)
    eq(RF.Place(s, dm), false, "CanSetUserWaypointOnMap unproven here: nothing asked"); eq(#req, 0)
    _G.C_Map.CanSetUserWaypointOnMap = function() return true end
    eq(RF.Place(s, dm), true)
    inInst = true; eq(RF.Place(s, dm), false); eq(released[1], "follow", "entering an instance lets the request go")
end

function T.test_stop_does_not_release_a_pin_we_never_asked_for()
    local _, RF, dm = setup()
    local s = RF.Start(dm, 1)
    RF.Stop(s); eq(#released, 0)
end

return T
