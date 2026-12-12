-- PhoneAlerts.lua (F166): opt-in queue of phone alerts that TorporSync (reads SavedVariables) sends to the player's own ntfy topic / Discord
-- webhook. The addon stores only a kind + time (never a name, gold or mail); the URL lives in TorporSync's local config, not here.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup()
    Mock.reset({ name = "Me" })
    _G.TorporSimDB = nil
    _G.time = function() return 1765000000 end
    _G.CreateFrame = nil
    _G.SlashCmdList = {}
    local ns = {}
    assert(loadfile(Mock.addon_dir .. "/PhoneAlerts.lua"))("TorporSim", ns)
    return ns.PhoneAlerts
end

function T.test_off_by_default_and_nothing_queued()
    local P = setup()
    eq(P.On(), false, "default off")
    eq(P.Push("ready"), false, "off: nothing queued")
    eq(#(P.Queue()), 0, "queue empty")
end

function T.test_on_queues_known_kinds_only_with_no_free_text()
    local P = setup()
    P.Set(true)
    eq(P.Push("ready"), true)
    eq(P.Push("Bob sold your Thunderfury for 5000 gold"), false, "unknown kind refused")
    eq(P.Push("mail"), false, "no mail kind")
    local q = P.Queue()
    eq(#q, 1)
    eq(q[1].k, "ready"); eq(q[1].t, 1765000000); eq(type(q[1].id), "number")
    for key in pairs(q[1]) do assert(key == "k" or key == "t" or key == "id", "only k/t/id stored, got " .. key) end
end

function T.test_same_kind_not_repeated_within_a_minute_and_queue_capped()
    local P = setup()
    P.Set(true)
    eq(P.Push("invite"), true); eq(P.Push("invite"), false, "repeat within 60 s")
    local now = 1765000000
    _G.time = function() now = now + 61; return now end
    for _ = 1, 40 do P.Push("invite") end
    assert(#P.Queue() <= P.MAX, "capped at " .. P.MAX)
    local q = P.Queue(); assert(q[#q].id > q[1].id, "ids rise")
end

function T.test_turning_off_clears_the_queue()
    local P = setup()
    P.Set(true); P.Push("ready"); P.Set(false)
    eq(#P.Queue(), 0); eq(P.On(), false)
end

function T.test_events_queue_alerts_and_slash_toggles()
    local P = setup()
    eq(P.OnEvent("READY_CHECK"), false, "off")
    _G.SlashCmdList["TSIMPHONE"]("on"); eq(P.On(), true)
    eq(P.OnEvent("READY_CHECK"), true)
    _G.SlashCmdList["TSIMPHONE"]("test"); eq(P.Queue()[2].k, "test")
    _G.SlashCmdList["TSIMPHONE"]("off"); eq(P.On(), false)
end

return T
