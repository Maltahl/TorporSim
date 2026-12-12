-- F293 Torpor guides in game: the levelling-torpor pack (guild data tguide) run by Guide.lua: pack steps -> runner steps (markers,
-- class/race tags, gold options, Hardcore warnings), the route for your race and level, resume after the quests you have done, the
-- next part of the route when one ends, the step markers on the map (Marks: the arrow on the current step) and John's tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local world
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local TG = { names = { adventure = "Torpor: Adventure", hardcore = "Torpor: Hardcore" }, r = {
    { id = "a-start-human", g = "adventure", n = "Human start", lo = 1, hi = 14, races = { "Human" }, next = "a-shared-0", s = {
        { t = "Choose: mount now or at 40", k = "mountchoice", o = "mountChoice", c = 900000 },
        { t = "Accept: A Threat Within", k = "accept", q = 783, m = { { "npc", 1429, 48.2, 42.9, "Deputy Willem" } } },
        { t = "Turn in: A Threat Within", k = "turnin", q = 783, m = { { "npc", 1429, 48.9, 41.6, "Marshal McBride" } } },
        { t = "Accept: A Scribbled Letter", k = "accept", q = 92479, w = "Human Hunter", m = { { "npc", 1429, 48.9, 41.6, "Marshal McBride" } } },
        { t = "Kill: 10 Kobold Vermin", k = "complete", q = 7, m = { { "goto", 1429, 49.2, 36.3, "Kobold Vermin" } } },
        { t = "Escape: your hearthstone now returns you to Elwynn Forest", k = "tip", m = { { "escape", 1429, 43.8, 65.8, "safe inn" } } },
        { t = "Go: to Goldshire", k = "travel", m = { { "path", 1429, 42.1, 65.8, "Goldshire" }, { "danger", 1429, 40, 70, "Hogger" } },
            wn = "Hardcore: Hogger walks here" },
    } },
    { id = "a-start-nightelf", g = "adventure", n = "Night Elf start", lo = 1, hi = 12, races = { "NightElf" }, next = "a-shared-0", s = {
        { t = "Go: Shadowglen", k = "travel", m = { { "goto", 1438, 58, 44, "Shadowglen" } } } } },
    { id = "a-shared-0", g = "adventure", n = "Westfall", lo = 12, hi = 20, s = {
        { t = "Go: Sentinel Hill", k = "travel", m = { { "goto", 1436, 56, 47, "Sentinel Hill" } } } } },
    { id = "h-start-human", g = "hardcore", n = "Human start", lo = 1, hi = 15, races = { "Human" }, s = {
        { t = "Go: Northshire", k = "travel", m = { { "goto", 1429, 48, 42, "Northshire" } } } } },
} }

local function setup(o)
    o = o or {}
    Mock.reset()
    world = { quests = {}, log = {}, complete = {}, map = 1429, x = 10, y = 10, level = o.level or 1, race = o.race or "Human", class = o.class or "Warrior" }
    world.said = {}
    _G.print = function(m) world.said[#world.said + 1] = tostring(m) end
    _G.InCombatLockdown = function() return false end
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return world.quests[q] or false end,
        GetLogIndexForQuestID = function(q) return world.log[q] and 1 or nil end,
        IsComplete = function(q) return world.complete[q] or false end,
        GetQuestObjectives = function() return {} end }
    _G.UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { m = m, x = x, y = y } end }
    _G.C_Map = { SetUserWaypoint = function() end, ClearUserWaypoint = function() end,
        GetBestMapForUnit = function() return world.map end,
        GetMapInfo = function(id) return { name = ({ [1429] = "Elwynn Forest", [1436] = "Westfall", [1438] = "Teldrassil" })[id] } end,
        GetPlayerMapPosition = function() return { GetXY = function() return world.x / 100, world.y / 100 end } end }
    _G.C_SuperTrack = { SetSuperTrackedUserWaypoint = function() end }
    _G.UnitLevel = function() return world.level end
    _G.UnitRace = function() return world.race, world.race end
    _G.UnitClass = function() return world.class, world.class:upper() end
    _G.C_Timer = nil
    _G.SlashCmdList = {}
    local ns = Mock.load("Json", "Settings", "Export", "Import", "Zones", "Attune", "Way", "Pin", "Guide", "Where", "Marks", "Tools")
    ns.GD = { Data = function() return o.nodata and {} or { tguide = o.tg or TG } end }
    ns.marked = {}
    ns.Marks.Set = function(points, keep, noPin) ns.marked[#ns.marked + 1] = { points = points, noPin = noPin }; return #points end
    ns.Marks.Clear = function() ns.marked.cleared = (ns.marked.cleared or 0) + 1 end
    return ns
end
local function wrap(f) return function()
    local p = _G.print
    local ok, err = pcall(f)
    _G.print = p
    for _, k in ipairs({ "UiMapPoint", "C_Map", "C_SuperTrack", "C_QuestLog", "InCombatLockdown", "UnitLevel", "UnitRace", "UnitClass" }) do _G[k] = nil end
    assert(ok, err)
end end

T.test_pack_steps_become_runner_steps = wrap(function()
    local ns = setup()
    local steps = ns.Guide.TorporSteps(TG.r[1], "Warrior", "Human")
    eq(#steps, 5, "the mount choice and the Hunter step are left out")
    local a = steps[1]
    eq(a.t, "accept"); eq(a.quest, 783); eq(a.map, 1429); eq(a.x, 48.2); eq(a.y, 42.9); eq(a.zone, "Elwynn Forest")
    eq(a.text, "Accept: A Threat Within"); eq(a.marks[1].type, "npc")
    eq(steps[2].t, "turnin"); eq(steps[3].t, "complete"); eq(steps[3].quest, 7)
    eq(steps[4].t, "note", "a tip without a pin place is read and clicked on"); eq(steps[4].x, nil); eq(steps[4].marks[1].type, "escape")
    eq(steps[5].t, "go"); eq(steps[5].x, 42.1, "the pin is on the path marker, not on the danger")
    assert(steps[5].text:find("Hardcore: Hogger walks here", 1, true), "the warning is in the step text")
    eq(#steps[5].marks, 2)
    local hunter = ns.Guide.TorporSteps(TG.r[1], "Hunter", "Human")
    eq(#hunter, 6, "a Human Hunter gets the class step")
end)

T.test_start_picks_route_for_race_and_level_and_resumes = wrap(function()
    local ns = setup()
    local G = ns.Guide
    local ok, msg = G.TorporStart("adventure")
    assert(ok, msg)
    local a = G.Active()
    eq(a.title, "Torpor: Adventure - Human start (1-14)"); eq(a.torpor.g, "adventure"); eq(a.torpor.id, "a-start-human"); eq(a.i, 1)
    -- a Human who already did A Threat Within starts after it
    ns = setup(); world.quests[783] = true
    ns.Guide.TorporStart("adventure"); eq(ns.Guide.Active().i, 3, "after the last quest step already done")
    -- a level 13 Night Elf: the shared Westfall part
    ns = setup({ level = 13, race = "NightElf" })
    ns.Guide.TorporStart(); eq(ns.Guide.Active().torpor.id, "a-shared-0", "adventure by default; the latest part that covers the level")
    -- no guild data: says so
    ns = setup({ nodata = true })
    local ok2, why = ns.Guide.TorporStart("adventure")
    eq(ok2, false); assert(why:find("TorporSim_Guild", 1, true), why)
    eq(select(1, ns.Guide.TorporStart("speedrun")), false, "a guide the data does not have")
end)

T.test_complete_steps_and_the_next_part_of_the_route = wrap(function()
    local ns = setup()
    local G = ns.Guide
    G.TorporStart("adventure")
    world.log[783] = true; G.Check({}); eq(G.Active().i, 2, "accept: in the log")
    G.Check({ turnedIn = 783 }); eq(G.Active().i, 3)
    G.Check({}); eq(G.Active().i, 3, "kill step waits for the quest")
    world.complete[7] = true; G.Check({}); eq(G.Active().i, 4, "complete: objectives done")
    G.Next(); G.Next()
    eq(G.Active().torpor.id, "a-shared-0", "the end of a part starts the next one")
    eq(G.Active().title, "Torpor: Adventure - Westfall (12-20)")
    G.Next(); eq(G.Active(), nil, "the last part ends the guide")
    eq(G.History()[1].title, "Torpor: Adventure - Westfall (12-20)")
end)

T.test_step_markers_on_the_map_with_the_arrow_on_the_current_step = wrap(function()
    local ns = setup()
    local G = ns.Guide
    G.TorporStart("adventure")
    local pts = G.TorporPoints()
    eq(pts[1].current, true); eq(pts[1].kind, "pickup"); eq(pts[1].n, 1); eq(pts[1].label, "Deputy Willem"); eq(pts[1].map, 1429)
    eq(pts[2].kind, "turnin"); eq(pts[2].current, nil)
    local kinds = {}
    for _, p in ipairs(pts) do kinds[#kinds + 1] = p.kind end
    eq(table.concat(kinds, ","), "pickup,turnin,objective,escape,travel,danger")
    local last = ns.marked[#ns.marked]
    assert(last and last.noPin == true, "Marks draws; the guide owns the pin")
    G.Next(); eq(ns.marked[#ns.marked].points[1].n, 2, "the markers move with the step")
    G.Clear(); assert((ns.marked.cleared or 0) >= 1, "ending the guide clears its markers")
    -- an imported (non-Torpor) guide leaves John's marks alone
    ns = setup()
    ns.Guide.Start({ title = "Wolves", steps = { { t = "note", text = "x" } } })
    eq(#ns.marked, 0)
end)

T.test_marks_arrow_targets_the_current_point = wrap(function()
    Mock.reset()
    local ns = Mock.load("Json", "Settings", "Zones", "Way", "Marks")
    local M = ns.Marks
    eq(M.Target({ { east = 1, south = 0 }, { east = 100, south = 0, current = true } }), 2, "the current step wins over the nearest")
    eq(M.Target({ { east = 100, south = 0 }, { east = 1, south = 0 } }), 2, "no current: the nearest")
    eq(ns.Way.PinKind("danger"), "boss"); eq(ns.Way.PinKind("escape"), "hearth")
end)

T.test_john_tools = wrap(function()
    local ns = setup()
    local TL = ns.Tools
    for _, n in ipairs({ "guide.torpor_list", "guide.torpor_start", "guide.next", "guide.back", "guide.clear" }) do
        assert(TL.reg[n], n .. " registered"); eq(TL.ProtectedName(n), false, n)
    end
    local l = TL.Call("guide.torpor_list", {}).r
    eq(l.guides[1], "adventure"); eq(l.running, nil)
    local r = TL.Call("guide.torpor_start", { guide = "adventure" }).r
    eq(r.title, "Torpor: Adventure - Human start (1-14)"); eq(r.steps, 5)
    eq(TL.Call("guide.torpor_list", {}).r.running, "a-start-human")
    eq(TL.Call("guide.next", {}).r, true); eq(ns.Guide.Active().i, 2)
    eq(TL.Call("guide.back", {}).r, true); eq(ns.Guide.Active().i, 1)
    eq(TL.Call("guide.clear", {}).r, true); eq(ns.Guide.Active(), nil)
    assert(TL.Call("guide.torpor_start", { guide = "nope" }).err, "enum checked")
end)

T.test_slash_command = wrap(function()
    local ns = setup()
    ns.Guide.Command("torpor hardcore")
    eq(ns.Guide.Active().torpor.id, "h-start-human")
end)

-- F294 Rejoin levelling guide: back after a break, the Torpor guide picks up from the live quest log and the completed quests
local TG2 = { names = { adventure = "Torpor: Adventure" }, r = {
    { id = "p1", g = "adventure", n = "Northshire", lo = 1, hi = 10, races = { "Human" }, next = "p2", s = {
        { t = "Accept: One", k = "accept", q = 1 }, { t = "Turn in: One", k = "turnin", q = 1 },
        { t = "Accept: Two", k = "accept", q = 2 }, { t = "Turn in: Two", k = "turnin", q = 2 } } },
    { id = "p2", g = "adventure", n = "Westfall", lo = 10, hi = 20, next = "p3", s = {
        { t = "Accept: Ten", k = "accept", q = 10 }, { t = "Accept: Eleven", k = "accept", q = 11 },
        { t = "Do: Ten", k = "complete", q = 10 }, { t = "Turn in: Ten", k = "turnin", q = 10 },
        { t = "Turn in: Eleven", k = "turnin", q = 11 }, { t = "Go: Lakeshire", k = "travel", m = { { "goto", 1436, 50, 50, "Lakeshire" } } } } },
    { id = "p3", g = "adventure", n = "Redridge", lo = 20, hi = 25, s = { { t = "Accept: Twenty", k = "accept", q = 20 } } },
} }
local function texts(a) local t = {} for _, st in ipairs(a.steps) do t[#t + 1] = st.text end return table.concat(t, ",") end

T.test_rejoin_picks_the_part_your_quest_log_is_in = wrap(function()
    local ns = setup({ tg = TG2, level = 5 })
    world.log[11] = true -- level 5, but the log holds a Westfall quest
    local ok, msg = ns.Guide.TorporStart("adventure")
    assert(ok, msg)
    local a = ns.Guide.Active()
    eq(a.torpor.id, "p2", "the part with your quests, not the level's part")
    assert(msg:find("quest log", 1, true), msg)
    eq(texts(a), "Accept: Ten,Accept: Eleven,Turn in: Eleven,Go: Lakeshire", "a quest you left behind (Ten) drops its later steps")
    eq(a.i, 3, "right after the last step the log already satisfies")
end)

T.test_rejoin_turns_in_what_the_log_holds_first = wrap(function()
    local ns = setup({ tg = TG2, level = 3 })
    world.log[1], world.log[2] = true, true
    ns.Guide.TorporStart("adventure")
    local a = ns.Guide.Active()
    eq(a.torpor.id, "p1")
    eq(texts(a), "Accept: One,Accept: Two,Turn in: One,Turn in: Two", "the turn-in you skipped comes back before the rest")
    eq(a.i, 3)
end)

T.test_rejoin_empty_log_uses_level_and_skips_completed_quests = wrap(function()
    local ns = setup({ tg = TG2, level = 12 })
    world.quests[10], world.quests[11] = true, true
    local ok, msg = ns.Guide.TorporStart()
    assert(ok, msg)
    local a = ns.Guide.Active()
    eq(a.torpor.id, "p2"); eq(a.i, 6); eq(a.steps[a.i].text, "Go: Lakeshire")
    -- Eleven done out of order: Ten (still in the log) comes back right after it
    ns = setup({ tg = TG2, level = 12 })
    world.quests[11] = true; world.log[10] = true
    ns.Guide.TorporStart()
    eq(texts(ns.Guide.Active()), "Accept: Ten,Accept: Eleven,Turn in: Eleven,Do: Ten,Turn in: Ten,Go: Lakeshire")
    eq(ns.Guide.Active().i, 4)
end)

T.test_rejoin_a_running_guide_and_the_login_hint = wrap(function()
    local ns = setup({ tg = TG2, level = 3 })
    local G = ns.Guide
    G.TorporStart("adventure"); eq(G.Active().i, 1)
    world.log[2] = true -- played on without the guide
    world.said = {}
    G.OnEvent("PLAYER_ENTERING_WORLD")
    local hint = table.concat(world.said, "\n")
    assert(hint:find("/tsim guide rejoin", 1, true), "login says the log is ahead: " .. hint)
    world.said = {}
    G.OnEvent("PLAYER_ENTERING_WORLD")
    eq(#world.said, 0, "the hint once per guide position")
    assert(G.Command("rejoin"))
    eq(G.Active().torpor.id, "p1"); eq(G.Active().i, 4, "after Accept: Two; One was never taken, so it stays behind")
    eq(texts(G.Active()), "Accept: One,Turn in: One,Accept: Two,Turn in: Two")
    -- nothing running and no Torpor guide before: rejoin the Adventure guide
    ns = setup({ tg = TG2, level = 15 })
    eq(ns.Guide.TorporRejoin(), true); eq(ns.Guide.Active().torpor.g, "adventure")
end)

T.test_john_rejoin_tool = wrap(function()
    local ns = setup({ tg = TG2, level = 5 })
    world.log[11] = true
    local TL = ns.Tools
    assert(TL.reg["guide.torpor_rejoin"], "registered"); eq(TL.ProtectedName("guide.torpor_rejoin"), false)
    local r = TL.Call("guide.torpor_rejoin", {}).r
    eq(r.part, "p2"); eq(r.step, 3); eq(r.steps, 4); eq(r.from, "log")
    assert(TL.Call("guide.torpor_rejoin", { guide = "nope" }).err, "enum checked")
    ns = setup({ tg = TG2, nodata = true })
    assert(ns.Tools.Call("guide.torpor_rejoin", {}).r.err, "no guild data -> err")
end)

T.test_rejoin_a_stale_quest_from_an_outlevelled_part_does_not_pull_you_back = wrap(function()
    local ns = setup({ tg = TG2, level = 22 })
    world.log[2] = true -- a Northshire quest never turned in, at level 22
    ns.Guide.TorporStart("adventure")
    eq(ns.Guide.Active().torpor.id, "p3", "the level's part, not the starter zone")
end)

return T
