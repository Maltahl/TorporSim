-- F112 PvpLadder.lua (spec naowh-pvp.md clean room, owner also-add 2C): opt-in PvP kill streaks and duel ladder. Off by default; own record only
-- (TorporSimCharDB.pvpLadder); no combat log on Forever, so kills come from the honor chat line and duels from the duel system lines;
-- guild sharing is a separate consent "pvpladder" that sends counts only, never opponent names; John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local clock
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    _G.CreateFrame = nil
    _G.TorporSimCharDB = {}
    _G.TorporSimDB = { settings = { pvpLadder = o.on ~= false }, comms = { consent = { pvpladder = o.share or nil } } }
    clock = 1000
    _G.time = function() return clock end
    _G.GetServerTime = function() return clock end
    _G.UnitName = function() return "Me" end
    _G.InCombatLockdown = function() return Mock.combat end
    _G.issecretvalue = function(v) return v == "SECRET" end
    local ns = Mock.load("Json", "Settings", "Consent", "Tools", "PvpLadder")
    return ns.PvpLadder, ns
end
local function hk(P, name) P.OnEvent("CHAT_MSG_COMBAT_HONOR_GAIN", name .. " dies, honorable kill Rank: Private (Estimated Honor Points: 12)") end

function T.test_off_by_default_records_nothing()
    local P = setup({ on = false })
    hk(P, "Foe")
    eq(P.Stats().kills, 0)
    eq(_G.TorporSimCharDB.pvpLadder, nil, "no table made while off")
end

function T.test_streak_counts_and_death_ends_it()
    local P = setup()
    hk(P, "A"); hk(P, "B"); hk(P, "C")
    local s = P.Stats()
    eq(s.kills, 3); eq(s.streak, 3); eq(s.best, 3)
    P.OnEvent("PLAYER_DEAD")
    s = P.Stats()
    eq(s.streak, 0); eq(s.best, 3, "best stays")
    hk(P, "D")
    eq(P.Stats().streak, 1); eq(P.Stats().best, 3)
end

function T.test_streak_goes_stale_after_gap()
    local P = setup()
    hk(P, "A"); hk(P, "B")
    clock = clock + P.GAP + 1
    hk(P, "C")
    eq(P.Stats().streak, 1, "a long pause starts a new streak"); eq(P.Stats().best, 2)
end

function T.test_secret_message_skipped()
    local P = setup()
    P.OnEvent("CHAT_MSG_COMBAT_HONOR_GAIN", "SECRET")
    eq(P.Stats().kills, 0)
end

function T.test_duel_win_and_loss_by_system_line()
    local P = setup()
    P.OnEvent("CHAT_MSG_SYSTEM", "Me has defeated Rival in a duel")
    P.OnEvent("CHAT_MSG_SYSTEM", "Rival has defeated Me in a duel")
    P.OnEvent("CHAT_MSG_SYSTEM", "Rival has fled from Me in a duel") -- retreat: I win
    P.OnEvent("CHAT_MSG_SYSTEM", "Bob has defeated Carl in a duel") -- not mine
    local s = P.Stats()
    eq(s.won, 2); eq(s.lost, 1)
    local l = P.Ladder()
    eq(#l, 1); eq(l[1].name, "Rival"); eq(l[1].w, 2); eq(l[1].l, 1)
end

function T.test_ladder_sorted_and_capped()
    local P = setup()
    for i = 1, P.MAX + 5 do P.OnEvent("CHAT_MSG_SYSTEM", "Me has defeated Foe" .. i .. " in a duel"); clock = clock + 1 end
    P.OnEvent("CHAT_MSG_SYSTEM", "Me has defeated Foe9 in a duel")
    local l = P.Ladder()
    assert(#l <= P.MAX, "capped")
    eq(l[1].name, "Foe9", "most wins first")
end

function T.test_share_needs_consent_and_has_no_names()
    local P, ns = setup()
    hk(P, "A"); P.OnEvent("CHAT_MSG_SYSTEM", "Me has defeated Rival in a duel")
    eq(P.Share(), nil, "no consent, nothing")
    ns.Consent.Set("pvpladder", true)
    local sh = P.Share()
    eq(sh.kills, 1); eq(sh.won, 1); eq(sh.best, 1)
    assert(not tostring(ns.Json.encode(sh)):find("Rival"), "no opponent name in the share")
    ns.Consent.Set("pvpladder", false)
    eq(P.Share(), nil)
end

function T.test_consent_text_and_privacy_row()
    local _, ns = setup()
    assert(ns.Consent.TEXT.pvpladder and ns.Consent.TEXT.pvpladder:find("Off by default"))
    local row
    for _, r in ipairs(ns.Consent.PRIVACY_ROWS) do if r[1] == "pvpladder" then row = r end end
    assert(row, "Settings > Privacy row")
    eq(ns.Consent.Get("pvpladder"), false)
end

function T.test_john_tools()
    local P, ns = setup()
    hk(P, "A"); P.OnEvent("CHAT_MSG_SYSTEM", "Me has defeated Rival in a duel")
    local r = ns.Tools.reg["pvp.streaks"]
    assert(r and r.kind == "read", "pvp.streaks read tool")
    eq(r.run({}).kills, 1)
    local d = ns.Tools.reg["pvp.duels"].run({})
    eq(d.won, 1); assert(d.top[1].name == nil, "John never sees opponent names"); eq(d.top[1].w, 1)
    local a = ns.Tools.reg["pvp.set_recording"]
    eq(a.kind, "action")
    a.run({ on = false })
    eq(_G.TorporSimDB.settings.pvpLadder, false)
    assert(not ns.Tools.ProtectedName("pvp.streaks"))
end

function T.test_forget_clears_own_record()
    local P = setup()
    hk(P, "A"); P.Forget()
    eq(P.Stats().kills, 0)
end
return T
