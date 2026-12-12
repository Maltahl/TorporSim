-- Loot council voting (Rolls.lua, 4.20 F346): optional raid mode. Officers (leader / assistants) vote per drop over the group addon lane,
-- the tally feeds the master looter panel (F108). Voting is one Shift-click or a John-prepared button; the give stays the looter's click.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function link(id) return "|cffa335ee|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[i" .. id .. "]|h|r" end

local sent, leads, slots, cands
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    sent = {}
    leads = o.leads or { ["Me Self"] = true, ["Aki Bear"] = true }
    slots = o.slots or { { link = link(1001), name = "i1001" } }
    cands = { "Aki Bear", "Bo Fox", "Cy Wolf" }
    _G.GetTime = function() return 100 end
    _G.time = function() return 5000 end
    _G.CreateFrame, _G.C_Timer, _G.hooksecurefunc = nil, nil, nil
    _G.InCombatLockdown = function() return false end
    _G.IsInRaid = function() return true end
    _G.GetNumGroupMembers = function() return 4 end
    local roster = { "Me Self", "Aki Bear", "Bo Fox", "Cy Wolf" }
    _G.UnitName = function(u) if u == "player" then return "Me Self" end local i = tonumber(tostring(u):match("^raid(%d+)$")); return i and roster[i] or nil end
    _G.UnitIsGroupLeader = function(u) return leads[_G.UnitName(u)] == true and u == "player" end
    _G.UnitIsGroupAssistant = function() return false end
    _G.UnitIsUnit = function(a, b) return a == b end
    _G.GetLootMethod = function() return "master", 0, nil end
    _G.GiveMasterLoot = function() end
    _G.GetMasterLootCandidate = function(s, i) return cands[i] end
    _G.GetNumLootItems = function() return #slots end
    _G.GetLootSlotLink = function(i) return slots[i] and slots[i].link end
    _G.GetLootSlotType = function(i) return slots[i] and 1 or 0 end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "Export", "Tools", "History", "Rolls")
    ns.Tracker = { Run = function() return { t0 = 10, kills = {}, loot = {} } end }
    local handlers = {}
    ns.RaidHelp = { Lane = { handlers = handlers, Send = function(k, b) sent[#sent + 1] = { k, b } end },
        UnitOf = function(name) for i, n in ipairs(roster) do if n == name then return "raid" .. i end end end,
        Lead = function(u) local i = tonumber(tostring(u):match("^raid(%d+)$")); return i and leads[roster[i]] == true or false end }
    local R = ns.Rolls
    R.CouncilRegister()
    return ns, R, handlers
end

function T.test_codec_round_trip_and_rejects_bad_input()
    local _, R = setup()
    local body = R.CouncilEncode({ [1002] = "Bo Fox", [1001] = "Aki Bear" })
    eq(body, "1001=Aki Bear;1002=Bo Fox", "sorted by item")
    local d = R.CouncilDecode(body)
    eq(d[1001], "Aki Bear"); eq(d[1002], "Bo Fox")
    local bad = R.CouncilDecode("abc=X;1003=;1004=Ok Name;1005=Bad;Name;=Zed;1006=" .. string.rep("x", 80))
    eq(bad[1004], "Ok Name"); eq(bad.abc, nil); eq(bad[1003], nil); eq(bad[1006], nil, "too long")
    local many = {}
    for i = 1, 40 do many[#many + 1] = (1000 + i) .. "=N" .. i end
    local n = 0
    for _ in pairs(R.CouncilDecode(table.concat(many, ";"))) do n = n + 1 end
    assert(n <= 16, "item cap: " .. n)
    eq(R.CouncilDecode(nil) ~= nil, true, "nil body: empty table")
end

function T.test_tally_orders_and_names_a_unique_leader_only()
    local _, R = setup()
    local t = R.CouncilTally({ A = "Bo Fox", B = "Bo Fox", C = "Cy Wolf" })
    eq(t.top, "Bo Fox"); eq(t.list[1].n, 2); eq(t.list[2].name, "Cy Wolf"); eq(t.total, 3)
    local tie = R.CouncilTally({ A = "Bo Fox", B = "Cy Wolf" })
    eq(tie.top, nil, "a tie names nobody"); eq(tie.tie, true)
    eq(R.CouncilTally({}).top, nil)
end

function T.test_council_is_off_until_switched_on_and_voting_needs_an_officer()
    local _, R = setup()
    eq(R.CouncilOn(), false)
    eq(R.CouncilVote(1001, "Bo Fox"), false, "off: no vote")
    R.SetCouncil(true)
    eq(R.CouncilOn(), true)
    eq(R.CouncilVote(1001, "Bo Fox"), true)
    eq(#sent, 1); eq(sent[1][1], R.COUNCIL_KIND); eq(sent[1][2], "1001=Bo Fox")
    eq(R.CouncilVote(1001, "Cy Wolf"), true, "changing a vote replaces it")
    eq(sent[2][2], "1001=Cy Wolf")
    local _, R2 = setup({ leads = {} })
    R2.SetCouncil(true)
    eq(R2.CouncilVote(1001, "Bo Fox"), false, "not leader/assistant: no vote")
    eq(#sent, 0)
end

function T.test_received_votes_count_only_from_officers_and_replace_the_senders_old_ones()
    local _, R, h = setup()
    R.SetCouncil(true)
    assert(h[R.COUNCIL_KIND], "lane handler registered")
    h[R.COUNCIL_KIND]("Aki Bear", "1001=Bo Fox")
    h[R.COUNCIL_KIND]("Bo Fox", "1001=Bo Fox") -- not an officer
    h[R.COUNCIL_KIND]("Nobody Here", "1001=Bo Fox") -- not in the group
    local t = R.CouncilTally(R.CouncilVotes(1001))
    eq(t.total, 1); eq(t.top, "Bo Fox")
    h[R.COUNCIL_KIND]("Aki Bear", "1001=Cy Wolf")
    t = R.CouncilTally(R.CouncilVotes(1001))
    eq(t.total, 1); eq(t.top, "Cy Wolf", "the sender's body is their whole state")
    R.SetCouncil(false)
    h[R.COUNCIL_KIND]("Aki Bear", "1001=Bo Fox")
    eq(R.CouncilTally(R.CouncilVotes(1001)).total, 0, "off: cleared and ignored")
end

function T.test_voter_and_item_caps_hold()
    local _, R, h = setup({ leads = (function() local t = {} for i = 1, 60 do t["V" .. i] = true end return t end)() })
    R.SetCouncil(true)
    for i = 1, 60 do h[R.COUNCIL_KIND]("V" .. i, "1001=Bo Fox") end
    assert(R.CouncilTally(R.CouncilVotes(1001)).total <= 40, "voter cap")
end

function T.test_master_looter_rows_show_the_council_and_the_vote_click()
    local _, R, h = setup()
    local plain = R.MLRows()
    for _, r in ipairs(plain) do assert(not r.text:find("Council"), "off: no council rows") end
    R.SetCouncil(true)
    h[R.COUNCIL_KIND]("Aki Bear", "1001=Bo Fox")
    R.CouncilVote(1001, "Bo Fox")
    local rows = R.MLRows()
    local council, bo
    for _, r in ipairs(rows) do
        if r.text:find("Council") then council = r end
        if r.text:find("Bo Fox") and r.give then bo = r end
    end
    assert(council and council.text:find("Bo Fox") and council.text:find("2"), "council line: " .. tostring(council and council.text))
    assert(bo and bo.vote and bo.vote.id == 1001 and bo.vote.name == "Bo Fox", "candidate row carries the vote click")
    assert(bo.text:find("%[2%]"), "vote count on the row: " .. bo.text)
    assert(bo.give, "the give click is still there")
end

function T.test_vote_click_only_for_officers()
    local _, R = setup({ leads = {} })
    R.SetCouncil(true)
    for _, r in ipairs(R.MLRows()) do assert(not r.vote, "a non-officer has no vote click") end
end

function T.test_tools_and_slash()
    local ns, R = setup()
    local reg = ns.Tools.reg
    assert(reg["rolls.council_status"] and reg["rolls.council_status"].kind == "read")
    assert(reg["rolls.set_council"] and reg["rolls.set_council"].kind == "action")
    assert(reg["rolls.council_vote"] and reg["rolls.council_vote"].kind == "prepare", "voting is the officer's click, John only prepares it")
    eq(reg["rolls.set_council"].run({ on = true }), true); eq(R.CouncilOn(), true)
    R.CouncilVote(1001, "Bo Fox")
    local st = reg["rolls.council_status"].run()
    eq(st.on, true); eq(st.items, 1); eq(st.my_votes, 1)
    assert(not tostring(st):find("Bo"), "counts only")
    local p = reg["rolls.council_vote"].run({ item = 1001, candidate = "Cy Wolf" })
    assert(type(p) == "table" and p.click, "button prepared")
    eq(#sent, 1, "preparing sends nothing"); p.click(); eq(#sent, 2, "the click votes")
    R.Slash("council clear"); eq(R.CouncilTally(R.CouncilVotes(1001)).total, 0)
    R.Slash("council off"); eq(R.CouncilOn(), false)
    R.Slash("council on"); eq(R.CouncilOn(), true)
end

function T.test_votes_of_someone_who_lost_the_officer_role_or_left_stop_counting()
    local ns, R, h = setup()
    R.SetCouncil(true)
    h[R.COUNCIL_KIND]("Aki Bear", "1001=Bo Fox")
    eq(R.CouncilTally(R.CouncilVotes(1001)).total, 1)
    -- Aki loses assistant
    ns.RaidHelp.Lead = function() return false end
    eq(R.CouncilTally(R.CouncilVotes(1001)).total, 0, "no longer an officer: the vote is dropped")
end

function T.test_a_give_closes_that_items_vote_and_leaving_the_group_resets()
    local ns, R, h = setup()
    R.SetCouncil(true)
    h[R.COUNCIL_KIND]("Aki Bear", "1001=Bo Fox")
    _G.GiveMasterLoot = function() end
    eq(R.GiveClick(1, 2, slots[1].link, "Bo Fox"), true)
    eq(R.CouncilTally(R.CouncilVotes(1001)).total, 0, "the drop is decided: its votes are gone")
    h[R.COUNCIL_KIND]("Aki Bear", "1001=Bo Fox")
    R.OnEvent("GROUP_LEFT")
    eq(R.CouncilTally(R.CouncilVotes(1001)).total, 0, "left the group: reset")
end

function T.test_switching_off_withdraws_my_votes_and_drops_held_messages()
    local ns, R = setup()
    R.SetCouncil(true)
    R.CouncilVote(1001, "Bo Fox")
    local lane = ns.RaidHelp.Lane
    lane.pending = { [R.COUNCIL_KIND] = "1001=Bo Fox" }
    R.SetCouncil(false)
    eq(sent[#sent][1], R.COUNCIL_KIND); eq(sent[#sent][2], "", "peers are told to forget my seat")
    eq(lane.pending[R.COUNCIL_KIND], nil, "no held vote goes out later")
end

function T.test_shift_click_without_a_vote_row_never_gives()
    local _, R = setup({ leads = {} })
    R.SetCouncil(true)
    eq(R.RowAction({ give = {} }, true), nil, "council on, no vote row: Shift does nothing")
    eq(R.RowAction({ give = {} }, false), "give")
    eq(R.RowAction({ give = {}, vote = {} }, true), "vote")
    eq(R.RowAction({ give = {}, vote = {} }, false), "give")
    R.SetCouncil(false)
    eq(R.RowAction({ give = {} }, true), "give", "council off: Shift is an ordinary click")
end

-- the raid lane (RaidHelp.lua) already carries cooldown shares on kind "C", versions on "V", plans on "P"/"B", kicks on "K": the council
-- must not take one of them (it overwrote the cooldown handler and the pending slot). Real RaidHelp, real Rolls.
function T.test_council_kind_does_not_collide_with_the_raid_lane()
    setup()
    _G.CreateFrame = nil
    local ns = Mock.load("Json", "Settings", "Export", "Tools", "History", "RaidHelp", "Rolls")
    local R, lane = ns.Rolls, ns.RaidHelp.Lane
    local got
    ns.Raid = { Cds = { OnShared = function(_, body) got = body end } }
    assert(lane.handlers[R.COUNCIL_KIND], "council handler registered on the real lane")
    assert(R.COUNCIL_KIND ~= "C" and R.COUNCIL_KIND ~= "V" and R.COUNCIL_KIND ~= "P" and R.COUNCIL_KIND ~= "B" and R.COUNCIL_KIND ~= "K", "own kind")
    lane.handlers.C("Aki Bear", "cooldown body")
    eq(got, "cooldown body", "cooldown shares still reach Raid.Cds")
end

local MINE = { "GetLootMethod", "GiveMasterLoot", "GetMasterLootCandidate", "GetNumLootItems", "GetLootSlotLink", "GetLootSlotType", "UnitIsUnit",
    "UnitIsGroupLeader", "UnitIsGroupAssistant" }
for k, f in pairs(T) do
    T[k] = function()
        local ok, err = pcall(f)
        for _, g in ipairs(MINE) do _G[g] = nil end
        if not ok then error(err, 0) end
    end
end
return T
