-- Cooldowns.lua (F331): turn on the native countdownForCooldowns CVar and style the numbers (font, colour by time left, hide short).
-- Clean-room: torpor-specs naowh-interface-small.md (X15 line) + inventory row F331. Native countdown: no cooldown reads in combat
-- (values may be secret, SecretWhenCooldownsRestricted): a secret start/duration is left to the native look.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W, cv, clock
local function setup(opts)
    opts = opts or {}
    Mock.reset()
    _G.TorporSimDB = opts.db or {}
    W = dofile(here .. "/wow_frames.lua").install()
    _G.print = function() end
    clock = 1000
    _G.GetTime = function() return clock end
    cv = { countdownForCooldowns = opts.cvar or "0", SpellQueueWindow = "400" }
    _G.C_CVar = { GetCVar = function(k) return cv[k] end, SetCVar = function(k, v) if cv[k] == nil then return false end cv.set = (cv.set or 0) + 1; cv[k] = tostring(v); return true end }
    _G.GetCVar, _G.SetCVar = _G.C_CVar.GetCVar, _G.C_CVar.SetCVar
    _G.InCombatLockdown = function() return Mock.combat end
    Mock.combat = opts.combat or false
    -- the client's Cooldown methods live on a shared class table; the harness frame has none, so give it ours
    local probe = W.CreateFrame("Cooldown", nil, _G.UIParent)
    local cls = getmetatable(probe).__index
    _G.hooksecurefunc = function(t, name, fn)
        local orig = t[name]
        t[name] = function(...) local r = { orig(...) }; fn(...); return unpack(r) end
    end
    cls.SetCooldown = function(self, s, d) self._cd = { s, d } end
    cls.SetHideCountdownNumbers = function(self, h) self._hide = h end
    cls.SetCountdownFont = function(self, f) self._font = f end
    local ns = Mock.load("Secrets", "Settings", "Tools", "QoL", "Cooldowns")
    W.Fire("ADDON_LOADED", "TorporSim")
    W.Fire("PLAYER_LOGIN")
    return ns, ns.Cooldowns
end
local function cd() return W.CreateFrame("Cooldown", nil, _G.UIParent) end

function T.test_off_by_default_touches_nothing()
    local _, C = setup()
    eq(C.On(), false)
    eq(cv.countdownForCooldowns, "0", "cvar untouched")
    local f = cd(); f:SetCooldown(clock, 30)
    eq(f._hide, nil, "no styling while off")
end

function T.test_turn_on_sets_cvar_and_off_gives_players_value_back()
    local _, C = setup({ cvar = "0" })
    C.SetOn(true)
    eq(C.On(), true); eq(cv.countdownForCooldowns, "1")
    C.SetOn(false)
    eq(cv.countdownForCooldowns, "0", "the player's own value is back")
end

function T.test_player_who_already_has_it_on_keeps_it()
    local _, C = setup({ cvar = "1" })
    C.SetOn(true); C.SetOn(false)
    eq(cv.countdownForCooldowns, "1")
end

function T.test_cvar_in_combat_waits_for_the_end_of_it()
    local _, C = setup()
    Mock.combat = true
    C.SetOn(true)
    eq(cv.countdownForCooldowns, "0", "no CVar write in combat")
    Mock.combat = false
    W.Fire("PLAYER_REGEN_ENABLED")
    eq(cv.countdownForCooldowns, "1")
end

function T.test_missing_cvar_is_not_an_error()
    local _, C = setup()
    cv.countdownForCooldowns = nil
    C.SetOn(true)
    eq(C.On(), true)
end

function T.test_tier_by_time_left()
    local _, C = setup()
    eq(C.Tier(3), "soon"); eq(C.Tier(5), "soon"); eq(C.Tier(20), "mid"); eq(C.Tier(60), "mid"); eq(C.Tier(61), "long"); eq(C.Tier(3600), "long")
end

function T.test_short_cooldowns_hide_their_numbers()
    local _, C = setup()
    C.SetOn(true)
    local g, long = cd(), cd()
    g:SetCooldown(clock, 1.5)
    long:SetCooldown(clock, 30)
    eq(g._hide, true, "the global cooldown shows no number")
    eq(long._hide, nil, "never forces numbers on")
    C.SetHideBelow(0)
    local g2 = cd(); g2:SetCooldown(clock, 1.5)
    eq(g2._hide, nil, "threshold 0 hides nothing")
end

function T.test_font_follows_time_left_and_changes_at_the_boundary()
    local _, C = setup()
    C.SetOn(true)
    local f = cd(); f:SetCooldown(clock, 90)
    eq(f._font, "TorporSimCD_long")
    clock = clock + 40 -- 50 s left
    W.Advance(40)
    eq(f._font, "TorporSimCD_mid", "re-styled when it crosses 60 s")
    clock = clock + 47 -- 3 s left
    W.Advance(47)
    eq(f._font, "TorporSimCD_soon")
end

function T.test_colours_off_uses_one_font()
    local _, C = setup()
    C.SetOn(true); C.SetColours(false)
    local f = cd(); f:SetCooldown(clock, 3)
    eq(f._font, "TorporSimCD_long", "one look for all times")
end

function T.test_secret_cooldown_is_left_native()
    local _, C = setup()
    C.SetOn(true)
    local f = cd(); f:SetCooldown(Mock.SECRET, Mock.SECRET)
    eq(f._hide, nil); eq(f._font, nil)
end

function T.test_cleared_cooldown_is_left_alone()
    local _, C = setup()
    C.SetOn(true)
    local f = cd(); f:SetCooldown(0, 0)
    eq(f._hide, nil)
end

function T.test_settings_are_clamped_and_persist()
    local _, C = setup()
    C.SetHideBelow(99); eq(C.Cfg().hideBelow, 10)
    C.SetHideBelow(-4); eq(C.Cfg().hideBelow, 0)
    C.SetSize(2); eq(C.Cfg().size, 10)
    C.SetSize(99); eq(C.Cfg().size, 28)
    eq(C.SetFont("nonsense"), nil, "unknown font refused")
    eq(C.SetFont("number"), "number")
    eq(_G.TorporSimDB.cooldowns.font, "number")
end

function T.test_john_tools_registered_and_safe()
    local ns, C = setup()
    for _, n in ipairs({ "cooldowns.status", "cooldowns.set_on", "cooldowns.set_hide_below", "cooldowns.set_font", "cooldowns.set_colours", "cooldowns.set_size" }) do
        assert(ns.Tools.reg[n], n .. " missing")
    end
    local r = ns.Tools.Call("cooldowns.set_on", { on = true })
    eq(r.ok, true)
    eq(C.On(), true)
    local s = ns.Tools.Call("cooldowns.status", {})
    eq(s.ok, true); eq(s.r.on, true); eq(s.r.cvar, true)
    local bad = ns.Tools.Call("cooldowns.set_hide_below", { seconds = "x" })
    eq(bad.ok, false)
    eq(C.Cfg().hideBelow, 2, "bad arg did not change the setting")
end

-- review finding (Important): a reused frame kept "no number" when the next cooldown was secret or cleared
function T.test_reused_frame_gets_native_look_back_on_secret_and_cleared()
    local _, C = setup()
    C.SetOn(true)
    local f = cd(); f:SetCooldown(clock, 1.5)
    eq(f._hide, true)
    f:SetCooldown(Mock.SECRET, Mock.SECRET)
    eq(f._hide, false, "secret cooldown shows its number again")
    f:SetCooldown(clock, 1.5); eq(f._hide, true)
    f:SetCooldown(0, 0)
    eq(f._hide, false, "cleared cooldown shows native")
end

-- review finding (Important): we must never force numbers on a frame someone else hid on purpose
function T.test_never_forces_numbers_on_a_frame_hidden_by_others()
    local _, C = setup()
    C.SetOn(true)
    local f = cd(); f:SetHideCountdownNumbers(true)
    f:SetCooldown(clock, 30)
    eq(f._hide, true, "left as the other addon set it")
end

function T.test_settings_rows_build_and_report_height()
    local _, C = setup()
    local parent = W.CreateFrame("Frame", nil, _G.UIParent)
    local h = C.SettingsRows(parent, -50)
    assert(h > 0, "height")
end

return Mock.sandbox(T)
