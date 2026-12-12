-- F226 (spec naowh-dungeon-runs.md, "Leader pull sync"): opt-in (runFollowLeader). The party leader's first pull goes once to the
-- group in server time; a member takes it only from the current leader (GUID must match the sender), converted to local time,
-- clamped (up to 5 s ahead = now, further ahead or older than 4 h = ignored), only for the same instance, before the first kill and
-- only if earlier than its own pull. A leader's reset notice ends the member's run like a reset seen locally.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local INST = { [1581] = { "The Deadmines", { { 644, "Rhahk'Zor", { 501 } }, { 639, "Edwin VanCleef", { 503 } } } } }
local t, skew
local function inside() _G.GetInstanceInfo = function() return "The Deadmines", "party", 1, "Normal", 5, 0, false, 36 end end
local function outside() _G.GetInstanceInfo = function() return "Westfall", "none" end end
-- o.leader: I lead; o.off: setting off; sent = SendGroup calls
local function setup(o)
    o = o or {}
    Mock.reset()
    t, skew = 1000, 7 -- the server clock runs 7 s ahead of this computer
    _G.time = function() return t end
    _G.GetServerTime = function() return t + skew end
    _G.CreateFrame, _G.C_Timer, _G.InCombatLockdown = nil, nil, nil
    _G.UnitIsDeadOrGhost = function() return false end
    _G.UnitGUID = function(u) return u == "player" and "Player-1-ME" or nil end
    _G.UnitIsGroupLeader = function(u) return u == "player" and o.leader == true end
    _G.print = function() end
    inside()
    _G.TorporSimDB, _G.TorporSimCharDB = { settings = { runFollowLeader = not o.off } }, {}
    local ns = Mock.load("Settings", "Tracker")
    ns.Instances = INST
    ns.OwnedItems = function() return {} end
    local sent = {}
    ns.Comm = { SendGroup = function(kind, body) sent[#sent + 1] = { kind, body }; return "mid" end,
        IsLeader = function(sender) return sender == "Lead-Realm" end }
    return ns, ns.Tracker, sent
end
local function pullMsg(srv, guid, inst) return string.format("p;%s;%s;%d", guid or "Player-1-L", tostring(inst or 1581), srv) end
local function hear(TR, body, sender, guid) return TR.OnLeaderMsg(sender or "Lead-Realm", body, nil, guid or "Player-1-L") end

function T.test_setting_is_declared_off_by_default()
    local ns = setup()
    eq(ns.Settings.Defaults().runFollowLeader, false)
    local found
    for _, c in ipairs(ns.Settings.CHECKS) do if c[1] == "runFollowLeader" then found = true end end
    assert(found, "a checkbox in Settings")
end

function T.test_leader_sends_first_pull_once_in_server_time()
    local ns, TR, sent = setup({ leader = true })
    TR.Enter()
    t = 1120; TR.OnEvent("PLAYER_REGEN_DISABLED")
    eq(#sent, 1); eq(sent[1][1], "L"); eq(sent[1][2], "p;Player-1-ME;1581;1127", "server time = local + skew")
    t = 1200; TR.OnEvent("PLAYER_REGEN_DISABLED")
    eq(#sent, 1, "once per pull")
end

function T.test_no_send_when_not_leader_or_setting_off()
    local _, TR, sent = setup()
    TR.Enter(); t = 1120; TR.OnEvent("PLAYER_REGEN_DISABLED")
    eq(#sent, 0, "not the leader")
    local _, TR2, sent2 = setup({ leader = true, off = true })
    TR2.Enter(); t = 1120; TR2.OnEvent("PLAYER_REGEN_DISABLED")
    eq(#sent2, 0, "setting off")
end

function T.test_leader_pull_taken_only_before_first_kill_and_if_earlier()
    local _, TR = setup()
    local r = TR.Enter()
    t = 1120; TR.OnEvent("PLAYER_REGEN_DISABLED")
    hear(TR, pullMsg(1100 + skew))
    eq(r.start, 1100, "an earlier leader pull, converted from server time"); eq(r.leaderPull, true)
    hear(TR, pullMsg(1110 + skew))
    eq(r.start, 1100, "a later one is ignored")
    t = 1180; TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    hear(TR, pullMsg(1050 + skew))
    eq(r.start, 1100, "after the first kill nothing changes")
end

function T.test_leader_pull_before_own_pull_starts_clock()
    local _, TR = setup()
    local r = TR.Enter()
    t = 1090; hear(TR, pullMsg(1080 + skew))
    eq(r.start, 1080, "no own pull yet: the leader's starts the clock")
end

function T.test_pull_from_non_leader_or_spoofed_guid_ignored()
    local _, TR = setup()
    local r = TR.Enter()
    t = 1120
    hear(TR, pullMsg(1100 + skew), "Pat-Realm", "Player-1-L")
    eq(r.start, nil, "the sender is not the leader")
    hear(TR, pullMsg(1100 + skew, "Player-1-X"))
    eq(r.start, nil, "the GUID in the message is not the sender's")
end

function T.test_setting_off_ignores_leader()
    local _, TR = setup({ off = true })
    local r = TR.Enter()
    t = 1120; hear(TR, pullMsg(1100 + skew))
    eq(r.start, nil)
end

function T.test_clamped_future_and_too_old()
    local _, TR = setup()
    local r = TR.Enter()
    t = 1120; hear(TR, pullMsg(1123 + skew))
    eq(r.start, 1120, "a few seconds ahead is taken as now")
    local _, TR2 = setup()
    local r2 = TR2.Enter()
    t = 1120; hear(TR2, pullMsg(1130 + skew))
    eq(r2.start, nil, "more than 5 s ahead is ignored")
    t = 1000 + 4 * 3600 + 100; hear(TR2, pullMsg(1000 + skew))
    eq(r2.start, nil, "older than 4 h is ignored")
end

function T.test_other_instance_ignored()
    local _, TR = setup()
    local r = TR.Enter()
    t = 1120; hear(TR, pullMsg(1100 + skew, nil, 9999))
    eq(r.start, nil)
end

function T.test_bad_payload_ignored()
    local _, TR = setup()
    local r = TR.Enter()
    for _, b in ipairs({ "", "p;Player-1-L;1581;x", "z;Player-1-L", "p;Player-1-L;1581" }) do hear(TR, b) end
    eq(r.start, nil)
end

function T.test_leader_reset_closes_member_run_outside()
    local _, TR = setup()
    TR.Enter()
    outside(); TR.Enter()
    hear(TR, "r;Player-1-L")
    eq(_G.TorporSimCharDB.run, nil, "the leader's reset ends the kept run")
    t = 1100; inside()
    eq(TR.Enter().t0, 1100, "a new run")
end

function T.test_leader_reset_sends_notice()
    local _, TR, sent = setup({ leader = true })
    TR.Enter(); outside(); TR.Enter()
    TR.Reset("The Deadmines")
    eq(#sent, 1); eq(sent[1][2], "r;Player-1-ME")
end

function T.test_pull_status_and_card_field()
    local _, TR = setup()
    local r = TR.Enter()
    t = 1120; hear(TR, pullMsg(1100 + skew))
    local s = TR.PullStatus()
    eq(s.on, true); eq(s.start, 1100); eq(s.leader, true); eq(s.inst, 1581)
    local head = TR.TimerLines(r)[1][1]
    assert(head:find("leader's pull", 1, true), head)
    t = 1180; TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    t = 1240; TR.OnEvent("ENCOUNTER_END", 1, "Edwin VanCleef", 1, 5, 1)
    eq(_G.TorporSimCharDB.runs[1].leaderPull, true, "the stored run says its clock followed the leader")
end

-- John tool (F300): runs.pull reads the run's pull and whether it followed the leader
function T.test_john_tool_runs_pull()
    local ns, TR = setup()
    TR.Enter(); t = 1120; hear(TR, pullMsg(1100 + skew))
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns) -- into this namespace (TOC: Tools after Tracker)
    local TL = ns.Tools
    local res = TL.Call("runs.pull", {})
    assert(res.ok, res.err)
    eq(res.r.start, 1100); eq(res.r.leader, true); eq(res.r.on, true)
end

-- the party lane: Comm.lua routes kind L (group lane only) to the tracker; IsLeader is the group leader only (not an assistant)
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
function T.test_comm_routes_leader_kind_on_group_lane()
    local ns = F.setup()
    local by = { player = { "Me", "Realm", "Player-1-ME" }, party1 = { "Lead", "Realm", "Player-1-L", lead = true }, party2 = { "Pat", "Realm", "Player-1-P", assist = true } }
    _G.IsInGroup = function() return true end
    _G.IsInRaid = function() return false end
    _G.GetNumGroupMembers = function() return 3 end
    _G.UnitFullName = function(u) local r = by[u]; if r then return r[1], r[2] end end
    _G.UnitGUID = function(u) local r = by[u]; return r and r[3] end
    _G.UnitIsGroupLeader = function(u) return by[u] and by[u].lead or false end
    _G.UnitIsGroupAssistant = function(u) return by[u] and by[u].assist or false end
    local got = {}
    ns.Tracker = { OnLeaderMsg = function(s, body, f, guid) got[#got + 1] = { s, body, guid } end }
    eq(ns.Comm.IsLeader("Lead-Realm"), true); eq(ns.Comm.IsLeader("Pat-Realm"), false, "an assistant is not the leader")
    local fr = ns.Codec.Frames("L", "abcd1234", "p;Player-1-L;1581;1000")[1]
    ns.Comm.OnAddonMsg("TorporSim", fr, "PARTY", "Lead-Realm")
    eq(#got, 1); eq(got[1][3], "Player-1-L"); eq(got[1][2], "p;Player-1-L;1581;1000")
    ns.Comm.OnAddonMsg("TorporSim", ns.Codec.Frames("L", "abcd1235", "x")[1], "GUILD", "Alice-Realm")
    eq(#got, 1, "never on the guild lane")
end

return F.wrap(T)
