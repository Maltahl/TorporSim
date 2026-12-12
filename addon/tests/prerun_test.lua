-- F410 pre-run quest checklist (Journal.Prerun + QuestGraph.Chain breadcrumbs): a dungeon's quests to pick up outside, with whole
-- prerequisite chains, breadcrumbs left out, class/exclusive gates, done and in-log quests left out, and Way points to each giver.
-- Invented rows in the guild data's shapes (tools/build-guild-addon.mjs questGraph).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function data()
    return { meta = { build = "x" }, qg = { credit = "Questie (QuestieDB)",
        who = { a = { "Old Bob", "Elwynn Forest", 40.1, 50.2 }, b = { "Scout Ann", "Westfall", 56.3, 47.5 } },
        q = {
            [1] = { n = "Chain Start", l = 10, m = 8, s = "a" },
            [2] = { n = "Chain Middle", l = 12, m = 10, pg = { 1 }, s = "b" },
            [3] = { n = "Go See Scout", l = 12, m = 10, b = 4 },
            [4] = { n = "Dungeon Quest", l = 20, m = 15, pg = { 2 }, ps = { 3 }, s = "b" },
            [5] = { n = "Mage Thing", l = 20, m = 15, c = 128 },
            [6] = { n = "Needs Mage Prereq", l = 20, m = 15, pg = { 5 } },
            [7] = { n = "Already Done", l = 20, m = 15 },
            [8] = { n = "In Log", l = 20, m = 15 },
            [11] = { n = "Shaman Way In", l = 18, m = 15, c = 64, s = "a" },
            [12] = { n = "One Of Quest", l = 20, m = 15, ps = { 999, 5, 11 }, s = "b" },
        } },
        inst = { { n = "Sample Keep", lv = "18-24", q = {
            { id = 4, n = "Dungeon Quest", npc = "Scout Ann", z = "Westfall", s = { "Scout Ann", "Westfall", 56.3, 47.5 } },
            { id = 6, n = "Needs Mage Prereq", npc = "Someone" },
            { id = 7, n = "Already Done", npc = "X" }, { id = 8, n = "In Log", npc = "Y" },
            { id = 9, n = "Inside Job", npc = "Prisoner (inside)" },
            { id = 10, n = "Not In Graph", npc = "Gil", z = "Westfall", s = { "Gil", "Westfall", 1, 2 } } } },
          { n = "One Of Keep", lv = "18-24", q = { { id = 12, n = "One Of Quest", npc = "Scout Ann" } } } } }
end
local function setup()
    Mock.reset()
    local d = data()
    _G.InCombatLockdown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.UnitClass = function() return "Shaman", "SHAMAN" end
    _G.TorporSimGuildData, _G.GetAddOnInfo = nil, nil
    _G.C_AddOns = { DoesAddOnExist = function() return true end, LoadAddOn = function() _G.TorporSimGuildData = d; return true end }
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return q == 7 end, GetLogIndexForQuestID = function(q) return q == 8 and 1 or nil end }
    _G.GetItemInfo = function() return nil end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "GuildData", "QuestGraph", "Journal", "Way")
    ns.Way.MapByName = function(z) return ({ ["Elwynn Forest"] = 1429, Westfall = 1436 })[z] end
    return ns, d
end
local function names(l, k) local t = {}; for _, x in ipairs(l) do t[#t + 1] = x[k or "n"] end; return table.concat(t, "|") end

function T.test_chain_leaves_out_a_breadcrumb_when_the_quest_can_be_picked_up_directly()
    local ns, d = setup()
    local c = ns.QuestGraph.Chain(d.qg.q, 4, function() return "todo" end, 20)
    assert(names(c.steps) == "Chain Start|Chain Middle|Dungeon Quest", names(c.steps))
end

function T.test_prerun_lists_whole_chains_first_and_leaves_out_done_log_inside_and_other_class()
    local ns, d = setup()
    local r = ns.Journal.Prerun(d.inst[1], 20)
    assert(names(r.steps) == "Chain Start|Chain Middle|Dungeon Quest|Not In Graph", names(r.steps))
    assert(r.steps[1].why == "needed for Dungeon Quest" and r.steps[3].why == nil, tostring(r.steps[1].why))
    assert(names(r.dropped) == "Needs Mage Prereq" and r.dropped[1].why:find("Mage Thing", 1, true) and r.dropped[1].why:find("class", 1, true), r.dropped[1] and r.dropped[1].why)
    assert(#r.points == 4 and r.points[1].map == 1429 and r.points[1].x == 40.1 and r.points[1].text:find("Chain Start", 1, true), "a Way point per giver, in order")
    assert(r.points[4].text:find("Not In Graph", 1, true), "a quest outside the graph keeps its own start")
end

-- a one-of group (QuestieDB preQuestSingle) whose first entry is a Horde quest (not in the Alliance graph) or another class's quest:
-- the checklist lists the alternative you can take instead of dropping the dungeon quest
function T.test_prerun_one_of_picks_an_alternative_you_can_take()
    local ns, d = setup()
    local r = ns.Journal.Prerun(d.inst[2], 20)
    assert(#r.dropped == 0, r.dropped[1] and r.dropped[1].why)
    assert(names(r.steps) == "Shaman Way In|One Of Quest", names(r.steps))
end

function T.test_prep_row_is_the_prerun_checklist()
    local ns, d = setup()
    local row
    for _, x in ipairs(ns.Journal.Prep(d.inst[1], 20)) do if x.chip == "quests" then row = x end end
    assert(row and row.name == "Pre-run checklist" and row.val == "4 to do" and row.prerun and #row.prerun.steps == 4, row and (row.name .. " / " .. tostring(row.val)))
end

-- F062 pick-up route: one stop per giver, only chain heads, nearest first from the player, inside/unknown giver left out
function T.test_pickup_route_is_nearest_first_and_merges_givers()
    local ns, d = setup()
    local r = ns.Journal.PickupRoute(d.inst[1], 20, nil, { map = 1436, x = 50, y = 50 })
    -- heads: Chain Start (Elwynn, Old Bob), Not In Graph (Westfall, Gil); Chain Middle/Dungeon Quest wait behind Chain Start
    assert(#r.stops == 2, #r.stops)
    assert(r.stops[1].giver == "Gil" and r.stops[2].giver == "Old Bob", r.stops[1].giver .. "," .. r.stops[2].giver)
    assert(#r.points == 2 and r.points[1].text:find("Gil", 1, true))
    local r2 = ns.Journal.PickupRoute(d.inst[1], 20, nil, { map = 1429, x = 40, y = 50 })
    assert(r2.stops[1].giver == "Old Bob", "same zone is nearer than another zone")
end

function T.test_pickup_route_merges_quests_of_one_npc()
    local ns, d = setup()
    d.inst[1].q[#d.inst[1].q + 1] = { id = 13, n = "Gil Two", npc = "Gil", s = { "Gil", "Westfall", 1, 2 } }
    local r = ns.Journal.PickupRoute(d.inst[1], 20, nil, { map = 1436, x = 1, y = 2 })
    local gil
    for _, s in ipairs(r.stops) do if s.giver == "Gil" then gil = s end end
    assert(gil and #gil.quests == 2, gil and #gil.quests)
    local n = 0
    for _, s in ipairs(r.stops) do if s.giver == "Gil" then n = n + 1 end end
    assert(n == 1, "one stop per giver")
end

function T.test_pickup_route_without_any_giver_is_empty()
    local ns, d = setup()
    local r = ns.Journal.PickupRoute({ n = "Empty", lv = "10", q = { { id = 9, n = "Inside Job", npc = "X (inside)" } } }, 20, nil, { map = 1, x = 1, y = 1 })
    assert(#r.stops == 0 and #r.points == 0)
end

function T.test_inside_quests_have_done_marks_and_a_door()
    local ns, d = setup()
    local inst = { n = "Sample Keep", lv = "18-24", ent = { 1436, 40, 40 }, q = {
        { id = 7, n = "Already Done", npc = "Prisoner (inside)" }, { id = 9, n = "Inside Job", npc = "Boss (inside)" }, { id = 10, n = "Out", npc = "Gil" } } }
    local r = ns.Journal.InsideQuests(inst)
    assert(r.total == 2 and r.done == 1 and r.list[1].done and not r.list[2].done, r.total .. "/" .. r.done)
    assert(r.door and r.door.map == 1436 and r.door.x == 40)
    local row
    for _, x in ipairs(ns.Journal.Prep(inst, 20)) do if x.chip == "inside" then row = x end end
    assert(row and row.val == "1/2 done" and row.fn, row and row.val)
end

function T.test_john_tools_route_inside_and_pins()
    local ns, d = setup()
    local Mk = Mock.load("Json", "Settings", "GuildData", "QuestGraph", "Journal", "Way", "Tools")
    Mk.Way.MapByName = function(z) return ({ ["Elwynn Forest"] = 1429, Westfall = 1436 })[z] end
    local set
    Mk.Way.Set = function(l) set = l; return true, #l end
    local T2 = Mk.Tools
    for _, n in ipairs({ "journal.route", "journal.inside", "journal.route_pin", "journal.door_pin" }) do assert(T2.reg[n], n) end
    local r = T2.reg["journal.route"].run({ dungeon = "Sample Keep" })
    assert(#r.stops == 2, #r.stops)
    local p = T2.reg["journal.route_pin"].run({ dungeon = "Sample Keep" })
    assert(p.pinned == 2 and set and #set == 2)
    local i = T2.reg["journal.inside"].run({ dungeon = "Sample Keep" })
    assert(i.total == 1 and i.done == 0, i.total)
    assert(not pcall(T2.reg["journal.route"].run, { dungeon = "Nowhere" }))
end

function T.test_pickup_route_skips_chain_behind_a_log_step_and_low_steps()
    local ns, d = setup()
    -- chain 1 -> 2 -> 4 with step 1 in the log: nothing of it can be picked up now
    local base = _G.C_QuestLog.GetLogIndexForQuestID
    _G.C_QuestLog.GetLogIndexForQuestID = function(q) if q == 1 then return 1 end return base(q) end
    local r = ns.Journal.PickupRoute(d.inst[1], 20, nil, { map = 1429, x = 1, y = 1 })
    for _, s in ipairs(r.stops) do assert(s.giver ~= "Scout Ann" and s.giver ~= "Old Bob", "chain behind a log step: " .. s.giver) end
    -- a step whose level is too low is not offered
    _G.C_QuestLog.GetLogIndexForQuestID = base
    local r2 = ns.Journal.PickupRoute(d.inst[1], 5, nil, { map = 1429, x = 1, y = 1 })
    for _, s in ipairs(r2.stops) do assert(s.giver ~= "Old Bob", "low level step") end
end

-- 4.20.2 bug B: with no `from` the route starts at the player (Way.PlayerPos -> map, x, y). Standing in a giver's zone (the owner in
-- Stormwind, Sunken Temple's first giver there) used to drop x/y ("a and b and f()" keeps one value) and the whole page came up empty.
function T.test_pickup_route_from_the_player_in_a_givers_zone()
    local ns, d = setup()
    ns.Way.PlayerPos = function() return 1436, 2, 3 end
    local ok, r = pcall(ns.Journal.PickupRoute, d.inst[1], 20, nil)
    assert(ok, tostring(r))
    assert(r.stops[1].giver == "Gil", r.stops[1].giver) -- Gil (Westfall 1, 2) is the nearest to (2, 3)
end

return T
