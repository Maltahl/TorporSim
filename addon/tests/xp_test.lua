-- F090 (naowh-xp-and-rep, blackthornes-farmer 3.10): kills to level, XP by source, completed-quest XP, level splits, pet XP,
-- the level-up burst lines and the flight ETA chime, plus the John tools that read them.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local clock, xp, xpmax, rested, level, quests
local function setup(...)
    Mock.reset()
    clock, xp, xpmax, rested, level = 1000000, 0, 1000, 0, 20
    quests = {}
    _G.time = function() return clock end
    _G.UnitXP = function() return xp end
    _G.UnitXPMax = function() return xpmax end
    _G.UnitLevel = function() return level end
    _G.GetXPExhaustion = function() return rested > 0 and rested or nil end
    _G.GetMoney = function() return 0 end
    _G.CreateFrame, _G.TorporSimCharDB, _G.TorporSimDB = nil, nil, nil
    _G.UnitGUID = function() return "Player-1-AAA" end
    _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Session", ...)
    ns.Session.OnEvent("PLAYER_ENTERING_WORLD")
    return ns, ns.Session
end

function T.test_kills_to_level_uses_5L_plus_45_and_rested_double()
    local _, S = setup()
    eq(S.MobXP(20), 145, "5*20+45")
    eq(S.KillsToLevel(20, 1450, 0), 10, "no rest: 1450/145")
    eq(S.KillsToLevel(20, 1450, 100000), 5, "rest covers everything: doubled")
    -- 290 rested = 2 doubled kills (580 xp); 870 left: 580 + 290 -> 2 + 2 normal kills
    eq(S.KillsToLevel(20, 870, 290), 4)
    eq(S.KillsToLevel(20, 0, 0), 0)
    eq(S.KillsToLevel(0, 100, 0), nil, "no level: nothing to say")
end

function T.test_stats_carry_kills_to_level()
    local _, S = setup()
    xp = 100
    local r = S.Stats()
    eq(r.kills2lvl, math.ceil(900 / 145), "level 20 mob, 900 xp left")
    rested = 20000
    eq(S.Stats().kills2lvl, math.ceil(900 / 290), "rested doubles")
    assert(S.Text():find("kills to level", 1, true), "panel line")
end

function T.test_xp_by_source_kill_quest_other()
    local _, S = setup()
    xp = 140; S.OnEvent("CHAT_MSG_COMBAT_XP_GAIN", "Wolf dies, you gain 140 experience.")
    S.OnEvent("PLAYER_XP_UPDATE")
    xp = 640; S.OnEvent("PLAYER_XP_UPDATE"); S.OnEvent("QUEST_TURNED_IN", 77, 500, 0) -- xp event first, hand-in after
    xp = 700; S.OnEvent("PLAYER_XP_UPDATE") -- discovery / gathering: no kill, no quest
    local r = S.Stats()
    eq(r.src.kill, 140); eq(r.src.quest, 500); eq(r.src.other, 60); eq(r.xp, 700)
    assert(S.Text():find("kills 140", 1, true) or S.Text():find("Kills 140", 1, true), S.Text())
end

function T.test_quest_xp_hand_in_before_xp_event()
    local _, S = setup()
    S.OnEvent("QUEST_TURNED_IN", 5, 300, 0); xp = 300; S.OnEvent("PLAYER_XP_UPDATE")
    eq(S.Stats().src.quest, 300); eq(S.Stats().src.other, 0)
end

function T.test_completed_quest_xp_segment_and_hidden_skipped()
    local _, S = setup()
    quests = { { id = 1, done = true, xp = 300 }, { id = 2, done = false, xp = 200 }, { id = 3, done = true, xp = 90, hidden = true }, { id = 0 } }
    _G.C_QuestLog = {
        GetNumQuestLogEntries = function() return #quests end,
        GetQuestIDForLogIndex = function(i) return quests[i].id end,
        IsComplete = function(id) for _, q in ipairs(quests) do if q.id == id then return q.done end end end,
        IsQuestFlaggedHidden = function(id) for _, q in ipairs(quests) do if q.id == id then return q.hidden == true end end end,
        GetQuestLogRewardXP = function(id) for _, q in ipairs(quests) do if q.id == id then return q.xp end end end,
    }
    local done, open = S.QuestXP()
    eq(done, 300, "completed, not handed in"); eq(open, 200, "open")
    local r = S.Stats()
    eq(r.questDone, 300)
    assert(S.Text():find("ready to hand in", 1, true), S.Text())
end

function T.test_quest_xp_absent_api_is_silent()
    local _, S = setup()
    _G.C_QuestLog = nil
    eq(S.QuestXP(), nil)
    assert(not S.Text():find("hand in", 1, true))
end

function T.test_pace_blank_until_first_xp()
    local _, S = setup()
    clock = clock + 600
    local r = S.Stats()
    eq(r.xph, nil); eq(r.ttl, nil)
    assert(not S.Text():find("/h)", 1, true))
end

function T.test_split_recorded_with_level_up_argument()
    local _, S = setup()
    local asked = 0
    S.RequestPlayed = function() asked = asked + 1 end
    level = 20 -- UnitLevel lags: the event says 21
    _G.TorporSimDB = { ding_times = { ["Player-1-AAA"] = { [20] = 86000 } } }
    S.OnEvent("PLAYER_LEVEL_UP", 21)
    eq(asked, 1, "asks for /played quietly")
    S.OnEvent("TIME_PLAYED_MSG", 90000, 2)
    eq(_G.TorporSimDB.ding_times["Player-1-AAA"][21], 90000)
    eq(_G.TorporSimCharDB.levels[20], 4000, "level 20 took 4000 s")
    S.OnEvent("TIME_PLAYED_MSG", 91000, 5) -- a later /played is not a ding
    eq(_G.TorporSimDB.ding_times["Player-1-AAA"][22], nil)
end

function T.test_split_took_falls_back_to_the_last_played_reading()
    local _, S = setup()
    S.RequestPlayed = function() end
    S.OnEvent("TIME_PLAYED_MSG", 80000, 3000) -- login /played: 3000 s into the level
    clock = clock + 1000
    S.OnEvent("PLAYER_LEVEL_UP", 21)
    S.OnEvent("TIME_PLAYED_MSG", 81000, 2)
    eq(_G.TorporSimCharDB.levels[20], 3998)
    eq(_G.TorporSimDB.ding_times["Player-1-AAA"][21], 81000)
end

function T.test_split_compare_against_fastest_character()
    local _, S = setup()
    _G.TorporSimDB.ding_times = {
        ["Player-1-AAA"] = { [20] = 10000, [21] = 14000 },
        ["Player-1-BBB"] = { [20] = 8000, [21] = 10000 },
        ["Player-1-CCC"] = { [20] = 5000, [21] = 9000 },
    }
    local c = S.SplitCompare(21)
    eq(c.mine, 4000); eq(c.best, 2000); eq(c.slower, true)
    eq(S.SplitCompare(30), nil)
    local c2 = S.SplitCompare(21, "Player-1-BBB")
    eq(c2.mine, 2000); eq(c2.best, 2000); eq(c2.slower, false)
end

function T.test_pet_xp_probe_and_fallback()
    local _, S = setup()
    _G.GetPetExperience, _G.HasPetUI = nil, nil
    eq(S.PetXP(), nil, "absent: no row")
    assert(not S.Text():find("Pet XP", 1, true))
    local cur, max = 300, 1000
    _G.GetPetExperience = function() return cur, max end
    _G.HasPetUI = function() return true end
    _G.UnitGUID = function(u) return u == "pet" and "Pet-0-9" or "Player-1-AAA" end
    local p = S.PetXP()
    eq(p.cur, 300); eq(p.max, 1000); eq(p.guid, "Pet-0-9")
    cur = 450; S.OnEvent("UNIT_PET_EXPERIENCE", "player")
    eq(S.PetXP().gain, 150, "gain since first read this session, by pet guid")
    assert(S.Text():find("Pet XP 450/1000", 1, true), S.Text())
    max = 0; eq(S.PetXP(), nil, "max 0 (maxed or not ready): no row")
end

function T.test_level_up_lines_trainable_spells_and_time_taken()
    local ns = setup("Butler", "LevelUp")
    local LU = ns.LevelUp
    _G.TorporSimCharDB = _G.TorporSimCharDB or {}
    _G.TorporSimCharDB.butler = { trainer = { services = { { name = "A", level = 20, cost = 100 }, { name = "B", level = 18, cost = 50 }, { name = "C", level = 22, cost = 1 } } } }
    _G.TorporSimCharDB.levels = { [20] = 3725 }
    local l = LU.Lines(21)
    eq(#l, 2)
    assert(l[1]:find("2 spells to train", 1, true), l[1])
    assert(l[2]:find("1h02m", 1, true), l[2])
    _G.TorporSimCharDB.butler = nil; _G.TorporSimCharDB.levels = {}
    eq(#LU.Lines(21), 0, "nothing known: no lines")
end

function T.test_flight_chime_once_at_ten_seconds_and_setting()
    local ns = setup("FlightTimer")
    local FT = ns.FlightTimer
    local played = 0
    FT.PlayChime = function() played = played + 1 end
    local c = { cum = { 60 }, est = {}, hops = { {} } }
    FT.CheckChime(c, 40); eq(played, 0)
    FT.CheckChime(c, 52); eq(played, 1, "10 s before landing")
    FT.CheckChime(c, 55); eq(played, 1, "once per flight")
    local c2 = { cum = { 60 }, hops = { {} } }
    ns.Settings.Set("flightChime", false)
    FT.CheckChime(c2, 55); eq(played, 1, "setting off")
    ns.Settings.Set("flightChime", true)
    local c3 = { cum = { 6 }, hops = { {} } }
    FT.CheckChime(c3, 1); eq(played, 1, "a hop shorter than the lead stays quiet")
    FT.CheckChime({ hops = { {} }, cum = {} }, 5); eq(played, 1, "unknown length: no chime")
end

function T.test_john_tools_session_xp_and_splits()
    local ns, S = setup("Tools")
    local TL = ns.Tools
    xp = 140; S.OnEvent("CHAT_MSG_COMBAT_XP_GAIN", "Wolf dies, you gain 140 experience."); S.OnEvent("PLAYER_XP_UPDATE")
    local r = TL.Call("session.xp", {})
    assert(r.ok, r.err)
    eq(r.r.kills2lvl, math.ceil(860 / 145)); eq(r.r.src.kill, 140)
    _G.TorporSimDB.ding_times = { ["Player-1-AAA"] = { [20] = 10000, [21] = 14000 } }
    local s = TL.Call("session.splits", { level = 21 })
    assert(s.ok, s.err); eq(s.r.mine, 4000)
    eq(TL.Call("session.splits", { level = 0 }).ok, false)
    local c = TL.Call("flight.chime", { on = false })
    assert(c.ok, c.err); eq(ns.Settings.Get("flightChime"), false)
    for _, n in ipairs({ "session.xp", "session.splits", "flight.chime" }) do eq(TL.reg[n] ~= nil, true, n) end
end

function T.test_kills_to_level_is_azeroth_only_labelled_and_hidden_from_60()
    local _, S = setup()
    xp = 100
    assert(S.Text():find("kills to level (Azeroth mobs)", 1, true), S.Text())
    level = 60
    eq(S.Stats().kills2lvl, nil, "Outland mobs pay differently: no number")
    eq(S.KillsToLevel(60, 1000, 0), nil)
end

function T.test_stale_played_answer_discarded_and_two_quick_dings()
    local _, S = setup()
    S.RequestPlayed = function() end
    S.OnEvent("PLAYER_LEVEL_UP", 21)
    clock = clock + 60
    S.OnEvent("TIME_PLAYED_MSG", 90000, 2) -- answer too late to be that ding's
    eq(_G.TorporSimDB and _G.TorporSimDB.ding_times and _G.TorporSimDB.ding_times["Player-1-AAA"], nil, "stale: not recorded")
    S.OnEvent("PLAYER_LEVEL_UP", 22); S.OnEvent("PLAYER_LEVEL_UP", 23)
    S.OnEvent("TIME_PLAYED_MSG", 95000, 1)
    eq(_G.TorporSimDB.ding_times["Player-1-AAA"][23], 95000, "the newest ding takes the answer")
    eq(_G.TorporSimDB.ding_times["Player-1-AAA"][22], nil)
end

function T.test_pet_gain_survives_pet_level_up()
    local _, S = setup()
    local cur, max = 900, 1000
    _G.GetPetExperience = function() return cur, max end
    _G.HasPetUI = function() return true end
    _G.UnitGUID = function(u) return u == "pet" and "Pet-0-9" or "Player-1-AAA" end
    S.PetXP()
    cur, max = 100, 2000 -- levelled: 100 left in this level + 100 into the next
    eq(S.PetXP().gain, 200)
end

function T.test_kill_line_without_number_or_secret_is_not_counted()
    local _, S = setup()
    S.OnEvent("CHAT_MSG_COMBAT_XP_GAIN", "Wolf dies, you gain experience.")
    S.OnEvent("CHAT_MSG_COMBAT_XP_GAIN", 12345)
    eq(S.Stats().kills, 0); eq(S.Stats().src.kill, 0)
    S.OnEvent("CHAT_MSG_COMBAT_XP_GAIN", "Wolf dies, you gain 50 experience.")
    eq(S.Stats().kills, 1); eq(S.Stats().src.kill, 50)
end

function T.test_quest_xp_cached_for_a_few_seconds()
    local _, S = setup()
    local calls = 0
    _G.C_QuestLog = {
        GetNumQuestLogEntries = function() calls = calls + 1; return 0 end,
        GetQuestIDForLogIndex = function() return 0 end, IsComplete = function() return false end, GetQuestLogRewardXP = function() return 0 end,
    }
    S.QuestXP(); S.QuestXP(); eq(calls, 1)
    clock = clock + 6; S.QuestXP(); eq(calls, 2)
end

return T
