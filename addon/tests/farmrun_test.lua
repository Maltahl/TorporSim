-- Farm run (F058 / F384): per-mob kill time, the 'Mine' ranking filters, saved farms, hide list, mob-name learning (Farms.lua); the run
-- clock, gold/hour, pace, recap and keeping the run across logins (Session.lua); Farm focus in the Governor; John's farm tools.
local dir = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(dir .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function farms()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = nil, nil
    _G.print = function() end
    local ns = Mock.load("Farms")
    return ns.Farms, ns
end

---------------------------------------------------------------- kill time (Fights.lua -> Farms.lua)
function T.test_kill_time_shows_from_five_fights_and_ignores_empty_ones()
    local F = farms()
    local r = { k = 10, c = 0, i = {} }
    for _, s in ipairs({ 10, 12, 8, 10 }) do F.AddKillTime(r, s) end
    eq(F.KillTimeOf(r), nil, "4 fights: nothing shown yet")
    F.AddKillTime(r, 0); F.AddKillTime(r, -3); F.AddKillTime(r, 9999)
    eq(r.t.n, 4, "zero, negative and absurd fights are not counted")
    F.AddKillTime(r, 10)
    eq(F.KillTimeOf(r), 10, "5 fights: the average")
    eq(r.t.n, 5)
end

function T.test_fight_window_is_split_over_the_corpses_looted_and_used_once()
    local F = farms()
    F.NoteFight(30, 100)
    local out = { mobs = { ["Boar"] = { k = 1 }, ["Wolf"] = { k = 1 } } }
    F.SpendFight(out, 110)
    eq(F.Own()["Boar"], nil, "kill times only touch recorded mobs")
    local db = { Boar = { k = 1, c = 0, i = {} }, Wolf = { k = 1, c = 0, i = {} } }
    F.NoteFight(30, 100)
    F.SpendFight(out, 110, db)
    eq(db.Boar.t.avg, 15, "30 s over two corpses"); eq(db.Wolf.t.n, 1)
    F.SpendFight(out, 111, db)
    eq(db.Boar.t.n, 1, "a fight is spent once")
    F.NoteFight(30, 100); F.SpendFight(out, 400, db)
    eq(db.Boar.t.n, 1, "a fight looted 5 minutes later is stale")
end

---------------------------------------------------------------- hide list and saved farms
function T.test_keep_star_and_hide_list_survive_in_the_account_db()
    local F = farms()
    eq(F.Keep("Boar", "Elwynn Forest"), true, "starred"); eq(F.IsKept("Boar", "Elwynn Forest"), true)
    eq(F.Keep("Boar", "Elwynn Forest"), false, "starred again: removed"); eq(F.IsKept("Boar", "Elwynn Forest"), false)
    F.Hide("mob", "Rat", true); eq(F.IsHidden("mob", "Rat"), true); eq(F.IsHidden("mob", "Boar"), false)
    F.Hide("item", 2589, true); eq(F.IsHidden("item", 2589), true)
    F.Hide("mob", "Rat", false); eq(F.IsHidden("mob", "Rat"), false)
    eq(F.HideList("mob")[1], nil, "restore list is empty again")
    F.Hide("mob", "Wolf", true); eq(F.HideList("mob")[1], "Wolf")
end

---------------------------------------------------------------- Mine ranking
local function own()
    return {
        Boar = { k = 30, c = 3000, i = { [1] = 30, [2] = 3 }, t = { avg = 12, n = 8 } },
        Wolf = { k = 40, c = 0, i = { [1] = 40 } },
        Bandit = { k = 5, c = 500, i = { [3] = 5 } },
        Rat = { k = 25, c = 100, i = {}, sk = { k = 10, i = { [4] = 10 } } },
    }
end
local PR = { [1] = 100, [2] = 1000, [3] = 500, [4] = 400 }
local OPT = function(o)
    o = o or {}
    o.price = o.price or function(id) return PR[id], "ah" end
    o.vendor = function(id) return ({ [1] = 20, [2] = 60, [3] = 10, [4] = 50 })[id], "vendor" end
    o.quality = function(id) return ({ [1] = 1, [2] = 3, [3] = 2, [4] = 1 })[id] end
    o.levelOf = function(n) return ({ Boar = 10, Wolf = 12, Bandit = 20, Rat = 3 })[n] end
    o.dungeon = function(n) return n == "Bandit" end
    o.level = 11
    return o
end

function T.test_mine_measured_first_then_value_with_kill_time_and_gold_per_hour()
    local F = farms()
    local l = F.Mine(own(), OPT())
    eq(#l, 4)
    eq(l[1].name, "Boar", "Boar 300c a kill"); eq(l[1].perKill, 300)
    eq(l[1].kt, 12); eq(math.floor(l[1].gph), 54000, "value x 3600 / (kill time + 8 s)")
    eq(l[2].name, "Rat", "164c with skinning"); eq(l[3].name, "Wolf"); eq(l[3].gph, nil, "no kill time yet: no gold per hour")
    eq(l[4].name, "Bandit", "600c but under 20 kills: below every measured row"); eq(l[4].learning, true)
    eq(l[1].best, 1, "best drop by contribution (ties: the lower id)")
end

function T.test_mine_filters()
    local F = farms()
    local names = function(o) local t = {} for _, e in ipairs(F.Mine(own(), OPT(o))) do t[#t + 1] = e.name end table.sort(t) return table.concat(t, ",") end
    local per = function(o, n) for _, e in ipairs(F.Mine(own(), OPT(o))) do if e.name == n then return e.perKill end end end
    eq(per({ leave = { [3] = true } }, "Boar"), 200, "blue items left out of the value")
    eq(names({ leave = { [3] = true } }), "Bandit,Boar,Rat,Wolf", "rarity out only changes value")
    eq(per({ vendorOnly = true }, "Boar"), 126, "vendor prices: 100c coin + 20c + 6c")
    eq(names({ near = true }), "Boar,Wolf", "near my level: -3 to +2 of 11")
    eq(names({ outside = true }), "Boar,Rat,Wolf", "outside dungeons")
    eq(names({ q = "12" }), "Wolf", "a level number")
    eq(names({ q = "bo" }), "Boar")
    local nm = function(id) return id == 2 and "Tigerseye" or "Other" end
    eq(names({ q = "tigerseye", itemName = nm }), "Boar")
    eq(F.Mine(own(), OPT({ q = "tigerseye", itemName = nm }))[1].best, 2, "the matched drop shows as the best drop")
end

function T.test_mine_hidden_kept_and_skinning_switch()
    local F = farms()
    F.Hide("mob", "Wolf", true); F.Keep("Bandit", nil)
    local l = F.Mine(own(), OPT())
    eq(l[1].name, "Bandit", "a saved farm sorts first"); eq(l[1].star, true)
    for _, e in ipairs(l) do assert(e.name ~= "Wolf", "hidden mob is out") end
    eq(l[3].name, "Rat"); eq(l[3].perKill, 164, "skinning counted")
    _G.TorporSimDB.farmHideSkin = true
    for _, e in ipairs(F.Mine(own(), OPT())) do if e.name == "Rat" then eq(e.perKill, 4, "hide-skinning switch") end end
    F.Hide("item", 2, true)
    for _, e in ipairs(F.Mine(own(), OPT())) do if e.name == "Boar" then eq(e.perKill, 200, "a hidden item is out of the value") end end
end

---------------------------------------------------------------- names the client shows as numbers
function T.test_unknown_npc_is_kept_as_number_and_merged_when_the_name_is_learned()
    local F = farms()
    local db, seen = {}, {}
    local slots = { { money = true, sources = { { guid = "Creature-0-1-2-3-1234-0001", qty = 50 } } } }
    eq(F.RecordLoot(db, seen, slots, "kill", {}), 1)
    eq(db["#1234"].k, 1, "recorded under the id")
    db.Boar = { k = 2, c = 10, i = { [1] = 1 } }
    F.Learn(db, 1234, "Boar")
    eq(db["#1234"], nil); eq(db.Boar.k, 3); eq(db.Boar.c, 60); eq(F.Learned()[1234], "Boar")
end

---------------------------------------------------------------- the run (Session.lua)
local clock, instance, focus
local function session(keep)
    Mock.reset()
    if not keep then clock = 1000000 end
    instance = false
    if not keep then _G.TorporSimDB, _G.TorporSimCharDB = nil, nil end
    _G.time = function() return clock end
    _G.GetTime = function() return clock end
    _G.IsInInstance = function() return instance, instance and "party" or "none" end
    _G.GetRealZoneText = function() return "Elwynn Forest" end
    _G.CreateFrame, _G.print = nil, function() end
    local ns = Mock.load("Session")
    focus = {}
    ns.Governor = { FarmFocus = function(on) focus[#focus + 1] = on end, Drain = function() end }
    ns.Session.OnEvent("PLAYER_ENTERING_WORLD")
    return ns, ns.Session
end
-- the Farms side: value in copper of one loot window
local FF = { Own = function() return { Boar = { k = 7 } } end, OWN_MIN = 20, RunValue = function(out)
    local v = 0
    for _, m in pairs(out.mobs) do v = v + m.c; for id, n in pairs(m.i) do v = v + n * 100 end end
    return v, 0
end }
local function kill(S, name, c, items) S.FarmLoot({ mobs = { [name] = { k = 1, c = c or 0, i = items or {} } } }, FF) end

function T.test_run_starts_on_the_first_open_world_corpse_and_not_in_an_instance()
    local _, S = session()
    instance = true; kill(S, "Boar", 10)
    eq(S.FarmStats(), nil, "no run from an instance corpse")
    instance = false; kill(S, "Boar", 10, { [2589] = 2 })
    local r = S.FarmStats()
    eq(r.kills, 1); eq(r.coin, 10); eq(r.value, 210); eq(r.zone, "Elwynn Forest"); eq(r.running, true)
    eq(focus[#focus], true, "Farm focus on while the run is going")
end

function T.test_pause_excludes_loot_and_time_and_gph_waits_for_five_minutes()
    local _, S = session()
    kill(S, "Boar", 100)
    clock = clock + 120
    eq(S.FarmStats().gph, nil, "no gold per hour before 5 minutes")
    S.FarmPause()
    eq(focus[#focus], false, "focus off while paused")
    clock = clock + 600; kill(S, "Boar", 5000)
    eq(S.FarmStats().kills, 1, "loot while paused is not counted"); eq(S.FarmStats().secs, 120, "paused time is not counted")
    S.FarmResume(); clock = clock + 180
    local r = S.FarmStats()
    eq(r.secs, 300); eq(r.gph, 100 * 3600 / 300, "value over played time")
end

function T.test_run_is_kept_across_logins_and_offline_time_is_not_counted()
    local _, S = session()
    kill(S, "Boar", 100, { [2589] = 1 })
    clock = clock + 400
    S.OnEvent("PLAYER_LOGOUT")
    clock = clock + 7200
    local _, S2 = session(true)
    local r = S2.FarmStats()
    assert(r, "the run is still there"); eq(r.kills, 1); eq(r.secs, 400, "the 2 h offline are not run time"); eq(r.running, true)
    clock = clock + 100
    eq(S2.FarmStats().secs, 500, "the clock runs again after the login")
end

function T.test_stop_writes_a_recap_and_pace_uses_the_median_of_three_runs()
    local _, S = session()
    local function run(value, secs)
        kill(S, "Boar", value); clock = clock + secs
        return S.FarmStop()
    end
    local rc = run(1000, 3600)
    eq(rc.value, 1000); eq(rc.secs, 3600); eq(rc.zone, "Elwynn Forest"); eq(rc.kills, 1)
    eq(S.FarmStats(), nil, "stopped: no run")
    eq(#S.FarmRuns(), 1)
    run(2000, 3600); run(3000, 3600)
    kill(S, "Boar", 4000); clock = clock + 3600
    local r = S.FarmStats()
    eq(r.usual, 2000, "the median gold per hour of the 3 runs in this zone")
    eq(r.paceDelta, 1.0, "this run is 100% above the usual")
end

function T.test_a_run_under_two_minutes_writes_nothing_and_idle_ends_it()
    local _, S = session()
    kill(S, "Boar", 100); clock = clock + 90
    eq(S.FarmStop(), nil, "under 2 minutes: no recap"); eq(#S.FarmRuns(), 0)
    kill(S, "Boar", 100); clock = clock + 3000
    kill(S, "Boar", 100)
    clock = clock + 601
    S.Tick()
    eq(S.FarmStats(), nil, "10 minutes without a corpse ends the run")
    eq(#S.FarmRuns(), 1)
    eq(S.FarmRuns()[1].secs, 3000, "the idle 10 minutes are cut off")
end

function T.test_cards_show_the_twenty_kill_progress_and_the_series_is_capped()
    local _, S = session()
    kill(S, "Boar", 10, { [2589] = 3 }); kill(S, "Boar", 10, { [2589] = 1 })
    local c = S.FarmStats(FF).cards[1]
    eq(c.name, "Boar"); eq(c.runKills, 2); eq(c.total, 7); eq(c.frac, 7 / 20); eq(c.items[1].id, 2589); eq(c.items[1].n, 4)
    for _ = 1, 300 do clock = clock + 60; S.Tick() end
    -- ponytail: the idle cut ends the run after 10 quiet minutes; the cap is checked on a run that keeps looting
    S.FarmStop()
    kill(S, "Boar", 10)
    for _ = 1, 300 do clock = clock + 60; kill(S, "Boar", 1); S.Tick() end
    local st = _G.TorporSimCharDB.farmRun
    assert(#st.series <= 240, "series capped at 240: " .. #st.series)
    assert(#st.series > 200, "one sample a minute")
end

---------------------------------------------------------------- Farm focus (Governor setting)
local function gov()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.print = function() end
    _G.CreateFrame, _G.C_Timer = nil, nil
    _G.IsInGroup = function() return false end
    local ns = Mock.load("Diagnostics", "Governor", "Settings")
    return ns.Governor, ns
end

function T.test_farm_focus_holds_toasts_while_the_clock_runs_and_releases_them_after()
    local G, ns = gov()
    local shown = {}
    eq(G.MayToast(), true)
    G.FarmFocus(true)
    eq(G.MayToast(), false, "toasts held in a farm run"); eq(G.MayComm(), true, "comms and scans are not held")
    G.Toast(function() shown[#shown + 1] = "a" end, "line a")
    eq(#shown, 0, "held")
    G.FarmFocus(false)
    eq(G.MayToast(), true); eq(#shown, 1, "released when the run stops or pauses")
    ns.Settings.Set("farmFocus", false)
    G.FarmFocus(true)
    eq(G.MayToast(), true, "the setting off: nothing held")
    eq(ns.Settings.Get("farmFocus") == false, true)
end

function T.test_farm_focus_default_is_on_and_popup_waits()
    local _, ns = gov()
    eq(ns.Settings.Get("farmFocus"), true)
    local F = farms()
    eq(F.CanPopup({ focus = true }), false, "the top-farm popup is a toast too")
    eq(F.CanPopup({}), true)
end

---------------------------------------------------------------- Fights.lua hands the fight window to Farms.lua
function T.test_fights_notes_the_window_length_for_kill_time_even_without_damage_rows()
    Mock.reset({ name = "Maltahl" })
    local clk = 1000000
    _G.CreateFrame, _G.TorporSimCharDB, _G.print = nil, nil, function() end
    _G.time = function() return clk end
    _G.UnitGUID = function(u) if u == "player" then return "Player-1-ME" end end
    local ns = Mock.load("Progress", "Fights")
    local got = {}
    ns.Farms = { NoteFight = function(d) got[#got + 1] = d end }
    ns.Fights.OnEvent("PLAYER_REGEN_DISABLED"); clk = clk + 14; ns.Fights.OnEvent("PLAYER_REGEN_ENABLED")
    eq(got[1], 14, "the fight window in seconds")
end

---------------------------------------------------------------- run value, learning events
function T.test_run_value_prices_coin_and_items_and_counts_unpriced()
    local F = farms()
    F.RunPrice = function(id) if id == 1 then return 100 end end
    local v, un = F.RunValue({ mobs = { Boar = { k = 2, c = 30, i = { [1] = 3, [9] = 1 } }, Wolf = { k = 1, c = 5, i = {} } } })
    eq(v, 335); eq(un, 1, "one item with no price yet (shown with ~)")
end

function T.test_learn_unit_skips_secret_names_and_unknown_ids()
    local F = farms()
    _G.UnitGUID = function() return "Creature-0-1-2-3-777-0001" end
    _G.UnitName = function() return "Hogger" end
    eq(F.LearnUnit("target"), false, "no #777 record: nothing to learn")
    F.Own()["#777"] = { k = 2, c = 5, i = {} }
    _G.issecretvalue = function(v) return v == "Hogger" end
    eq(F.LearnUnit("target"), false, "a secret name is never stored")
    _G.issecretvalue = nil
    eq(F.LearnUnit("target"), true); eq(F.Own().Hogger.k, 2); eq(F.Own()["#777"], nil)
    _G.UnitGUID, _G.UnitName = nil, nil
end

---------------------------------------------------------------- John tools (Tools.lua)
function T.test_john_farm_tools_are_registered_safe_and_work()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB, _G.print = {}, {}, function() end
    _G.CreateFrame, _G.InCombatLockdown = nil, function() return false end
    _G.time = function() return 1000000 end
    _G.IsInInstance = function() return false end
    local ns = Mock.load("Json", "Settings", "Session", "Farms", "Tools")
    local TL = ns.Tools
    for _, n in ipairs({ "farm.run", "farm.mine", "farm.run_start", "farm.run_pause", "farm.run_stop", "farm.keep", "farm.hide" }) do
        assert(TL.reg[n], "registered: " .. n)
    end
    eq(TL.reg["farm.run"].kind, "read"); eq(TL.reg["farm.run_start"].kind, "action", "start/stop only the clock: not protected")
    eq(TL.Call("farm.run", {}).r, false, "no run: false")
    assert(TL.Call("farm.run_start", {}).ok)
    local r = TL.Call("farm.run", {}).r
    eq(r.running, true); eq(r.kills, 0)
    ns.Farms.Own().Boar = { k = 30, c = 3000, i = {} }
    local m = TL.Call("farm.mine", {}).r
    eq(m[1].name, "Boar", "mine rows: name, per kill, kills")
    eq(TL.Call("farm.keep", { mob = "Boar" }).r, true); eq(ns.Farms.IsKept("Boar", nil), true)
    eq(TL.Call("farm.hide", { mob = "Boar", on = true }).r, true); eq(ns.Farms.IsHidden("mob", "Boar"), true)
    assert(TL.Call("farm.run_pause", {}).ok); eq(ns.Session.FarmRunning(), false)
    assert(TL.Call("farm.run_stop", {}).ok); eq(TL.Call("farm.run", {}).r, false)
    _G.InCombatLockdown = function() return true end
    eq(TL.Call("farm.keep", { mob = "Boar" }).err, "in combat", "actions never run in combat")
    local blob = ns.Json.encode(TL.Call("farm.mine", {}).r)
    assert(not blob:find("Maltahl"), "no character names in results")
end

---------------------------------------------------------------- Farm page strings (pure parts of the folded-in run strip and Mine list)
function T.test_run_line_has_no_special_glyphs_and_waits_for_gph()
    local F = farms()
    eq(F.RunLine(nil), nil)
    local l = F.RunLine({ secs = 125, kills = 9, value = 10000, running = true })
    assert(l:find("Run 2m", 1, true) and l:find("9 kills", 1, true) and l:find("after 5 minutes", 1, true), l)
    l = F.RunLine({ secs = 4000, kills = 40, value = 90000, gph = 81000, paceDelta = 0.25, running = false, est = true })
    assert(l:find("Run paused 1h06m", 1, true) and l:find("+25% vs usual", 1, true) and l:find("~", 1, true), l)
    for _, bad in ipairs({ "\226\156\147", "\226\137\136", "\226\134\146" }) do assert(not l:find(bad, 1, true), "glyph") end
    assert(not l:find("%d%.%d"), "whole numbers (%.0f)")
end

function T.test_run_and_mine_rows_for_the_rank_painter()
    local F = farms()
    local rr = F.RunRows({ cards = { { name = "Boar", runKills = 3, total = 7, frac = 0.35, items = { { id = 2589, n = 4 } } } } })
    eq(rr[1].killsText, "3 kills"); eq(rr[1].frac, 0.35); assert(rr[1].label:find("7/20", 1, true), rr[1].label)
    local mr = F.MineRows(F.Mine(own(), OPT()))
    assert(mr[1].label:find("12s", 1, true) and mr[1].label:find("/h", 1, true), "kill time and gold per hour: " .. mr[1].label)
    eq(mr[1].frac, 1); assert(mr[4].learning and mr[4].frac <= 0.5, "estimate rows have a short bar")
    eq(mr[1].mine.name, "Boar", "the row keeps its Mine entry for Save and Hide")
end

---------------------------------------------------------------- review round 1
function T.test_unknown_records_are_capped_and_stale_small_ones_dropped()
    local F = farms()
    local DAY = 86400
    local db, now = {}, 100 * DAY
    db["#1"] = { k = 2, c = 0, i = {}, at = now - 31 * DAY }   -- small and old: dropped
    db["#2"] = { k = 2, c = 0, i = {}, at = now - 5 * DAY }    -- small but recent: kept
    db["#3"] = { k = 9, c = 0, i = {}, at = now - 60 * DAY }   -- big and old: kept
    db.Boar = { k = 1, c = 0, i = {}, at = now - 90 * DAY }    -- a named mob is never touched
    F.TrimUnknown(db, now)
    eq(db["#1"], nil); assert(db["#2"] and db["#3"] and db.Boar, "the rest stays")
    for i = 1, F.UNKNOWN_MAX + 20 do db["#x" .. i] = { k = 5 + i, c = 0, i = {}, at = now } end
    F.TrimUnknown(db, now)
    local n = 0
    for k in pairs(db) do if k:sub(1, 1) == "#" then n = n + 1 end end
    eq(n, F.UNKNOWN_MAX, "capped; the lowest k go first")
    eq(db["#x1"], nil); assert(db["#x" .. (F.UNKNOWN_MAX + 20)], "the highest k stay")
end

function T.test_unknown_mob_label_and_john_mine_leaves_it_out()
    local F = farms()
    eq(F.MobLabel("#1234"), "Unknown mob (#1234)"); eq(F.MobLabel("Boar"), "Boar")
    local mr = F.MineRows(F.Mine({ ["#55"] = { k = 30, c = 300, i = {} } }, OPT()))
    assert(mr[1].label:find("Unknown mob (#55)", 1, true), mr[1].label)
    Mock.reset(); _G.TorporSimDB, _G.TorporSimCharDB, _G.print = {}, {}, function() end
    _G.CreateFrame = nil
    local ns = Mock.load("Json", "Settings", "Session", "Farms", "Tools")
    ns.Farms.Own()["#55"] = { k = 30, c = 300, i = {} }; ns.Farms.Own().Boar = { k = 30, c = 100, i = {} }
    local m = ns.Tools.Call("farm.mine", {}).r
    eq(#m, 1, "no unknown rows for John"); eq(m[1].name, "Boar")
end

function T.test_learned_names_only_when_a_number_record_existed_and_are_bounded()
    local F = farms()
    local db = {}
    F.Learn(db, 5, "Ghost"); eq(F.Learned()[5], nil, "nothing to merge: nothing stored")
    db["#5"] = { k = 1, c = 0, i = {} }; F.Learn(db, 5, "Ghost"); eq(F.Learned()[5], "Ghost")
    for i = 1, F.NAMES_MAX do F.Learned()[100000 + i] = "n" end
    db["#6"] = { k = 1, c = 0, i = {} }; eq(F.Learn(db, 6, "Late"), false, "the name list is full")
    eq(db["#6"] ~= nil, true)
end

function T.test_learn_unit_not_in_combat_and_uses_the_secrets_helper()
    local F, ns = farms()
    _G.UnitGUID = function() return "Creature-0-1-2-3-777-0001" end
    _G.UnitName = function() return "Hogger" end
    F.Own()["#777"] = { k = 2, c = 5, i = {} }
    _G.InCombatLockdown = function() return true end
    eq(F.LearnUnit("target"), false, "in combat: nothing read")
    _G.InCombatLockdown = function() return false end
    ns.Secrets = { IsSecret = function(v) return v == "Hogger" end }
    eq(F.LearnUnit("target"), false, "the helper says secret")
    ns.Secrets = nil
    eq(F.LearnUnit("target"), true)
    _G.UnitGUID, _G.UnitName, _G.InCombatLockdown = nil, nil, nil
end

function T.test_manual_run_without_loot_idle_stops_and_focus_lets_go()
    local _, S = session()
    S.FarmStart()
    eq(focus[#focus], true)
    clock = clock + 400; S.Tick(); eq(S.FarmStats() ~= nil, true, "still running at 400 s")
    clock = clock + 250; S.Tick()
    eq(S.FarmStats(), nil, "10 minutes with no corpse ends a manual run")
    eq(focus[#focus], false, "Farm focus lets go")
    S.FarmStart(); S.FarmPause(); clock = clock + 5000; S.FarmResume()
    clock = clock + 100; S.Tick(); eq(S.FarmStats() ~= nil, true, "resume restarts the idle clock")
end

function T.test_login_after_a_long_gap_does_not_drop_the_run()
    local _, S = session()
    kill(S, "Boar", 100); clock = clock + 400
    S.OnEvent("PLAYER_LOGOUT")
    clock = clock + 7200
    local _, S2 = session(true)
    S2.Tick()
    assert(S2.FarmStats(), "the offline gap is not idle time")
end

return T
