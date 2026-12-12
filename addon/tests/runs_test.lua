-- Run model 2 (Tracker.lua, F223; spec naowh-dungeon-runs.md): first-pull clock, 15 min grace with the time outside, a new instance copy
-- or a reset starts a fresh run, partial runs never set a best, optional summon bosses do not block the finish, End run; plus the
-- lockout status line (F041) and the favourites line on entering + the star on bosses that drop a missing favourite (F232).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local INST = { [1581] = { "The Deadmines", { { 644, "Rhahk'Zor", { 501 } }, { 639, "Edwin VanCleef", { 503 } } } },
    [1477] = { "The Temple of Atal'Hakkar", { { 5709, "Shade of Eranikus", {} }, { 8443, "Avatar of Hakkar", {} } } } }
local t
local function setup(o)
    o = o or {}
    Mock.reset()
    t = 1000
    _G.time = function() return t end
    _G.CreateFrame, _G.C_Timer, _G.InCombatLockdown = nil, nil, nil
    _G.UnitIsDeadOrGhost = function() return false end
    _G.GetInstanceInfo = function() return "The Deadmines", "party", 1, "Normal", 5, 0, false, 36 end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local said = {}
    _G.print = function(s) said[#said + 1] = s end
    local ns = Mock.load("Tracker")
    ns.Instances = INST
    ns.OwnedItems = function() return {} end
    return ns, ns.Tracker, said
end
local function outside() _G.GetInstanceInfo = function() return "Westfall", "none" end end
local function inside() _G.GetInstanceInfo = function() return "The Deadmines", "party", 1, "Normal", 5, 0, false, 36 end end

function T.test_clock_waits_for_first_pull()
    local ns, TR = setup()
    local r = TR.Enter()
    t = 1120; TR.OnEvent("PLAYER_REGEN_DISABLED")
    t = 1180; TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    assert(r.start == 1120 and r.splits[1].t == 60, r.splits[1].t)
    assert(not r.partial)
end

function T.test_kill_before_pull_starts_clock_and_marks_partial()
    local ns, TR = setup()
    local r = TR.Enter()
    t = 1200; TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    assert(r.start == 1200 and r.partial)
end

function T.test_short_exit_same_run_adds_outside_time_after_grace_new_run()
    local ns, TR = setup()
    local r = TR.Enter()
    t = 1100; TR.OnEvent("PLAYER_REGEN_DISABLED")
    t = 1200; outside(); TR.Enter()
    t = 1500; inside()
    assert(TR.Enter() == r and r.outside == 300, tostring(r.outside))
    t = 1600; outside(); TR.Enter()
    t = 1600 + 901; inside()
    local r2 = TR.Enter()
    assert(r2 ~= r and r2.t0 == t, "back after 15 min: a new run")
end

function T.test_four_hour_cap()
    local ns, TR = setup()
    local r = TR.Enter()
    t = 1000 + 4 * 3600 - 10; outside(); TR.Enter()
    t = 1000 + 4 * 3600 + 10; inside()
    assert(TR.Enter() ~= r)
end

function T.test_login_outside_closes_run()
    local ns, TR = setup()
    TR.Enter()
    outside()
    TR.Enter(true) -- a login outside
    t = 1100; inside()
    local r = TR.Enter()
    assert(r.t0 == 1100, "the old run was closed by the login outside")
end

function T.test_new_instance_copy_starts_new_run()
    local ns, TR = setup()
    local r = TR.Enter()
    TR.Copy("4711")
    t = 1100; TR.OnEvent("PLAYER_REGEN_DISABLED")
    t = 1200; TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    TR.Copy("4711")
    assert(TR.Run() == r)
    t = 1250; outside(); TR.Enter() -- reset outside by someone else, back within the grace
    t = 1260; inside(); assert(TR.Enter() == r)
    t = 1300; TR.Copy("5002")
    local r2 = TR.Run()
    assert(r2 ~= r and r2.copy == "5002" and r2.t0 == 1260 and not next(r2.kills) and r2.start == nil, "fresh run from the door, bosses alive, waiting for its pull")
end

function T.test_reset_line_outside_ends_run_inside_ignored()
    local ns, TR = setup()
    local r = TR.Enter()
    TR.Reset()
    assert(TR.Run() == r, "a reset line while inside changes nothing")
    t = 1100; outside(); TR.Enter()
    TR.Reset()
    t = 1200; inside()
    assert(TR.Enter() ~= r)
end

function T.test_boss_killed_twice_starts_partial_run()
    local ns, TR = setup()
    local r = TR.Enter()
    t = 1100; TR.OnEvent("PLAYER_REGEN_DISABLED")
    t = 1200; TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    t = 1500; TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1) -- minutes later: a reset and the boss again
    local r2 = TR.Run()
    assert(r2 ~= r and r2.partial and r2.kills[644] == 0)
end

function T.test_partial_runs_never_best()
    local ns, TR = setup()
    local r = TR.Enter()
    t = 1200; TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    t = 1300; TR.OnEvent("ENCOUNTER_END", 1, "Edwin VanCleef", 1, 5, 1)
    assert(r.finished and r.partial)
    assert(not (TorporSimCharDB.best and TorporSimCharDB.best[1581]), "a partial clear sets no best")
    assert(TorporSimCharDB.runs[1].partial)
    local status
    for _, l in ipairs(TR.CardLines(TorporSimCharDB.runs[1])) do if l[5] == "status" then status = l[1] end end
    assert(status:find("partial", 1, true), status)
end

function T.test_optional_summon_boss_not_needed_to_finish()
    local ns, TR = setup()
    _G.GetInstanceInfo = function() return "The Temple of Atal'Hakkar", "party", 1, "Normal", 5, 0, false, 109 end
    local r = TR.Enter()
    t = 1100; TR.OnEvent("PLAYER_REGEN_DISABLED")
    t = 1500; TR.OnEvent("ENCOUNTER_END", 1, "Shade of Eranikus", 1, 5, 1)
    assert(r.finished == 1500)
end

function T.test_end_run_confirms_and_opens_a_waiting_run_never_after_leaving()
    local ns, TR = setup()
    local r = TR.Enter()
    t = 1100; TR.OnEvent("PLAYER_REGEN_DISABLED")
    t = 1200; TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    assert(TR.EndClick() == "confirm" and TR.Run() == r)
    t = 1201
    assert(TR.EndClick() == "ended")
    local r2 = TR.Run()
    assert(r2 ~= r and r2.t0 == 1201 and not r2.start)
    assert(TorporSimCharDB.runs[1].t0 == 1000, "the ended run left its card")
    TR.EndClick()
    outside(); TR.Enter()
    assert(TR.EndClick() == nil, "a confirm after leaving does nothing")
end

function T.test_lockout_status_line()
    local ns, TR = setup()
    ns.Lockouts = { Status = function() return "Instances this hour: 2/5" end }
    TR.Enter()
    local found
    for _, l in ipairs(TR.Lines()) do if l[1] == "Instances this hour: 2/5" then found = true end end
    assert(found)
end

function T.test_favourite_line_once_per_visit_not_on_reload_and_star()
    local ns, TR, said = setup()
    ns.Journal = { FavDrops = function(name) assert(name == "The Deadmines"); return { { boss = "Edwin VanCleef", id = 503, n = "Cruel Barb" } } end }
    TR.Enter()
    assert(#said == 1 and said[1]:find("Cruel Barb", 1, true) and said[1]:find("Edwin VanCleef", 1, true), said[1])
    TR.Enter() -- a reload / a zone change inside
    t = 1100; outside(); TR.Enter(); t = 1200; inside(); TR.Enter() -- back within the grace: the same visit
    assert(#said == 1)
    local star
    for _, l in ipairs(TR.Lines()) do if l[1]:find("^%* ") or l[1]:find("^> %* ") then star = l[1] end end
    assert(star and star:find("Edwin VanCleef", 1, true), tostring(star))
end

function T.test_card_shows_need_rolls_and_time_outside()
    local ns, TR = setup()
    local l = TR.CardLines({ name = "The Deadmines", secs = 600, dead = 1, total = 2, needWon = 1, needLost = 2, outside = 300 })
    local found
    for _, x in ipairs(l) do if x[1] == "Need rolls: won 1, lost 2  -  5:00 outside" then found = true end end
    assert(found)
end

function T.test_one_kill_three_signals_is_one_kill_and_reload_after_quiet_time_keeps_run()
    local ns, TR = setup()
    local r = TR.Enter()
    t = 1100; TR.OnEvent("PLAYER_REGEN_DISABLED")
    t = 1200; TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1); TR.OnEvent("BOSS_KILL", 1, "Rhahk'Zor")
    t = 1201; TR.OnEvent("CHAT_MSG_COMBAT_HOSTILE_DEATH", "Rhahk'Zor dies.")
    assert(TR.Run() == r and not r.partial, "one kill, one run")
    t = 1200 + 40 * 60 -- 40 quiet minutes inside, then a reload
    assert(TR.Enter() == r, "never left: the same run")
end

-- F046: the Tracker run window shows the /roll session (Rolls.SessionLines, leader / assistant / looter only) under the run's head
function T.test_roll_session_lines_in_run_window()
    local ns, TR = setup()
    ns.Rolls = { SessionLines = function() return { { "Roll: Cruel Barb (1-100) - 12s", 1, 0.82, 0 }, { "Aki Bear  42", 1, 1, 1 } } end }
    TR.Enter()
    local at, aki
    for i, l in ipairs(TR.Lines()) do
        if l[1]:find("^Roll: Cruel Barb") then at = i end
        if l[1] == "Aki Bear  42" then aki = i end
    end
    assert(at and aki == at + 1, "the session lines are in the window")
    ns.Rolls = { SessionLines = function() return {} end }
    for _, l in ipairs(TR.Lines()) do assert(not l[1]:find("^Roll:")) end
end

return T
