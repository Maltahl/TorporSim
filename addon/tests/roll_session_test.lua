-- /roll session + soft-reserve import + tie handling (Rolls.lua, 4.20 F046; spec loot-roll-tracker.md rules 9-13): the leader / assistant /
-- looter opens a session (a chat-box draft, never sent), RANDOM_ROLL_RESULT lines are parsed (global format, English fallback, secret text
-- ignored), first roll per name inside the window and range counts, soft-reserves limit who is eligible, a tie never decides (re-roll tied),
-- announce only on a click and never while chat is locked, ledger on the decided item, John tools (F300 registry), Tracker run window lines.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local clock, sent, drafts, lead, locked, roster
local function link(id) return "|cff0070dd|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[i" .. id .. "]|h|r" end
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    clock, sent, drafts, lead, locked = 100, {}, {}, o.lead ~= false, false
    roster = o.roster or { "Aki Bear", "Bo Fox", "Cy Wolf" } -- party1.., you are "Me Self"
    _G.GetTime = function() return clock end
    _G.time = function() return 5000 end
    _G.CreateFrame, _G.C_Timer, _G.hooksecurefunc = nil, nil, nil
    _G.InCombatLockdown = function() return Mock.combat end
    _G.IsInRaid = function() return false end
    _G.GetNumGroupMembers = function() return #roster + 1 end
    _G.UnitName = function(u)
        if u == "player" then return "Me Self" end
        local i = tonumber(tostring(u):match("^party(%d+)$"))
        return i and roster[i] or nil
    end
    _G.UnitIsGroupLeader = function(u) return u == "player" and lead end
    _G.UnitIsGroupAssistant = function() return false end
    _G.SendChatMessage = function(text, chan) sent[#sent + 1] = { text, chan } end
    _G.ChatFrame_OpenChat = function(text) drafts[#drafts + 1] = text end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return locked end }
    _G.RANDOM_ROLL_RESULT = "%s rolls %d (%d-%d)"
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "Export", "Tools", "History", "Rolls")
    local run = { t0 = 10, start = 10, kills = {} }
    ns.Tracker = { Run = function() return run end }
    return ns, ns.Rolls
end
local function say(R, line) clock = clock + 1; return R.OnSystem(line) end

function T.test_roll_pattern_from_global()
    local _, R = setup()
    local n, v, lo, hi = R.ParseRoll("Aki rolls 42 (1-100)")
    eq(n, "Aki"); eq(v, 42); eq(lo, 1); eq(hi, 100)
    _G.RANDOM_ROLL_RESULT = "%s tire %d (%d-%d)" -- another locale
    local n2, v2 = R.ParseRoll("Aki Bear tire 7 (1-100)")
    eq(n2, "Aki Bear"); eq(v2, 7)
    assert(R.ParseRoll("Aki rolls 42 (1-100)") == nil, "the old wording no longer matches")
end

function T.test_roll_pattern_english_fallback()
    local _, R = setup()
    _G.RANDOM_ROLL_RESULT = nil
    local n, v, lo, hi = R.ParseRoll("Aki rolls 42 (1-100)")
    eq(n, "Aki"); eq(v, 42); eq(lo, 1); eq(hi, 100)
    assert(R.ParseRoll("Aki says hello") == nil)
end

function T.test_only_leader_opens_and_draft_is_never_sent()
    local _, R = setup({ lead = false })
    local s, why = R.Open(link(19019))
    assert(s == nil and why == "not leader", tostring(why))
    lead = true
    s = assert(R.Open(link(19019)))
    eq(#sent, 0, "never sent")
    eq(#drafts, 1)
    assert(drafts[1]:find("19019", 1, true) or drafts[1]:find("i19019", 1, true))
    assert(drafts[1]:find("1-100", 1, true) and drafts[1]:find("30s", 1, true), drafts[1])
    assert(R.CanLead())
end

function T.test_session_counts_first_roll_only()
    local _, R = setup()
    R.Open(link(1))
    assert(say(R, "Aki Bear rolls 42 (1-100)"))
    assert(not say(R, "Aki Bear rolls 99 (1-100)"))
    eq(R.Session().results["Aki Bear"].roll, 42)
end

function T.test_session_rejects_wrong_range_and_outsiders()
    local _, R = setup()
    R.Open(link(1))
    assert(not say(R, "Bo Fox rolls 50 (1-50)"))
    assert(not say(R, "Stranger rolls 80 (1-100)"))
    local st = R.Standing()
    local bo
    for _, r in ipairs(st.rows) do if r.name == "Bo Fox" then bo = r end; assert(r.name ~= "Stranger") end
    assert(bo and bo.wrong, "Bo is listed as wrong range")
    assert(not st.winner)
    -- a later correct roll by Bo is still his first counted one
    assert(say(R, "Bo Fox rolls 33 (1-100)"))
    eq(R.Standing().winner, "Bo Fox")
end

function T.test_window_closed_rolls_ignored()
    local _, R = setup()
    R.Open(link(1), { secs = 10 })
    assert(say(R, "Aki Bear rolls 5 (1-100)"))
    clock = clock + 30
    assert(not R.OnSystem("Bo Fox rolls 99 (1-100)"))
    eq(R.Standing().winner, "Aki Bear")
end

function T.test_short_name_matches_unique_first_name_only()
    local _, R = setup({ roster = { "Aki Bear", "Bo Fox", "Bo Wolf" } })
    R.Open(link(1))
    assert(say(R, "Aki rolls 10 (1-100)"), "unique first name")
    assert(not say(R, "Bo rolls 90 (1-100)"), "two Bo in the group: ambiguous, ignored")
    assert(say(R, "Bo Wolf rolls 90 (1-100)"))
    eq(R.Session().results["Aki Bear"].roll, 10)
end

function T.test_softreserve_limits_eligible()
    local _, R = setup()
    R.SRImport("19019: Bo Fox")
    R.Open(link(19019))
    say(R, "Aki Bear rolls 90 (1-100)"); say(R, "Bo Fox rolls 12 (1-100)")
    local st = R.Standing()
    eq(st.winner, "Bo Fox")
    eq(st.sr, true)
    for _, r in ipairs(st.rows) do if r.name == "Aki Bear" then assert(r.grey, "non-reserver greyed") end end
end

function T.test_softreserve_open_when_no_reserver_rolled()
    local _, R = setup()
    R.SRImport("19019: Bo Fox")
    R.Open(link(19019))
    say(R, "Aki Bear rolls 90 (1-100)")
    local st = R.Standing()
    eq(st.winner, "Aki Bear")
    assert(not st.sr)
end

function T.test_tie_needs_reroll_never_decides()
    local _, R = setup()
    R.Open(link(1))
    say(R, "Aki Bear rolls 77 (1-100)"); say(R, "Bo Fox rolls 77 (1-100)"); say(R, "Cy Wolf rolls 20 (1-100)")
    local s = R.Close()
    local st = R.Standing()
    assert(st.winner == nil)
    eq(#st.ties, 2); eq(st.ties[1], "Aki Bear"); eq(st.ties[2], "Bo Fox")
    local r2 = assert(R.RerollTied())
    eq(#drafts, 2)
    assert(not say(R, "Cy Wolf rolls 99 (1-100)"), "Cy was not tied")
    say(R, "Aki Bear rolls 10 (1-100)"); say(R, "Bo Fox rolls 11 (1-100)")
    eq(R.Standing().winner, "Bo Fox")
    assert(s and r2)
end

function T.test_secret_system_text_ignored()
    local _, R = setup()
    R.Open(link(1))
    local ok = pcall(function() assert(not R.OnSystem(Mock.SECRET)) end)
    assert(ok, "no error on a secret line")
    eq(next(R.Session().results), nil)
    locked = true
    assert(not say(R, "Aki Bear rolls 42 (1-100)"), "chat lockdown: text is secret, not parsed")
    assert(R.Hint():find("fight", 1, true), R.Hint())
end

function T.test_announce_only_on_click_and_unlocked()
    local _, R = setup()
    R.Open(link(19019))
    say(R, "Aki Bear rolls 42 (1-100)")
    R.Close()
    eq(#sent, 0, "closing never announces")
    locked = true
    assert(not R.AnnounceClick(), "chat-locked: no send")
    eq(#sent, 0)
    locked = false
    assert(R.AnnounceClick())
    eq(#sent, 1); eq(sent[1][2], "PARTY")
    assert(sent[1][1]:find("Aki Bear", 1, true) and sent[1][1]:find("42", 1, true), sent[1][1])
end

function T.test_announce_needs_a_winner()
    local _, R = setup()
    R.Open(link(1))
    say(R, "Aki Bear rolls 5 (1-100)"); say(R, "Bo Fox rolls 5 (1-100)")
    R.Close()
    assert(not R.AnnounceClick(), "a tie is not announced")
    eq(#sent, 0)
end

function T.test_leaver_stays_listed_marked_left()
    local _, R = setup()
    R.Open(link(1))
    say(R, "Aki Bear rolls 50 (1-100)")
    roster = { "Bo Fox", "Cy Wolf" }
    say(R, "Bo Fox rolls 10 (1-100)")
    local st = R.Standing()
    local aki
    for _, r in ipairs(st.rows) do if r.name == "Aki Bear" then aki = r end end
    assert(aki and aki.left, "Aki is marked left but still listed")
    eq(aki.roll, 50)
end

function T.test_decided_item_goes_into_ledger_once()
    local ns, R = setup()
    R.SRImport("5: Bo Fox")
    R.Open(link(5))
    say(R, "Bo Fox rolls 40 (1-100)")
    R.Close(); R.Close()
    local e = ns.History.Live()
    eq(#e.ledger, 1)
    local l = e.ledger[1]
    eq(l.id, 5); eq(l.winner, "Bo Fox"); eq(l.roll, 40); eq(l.how, "softres")
    R.Open(link(6)); say(R, "Aki Bear rolls 9 (1-100)"); R.Close()
    eq(ns.History.Live().ledger[2].how, "session")
end

function T.test_ledger_failure_does_not_break_session()
    local ns, R = setup()
    ns.History.Live = function() error("ledger bug") end
    R.Open(link(5))
    say(R, "Aki Bear rolls 9 (1-100)")
    R.Close()
    eq(R.Standing().winner, "Aki Bear")
end

function T.test_sr_import_formats_caps_and_privacy()
    local _, R = setup()
    local n = R.SRImport("19019: Bo Fox, Aki Bear\n\n# comment\n19020: Bo Fox\n19021: Bo Fox\nbad line\n19022 Cy Wolf")
    eq(n.items, 3, "items kept"); eq(n.people, 3); assert(n.skipped >= 2, n.skipped)
    eq(#R.SR(19019), 2)
    eq(#R.SR(19021), 0, "Bo may hold 2 reserves, the third is dropped")
    eq(#R.SR(19022), 1)
    local e = _G.TorporSimCharDB.sr
    assert(type(e) == "table")
    -- one-per-line CSV from the site: "Name,itemId"
    local m = R.SRImport("Dee Owl,700\nDee Owl,701")
    eq(m.items, 2)
    eq(#R.SR(700), 1)
    assert(R.SRImport(string.rep("x", 30000)).err, "a huge paste is refused")
    R.SRClear()
    eq(#R.SR(700), 0)
end

function T.test_tools_registered_with_prepare_for_announce()
    local ns, R = setup()
    local reg = ns.Tools.reg
    assert(reg["rolls.session"] and reg["rolls.session"].kind == "read")
    assert(reg["rolls.sr_import"] and reg["rolls.sr_import"].kind == "action")
    assert(reg["rolls.announce"] and reg["rolls.announce"].kind == "prepare", "announce is only a prepared button")
    assert(reg["rolls.session_open"] and reg["rolls.session_open"].kind == "prepare", "the draft opens only on the player's click")
    R.Open(link(1)); say(R, "Aki Bear rolls 9 (1-100)")
    local r = reg["rolls.session"].run({})
    eq(r.open, true); eq(r.rolled, 1)
    -- no names in what John reads
    assert(not tostring(Mock.json and Mock.json(r) or ""):find("Aki"), "no names")
    for _, v in pairs(r) do assert(not (type(v) == "string" and v:find("Aki")), "no name in " .. tostring(v)) end
    local b = reg["rolls.announce"].run({})
    assert(b == false or type(b) == "table")
    eq(#sent, 0)
end

function T.test_tracker_lines_show_session_for_leader_only()
    local _, R = setup()
    eq(#R.SessionLines(), 0, "no session, nothing")
    R.Open(link(19019)); say(R, "Aki Bear rolls 42 (1-100)")
    local l = R.SessionLines()
    assert(#l >= 2)
    local all = {}
    for _, x in ipairs(l) do all[#all + 1] = x[1] end
    assert(table.concat(all, "\n"):find("Aki Bear", 1, true))
    lead = false
    eq(#R.SessionLines(), 0, "not a leader: hidden")
end

-- review round 1
function T.test_announce_logs_decided_item_once()
    local ns, R = setup()
    R.Open(link(5)); say(R, "Aki Bear rolls 9 (1-100)")
    assert(R.AnnounceClick())
    assert(R.AnnounceClick())
    eq(#ns.History.Live().ledger, 1, "logged once, though never closed by hand before announce")
    R.Close()
    eq(#ns.History.Live().ledger, 1)
end

function T.test_new_session_logs_the_previous_decided_one()
    local ns, R = setup()
    R.Open(link(5)); say(R, "Aki Bear rolls 9 (1-100)")
    R.Open(link(6))
    local l = ns.History.Live().ledger
    assert(l and #l == 1 and l[1].id == 5 and l[1].winner == "Aki Bear")
end

function T.test_expired_window_counts_as_closed_and_logs()
    local ns, R = setup()
    R.Open(link(5), { secs = 10 }); say(R, "Aki Bear rolls 9 (1-100)")
    clock = clock + 60
    eq(R.Hint(), "Closed")
    assert(R.Session().closed)
    eq(#ns.History.Live().ledger, 1)
end

function T.test_raid_master_looter_may_lead()
    local _, R = setup({ lead = false })
    _G.GetLootMethod = function() return "master", nil, 7 end
    _G.UnitIsUnit = function(a, b) return a == "raid7" and b == "player" end
    assert(R.CanLead())
    _G.UnitIsUnit = function() return false end
    assert(not R.CanLead())
end

-- review round 2
function T.test_raid_looter_index_is_compared_with_unitisunit()
    local _, R = setup({ lead = false })
    _G.GetLootMethod = function() return "master", nil, 7 end
    _G.UnitInRaid = function() return 6 end -- 0-based: would equal 7 - 1, never trust it against the 1-based id
    _G.UnitIsUnit = function(a, b) return a == "raid7" and b == "player" end
    assert(R.CanLead())
    _G.UnitIsUnit = function() return false end
    assert(not R.CanLead())
    _G.UnitInRaid, _G.GetLootMethod, _G.UnitIsUnit = nil, nil, nil -- no leak into later test files
end

function T.test_positional_roll_format()
    local _, R = setup()
    _G.RANDOM_ROLL_RESULT = "%2$d is the roll of %1$s (%3$d-%4$d)"
    local n, v, lo, hi = R.ParseRoll("42 is the roll of Aki Bear (1-100)")
    eq(n, "Aki Bear"); eq(v, 42); eq(lo, 1); eq(hi, 100)
    _G.RANDOM_ROLL_RESULT = "%1$s rolls %2$d (%3$d-%4$d)"
    eq((R.ParseRoll("Aki rolls 7 (1-100)")), "Aki")
end

function T.test_announce_closes_before_logging()
    local ns, R = setup()
    R.Open(link(5)); say(R, "Aki Bear rolls 9 (1-100)")
    assert(R.AnnounceClick())
    assert(R.Session().closed, "announce closes the window first")
    assert(not say(R, "Bo Fox rolls 99 (1-100)"), "a late roll cannot change what was announced")
    eq(#ns.History.Live().ledger, 1)
end

function T.test_timer_closes_and_logs_without_tracker()
    local ns, R = setup()
    local timers = {}
    _G.C_Timer = { After = function(d, f) timers[#timers + 1] = { d, f } end }
    R.Open(link(5), { secs = 10 }); say(R, "Aki Bear rolls 9 (1-100)")
    eq(#timers, 1); eq(timers[1][1], 11)
    clock = clock + 60
    timers[1][2]()
    eq(#ns.History.Live().ledger, 1)
    -- a replaced session's timer does nothing
    R.Open(link(6), { secs = 10 }); say(R, "Aki Bear rolls 9 (1-100)")
    clock = clock + 60
    timers[1][2]()
    eq(#ns.History.Live().ledger, 1)
end

return T
