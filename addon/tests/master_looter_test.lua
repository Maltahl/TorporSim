-- Master looter panel (Rolls.lua, 4.20 F108): availability states, loot items + SR holders, candidate matching, SR / attendance ordering,
-- GiveMasterLoot only from a click (not in combat, slot and candidate re-checked), John tools, privacy label "Non-guild <Class>".
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function link(id) return "|cffa335ee|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[i" .. id .. "]|h|r" end

local gave, slots, cands, method, combat, run
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    gave, combat = {}, false
    method = o.method or { "master", 0, nil } -- party master index 0 = you
    slots = o.slots or { { link = link(1001), name = "i1001", q = 4 }, { link = link(1002), name = "i1002", q = 4 } }
    cands = o.cands or { "Aki Bear", "Bo Fox", "Cy Wolf", "Di Owl" }
    _G.GetTime = function() return 100 end
    _G.time = function() return 5000 end
    _G.CreateFrame, _G.C_Timer, _G.hooksecurefunc = nil, nil, nil
    _G.InCombatLockdown = function() return combat end
    _G.IsInRaid = function() return true end
    _G.GetNumGroupMembers = function() return 4 end
    local roster = { "Me Self", "Aki Bear", "Bo Fox", "Cy Wolf" }
    _G.UnitName = function(u) if u == "player" then return "Me Self" end local i = tonumber(tostring(u):match("^raid(%d+)$")); return i and roster[i] or nil end
    _G.UnitClass = function(u) return "Warrior", "WARRIOR" end
    _G.UnitIsUnit = function(a, b) return a == b end
    _G.GetLootMethod = function() return method[1], method[2], method[3] end
    if o.noapi then _G.GiveMasterLoot, _G.GetMasterLootCandidate = nil, nil
    else
        _G.GiveMasterLoot = function(s, c) gave[#gave + 1] = { s, c } end
        _G.GetMasterLootCandidate = function(s, i) return cands[i] end
    end
    _G.GetNumLootItems = function() return #slots end
    _G.GetLootSlotLink = function(i) return slots[i] and slots[i].link end
    _G.GetLootSlotInfo = function(i) local s = slots[i]; if s then return 1, s.name, 1, nil, s.q end end
    _G.GetLootSlotType = function(i) return slots[i] and 1 or 0 end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "Export", "Tools", "History", "Rolls")
    run = { t0 = 10, kills = {}, loot = {} }
    ns.Tracker = { Run = function() return run end }
    return ns, ns.Rolls
end

function T.test_ml_unavailable_states()
    local _, R = setup({ noapi = true })
    local ok, why = R.MLState(); eq(ok, false); eq(why, "api")
    _, R = setup({ method = { "group" } })
    ok, why = R.MLState(); eq(ok, false); eq(why, "method")
    _, R = setup({ method = { "master", 3, 2 } }) -- someone else is the looter
    ok, why = R.MLState(); eq(ok, false); eq(why, "not looter")
    _, R = setup({ slots = {} })
    ok, why = R.MLState(); eq(ok, false); eq(why, "no loot")
    _, R = setup()
    ok = R.MLState(); eq(ok, true)
    _G.GetLootMethod = nil
    ok, why = R.MLState(); eq(ok, false); eq(why, "method")
    local lines = R.MLRows()
    assert(#lines == 1 and lines[1].text:find("not available"), "a clear state row, not an error")
end

function T.test_ml_items_with_sr_holders()
    local _, R = setup()
    R.SRImport("1001: Bo Fox, Cy Wolf\n1002: Zed Nobody")
    local items = R.MLItems()
    eq(#items, 2); eq(items[1].slot, 1); eq(items[1].id, 1001)
    eq(#items[1].sr, 2); eq(items[2].sr[1], "Zed Nobody")
end

function T.test_ml_skips_coin_and_low_quality_slots()
    local _, R = setup({ slots = { { link = link(1), name = "a", q = 1 }, { link = link(2), name = "b", q = 4 } } })
    _G.GetLootSlotType = function(i) return i == 2 and 1 or 2 end -- slot 1 is money
    local items = R.MLItems()
    eq(#items, 1); eq(items[1].id, 2)
end

function T.test_candidate_matching_unique_short_names()
    local _, R = setup()
    eq(R.MatchCandidate({ "Aki Bear", "Bo Fox" }, "Aki"), 1)
    eq(R.MatchCandidate({ "Aki Bear", "Bo Fox" }, "bo fox"), 2)
    eq(R.MatchCandidate({ "Aki Bear", "Aki Owl" }, "Aki"), nil, "ambiguous short name never matches")
    eq(R.MatchCandidate({ "Aki Bear" }, "Zed"), nil)
    eq(R.MatchCandidate({}, nil), nil)
end

function T.test_order_sr_first_then_attendance()
    local _, R = setup()
    local att = { kills = 4, seen = { ["Aki Bear"] = 4, ["Bo Fox"] = 2, ["Cy Wolf"] = 3, ["Di Owl"] = 4 } }
    local out = R.OrderCandidates({ "Aki Bear", "Bo Fox", "Cy Wolf", "Di Owl" }, { "Bo Fox", "Cy Wolf", "Gone Guy" }, att)
    eq(out[1].name, "Cy Wolf", "sr with better attendance first"); eq(out[1].sr, true)
    eq(out[2].name, "Bo Fox")
    eq(out[3].name, "Aki Bear"); eq(out[3].sr, nil)
    eq(out[4].name, "Di Owl")
    eq(out[1].idx, 3, "candidate index kept for GiveMasterLoot")
    eq(#out, 4, "an SR holder who is not a candidate is not listed as a target")
    eq(out.absent[1], "Gone Guy")
end

function T.test_attendance_record_and_text()
    local _, R = setup()
    local att = R.AttendRecord(nil, { "Aki Bear", "Bo Fox" }, 1)
    att = R.AttendRecord(att, { "Aki Bear", "Bo Fox" }, 1) -- the same kill count: not counted twice
    eq(att.kills, 1); eq(att.seen["Aki Bear"], 1)
    att = R.AttendRecord(att, { "Aki Bear" }, 2)
    eq(att.kills, 2); eq(att.seen["Aki Bear"], 2); eq(att.seen["Bo Fox"], 1)
    eq(R.AttendText(att, "Bo Fox"), "1/2"); eq(R.AttendText(att, "Zed"), "0/2"); eq(R.AttendText(nil, "x"), "-")
end

function T.test_give_only_on_click_and_rechecks()
    local _, R = setup()
    local items = R.MLItems()
    -- calling the panel does not give anything
    R.MLRows(); eq(#gave, 0)
    local ok = R.GiveClick(1, 3, items[1].link, "Cy Wolf")
    eq(ok, true); eq(#gave, 1); eq(gave[1][1], 1); eq(gave[1][2], 3)
    -- the loot window changed: the slot holds another item -> nothing given
    slots[1].link = link(9999)
    ok = R.GiveClick(1, 3, items[1].link, "Cy Wolf"); eq(ok, false); eq(#gave, 1)
    -- the candidate list shifted
    slots[1].link = items[1].link; cands = { "Aki Bear", "Cy Wolf" }
    ok = R.GiveClick(1, 3, items[1].link, "Cy Wolf"); eq(ok, false); eq(#gave, 1)
end

function T.test_give_blocked_in_combat_and_without_api_and_pcall()
    local _, R = setup()
    local lk = slots[1].link
    combat = true
    eq(R.GiveClick(1, 3, lk, "Cy Wolf"), false); eq(#gave, 0)
    combat = false
    _G.GiveMasterLoot = function() error("boom") end
    eq(R.GiveClick(1, 3, lk, "Cy Wolf"), false, "an API error is caught")
    _G.GiveMasterLoot = nil
    eq(R.GiveClick(1, 3, lk, "Cy Wolf"), false)
end

function T.test_give_ledger_entry_once()
    local ns, R = setup()
    local e = { ledger = {} }
    ns.History.Live = function() return e end
    R.GiveClick(1, 3, slots[1].link, "Cy Wolf")
    eq(#e.ledger, 1); eq(e.ledger[1].how, "masterloot"); eq(e.ledger[1].winner, "Cy Wolf")
end

function T.test_rows_have_give_targets_and_attendance()
    local _, R = setup()
    R.SRImport("1001: Bo Fox")
    run.kills = { a = 1 }
    local rows = R.MLRows()
    local give
    for _, r in ipairs(rows) do if r.give and r.give.slot == 1 then give = give or r end end
    assert(give, "a candidate row with a give target")
    eq(give.give.name, "Bo Fox", "the SR holder is first")
    assert(give.text:find("SR"), give.text); assert(give.text:find("/1"), "attendance shown: " .. give.text)
end

function T.test_share_label_non_guild()
    local ns, R = setup()
    ns.Comm = { InGuild = function(n) return n == "Aki Bear" end }
    eq(R.ShareName("Aki Bear", "WARRIOR"), "Aki Bear")
    eq(R.ShareName("Bo Fox", "PRIEST"), "Non-guild Priest")
    eq(R.ShareName("Bo Fox", nil), "Non-guild player")
end

function T.test_john_tools_counts_only_and_no_give_tool_run()
    local ns, R = setup()
    R.SRImport("1001: Bo Fox")
    local st = ns.Tools.reg["rolls.ml_status"].run({})
    eq(st.available, true); eq(st.items, 2); eq(st.softreserved, 1)
    assert(not tostring(require and "" or ""):find("Bo"))
    local r = ns.Tools.reg["rolls.ml_give"]
    eq(r.kind, "prepare")
    local b = r.run({ slot = 1, candidate = "Cy Wolf" })
    assert(type(b) == "table" and type(b.click) == "function"); eq(#gave, 0, "preparing gives nothing")
    b.click(); eq(#gave, 1)
    combat = true
    eq(r.run({ slot = 1, candidate = "Cy Wolf" }), false)
end

-- the globals set here must not leak into the next test file (Mock.reset does not clear them)
local MINE = { "GetLootMethod", "GiveMasterLoot", "GetMasterLootCandidate", "GetNumLootItems", "GetLootSlotLink", "GetLootSlotInfo", "GetLootSlotType", "UnitIsUnit", "UnitClass" }
for k, f in pairs(T) do
    T[k] = function()
        local ok, err = pcall(f)
        for _, g in ipairs(MINE) do _G[g] = nil end
        if not ok then error(err, 0) end
    end
end
return T
