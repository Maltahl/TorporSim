-- Raid.lua party inspect cards (F198, spec naowh-group-inspect.md + naowh-gear-score.md s4): score, item level, enchanted x/11 and the
-- TorporSim version per member. Fakes: units, inspect, item info, clock, the group lane.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local st
local function link(id, ench) return string.format("|cffa335ee|Hitem:%d:%d::::::::60:::::|h[I%d]|h|r", id, ench or 0, id) end
local function setup(o)
    Mock.reset({ name = "Maltahl" })
    st = { clock = 100, combat = false, notified = {}, items = {}, gear = {}, sent = {}, inspectShown = false }
    for k, v in pairs(o or {}) do st[k] = v end
    local units = { party1 = { "Brannoc", "G-1" }, party2 = { "Glyn", "G-2" } }
    st.units = units
    _G.GetTime = function() return st.clock end
    _G.IsInRaid = function() return false end
    _G.IsInGroup = function() return true end
    _G.GetNumGroupMembers = function() return 3 end
    _G.UnitName = function(u) if u == "player" then return "Maltahl" end; return units[u] and units[u][1] end
    _G.UnitGUID = function(u) if u == "player" then return "G-0" end; return units[u] and units[u][2] end
    _G.UnitClass = function() return "Warrior", "WARRIOR" end
    _G.UnitLevel = function() return 60 end
    _G.UnitIsConnected = function() return true end
    _G.UnitIsUnit = function(a, b) return a == b end
    _G.CanInspect = function() return true end
    _G.CheckInteractDistance = function() return true end
    _G.InCombatLockdown = function() return st.combat end
    _G.NotifyInspect = function(u) st.notified[#st.notified + 1] = { u, st.clock } end
    _G.ClearInspectPlayer = function() end
    _G.InspectFrame = { IsShown = function() return st.inspectShown end }
    _G.GetInventoryItemLink = function(u, slot) return st.gear[u] and st.gear[u][slot] end
    _G.C_Item = {
        GetItemInfo = function(l) local id = tonumber(tostring(l):match("item:(%d+)")); local it = st.items[id] or {}
            return "I", l, it.q or 4, it.ilvl or 60, 60, "Armor", "Plate", 1, it.loc or "INVTYPE_CHEST" end,
        GetDetailedItemLevelInfo = function(l) local id = tonumber(tostring(l):match("item:(%d+)")); return (st.items[id] or {}).ilvl or 60 end,
    }
    _G.C_PaperDollInfo = nil
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return false end, RegisterAddonMessagePrefix = function() end,
        SendAddonMessage = function(_, text) st.sent[#st.sent + 1] = text; return 0 end }
    _G.C_AddOns = { GetAddOnMetadata = function() return "4.20.0" end }
    _G.C_Timer = { After = function() end }
    _G.CreateFrame = nil
    local ns = Mock.load("Json", "Export", "Raid", "RaidHelp", "Settings", "Tools")
    return ns.Raid, ns
end
-- a full set of epics at level L in every scored slot (two-hander optional)
local SLOTS = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }
local LOC = { [1] = "INVTYPE_HEAD", [2] = "INVTYPE_NECK", [3] = "INVTYPE_SHOULDER", [15] = "INVTYPE_CLOAK", [5] = "INVTYPE_CHEST", [9] = "INVTYPE_WRIST",
    [10] = "INVTYPE_HAND", [6] = "INVTYPE_WAIST", [7] = "INVTYPE_LEGS", [8] = "INVTYPE_FEET", [11] = "INVTYPE_FINGER", [12] = "INVTYPE_FINGER",
    [13] = "INVTYPE_TRINKET", [14] = "INVTYPE_TRINKET", [16] = "INVTYPE_WEAPON", [17] = "INVTYPE_SHIELD", [18] = "INVTYPE_RANGED" }
local function fullSet(unit, lvl, q, ench)
    st.gear[unit] = {}
    for _, s in ipairs(SLOTS) do
        local id = 1000 + s
        st.items[id] = { q = q or 4, ilvl = lvl, loc = LOC[s] }
        st.gear[unit][s] = link(id, ench and ench[s] or 0)
    end
end

function T.test_full_epic_set_scores_its_level()
    local R = setup()
    fullSet("party1", 40)
    local sc = R.Score("party1")
    assert(math.abs(sc - 40) < 0.01, sc)
end

function T.test_blue_below_epic_and_empty_chest_costs_more_than_ring()
    local R = setup()
    fullSet("party1", 60, 3)
    local blue = R.Score("party1")
    assert(blue < 60 and math.abs(blue - (0.82 * 60 - 2)) < 0.01, blue)
    fullSet("party1", 60); st.gear.party1[5] = nil
    local noChest = R.Score("party1")
    fullSet("party1", 60); st.gear.party1[11] = nil
    assert(noChest < R.Score("party1"))
end

function T.test_enchanted_count_ignores_unenchantable()
    local R = setup()
    fullSet("party1", 60, 4, { [1] = 1503, [5] = 1891, [16] = 1900, [2] = 99 })
    local have, of = R.Enchants("party1")
    assert(have == 3 and of == 11, have .. "/" .. of)
    st.items[1017].loc = "INVTYPE_HOLDABLE" -- a held off-hand cannot be enchanted
    have, of = R.Enchants("party1")
    assert(of == 10, of)
end

function T.test_one_inspect_at_a_time_gap()
    local R = setup()
    R.BoardOpen()
    assert(#st.notified == 1)
    R.BoardTick()
    assert(#st.notified == 1, "waits for the answer")
    fullSet(st.notified[1][1], 60)
    R.OnInspectReady(st.units[st.notified[1][1]][2])
    R.BoardTick()
    assert(#st.notified == 1, "gap between inspects")
    st.clock = st.clock + 1.6
    R.BoardTick()
    assert(#st.notified == 2)
end

function T.test_no_inspect_in_combat_or_over_the_users_inspect()
    local R = setup({ combat = true })
    R.BoardOpen()
    assert(#st.notified == 0)
    st.combat = false; st.inspectShown = true
    R.BoardTick()
    assert(#st.notified == 0, "yields to the player's own inspect window")
end

function T.test_foreign_inspect_ready_ignored()
    local R = setup()
    R.BoardOpen()
    R.OnInspectReady("G-99")
    assert(not R.Cards()[1].score and R.Cards()[1].state ~= "done")
end

function T.test_free_while_closed_and_stale_after_10min()
    local R = setup()
    R.BoardTick()
    assert(#st.notified == 0, "nothing while the board is closed")
    R.BoardOpen()
    local u = st.notified[1][1]
    fullSet(u, 60)
    R.OnInspectReady(st.units[u][2])
    st.clock = st.clock + 2; R.BoardTick()
    local u2 = st.notified[2][1]
    fullSet(u2, 60); R.OnInspectReady(st.units[u2][2])
    st.clock = st.clock + 2; R.BoardTick()
    assert(#st.notified == 2, "all fresh: walk stops")
    st.clock = st.clock + 301; R.BoardTick()
    assert(#st.notified == 2, "F063: kept 10 min, not 5")
    st.clock = st.clock + 300; R.BoardTick()
    assert(#st.notified == 3, "stale after 10 min")
end

-- spec: scan only while the view is open; closing the window or switching view stops the walk
function T.test_board_stops_when_view_hidden()
    local R = setup()
    local shown = true
    R.BoardShown = function() return shown end
    R.BoardOpen()
    assert(#st.notified == 1)
    shown = false
    st.clock = st.clock + 400
    R.BoardTick()
    assert(#st.notified == 1 and not R.BoardIsOpen(), "no inspect while the page is hidden")
end

function T.test_ts_users_inspected_last_and_version_hint()
    local R, ns = setup()
    ns.RaidHelp.Lane.handlers.V("Brannoc", "4.20.0")
    R.BoardOpen()
    assert(st.notified[1][1] == "party2", "members without TorporSim first: their gear is all we get")
    ns.RaidHelp.Lane.handlers.V("Glyn", "4.19.2")
    local cards = R.Cards()
    local by = {}
    for _, c in ipairs(cards) do by[c.name] = c end
    assert(by.Brannoc.version == "4.20.0" and not by.Brannoc.old)
    assert(by.Glyn.version == "4.19.2" and by.Glyn.old, "older: ask them to update")
end

function T.test_version_compare_numeric()
    local R = setup()
    assert(R.Older("0.5.22", "0.5.24") and not R.Older("4.20.0", "4.20.0-dev") and R.Older("4.9.9", "4.10.0"))
end

function T.test_board_asks_versions_and_answers_once_per_10s()
    local R, ns = setup()
    R.BoardOpen()
    assert(st.sent[1] and st.sent[1]:find("^V11%?"), tostring(st.sent[1]))
    ns.RaidHelp.Lane.handlers.V("Brannoc", "?")
    ns.RaidHelp.Lane.handlers.V("Glyn", "?")
    assert(#st.sent == 2 and st.sent[2] == "V114.20.0", tostring(st.sent[2]))
end

-- F063 (spec naowh-gear-score s5): kept 10 min, but a member's gear change (UNIT_INVENTORY_CHANGED) makes the read stale at once
function T.test_gear_change_makes_read_stale()
    local R = setup()
    R.BoardOpen()
    fullSet("party1", 60); R.OnInspectReady("G-1")
    st.clock = st.clock + 2; R.BoardTick()
    fullSet("party2", 60); R.OnInspectReady("G-2")
    st.clock = st.clock + 2; R.BoardTick()
    assert(#st.notified == 2, "both read")
    R.OnInventoryChanged("player"); R.OnInventoryChanged("target")
    st.clock = st.clock + 2; R.BoardTick()
    assert(#st.notified == 2, "own or non-group gear changes re-read nobody")
    R.OnInventoryChanged("party2")
    st.clock = st.clock + 2; R.BoardTick()
    assert(#st.notified == 2, "the inspect's own item load (seconds after the read) is not a gear change")
    st.clock = st.clock + 60
    R.OnInventoryChanged("party2")
    R.BoardTick()
    assert(#st.notified == 3 and st.notified[3][1] == "party2", "party2 re-read after its gear changed")
end

-- F063: the chip's colour grades the score against the character's level (item quality colours)
function T.test_grade_vs_level_colours()
    local R = setup()
    local function col(score, lvl) return select(2, R.Grade(score, lvl)) end
    assert(R.Grade(60, 60) == 1 and col(60, 60) == "ff8000", "full epics at your level: orange")
    assert(col(0.82 * 60 - 2, 60) == "0070dd", "dungeon blues at 60: blue")
    assert(col(0.70 * 30 - 5.2, 30) == "1eff00", "greens at 30: green")
    assert(col(0.19 * 60, 60) == "9d9d9d" and col(0.2 * 60, 60) == "ffffff" and col(0.95 * 60, 60) == "ff8000")
    -- low levels grade against full blues 5 levels ahead, not against their own tiny level
    local share = R.Grade(6, 5)
    assert(math.abs(share - 6 / (0.82 * 10 - 2)) < 1e-6, share)
    assert(R.Grade(nil, 60) == nil and R.Chip(nil, 60) == "Score -")
    assert(R.Chip(60, 60) == "Score |cffff800060.0|r", R.Chip(60, 60))
end

-- F063 + F300: John reads the cards (lowest grade first, non-guild members only by class) and can start the group inspect
function T.test_john_tools_read_cards_and_start_inspect()
    local R, ns = setup()
    ns.Comm = { InGuild = function(n) return n == "Glyn" end }
    R.BoardOpen()
    fullSet("party1", 60); R.OnInspectReady("G-1")
    st.clock = st.clock + 2; R.BoardTick()
    fullSet("party2", 60, 2); R.OnInspectReady("G-2")
    local res = ns.Tools.Call("raid.scores", {})
    assert(res.ok, tostring(res.err))
    local l = res.r
    assert(#l == 2 and l[1].w == "Glyn" and l[2].w == "Non-guild Warrior", l[1].w .. "/" .. tostring(l[2] and l[2].w))
    assert(l[1].p < l[2].p and l[2].s == 60 and l[2].p == 100, "lowest grade first")
    assert(#ns.Json.encode(l) <= ns.Tools.RESULT_MAX, "fits the strip")
    for _, x in pairs(ns.Tools.RunAll({ { name = "raid.scores" } })[1]) do assert(x ~= "too big") end
    -- the action opens the Group view and starts the walk; never in combat
    R.BoardClose()
    local opened
    ns.UI = { Open = function(k) opened = k end }
    st.combat = true
    assert(not ns.Tools.Call("raid.inspect_group", {}).ok and not R.BoardIsOpen(), "not in combat")
    st.combat = false
    assert(ns.Tools.Call("raid.inspect_group", {}).ok and opened == "raid" and R.BoardIsOpen())
end

return Mock.sandbox(T)
