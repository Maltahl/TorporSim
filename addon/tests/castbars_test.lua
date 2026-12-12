-- CastBars.lua (F326 + merged F256): our cast bars replace PlayerCastingBarFrame, TargetFrameSpellBar and FocusFrameSpellBar.
-- Specs: plater-unit-frames.md s2 (cast bars as sinks), plater-nameplates.md 3b (cast bar), naowh-combat-hud.md s4 "Focus cast bar".
-- Runs on the widget layer (wow_frames.lua). In combat a non-player cast is Mock.SECRET: any Lua compare/arith on it fails the test.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W, C, kick
-- C[unit] = { name, tex, s, e (ms), notInt, channel, spell }
local function setup(opts)
    opts = opts or {}
    Mock.reset()
    _G.TorporSimDB = opts.db or {}
    for k in pairs(_G) do if type(k) == "string" and (k:find("^TorporSimCB_") or k:find("^TorporSimOptCB_")) then _G[k] = nil end end
    W = dofile(here .. "/wow_frames.lua").install()
    _G.print = function() end
    C, kick = {}, { known = { [1766] = true }, rem = nil }
    local function sec(u, v) if Mock.combat and u ~= "player" then return Mock.SECRET end return v end
    _G.InCombatLockdown = function() return Mock.combat end
    _G.UnitExists = function(u) return u == "player" or C[u] ~= nil or u == "target" or u == "focus" end
    _G.UnitClass = function() return "Rogue", opts.class or "ROGUE" end
    local function info(u, ch)
        local c = C[u]
        if not c or (c.channel or false) ~= ch then return nil end
        return sec(u, c.name), sec(u, c.name), sec(u, c.tex), sec(u, c.s), sec(u, c.e), false, "cast-1", sec(u, c.notInt), sec(u, c.spell)
    end
    _G.UnitCastingInfo = function(u) return info(u, false) end
    _G.UnitChannelInfo = function(u) local a, b, c, d, e, f, _, h, i = info(u, true); return a, b, c, d, e, f, h, i end
    local function dur(u, ch) local c = C[u]; if c and (c.channel or false) == ch then return sec(u, { dur = u }) end end
    _G.UnitCastingDuration = function(u) return dur(u, false) end
    _G.UnitChannelDuration = function(u) return dur(u, true) end
    _G.C_SpellBook = { IsSpellKnown = function(id) return kick.known[id] == true end }
    _G.C_Spell = { GetSpellCooldownDuration = function(id)
        kick.asked = id
        if kick.rem == nil then return nil end
        return { GetRemainingDuration = function() return Mock.combat and kick.secret and Mock.SECRET or kick.rem end }
    end }
    _G.C_CurveUtil = { EvaluateColorValueFromBoolean = function(b, t, f) kick.curve = (kick.curve or 0) + 1; return rawequal(b, Mock.SECRET) and t or (b and t or f) end }
    _G.C_UI = { Reload = function() _G.reloaded = true end }
    _G.reloaded = nil
    _G.Enum = _G.Enum or {}
    _G.Enum.StatusBarTimerDirection = { ElapsedTime = 0, RemainingTime = 1 }
    for _, n in ipairs({ "PlayerCastingBarFrame", "TargetFrameSpellBar", "FocusFrameSpellBar" }) do
        local f = W.CreateFrame("StatusBar", n, _G.UIParent)
        f:SetSize(200, 14); f:SetPoint("CENTER"); f:RegisterEvent("UNIT_SPELLCAST_START")
    end
    Mock.combat = opts.combat or false
    local ns = Mock.load("Secrets", "Settings", "Swap", "Arrange", "Tools", "CastBars")
    W.Fire("ADDON_LOADED", "TorporSim")
    W.Fire("PLAYER_LOGIN")
    return ns, ns.CastBars
end
local function bar(u) return _G["TorporSimCB_" .. u] end
local function cast(u, c, ev) C[u] = c; W.Fire(ev or (c.channel and "UNIT_SPELLCAST_CHANNEL_START" or "UNIT_SPELLCAST_START"), u, "cast-1", c.spell) end
local function now() return math.floor(_G.GetTime() * 1000) end

function T.test_default_on_for_new_install_off_for_upgrade()
    local _, CB = setup()
    eq(CB.On(), true, "new install")
    assert(bar("player") and bar("target") and bar("focus"), "three bars")
    _, CB = setup({ db = { lastSeenVersion = "4.19.5" } })
    eq(CB.On(), false, "upgrade: off until switched on")
    assert(not bar("player"), "off: nothing made")
    eq(_G.PlayerCastingBarFrame:GetAlpha(), 1, "off: Blizzard's untouched")
end

function T.test_blizzard_parked_not_unregistered()
    setup()
    for _, n in ipairs({ "PlayerCastingBarFrame", "TargetFrameSpellBar", "FocusFrameSpellBar" }) do
        eq(_G[n]:GetAlpha(), 0, n .. " alpha"); eq(_G[n]:IsVisible(), false, n .. " parked")
        eq(_G[n]:IsEventRegistered("UNIT_SPELLCAST_START"), true, n .. " events kept")
    end
end

function T.test_login_in_combat_parks_after_combat()
    setup({ combat = true })
    eq(_G.PlayerCastingBarFrame:GetAlpha(), 1, "in combat: Blizzard's left alone")
    Mock.combat = false; W.Fire("PLAYER_REGEN_ENABLED")
    eq(_G.PlayerCastingBarFrame:GetAlpha(), 0, "parked after combat")
end

function T.test_player_cast_plain_with_latency_zone()
    local _, CB = setup()
    W.Fire("UNIT_SPELLCAST_SENT", "player", "", "cast-1", 403)
    W.Advance(0.1)
    local t = now()
    cast("player", { name = "Lightning Bolt", tex = 136048, s = t, e = t + 2000, spell = 403 })
    local b = bar("player")
    assert(b:IsShown(), "shown")
    eq(b.name:GetText(), "Lightning Bolt")
    W.Advance(1)
    local v = b.bar:GetValue()
    assert(v > 0.45 and v < 0.55, "half way: " .. v)
    assert(b.lat:IsShown(), "latency zone")
    local w = b.lat:GetWidth()
    assert(w > 0 and w <= b.bar:GetWidth() * 0.06, "latency 0.1 s of 2 s: " .. w)
    CB.Cfg().latency = false
    cast("player", { name = "Lightning Bolt", tex = 136048, s = now(), e = now() + 2000, spell = 403 })
    eq(b.lat:IsShown(), false, "latency off")
    W.Fire("UNIT_SPELLCAST_STOP", "player", "cast-1", 403)
    C.player = nil
    eq(b:IsShown(), false, "hidden on stop")
end

function T.test_target_secret_cast_uses_timer_sink()
    setup({ combat = true })
    local b = bar("target")
    local got
    b.bar.SetTimerDuration = function(_, d, _, dir) got = { d, dir } end
    cast("target", { name = "Shadow Bolt", tex = 1, s = 1, e = 2, notInt = true, spell = 686 })
    assert(b:IsShown(), "shown in combat")
    assert(got and rawequal(got[1], Mock.SECRET), "the duration object went to the bar untouched")
    eq(got[2], 0, "cast fills (elapsed)")
    eq(#W.S.errors, 0, "no Lua branch on a secret: " .. tostring(W.S.errors[1] and W.S.errors[1].msg))
    assert(kick.curve and kick.curve > 0, "colour from the secret boolean")
    W.Advance(0.5)
    eq(#W.S.errors, 0, "nothing on update either")
end

function T.test_channel_drains()
    setup({ combat = true })
    local b = bar("target")
    local dir
    b.bar.SetTimerDuration = function(_, _, _, d) dir = d end
    cast("target", { name = "Drain Life", tex = 1, s = 1, e = 2, channel = true, spell = 689 })
    eq(dir, 1, "channel drains (remaining)")
end

function T.test_target_change_rebuilds_or_hides()
    setup()
    cast("target", { name = "Fireball", tex = 1, s = now(), e = now() + 3000, spell = 133 })
    assert(bar("target"):IsShown())
    C.target = nil
    W.Fire("PLAYER_TARGET_CHANGED")
    eq(bar("target"):IsShown(), false, "new target not casting: hidden")
    C.target = { name = "Heal", tex = 1, s = now(), e = now() + 2000, spell = 2054 }
    W.Fire("PLAYER_TARGET_CHANGED")
    eq(bar("target"):IsShown(), true, "new target casting: shown")
    eq(bar("target").name:GetText(), "Heal")
end

-- F256: focus bar colours by interrupt state; not interruptible wins
function T.test_focus_kick_states()
    local _, CB = setup()
    local b = bar("focus")
    cast("focus", { name = "Fear", tex = 1, s = now(), e = now() + 1500, spell = 5782, notInt = false })
    eq(kick.asked, 1766, "Kick picked for a rogue")
    eq(CB.State(b), "ready", "no cooldown object: ready")
    kick.rem = 4
    cast("focus", { name = "Fear", tex = 1, s = now(), e = now() + 1500, spell = 5782, notInt = false })
    eq(CB.State(b), "cooldown")
    kick.rem = 0.5
    cast("focus", { name = "Fear", tex = 1, s = now(), e = now() + 1500, spell = 5782, notInt = false })
    assert(b.tick:IsShown(), "ready mark inside the cast")
    cast("focus", { name = "Fear", tex = 1, s = now(), e = now() + 1500, spell = 5782, notInt = true })
    eq(CB.State(b), "shield", "not interruptible wins")
    eq(b.tick:IsShown(), false, "no ready mark on a shielded cast")
    local c1 = b.bar._sbc
    cast("focus", { name = "Fear", tex = 1, s = now(), e = now() + 1500, spell = 5782, notInt = true })
    assert(rawequal(c1, b.bar._sbc) or (c1[1] == b.bar._sbc[1]), "same colour")
end

function T.test_focus_no_kick_known_is_neutral()
    local _, CB = setup({ class = "PRIEST" })
    kick.known = {}
    cast("focus", { name = "Fear", tex = 1, s = now(), e = now() + 1500, spell = 5782, notInt = false })
    eq(CB.State(bar("focus")), "neutral")
end

function T.test_interrupted_holds_then_hides()
    setup()
    local b = bar("focus")
    cast("focus", { name = "Fear", tex = 1, s = now(), e = now() + 1500, spell = 5782 })
    C.focus = nil
    W.Fire("UNIT_SPELLCAST_INTERRUPTED", "focus", "cast-1", 5782)
    W.Fire("UNIT_SPELLCAST_STOP", "focus", "cast-1", 5782) -- stop after interrupted: keep the interrupted look
    assert(b:IsShown(), "held")
    eq(b.name:GetText(), "Interrupted")
    W.Advance(1)
    eq(b:IsShown(), false, "gone after the hold")
end

function T.test_toggle_back_needs_reload_and_john_tools()
    local ns, CB = setup()
    CB.SetOn(false)
    eq(CB.ReloadPending(), true)
    eq(_G.PlayerCastingBarFrame:GetAlpha(), 0, "nothing unparked live")
    for _, k in ipairs({ "castbars.status", "castbars.set_on", "castbars.set_bar", "castbars.set_latency", "castbars.set_focus_colours", "castbars.unlock" }) do
        assert(ns.Tools.reg[k], "tool " .. k)
    end
    local st = ns.Tools.reg["castbars.status"].run()
    eq(st.on, false); eq(st.bars.focus, true)
    CB.SetBar("target", false)
    cast("target", { name = "Fireball", tex = 1, s = now(), e = now() + 3000, spell = 133 })
    eq(bar("target"):IsShown(), false, "bar switched off stays hidden")
end

function T.test_switched_off_bar_shows_no_interrupted()
    local _, CB = setup()
    CB.SetBar("target", false)
    W.Fire("UNIT_SPELLCAST_INTERRUPTED", "target", "cast-1", 133)
    eq(bar("target"):IsShown(), false, "switched-off bar stays hidden on an interrupt")
end

-- the client errors on a boolean test of a secret (and/or/not/if); Lua 5.1 cannot trap that, so guard the source:
-- notInterruptible is only truth-tested after secret(notInt) said it is plain
function T.test_no_boolean_test_on_secret_notint()
    local fh = assert(io.open(here .. "/../TorporSim/CastBars.lua")); local src = fh:read("*a"); fh:close()
    assert(not src:find("and notInt or", 1, true), "`x and notInt or y` truth-tests a secret notInt")
    assert(not src:find("not notInt and not secret(notInt)", 1, true), "secret(notInt) must come before `not notInt`")
end

function T.test_settings_rows()
    local _, CB = setup()
    local p = W.CreateFrame("Frame", nil, _G.UIParent)
    p:SetSize(600, 400)
    local used = CB.SettingsRows(p, -10)
    assert(used > 80, "rows height " .. tostring(used))
    assert(_G.TorporSimOptCB_on and _G.TorporSimOptCB_focus and _G.TorporSimOptCB_latency, "boxes")
end

-- leave _G as it was: later suites (Characters, Ledger, ...) must not see our fake client
for k, fn in pairs(T) do
    T[k] = function()
        local snap, enumDir = {}, _G.Enum and _G.Enum.StatusBarTimerDirection
        for g, v in pairs(_G) do snap[g] = v end
        local ok, err = pcall(fn)
        for g in pairs(_G) do if snap[g] == nil then _G[g] = nil end end
        for g, v in pairs(snap) do _G[g] = v end
        if _G.Enum then _G.Enum.StatusBarTimerDirection = enumDir end
        if not ok then error(err, 0) end
    end
end

return T
