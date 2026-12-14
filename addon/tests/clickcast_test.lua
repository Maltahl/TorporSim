-- ClickCast.lua (F321): per-button/modifier spell or macro as secure attributes on our unit frames (F319) and raid buttons (F320).
-- Attributes are only ever set out of combat (queued to PLAYER_REGEN_ENABLED); we never call C_ClickBindings.ExecuteBinding.
-- (wow_frames.lua fakes the group header); in combat unit values are Mock.SECRET, so a Lua decision on one fails the test.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W, R, combatSet

-- Every test starts from the globals the file was loaded with and puts them back afterwards, so nothing
-- (stubbed C_Spell, C_ClickBindings, the CreateFrame wrapper, TorporSim* frames, ...) leaks into later files.
local function snapG() local t = {} for k, v in pairs(_G) do t[k] = v end return t end
local function restoreG(snap)
    for k in pairs(_G) do if snap[k] == nil then _G[k] = nil end end
    for k, v in pairs(snap) do if rawget(_G, k) ~= v then _G[k] = v end end
end
local CLASSES = { "WARRIOR", "PRIEST", "MAGE", "DRUID", "SHAMAN", "ROGUE", "HUNTER", "WARLOCK", "PALADIN", "PRIEST" }
local function roster(n)
    R = { n = n }
    for i = 1, n do R["raid" .. i] = { name = "Raider" .. i, class = CLASSES[(i - 1) % #CLASSES + 1], hp = 1000 * i, max = 1000 * i + 500, power = 50, pmax = 100 } end
    R.raid1.name = "Maltahl"
end
local function setup(opts)
    opts = opts or {}
    Mock.reset()
    _G.TorporSimDB = opts.db or {}
    for k in pairs(_G) do if type(k) == "string" and (k:find("^TorporSim") and k ~= "TorporSimDB") then _G[k] = nil end end
    W = dofile(here .. "/wow_frames.lua").install()
    _G.print = function() end
    roster(opts.n or 10)
    local function u(x) if x == "player" then x = "raid1" end return R[x] end
    local function sec(v) if Mock.combat then return Mock.SECRET end return v end
    _G.InCombatLockdown = function() return Mock.combat end
    _G.IsInRaid = function() return R.n > 5 end
    _G.GetNumGroupMembers = function() return R.n end
    _G.UnitExists = function(x) return u(x) ~= nil end
    _G.UnitName = function(x) return u(x) and u(x).name end
    _G.UnitLevel = function() return 60 end
    _G.UnitClass = function(x) local s = u(x); return s and s.class, s and s.class end
    _G.UnitIsPlayer = function(x) return u(x) ~= nil end
    _G.UnitHealth = function(x) return u(x) and sec(u(x).hp) end
    _G.UnitHealthMax = function(x) return u(x) and sec(u(x).max) end
    _G.UnitPower = function(x) return u(x) and sec(u(x).power) end
    _G.UnitPowerMax = function(x) return u(x) and sec(u(x).pmax) end
    _G.UnitPowerType = function() return 0, "MANA" end
    _G.UnitIsDead = function(x) return u(x) and u(x).dead or false end
    _G.UnitIsDeadOrGhost = _G.UnitIsDead
    _G.UnitIsConnected = function(x) return u(x) and not u(x).offline end
    _G.UnitThreatSituation = function(x) local s = u(x); if not (s and s.threat) then return nil end; return sec(s.threat) end
    _G.UnitIsTapDenied = function() return false end
    _G.UnitIsGroupLeader = function(x) return x == "raid1" end
    _G.UnitInRange = function(x) local s = u(x); return not (s and s.far), true end
    _G.C_UnitAuras = { GetAuraDataByIndex = function(x, i, f)
        if Mock.combat then return Mock.SECRET end
        if i == 1 and f == "HARMFUL|RAID" and u(x) and u(x).debuff then return { name = "Curse" } end
    end }
    _G.C_Spell = { GetSpellName = function(id) return "Spell " .. tostring(id) end, GetSpellTexture = function() return 136243 end,
        GetSpellInfo = function(id) return { name = tostring(id), iconID = 136243, spellID = tonumber(id) or 1 } end } -- other tests leave their own C_Spell behind
    _G.RegisterUnitWatch = function(f) f:Show() end
    _G.UnregisterUnitWatch = function() end
    _G.C_UI = { Reload = function() _G.reloaded = true end }
    _G.reloaded = nil
    local c = W.CreateFrame("Frame", "CompactRaidFrameContainer", _G.UIParent)
    c:SetSize(300, 300); c:SetPoint("CENTER"); c:EnableMouse(true); c:RegisterEvent("GROUP_ROSTER_UPDATE")
    -- our code never sets a secure attribute in combat (the header itself may: that is the client's secure code)
    combatSet = 0
    local real = W.CreateFrame
    _G.CreateFrame = function(kind, name, parent, tmpl, id)
        local f = real(kind, name, parent, tmpl, id)
        if tostring(tmpl or ""):find("Secure", 1, true) then
            local sa = f.SetAttribute
            f.SetAttribute = function(s, k, v) if Mock.combat then combatSet = combatSet + 1 end; return sa(s, k, v) end
        end
        return f
    end
    Mock.combat = opts.combat or false
    local ns = Mock.load("Secrets", "Settings", "Swap", "Profiles", "Arrange", "Tools", "AuraFilter", "MobHealth", "UnitFrames", "RaidFrames", "ClickCast")
    W.Fire("ADDON_LOADED", "TorporSim")
    W.Fire("PLAYER_LOGIN")
    return ns, ns.ClickCast
end
local function combat(on) Mock.combat = on; W.Fire(on and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED") end
local function raid(i) return _G.TorporSimRaidHeader:GetAttribute("child" .. i) end

function T.test_defaults_stay_target_and_menu()
    local _, CC = setup()
    CC.Apply()
    eq(_G.TorporSimUF_player:GetAttribute("*type1"), "target")
    eq(_G.TorporSimUF_player:GetAttribute("*type2"), "togglemenu")
    eq(raid(1):GetAttribute("shift-type1"), nil, "nothing bound: no extra attributes")
end

function T.test_spell_binding_sets_attributes_on_unit_and_raid_frames()
    local _, CC = setup()
    eq(CC.Set({ button = 1, mod = "shift", kind = "spell", spell = "Renew" }), "applied")
    for _, f in ipairs({ _G.TorporSimUF_player, raid(1), raid(40) }) do
        eq(f:GetAttribute("shift-type1"), "spell"); eq(f:GetAttribute("shift-spell1"), "Renew")
    end
    eq(_G.TorporSimUF_player:GetAttribute("*type1"), "target", "the plain click is untouched")
    -- modifier order is alt-ctrl-shift (the secure click handler's prefix order)
    CC.Set({ button = 2, mod = "shift+ctrl+alt", kind = "spell", spell = "Power Word: Shield" })
    eq(raid(3):GetAttribute("alt-ctrl-shift-type2"), "spell")
    eq(raid(3):GetAttribute("alt-ctrl-shift-spell2"), "Power Word: Shield")
end

function T.test_macro_binding_and_replace_clears_old_kind()
    local _, CC = setup()
    CC.Set({ button = 3, mod = "", kind = "macro", macro = "/cast [@mouseover] Dispel Magic" })
    eq(raid(1):GetAttribute("type3"), "macro"); eq(raid(1):GetAttribute("macrotext3"), "/cast [@mouseover] Dispel Magic")
    CC.Set({ button = 3, mod = "", kind = "spell", spell = "Cleanse" })
    eq(raid(1):GetAttribute("type3"), "spell"); eq(raid(1):GetAttribute("spell3"), "Cleanse")
    eq(raid(1):GetAttribute("macrotext3"), nil, "old macro text removed")
    eq(#CC.List(), 1, "one binding per button+modifier")
end

function T.test_remove_clears_attributes()
    local _, CC = setup()
    CC.Set({ button = 1, mod = "ctrl", kind = "spell", spell = "Renew" })
    eq(CC.Remove(1, "ctrl"), "applied")
    eq(raid(1):GetAttribute("ctrl-type1"), nil); eq(raid(1):GetAttribute("ctrl-spell1"), nil)
    eq(#CC.List(), 0)
end

function T.test_rejects_bad_input()
    local _, CC = setup()
    eq(CC.Set({ button = 9, mod = "", kind = "spell", spell = "Renew" }), false)
    eq(CC.Set({ button = 1, mod = "hyper", kind = "spell", spell = "Renew" }), false)
    eq(CC.Set({ button = 1, mod = "", kind = "spell", spell = "" }), false)
    eq(CC.Set({ button = 1, mod = "", kind = "macro", macro = ("x"):rep(256) }), false, "macro over 255")
    eq(CC.Set({ button = 1, mod = "", kind = "teleport" }), false)
    eq(#CC.List(), 0)
end

function T.test_combat_queues_until_regen_enabled()
    local _, CC = setup()
    combat(true)
    combatSet = 0
    eq(CC.Set({ button = 1, mod = "shift", kind = "spell", spell = "Renew" }), "queued")
    eq(CC.Set({ button = 1, mod = "ctrl", kind = "spell", spell = "Cleanse" }), "queued")
    eq(CC.Remove(1, "ctrl"), "queued")
    W.Fire("GROUP_ROSTER_UPDATE"); W.Fire("UNIT_HEALTH", "raid2")
    eq(combatSet, 0, "no SetAttribute from our code in combat")
    eq(raid(1):GetAttribute("shift-type1"), nil)
    combat(false)
    eq(raid(1):GetAttribute("shift-spell1"), "Renew", "applied on PLAYER_REGEN_ENABLED")
    eq(raid(1):GetAttribute("ctrl-spell1"), nil)
    eq(CC.Pending(), false)
end

function T.test_login_in_combat_waits_then_applies_all_frames()
    local _, CC = setup({ combat = true, db = { clickcast = { Default = { { button = 1, mod = "alt", kind = "spell", spell = "Renew" } } } } })
    combat(false)
    eq(raid(5):GetAttribute("alt-spell1"), "Renew")
    eq(_G.TorporSimUF_target:GetAttribute("alt-spell1"), "Renew")
end

function T.test_spell_id_resolves_name_and_icon()
    local _, CC = setup()
    local r, why = CC.Set({ button = 1, mod = "", kind = "spell", spell = "774" }); assert(r, tostring(why))
    local b = CC.List()[1]
    eq(b.spell, "Spell 774", "id turned into the spell's name"); eq(b.id, 774)
    eq(CC.Icon(b), 136243)
    eq(CC.Icon({ kind = "macro" }), 134400, "macro: the question-mark icon")
    eq(raid(1):GetAttribute("spell1"), "Spell 774")
end

function T.test_never_executes_click_bindings_and_opens_game_ui()
    local _, CC = setup()
    local executed, shown = 0, 0
    _G.C_ClickBindings = { ExecuteBinding = function() executed = executed + 1 end, GetProfileInfo = function() return {} end }
    _G.ClickBindingFrame = W.CreateFrame("Frame", "ClickBindingFrame", _G.UIParent)
    _G.ClickBindingFrame:Hide()
    eq(CC.OpenGameUI(), true)
    eq(_G.ClickBindingFrame:IsShown(), true)
    CC.Set({ button = 1, mod = "", kind = "spell", spell = "Renew" }); combat(true); combat(false)
    eq(executed, 0, "ExecuteBinding is never called")
    _G.ClickBindingFrame = nil
    eq(CC.OpenGameUI(), false, "no such UI: false, no error")
end

function T.test_combat_open_game_ui_waits_for_regen()
    local _, CC = setup()
    _G.ClickBindingFrame = W.CreateFrame("Frame", "ClickBindingFrame", _G.UIParent)
    _G.ClickBindingFrame:Hide()
    combat(true)
    eq(CC.OpenGameUI(), false, "in combat: the window waits, no error")
    eq(_G.ClickBindingFrame:IsShown(), false, "still closed")
    combat(false)
    eq(_G.ClickBindingFrame:IsShown(), true, "it opens when combat ends")
end

function T.test_open_game_ui_tool_reports_queued_in_combat()
    -- 4.22.1 review: in combat OpenGameUI queues and returns false; the tool must say "queued" like
    -- clickcast.set/remove, not error "not available" (the settings button already says it opens after combat)
    local ns, CC = setup()
    _G.ClickBindingFrame = W.CreateFrame("Frame", "ClickBindingFrame", _G.UIParent)
    _G.ClickBindingFrame:Hide()
    combat(true)
    local r = ns.Tools.reg["clickcast.open_game_ui"].run()
    eq(r, "queued", "the tool reports the queued open instead of erroring")
    eq(CC.pendingOpen, true)
    combat(false)
    eq(_G.ClickBindingFrame:IsShown(), true, "the window opens when combat ends")
    _G.ClickBindingFrame = nil
    local ok = pcall(ns.Tools.reg["clickcast.open_game_ui"].run)
    assert(not ok, "no such UI still errors")
end

function T.test_settings_rows_and_john_tools()
    local ns, CC = setup()
    local p = W.CreateFrame("Frame", nil, _G.UIParent); p:SetSize(600, 600); p:SetPoint("TOPLEFT")
    CC.Set({ button = 1, mod = "shift", kind = "spell", spell = "Renew" })
    local h = CC.SettingsRows(p, -10)
    assert(h > 60, "rows height " .. tostring(h))
    local TL = ns.Tools
    for _, n in ipairs({ "clickcast.list", "clickcast.set", "clickcast.remove", "clickcast.open_game_ui" }) do assert(TL.reg[n], n) end
    local r = TL.Call("clickcast.list")
    eq(r.ok, true); eq(#r.r.bindings, 1); eq(r.r.bindings[1].spell, "Renew"); eq(r.r.pending, false)
    eq(TL.Call("clickcast.set", { button = 2, mod = "ctrl", kind = "spell", spell = "Cleanse" }).ok, true)
    eq(raid(1):GetAttribute("ctrl-spell2"), "Cleanse")
    eq(TL.Call("clickcast.set", { button = 2, mod = "bogus", kind = "spell", spell = "x" }).ok, false)
    eq(TL.Call("clickcast.remove", { button = 2, mod = "ctrl" }).ok, true)
    eq(raid(1):GetAttribute("ctrl-spell2"), nil)
    eq(#W.S.errors, 0, tostring(W.S.errors[1] and W.S.errors[1].msg))
end

function T.test_list_read_creates_no_empty_profile_table()
    local _, CC = setup()
    eq(#CC.List(), 0); CC.Apply(); CC.Paint()
    eq(next(_G.TorporSimDB.clickcast or {}), nil, "reading or applying must not create clickcast[profile]")
    eq(CC.Remove(1, "ctrl"), false)
    eq(next(_G.TorporSimDB.clickcast or {}), nil, "a failed Remove creates nothing either")
    CC.Set({ button = 1, mod = "", kind = "spell", spell = "Renew" })
    eq(type(_G.TorporSimDB.clickcast.Default), "table", "Set creates it")
end

function T.test_unresolved_spell_name_warns_in_status()
    local _, CC = setup()
    _G.C_Spell.GetSpellInfo = function() return nil end
    local p = W.CreateFrame("Frame", nil, _G.UIParent); p:SetSize(600, 600); p:SetPoint("TOPLEFT")
    CC.SettingsRows(p, -10)
    local r, warn = CC.Set({ button = 1, mod = "", kind = "spell", spell = "Renwe" })
    eq(r, "applied"); assert(warn and warn:find("Renwe", 1, true), "warning names the spell: " .. tostring(warn))
    CC.Result(r, warn)
    assert(CC.msg:find("no spell named", 1, true), "status shows the warning: " .. tostring(CC.msg))
    local _, warn2 = CC.Set({ button = 2, mod = "", kind = "macro", macro = "/cast Renew" })
    eq(warn2, nil, "no warning for a macro")
end

function T.test_paint_without_remove_buttons_does_not_error()
    local _, CC = setup()
    CC.Set({ button = 1, mod = "", kind = "spell", spell = "Renew" })
    local function stub() return setmetatable({}, { __index = function() return function() end end }) end
    CC.rows = {}; for i = 1, 12 do CC.rows[i] = { icon = stub(), text = stub() } end
    local ok, err = pcall(CC.Paint); assert(ok, tostring(err))
    CC.Remove(1, ""); ok, err = pcall(CC.Paint); assert(ok, tostring(err))
end

-- per-test teardown: wrap every test so the globals are restored even when it fails
for name, fn in pairs(T) do
    if type(fn) == "function" and name:find("^test_") then
        T[name] = function()
            local g0 = snapG()
            local ok, err = pcall(fn)
            restoreG(g0); Mock.combat = false
            if not ok then error(err, 0) end
        end
    end
end

return T
