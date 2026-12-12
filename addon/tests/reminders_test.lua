-- Reminders.lua (4.20): the daily Undermine coin (Tarnished Undermine Real, item 226404) per boss and character, and the boss quest-item
-- reminders (starters you lack, objective items you still need). Clean room: built from the behaviour spec only.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local clock, reset, coins, bag, done, log, complete, printed, faction, tipLines
local function setup(o)
    o = o or {}
    Mock.reset()
    clock, reset, coins, bag, done, log, complete, printed, faction, tipLines = 1000000, o.reset, 0, {}, {}, {}, {}, {}, o.faction or "Alliance", nil
    _G.GetServerTime = function() return clock end
    _G.time = function() return clock end
    _G.GetTime = function() return clock end
    _G.C_DateAndTime = { GetSecondsUntilDailyReset = function() return reset end }
    _G.GetQuestResetTime = nil
    _G.GetItemCount = function(id) if id == 226404 then return coins end return bag[id] or 0 end
    _G.C_CurrencyInfo = nil
    _G.UnitFactionGroup = function() return faction end
    _G.UnitLevel = function() return o.level or 60 end
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return done[q] or false end, GetLogIndexForQuestID = function(q) return log[q] and 1 or nil end,
        IsComplete = function(q) return complete[q] or false end }
    _G.C_TooltipInfo = { GetItemByID = function(id) return tipLines and tipLines[id] and { lines = tipLines[id] } or nil end }
    _G.ITEM_UNIQUE = "Unique"
    _G.UnitGUID = function(u) return o.guid and o.guid[u] or nil end
    _G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) printed[#printed + 1] = m end }
    _G.CreateFrame, _G.C_Timer, _G.GetItemInfo, _G.UnitName = nil, nil, nil, function() return "Boss" end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("ReminderData", "Reminders")
    ns.ReminderData = { coin = { [1853] = 1, [253201] = 2 },
        drops = { [10184] = { { 18422, 7490, "s", "H", 60, "Head of Onyxia", "Victory for the Horde" }, { 18423, 7495, "s", "A", 60, "Head of Onyxia", "Victory for the Alliance" } },
            [639] = { { 2874, 373, "s", "A", 16, "An Unsent Letter", "The Unsent Letter" }, { 3637, 166, "o", "A", 14, "Head of VanCleef", "The Defias Brotherhood" } } } }
    return ns, ns.Reminders
end
local function guid(npc) return "Creature-0-1-2-3-" .. npc .. "-0000ABCD" end
local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

function T.test_day_start_from_client_reset_else_utc_midnight()
    local _, R = setup({ reset = 3600 })
    assert(R.DayStart() == clock + 3600 - 86400, R.DayStart())
    reset = 0 -- not known yet right after login: midnight UTC
    assert(R.DayStart() == clock - clock % 86400)
    reset = 90000 -- out of range: midnight UTC too
    assert(R.DayStart() == clock - clock % 86400)
end

function T.test_coin_line_not_looted_then_looted_after_a_credited_rise()
    local ns, R = setup({ reset = 7200 })
    assert(R.CoinLine(12345) == nil, "not a coin boss: no line")
    assert(plain(R.CoinLine(1853)) == "Undermine coin: not looted today", R.CoinLine(1853))
    assert(plain(R.CoinLine(253201)):find("not looted today", 1, true) and plain(R.CoinLine(253201)):find("probably", 1, true))
    R.OnBag() -- baseline: coins already owned are no gain
    ns.Tracker = { Run = function() return { t0 = clock - 100, kills = { [1853] = 60 } } end }
    coins = 1; R.OnBag()
    assert(plain(R.CoinLine(1853)) == "Undermine coin: looted today", R.CoinLine(1853))
    assert(R.Looted(1853) and not R.Looted(253201))
end

function T.test_coin_credit_prefers_the_loot_window_source_then_a_kill_within_5_minutes()
    local ns, R = setup({ reset = 7200 })
    R.OnBag()
    ns.Tracker = { Run = function() return { t0 = clock - 1000, kills = { [1853] = 10 } } end } -- killed 990 s ago: too old
    coins = 1; R.OnBag()
    assert(not R.Looted(1853), "a kill older than 5 minutes is not credited")
    R.SawLoot(253201) -- the loot window showed the coin from this corpse
    coins = 2; R.OnBag()
    assert(R.Looted(253201))
    assert(_G.TorporSimDB.coinBosses[253201] == 1, "learned: this boss gives it (sure from now on)")
    assert(plain(R.CoinLine(253201)) == "Undermine coin: looted today")
end

-- review r1: a coin gain without a loot-window source only goes to a recent kill that is a coin boss, and never teaches the account
function T.test_coin_fallback_credits_only_coin_bosses_and_learns_only_from_the_loot_window()
    local ns, R = setup({ reset = 7200 })
    R.OnBag()
    ns.Tracker = { Run = function() return { t0 = clock - 100, kills = { [4444] = 90, [1853] = 10 } } end }
    coins = 1; R.OnBag()
    assert(R.Kind(4444) == nil and not R.Looted(4444), "a non-coin boss never becomes one")
    assert(R.Looted(1853), "the coin boss killed within 5 minutes gets it")
    assert(_G.TorporSimDB.coinBosses == nil or _G.TorporSimDB.coinBosses[1853] == nil, "the kill path does not teach the account")
end

-- review r1 nit: targeting says the quest items in chat; the coin stays in the tooltip and the dungeon views
function T.test_target_chat_has_no_coin_line()
    local _, R = setup({ reset = 7200, guid = { target = guid(1853) } })
    R.OnTarget("target")
    assert(#printed == 0, printed[1])
end

function T.test_coin_resets_at_the_daily_reset_and_is_per_character()
    local ns, R = setup({ reset = 100 })
    R.OnBag(); R.SawLoot(1853); coins = 1; R.OnBag()
    assert(R.Looted(1853))
    clock = clock + 200; reset = 86300 -- past the reset
    assert(not R.Looted(1853), "a new day")
    assert(type(_G.TorporSimCharDB.coin) == "table", "kept per character")
    _G.TorporSimCharDB = {} -- another character
    clock = clock - 200; reset = 100
    assert(not R.Looted(1853))
end

function T.test_coin_spent_or_mail_without_source_credits_nobody()
    local _, R = setup({ reset = 7200 })
    coins = 5; R.OnBag()
    coins = 3; R.OnBag() -- spent at the vendor
    coins = 4; R.OnBag() -- mail: no loot window, no recent kill
    assert(not R.Looted(1853) and not R.Looted(253201))
end

function T.test_quest_reminders_starter_by_side_level_and_have()
    local _, R = setup()
    local m = R.Missing(10184)
    assert(#m == 1 and m[1].item == 18423 and m[1].kind == "s", "Alliance: only the Alliance head")
    bag[18423] = 1
    assert(#R.Missing(10184) == 0, "already in the bags")
    bag[18423] = nil; done[7495] = true
    assert(#R.Missing(10184) == 0, "quest done")
    done[7495] = nil; log[7495] = true
    assert(#R.Missing(10184) == 0, "quest in the log")
end

function T.test_quest_reminders_objective_only_while_the_quest_needs_it()
    local _, R = setup()
    done[373] = true -- the letter's quest is done; VanCleef's head: only with The Defias Brotherhood in the log
    assert(#R.Missing(639) == 0)
    log[166] = true
    local m = R.Missing(639)
    assert(#m == 1 and m[1].item == 3637 and m[1].kind == "o")
    complete[166] = true
    assert(#R.Missing(639) == 0, "objectives done")
    complete[166] = false; tipLines = { [3637] = { { leftText = "Quest Item" } } }
    assert(#R.Missing(639) == 0, "the client says the item is not unique: no reminder")
    tipLines = { [3637] = { { leftText = "Unique" } } }
    assert(#R.Missing(639) == 1, "unique: reminder")
end

function T.test_target_says_it_once_per_boss_and_tooltip_gets_the_lines()
    local _, R = setup({ reset = 7200, guid = { target = guid(639), mouseover = guid(639) } })
    R.OnTarget("target")
    assert(#printed >= 1 and plain(printed[1]):find("An Unsent Letter", 1, true), printed[1])
    local n = #printed
    R.OnTarget("target")
    assert(#printed == n, "once per boss per session")
    local lines = R.UnitLines("mouseover")
    assert(#lines >= 1 and plain(lines[1]):find("An Unsent Letter", 1, true))
    local _, R2 = setup({ reset = 7200, guid = { mouseover = guid(1853) } })
    assert(plain(R2.UnitLines("mouseover")[1]) == "Undermine coin: not looted today")
end

function T.test_entering_an_instance_lists_its_bosses_once()
    local ns, R = setup({ reset = 7200 })
    ns.Instances = { [1581] = { "The Deadmines", { { 639, "Edwin VanCleef", {} } } }, [2057] = { "Scholomance", { { 1853, "Darkmaster Gandling", {} } } } }
    R.OnEnter(1581)
    assert(#printed == 1 and plain(printed[1]):find("Edwin VanCleef", 1, true) and plain(printed[1]):find("An Unsent Letter", 1, true), printed[1])
    R.OnEnter(1581)
    assert(#printed == 1, "once per visit")
    R.OnEnter(2057)
    assert(plain(printed[2]):find("Undermine coin", 1, true) and plain(printed[2]):find("1 of 1", 1, true), printed[2])
end

function T.test_boss_tag_for_the_dungeon_views()
    local ns, R = setup({ reset = 7200 })
    assert(R.CoinTag(1853) ~= "" and plain(R.CoinTag(1853)):find("not looted", 1, true))
    assert(R.CoinTag(4) == "")
    ns.Instances = { [1] = { "A", { { 11, "Same", {} } } }, [2] = { "B", { { 22, "Same", {} } } } }
    assert(R.NpcByName("Same", "B") == 22 and R.NpcByName("Same", "A") == 11 and R.NpcByName("Nobody") == nil)
end

return T
