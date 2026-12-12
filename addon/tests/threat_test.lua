-- Threat.lua (F199, spec naowh-threat-meter.md s9): mob pick, group read, F295 readers on secrets, aggro line, warning, coalescing,
-- follow ticker, run-window lines and the /tsim probe threat log. Fake secrets carry their real value; comparing one errors.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local SEC = {}
local function boom() error("attempt to compare/arith a secret (mock)", 2) end
for _, k in ipairs({ "__lt", "__le", "__add", "__sub", "__mul", "__div", "__unm", "__concat", "__eq", "__len" }) do SEC[k] = boom end
local function secret(v) return setmetatable({ v = v }, SEC) end
local function real(v) if getmetatable(v) == SEC then return rawget(v, "v") end return v end
local fake

local function setup(opts)
    opts = opts or {}
    Mock.reset()
    fake = { units = {}, combat = false, sounds = 0, reads = 0, timers = {}, tickers = {}, frames = {}, group = 0, raid = false,
        threat = {}, restricted = false, form = nil, role = "DAMAGER", isUnit = {} }
    local function U(u) return fake.units[u] end
    _G.issecretvalue = function(v) return getmetatable(v) == SEC end
    _G.GetTime = function() return 0 end
    _G.InCombatLockdown = function() return fake.combat end
    _G.UnitAffectingCombat = function(u) return fake.combat and U(u) ~= nil end
    _G.UnitExists = function(u) return U(u) ~= nil end
    _G.UnitCanAttack = function(_, u) return U(u) ~= nil and U(u).hostile or false end
    _G.UnitGUID = function(u) return U(u) and U(u).guid end
    _G.UnitName = function(u) return U(u) and U(u).name or u end
    _G.UnitClass = function(u) return "Warrior", U(u) and U(u).class or "WARRIOR" end
    _G.UnitIsUnit = function(a, b) local k = a .. "|" .. b; if fake.isUnit[k] ~= nil then return fake.isUnit[k] end return a == b end
    _G.GetNumGroupMembers = function() return fake.group end
    _G.IsInRaid = function() return fake.raid end
    _G.UnitGroupRolesAssigned = function() return fake.role end
    _G.GetNumShapeshiftForms = function() return fake.form and 1 or 0 end
    _G.GetShapeshiftFormInfo = function() return "icon", true, true, fake.form end
    _G.UnitDetailedThreatSituation = function(u, mob)
        fake.reads = fake.reads + 1
        fake.readUnits = fake.readUnits or {}; fake.readUnits[u] = true
        local t = fake.threat[u]
        if not t or not U(mob) then return nil end
        local function w(k, v) if t.secret == true or t.secret == k then return secret(v) end return v end
        return w("tank", t.tank or false), w("status", t.status or 0), w("scaled", t.scaled), w("raw", t.raw or t.scaled), w("val", t.val)
    end
    _G.UnitThreatSituation = function() return 0 end
    _G.C_RestrictedActions = { GetAddOnRestrictionState = function() return fake.restricted and 1 or 0 end }
    _G.Enum = { AddOnRestrictionType = { Combat = 0, Encounter = 1 } }
    _G.PlaySound = function() fake.sounds = fake.sounds + 1 end
    _G.SOUNDKIT = { RAID_WARNING = 8959 }
    _G.C_Timer = {
        After = function(_, fn) fake.timers[#fake.timers + 1] = fn end,
        NewTicker = function(_, fn) local tk = { fn = fn }; function tk:Cancel() self.cancelled = true end; fake.tickers[#fake.tickers + 1] = tk; return tk end,
    }
    _G.CreateFrame = function()
        local f = { ev = {} }
        function f:RegisterEvent(e) self.ev[e] = true end
        function f:UnregisterEvent(e) self.ev[e] = nil end
        function f:UnregisterAllEvents() self.ev = {} end
        function f:SetScript(_, fn) self.fn = fn end
        fake.frames[#fake.frames + 1] = f
        return f
    end
    _G.TorporSimCharDB = { threat = opts.db }
    local ns = Mock.load("Tools", "Diagnostics", "Threat")
    fake.frames = {} -- only frames made after load count (Diagnostics makes its own at load)
    ns.Secrets = not opts.noReaders and {
        Number = function(v) fake.readerCalls = (fake.readerCalls or 0) + 1; if fake.readerUnknown then return nil end return real(v) end,
        Large = function(v) fake.readerCalls = (fake.readerCalls or 0) + 1; if fake.readerUnknown then return nil end return real(v) end,
        Select = function(flag, a, b) if real(flag) then return secret(a) end return secret(b) end,
        IsOn = function() return true end,
    } or nil
    return ns.Threat, ns
end
local function flush() local t = fake.timers; fake.timers = {}; for _, fn in ipairs(t) do fn() end end
local function events() local n = 0; for _, f in ipairs(fake.frames) do for e in pairs(f.ev) do if e ~= "PLAYER_LOGIN" then n = n + 1 end end end return n end
local function threatEvents() for _, f in ipairs(fake.frames) do if f.ev.UNIT_THREAT_LIST_UPDATE then return f end end end
local function hostile(u, guid) fake.units[u] = { hostile = true, guid = guid or "Creature-0-1-2-3-448-0000AB", name = "Hogger" } end
local function party(n) fake.group = n; fake.units.player = { name = "Me" }; for i = 1, n - 1 do fake.units["party" .. i] = { name = "P" .. i } end end
local function rows(st) local out = {}; for _, r in ipairs(st.rows) do if not r.line then out[#out + 1] = r end end return out end

function T.test_off_registers_nothing()
    local TH = setup()
    assert(not TH.On())
    assert(events() == 0, "off: no events")
    TH.Event("PLAYER_TARGET_CHANGED"); flush()
    assert(#TH.Lines() == 0 and TH.State() == nil)
end

function T.test_on_registers_and_off_unregisters()
    local TH = setup()
    party(1); hostile("target")
    TH.SetOn(true)
    assert(threatEvents(), "mob present: threat events on")
    TH.SetOn(false)
    assert(events() == 0, "off: all events gone")
    TH.Dirty(); flush()
    assert(TH.State() == nil, "a stale queued refresh does not come back")
end

function T.test_target_then_targettarget()
    local TH = setup({ db = { on = true } })
    party(1)
    fake.units.target = { name = "Tank", guid = "Player-1" }
    hostile("targettarget")
    TH.Pick()
    assert(TH.Mob() == "targettarget")
    assert(#fake.tickers == 0, "no ticker out of combat")
    fake.combat = true
    TH.Pick()
    assert(#fake.tickers == 1 and not fake.tickers[1].cancelled, "follow ticker in combat")
end

function T.test_ticker_stops_on_direct_target()
    local TH = setup({ db = { on = true } })
    party(1); fake.combat = true
    fake.units.target = { name = "Tank", guid = "Player-1" }
    hostile("targettarget")
    TH.Pick()
    hostile("target")
    TH.Pick()
    assert(TH.Mob() == "target" and fake.tickers[1].cancelled)
end

function T.test_sort_stable_on_ties()
    local TH = setup({ db = { on = true } })
    party(3); hostile("target")
    fake.threat = { player = { scaled = 50, val = 500 }, party1 = { scaled = 50, val = 500 }, party2 = { scaled = 100, val = 1000, tank = true } }
    for _ = 1, 3 do
        local r = rows(TH.Refresh())
        assert(r[1].unit == "party2" and r[2].unit == "player" and r[3].unit == "party1", r[2].unit)
    end
end

function T.test_aggro_line_value()
    local TH = setup({ db = { on = true } })
    party(2); hostile("target")
    fake.threat = { player = { scaled = 90, val = 900 }, party1 = { scaled = 100, val = 1000, tank = true } }
    local st = TH.Refresh()
    local line
    for _, r in ipairs(st.rows) do if r.line then line = r end end
    assert(line and line.val == 1000 and line.pct == 100 and line.rank == nil, "aggro line at 1000")
    assert(st.pullAt == 1000 and st.mine == 90)
end

function T.test_no_aggro_line_when_tanking()
    local TH = setup({ db = { on = true } })
    party(1); hostile("target")
    fake.threat = { player = { scaled = 100, val = 900, tank = true } }
    for _, r in ipairs(TH.Refresh().rows) do assert(not r.line) end
end

function T.test_secret_value_read_via_reader()
    local TH = setup({ db = { on = true } })
    party(3); hostile("target")
    fake.threat = { player = { scaled = 40, val = 400 }, party1 = { scaled = 100, val = 1000, tank = true }, party2 = { scaled = 64, val = 640, secret = "scaled" } }
    local r = rows(TH.Refresh())
    assert(#r == 3)
    for _, x in ipairs(r) do if x.unit == "party2" then assert(x.pct == 64, tostring(x.pct)) end end
end

function T.test_secret_tanking_flag_via_select()
    local TH = setup({ db = { on = true } })
    party(2); hostile("target")
    fake.threat = { player = { scaled = 30, val = 300 }, party1 = { scaled = 100, val = 1000, tank = true, secret = "tank" } }
    local r = rows(TH.Refresh())
    assert(r[1].unit == "party1" and r[1].tank == true)
end

function T.test_secret_unit_skipped()
    local TH = setup({ db = { on = true }, noReaders = true })
    party(3); hostile("target")
    fake.threat = { player = { scaled = 40, val = 400 }, party1 = { scaled = 100, val = 1000, tank = true }, party2 = { scaled = 64, val = 640, secret = true } }
    assert(#rows(TH.Refresh()) == 2)
    -- reader on but unknown: same
    TH = setup({ db = { on = true } }); fake.readerUnknown = true
    party(3); hostile("target")
    fake.threat = { player = { scaled = 40, val = 400 }, party1 = { scaled = 100, val = 1000, tank = true }, party2 = { scaled = 64, val = 640, secret = true } }
    assert(#rows(TH.Refresh()) == 2)
end

function T.test_all_secret_shows_hidden_note()
    local TH = setup({ db = { on = true }, noReaders = true })
    party(2); hostile("target"); fake.restricted = true; fake.combat = true
    fake.threat = { player = { scaled = 40, val = 400, secret = true }, party1 = { scaled = 100, val = 1000, secret = true } }
    local st = TH.Refresh()
    assert(#st.rows == 0 and st.hidden)
    local L = TH.Lines()
    assert(#L == 1 and L[1][1]:find("hidden"), L[1] and L[1][1])
end

function T.test_zero_threat_not_listed()
    local TH = setup({ db = { on = true } })
    party(2); hostile("target")
    fake.threat = { player = { scaled = 0, val = 0 }, party1 = { scaled = 100, val = 1000, tank = true } }
    assert(#rows(TH.Refresh()) == 1)
end

function T.test_warn_once_and_rearm()
    local TH = setup({ db = { on = true } })
    party(2); hostile("target")
    for _, p in ipairs({ 85, 92, 95, 80, 91 }) do
        fake.threat = { player = { scaled = p, val = p * 10 }, party1 = { scaled = 100, val = 1000, tank = true } }
        TH.Refresh()
    end
    assert(fake.sounds == 2, fake.sounds)
end

function T.test_new_mob_rearms()
    local TH = setup({ db = { on = true } })
    party(2); hostile("target")
    fake.threat = { player = { scaled = 95, val = 950 }, party1 = { scaled = 100, val = 1000, tank = true } }
    TH.Refresh(); TH.Refresh()
    hostile("target", "Creature-0-1-2-3-449-0000AC")
    TH.Refresh()
    assert(fake.sounds == 2, fake.sounds)
end

function T.test_tank_form_skips_warning()
    local TH = setup({ db = { on = true } })
    party(2); hostile("target"); fake.form = 5487 -- Bear Form
    fake.threat = { player = { scaled = 95, val = 950 }, party1 = { scaled = 100, val = 1000, tank = true } }
    TH.Refresh()
    assert(fake.sounds == 0)
    fake.form = nil; fake.role = "TANK"; TH.Refresh()
    assert(fake.sounds == 0)
end

function T.test_coalesce_burst()
    local TH = setup({ db = { on = true } })
    party(1); hostile("target")
    fake.threat = { player = { scaled = 10, val = 100 } }
    TH.Pick(); flush()
    local n = 0
    local real = TH.Refresh
    TH.Refresh = function() n = n + 1; return real() end
    for _ = 1, 30 do TH.Event("UNIT_THREAT_LIST_UPDATE", "target") end
    flush()
    TH.Refresh = real
    assert(n == 1, n)
end

function T.test_other_mob_event_ignored()
    local TH = setup({ db = { on = true } })
    party(1); hostile("target"); TH.Pick(); flush()
    fake.isUnit["nameplate3|target"] = false
    TH.Event("UNIT_THREAT_LIST_UPDATE", "nameplate3")
    assert(#fake.timers == 0)
    TH.Event("UNIT_THREAT_LIST_UPDATE", secret("nameplate3")) -- secret arg: refresh anyway
    assert(#fake.timers == 1)
end

function T.test_pets_hidden()
    local TH = setup({ db = { on = true, pets = false } })
    party(3); hostile("target"); fake.units.pet = { name = "Wolf" }; fake.units.partypet1 = { name = "Imp" }
    fake.threat = { player = { scaled = 10, val = 100 }, pet = { scaled = 5, val = 50 } }
    TH.Refresh()
    assert(not fake.readUnits.pet and not fake.readUnits.partypet1, "pet slots never read")
    TH.Set("pets", true); TH.Refresh()
    assert(fake.readUnits.pet)
end

function T.test_raid_reads_raid_tokens()
    local TH = setup({ db = { on = true } })
    fake.raid = true; fake.group = 3; hostile("target")
    for i = 1, 3 do fake.units["raid" .. i] = { name = "R" .. i } end
    TH.Refresh()
    assert(fake.readUnits.raid3 and not fake.readUnits.raid4 and not fake.readUnits.party1)
end

-- in a raid the player is a raidN token: the warning, "you N% to pull" and the aggro line still find you
function T.test_raid_finds_you()
    local TH = setup({ db = { on = true, pets = false } })
    fake.raid = true; fake.group = 2; hostile("target")
    fake.units.raid1 = { name = "Tank" }; fake.units.raid2 = { name = "Me" }
    fake.isUnit["raid2|player"] = true
    fake.threat = { raid1 = { scaled = 100, val = 1000, tank = true }, raid2 = { scaled = 95, val = 950 } }
    local st = TH.Refresh()
    assert(st.mine == 95 and st.pullAt == 1000, "you found in the raid")
    assert(fake.sounds == 1, "warning fires in a raid")
    fake.combat = true; TH.Refresh()
    local you = false
    for _, l in ipairs(TH.Lines()) do if l[1]:find("You") then you = true end end
    assert(you, "your row reads You")
end

function T.test_lines_for_run_window()
    local TH = setup({ db = { on = true } })
    party(2); hostile("target")
    fake.threat = { player = { scaled = 90, val = 900 }, party1 = { scaled = 100, val = 1000, tank = true } }
    fake.combat = true
    TH.Refresh()
    local L = TH.Lines()
    assert(L[1][1]:find("Threat") and L[1][1]:find("90"), L[1][1]) -- head: your % to pulling
    local bars = 0
    for _, l in ipairs(L) do if l.threat then bars = bars + 1 end end
    assert(bars == 3, "two members + the aggro line carry a bar share") -- P1 1000, Me 900, line 1000
    assert(#L <= 1 + TH.Get("rows") + 1)
end

function T.test_lines_hidden_out_of_combat_in_combat_mode()
    local TH = setup({ db = { on = true, show = "combat" } })
    party(1); hostile("target")
    fake.threat = { player = { scaled = 10, val = 100 } }
    fake.combat = false; fake.units.target.combat = false
    _G.UnitAffectingCombat = function() return false end
    TH.Refresh()
    assert(#TH.Lines() == 0)
end

function T.test_probe_logs_secret_flags()
    local _, ns = setup({ db = { on = false } })
    party(1); hostile("target")
    fake.threat = { player = { scaled = 64, val = 640, secret = "val" } }
    local D = ns.Diagnostics
    local rec = D.ThreatProbeOnce("player", "target")
    assert(rec.val == "secret" and rec.scaled == 64 and rec.restrict, "secret flag per return")
    D.ThreatProbeLog(rec)
    local log = _G.TorporSimDB.diagnostics.threat
    assert(#log == 1 and log[1].unit == "player")
end

function T.test_tools_registered()
    local TH, ns = setup({ db = { on = true } })
    party(2); hostile("target")
    fake.threat = { player = { scaled = 90, val = 900 }, party1 = { scaled = 100, val = 1000, tank = true } }
    for _, n in ipairs({ "threat.list", "threat.status", "threat.set_on", "threat.set_warn" }) do assert(ns.Tools.reg[n], n) end
    local r = ns.Tools.Call("threat.list")
    assert(r.ok and #r.r.rows == 2 and r.r.pull_at == 1000, "list")
    r = ns.Tools.Call("threat.set_warn", { pct = 80 })
    assert(r.ok and TH.Get("alarmPct") == 80)
    r = ns.Tools.Call("threat.set_on", { on = false })
    assert(r.ok and not TH.On())
end

return Mock.sandbox(T)
