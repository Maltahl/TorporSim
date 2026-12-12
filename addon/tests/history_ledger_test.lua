-- F047: the loot & disenchant ledger on a run (History.lua): cap 40 per run, a disenchant roll won is its own record, a chat fallback
-- never doubles what the loot history wrote, the summary the run's detail and John read, a privacy-safe export (guild names only),
-- and John's read tools (loot.ledger, loot.ledger_item).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function link(id) return "|cff0070dd|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[i" .. id .. "]|h|r" end
local function setup(extra)
    Mock.reset()
    _G.time = function() return 5000 end
    _G.CreateFrame, _G.C_Timer, _G.hooksecurefunc, _G.InCombatLockdown = nil, nil, nil, nil
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.UnitName = function() return "Me" end
    local ns = Mock.load("History", "Tools")
    local run = { t0 = 10, start = 10, kills = {} }
    ns.Tracker = { Run = function() return run end }
    return ns, ns.History
end

function T.test_ledger_cap_40_and_dedupe()
    local ns, H = setup()
    local e = H.Live()
    for i = 1, 45 do H.LedgerAdd(e, { id = 1000 + i, link = link(1000 + i), boss = "Lucifron", how = "roll", winner = "Aki", roll = i, at = 5000 + i * 100 }) end
    assert(#e.ledger == 40, #e.ledger)
    assert(not H.LedgerAdd(e, { id = 1001, how = "roll", winner = "Aki", at = 5100 }), "same item, winner, time: no second record")
    assert(not H.LedgerAdd(e, { how = "roll" }), "no item id: refused")
end

function T.test_chat_disenchant_win_is_a_ledger_record_once()
    local ns, H = setup()
    local l = link(2001)
    H.OnEvent("CHAT_MSG_LOOT", "Disenchant Roll - 77 for " .. l .. " by Aki")
    H.OnEvent("CHAT_MSG_LOOT", "Aki won: " .. l)
    local e = H.Live()
    assert(#e.ledger == 1, #e.ledger)
    local r = e.ledger[1]
    assert(r.how == "de" and r.winner == "Aki" and r.roll == 77 and r.id == 2001, r.how)
    -- the loot history already wrote the same drop: the chat line adds nothing
    H.LedgerAdd(e, { id = 3001, link = link(3001), how = "roll", winner = "Bo", roll = 50, at = 5000 })
    H.OnEvent("CHAT_MSG_LOOT", "Need Roll - 50 for " .. link(3001) .. " by Bo")
    H.OnEvent("CHAT_MSG_LOOT", "Bo won: " .. link(3001))
    assert(#e.ledger == 2, #e.ledger)
end

function T.test_summary_counts_and_text()
    local ns, H = setup()
    local e = H.Live()
    H.LedgerAdd(e, { id = 1, how = "roll", winner = "Aki", boss = "Lucifron", at = 5000 })
    H.LedgerAdd(e, { id = 2, how = "de", winner = "Me", boss = "trash", at = 5100 })
    H.LedgerAdd(e, { id = 3, how = "roll", allPassed = true, boss = "trash", at = 5200 })
    local s = H.LedgerSummary(e)
    assert(s.n == 3 and s.roll == 2 and s.de == 1 and s.passed == 1 and s.mine == 1, s.n)
    assert(s.text:find("3 drops", 1, true) and s.text:find("1 disenchanted", 1, true) and not s.text:find("%%"), s.text)
    assert(H.LedgerSummary({}) == nil and H.LedgerSummary(nil) == nil, "no ledger, no summary")
end

function T.test_export_hides_non_guild_names_and_links()
    local ns, H = setup()
    local e = H.Live()
    H.LedgerAdd(e, { id = 1, link = link(1), how = "roll", winner = "Aki", roll = 80, boss = "Lucifron", at = 5000 })
    H.LedgerAdd(e, { id = 2, link = link(2), how = "de", winner = "Stranger", roll = 12, boss = "trash", at = 5100 })
    H.LedgerAdd(e, { id = 3, link = link(3), how = "roll", winner = "Me", roll = 99, boss = "trash", at = 5200 })
    local out = H.LedgerExport(e, function(n) return n == "Aki" end)
    assert(#out == 3)
    assert(out[1].winner == "Aki" and out[1].link == nil, "guild name stays, link never")
    assert(out[2].winner == "Non-guild player", out[2].winner)
    H.LedgerAdd(e, { id = 4, how = "roll", winner = "Zed", cls = "WARRIOR", at = 5300 })
    assert(H.LedgerExport(e, function() return false end)[4].winner == "Non-guild Warrior", "class kept at record time")
    assert(out[3].winner == "Me", "your own character is yours")
    for _, r in ipairs(out) do assert(r.id and r.how and r.boss) end
end

function T.test_tools_registered_read_only_and_answer()
    local ns, H = setup()
    H.RegisterTools()
    local TL = ns.Tools
    assert(TL.reg["loot.ledger"] and TL.reg["loot.ledger"].kind == "read")
    assert(TL.reg["loot.ledger_item"] and TL.reg["loot.ledger_item"].kind == "read")
    local e = H.Live()
    for i = 1, 8 do H.LedgerAdd(e, { id = 10 + i, how = i == 2 and "de" or "roll", winner = "Aki", boss = "Lucifron", at = 5000 + i * 100 }) end
    local r = TL.reg["loot.ledger"].run({})
    assert(r.n == 8 and r.de == 1 and #r.items <= 5, tostring(r.n))
    local q = TL.reg["loot.ledger_item"].run({ item = 12 })
    assert(q.n == 1 and q.items[1].how == "de", tostring(q.n))
    assert(TL.reg["loot.ledger_item"].run({ item = 999 }).n == 0)
    assert(select(1, H.RegisterTools()) == nil, "twice: no error")
end

function T.test_money_in_ledger_value_never_percent_d()
    local ns, H = setup()
    local e = H.Live()
    H.LedgerAdd(e, { id = 5, how = "roll", winner = "Aki", value = 3000000000, at = 5000 })
    local s = H.LedgerSummary(e)
    assert(s.text and not s.text:find("-", 1, true) and s.value == 3000000000, tostring(s.text))
end

function T.test_class_recorded_from_group_member()
    local ns, H = setup()
    _G.UnitName = function(u) if u == "party1" then return "Zed" end return "Me" end
    _G.UnitClass = function(u) if u == "party1" then return "Warrior", "WARRIOR" end end
    _G.GetNumGroupMembers = function() return 2 end
    local l = link(2002)
    H.OnEvent("CHAT_MSG_LOOT", "Need Roll - 50 for " .. l .. " by Zed")
    H.OnEvent("CHAT_MSG_LOOT", "Zed won: " .. l)
    assert(H.Live().ledger[1].cls == "WARRIOR", tostring(H.Live().ledger[1].cls))
end

function T.test_tool_results_never_carry_non_guild_names()
    local ns, H = setup()
    ns.Chars = { InGuild = function(n) return n == "Aki" end }
    H.RegisterTools()
    local e = H.Live()
    H.LedgerAdd(e, { id = 1, how = "roll", winner = "Aki", at = 5000 })
    H.LedgerAdd(e, { id = 2, how = "roll", winner = "Stranger", cls = "MAGE", at = 5100 })
    H.LedgerAdd(e, { id = 3, how = "roll", winner = "Me", at = 5200 })
    local it = ns.Tools.reg["loot.ledger"].run({}).items
    assert(it[1].w == "Aki" and it[2].w == "Non-guild Mage" and it[3].w == "Me", it[2].w)
end

return T
