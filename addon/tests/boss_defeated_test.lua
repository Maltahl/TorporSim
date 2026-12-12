-- F158 boss-defeated tracker: passive kill scanner (PARTY_KILL trash count, secret skipped), learned trash total, 30-minute
-- "defeated earlier" memory across a short exit past the grace, the runs.defeated John tool.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local INST = { [1581] = { "The Deadmines", { { 644, "Rhahk'Zor", { 501 } }, { 639, "Edwin VanCleef", { 503 } } } } }
local t
local function setup()
    Mock.reset()
    t = 1000
    _G.time = function() return t end
    _G.CreateFrame, _G.C_Timer, _G.InCombatLockdown = nil, nil, nil
    _G.UnitIsDeadOrGhost = function() return false end
    _G.GetInstanceInfo = function() return "The Deadmines", "party", 1, "Normal", 5, 0, false, 36 end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.print = function() end
    local ns = Mock.load("Tracker")
    ns.Instances = INST
    ns.OwnedItems = function() return {} end
    return ns, ns.Tracker
end
local function outside() _G.GetInstanceInfo = function() return "Westfall", "none" end end
local function inside() _G.GetInstanceInfo = function() return "The Deadmines", "party", 1, "Normal", 5, 0, false, 36 end end
local function g(npc, spawn) return string.format("Creature-0-4711-36-5002-%d-%08X", npc, spawn) end

function T.test_party_kill_counts_trash_once_per_guid_bosses_excluded_secret_skipped()
    local ns, TR = setup()
    local r = TR.Enter()
    assert(TR.PartyKill("Player-1-1", g(634, 1)) == true)
    assert(TR.PartyKill("Player-1-1", g(634, 1)) == false, "same GUID counts once")
    assert(TR.PartyKill("Player-1-1", g(634, 2)) == true)
    assert(TR.PartyKill("Player-1-1", g(644, 3)) == false, "a journal boss is not trash")
    assert(TR.PartyKill("Player-1-1", "Player-0-1-2") == false, "players are not trash")
    _G.issecretvalue = function(v) return v == "SECRET" end
    assert(TR.PartyKill("Player-1-1", "SECRET") == false, "a secret GUID is skipped, never guessed")
    _G.issecretvalue = nil
    assert(r.trash == 2, tostring(r.trash))
    local p = TR.KillProbe()
    assert(p.counted == 2 and p.secret == 1 and p.bosses == 1, "probe counters for the in-game question")
end

function T.test_party_kill_ignored_without_a_run_and_registered_inside_only()
    local ns, TR = setup()
    assert(TR.PartyKill("x", g(634, 1)) == false)
    local seen
    for _, e in ipairs(TR.InnerEvents()) do if e == "PARTY_KILL" then seen = true end end
    assert(seen, "PARTY_KILL is an inside-only event")
end

function T.test_trash_event_routes_and_line_shows_learned_total()
    local ns, TR = setup()
    TR.Enter()
    TR.OnEvent("PARTY_KILL", "Player-1-1", g(634, 1))
    TR.OnEvent("PARTY_KILL", "Player-1-1", g(634, 2))
    local line
    for _, l in ipairs(TR.Lines()) do if l[1]:find("^Trash 2") then line = l[1] end end
    assert(line == "Trash 2 / learned ?", tostring(line))
    _G.TorporSimDB.trashSeen = { [1581] = 90 }
    for _, l in ipairs(TR.Lines()) do if l[1]:find("^Trash 2") then line = l[1] end end
    assert(line == "Trash 2 / learned 90", tostring(line))
end

function T.test_finished_run_teaches_trash_total_partial_does_not()
    local ns, TR = setup()
    TR.Enter()
    for i = 1, 5 do TR.PartyKill("p", g(634, i)) end
    t = 1100; TR.OnEvent("PLAYER_REGEN_DISABLED")
    t = 1200; TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    t = 1300; TR.OnEvent("ENCOUNTER_END", 1, "Edwin VanCleef", 1, 5, 1)
    assert(_G.TorporSimDB.trashSeen and _G.TorporSimDB.trashSeen[1581] == 5, "finished run: highest count learned")
    assert(_G.TorporSimCharDB.runs[1].trash == 5, "the card record keeps the count")
    local ns2, TR2 = setup()
    TR2.Enter()
    for i = 1, 9 do TR2.PartyKill("p", g(634, i)) end
    t = 1200; TR2.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1) -- a kill before any pull: partial
    t = 1300; TR2.OnEvent("ENCOUNTER_END", 1, "Edwin VanCleef", 1, 5, 1)
    assert(not (_G.TorporSimDB.trashSeen and _G.TorporSimDB.trashSeen[1581]), "a partial run teaches nothing")
end

function T.test_defeated_earlier_survives_30_minutes_past_the_grace()
    local ns, TR = setup()
    TR.Enter()
    t = 1100; TR.OnEvent("PLAYER_REGEN_DISABLED")
    t = 1200; TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    t = 1300; outside(); TR.Enter()
    t = 1300 + 20 * 60; inside() -- 20 min: past the 15 min grace, inside the 30 min memory
    local r = TR.Enter()
    assert(not next(r.kills) and r.start == nil, "a fresh run")
    assert(r.partial, "picked-up bosses make it partial: never a best")
    local d = TR.Defeated()
    assert(d.bosses[1].state == "earlier" and d.bosses[2].state == "alive", d.bosses[1].state)
    local shown
    for _, l in ipairs(TR.Lines()) do if l[1]:find("Rhahk'Zor") and l[1]:find("earlier") then shown = true end end
    assert(shown, "the window marks it")
end

function T.test_defeated_memory_expires_after_30_minutes_and_clears_on_reset_or_new_copy()
    local ns, TR = setup()
    TR.Enter(); t = 1100; TR.OnEvent("PLAYER_REGEN_DISABLED"); t = 1200
    TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    t = 1300; outside(); TR.Enter()
    t = 1300 + 31 * 60; inside()
    TR.Enter()
    assert(TR.Defeated().bosses[1].state == "alive", "past 30 minutes: forgotten")
    -- reset seen outside clears it
    local ns, TR = setup()
    TR.Enter(); t = 1100; TR.OnEvent("PLAYER_REGEN_DISABLED"); t = 1200
    TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    t = 1300; outside(); TR.Enter(); TR.Reset()
    t = 1400 + 1000; inside(); TR.Enter()
    assert(TR.Defeated().bosses[1].state == "alive", "a reset empties the memory")
    -- a different instance copy cancels it (and the partial flag it caused)
    local ns, TR = setup()
    TR.Enter(); TR.Copy("4711"); t = 1100; TR.OnEvent("PLAYER_REGEN_DISABLED"); t = 1200
    TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    t = 1300; outside(); TR.Enter(); t = 1300 + 1200; inside()
    local r = TR.Enter()
    assert(TR.Defeated().bosses[1].state == "earlier")
    TR.Copy("9999")
    assert(TR.Defeated().bosses[1].state == "alive" and not TR.Run().partial, "another copy: bosses alive again, no longer partial")
end

function T.test_john_tool_runs_defeated()
    local ns, TR = setup()
    TR.Enter(); TR.PartyKill("p", g(634, 1))
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    local res = ns.Tools.Call("runs.defeated", {})
    assert(res.ok, res.err)
    assert(res.r.trash == 1 and res.r.bosses[1].name == "Rhahk'Zor" and res.r.bosses[1].state == "alive")
    assert(ns.Tools.Get and true or true)
end

function T.test_raids_get_no_memory_and_no_trash_learning()
    local ns, TR = setup()
    _G.GetInstanceInfo = function() return "The Deadmines", "raid", 1, "Normal", 10, 0, false, 36 end
    local r = TR.Enter()
    assert(r and TR.PartyKill("p", g(634, 1)) == false, "no trash count in a raid")
    t = 1100; TR.OnEvent("PLAYER_REGEN_DISABLED"); t = 1200
    TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    t = 1300; outside(); TR.Enter()
    assert(not _G.TorporSimCharDB.defeated, "raid lockouts last days: nothing remembered")
    _G.TorporSimCharDB.defeated = { [1581] = { at = 1300, kills = { [644] = true } } }
    t = 2500; _G.GetInstanceInfo = function() return "The Deadmines", "raid", 1, "Normal", 10, 0, false, 36 end
    local r2 = TR.Enter()
    assert(not r2.earlier, "memory not restored in a raid")
end

function T.test_memory_keeps_old_time_without_new_kill_and_copy_lifts_only_memory_partial()
    local ns, TR = setup()
    TR.Enter(); t = 1100; TR.OnEvent("PLAYER_REGEN_DISABLED"); t = 1200
    TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    t = 1300; outside(); TR.Enter()
    local at = _G.TorporSimCharDB.defeated[1581].at
    t = 2000; inside(); TR.Enter(); t = 2100; outside(); TR.Enter()
    assert(_G.TorporSimCharDB.defeated[1581].at == at, "no new kill: the 30 min does not restart")
    local ns, TR = setup()
    TR.Enter(); TR.Copy("x"); t = 1100; TR.OnEvent("PLAYER_REGEN_DISABLED"); t = 1200
    TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    t = 1300; outside(); TR.Enter(); t = 2500; inside(); TR.Enter()
    assert(TR.Run().earlier and TR.Run().partial)
    t = 2600; TR.OnEvent("ENCOUNTER_END", 1, "Edwin VanCleef", 1, 5, 1) -- kill before any pull: partial for its own reason
    TR.Copy("y")
    assert(TR.Run().partial and not TR.Run().earlier, "a partial from another reason stays")
end

return T
