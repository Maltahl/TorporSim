-- ClassHelp.lua GCD strip + downtime % (F259, spec naowh-combat-hud.md s4 "GCD and downtime tracker", s9 test names).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local st
local function obj()
    local f = { shown = false, scripts = {}, ev = {} }
    setmetatable(f, { __index = function(t, k) if type(k) == "string" and k:match("^%u") then return function() end end end })
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:IsShown() return self.shown end
    function f:SetScript(n, fn) self.scripts[n] = fn end
    function f:HookScript(n, fn) self.scripts[n] = fn end
    function f:RegisterEvent(e) self.ev[e] = true end
    function f:UnregisterEvent(e) self.ev[e] = nil end
    function f:CreateTexture() return obj() end
    function f:CreateFontString() return obj() end
    return f
end
local function setup(o)
    Mock.reset()
    st = { t = 100, class = "MAGE", combat = false, onGCD = true, dur = 1.5, secret = false, said = {} }
    for k, v in pairs(o or {}) do st[k] = v end
    _G.GetTime = function() return st.t end
    _G.UnitClass = function() return "X", st.class end
    _G.InCombatLockdown = function() return st.combat end
    _G.issecretvalue = function(v) return st.secret and v == "SECRET" end
    _G.C_Spell = {
        GetSpellCooldown = function(id)
            st.probed = id
            if st.noCd then return nil end
            return { startTime = st.t, duration = st.secret and "SECRET" or (st.onGCD and st.dur or 0), isOnGCD = st.onGCD }
        end,
        GetSpellTexture = function(id) return id end,
    }
    _G.CreateFrame = function() return obj() end
    _G.UIParent = obj()
    _G.print = function(m) st.said[#st.said + 1] = m end
    _G.TorporSimDB = { hud = { gcd = { on = true } } }
    _G.TorporSimCharDB = {}
    local ns = Mock.load("ClassHelp")
    return ns.ClassHelp.Gcd, ns
end
local function at(t) st.t = t end
local function ev(G, e, spell, t) if t then at(t) end; G.OnEvent(e, "player", "guid", spell) end
local function near(a, b) return math.abs(a - b) < 1e-6 end

function T.test_gcd_ignores_casts_5s_after_login()
    local G = setup()
    ev(G, "PLAYER_ENTERING_WORLD", nil, 100)
    ev(G, "UNIT_SPELLCAST_SUCCEEDED", 133, 103)
    assert(#G.strip == 0, "cast inside the 5 s login window was kept")
    ev(G, "UNIT_SPELLCAST_SUCCEEDED", 133, 105.5)
    assert(#G.strip == 1)
end

function T.test_gcd_channel_ticks_skipped()
    local G = setup()
    ev(G, "UNIT_SPELLCAST_CHANNEL_START", 5143, 110)
    ev(G, "UNIT_SPELLCAST_SUCCEEDED", 5143, 110.01)
    ev(G, "UNIT_SPELLCAST_SUCCEEDED", 5143, 111)
    ev(G, "UNIT_SPELLCAST_SUCCEEDED", 5143, 112)
    assert(#G.strip == 1, "channel ticks became icons: " .. #G.strip)
    ev(G, "UNIT_SPELLCAST_CHANNEL_STOP", 5143, 113)
    ev(G, "UNIT_SPELLCAST_SUCCEEDED", 5143, 114)
    assert(#G.strip == 2, "a new cast after the channel ended was dropped")
end

function T.test_gcd_update_stops_when_empty()
    local G = setup()
    ev(G, "UNIT_SPELLCAST_SUCCEEDED", 133, 110)
    assert(G.ticking, "strip with an icon must tick")
    at(113); G.Tick()
    assert(G.ticking and #G.strip == 1)
    at(114.5); G.Tick()
    assert(#G.strip == 0 and not G.ticking, "OnUpdate kept running with an empty strip")
end

function T.test_casts_within_quarter_second_stack_into_lanes()
    local G = setup()
    ev(G, "UNIT_SPELLCAST_SUCCEEDED", 133, 110)
    ev(G, "UNIT_SPELLCAST_SUCCEEDED", 2136, 110.1)
    ev(G, "UNIT_SPELLCAST_SUCCEEDED", 116, 111)
    assert(G.strip[1].lane == 1 and G.strip[2].lane == 2 and G.strip[3].lane == 1)
end

function T.test_downtime_instants_and_casts()
    local G = setup()
    ev(G, "PLAYER_REGEN_DISABLED", nil, 200); st.combat = true
    ev(G, "UNIT_SPELLCAST_SUCCEEDED", 133, 200)    -- instant: 200-201.5
    ev(G, "UNIT_SPELLCAST_SUCCEEDED", 133, 201.5)  -- 201.5-203
    ev(G, "UNIT_SPELLCAST_START", 116, 210)        -- cast 210-212.5 (GCD inside it)
    st.onGCD = false
    ev(G, "UNIT_SPELLCAST_SUCCEEDED", 116, 212.5)
    st.combat = false
    ev(G, "PLAYER_REGEN_ENABLED", nil, 230)
    local f = G.Last()
    assert(f and near(f.dur, 30) and near(f.active, 5.5), "dur/active " .. tostring(f and f.dur) .. "/" .. tostring(f and f.active))
    assert(f.pct == 18 and f.casts == 3, "pct " .. tostring(f.pct) .. " casts " .. tostring(f.casts))
end

-- a key pressed again mid-cast fires UNIT_SPELLCAST_FAILED with its own castGUID ("Another action is in progress"): not our cast
function T.test_spam_failed_mid_cast_keeps_the_cast()
    local G = setup()
    ev(G, "PLAYER_REGEN_DISABLED", nil, 200)
    at(200); G.OnEvent("UNIT_SPELLCAST_START", "player", "cast-1", 116)
    st.onGCD = false
    at(200.5); G.OnEvent("UNIT_SPELLCAST_FAILED", "player", "cast-2", 116)
    at(203); G.OnEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", 116)
    ev(G, "PLAYER_REGEN_ENABLED", nil, 220)
    assert(near(G.Last().active, 3), "active " .. G.Last().active)
end

function T.test_off_gcd_spell_adds_no_activity()
    local G = setup({ onGCD = false })
    ev(G, "PLAYER_REGEN_DISABLED", nil, 200)
    ev(G, "UNIT_SPELLCAST_SUCCEEDED", 75, 201) -- Auto Shot: on the strip, never "active"
    ev(G, "PLAYER_REGEN_ENABLED", nil, 225)
    assert(#G.strip == 1 and G.Last().active == 0)
end

function T.test_precombat_cast_clipped_to_fight()
    local G = setup()
    ev(G, "UNIT_SPELLCAST_START", 116, 199)
    ev(G, "PLAYER_REGEN_DISABLED", nil, 200)
    ev(G, "UNIT_SPELLCAST_SUCCEEDED", 116, 201.5)
    ev(G, "PLAYER_REGEN_ENABLED", nil, 220)
    assert(near(G.Last().active, 1.5), "active " .. G.Last().active)
end

function T.test_gcd_length_probe_and_fallbacks()
    local G = setup({ dur = 1.2 })
    assert(G.Len() == 1.2 and st.probed == 133, "mage probes Fireball")
    G = setup({ secret = true })
    assert(G.Len() == 1.5, "secret duration falls back to 1.5")
    G = setup({ class = "ROGUE", noCd = true })
    assert(G.Len() == 1.0 and st.probed == 1752, "rogue: Sinister Strike, 1 s")
    local n = 0
    for _ in pairs(G.BASE) do n = n + 1 end
    assert(n == 9, "a baseline spell for every class")
end

function T.test_summary_line_only_after_20s_fights()
    local G = setup()
    ev(G, "PLAYER_REGEN_DISABLED", nil, 200); ev(G, "PLAYER_REGEN_ENABLED", nil, 210)
    assert(#st.said == 0, "summary after a 10 s fight")
    ev(G, "PLAYER_REGEN_DISABLED", nil, 300); ev(G, "UNIT_SPELLCAST_SUCCEEDED", 133, 300); ev(G, "PLAYER_REGEN_ENABLED", nil, 330)
    assert(#st.said == 1 and st.said[1]:find("active 5%% of 30 s", 1, false), tostring(st.said[1]))
    _G.TorporSimDB.hud.gcd.summary = false
    ev(G, "PLAYER_REGEN_DISABLED", nil, 400); ev(G, "PLAYER_REGEN_ENABLED", nil, 430)
    assert(#st.said == 1, "summary off still printed")
end

function T.test_fights_kept_newest_first_capped()
    local G = setup()
    for i = 1, 12 do ev(G, "PLAYER_REGEN_DISABLED", nil, 1000 + i * 100); ev(G, "PLAYER_REGEN_ENABLED", nil, 1000 + i * 100 + i) end
    local l = G.Fights()
    assert(#l == G.KEEP and near(l[1].dur, 12) and near(l[2].dur, 11))
end

function T.test_off_records_nothing()
    local G = setup()
    _G.TorporSimDB.hud.gcd.on = false
    ev(G, "PLAYER_REGEN_DISABLED", nil, 200); ev(G, "UNIT_SPELLCAST_SUCCEEDED", 133, 201); ev(G, "PLAYER_REGEN_ENABLED", nil, 230)
    assert(#G.strip == 0 and G.Last() == nil)
end

function T.test_john_tools_registered()
    local _, ns = setup()
    local loaded = Mock.load("ClassHelp", "Tools")
    loaded.ClassHelp.Gcd.RegisterTools()
    local TL = loaded.Tools
    assert(TL.reg["gcd.fights"] and TL.reg["gcd.fights"].kind == "read")
    assert(TL.reg["gcd.toggle"] and TL.reg["gcd.toggle"].kind == "prepare")
    local G = loaded.ClassHelp.Gcd
    ev(G, "PLAYER_REGEN_DISABLED", nil, 200); ev(G, "PLAYER_REGEN_ENABLED", nil, 230)
    local r = TL.reg["gcd.fights"].run({ n = 1 })
    assert(#r == 1 and r[1].pct == 0 and r[1].dur == 30, "fights tool result")
    local p = TL.reg["gcd.toggle"].run({})
    assert(p.label:find("Turn off") and type(p.click) == "function")
    p.click()
    assert(_G.TorporSimDB.hud.gcd.on == false)
    assert(ns) -- first load unused
end

return T
