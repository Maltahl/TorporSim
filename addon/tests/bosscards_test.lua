-- BossCards.lua (F106): assignment lines per boss, one line per click via /rw (raid warning) or /raid or /party, John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local sent, st
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    sent = {}
    st = { raid = o.raid, group = o.group, leader = o.leader, assist = o.assist, combat = o.combat }
    _G.SendChatMessage = function(m, ch) sent[#sent + 1] = { m, ch } end
    _G.IsInRaid = function() return st.raid and true or false end
    _G.IsInGroup = function() return (st.raid or st.group) and true or false end
    _G.UnitIsGroupLeader = function() return st.leader and true or false end
    _G.UnitIsGroupAssistant = function() return st.assist and true or false end
    _G.InCombatLockdown = function() return st.combat and true or false end
    local ns = Mock.load("Json", "Settings", "Tools", "BossCards")
    return ns, ns.BossCards
end

T.test_set_lines_trims_caps_and_reads_back = function()
    local _, B = setup()
    assert(B.Set(100, "Lucifron", { "  MT on boss  ", "", "Healers: spread", string.rep("x", 400) }))
    local l = B.Lines(100, "Lucifron")
    eq(#l, 3, "empty dropped"); eq(l[1], "MT on boss", "trimmed"); eq(#l[3], 250, "255 chat cap")
    local many = {}
    for i = 1, 20 do many[i] = "line " .. i end
    B.Set(100, "Lucifron", many); eq(#B.Lines(100, "Lucifron"), B.MAX_LINES)
    eq(B.Set(100, "", { "a" }), nil, "needs a boss")
end

T.test_caps_on_zones_and_bosses_per_zone = function()
    local _, B = setup()
    for i = 1, B.MAX_BOSSES do assert(B.Set(7, "Boss" .. i, { "a" }), "boss " .. i) end
    eq(B.Set(7, "OneTooMany", { "a" }), nil, "boss cap")
    assert(B.Set(7, "Boss1", { "b" }), "existing boss still editable")
    for z = 1, B.MAX_ZONES - 1 do assert(B.Set(1000 + z, "X", { "a" }), "zone " .. z) end
    eq(B.Set(5000, "X", { "a" }), nil, "zone cap")
    assert(B.Clear(7, "Boss2"), "clear works at cap")
end

T.test_pipes_are_escaped_in_stored_lines = function()
    local _, B = setup()
    B.Set(1, "A", { "|cffff0000red|r and |Hitem:1|h[x]|h" })
    eq(B.Lines(1, "A")[1], "||cffff0000red||r and ||Hitem:1||h[x]||h")
    B.Set(1, "A", { string.rep("|", 400) })
    local l = B.Lines(1, "A")[1]
    assert(#l <= 250 and #l % 2 == 0, "cut keeps pairs")
end

T.test_channel_choice = function()
    local _, B = setup({ raid = true, leader = true }); eq(B.Channel(), "RAID_WARNING")
    _, B = setup({ raid = true, assist = true }); eq(B.Channel(), "RAID_WARNING")
    _, B = setup({ raid = true }); eq(B.Channel(), "RAID", "not leader: /raid")
    _, B = setup({ group = true, leader = true }); eq(B.Channel(), "PARTY", "party has no /rw")
    _, B = setup(); eq(B.Channel(), nil)
end

T.test_send_sends_exactly_one_line_per_call = function()
    local _, B = setup({ raid = true, leader = true })
    B.Set(100, "Lucifron", { "MT: Tank", "OT: Other" })
    local ok = B.Send(100, "Lucifron", 2)
    eq(ok, true); eq(#sent, 1); eq(sent[1][1], "OT: Other"); eq(sent[1][2], "RAID_WARNING")
    local ok2, why = B.Send(100, "Lucifron", 9)
    eq(ok2, nil); eq(why, "no such line"); eq(#sent, 1)
end

T.test_no_send_in_combat_or_outside_group = function()
    local _, B = setup({ raid = true, leader = true, combat = true })
    B.Set(1, "A", { "x" })
    local ok, why = B.Send(1, "A", 1); eq(ok, nil); eq(why, "in combat"); eq(#sent, 0)
    _, B = setup(); B.Set(1, "A", { "x" })
    ok, why = B.Send(1, "A", 1); eq(ok, nil); eq(why, "not in a group"); eq(#sent, 0)
end

T.test_send_failure_is_reported_not_thrown = function()
    local _, B = setup({ group = true })
    B.Set(1, "A", { "x" }); _G.SendChatMessage = function() error("boom") end
    local ok, why = B.Send(1, "A", 1); eq(ok, nil); eq(why, "send failed")
end

T.test_john_tools_registered_and_send_is_prepare_only = function()
    local ns, B = setup({ raid = true, leader = true })
    local TL = ns.Tools
    for _, n in ipairs({ "bosscards.list", "bosscards.set_lines", "bosscards.clear_boss", "bosscards.send_line" }) do assert(TL.reg[n], n) end
    eq(TL.reg["bosscards.send_line"].kind, "prepare")
    local r = TL.Call("bosscards.set_lines", { zone = 100, boss = "Lucifron", lines = "MT: Tank | OT: Other" })
    eq(r.ok, true); eq(#B.Lines(100, "Lucifron"), 2)
    r = TL.Call("bosscards.send_line", { zone = 100, boss = "Lucifron", line = 1 })
    eq(r.ok, true); eq(#sent, 0, "John only prepares a button, never sends")
    local p = TL.Prepared()
    eq(#p, 1); p[1].click(); eq(#sent, 1); eq(sent[1][1], "MT: Tank")
    r = TL.Call("bosscards.list", { zone = 100 }); eq(r.ok, true)
    r = TL.Call("bosscards.clear_boss", { zone = 100, boss = "Lucifron" }); eq(r.ok, true); eq(#B.Lines(100, "Lucifron"), 0)
end

T.test_rows_for_the_run_window = function()
    local _, B = setup({ raid = true, leader = true })
    B.Set(100, "Lucifron", { "MT: Tank", "OT: Other" })
    local rows = B.Rows(100, "Lucifron")
    eq(#rows, 2); eq(rows[1].text, "MT: Tank"); rows[2].click(); eq(sent[1][1], "OT: Other")
    eq(#B.Rows(100, "Nobody"), 0)
end

T.test_tracker_card_rows_follow_the_next_unkilled_boss = function()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.CreateFrame, _G.C_Timer, _G.InCombatLockdown = nil, nil, nil
    _G.print = function() end
    _G.GetInstanceInfo = function() return "The Deadmines", "party", 1, "Normal", 5, 0, false, 36 end
    _G.UnitIsDeadOrGhost = function() return false end
    local ns = Mock.load("Json", "Settings", "Tracker", "Tools", "BossCards")
    ns.Instances = { [1581] = { "The Deadmines", { { 644, "Rhahk'Zor", { 501 } }, { 639, "Edwin VanCleef", { 503 } } } } }
    ns.OwnedItems = function() return {} end
    local TR, B = ns.Tracker, ns.BossCards
    eq(#select(2, TR.CardRows()), 0, "no run")
    local r = TR.Enter()
    B.Set(1581, "Rhahk'Zor", { "A" }); B.Set(1581, "Edwin VanCleef", { "B1", "B2" })
    local boss, rows = TR.CardRows()
    eq(boss, "Rhahk'Zor"); eq(#rows, 1); eq(rows[1].text, "A")
    r.kills[644] = 1
    boss, rows = TR.CardRows()
    eq(boss, "Edwin VanCleef"); eq(#rows, 2)
end

return T
