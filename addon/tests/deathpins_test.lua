-- F080 death pins: own death pin (local only, from the corpse position), guild death pins (opt-in consent "deathpins", Comm kind "K",
-- held in combat by Comm), non-guild never named, no combat log, John tools.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup()
    local ns = F.setup()
    if not ns.On then -- Wanted.lua owns these in the addon; the Comm fixture does not load it
        local subs = {}
        function ns.On(ev, fn) subs[ev] = subs[ev] or {}; table.insert(subs[ev], fn) end
        function ns.Fire(ev) for _, fn in ipairs(subs[ev] or {}) do fn() end end
    end
    assert(loadfile(F.Mock.addon_dir .. "/Positions.lua"))("TorporSim", ns)
    _G.C_Map = { GetBestMapForUnit = function() return 1429 end, GetMapInfo = function() return { name = "Elwynn Forest", mapType = 3 } end }
    _G.C_DeathInfo = { GetCorpseMapPosition = function() return { GetXY = function() return 0.4, 0.6 end } end }
    _G.GetRealZoneText = function() return "Elwynn Forest" end
    _G.UnitClass = function() return "Mage", "MAGE" end
    _G.UnitLevel = function() return 42 end
    return ns, ns.Positions
end
local function body(age, x, y, m) return string.format("1;%d;m;%d;%d;%d;Elwynn Forest", F.NOW - (age or 0), m or 1429, x or 4000, y or 6000) end
local function recv(ns, from, b) ns.Comm.OnAddonMsg("TorporSim", assert(ns.Codec.Frames("K", "abcd" .. math.random(1000, 9999), b)[1]), "GUILD", from) end

function T.test_consent_text_and_privacy_row_exist()
    local ns = setup()
    assert(ns.Consent.TEXT.deathpins and ns.Consent.TEXT.deathpins:find("Off by default", 1, true))
    local found
    for _, r in ipairs(ns.Consent.PRIVACY_ROWS) do if r[1] == "deathpins" then found = true end end
    assert(found, "Settings > Privacy row")
    eq(ns.Consent.Get("deathpins"), false)
end

function T.test_own_death_pin_is_local_and_needs_no_consent()
    local ns, P = setup()
    assert(P.OnDead())
    local d = P.death
    eq(d.m, 1429); eq(d.x, 4000); eq(d.y, 6000); eq(d.zone, "Elwynn Forest")
    eq(P.Comm_queued, nil)
    ns.Comm.Pump(1000); eq(#F.sent, 0, "nothing leaves without consent")
    local pins = P.DeathPins(1429)
    eq(#pins, 1); eq(pins[1].me, true); eq(pins[1].x, 0.4)
    eq(#P.DeathPins(999), 0, "other map")
    P.OnAlive(); eq(P.death, nil); eq(#P.DeathPins(1429), 0, "cleared on resurrection")
end

function T.test_corpse_api_failures_are_harmless()
    local ns, P = setup()
    _G.C_DeathInfo = nil
    eq(P.OnDead(), false)
    _G.C_DeathInfo = { GetCorpseMapPosition = function() error("secret") end }
    eq(P.OnDead(), false)
    _G.C_DeathInfo = { GetCorpseMapPosition = function() return { GetXY = function() return 0, 0 end } end }
    eq(P.OnDead(), false, "0,0 is no position")
end

function T.test_guild_share_only_with_consent_and_waits_for_combat()
    local ns, P = setup()
    P.OnDead(); ns.Comm.Pump(1000); eq(#F.sent, 0)
    ns.Consent.Set("deathpins", true)
    F.combat = true
    P.OnDead()
    ns.Comm.Pump(1000); eq(#F.sent, 0, "held in combat")
    eq(ns.Comm.QueueSize(), 1)
    F.combat = false
    ns.Comm.Pump(1001); eq(#F.sent, 1, "goes out after combat")
    local f = ns.Codec.Parse(F.sent[1])
    eq(f.kind, "K"); eq(f.body, "1;" .. F.NOW .. ";m;1429;4000;6000;Elwynn Forest")
    ns.Consent.Set("deathpins", false)
    F.sent = {}; P.OnDead(); ns.Comm.Pump(1002); eq(#F.sent, 0)
end

function T.test_receive_guild_pin_needs_consent_and_guild()
    local ns, P = setup()
    recv(ns, "Alice-Realm", body(10)); eq(P.deaths.alice, nil, "no consent")
    ns.Consent.Set("deathpins", true)
    recv(ns, "Alice-Realm", body(10)); assert(P.deaths.alice); eq(P.deaths.alice.who, "Alice")
    recv(ns, "Stranger-Realm", body(10)); eq(P.deaths.stranger, nil, "not in guild")
    recv(ns, "Bob-Realm", "junk"); eq(P.deaths.bob, nil)
    recv(ns, "Cy-Realm", body(1700)); assert(P.deaths.cy, "a pin sent after a long fight is still fine")
    recv(ns, "Dee-Realm", body(P.DEATH_TTL + 5)); eq(P.deaths.dee, nil, "too old")
end

function T.test_guild_pins_drawn_with_ttl_and_cap()
    local ns, P = setup()
    ns.Consent.Set("deathpins", true)
    recv(ns, "Alice-Realm", body(10, 1000, 2000))
    local pins = P.DeathPins(1429, F.NOW)
    eq(#pins, 1); eq(pins[1].who, "Alice"); eq(pins[1].x, 0.1); eq(pins[1].me, nil)
    eq(#P.DeathPins(1429, F.NOW + P.DEATH_TTL + 100), 0, "expired")
    eq(P.deaths.alice, nil, "expired entries are dropped")
    for i = 1, P.MAX_DEATHS + 20 do P.StoreDeath("P" .. i, { t = F.NOW, mode = "m", m = 1429, x = 1, y = 1, zone = "z" }) end
    local n = 0; for _ in pairs(P.deaths) do n = n + 1 end
    assert(n <= P.MAX_DEATHS, "capped")
end

function T.test_no_consent_hides_received_pins()
    local ns, P = setup()
    ns.Consent.Set("deathpins", true)
    recv(ns, "Alice-Realm", body(10))
    ns.Consent.Set("deathpins", false)
    eq(#P.DeathPins(1429, F.NOW), 0, "a No hides what was received")
end

function T.test_non_guild_group_member_label()
    local ns, P = setup()
    eq(P.DeathLabel("Zed-Realm", "WARRIOR", false), "Non-guild WARRIOR")
    eq(P.DeathLabel("Alice-Realm", "MAGE", true), "Alice")
end

function T.test_tooltip_line_and_age()
    local ns, P = setup()
    ns.Consent.Set("deathpins", true)
    recv(ns, "Alice-Realm", body(120))
    eq(P.DeathPins(1429, F.NOW)[1].mins, 2)
end

function T.test_events_registered_without_combat_log()
    local ns, P = setup()
    local seen = {}
    _G.CreateFrame = function() return { RegisterEvent = function(_, e) seen[e] = true end, SetScript = function() end } end
    P.RegisterDeathEvents()
    assert(seen.PLAYER_DEAD and seen.PLAYER_ALIVE and seen.PLAYER_UNGHOST)
    assert(not seen.COMBAT_LOG_EVENT_UNFILTERED, "no combat log")
    _G.CreateFrame = nil
end

function T.test_john_tools()
    local ns, P = setup()
    assert(loadfile(F.Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    P.RegisterTools()
    local TL = ns.Tools
    eq(TL.reg["positions.death_pins"].kind, "read"); eq(TL.reg["positions.death_pins_map"].kind, "action")
    eq(TL.reg["positions.death_pins_map"].args.on.type, "boolean")
    local r = TL.Call("positions.death_pins").r
    eq(r.own, nil); eq(#r.guild, 0); eq(r.sharing, false)
    P.OnDead(); ns.Consent.Set("deathpins", true); recv(ns, "Alice-Realm", body(60))
    r = TL.Call("positions.death_pins").r
    eq(r.own.x, 40); eq(r.own.y, 60); eq(r.sharing, true); eq(#r.guild, 1); eq(r.guild[1].who, "Alice"); eq(r.guild[1].mins, 1)
    eq(TL.Call("positions.death_pins_map", { on = false }).r, false); eq(P.showDeaths, false)
    eq(TL.Call("positions.death_pins_map", { on = true }).r, true); eq(P.showDeaths, true)
    eq(ns.Consent.Get("deathpins"), true, "John never changes consent")
end

function T.test_no_persist_of_other_players_deaths()
    local ns, P = setup()
    ns.Consent.Set("deathpins", true)
    ns.Comm.SyncerFlag = function() return true end
    recv(ns, "Alice-Realm", body(10))
    assert(P.deaths.alice)
    eq(_G.TorporSimDB and _G.TorporSimDB.guildDeaths, nil, "nothing is written to SavedVariables (no reader, consent text does not name it)")
end

function T.test_deathpins_off_empties_received_deaths()
    local ns, P = setup()
    ns.Consent.Set("deathpins", true)
    recv(ns, "Alice-Realm", body(10)); assert(P.deaths.alice)
    ns.Consent.Set("deathpins", false)
    eq(next(P.deaths), nil, "off forgets what was received")
end

function T.test_mins_never_negative()
    local ns, P = setup()
    ns.Consent.Set("deathpins", true)
    recv(ns, "Alice-Realm", body(0))
    P.OnDead()
    for _, p in ipairs(P.DeathPins(1429, F.NOW - 600)) do assert(p.mins >= 0, "mins " .. p.mins) end
end

function T.test_secret_value_in_numeric_block_is_harmless()
    local ns, P = setup()
    local orig = _G.issecretvalue
    _G.issecretvalue = function(v) return v == 0.4 end
    eq(P.OnDead(), false, "a secret coordinate gives no pin")
    _G.issecretvalue = orig
    local mt = { __lt = function() error("secret compare") end, __eq = function() error("secret eq") end, __add = function() error("secret") end }
    local s = setmetatable({}, mt)
    _G.C_DeathInfo = { GetCorpseMapPosition = function() return { GetXY = function() return s, s end } end }
    eq(P.OnDead(), false)
end

function T.test_draw_keeps_own_death_pin_when_guild_map_is_off()
    local ns, P = setup()
    local made = 0
    local stub = {}
    stub.__index = function(t, k)
        if k == "GetWidth" or k == "GetHeight" then return function() return 100 end end
        if k == "GetFrameLevel" then return function() return 1 end end
        return function() return t end
    end
    local function frame() local f = setmetatable({}, stub); return f end
    local shown = 0
    local cv = frame()
    _G.WorldMapFrame = { ScrollContainer = { Child = cv }, IsShown = function() return true end, GetMapID = function() return 1429 end, CreateFontString = function() return frame() end }
    _G.CreateFrame = function() made = made + 1; local f = frame(); f.Show = function() shown = shown + 1 end; return f end
    P.OnDead()
    P.show = false
    P.Draw()
    eq(shown, 1, "own death pin still drawn")
    _G.WorldMapFrame, _G.CreateFrame = nil, nil
end

-- F113: death heat (session-only, anonymous counts per coarse cell, no names), drawn faintly under the dots; John tool; safe-route hint
function T.test_heat_counts_cells_without_names_and_needs_consent_for_guild()
    local ns, P = setup()
    P.OnDead() -- my own death at 0.4, 0.6 counts with no consent
    local h = P.Heat(1429)
    eq(#h, 1); eq(h[1].n, 1); eq(h[1].cx, 4); eq(h[1].cy, 6)
    assert(h[1].who == nil and h[1].e == nil, "counts only, never a name")
    recv(ns, "Alice-Realm", body(10, 4100, 6100)) -- no consent: ignored
    eq(P.Heat(1429)[1].n, 1)
    ns.Consent.Set("deathpins", true)
    recv(ns, "Alice-Realm", body(10, 4100, 6100))
    recv(ns, "Bob-Realm", body(10, 9500, 500))
    h = P.Heat(1429)
    eq(#h, 2); eq(h[1].n, 2, "hottest first"); eq(h[1].cx, 4)
    eq(#P.Heat(999), 0, "other map")
    P.deaths = {} -- the 30 minute pins expire, the counts stay for the session
    eq(P.Heat(1429)[1].n, 2)
    ns.Consent.Set("deathpins", false)
    eq(P.Heat(1429)[1].n, 1, "turning sharing off forgets what guildmates sent")
end

function T.test_heat_is_capped_and_safe_cells()
    local ns, P = setup()
    ns.Consent.Set("deathpins", true)
    for i = 1, 300 do P.AddHeat(1429 + i, 5000, 5000, true) end
    local maps = 0; for _ in pairs(P.heat) do maps = maps + 1 end
    assert(maps <= P.MAX_HEAT_MAPS, "capped")
    P.heat = {}
    P.AddHeat(1429, 5000, 5000, true); P.AddHeat(1429, 5000, 5000, true)
    local safe = P.SafeCells(1429)
    eq(#safe, 99, "10x10 minus the one hot cell"); eq(#P.SafeCells(1430), 100, "no deaths known: nothing to avoid")
end

function T.test_heat_tool_and_toggle()
    local ns, P = setup()
    assert(loadfile(F.Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    P.RegisterTools()
    local TL = ns.Tools
    eq(TL.reg["positions.death_heat"].kind, "read"); eq(TL.reg["positions.death_heat_map"].kind, "action")
    P.OnDead()
    local r = TL.Call("positions.death_heat").r
    eq(r.map, 1429); eq(#r.hot, 1); eq(r.hot[1].n, 1); assert(r.hot[1].who == nil)
    eq(TL.Call("positions.death_heat_map", { on = true }).r, true); eq(P.showHeat, true)
end

return F.wrap(T)
