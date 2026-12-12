-- F185 WorldPvp.lua: guild world-PvP capture campaign over the addon channel (opt-in "wpvp"), quiet in instances, John tools.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup(o)
    o = o or {}
    local ns = F.setup(o)
    _G.TorporSimCharDB = {}
    _G.issecretvalue = function(v) return v == "SECRET" end
    _G.GetRealZoneText = function() return "Hellfire Peninsula" end
    local subs = {} -- the event bus of Wanted.lua, as far as WorldPvp needs it (CONSENT)
    ns.On = ns.On or function(ev, fn) subs[ev] = subs[ev] or {}; subs[ev][#subs[ev] + 1] = fn end
    ns.Fire = ns.Fire or function(ev, ...) for _, fn in ipairs(subs[ev] or {}) do fn(...) end end
    assert(loadfile(F.Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    assert(loadfile(F.Mock.addon_dir .. "/WorldPvp.lua"))("TorporSim", ns)
    if o.consent ~= false then ns.Consent.Set("wpvp", true) end
    return ns, ns.WorldPvp
end
local function body(side, zone, age) return string.format("1;%s;%d;%s", side, F.NOW - (age or 0), zone) end
local line = "The Horde has captured Halaa!"

function T.test_encode_parse_and_bad_input()
    local _, W = setup()
    eq(W.Encode("H", "Halaa", F.NOW), "1;H;" .. F.NOW .. ";Halaa")
    eq(W.Encode("X", "Halaa", F.NOW), nil)
    eq(W.Encode("A", "", F.NOW), nil)
    assert(not W.Encode("A", "a|cffff0000b|r", F.NOW):find("|", 1, true), "escapes stripped")
    local e = assert(W.Parse(body("A", "Halaa", 30), F.NOW))
    eq(e.side, "A"); eq(e.zone, "Halaa")
    for _, bad in ipairs({ "", "1;H", "2;H;" .. F.NOW .. ";Halaa", body("I", "x"), body("H", "x", 4000), body("H", "x", -999), body("H", string.rep("a", 41)), "1;H;abc;x", body("H", "a\1b") }) do
        assert(not W.Parse(bad, F.NOW), "must drop: " .. bad)
    end
end

function T.test_parse_capture_line()
    local _, W = setup()
    local s, z = W.ParseLine("The Horde has captured Halaa!")
    eq(s, "H"); eq(z, "Halaa")
    s, z = W.ParseLine("The Alliance has taken the Twin Spire Ruins")
    eq(s, "A"); eq(z, "Twin Spire Ruins")
    eq(W.ParseLine("Bob says: The Horde has captured Halaa"), nil, "chat talk is not an event")
    eq(W.ParseLine("hello"), nil)
end

function T.test_no_consent_records_and_sends_nothing()
    local ns, W = setup({ consent = false })
    W.OnEvent("CHAT_MSG_BG_SYSTEM_HORDE", line)
    eq(#W.Recent(10), 0); eq(ns.Comm.QueueSize(), 0)
    eq(_G.TorporSimCharDB.wpvp, nil, "no table made")
end

function T.test_capture_recorded_and_sent_once()
    local ns, W = setup()
    W.OnEvent("CHAT_MSG_BG_SYSTEM_HORDE", line)
    W.OnEvent("CHAT_MSG_BG_SYSTEM_HORDE", line) -- the same capture said twice
    eq(#W.Mine(), 1)
    eq(ns.Comm.QueueSize(), 1)
    ns.Comm.Pump()
    local f = assert(ns.Codec.Parse(F.sent[1]))
    eq(f.kind, "I"); assert(f.body:find("^1;H;%d+;Halaa$"), f.body)
end

function T.test_secret_and_instance_are_quiet()
    local ns, W = setup()
    W.OnEvent("CHAT_MSG_BG_SYSTEM_HORDE", "SECRET")
    eq(#W.Mine(), 0)
    F.instance = true
    W.OnEvent("CHAT_MSG_BG_SYSTEM_HORDE", line)
    eq(#W.Mine(), 0, "nothing noted inside an instance"); eq(ns.Comm.QueueSize(), 0)
    local shown = false
    ns.Theme = { Notice = function() shown = true end }
    eq(W.OnNote("Alice-Realm", body("A", "Halaa")), true)
    eq(shown, false, "no popup inside an instance")
    F.instance = false
end

function T.test_receive_board_dedupe_and_names_only_from_sender()
    local ns, W = setup()
    eq(W.OnNote("Alice-Realm", body("A", "Halaa")), true)
    eq(W.OnNote("Alice-Realm", body("A", "Halaa", 5)), false, "same sender+zone within the window")
    eq(W.OnNote("Alice-Realm", body("A", "Spirit Towers", 5)), true)
    eq(W.OnNote("Bob-Realm", body("H", "Halaa")), true)
    local b = W.Leaderboard()
    eq(#b, 2); eq(b[1].who, "Alice"); eq(b[1].n, 2); eq(b[2].who, "Bob")
    eq(W.Recent(1)[1].zone, "Halaa")
    -- through Comm: a stranger is dropped, a guildmate lands
    local fr = assert(ns.Codec.Frames("I", "abcd1234", body("A", "Zangarmarsh")))[1]
    ns.Comm.OnAddonMsg("TorporSim", fr, "GUILD", "Stranger-Realm")
    eq(#W.Leaderboard(), 2)
    ns.Comm.OnAddonMsg("TorporSim", fr, "GUILD", "Cy-Realm")
    eq(#W.Leaderboard(), 3)
end

function T.test_receive_needs_consent()
    local ns, W = setup({ consent = false })
    local fr = assert(ns.Codec.Frames("I", "abcd1234", body("A", "Halaa")))[1]
    ns.Comm.OnAddonMsg("TorporSim", fr, "GUILD", "Alice-Realm")
    eq(#W.Leaderboard(), 0)
end

function T.test_capped_feed()
    local _, W = setup()
    for i = 1, W.KEEP + 10 do W.OnNote("Alice-Realm", body("A", "Zone" .. i, i)) end
    assert(#W.Recent(500) <= W.KEEP)
end

function T.test_consent_text_row_and_john_tools()
    local ns, W = setup()
    assert(ns.Consent.TEXT.wpvp and ns.Consent.TEXT.wpvp:find("Off by default") and ns.Consent.TEXT.wpvp:find("Non%-guild"))
    local row
    for _, r in ipairs(ns.Consent.PRIVACY_ROWS) do if r[1] == "wpvp" then row = r end end
    assert(row, "Settings > Privacy row")
    W.OnNote("Alice-Realm", body("A", "Halaa"))
    local r = ns.Tools.reg["wpvp.recent"]
    assert(r and r.kind == "read")
    eq(r.run({})[1].zone, "Halaa")
    local l = ns.Tools.reg["wpvp.leaderboard"]
    assert(l and l.kind == "read")
    eq(l.run({})[1].n, 1)
    assert(not ns.Tools.ProtectedName("wpvp.recent"))
end

function T.test_forget_clears_own_record()
    local _, W = setup()
    W.OnEvent("CHAT_MSG_BG_SYSTEM_HORDE", line)
    W.Forget()
    eq(#W.Mine(), 0)
end
-- review r1: withdrawing "wpvp" forgets the session feed, the tally and my own record, and John's tools answer empty (the tool says "empty unless on")
function T.test_consent_off_forgets_feed_tally_and_own_record()
    local ns, W = setup()
    W.OnNote("Alice-Realm", body("A", "Halaa"))
    W.OnEvent("CHAT_MSG_BG_SYSTEM_HORDE", line)
    assert(#W.Recent(5) >= 1 and #W.Leaderboard() >= 1 and #W.Mine() >= 1, "setup: something recorded")
    ns.Consent.Set("wpvp", false)
    eq(#W.Recent(5), 0, "feed gone"); eq(#W.Leaderboard(), 0, "tally gone"); eq(#W.Mine(), 0, "own record gone")
    eq(#ns.Tools.reg["wpvp.recent"].run({}), 0); eq(#ns.Tools.reg["wpvp.leaderboard"].run({}), 0)
end
return F.wrap(T)
