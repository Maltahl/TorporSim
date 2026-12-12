-- WorldBuffs.lua (F050): world buff drop warnings from NPC yells / the aura, guild relay (Comm kind "W"), the personal buff clock,
-- the Calendar log and the Characters chip. Spec: wow-forever-cleanroom/specs/world-buff-layer-timers.md §6. The types table is
-- made-up test data (the real one comes from client data via a signed site update); the clock, chat, auras and comm are fakes.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local TYPES = {
    { key = "head", label = "Dragon head", max = 7200, lead = 14, spells = { 90001 }, npcs = { "Town Herald" }, maps = { 1453 }, p_enUS = { "the dragon is slain" } },
    { key = "chief", label = "Warchief", max = 3600, lead = 6, spells = { 90002 }, npcs = { "Old Chief" }, maps = { 1453 }, p_enUS = { "blessing" } },
}
local function setup(opts)
    opts = opts or {}
    local ns = F.setup()
    _G.GetServerTime = nil -- server time = F.NOW unless a test sets it (wow_frames.install in earlier test files leaves one behind)
    _G.PlaySound = function() end
    _G.GetLocale = function() return opts.locale or "enUS" end
    _G.C_Map = { GetBestMapForUnit = function() return opts.map or 1453 end, GetMapInfo = function(m) return { name = "Capital " .. m } end }
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return F.lock == true end,
        AreOutgoingAddonChatMessagesRestricted = function() return F.restricted end }
    F.lock, F.restricted, F.auras = false, false, {}
    _G.C_UnitAuras = {
        GetAuraDataByAuraInstanceID = function(_, id) return F.auras[id] end,
        GetBuffDataByIndex = function(_, i) local l = {}; for _, a in pairs(F.auras) do l[#l + 1] = a end; return l[i] end,
    }
    ns.Consent.Set("net", true)
    assert(loadfile(F.Mock.addon_dir .. "/Calls.lua"))("TorporSim", ns)
    assert(loadfile(F.Mock.addon_dir .. "/WorldBuffs.lua"))("TorporSim", ns)
    local W = ns.WorldBuffs
    if not opts.empty then W.SetTypes(TYPES) end
    W.loginAt = F.clock - 100 -- logged in long ago unless a test says otherwise
    return ns, W
end
local function wframes() local n = 0; for _, s in ipairs(F.sent) do if s:find("^1|W|") then n = n + 1 end end; return n end
local function banner(ns) local c = ns.Calls.Pick(F.NOW); return c and c.wb and c or nil end
local function aura(id, spell, dur) F.auras[id] = { auraInstanceID = id, spellId = spell, duration = dur, expirationTime = F.clock + dur }; return { addedAuras = { F.auras[id] } } end

-- UNIT_AURA for the player only (a raid fires it for every member); a client without RegisterUnitEvent falls back to RegisterEvent
function T.test_aura_event_player_only()
    local function load(unitEvent)
        local ns = setup()
        local got = {}
        local cf = _G.CreateFrame
        _G.CreateFrame = function()
            return { RegisterEvent = function(_, e) got[#got + 1] = "all:" .. e end, SetScript = function() end,
                RegisterUnitEvent = unitEvent and function(_, e, u) got[#got + 1] = "unit:" .. e .. ":" .. tostring(u) end or nil }
        end
        assert(loadfile(F.Mock.addon_dir .. "/WorldBuffs.lua"))("TorporSim", ns)
        _G.CreateFrame = cf
        return table.concat(got, ",")
    end
    local s = load(true)
    assert(s:find("unit:UNIT_AURA:player", 1, true) and not s:find("all:UNIT_AURA", 1, true), s)
    s = load(false)
    assert(s:find("all:UNIT_AURA", 1, true), "fallback: " .. s)
end

function T.test_types_table_empty_is_idle()
    local ns, W = setup({ empty = true })
    W.OnYell("the dragon is slain", "Town Herald"); ns.Comm.Pump()
    eq(banner(ns), nil, "no banner"); eq(wframes(), 0, "no frame")
end

function T.test_yell_sets_countdown_and_relays_once()
    local ns, W = setup()
    W.OnYell("Citizens! The dragon is slain!", "Town Herald")
    local b = assert(banner(ns), "banner")
    eq(b.dropAt, F.NOW + 14); assert(ns.Calls.Line(b, F.NOW):find("drops in about 14 s", 1, true), ns.Calls.Line(b, F.NOW))
    ns.Comm.Pump(); eq(wframes(), 1, "one W frame")
    assert(F.sent[1]:find(";head;" .. (F.NOW + 14) .. ";1453;;", 1, true), F.sent[1])
    W.OnYell("the dragon is slain", "Town Herald"); ns.Comm.Pump(); eq(wframes(), 1, "second yell refines, sends nothing")
    eq(banner(ns).dropAt, F.NOW, "second yell: now")
    assert(ns.Calls.Line(banner(ns), F.NOW):find("drops now", 1, true))
end

function T.test_yell_needs_speaker_capital_and_phrase()
    local ns, W = setup()
    W.OnYell("the dragon is slain", "Random Guard"); eq(banner(ns), nil, "not a listed speaker")
    W.OnYell("nice weather", "Town Herald"); eq(banner(ns), nil, "phrase missing in a known locale")
    ns, W = setup({ map = 1400 })
    W.OnYell("the dragon is slain", "Town Herald"); eq(banner(ns), nil, "not in a listed capital")
end

function T.test_yell_unknown_locale_any_text()
    local ns, W = setup({ locale = "frFR" })
    W.OnYell("quelque chose", "Town Herald")
    assert(banner(ns), "banner shown for any yell of a listed speaker")
end

function T.test_secret_speaker_skipped()
    local ns, W = setup()
    W.OnYell("the dragon is slain", F.Mock.SECRET); W.OnYell(F.Mock.SECRET, "Town Herald")
    eq(banner(ns), nil)
end

function T.test_aura_full_duration_is_drop()
    local ns, W = setup()
    W.OnAura("player", aura(1, 90001, 7200))
    local b = assert(banner(ns)); eq(b.dropAt, F.NOW); eq(wframes(), 0, "the aura path never relays")
end

function T.test_aura_over_max_ignored()
    local ns, W = setup()
    W.OnAura("player", aura(1, 90001, 7200.001)); eq(banner(ns), nil)
end

function T.test_aura_first_20s_ignored()
    local ns, W = setup()
    W.loginAt = F.clock - 10
    W.OnAura("player", aura(1, 90001, 7200)); eq(banner(ns), nil)
end

function T.test_aura_partial_is_not_drop_but_clock_updates()
    local ns, W = setup()
    W.OnAura("player", aura(1, 90001, 7200 - 600)); eq(banner(ns), nil)
    local e = _G.TorporSimDB.chars[ns.CharKey and ns.CharKey() or W.Key()]
    eq(e.wbuffs[90001].expiresAt, F.NOW + 6600); eq(e.wbuffs[90001].type, "head")
    W.OnAura("target", aura(2, 90002, 3600)); eq(e.wbuffs[90002], nil, "player only")
end

function T.test_spam_window_shared()
    local ns, W = setup()
    W.OnYell("the dragon is slain", "Town Herald")
    W.OnAura("player", aura(1, 90001, 7200))
    W.OnMessage("Alice-Realm", "1;head;" .. (F.NOW + 5) .. ";1453;;" .. W.RealmKey())
    local n = 0; for _, c in ipairs(ns.Calls.Active(F.NOW)) do if c.wb then n = n + 1 end end
    eq(n, 1, "one banner"); eq(#W.Log(), 1, "one log line")
end

function T.test_received_frames_checked()
    local ns, W = setup()
    local function body(at, realm) return "1;head;" .. at .. ";1453;;" .. (realm or W.RealmKey()) end
    eq(W.OnMessage("Alice-Realm", body(F.NOW - 1)), false, "stale")
    eq(W.OnMessage("Alice-Realm", body(F.NOW + 40000)), false, "far future")
    eq(W.OnMessage("Alice-Realm", body(F.NOW + 10, "Hardcore")), false, "realm key differs")
    eq(W.OnMessage("Alice-Realm", "1;nope;" .. (F.NOW + 10) .. ";1453;;" .. W.RealmKey()), false, "unknown type")
    eq(W.OnMessage("Alice-Realm", "1;head;x;1453;;PvP"), false, "not a number")
    eq(banner(ns), nil)
    -- through the real guild lane: the first one wins, the rest of the window is quiet
    for _, f in ipairs(assert(ns.Codec.Frames("W", "abcd1234", body(F.NOW + 10)))) do ns.Comm.OnAddonMsg("TorporSim", f, "GUILD", "Alice-Realm") end
    local b = assert(banner(ns), "relayed banner"); eq(b.who, "alice")
    assert(ns.Calls.Line(b, F.NOW):find("seen by alice", 1, true), ns.Calls.Line(b, F.NOW))
    eq(W.OnMessage("Cy-Realm", body(F.NOW + 12)), false, "one per window from all senders")
end

function T.test_lockdown_and_secret_restriction_no_send()
    local ns, W = setup()
    F.lock = true
    W.OnYell("the dragon is slain", "Town Herald"); ns.Comm.Pump()
    eq(wframes(), 0, "lockdown: no frame queued"); assert(banner(ns), "the banner still shows for me")
    ns, W = setup()
    F.restricted = F.Mock.SECRET
    W.OnYell("the dragon is slain", "Town Herald"); ns.Comm.Pump()
    eq(wframes(), 0, "secret restriction counts as restricted")
end

function T.test_queued_W_expires()
    local ns, W = setup()
    F.combat = true
    W.OnYell("the dragon is slain", "Town Herald"); ns.Comm.Pump(F.clock); eq(wframes(), 0, "held in combat")
    F.combat = false
    ns.Comm.Pump(F.clock + 40); eq(wframes(), 0, "older than 30 s: discarded"); eq(ns.Comm.QueueSize(), 0)
end

function T.test_buff_clock_and_chip()
    local ns, W = setup()
    F.auras[7] = { auraInstanceID = 7, spellId = 90002, duration = 3600, expirationTime = F.clock + 1800 }
    F.auras[8] = { auraInstanceID = 8, spellId = 12345, duration = 600, expirationTime = F.clock + 600 }
    W.ScanClock()
    local e = _G.TorporSimDB.chars[W.Key()]
    eq(e.wbuffs[90002].expiresAt, F.NOW + 1800); eq(e.wbuffs[12345], nil, "untracked")
    eq(W.Chip(e, F.NOW), "World buffs 30 min")
    eq(W.Chip(e, F.NOW + 2000), "World buffs expired")
    eq(W.Chip({}, F.NOW), nil)
    F.auras = {}; W.ScanClock(); eq(next(e.wbuffs), nil, "a gone buff is removed")
    F.combat = true; F.auras[7] = { spellId = 90002, duration = 3600, expirationTime = F.clock + 100 }; W.ScanClock()
    eq(next(e.wbuffs), nil, "never written in combat")
end

function T.test_calendar_log_and_tools()
    local ns, W = setup()
    W.OnMessage("Alice-Realm", "1;chief;" .. (F.NOW + 6) .. ";1453;;" .. W.RealmKey())
    local ev = W.CalEvents()
    eq(#ev, 1); eq(ev[1].start, F.NOW + 6); eq(ev[1].title, "Warchief dropped in Capital 1453"); eq(ev[1].desc, "seen by alice")
    assert(loadfile(F.Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    assert(loadfile(F.Mock.addon_dir .. "/WorldBuffs.lua"))("TorporSim", ns) -- registers its tools now that the registry exists
    local st = ns.Tools.reg["wbuff.status"].run({})
    eq(st.types, 2); eq(#ns.Tools.reg["wbuff.log"].run({}), 1)
end

function T.test_no_forbidden_glyphs()
    local ns, W = setup()
    W.OnYell("the dragon is slain", "Town Herald")
    local lines = { ns.Calls.Line(banner(ns), F.NOW), ns.Calls.Line(banner(ns), F.NOW + 14), ns.Calls.Line(banner(ns), F.NOW + 40),
        W.Chip({ wbuffs = { [1] = { expiresAt = F.NOW + 99 } } }, F.NOW), W.Chip({ wbuffs = { [1] = { expiresAt = 1 } } }, F.NOW) }
    for _, l in ipairs(lines) do
        for _, g in ipairs({ "\226\156\147", "\226\137\136", "\226\134\146" }) do assert(not l:find(g, 1, true), l) end
    end
end
function T.test_banner_uses_the_banner_clock_when_server_time_differs()
    local ns, W = setup()
    _G.GetServerTime = function() return F.NOW + 120 end -- the PC clock is 2 min behind the realm
    W.OnYell("the dragon is slain", "Town Herald")
    local b = assert(banner(ns), "banner shows despite the skew")
    assert(ns.Calls.Line(b, F.NOW):find("drops in about 14 s", 1, true), ns.Calls.Line(b, F.NOW))
    ns.Comm.Pump(); assert(F.sent[1]:find(";head;" .. (F.NOW + 134) .. ";", 1, true), "the W frame keeps server time")
    W.OnYell("the dragon is slain", "Town Herald")
    assert(ns.Calls.Line(banner(ns), F.NOW):find("drops now", 1, true), "second yell: now")
    _G.GetServerTime = nil
end
function T.test_chars_card_chip_calendar_rows_site_types_and_setting()
    local ns, W = setup({ empty = true })
    -- types from the signed site update kind "wbuff" (the live source)
    assert(ns.Updates.KINDS.wbuff, "site update kind")
    _G.TorporSimDB.site = { items = { wbuff = { id = "w1", ts = F.NOW, d = { types = TYPES } } } }
    eq(#W.Types().list, 2, "types from the site update")
    -- Characters card chip
    assert(loadfile(F.Mock.addon_dir .. "/Chars.lua"))("TorporSim", ns)
    _G.TorporSimDB.chars = { ["Alt-Realm"] = { name = "Alt", realm = "Realm", wbuffs = { [90001] = { type = "head", expiresAt = F.NOW + 7200 } } } }
    local card = ns.Chars.Cards({}, F.NOW)[1]
    eq(card.wbuff, "World buffs 2 h")
    -- the Calendar day list carries the drop log
    W.OnMessage("Alice-Realm", "1;head;" .. (F.NOW + 6) .. ";1453;;" .. W.RealmKey())
    assert(loadfile(F.Mock.addon_dir .. "/GuildData.lua"))("TorporSim", ns)
    local m = ns.GD.CalendarModel({ meta = {} }, F.NOW, {})
    local hit
    for _, r in ipairs(m.rows) do if r.name == "Dragon head dropped in Capital 1453" then hit = r end end
    assert(hit and hit.sub:find("seen by alice", 1, true), "calendar row")
    for _, n in ipairs(m.grid.next) do assert(not tostring(n.ev.title):find("dropped", 1, true), "a log line is not 'Next up'") end
    -- the setting turns the banner off (the log still keeps it)
    assert(loadfile(F.Mock.addon_dir .. "/Settings.lua"))("TorporSim", ns)
    ns.Settings.Set("wbuffAlerts", false)
    W.OnMessage("Alice-Realm", "1;chief;" .. (F.NOW + 6) .. ";1453;;" .. W.RealmKey())
    eq(#W.Log(), 2)
    for _, c in ipairs(ns.Calls.Active(F.NOW)) do assert(c.wb ~= "chief", "no banner with the setting off") end
end
return F.wrap(T)
