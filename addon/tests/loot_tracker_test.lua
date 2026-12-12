-- Loot roll tracker bars with party tallies (Rolls.lua, F045; spec loot-roll-tracker.md): a bar per START_LOOT_ROLL, paired with the
-- loot history drop by item key (identical items in start order), tallies recounted from the history (secret fields read "?"), the
-- winner into the run's ledger once, your Need rolls won/lost into the run (F223), dismissed drops not re-added, never a confirm answer.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local clock, drops, encs
local function link(id, suffix) return "|cff0070dd|Hitem:" .. id .. ":0:0:0:0:0:" .. (suffix or 0) .. ":0:60|h[i" .. id .. "]|h|r" end
local function setup()
    Mock.reset()
    clock = 100
    _G.GetTime = function() return clock end
    _G.time = function() return 5000 end
    _G.CreateFrame, _G.C_Timer, _G.hooksecurefunc, _G.InCombatLockdown = nil, nil, nil, nil
    drops, encs = {}, { [663] = { encounterName = "Lucifron", encounterID = 663 } }
    _G.C_LootHistory = { GetSortedInfoForDrop = function(e, k) return drops[e .. ":" .. k] end, GetInfoForEncounter = function(e) return encs[e] end }
    _G.Enum = { EncounterLootDropRollState = { NeedMainSpec = 0, NeedOffSpec = 1, Transmog = 2, Greed = 3, NoRoll = 4, Pass = 5 } }
    local links = {}
    _G.GetLootRollItemLink = function(id) return links[id] end
    _G.GetLootRollItemInfo = function() return nil, "x", 1, 3, false, true, true, false end
    _G.ConfirmLootRoll = function() error("never answers a confirm") end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("History", "Rolls")
    local run = { t0 = 10, start = 10, kills = {} }
    ns.Tracker = { Run = function() return run end }
    return ns, ns.Rolls, links, run
end
local function info(o)
    return { lootListKey = o.key or 1, itemHyperlink = o.link, playerRollState = o.mine or 4, winner = o.winner, allPassed = o.allPassed or false,
        rollInfos = o.rolls or {}, startTime = o.start or 99, duration = o.duration or 60000 }
end
local function roll(name, state, n, win, self) return { playerName = name, playerClass = "WARRIOR", state = state, roll = n, isWinner = win or false, isSelf = self or false } end

function T.test_start_roll_creates_bar()
    local ns, R, links = setup()
    links[7] = link(19019)
    R.OnEvent("START_LOOT_ROLL", 7, 60000)
    local b = R.bars[1]
    assert(b and b.rollID == 7 and b.endsAt == 160 and b.itemKey == "19019:0", b and b.itemKey)
end

function T.test_history_pairs_by_item_key_and_tallies_recount()
    local ns, R, links = setup()
    links[7] = link(19019)
    R.OnEvent("START_LOOT_ROLL", 7, 60000)
    drops["663:1"] = info({ link = link(19019), rolls = { roll("Aki", 0), roll("Bo", 1), roll("Cy", 3), roll("Di", 5), roll("Ed", 4) } })
    R.OnEvent("LOOT_HISTORY_UPDATE_DROP", 663, 1)
    local b = R.bars[1]
    assert(b.dropKey == "663:1")
    assert(b.tally.need == 2 and b.tally.greed == 1 and b.tally.pass == 1 and b.tally.waiting == 1)
    assert(R.TallyText(b.tally) == "2 need · 1 greed · 1 pass · 1 waiting", R.TallyText(b.tally))
    drops["663:1"].rollInfos[5].state = 3 -- recount, never increment
    R.OnEvent("LOOT_HISTORY_UPDATE_DROP", 663, 1)
    assert(b.tally.greed == 2 and b.tally.waiting == 0)
end

function T.test_two_identical_items_pair_in_order()
    local ns, R, links = setup()
    links[7], links[8] = link(19019), link(19019)
    R.OnEvent("START_LOOT_ROLL", 7, 60000); R.OnEvent("START_LOOT_ROLL", 8, 60000)
    drops["663:1"], drops["663:2"] = info({ key = 1, link = link(19019) }), info({ key = 2, link = link(19019) })
    R.OnEvent("LOOT_HISTORY_UPDATE_DROP", 663, 1); R.OnEvent("LOOT_HISTORY_UPDATE_DROP", 663, 2)
    assert(R.bars[1].dropKey == "663:1" and R.bars[2].dropKey == "663:2")
end

function T.test_secret_roll_field_shows_unknown()
    local ns, R, links = setup()
    links[7] = link(19019)
    R.OnEvent("START_LOOT_ROLL", 7, 60000)
    drops["663:1"] = info({ link = link(19019), rolls = { roll("Aki", 0, Mock.SECRET), roll(Mock.SECRET, 3), roll("Cy", Mock.SECRET) } })
    R.OnEvent("LOOT_HISTORY_UPDATE_DROP", 663, 1)
    local t = R.bars[1].tally
    assert(t.need == 1 and t.greed == 1 and t.unknown == 1, t.unknown)
    assert(t.rolls.Aki == "?")
    assert(R.TallyText(t):find("1 ?", 1, true), R.TallyText(t))
end

function T.test_winner_writes_ledger_once_and_counts_your_need()
    local ns, R, links, run = setup()
    links[7] = link(19019)
    R.OnEvent("START_LOOT_ROLL", 7, 60000)
    drops["663:1"] = info({ link = link(19019), mine = 0, winner = roll("Aki Bear", 0, 87, true), rolls = { roll("Aki Bear", 0, 87, true), roll("Torpor", 0, 12, false, true) } })
    R.OnEvent("LOOT_HISTORY_UPDATE_DROP", 663, 1)
    R.OnEvent("LOOT_HISTORY_UPDATE_DROP", 663, 1)
    local e = ns.History.Entries()[10]
    assert(#e.ledger == 1, #e.ledger)
    local l = e.ledger[1]
    assert(l.id == 19019 and l.boss == "Lucifron" and l.how == "roll" and l.winner == "Aki Bear" and l.roll == 87 and l.picks.need == 2, l.boss)
    assert(run.needLost == 1 and not run.needWon, "your Need lost, counted once")
    assert(R.bars[1].winner == "Aki Bear" and R.bars[1].doneAt == 100)
end

function T.test_all_passed_and_trash_drop_name()
    local ns, R, links = setup()
    drops["0:4"] = info({ key = 4, link = link(2000), allPassed = true })
    R.OnEvent("LOOT_HISTORY_UPDATE_DROP", 0, 4) -- decided before a bar (a reload): ledger only, no bar
    assert(#R.bars == 0)
    local l = ns.History.Entries()[10].ledger[1]
    assert(l.boss == "trash" and l.allPassed and l.winner == nil)
end

function T.test_dismissed_drop_not_readded_same_mark_new_mark_is_new_loot()
    local ns, R, links = setup()
    links[7] = link(19019)
    R.OnEvent("START_LOOT_ROLL", 7, 60000)
    drops["663:1"] = info({ link = link(19019) })
    R.OnEvent("LOOT_HISTORY_UPDATE_DROP", 663, 1)
    R.Dismiss(R.bars[1])
    R.OnEvent("LOOT_HISTORY_UPDATE_DROP", 663, 1)
    assert(#R.Live() == 0, "dismissed stays away")
    links[9] = link(4444)
    R.OnEvent("START_LOOT_ROLL", 9, 60000)
    drops["663:1"] = info({ link = link(4444), start = 150 }) -- the key reused for other loot
    R.OnEvent("LOOT_HISTORY_UPDATE_DROP", 663, 1)
    assert(#R.Live() == 1 and R.Live()[1].dropKey == "663:1")
end

function T.test_duration_ms_vs_s()
    local ns, R = setup()
    assert(R.DurSecs(60000) == 60 and R.DurSecs(60) == 60)
end

function T.test_never_answers_confirm()
    local ns, R = setup()
    R.OnEvent("CONFIRM_LOOT_ROLL", 7, 1)
end

function T.test_bar_fades_5s_after_winner_and_lines()
    local ns, R, links = setup()
    links[7] = link(19019)
    R.OnEvent("START_LOOT_ROLL", 7, 60000)
    drops["663:1"] = info({ link = link(19019), winner = roll("Aki", 3, 50, true), rolls = { roll("Aki", 3, 50, true) } })
    R.OnEvent("LOOT_HISTORY_UPDATE_DROP", 663, 1)
    local l = R.BarLines()
    assert(#l == 1 and l[1].text:find("Aki", 1, true) and l[1].text:find("50", 1, true), l[1] and l[1].text)
    clock = 106
    assert(#R.Live() == 0, "faded 5 s after the winner")
end

-- review r1: Lua 5.1 gmatch yields an empty match after each field, so the suffix (7th field) was read from the wrong place
function T.test_item_key_reads_the_suffix_field()
    local _, R = setup()
    assert(R.ItemKey(link(42, 1199)) == "42:1199", R.ItemKey(link(42, 1199)))
    assert(R.ItemKey("|Hitem:42::::::777:0|h") == "42:777", R.ItemKey("|Hitem:42::::::777:0|h"))
    assert(R.ItemKey(link(42)) == "42:0")
end

-- review r1: Forever has no global GetItemInfo (C_Item only): the trash filter read no quality and logged common trash drops
function T.test_common_trash_drop_skipped_through_c_item()
    local ns, R = setup()
    _G.GetItemInfo = nil
    _G.C_Item = { GetItemInfo = function() return "Rag", link(2001), 1 end }
    drops["0:5"] = info({ key = 5, link = link(2001), allPassed = true })
    R.OnEvent("LOOT_HISTORY_UPDATE_DROP", 0, 5)
    local e = ns.History.Entries()[10]
    _G.C_Item = nil
    assert(not (e and e.ledger and e.ledger[1]), "a common trash drop stays out of the ledger")
end

return T
