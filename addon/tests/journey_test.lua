-- Journey.lua: ForeverJournal import (mapping, dedupe, incremental), own events, fj/ts window, caps, sanitizing, no FJ_Char.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local now, zoneText, subText

local function setup(fj)
    Mock.reset()
    now, zoneText, subText = 5000, "Elwynn Forest", "Goldshire"
    _G.time = function() return now end
    _G.GetZoneText = function() return zoneText end
    _G.GetSubZoneText = function() return subText end
    _G.FJ_Char = fj
    local ns = Mock.load("Journey")
    return ns.Journey
end
local function evs() return _G.TorporSimDB.chars["Torpor-Realm"].journey.events end
local FJ = function()
    return { events = {
        { kind = "zone", t = 100, level = 1, zone = "Dun Morogh", subzone = "Coldridge Valley", text = "The journal begins in Dun Morogh" },
        { kind = "boss", t = 300, level = 20, zone = "Deadmines", instance = "The Deadmines", boss = "|cffff0000Edwin|r", first = true, killer = "x" },
        { kind = "spell", t = 150, level = 2, text = "Learned Heal" },
        { kind = "rep", t = 400, level = 30, faction = "Stormwind", standing = "Honored" },
    } }
end

function T.test_import_mapping_filter_and_order()
    local J = setup(FJ())
    eq(J.Import(), 3)
    local e = evs()
    eq(#e, 3); eq(e[1].k, "zone"); eq(e[1].z, "Dun Morogh"); eq(e[1].sz, "Coldridge Valley"); eq(e[1].lv, 1); eq(e[1].src, "fj")
    eq(e[2].k, "boss"); eq(e[2].b, "Edwin"); eq(e[2].i, "The Deadmines"); eq(e[2].f, 1)
    eq(e[3].fa, "Stormwind"); eq(e[3].st, "Honored")
    eq(_G.TorporSimDB.chars["Torpor-Realm"].journey.v, 1)
end

function T.test_dedupe_and_incremental()
    local fj = FJ()
    local J = setup(fj)
    J.Import(); eq(J.Import(), 0); eq(#evs(), 3)
    fj.events[#fj.events + 1] = { kind = "level", t = 500, level = 31, zone = "Duskwood" }
    eq(J.Import(), 1); eq(#evs(), 4); eq(evs()[4].k, "level")
    eq(#fj.events, 5, "FJ_Char untouched")
end

function T.test_no_fj_char()
    local J = setup(nil)
    eq(J.Import(), 0)
    J.OnEvent("PLAYER_LEVEL_UP", 5)
    eq(#evs(), 1)
    _G.FJ_Char = { events = "nope" }
    eq(J.Import(), 0)
end

function T.test_own_events()
    local J = setup(nil)
    J.OnEvent("PLAYER_LEVEL_UP", 12); eq(evs()[1].k, "level"); eq(evs()[1].lv, 12); eq(evs()[1].src, "ts"); eq(evs()[1].t, 5000)
    J.OnEvent("ZONE_CHANGED_NEW_AREA"); eq(evs()[2].z, "Elwynn Forest"); eq(evs()[2].sz, "Goldshire")
    J.OnEvent("ZONE_CHANGED_NEW_AREA"); eq(#evs(), 2, "same zone twice")
    J.OnEvent("ENCOUNTER_END", 1, "Hogger", 1, 5, 0); eq(#evs(), 2, "wipe ignored")
    _G.GetInstanceInfo = function() return "Stockade" end
    J.OnEvent("ENCOUNTER_END", 1, "Hogger", 1, 5, 1); eq(evs()[3].b, "Hogger"); eq(evs()[3].i, "Stockade")
    J.OnEvent("PLAYER_DEAD"); eq(evs()[4].k, "death"); eq(evs()[4].kl, nil)
end

function T.test_killer_from_combat_log()
    local J = setup(nil)
    _G.UnitGUID = function() return "P" end
    _G.CombatLogGetCurrentEventInfo = function() return 0, "SWING_DAMAGE", false, "M", "Defias Thug", 0xa48, 0, "P", "Torpor", 0, 0, 5 end
    J.OnEvent("COMBAT_LOG_EVENT_UNFILTERED")
    J.OnEvent("PLAYER_DEAD"); eq(evs()[1].kl, "Defias Thug")
    now = 5100; J.OnEvent("PLAYER_DEAD"); eq(evs()[2].kl, nil, "stale hit")
end

function T.test_dungeon_rep_profession()
    local J = setup(nil)
    local inst, st, skills = nil, 4, {}
    _G.IsInInstance = function() return inst ~= nil end
    _G.GetInstanceInfo = function() return inst end
    _G.GetNumFactions = function() return 1 end
    _G.GetFactionInfo = function() return "Stormwind", "", st end
    _G.GetNumSkillLines = function() return #skills end
    _G.GetSkillLineInfo = function(i) return skills[i], false end
    J.OnEvent("PLAYER_ENTERING_WORLD"); eq(_G.TorporSimDB, nil)
    inst = "Deadmines"; J.OnEvent("PLAYER_ENTERING_WORLD"); eq(evs()[1].k, "dungeon"); eq(evs()[1].i, "Deadmines")
    J.OnEvent("PLAYER_ENTERING_WORLD"); eq(#evs(), 1, "same instance")
    J.OnEvent("UPDATE_FACTION"); eq(#evs(), 1, "no change")
    st = 5; J.OnEvent("UPDATE_FACTION"); eq(evs()[2].k, "rep"); eq(evs()[2].fa, "Stormwind")
    skills = { "Mining" }; J.OnEvent("SKILL_LINES_CHANGED"); eq(#evs(), 3, "Mining learned after priming")
    skills = { "Mining", "Cooking" }; J.OnEvent("SKILL_LINES_CHANGED"); eq(evs()[4].k, "profession"); eq(evs()[4].tx, "Learned Cooking")
end

function T.test_fj_ts_window()
    local J = setup(FJ())
    J.Import()
    now = 305; J.OnEvent("ENCOUNTER_END", 1, "Edwin", 1, 5, 1); eq(#evs(), 3, "within 10 s of fj boss")
    now = 311; J.OnEvent("ENCOUNTER_END", 1, "Edwin", 1, 5, 1); eq(#evs(), 4, "outside window")
    now = 305; J.OnEvent("PLAYER_LEVEL_UP", 9); eq(#evs(), 5, "other kind not suppressed")
end

function T.test_cap_drops_noncore_first()
    local J = setup(nil)
    local ev = { v = 1 }
    _G.TorporSimDB = { chars = { ["Torpor-Realm"] = { journey = { v = 1, events = {} } } } }
    ev = evs()
    for i = 1, 19999 do ev[i] = { k = i % 2 == 0 and "level" or "zone", t = i, src = "ts" } end
    ev[20000] = { k = "death", t = 20000, src = "ts" }
    J.Add("zone", { t = 20001 }); eq(#ev, 20000)
    eq(ev[1].k, "level", "oldest zone dropped (t=1)"); eq(ev[1].t, 2)
    local ev2 = {}
    for i = 1, 20000 do ev2[i] = { k = "boss", t = i } end
    _G.TorporSimDB.chars["Torpor-Realm"].journey.events = ev2
    J.Add("level", { t = 20001 }); eq(#ev2, 20000); eq(ev2[1].t, 2, "only core: oldest goes")
end

function T.test_sanitize_and_lengths()
    local J = setup({ events = { { kind = "zone", t = 1, zone = "|cff00ff00Ele|rwynn|Hitem:1|h[Sword]|h|T123:0|t", text = string.rep("a", 300) } } })
    J.Import()
    eq(evs()[1].z, "Elewynn[Sword]"); eq(#evs()[1].tx, 120)
end

function T.test_command()
    local J = setup(FJ())
    J.Import()
    local out = {}
    local p = _G.print; _G.print = function(s) out[#out + 1] = s end
    J.Command(); _G.print = p
    assert(out[1]:find("3 events", 1, true) and out[1]:find("boss 1", 1, true) and out[1]:find("level 1", 1, true), out[1])
end

-- F236 quest history log
local function qsetup(titles)
    Mock.reset()
    now = 7000
    _G.time = function() return now end
    _G.UnitLevel = function() return 12 end
    local abandoned = {}
    _G.C_QuestLog = {}
    _G.hooksecurefunc = _G.hooksecurefunc or function(t, n, fn) local o = t[n]; t[n] = function(...) local r = o(...); fn(...); return r end end
    _G.C_QuestLog.GetTitleForQuestID = function(id) return titles and titles[id] end
    _G.C_QuestLog.SetAbandonQuest = function() end
    _G.C_QuestLog.AbandonQuest = function() abandoned[#abandoned + 1] = true end
    local ns = Mock.load("Journey")
    return ns.Journey, abandoned
end
local function ql() return _G.TorporSimDB.chars["Torpor-Realm"].journey.qlog end

function T.test_quest_history_accept_turnin_level()
    local J = qsetup({ [33] = "Wanted: Hogger" })
    J.OnEvent("QUEST_ACCEPTED", 33)
    eq(ql()[1].k, "accept"); eq(ql()[1].q, 33); eq(ql()[1].tx, "Wanted: Hogger"); eq(ql()[1].lv, 12); eq(ql()[1].t, 7000)
    now = 7100; J.OnEvent("QUEST_TURNED_IN", 33, 450, 120)
    eq(ql()[2].k, "turnin"); eq(ql()[2].xp, 450); eq(ql()[2].g, 120)
    J.OnEvent("PLAYER_LEVEL_UP", 13); eq(ql()[3].k, "level"); eq(ql()[3].lv, 13)
    J.OnEvent("QUEST_REMOVED", 33); eq(#ql(), 3, "removed after hand-in is not an abandon")
end

function T.test_quest_history_abandon_hooks()
    local J = qsetup({ [44] = "Lost Quest" })
    _G.C_QuestLog.SetAbandonQuest(44)
    _G.C_QuestLog.AbandonQuest()
    eq(#ql(), 1); eq(ql()[1].k, "abandon"); eq(ql()[1].q, 44); eq(ql()[1].tx, "Lost Quest")
    _G.C_QuestLog.AbandonQuest(); eq(#ql(), 1, "no pending quest, nothing logged")
    J.OnEvent("QUEST_REMOVED", 44); eq(#ql(), 1)
end

function T.test_quest_history_command_and_abandon_timeout()
    local J = qsetup({})
    J.OnEvent("QUEST_ACCEPTED", 9)
    local out, p = {}, print
    _G.print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(J.Command)
    _G.print = p
    assert(ok, tostring(err)); assert(out[1]:find("1 lines"), out[1])
    eq(J.QuestAdd("accept", 10), true); eq(J.QuestAdd("accept", "x"), false)
    _G.C_QuestLog.SetAbandonQuest(77)
    now = now + 600
    _G.C_QuestLog.AbandonQuest(); eq(#ql(), 2, "stale pending abandon dropped")
end

function T.test_quest_history_cap_and_view()
    local J = qsetup({})
    for i = 1, 5003 do now = 7000 + i; J.OnEvent("QUEST_ACCEPTED", i) end
    eq(#ql(), 5000); eq(ql()[1].q, 4); eq(ql()[5000].q, 5003)
    local rows = J.QuestHistory(300)
    eq(#rows, 300); eq(rows[1].q, 5003, "newest first")
    local days = J.QuestDays(5)
    assert(#days >= 1 and days[1].rows[1].q == 5003)
end

function T.test_quest_history_clean_and_missing_apis()
    local J = qsetup({ [5] = "|cffff0000Red|r Quest|Hitem:1|h[x]|h" })
    J.OnEvent("QUEST_ACCEPTED", 5); eq(ql()[1].tx, "Red Quest[x]" )
    J.OnEvent("QUEST_ACCEPTED", "bad"); J.OnEvent("QUEST_ACCEPTED", nil); eq(#ql(), 1)
    J.OnEvent("QUEST_ACCEPTED", 2, 6); eq(ql()[2].q, 6, "classic passes log index first")
end

-- F146: personal records + scrapbook (owner-only, local)
local function shots(J)
    local n = 0
    _G.Screenshot = function() n = n + 1 end
    _G.C_Timer = { After = function(_, f) f() end }
    return function() return n end
end
local function jr() return _G.TorporSimDB.chars["Torpor-Realm"].journey end

function T.test_records_fastest_level_and_deaths()
    local J = setup(nil)
    now = 1000; J.Add("level", { lv = 2, t = 1000 })
    J.Add("level", { lv = 3, t = 1300 })
    J.Add("level", { lv = 4, t = 1400 })
    J.Add("death", { t = 1500, z = "Westfall" }); J.Add("death", { t = 1600, z = "Westfall" }); J.Add("death", { t = 1700, z = "Elwynn" })
    local r = J.Records()
    eq(r.fastest_level.v, 100); eq(r.fastest_level.lv, 4)
    eq(r.deaths.v, 3); eq(r.death_zone.v, 2); eq(r.death_zone.z, "Westfall")
end

function T.test_note_keeps_the_best_and_is_bounded()
    local J = setup(nil)
    eq(J.Note("ah_sale", 500, "Linen"), true); eq(J.Note("ah_sale", 100, "Cheap"), false); eq(J.Note("ah_sale", 900, "Silk"), true)
    eq(J.Records().ah_sale.v, 900); eq(J.Records().ah_sale.tx, "Silk")
    eq(J.Note("bogus", 5), false); eq(J.Note("ah_sale", -1), false); eq(J.Note("ah_sale", 0/0), false)
end

function T.test_scrapbook_milestones_only_and_deduped()
    local J = setup(nil)
    J.Add("level", { lv = 7, t = 1000 }); J.Add("level", { lv = 10, t = 1100 })
    J.Add("boss", { b = "Edwin", i = "Deadmines", t = 1200 }); J.Add("boss", { b = "Edwin", i = "Deadmines", t = 9999 })
    J.Add("zone", { z = "Duskwood", t = 1300 })
    local s = J.Scrapbook()
    eq(#s, 2, "level 10 and the first Edwin kill only"); eq(s[1].lv, 10); eq(s[2].k, "boss")
end

function T.test_screenshot_off_by_default_then_guarded()
    local J = setup(nil)
    local n = shots(J)
    J.Add("level", { lv = 10, t = 1000 }); eq(n(), 0, "opt-in: off by default")
    J.SetShots(true)
    J.Add("level", { lv = 20, t = 2000 }); eq(n(), 1); eq(jr().scrap[#jr().scrap].shot, 1)
    now = 5000 + 10; J.Add("level", { lv = 30, t = 2100 }); eq(n(), 1, "rate limited")
    now = 5000 + 400; Mock.state = Mock.state; _G.InCombatLockdown = function() return true end
    J.Add("level", { lv = 40, t = 2200 }); eq(n(), 1, "never in combat")
    _G.InCombatLockdown = function() return false end
    _G.Screenshot = function() error("boom") end
    now = 5000 + 900; J.Add("level", { lv = 50, t = 2300 }); eq(jr().scrap[#jr().scrap].lv, 50, "a failing Screenshot() does not break recording")
end

function T.test_screenshot_count_bounded()
    local J = setup(nil)
    local n = shots(J); J.SetShots(true)
    for i = 1, 60 do now = now + 100; J.Add("boss", { b = "B" .. i, i = "I", t = now }) end
    assert(n() <= J.MAXSHOTS, n())
end

function T.test_scrapbook_cap()
    local J = setup(nil)
    for i = 1, J.SCRAPCAP + 30 do J.Add("boss", { b = "B" .. i, i = "I", t = i }) end
    eq(#J.Scrapbook(), J.SCRAPCAP); eq(J.Scrapbook()[1].b, "B31")
end

function T.test_records_command_and_tools()
    local J = setup(nil)
    J.Add("level", { lv = 10, t = 1000 }); J.Note("ah_sale", 123456, "Thing")
    local out = {}
    local p = _G.print; _G.print = function(s) out[#out + 1] = s end
    J.Command("records"); J.Command("scrapbook"); J.Command("shots on"); _G.print = p
    assert(table.concat(out, "\n"):find("Biggest AH sale", 1, true), table.concat(out, "\n"))
    eq(J.ShotsOn(), true)
end

function T.test_john_tools_and_ah_sale_hook()
    Mock.reset(); _G.time = function() return 5000 end
    local ns = Mock.load("Json", "Settings", "Journey", "AuctionTools", "Tools")
    ns.AuctionTools.Record("sold", "Silk", 777000, 5000)
    ns.AuctionTools.Record("sold", "Linen", 100, 5001)
    local r = ns.Tools.Call("journey.records", {})
    assert(r.r and r.r.lines[1]:find("Biggest AH sale: 77g 70s (Silk)", 1, true), tostring(r.r and r.r.lines[1]) .. tostring(r.err))
    eq(ns.Tools.Call("journey.scrapbook", {}).r.n, 0)
end

function T.test_duration_text_floors()
    local J = setup(nil)
    eq(J.Dur(119), "1m 59s"); eq(J.Dur(5400), "1h 30m"); eq(J.Dur(3599), "59m 59s")
end

function T.test_screenshot_retries_after_combat_and_fails_closed()
    local J = setup(nil)
    local pending, n = {}, 0
    _G.Screenshot = function() n = n + 1 end
    _G.C_Timer = { After = function(_, f) pending[#pending + 1] = f end }
    J.SetShots(true)
    _G.InCombatLockdown = function() return true end
    J.Add("boss", { b = "Edwin", i = "D", t = 1 })
    local i = 1
    while pending[i] and i < 20 do pending[i](); i = i + 1 end
    eq(n, 0, "still in combat: no shot, and the retries are bounded"); assert(i <= 6, i)
    pending = {}
    _G.InCombatLockdown = function() return true end
    J.Add("boss", { b = "Hogger", i = "D", t = 2 })
    pending[1]()
    _G.InCombatLockdown = function() return false end
    pending[2](); eq(n, 1, "a retry after combat shoots")
    J.SetShots(true); now = now + 500
    _G.InCombatLockdown = function() error("x") end
    pending = {}; J.Add("boss", { b = "Van", i = "D", t = 3 })
    local k = 1
    while pending[k] and k < 20 do pending[k](); k = k + 1 end
    eq(n, 1, "InCombatLockdown erroring: do not shoot")
    _G.InCombatLockdown = function() return false end
end

return T
