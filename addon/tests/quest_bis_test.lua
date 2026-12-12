-- F250 (naowh-bis-deltas H, blackthornes-equipment E29): a quest row shows the missing BiS pick it leads to ("+6% Head").
-- Journal.QuestUpgrade(q) is a pure model over Level (item table with "Quest: name (lvl N)" source text, gain) and BiS (missing picks).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function setup(o)
    o = o or {}
    Mock.reset({ level = 16 })
    _G.TorporSimGuildData = nil
    _G.C_AddOns = { DoesAddOnExist = function() return true end, LoadAddOn = function() return true end }
    _G.UnitLevel = function() return 16 end
    _G.UnitClass = function() return "Shaman", "SHAMAN" end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function() return false end, GetLogIndexForQuestID = function() return nil end }
    local ns = Mock.load("Json", "Settings", "GuildData", "Journal")
    local DB = o.db or {
        [10] = { id = 10, slot = "head", lvl = 12, src = "Quest: Gem of Light (lvl 12)" },
        [11] = { id = 11, slot = "hands", lvl = 12, src = "Quest: Gem of Light (lvl 12) +1 more" },
        [12] = { id = 12, slot = "waist", lvl = 12, src = "Quest: Plain Belt (lvl 12)" },
        [13] = { id = 13, slot = "head", lvl = 12, src = "Vendor: Bob (Ironforge)" } }
    ns.Level = { DB = function() return DB end, SlotName = function(inv) return ({ [1] = "Head", [10] = "Hands" })[inv] or "?" end,
        UpgradeInfo = function(id) local g = (o.gain or {})[id]; if g then return g.g, g.pct, g.inv end end }
    ns.BiS = { Missing = function() return o.missing or { [10] = 1, [11] = 10 } end }
    return ns, ns.Journal
end

function T.test_quest_shows_missing_bis_upgrade()
    local _, J = setup({ gain = { [10] = { g = 5, pct = 6.2, inv = 1 }, [11] = { g = 1, pct = 2, inv = 10 } } })
    local u = J.QuestUpgrade({ id = 1, n = "Gem of Light" })
    assert(u and u.id == 10 and u.pct == 6 and u.text == "+6% Head", u and u.text or "nil")
end
function T.test_not_missing_or_not_a_quest_item_gives_nothing()
    local _, J = setup({ gain = { [12] = { g = 5, pct = 6, inv = 6 } } })
    assert(J.QuestUpgrade({ id = 2, n = "Plain Belt" }) == nil, "item 12 is not a BiS pick")
    assert(J.QuestUpgrade({ id = 3, n = "Nothing" }) == nil)
    assert(J.QuestUpgrade({ id = 4 }) == nil, "no name")
end
function T.test_bis_pick_without_gain_still_marked()
    local _, J = setup({ gain = {} })
    local u = J.QuestUpgrade({ id = 1, n = "Gem of Light" })
    assert(u and u.text == "BiS pick", u and u.text or "nil")
end
function T.test_best_pct_wins_and_all_quests_list()
    local _, J = setup({ gain = { [10] = { g = 1, pct = 2, inv = 1 }, [11] = { g = 5, pct = 7, inv = 10 } } })
    assert(J.QuestUpgrade({ id = 1, n = "Gem of Light" }).id == 11)
    local d = { inst = { { n = "A", q = { { id = 1, n = "Gem of Light" }, { id = 2, n = "Plain Belt" } } } } }
    local l = J.BisQuests(d)
    assert(#l == 1 and l[1].q == "Gem of Light" and l[1].inst == "A" and l[1].text == "+7% Hands", #l)
end
-- review r1: BiS.Missing() is computed once per BisQuests call, and QuestUpgrade takes it as a second argument
function T.test_missing_computed_once()
    local ns, J = setup({ gain = {} })
    local n = 0
    ns.BiS.Missing = function() n = n + 1; return { [10] = 1, [12] = 1 } end
    local d = { inst = { { n = "A", q = { { id = 1, n = "Gem of Light" }, { id = 2, n = "Plain Belt" } } } } }
    assert(#J.BisQuests(d) == 2)
    assert(n == 1, "Missing called " .. n .. "x")
    n = 0
    assert(J.QuestUpgrade({ id = 1, n = "Gem of Light" }, { [11] = 1 }).id == 11 and n == 0, "passed-in missing set is used")
end
return T
