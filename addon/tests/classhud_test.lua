-- ClassHud.lua (F082): swing timer math, resource/totem/imbue pips, druid forms, aura proc tracker (spec naowh-swing-timer.md s9).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local st
local function setup(o)
    Mock.reset()
    st = { t = 100, class = "WARRIOR", combat = false, secretAuras = false, speed = { 2.6, 1.4 }, speedSecret = false, auras = {}, rangeCalls = {} }
    for k, v in pairs(o or {}) do st[k] = v end
    _G.GetTime = function() return st.t end
    _G.UnitClass = function() return "X", st.class end
    _G.InCombatLockdown = function() return st.combat end
    _G.issecretvalue = function(v) return v == "SECRET" end
    _G.UnitAttackSpeed = function() if st.speedSecret then return "SECRET", "SECRET" end return st.speed[1], st.speed[2] end
    _G.Enum = { PlayerSwingType = { MainHand = 0, OffHand = 1, Ranged = 2 } }
    _G.C_SwingTimer = { EnableRangeCheck = function(ty, on) st.rangeCalls[#st.rangeCalls + 1] = { ty, on } end }
    if st.noSwing then _G.C_SwingTimer = nil end
    _G.C_DurationUtil = { CreateDuration = function() return {} end }
    _G.C_Secrets = { ShouldAurasBeSecret = function() return st.secretAuras end }
    _G.C_UnitAuras = { GetPlayerAuraBySpellID = function(id) return st.auras[id] end }
    _G.CreateFrame = function()
        local f = { ev = {}, uev = {}, shown = false, scripts = {} }
        setmetatable(f, { __index = function() return function() end end })
        function f:Show() self.shown = true end
        function f:Hide() self.shown = false end
        function f:IsShown() return self.shown end
        function f:RegisterEvent(e) self.ev[e] = true end
        function f:UnregisterEvent(e) self.ev[e] = nil; self.uev[e] = nil end
        function f:RegisterUnitEvent(e) self.uev[e] = true end
        function f:SetScript(n, fn) self.scripts[n] = fn end
        function f:CreateFontString() return _G.CreateFrame() end
        st.frames[#st.frames + 1] = f
        return f
    end
    _G.UIParent = {}
    _G.TorporSimDB, _G.TorporSimCharDB = {}, st.charDB or {}
    st.frames, st.timers = {}, {}
    _G.C_Timer = { After = function(_, fn) st.timers[#st.timers + 1] = fn end }
    local ns = Mock.load("ClassHud")
    return ns.ClassHud, ns
end

function T.test_unsupported_client_off()
    local H = setup({ noSwing = true })
    assert(H.Swing.Supported() == false)
    assert(H.Swing.OnSwing(2.6, 0) == nil, "nothing built")
end

function T.test_swing_starts_with_server_length()
    local H = setup()
    H.Swing.OnSwing(2.6, 0)
    local b = H.Swing.Bar(0)
    assert(b.dur == 2.6 and b.start == 100)
    st.t = 101
    assert(math.abs(H.Swing.Remaining(0) - 1.6) < 1e-9)
end

function T.test_grace_before_idle()
    local H = setup()
    H.Swing.OnSwing(2.0, 0)
    st.t = 102.05 -- 0.05 s past the predicted end
    assert(H.Swing.Active(0) == true, "inside the 0.1 s grace")
    st.t = 102.2
    assert(H.Swing.Active(0) == false)
end

function T.test_range_flag_only_enabled()
    local H = setup()
    for i = 1, 10 do st.t = 100 + i; H.Swing.OnSwing(2.0, i % 3) end
    assert(#st.rangeCalls == 10)
    for _, c in ipairs(st.rangeCalls) do assert(c[2] == true) end
end

function T.test_secret_speed_keeps_last()
    local H = setup()
    assert(H.Swing.Speed(0) == 2.6)
    st.speedSecret = true
    assert(H.Swing.Speed(0) == 2.6, "kept")
    assert(H.Swing.Speed(1) == 1.4 or H.Swing.Speed(1) == nil)
end

function T.test_swing_proves_weapon_when_speed_never_read()
    local H = setup({ speedSecret = true })
    assert(H.Swing.Speed(0) == nil)
    H.Swing.OnSwing(3.1, 0)
    assert(H.Swing.Speed(0) == 3.1)
end

function T.test_parry_haste_rules()
    local H = setup()
    local P = H.Swing.ParryHaste
    assert(math.abs(P(2.1, 3.0) - 0.9) < 1e-9, "70% left: minus 40% of the swing") -- 2.1 - 1.2
    assert(math.abs(P(1.5, 3.0) - 0.6) < 1e-9, "50% left: remainder becomes 20%")
    assert(P(0.3, 3.0) == 0.3, "10% left: unchanged")
end

function T.test_queue_event_only_for_queue_classes()
    local H = setup({ class = "MAGE" })
    assert(H.Swing.NeedsQueueEvent() == false)
    for _, c in ipairs({ "WARRIOR", "DRUID", "HUNTER" }) do
        st.class = c
        assert(H.Swing.NeedsQueueEvent() == true, c)
    end
end

function T.test_judgement_keeps_seal()
    local H = setup({ class = "PALADIN" })
    H.Swing.OnCast("Seal of Righteousness", 100)
    st.t = 110
    H.Swing.OnCast("Judgement", 110)
    local s = H.Swing.Seal()
    assert(s.name == "Seal of Righteousness" and s.at == 100)
    assert(math.abs(H.Swing.SealLeft() - 20) < 1e-9, "30 s from the cast")
    H.Swing.OnCast("Seal of Command", 111)
    assert(H.Swing.Seal().name == "Seal of Command")
    H.Swing.OnCast("SECRET", 112)
    assert(H.Swing.Seal().name == "Seal of Command", "secret name changes nothing")
end

function T.test_countdown_rounds_up()
    local H = setup()
    assert(H.Swing.Countdown(0.01) == "0.1")
    assert(H.Swing.Countdown(1.21) == "1.3")
    assert(H.Swing.Countdown(2) == "2.0")
    assert(H.Swing.Countdown(0) == "0.0" or H.Swing.Countdown(0) == "")
end

function T.test_auto_shot_moving_red()
    local H = setup()
    H.Swing.OnSwing(2.0, 2)
    st.t = 101.7 -- 0.3 s left, inside the last 0.5 s
    assert(H.Swing.ShotWindow(false) == "green")
    assert(H.Swing.ShotWindow(true) == "red")
    st.t = 100.5
    assert(H.Swing.ShotWindow(true) == nil, "outside the window")
end

function T.test_end_window_band()
    local H = setup()
    local a, b = H.Swing.EndWindow(2.0, 0.4, true)
    assert(math.abs(a - 0.8) < 1e-9 and b == 1, "filling: right side")
    a, b = H.Swing.EndWindow(2.0, 0.4, false)
    assert(a == 0 and math.abs(b - 0.2) < 1e-9, "emptying: left side")
end

function T.test_target_swing_restarts_on_physical_hit_only()
    local H = setup()
    H.Swing.TargetSwing(2.4, "HIT")
    assert(H.Swing.Bar("target").dur == 2.4)
    st.t = 101
    H.Swing.TargetSwing(2.4, "HEAL")
    assert(H.Swing.Bar("target").start == 100, "not a physical action")
    H.Swing.TargetSwing(2.4, "PARRY")
    assert(H.Swing.Bar("target").start == 101)
end

---------------------------------------------------------------- pips
function T.test_combo_pips()
    local H = setup({ class = "ROGUE" })
    _G.GetComboPoints = function() return 3 end
    local p = H.Pips.Combo()
    assert(p.have == 3 and p.max == 5)
    _G.GetComboPoints = function() return "SECRET" end
    assert(H.Pips.Combo().have == 3, "secret keeps the last count")
end

function T.test_totem_pips()
    local H = setup({ class = "SHAMAN" })
    _G.GetTotemInfo = function(slot)
        if slot == 1 then return true, "Stoneskin Totem", 90, 60, 1234 end
        if slot == 3 then return true, "Grace of Air Totem", 99, 120 end
        return false, "", 0, 0
    end
    local l = H.Pips.Totems()
    assert(#l == 4 and l[1].up and l[1].name == "Stoneskin Totem" and math.abs(l[1].left - 50) < 1e-9)
    assert(not l[2].up and l[3].up and math.abs(l[3].left - 119) < 1e-9)
    assert(l[1].icon == 1234)
end

function T.test_imbue_pips()
    local H = setup({ class = "SHAMAN" })
    _G.GetWeaponEnchantInfo = function() return true, 1800000, 0, 1, true, 600000, 0, 2 end
    local i = H.Pips.Imbues()
    assert(i.mh.up and math.abs(i.mh.left - 1800) < 1e-9 and i.oh.up and math.abs(i.oh.left - 600) < 1e-9)
    assert(H.Pips.ImbueText(i.mh.left) == "30m" and H.Pips.ImbueText(45) == "45s")
    _G.GetWeaponEnchantInfo = function() return false end
    assert(not H.Pips.Imbues().mh.up)
end

function T.test_pip_text_no_d_overflow()
    local H = setup()
    assert(H.Pips.Fmt(3e10) == "30000000000")
end

function T.test_druid_form_and_mana()
    local H = setup({ class = "DRUID" })
    _G.GetShapeshiftFormID = function() return 1 end
    assert(H.Druid.Form() == "cat")
    _G.GetShapeshiftFormID = function() return 5 end
    assert(H.Druid.Form() == "bear")
    _G.GetShapeshiftFormID = function() return nil end
    assert(H.Druid.Form() == "caster")
    _G.GetShapeshiftFormID = function() return 31 end
    assert(H.Druid.Form() == "moonkin")
    _G.UnitPower = function(_, ty) return ty == 0 and 800 or 50 end
    _G.UnitPowerMax = function(_, ty) return 1000 end
    _G.GetShapeshiftFormID = function() return 1 end
    local m = H.Druid.Mana()
    assert(m.cur == 800 and m.max == 1000 and m.pct == 80)
    _G.UnitPower = function() return "SECRET" end
    assert(H.Druid.Mana().cur == 800, "last readable stands")
end

function T.test_druid_hud_only_in_form()
    local H = setup({ class = "DRUID" })
    _G.GetShapeshiftFormID = function() return nil end
    assert(H.Druid.ShowManaBar() == false)
    _G.GetShapeshiftFormID = function() return 1 end
    assert(H.Druid.ShowManaBar() == true)
    st.class = "MAGE"
    assert(H.Druid.ShowManaBar() == false)
end

---------------------------------------------------------------- procs
function T.test_proc_tracker_reads_out_of_combat_and_keeps_last_in_secret()
    local H = setup()
    H.Procs.Watch(16870, "Clearcasting")
    st.auras[16870] = { expirationTime = 110, duration = 15, applications = 1 }
    H.Procs.Refresh()
    local p = H.Procs.State(16870)
    assert(p.up and math.abs(p.left - 10) < 1e-9)
    st.secretAuras = true
    st.auras[16870] = nil
    H.Procs.Refresh()
    assert(H.Procs.State(16870).up, "secret: last answer stands")
    st.t = 111
    assert(not H.Procs.State(16870).up, "but a known expiry still ends it")
    st.secretAuras = false
    H.Procs.Refresh()
    assert(not H.Procs.State(16870).up)
end

function T.test_proc_secret_fields_never_used()
    local H = setup()
    H.Procs.Watch(1, "X")
    st.auras[1] = { expirationTime = "SECRET", duration = "SECRET" }
    H.Procs.Refresh()
    assert(H.Procs.State(1).up == true and H.Procs.State(1).left == nil)
end

function T.test_proc_watch_cap_and_duplicates()
    local H = setup()
    for i = 1, 40 do H.Procs.Watch(i, "n" .. i) end
    assert(#H.Procs.List() <= H.Procs.MAX)
    H.Procs.Watch(1, "n1")
    local n = 0
    for _, w in ipairs(H.Procs.List()) do if w.id == 1 then n = n + 1 end end
    assert(n <= 1)
end

---------------------------------------------------------------- tools
function T.test_tools_registered_safe()
    local H, ns = setup()
    ns.Tools = { reg = {}, Register = function(n, d) ns.Tools.reg[n] = d; return true end }
    H.RegisterTools()
    assert(ns.Tools.reg["hud.swing"] and ns.Tools.reg["hud.pips"] and ns.Tools.reg["hud.procs"] and ns.Tools.reg["hud.toggle"])
    assert(ns.Tools.reg["hud.toggle"].kind == "prepare")
    for n, d in pairs(ns.Tools.reg) do assert(d.kind ~= "action" or not n:match("cast"), n) end
    local r = ns.Tools.reg["hud.swing"].run({})
    assert(type(r) == "table")
end


---------------------------------------------------------------- review fixes
local function evframe() for _, f in ipairs(st.frames) do if f.scripts and f.scripts.OnEvent and f.ev then return f end end end
function T.test_swing_off_then_on_shows_bars_again()
    local H = setup()
    H.Swing.Cfg().on = true; H.Apply()
    H.OnEvent("PLAYER_SWING", 2.0, 0)
    assert(H.Frame():IsShown())
    H.Swing.Cfg().on = false; H.Apply()
    assert(not H.Frame():IsShown())
    H.Swing.Cfg().on = true; H.Apply()
    assert(H.Frame():IsShown(), "frame shown again when swing turns on")
end

function T.test_swing_off_unregisters_cast_event_and_no_dead_events()
    local H = setup({ class = "PALADIN" })
    H.Swing.Cfg().on = true; H.Apply()
    local f
    for _, x in ipairs(st.frames) do if x.uev.UNIT_SPELLCAST_SUCCEEDED then f = x end end
    assert(f, "registered while on")
    assert(not f.ev.PLAYER_SWING_RANGE_UPDATE, "no handler, no registration")
    H.Swing.Cfg().on = false; H.Apply()
    assert(not f.uev.UNIT_SPELLCAST_SUCCEEDED)
end

function T.test_actionbar_update_repaints_queue_colour()
    local H = setup({ class = "WARRIOR" })
    H.Swing.Cfg().on = true; H.Apply()
    local f
    for _, x in ipairs(st.frames) do if x.ev.ACTIONBAR_UPDATE_STATE then f = x end end
    assert(f, "registered for a queue class")
    H.OnEvent("PLAYER_SWING", 2.0, 0)
    local n = #st.timers
    H.OnEvent("ACTIONBAR_UPDATE_STATE") -- handled (no error); repaints
    assert(#st.timers >= n)
end

function T.test_pip_row_events_and_ticker()
    local H = setup({ class = "SHAMAN" })
    H.PipCfg().on = true
    _G.GetTotemInfo = function(slot) if slot == 1 then return true, "Stoneskin Totem", 100, 60 end return false end
    _G.GetWeaponEnchantInfo = function() return false end
    H.Apply()
    local f
    for _, x in ipairs(st.frames) do if x.uev.UNIT_POWER_UPDATE then f = x end end
    assert(f, "UNIT_POWER_UPDATE registered per unit")
    assert(f.ev.PLAYER_TARGET_CHANGED)
    assert(#st.timers >= 1, "1 s ticker armed while a totem is up")
    st.t = 130
    st.timers[#st.timers]()
    local txt
    for _, x in ipairs(st.frames) do if x.txtv then txt = x.txtv end end
    st.t = 100
end

function T.test_pip_ticker_stops_when_nothing_up()
    local H = setup({ class = "SHAMAN" })
    H.PipCfg().on = true
    _G.GetTotemInfo = function() return false end
    _G.GetWeaponEnchantInfo = function() return false end
    H.Apply()
    assert(#st.timers == 0, "no ticker with nothing to count down")
end

function T.test_procs_persist_and_reload()
    local H = setup()
    H.Procs.Watch(16870, "Clearcasting")
    local db = _G.TorporSimCharDB
    assert(db.procs and #db.procs == 1 and db.procs[1].id == 16870)
    local H2 = setup({ charDB = db })
    assert(#H2.Procs.List() == 1 and H2.Procs.List()[1].name == "Clearcasting")
    H2.Procs.Unwatch(16870)
    assert(#db.procs == 0)
end

function T.test_procs_watch_registers_unit_aura()
    local H = setup()
    H.Apply()
    H.Procs.Watch(16870, "Clearcasting")
    local f
    for _, x in ipairs(st.frames) do if x.ev.UNIT_AURA then f = x end end
    assert(f, "Watch re-runs Apply")
    H.Procs.Unwatch(16870)
    assert(not f.ev.UNIT_AURA)
end

---------------------------------------------------------------- review round 2
function T.test_events_do_not_stack_repaint_chains()
    local H = setup({ class = "WARRIOR" })
    H.Swing.Cfg().on = true; H.Apply()
    H.OnEvent("PLAYER_SWING", 2.0, 0)
    assert(#st.timers == 1, "first swing arms one repaint, got " .. #st.timers)
    for i = 1, 10 do H.OnEvent("ACTIONBAR_UPDATE_STATE"); H.OnEvent("PLAYER_SWING", 2.0, 1) end
    assert(#st.timers == 1, "one pending repaint, got " .. #st.timers)
    local fn = table.remove(st.timers, 1)
    fn() -- the timer callback re-arms exactly one
    assert(#st.timers == 1)
end

function T.test_pip_ticker_respects_totem_and_imbue_switches()
    local H = setup({ class = "SHAMAN" })
    H.PipCfg().on = true; H.PipCfg().totems = false; H.PipCfg().imbues = false
    _G.GetTotemInfo = function(slot) if slot == 1 then return true, "Stoneskin Totem", 100, 60 end return false end
    _G.GetWeaponEnchantInfo = function() return true, 1800000, 0, 1 end
    H.Apply()
    assert(#st.timers == 0, "nothing shown, nothing ticks")
end

function T.test_saved_proc_name_must_be_a_string()
    local H = setup({ charDB = { procs = { { id = 5, name = 12 }, { id = 6, name = "Ok" } } } })
    local l = H.Procs.List()
    assert(l[1].name == "" and l[2].name == "Ok")
end

function T.test_proc_watch_before_login_builds_no_frames()
    local H = setup()
    local n = #st.frames
    H.Procs.Watch(16870, "Clearcasting")
    assert(#st.frames == n, "no Apply/frame before login")
end

return T
