-- F276 (spec naowh-xp-and-rep.md 4.6): the group XP panel. Each member running TorporSim sends "level, xp, max" on the group lane
-- (Comm kind "X", consent "groupxp"), at most once per 2 s, never in combat; rows match members by GUID; outsiders show as
-- "Non-guild <Class>"; the table is bounded and a member who leaves leaves nothing behind.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local st, timers
local function setup(o)
    Mock.reset({ name = "Me" })
    st = { clock = 100, combat = false, sent = {}, xp = 1000, max = 4000, level = 20, maxLevel = 60,
        units = { party1 = { "Bo", "G-1", "WARRIOR" }, party2 = { "Xy", "G-2", "MAGE" } }, guild = { ["Bo-Realm"] = true } }
    for k, v in pairs(o or {}) do st[k] = v end
    timers = {}
    _G.GetTime = function() return st.clock end
    _G.InCombatLockdown = function() return st.combat end
    _G.IsInRaid = function() return false end
    _G.IsInGroup = function() return true end
    _G.GetNumGroupMembers = function() return 1 + (function() local n = 0; for _ in pairs(st.units) do n = n + 1 end; return n end)() end
    _G.UnitGUID = function(u) if u == "player" then return "G-0" end; return st.units[u] and st.units[u][2] end
    _G.UnitName = function(u) return u == "player" and "Me" or st.units[u] and st.units[u][1] end
    _G.UnitClass = function(u) local c = st.units[u] and st.units[u][3]; return c, c end
    _G.UnitIsUnit = function(a, b) return a == b end
    _G.UnitXP = function() return st.xp end
    _G.UnitXPMax = function() return st.max end
    _G.UnitLevel = function() return st.level end
    _G.GetMaxLevelForPlayerExpansion = function() return st.maxLevel end
    _G.C_Timer = { After = function(s, f) timers[#timers + 1] = { s = s, f = f } end }
    _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Consent", "Raid", "Tools")
    ns.Comm = { InGuild = function(s) return st.guild[s] == true end,
        SendGroup = function(kind, body) st.sent[#st.sent + 1] = { kind, body }; return "mid" end }
    ns.Consent.Set("groupxp", true)
    return ns, ns.Raid
end
local function fire(n) -- run the timers set so far
    local t = timers; timers = {}
    for _, x in ipairs(t) do x.f() end
    return #t
end

function T.test_body_roundtrip_uses_percent_dot_zero_f_and_rejects_junk()
    local _, R = setup()
    eq(R.XPBody(20, 1000, 4000), "1;20;1000;4000")
    eq(R.XPBody(20, 3e9, 4e9), "1;20;3000000000;4000000000", "no %d overflow")
    local p = R.XPParse("1;20;1000;4000")
    eq(p.level, 20); eq(p.xp, 1000); eq(p.max, 4000)
    eq(R.XPParse("1;20;5000;4000"), nil, "xp above max")
    eq(R.XPParse("1;0;1;4000"), nil, "level 0")
    eq(R.XPParse("1;20;1;0"), nil, "max 0")
    eq(R.XPParse("2;20;1;4000"), nil, "unknown version")
    eq(R.XPParse("1;20;1;4000;extra"), nil)
    eq(R.XPParse("1;20;|cffff0000;4000"), nil)
    eq(R.XPParse(nil), nil)
end

function T.test_send_needs_consent_and_sends_own_xp_only()
    local ns, R = setup()
    ns.Consent.Set("groupxp", false)
    local ok, why = R.XPShare()
    eq(ok, nil); eq(why, "consent"); eq(#st.sent, 0)
    ns.Consent.Set("groupxp", true)
    assert(R.XPShare())
    eq(#st.sent, 1); eq(st.sent[1][1], "X"); eq(st.sent[1][2], "1;20;1000;4000", "level, xp, max and nothing else")
end

function T.test_throttled_2s_latest_numbers_win()
    local _, R = setup()
    assert(R.XPShare()); eq(#st.sent, 1)
    st.clock = 100.5; st.xp = 1100
    local ok, why = R.XPShare()
    eq(ok, nil); eq(why, "later", "inside 2 s: held")
    st.clock = 101; st.xp = 1200
    R.XPShare()
    eq(#st.sent, 1, "still one")
    st.clock = 102.1
    eq(fire(), 1, "one trailing timer, not one per change")
    eq(#st.sent, 2); eq(st.sent[2][2], "1;20;1200;4000", "the latest numbers")
end

function T.test_not_in_combat_sent_when_combat_ends()
    local _, R = setup()
    st.combat = true
    local ok, why = R.XPShare()
    eq(ok, nil); eq(why, "combat"); eq(#st.sent, 0)
    st.xp = 1500
    st.combat = false
    R.OnEvent("PLAYER_REGEN_ENABLED")
    eq(#st.sent, 1); eq(st.sent[1][2], "1;20;1500;4000", "latest numbers after combat")
    R.OnEvent("PLAYER_REGEN_ENABLED")
    eq(#st.sent, 1, "nothing pending")
end

function T.test_max_level_and_zero_max_send_nothing()
    local _, R = setup({ level = 60 })
    local ok, why = R.XPShare()
    eq(ok, nil); eq(why, "max level"); eq(#st.sent, 0)
    st.level, st.max = 20, 0
    ok, why = R.XPShare(); eq(ok, nil); eq(why, "no xp", "UnitXPMax 0 just after login")
end

function T.test_rows_match_by_guid_not_sender_name_and_label_outsiders_by_class()
    local _, R = setup()
    R.OnXPMsg("Bo-Realm", "1;30;100;1000", nil, "G-1")
    R.OnXPMsg("Totally-Other", "1;25;500;1000", nil, "G-2") -- sender name matches no unit; the GUID does
    local rows = R.XPRows()
    eq(#rows, 2)
    eq(rows[1].label, "Bo"); eq(rows[1].level, 30); eq(rows[1].pct, 10)
    eq(rows[2].label, "Non-guild Mage"); eq(rows[2].level, 25); eq(rows[2].pct, 50)
    assert(not tostring(rows[2].label):find("Xy") and not tostring(rows[2].label):find("Totally"), "no outsider name")
    R.OnXPMsg("Bo-Realm", "1;31;0;1000", nil, "G-9")
    eq(#R.XPRows(), 2, "a GUID not in my group gets no row")
    R.OnXPMsg("Bo-Realm", "1;31;0;1000", nil, nil)
    eq(#R.XPRows(), 2, "no GUID: dropped")
end

function T.test_nothing_taken_without_consent()
    local ns, R = setup()
    ns.Consent.Set("groupxp", false)
    R.OnXPMsg("Bo-Realm", "1;30;100;1000", nil, "G-1")
    eq(R.XPCount(), 0, "the panel is part of the opt-in")
end

function T.test_member_leave_drops_row_and_state()
    local _, R = setup()
    R.OnXPMsg("Bo-Realm", "1;30;100;1000", nil, "G-1")
    eq(#R.XPRows(), 1)
    st.units.party1 = nil
    R.OnEvent("GROUP_ROSTER_UPDATE")
    eq(#R.XPRows(), 0); eq(R.XPCount(), 0, "nothing left behind")
end

function T.test_state_bounded_and_junk_dropped()
    local _, R = setup()
    st.units = {}
    for i = 1, 60 do st.units["party" .. i] = { "P" .. i, "G-" .. (100 + i), "MAGE" } end
    for i = 1, 60 do R.OnXPMsg("P" .. i .. "-X", "1;30;1;1000", nil, "G-" .. (100 + i)) end
    assert(R.XPCount() <= R.XP_MAX, "bounded: " .. R.XPCount())
    R.OnXPMsg("P1-X", string.rep("9", 400), nil, "G-101")
    R.OnXPMsg("P1-X", "1;60;1;1000", nil, "G-101") -- level 60 = max: no row
    for _, r in ipairs(R.XPRows()) do assert(r.level < 60) end
end

function T.test_request_asks_everyone_and_is_answered_throttled()
    local _, R = setup()
    assert(R.XPAsk()); eq(st.sent[1][2], "?")
    st.clock = 105
    R.OnXPMsg("Bo-Realm", "?", nil, "G-1")
    eq(#st.sent, 2); eq(st.sent[2][2], "1;20;1000;4000", "answers with my numbers")
    st.clock = 105.2
    R.OnXPMsg("Bo-Realm", "?", nil, "G-1")
    eq(#st.sent, 2, "answers obey the 2 s throttle")
end

function T.test_hidden_when_everyone_is_max_level()
    local _, R = setup({ level = 60 })
    eq(R.XPVisible(), false, "I am max and nobody else has a row")
    R.OnXPMsg("Bo-Realm", "1;30;100;1000", nil, "G-1")
    eq(R.XPVisible(), true)
end

function T.test_john_tool_reads_rows_and_ask_is_an_action()
    local ns, R = setup()
    R.OnXPMsg("Xy-Other", "1;25;500;1000", nil, "G-2")
    local r = ns.Tools.Call("raid.group_xp", {})
    assert(r.ok, tostring(r.err)); eq(#r.r, 1); eq(r.r[1].w, "Non-guild Mage"); eq(r.r[1].p, 50)
    r = ns.Tools.Call("raid.group_xp_ask", {})
    assert(r.ok, tostring(r.err)); eq(st.sent[#st.sent][2], "?")
    st.combat = true
    eq(ns.Tools.Call("raid.group_xp_ask", {}).ok, false, "never in combat")
end

function T.test_consent_listed_and_comm_kind_registered_once()
    local ns = setup()
    assert(ns.Consent.TEXT.groupxp, "question text")
    local found
    for _, r in ipairs(ns.Consent.PRIVACY_ROWS) do if r[1] == "groupxp" then found = true end end
    assert(found, "a Settings > Privacy box")
    local n = Mock.load("Json", "Codec", "Consent", "Comm")
    eq(n.Codec.MAX_CHUNKS.X, 1, "one frame")
    local k = 0
    for line in io.lines(Mock.addon_dir .. "/Comm.lua") do if line:find('Comm.Register("X"', 1, true) then k = k + 1 end end
    eq(k, 1, "kind X registered once; used kinds A B C D F G H L M P U W")
end

return T
