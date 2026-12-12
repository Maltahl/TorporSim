-- ClassHelp.lua PvP target/focus aura panel (F283, spec naowh-pvp.md "Target and focus aura panel", s6, s7). Display only: the client's
-- aura containers draw the auras (secret or not); Lua never reads a secret value. Off by default; no window of its own beyond one frame.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local st

local function obj(kind)
    local f = { kind = kind, shown = false, scripts = {}, ev = {}, calls = {}, alpha = 1, groups = {}, enabled = nil }
    setmetatable(f, { __index = function(t, k)
        if type(k) == "string" and k:match("^%u") then return function(self, ...) t.calls[#t.calls + 1] = { k, ... } end end
    end })
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:IsShown() return self.shown end
    function f:SetAlpha(a) self.alpha = a end
    function f:SetScript(n, fn) self.scripts[n] = fn end
    function f:RegisterEvent(e) if st and st.badEvent == e then error("unknown event") end self.ev[e] = true end
    function f:RegisterUnitEvent(e, ...) self.ev[e] = true; self.uev = self.uev or {}; self.uev[e] = { ... } end
    function f:UnregisterEvent(e) self.ev[e] = nil end
    function f:CreateTexture() return obj("tex") end
    function f:CreateFontString() return obj("fs") end
    function f:SetEnabled(v) self.enabled = v end
    function f:SetUnit(u) self.unit = u end
    function f:SetParent(p) self.parent = p end
    function f:AddAuraGroup(k, o) self.groups[k] = o end
    function f:SetAuraGroupFilterString(k, s) if self.groups[k] then self.groups[k].filter = s end end
    function f:SetAuraGroupCandidateFilters(k, c) if self.groups[k] then self.groups[k].candidateFilters = c end end
    function f:SetAuraGroupMaxCount(k, n) if self.groups[k] then self.groups[k].maxCount = n end end
    function f:SetAuraGroupEnabled(k, v) if self.groups[k] then self.groups[k].on = v end end
    return f
end

local function setup(o)
    Mock.reset()
    st = { combat = false, secretAuras = false, said = {}, units = {}, containers = {}, reads = 0, auras = {}, secret = {} }
    for k, v in pairs(o or {}) do st[k] = v end
    _G.print = function() end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.InCombatLockdown = function() return st.combat end
    _G.issecretvalue = function(v) return st.secret[v] == true end
    _G.UnitClass = function() return "Mage", "MAGE" end
    _G.UIParent = obj("UIParent")
    _G.debugprofilestop = function() return 0 end
    _G.C_AddOns = { LoadAddOn = function() return true end, DoesAddOnExist = function() return true end }
    _G.C_XMLUtil = { GetTemplateInfo = function(t) if t == "CustomAuraContainerTemplate" and not st.noContainers then return { type = "Frame" } end end }
    _G.CreateFrame = function(kind, _, _, template)
        local f = obj(kind)
        if kind == "AuraContainer" then st.containers[#st.containers + 1] = f end
        return f
    end
    _G.C_Secrets = { ShouldAurasBeSecret = function() return st.secretAuras end, GetSpellAuraSecrecy = function() return 0 end }
    _G.UnitExists = function(u) return st.units[u] ~= nil end
    _G.UnitIsPlayer = function(u) local x = st.units[u]; return x and x.player end
    _G.UnitCanAttack = function(_, u) local x = st.units[u]; return x and x.enemy end
    _G.UnitIsUnit = function(a, b) if st.isUnit ~= nil then return st.isUnit end; return a == b end
    _G.C_UnitAuras = { GetAuraDataByIndex = function(unit, i, filter)
        st.reads = st.reads + 1
        local n = 0
        for _, a in ipairs(st.auras[unit] or {}) do
            local helpful = a.helpful and true or false
            if (filter:find("HELPFUL") and helpful) or (filter:find("HARMFUL") and not helpful) then n = n + 1; if n == i then return a end end
        end
    end }
    _G.TorporSimGuildData = { meta = { build = "x" }, auras = { cats = { "stun", "incapacitate", "root", "enrage" }, f = { [853] = 1 }, n = { [853] = "Hammer of Justice" } } }
    local ns = Mock.load("Json", "Settings", "Tools", "GuildData", "AuraFilter", "ClassHelp")
    return ns.ClassHelp.Pvp, ns
end
local function enemy(u) st.units[u] = { player = true, enemy = true } end
local function ev(P, e, ...) P.OnEvent(e, ...) end

function T.test_pvpaura_default_off_no_events_no_frames()
    local P, ns = setup()
    assert(P.Cfg().auras == false, "default off")
    P.Apply()
    assert(P.events == nil or next(P.events.ev) == nil, "no events while off")
    assert(P.frame == nil and #st.containers == 0, "nothing built while off")
    assert(_G.TorporSimCharDB.pvp.auras == false)
end

function T.test_pvpaura_on_registers_events_only_while_on()
    local P = setup()
    P.Cfg().auras = true; P.Apply()
    assert(P.events.ev.PLAYER_TARGET_CHANGED and P.events.ev.PLAYER_FOCUS_CHANGED and P.events.ev.ADDON_RESTRICTION_STATE_CHANGED)
    P.Cfg().auras = false; P.Apply()
    assert(next(P.events.ev) == nil, "events dropped when turned off")
end

function T.test_pvpaura_enemy_target_gets_container_groups()
    local P, ns = setup()
    P.Cfg().auras = true; P.Apply()
    enemy("target")
    ev(P, "PLAYER_TARGET_CHANGED")
    local set = P.Shown("target")
    assert(set, "enemy player target shows a set")
    assert(set.S.unit == "target", "container follows the target")
    assert(set.A.enabled == false and set.B.enabled == false, "rows A and B stay empty")
    assert(set.S.enabled == true)
    local g1, g2 = set.S.groups.g1, set.S.groups.g2
    assert(g1 and g1.filter == "HARMFUL|CROWD_CONTROL", "CC group: " .. tostring(g1 and g1.filter))
    assert(g2 and g2.filter:find("^HELPFUL") and g2.candidateFilters.includeDispelTypes[1] == "Magic", "Magic buffs")
    assert(g2.candidateFilters.maxDuration == P.BUFF_SECS, "short only")
    assert(g1.on and g2.on)
end

function T.test_pvpaura_friendly_or_npc_or_secret_not_shown()
    local P = setup()
    P.Cfg().auras = true; P.Apply()
    st.units.target = { player = true, enemy = false }
    ev(P, "PLAYER_TARGET_CHANGED"); assert(P.Shown("target") == nil, "friendly")
    st.units.target = { player = false, enemy = true }
    ev(P, "PLAYER_TARGET_CHANGED"); assert(P.Shown("target") == nil, "npc")
    st.units.target = { player = "S", enemy = true }; st.secret.S = true
    ev(P, "PLAYER_TARGET_CHANGED"); assert(P.Shown("target") == nil, "secret answer: not guessed")
    enemy("target"); ev(P, "PLAYER_TARGET_CHANGED"); assert(P.Shown("target"))
    st.units.target = nil; ev(P, "PLAYER_TARGET_CHANGED"); assert(P.Shown("target") == nil, "released on no target")
end

function T.test_pvpaura_focus_fades_when_target_and_secret_keeps_shown()
    local P = setup()
    P.Cfg().auras = true; P.Apply()
    enemy("target"); enemy("focus")
    st.isUnit = false; ev(P, "PLAYER_FOCUS_CHANGED")
    assert(P.holders.focus.alpha == 1)
    st.isUnit = true; ev(P, "PLAYER_FOCUS_CHANGED")
    assert(P.holders.focus.alpha < 1, "focus is the target: faded")
    st.isUnit = "S"; st.secret.S = true; ev(P, "PLAYER_FOCUS_CHANGED")
    assert(P.holders.focus.alpha == 1, "secret answer keeps it shown")
end

function T.test_pvpaura_without_containers_frozen_while_auras_secret()
    local P = setup({ noContainers = true, secretAuras = true })
    st.auras.target = { { spellId = 853, auraInstanceID = 1, duration = 3, expirationTime = 5 } }
    P.Cfg().auras = true; P.Apply()
    enemy("target"); ev(P, "PLAYER_TARGET_CHANGED")
    assert(st.reads == 0, "no aura read while the game says auras are secret")
    assert(P.IconCount("target") == 0)
end

function T.test_pvpaura_lua_path_shows_readable_cc_and_skips_secret()
    local P = setup({ noContainers = true })
    st.secret[999] = true
    st.auras.target = { { spellId = 853, auraInstanceID = 1, duration = 6, expirationTime = 9, icon = 1 },
        { spellId = 999, auraInstanceID = 2, duration = 6, expirationTime = 9, icon = 2 } }
    P.Cfg().auras = true; P.Apply()
    enemy("target"); ev(P, "PLAYER_TARGET_CHANGED")
    assert(P.IconCount("target") == 1, "the readable CC only: " .. P.IconCount("target"))
end

function T.test_pvpaura_turn_off_releases_sets()
    local P = setup()
    P.Cfg().auras = true; P.Apply()
    enemy("target"); ev(P, "PLAYER_TARGET_CHANGED")
    assert(P.Shown("target"))
    P.Cfg().auras = false; P.Apply()
    assert(P.Shown("target") == nil and P.frame.shown == false)
end

function T.test_pvpaura_tools_status_and_prepared_toggle()
    local P, ns = setup()
    P.RegisterTools()
    local r = ns.Tools.RunAll({ { name = "pvpauras.status" } })
    assert(r[1].r and r[1].r.on == false, "status read")
    assert(#ns.Json.encode(r[1].r) <= 160)
    local def
    for _, d in ipairs(ns.Tools.List()) do if d.name == "pvpauras.toggle" then def = d end end
    assert(def and def.kind == "prepare", "toggle only prepares a button")
    r = ns.Tools.RunAll({ { name = "pvpauras.toggle" } })
    assert(r[1].r, "prepared")
    assert(P.Cfg().auras == false, "nothing changed before the click")
    ns.Tools.Prepared()[1].click()
    assert(P.Cfg().auras == true, "click turns it on")
end

function T.test_pvpaura_settings_row_present()
    local P = setup()
    local made = {}
    _G.CreateFrame = function(kind, name) local f = obj(kind); made[#made + 1] = name; f.Text = obj("fs"); return f end
    local ns = _G.TorporSim
    local h = ns.ClassHelp.SettingsRows(obj("Frame"), 0)
    local found
    for _, n in ipairs(made) do if n and n:find("Pvpauras") then found = true end end
    assert(found, "a settings check box for the panel")
end

function T.test_pvpaura_one_unit_event_call_with_both_units()
    local P = setup({ noContainers = true })
    P.Cfg().auras = true; P.Apply()
    local u = P.events.uev and P.events.uev.UNIT_AURA
    assert(u and #u == 2 and u[1] == "target" and u[2] == "focus", "both units in one call")
end

function T.test_pvpaura_register_event_failure_does_not_abort_apply()
    local P = setup({ badEvent = "PLAYER_ENTERING_WORLD" })
    P.Cfg().auras = true
    assert(pcall(P.Apply), "Apply survives an unknown event")
    assert(P.events.ev.PLAYER_TARGET_CHANGED and P.events.ev.ADDON_RESTRICTION_STATE_CHANGED, "later events still registered")
end

function T.test_pvpaura_secret_dispel_duration_icon_skipped_not_raised()
    local P, ns = setup({ noContainers = true })
    st.secret.SD, st.secret.SI = true, true
    st.secret[777] = true
    st.auras.target = {
        { spellId = 853, auraInstanceID = 1, duration = 6, expirationTime = 9, icon = 1 },
        { spellId = 853, auraInstanceID = 2, duration = 777, expirationTime = 9, icon = 2 },
        { spellId = 853, auraInstanceID = 3, duration = 6, expirationTime = 9, icon = "SI" },
        { spellId = 853, auraInstanceID = 4, duration = 6, expirationTime = 9, icon = 4, dispelName = "SD" },
    }
    P.Cfg().auras = true; P.Apply()
    enemy("target")
    assert(pcall(ev, P, "PLAYER_TARGET_CHANGED"))
    assert(P.IconCount("target") == 1, "only the fully readable aura: " .. P.IconCount("target"))
    local r = ns.AuraFilter.Scan("target", "pvpAura", true)
    assert(#r.S == 1 and r.S[1].auraInstanceID == 1, "secret dispel/duration/icon auras skipped")
end

function T.test_pvpaura_custom_groups_registered_at_load()
    local P, ns = setup()
    assert(ns.AuraFilter.Custom.pvpAura, "kind has groups while the feature is off")
    assert(type(ns.AuraFilter.Groups("pvpAura", true)) == "table")
end

function T.test_pvpaura_frame_hidden_when_no_enemy_targeted()
    local P = setup()
    P.Cfg().auras = true; P.Apply()
    enemy("target"); ev(P, "PLAYER_TARGET_CHANGED")
    assert(P.frame.shown, "shown with an enemy")
    st.units.target = nil; ev(P, "PLAYER_TARGET_CHANGED")
    assert(P.frame.shown == false, "hidden with no enemy")
end

return T
