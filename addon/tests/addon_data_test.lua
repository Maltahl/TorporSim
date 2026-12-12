-- 4.20 addon-data (F023-F028): unconfirmed marker, quest graph (/john quest), raid reset + raid facts, quest-starter tooltip line,
-- Where next on the levelling route. Invented rows in the guild data's shapes (tools/build-guild-addon.mjs).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function setup(d, done, log)
    Mock.reset()
    done, log = done or {}, log or {}
    _G.InCombatLockdown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.TorporSimGuildData, _G.GetAddOnInfo = nil, nil
    _G.C_AddOns = d and { DoesAddOnExist = function() return true end, LoadAddOn = function() _G.TorporSimGuildData = d; return true end } or nil
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return done[q] or false end, GetLogIndexForQuestID = function(q) return log[q] and 1 or nil end }
    _G.GetItemInfo = function() return nil end
    _G.IsShiftKeyDown = function() return false end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    return Mock.load("Json", "Settings", "AH", "Market", "Tooltip", "GuildData", "QuestGraph", "Journal", "Zones", "Where")
end
local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function has(lines, pat) for _, l in ipairs(lines) do if plain(l):find(pat) then return true end end end
local function ascii(s) for i = 1, #s do if s:byte(i) > 127 then return false end end return true end

---------------------------------------------------------------- F027 unconfirmed marker
function T.test_unconfirmed_marker_is_ascii_and_only_on_verified_false()
    local ns = setup()
    local Th = ns.Theme
    assert(plain(Th.Unconfirmed("10 players", false)) == "10 players (unconfirmed)", plain(Th.Unconfirmed("10 players", false)))
    assert(Th.Unconfirmed("40 players", true) == "40 players")
    assert(Th.Unconfirmed("x", nil) == "x", "no flag: no marker")
    assert(ascii(Th.Unconfirmed("a", false)), "the font has no special glyphs")
end

---------------------------------------------------------------- F026 quest graph
local function graph()
    return {
        [1] = { n = "Start Here", l = 10, m = 8, s = "n1" },
        [2] = { n = "Middle", l = 12, m = 10, pg = { 1 } },
        [3] = { n = "Other Way", l = 12, m = 10, pg = { 1 } },
        [4] = { n = "The Finale", l = 30, m = 28, pg = { 2 }, ps = { 3, 9 } },
        [9] = { n = "Side Door", l = 12, m = 10 },
        [20] = { n = "Loop A", l = 5, m = 1, pg = { 21 } },
        [21] = { n = "Loop B", l = 5, m = 1, pg = { 20 } },
    }
end
function T.test_quest_chain_orders_prereqs_first_with_done_and_missing()
    local ns = setup()
    local QG = ns.QuestGraph
    local st = function(id) return id == 1 and "done" or "todo" end
    local c = QG.Chain(graph(), 4, st, 12)
    local ids = {}
    for _, s in ipairs(c.steps) do ids[#ids + 1] = s.id end
    assert(table.concat(ids, ",") == "1,2,3,4", table.concat(ids, ","))
    assert(c.steps[1].state == "done" and c.steps[2].state == "available" and c.steps[3].state == "available")
    assert(c.steps[3].oneOf and c.steps[3].oneOf[1] == 9, "one-of prerequisite names the others")
    assert(c.steps[4].state == "locked", "prerequisites missing")
    assert(c.missing == 3, c.missing)
end
function T.test_quest_chain_one_of_done_satisfies_the_group()
    local ns = setup()
    local st = function(id) return (id == 1 or id == 2 or id == 9) and "done" or "todo" end
    local c = ns.QuestGraph.Chain(graph(), 4, st, 30)
    local ids = {}
    for _, s in ipairs(c.steps) do ids[#ids + 1] = s.id end
    assert(table.concat(ids, ",") == "1,2,9,4", table.concat(ids, ","))
    assert(c.steps[4].state == "available")
end
function T.test_quest_chain_never_offers_a_quest_above_your_level()
    local ns = setup()
    local st = function(id) return (id == 1 or id == 2 or id == 3) and "done" or "todo" end
    local c = ns.QuestGraph.Chain(graph(), 4, st, 20)
    assert(c.steps[#c.steps].state == "low", c.steps[#c.steps].state)
    for _, s in ipairs(c.steps) do assert(not (s.state == "available" and (s.m or 0) > 20)) end
end
function T.test_quest_chain_is_cycle_safe_and_marks_unknown_ids()
    local ns = setup()
    local g = graph()
    g[5] = { n = "Needs Ghost", l = 5, m = 1, pg = { 777 } }
    local c = ns.QuestGraph.Chain(g, 20, function() return "todo" end, 60)
    assert(c.cycle and #c.steps == 2, "the loop is cut once")
    local c2 = ns.QuestGraph.Chain(g, 5, function() return "todo" end, 60)
    assert(c2.steps[1].id == 777 and c2.steps[1].state == "unknown" and c2.unknown == 1)
end
function T.test_quest_chain_under_50_ms_on_a_big_graph()
    local ns = setup()
    local g = {}
    for i = 1, 5000 do g[i] = { n = "Q" .. i, l = 1, m = 1, pg = i > 1 and { i - 1 } or nil, ps = i > 2 and { i - 2, i - 1 } or nil } end
    local t0 = os.clock()
    local c = ns.QuestGraph.Chain(g, 5000, function() return "todo" end, 60)
    local ms = (os.clock() - t0) * 1000
    assert(#c.steps == 5000 and ms < 50, string.format("%d steps in %.1f ms", #c.steps, ms))
end
function T.test_quest_find_by_id_or_name()
    local ns = setup()
    local QG = ns.QuestGraph
    assert(QG.Find(graph(), "4") == 4)
    assert(QG.Find(graph(), "the finale") == 4)
    assert(QG.Find(graph(), "loop") == 20, "part of a name: the lowest id")
    assert(QG.Find(graph(), "nothing like it") == nil)
end
function T.test_quest_answer_text_has_steps_starter_and_source_footer()
    local d = { meta = { build = "2026-12-11" }, qg = { q = graph(), who = { n1 = { "Old Bob", "Elwynn Forest", 40.1, 50.2 } }, credit = "Questie (QuestieDB)" } }
    d.qg.q[2].s = "n1"
    local ns = setup(d, { [1] = true })
    local a = ns.QuestGraph.Answer("The Finale", 12)
    assert(a.text:find("The Finale", 1, true), a.text)
    assert(a.text:find("[done] Start Here", 1, true), a.text)
    assert(a.text:find("Old Bob, Elwynn Forest (40.1, 50.2)", 1, true), "starter coordinates: " .. a.text)
    assert(a.text:find("Source: Questie (QuestieDB)", 1, true) and a.text:find("verified", 1, true), a.text)
    assert(ascii(a.text))
    assert(a.pins and a.pins[1].zone == "Elwynn Forest")
    assert(ns.QuestGraph.Answer("zzz", 12).text:find("No quest", 1, true))
    local nd = setup(nil)
    assert(nd.QuestGraph.Answer("x", 1).text:find("TorporSim_Guild", 1, true))
end
function T.test_quest_name_for_ids()
    local ns = setup({ meta = {}, qg = { q = graph() } })
    assert(ns.QuestGraph.Name(4) == "The Finale" and ns.QuestGraph.Name(999) == nil)
end

---------------------------------------------------------------- F028 reset countdown
function T.test_reset_from_lockout_then_client_then_estimate()
    local ns = setup()
    local J = ns.Journal
    local api = { GetNumSavedInstances = function() return 1 end, GetSavedInstanceInfo = function() return "Onyxia's Lair", 1, 3600, 9, true end,
        C_DateAndTime = { GetSecondsUntilWeeklyReset = function() return 7200 end } }
    local s, src = J.ResetIn("Onyxia's Lair", 1000, api)
    assert(s == 3600 and src == "lockout")
    s, src = J.ResetIn("Hyjal Summit", 1000, api)
    assert(s == 7200 and src == "client")
    api.C_DateAndTime = nil
    s, src = J.ResetIn("Hyjal Summit", 1796904000, api)
    assert(src == "estimate" and s == ns.GD.NextReset(1796904000) - 1796904000)
    api.GetSavedInstanceInfo = function() return "Onyxia's Lair", 1, 3600, 9, false end -- expired lockout: not yours any more
    s, src = J.ResetIn("Onyxia's Lair", 1000, api)
    assert(src == "estimate")
end
function T.test_reset_text()
    local ns = setup()
    local J = ns.Journal
    assert(plain(J.ResetText(90061, "client")) == "Resets in 1d 01h 01m")
    assert(plain(J.ResetText(60, "estimate")) == "Resets in 0d 00h 01m (unconfirmed)")
end

---------------------------------------------------------------- F024 raid facts
local RAIDS = { r = { ["Onyxia's Lair"] = { b = { "Onyxia" }, size = { n = 40, v = 1 }, att = { n = "Drakefire Amulet", id = 16309 } },
    ["The Barrow Deeps"] = { b = { "Deepscar Matriarch", "Amethrax" }, size = { n = 10 } } }, credit = "AtlasLoot Classic", lic = "GPL-2.0" }
function T.test_raid_facts_rows_with_unconfirmed_and_not_known_yet()
    local ns = setup()
    local J = ns.Journal
    local rows = J.RaidFacts("The Barrow Deeps", RAIDS)
    local by = {}
    for _, r in ipairs(rows) do by[r.label] = r end
    assert(by.Size.text == "10 players" and by.Size.v == false)
    assert(by.Attunement.text == "not known yet")
    assert(by.Loot.text == "not known yet")
    assert(by.Bosses.text:find("2") and by.Bosses.v == false, "boss order not known: unconfirmed")
    assert(by.Source and by.Source.text:find("AtlasLoot Classic (GPL-2.0)", 1, true))
    local ony = {}
    for _, r in ipairs(J.RaidFacts("Onyxia's Lair", RAIDS)) do ony[r.label] = r end
    assert(ony.Size.v == true and ony.Attunement.text == "Drakefire Amulet" and ony.Attunement.v == false)
    local none = {}
    for _, r in ipairs(J.RaidFacts("Hyjal Summit", nil)) do none[r.label] = r end
    assert(none.Size.text == "not known yet" and none.Attunement.text == "not known yet")
end
function T.test_raid_cards_take_the_pack_boss_list()
    local ns = setup()
    local cards = ns.Journal.Cards({}, "raid", { raidFacts = RAIDS })
    local bd
    for _, c in ipairs(cards) do if c.name == "The Barrow Deeps" then bd = c end end
    assert(bd and bd.inst.b[1].n == "Deepscar Matriarch" and bd.bosses == 2)
end

-- F298: the raid map's boss pins and entrance (raids pack via the guild data); tiles fall back to OpenMap's copy when the client has none
function T.test_raid_map_pins_and_entrance()
    local ns = setup()
    local J = ns.Journal
    local R = { r = { ["Onyxia's Lair"] = { b = { "Onyxia" }, ent = { z = "Dustwallow Marsh", m = 1445, x = 52.6, y = 76.8, v = 1 },
        map = { tiles = { { 448070, 448074 } }, pins = { { "Onyxia", 1, 0.6724, 0.3099 } } } },
        ["The Barrow Deeps"] = { b = { "Amethrax" }, ent = { z = "Mount Hyjal", m = 2482, x = 70, y = 62 } } } }
    local by = {}
    for _, r in ipairs(J.RaidFacts("Onyxia's Lair", R)) do by[r.label] = r end
    assert(by.Entrance and by.Entrance.text == "Dustwallow Marsh 52.6, 76.8" and by.Entrance.v == true, tostring(by.Entrance and by.Entrance.text))
    local bd = {}
    for _, r in ipairs(J.RaidFacts("The Barrow Deeps", R)) do bd[r.label] = r end
    assert(bd.Entrance.v == false and bd.Map.text == "not in the game's data yet")
    local m = J.RaidMap("Onyxia's Lair", R, { C_AddOns = { IsAddOnLoaded = function(n) return n == "OpenMap" end } })
    assert(m and #m.pins == 1 and m.pins[1].boss == "Onyxia" and m.pins[1].x == 0.6724)
    assert(m.art and m.art.cols == 4 and m.art.tiles[1] == "Interface\\AddOns\\OpenMap\\Media\\Textures\\Forever\\MapTile\\448070")
    assert(J.RaidMap("Onyxia's Lair", R, { C_AddOns = { IsAddOnLoaded = function() return false end } }).art == nil, "no OpenMap: no borrowed tiles")
    assert(J.RaidMap("The Barrow Deeps", R) == nil)
end

-- floor depth (owner: Stratholme showed one floor): every floor, pins per floor, the player's floor from the client, route steps vs the quest log
function T.test_dungeon_floors_follow_player_and_quest_steps()
    local ns = setup()
    local J = ns.Journal
    local F = { ["Stratholme"] = { f = { { n = "Crusader's Square", u = 317, t = { 448322, 448326 } }, { n = "The Gauntlet", u = 318, t = { 448334 } } },
        p = { { "Timmy the Cruel", 1, 0.5, 0.18 }, { "Baroness Anastari", 2, 0.75, 0.47 } },
        r = { { n = "Full (with quests)", k = "quests", s = { { k = "enter", f = 1, t = "Enter the dungeon" }, { k = "floor", f = 2, t = "Change floor: go to The Gauntlet" },
            { k = "boss", f = 2, x = 0.75, y = 0.47, t = "Baroness Anastari", h = "head east (unverified, check in game)" }, { k = "quest", f = 2, x = 0.75, y = 0.47, t = "Quest: Dead Man's Plea (x)", q = 8945 } } } } } }
    local om = { C_AddOns = { IsAddOnLoaded = function(n) return n == "OpenMap" end } }
    local m = J.DungeonMap("Stratholme", F, om)
    assert(m and #m.floors == 2 and m.floors[2].name == "The Gauntlet" and m.floors[2].uiMap == 318)
    assert(m.floors[1].art.tiles[2] == "Interface\\AddOns\\OpenMap\\Media\\Textures\\Forever\\MapTile\\448326")
    assert(m.routes[1].steps[3].hint == "head east (unverified, check in game)", "our hint rides on the step")
    assert(#J.FloorPins(m, 2) == 1 and J.FloorPins(m, 2)[1].boss == "Baroness Anastari")
    assert(J.DungeonMap("Stratholme", F, {}).floors[1].art == nil, "no OpenMap: no borrowed tiles")
    -- the player's floor: the client's uiMap first, the subzone name second, nothing outside
    local api = { C_Map = { GetBestMapForUnit = function() return 318 end }, IsInInstance = function() return true, "party" end }
    assert(J.FloorFor(m, api) == 2)
    api = { C_Map = { GetBestMapForUnit = function() return 1423 end }, GetSubZoneText = function() return "The Gauntlet" end, IsInInstance = function() return true, "party" end }
    assert(J.FloorFor(m, api) == 2)
    assert(J.FloorFor(m, { IsInInstance = function() return false end }) == nil)
    -- the shown floor: your pick wins until you change to another known floor; an unknown subzone changes nothing; leaving forgets
    local st = {}
    assert(J.PickFloor(st, "Stratholme", 2, true) == 2, "follows you in")
    assert(select(2, J.PickFloor(st, "Stratholme", nil, true)) == 2, "an unknown subzone keeps where you are for the (you) label")
    st.Stratholme.pick = 1
    assert(J.PickFloor(st, "Stratholme", 2, true) == 1, "your pick wins on the same floor")
    assert(J.PickFloor(st, "Stratholme", nil, true) == 1, "an unknown subzone keeps the pick")
    st.Stratholme.pick = nil
    assert(J.PickFloor(st, "Stratholme", nil, true) == 2, "an unknown subzone keeps the last known floor")
    st.Stratholme.pick = 2
    assert(J.PickFloor(st, "Stratholme", 1, true) == 1, "you moved to another floor: follow you")
    st.Stratholme.pick = 2
    assert(J.PickFloor(st, "Stratholme", nil, false) == 1, "left the instance: pick and floor forgotten")
    -- one map id for several levels (Sunken Temple): nothing to detect, so the entry level is the default, in and out
    local st2 = {}
    assert(J.PickFloor(st2, "Sunken Temple", nil, true, 3) == 3, "opens on the level you enter on")
    assert(J.PickFloor(st2, "Sunken Temple", nil, false, 3) == 3)
    st2["Sunken Temple"].pick = 5
    assert(J.PickFloor(st2, "Sunken Temple", nil, true, 3) == 5, "your pick wins")
    st.Stratholme.pick = 2
    assert(J.PickFloor(st, "Stratholme", nil, false) == 2, "outside, browsing floors keeps the pick")
    -- quest steps: done ones drop out, ones in the log are marked
    local st = m.routes[1].steps[4]
    assert(J.StepState(st, { C_QuestLog = { IsQuestFlaggedCompleted = function(id) return id == 8945 end } }) == "done")
    assert(J.StepState(st, { C_QuestLog = { IsOnQuest = function(id) return id == 8945 end, IsQuestFlaggedCompleted = function() return false end } }) == "active")
    assert(J.StepState(m.routes[1].steps[2], {}) == nil)
    -- the probe: what the client gives inside, for the owner to check (no Z in instances is the expected answer)
    local p = J.FloorProbe({ GetInstanceInfo = function() return "Stratholme", "party", 1, "Normal", 5, 0, false, 329 end, UnitPosition = function() return nil end,
        C_Map = { GetBestMapForUnit = function() return 318 end, GetPlayerMapPosition = function() return nil end }, GetSubZoneText = function() return "The Gauntlet" end })
    assert(p.instance == "Stratholme" and p.instanceMap == 329 and p.uiMap == 318 and p.z == nil and p.subzone == "The Gauntlet")
end

---------------------------------------------------------------- F025 quest-starter tooltip line
local function block(ns, id, full) -- the tooltip's text lines (Tooltip.lua providers), header dropped
    local out = {}
    for _, l in ipairs(ns.Tooltip.Lines(id, full ~= false, full == false and 3 or nil)) do if not plain(l[1]):find("^TorporSim$") then out[#out + 1] = plain(l[1]):gsub("^TS ", "") end end
    return out
end
function T.test_tooltip_starts_a_quest_line_with_done_state()
    local d = { meta = { build = "x" }, qg = { q = { [123] = { n = "The Collector", l = 20, m = 15 } }, st = { [1307] = { q = 123 }, [1308] = { q = 123, u = 1 } } } }
    local ns = setup(d)
    local lines = block(ns, 1307)
    assert(has(lines, "^Starts a quest: The Collector$"), table.concat(lines, " / "))
    assert(has(block(ns, 1308), "Starts a quest: The Collector %(unconfirmed%)"))
    ns = setup(d, { [123] = true })
    assert(has(block(ns, 1307), "Starts a quest: The Collector %(done%)"))
    ns = setup(d, {}, { [123] = true })
    assert(has(block(ns, 1307), "Starts a quest: The Collector %(in your quest log%)"))
    assert(not has(block(setup(d), 9999), "Starts a quest"), "no quest, no line")
    assert(has(block(ns, 1307, false), "Starts a quest: The Collector"), "kept in the compact budget")
end

---------------------------------------------------------------- F023 Where next on the levelling route
local LR = { n = "Ding - Leveling", lic = "GPL-3.0", credit = "Ding by moust4ki", r = {
    { id = "h", n = "Human start", lo = 1, hi = 13, races = { "Human" }, s = { "x" } },
    { id = "d", n = "Dwarf and Gnome start", lo = 1, hi = 13, races = { "Dwarf", "Gnome" }, next = "w", s = { "x" } },
    { id = "w", n = "Westfall", lo = 13, hi = 15, next = "l", hub = "Westfall: Sentinel Hill, the hub in the middle", s = {
        "Fly: Sentinel Hill", { t = "Accept: The Killing Fields (Farmer Saldean)", q = 9 }, { t = "Tip: Blink past", w = "Mage" },
        { t = "Train: Your class skills (Trainer)", w = "Warrior/Shaman" }, { t = "Do: The Killing Fields", q = 9 }, { t = "Turn in: The Killing Fields (Farmer Saldean)", q = 9 },
        { t = "Accept: Riverpaw Gnoll Bounty (Deputy Rainer)", q = 11 }, "Do: Kill gnolls" } },
    { id = "l", n = "Loch Modan", lo = 18, hi = 19, s = { "x" } } } }
function T.test_route_pick_by_level_and_race()
    local ns = setup()
    local W = ns.Where
    assert(W.RoutePick(LR.r, 5, "Dwarf").id == "d")
    assert(W.RoutePick(LR.r, 5, "NightElf").id == "w", "no start for that race: the next one up")
    assert(W.RoutePick(LR.r, 13, "Dwarf").id == "w", "starting there beats ending there")
    assert(W.RoutePick(LR.r, 16, "Dwarf").id == "l", "between routes: the next one up")
    assert(W.RoutePick(LR.r, 40, "Dwarf").id == "l", "above them all: the last one below")
end
function T.test_route_next_three_steps_after_the_last_done_quest_step_for_your_class()
    local ns = setup()
    local W = ns.Where
    local r = LR.r[3]
    local none = W.RouteNext(r, function() return "todo" end, "SHAMAN", "Dwarf", 3)
    assert(none.steps[1].t == "Fly: Sentinel Hill" and #none.steps == 3)
    assert(none.steps[3].t:find("^Train"), "the shaman's step is in, the mage's tip is not")
    local acc = W.RouteNext(r, function(q) return q == 9 and "log" or "todo" end, "SHAMAN", "Dwarf", 3)
    assert(acc.steps[1].t:find("^Train") and acc.steps[2].t:find("^Do: The Killing"), acc.steps[1].t)
    local done = W.RouteNext(r, function(q) return q == 9 and "done" or "todo" end, "MAGE", "Human", 3)
    assert(done.steps[1].t:find("^Accept: Riverpaw") and #done.steps == 2 and done.left == 2)
end
function T.test_route_step_condition_space_means_and()
    local ns = setup()
    local W = ns.Where
    local r = { s = { { t = "Train: Imp", w = "Warlock Gnome" }, { t = "Tip: Blink", w = "Mage Human/Mage Gnome" }, "Go: on" } }
    local gw = W.RouteNext(r, function() return "todo" end, "WARLOCK", "Gnome", 5)
    assert(gw.steps[1].t == "Train: Imp" and #gw.steps == 2, "a Gnome Warlock's own step: " .. #gw.steps)
    local hw = W.RouteNext(r, function() return "todo" end, "WARLOCK", "Human", 5)
    assert(#hw.steps == 1, "a Human Warlock gets neither")
    local gm = W.RouteNext(r, function() return "todo" end, "MAGE", "Gnome", 5)
    assert(gm.steps[1].t == "Tip: Blink" and #gm.steps == 2)
end
function T.test_level_route_card_hub_why_and_arrow_pins()
    local ns = setup()
    local W = ns.Where
    local c = W.LevelRoute(LR, 14, "Dwarf", "WARRIOR", function() return "todo" end, 3)
    assert(c.route.id == "w" and c.hub:find("Sentinel Hill") and c.why:find("right at your level") and c.nextName == "Loch Modan")
    assert(c.credit == "Ding by moust4ki (GPL-3.0)")
    local qg = { q = { [9] = { n = "The Killing Fields", s = "n1" } }, who = { n1 = { "Farmer Saldean", "Westfall", 56, 31 } } }
    local pins = W.RoutePins(c, qg)
    assert(#pins == 1 and pins[1].zone == "Westfall" and pins[1].q == 9 and pins[1].kind == "pickup", #pins)
    assert(W.LevelRoute(nil, 14) == nil)
    assert(W.Order(14)[1] == "route" and W.Order(60)[1] == "attune")
end

function T.test_levelling_route_page_reads_the_pack_with_quest_names()
    local d = { meta = {}, lroute = LR, qg = { q = { [11] = { n = "Riverpaw Gnoll Bounty" } } }, route = { { id = "old", n = "Old", lo = 1, hi = 60, s = { "Old step" } } } }
    local ns = setup(d, { [9] = true })
    local m = ns.GD.LevelModel(d, 14, "Dwarf", "WARRIOR")
    assert(m.head:find("^Westfall %(lvl 13%-15%), step 6 of 7"), m.head)
    assert(m.rows[1].name:find("Sentinel Hill") and m.rows[2].fn, "hub, then the Arrow row")
    assert(m.rows[3].name == "Riverpaw Gnoll Bounty (Deputy Rainer)" and m.rows[3].sub == "Accept", m.rows[3].sub)
    local old = ns.GD.LevelModel({ meta = {}, route = d.route }, 14, "Dwarf", "WARRIOR")
    assert(old.head:find("^Old"), "no levelling pack: the old route")
end

function T.test_quest_ids_show_as_names_from_the_guild_data()
    local ns = setup({ meta = {}, qg = { q = { [4] = { n = "The Finale" } } } })
    assert(ns.Journal.QuestLabel(4) == "The Finale" and ns.Journal.QuestLabel(5) == "quest 5")
    assert(ns.Journal.QuestName({ q = {} }, 4) == "The Finale", "the dungeon quest fallback uses it too")
end

-- every test leaves the shared globals as it found them (the suite runs in one process)
for k, f in pairs(T) do
    T[k] = function()
        local ok, e = pcall(f)
        _G.C_QuestLog, _G.C_AddOns, _G.TorporSimGuildData = nil, nil, nil
        if not ok then error(e, 0) end
    end
end
return T
